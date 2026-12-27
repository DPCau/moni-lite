//
//  UpdateNetworkClient.swift
//  Stats
//
//  Injectable HTTP client with bounded streaming responses and strict redirects.
//

import Foundation

struct UpdateHTTPResponse {
    let data: Data
    let finalURL: URL
    let statusCode: Int
    let expectedContentLength: Int64?
}

struct UpdateDownloadedFile {
    let fileURL: URL
    let finalURL: URL
    let statusCode: Int
    let expectedContentLength: Int64?
}

enum UpdateNetworkError: Error, Equatable {
    case invalidResponse
    case unsafeURL
    case responseTooLarge
    case sizeMismatch
    case fileWriteFailed
    case rateLimited
}

protocol UpdateNetworkClient {
    func data(for request: URLRequest, maximumBytes: Int64) async throws -> UpdateHTTPResponse
    func download(for request: URLRequest, to destination: URL, maximumBytes: Int64) async throws -> UpdateDownloadedFile
}

private enum UpdateRequestTarget: Equatable {
    case releasesList
    case asset(tag: String, name: String)
    
    static func classify(_ url: URL) throws -> UpdateRequestTarget {
        try UpdateURLPolicy.validate(url)
        guard let host = URLComponents(url: url, resolvingAgainstBaseURL: false)?.host?.lowercased() else {
            throw UpdateURLValidationError.invalidURL
        }
        switch host {
        case "api.github.com":
            try UpdateURLPolicy.validateReleasesList(url)
            return .releasesList
        case "github.com":
            let asset = try UpdateURLPolicy.releaseAsset(from: url)
            return .asset(tag: asset.tag, name: asset.name)
        default:
            throw UpdateURLValidationError.invalidURL
        }
    }
    
    func validateFinalURL(_ url: URL) throws {
        switch self {
        case .releasesList:
            try UpdateURLPolicy.validateReleasesList(url)
        case .asset(let tag, let name):
            if (try? UpdateURLPolicy.validateAsset(url, tag: tag, name: name)) != nil {
                return
            }
            try UpdateURLPolicy.validateCDN(url)
        }
    }
    
    func allowedRedirect(from sourceURL: URL, to request: URLRequest) -> URLRequest? {
        guard let targetURL = request.url else {
            return nil
        }
        switch self {
        case .releasesList:
            return nil
        case .asset(let tag, let name):
            guard (try? UpdateURLPolicy.validateAsset(sourceURL, tag: tag, name: name)) != nil,
                  (try? UpdateURLPolicy.validateCDN(targetURL)) != nil else {
                return nil
            }
            var allowedRequest = request
            allowedRequest.url = targetURL
            allowedRequest.setValue(nil, forHTTPHeaderField: "Authorization")
            allowedRequest.setValue(nil, forHTTPHeaderField: "Cookie")
            allowedRequest.setValue(nil, forHTTPHeaderField: "Proxy-Authorization")
            allowedRequest.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            return allowedRequest
        }
    }
}

private struct PreparedUpdateRequest {
    let request: URLRequest
    let target: UpdateRequestTarget
}

private enum UpdateStreamingOutput {
    case data(Data)
    case file(URL)
}

private struct UpdateStreamingResult {
    let output: UpdateStreamingOutput
    let finalURL: URL
    let statusCode: Int
    let expectedContentLength: Int64?
}

private final class UpdateRequestTaskState {
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var session: URLSession?
    private var cancelled = false
    
    func install(_ task: URLSessionTask, session: URLSession) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.task = task
        self.session = session
        return self.cancelled
    }
    
    func cancel() {
        self.lock.lock()
        self.cancelled = true
        let task = self.task
        self.lock.unlock()
        task?.cancel()
    }
    
    func invalidate() {
        self.lock.lock()
        let session = self.session
        self.task = nil
        self.session = nil
        self.lock.unlock()
        session?.invalidateAndCancel()
    }
}

private final class UpdateStreamingDelegate: NSObject, URLSessionDataDelegate {
    private let target: UpdateRequestTarget
    private let maximumBytes: Int64
    private let destination: URL?
    private var continuation: CheckedContinuation<UpdateStreamingResult, Error>?
    private var response: HTTPURLResponse?
    private var expectedContentLength: Int64?
    private var data = Data()
    private var fileHandle: FileHandle?
    private var partialFileURL: URL?
    private var receivedBytes: Int64 = 0
    private var redirectCount = 0
    private var failure: Error?
    private var completed = false
    
    init(target: UpdateRequestTarget, maximumBytes: Int64, destination: URL?) {
        self.target = target
        self.maximumBytes = maximumBytes
        self.destination = destination
    }
    
    func setContinuation(_ continuation: CheckedContinuation<UpdateStreamingResult, Error>) {
        self.continuation = continuation
    }
    
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard !self.completed, self.failure == nil, self.redirectCount == 0,
              let sourceURL = response.url ?? task.currentRequest?.url,
              let allowedRequest = self.target.allowedRedirect(from: sourceURL, to: request) else {
            self.failure = UpdateNetworkError.unsafeURL
            completionHandler(nil)
            task.cancel()
            return
        }
        self.redirectCount += 1
        completionHandler(allowedRequest)
    }
    
    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard !self.completed, self.failure == nil else {
            completionHandler(.cancel)
            dataTask.cancel()
            return
        }
        guard let http = response as? HTTPURLResponse, let finalURL = http.url else {
            self.failure = UpdateNetworkError.invalidResponse
            completionHandler(.cancel)
            dataTask.cancel()
            return
        }
        do {
            try self.target.validateFinalURL(finalURL)
        } catch {
            self.failure = UpdateNetworkError.unsafeURL
            completionHandler(.cancel)
            dataTask.cancel()
            return
        }
        let expected = Self.expectedLength(http)
        if let expected, expected > self.maximumBytes {
            self.failure = Self.isRateLimited(http.statusCode)
                ? UpdateNetworkError.rateLimited
                : UpdateNetworkError.responseTooLarge
            completionHandler(.cancel)
            dataTask.cancel()
            return
        }
        if let destination = self.destination {
            do {
                try self.openPartialFile(for: destination)
            } catch {
                self.failure = UpdateNetworkError.fileWriteFailed
                completionHandler(.cancel)
                dataTask.cancel()
                return
            }
        }
        self.response = http
        self.expectedContentLength = expected
        completionHandler(.allow)
    }
    
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !self.completed, self.failure == nil else {
            return
        }
        let chunkLength = Int64(data.count)
        guard chunkLength <= self.maximumBytes - self.receivedBytes else {
            self.failure = self.isRateLimitedResponse
                ? UpdateNetworkError.rateLimited
                : UpdateNetworkError.responseTooLarge
            dataTask.cancel()
            return
        }
        do {
            if let fileHandle = self.fileHandle {
                try fileHandle.write(contentsOf: data)
            } else {
                self.data.append(data)
            }
        } catch {
            self.failure = UpdateNetworkError.fileWriteFailed
            dataTask.cancel()
            return
        }
        self.receivedBytes += chunkLength
    }
    
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !self.completed else {
            return
        }
        if let failure = self.failure {
            self.finish(throwing: failure)
            return
        }
        if let error {
            if (error as? URLError)?.code == .cancelled || error is CancellationError {
                self.finish(throwing: CancellationError())
            } else {
                self.finish(throwing: error)
            }
            return
        }
        guard let response = self.response,
              let finalURL = response.url else {
            self.finish(throwing: UpdateNetworkError.invalidResponse)
            return
        }
        if let expected = self.expectedContentLength, expected != self.receivedBytes {
            self.finish(throwing: UpdateNetworkError.sizeMismatch)
            return
        }
        do {
            try self.closeFileHandle()
            let output: UpdateStreamingOutput
            if let partialFileURL = self.partialFileURL {
                let fileSize = try Self.fileSize(at: partialFileURL)
                guard fileSize == self.receivedBytes, fileSize <= self.maximumBytes else {
                    throw UpdateNetworkError.sizeMismatch
                }
                output = .file(partialFileURL)
                self.partialFileURL = nil
            } else {
                output = .data(self.data)
            }
            self.completed = true
            let result = UpdateStreamingResult(
                output: output,
                finalURL: finalURL,
                statusCode: response.statusCode,
                expectedContentLength: self.expectedContentLength
            )
            self.continuation?.resume(returning: result)
            self.continuation = nil
        } catch let error as UpdateNetworkError {
            self.finish(throwing: error)
        } catch {
            self.finish(throwing: UpdateNetworkError.fileWriteFailed)
        }
    }
    
    private func openPartialFile(for destination: URL) throws {
        let fileManager = FileManager.default
        let partialURL = destination
            .deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).partial")
        guard fileManager.createFile(atPath: partialURL.path, contents: nil) else {
            throw UpdateNetworkError.fileWriteFailed
        }
        do {
            self.fileHandle = try FileHandle(forWritingTo: partialURL)
            self.partialFileURL = partialURL
        } catch {
            try? fileManager.removeItem(at: partialURL)
            throw UpdateNetworkError.fileWriteFailed
        }
    }
    
    private func closeFileHandle() throws {
        guard let fileHandle = self.fileHandle else {
            return
        }
        self.fileHandle = nil
        try fileHandle.close()
    }
    
    private func finish(throwing error: Error) {
        guard !self.completed else {
            return
        }
        self.completed = true
        try? self.closeFileHandle()
        if let partialFileURL = self.partialFileURL {
            try? FileManager.default.removeItem(at: partialFileURL)
            self.partialFileURL = nil
        }
        self.continuation?.resume(throwing: error)
        self.continuation = nil
    }
    
    private static func expectedLength(_ response: HTTPURLResponse) -> Int64? {
        // URLSession delivers decoded bytes for an encoded body, so the encoded
        // Content-Length cannot be compared with the received byte count.
        guard !self.hasEncodedBody(response) else {
            return nil
        }
        if let value = response.value(forHTTPHeaderField: "Content-Length"), let length = Int64(value) {
            return length
        }
        return response.expectedContentLength >= 0 ? response.expectedContentLength : nil
    }
    
    private var isRateLimitedResponse: Bool {
        guard let response = self.response else {
            return false
        }
        return Self.isRateLimited(response.statusCode)
    }
    
    private static func isRateLimited(_ statusCode: Int) -> Bool {
        statusCode == 403 || statusCode == 429
    }
    
    private static func hasEncodedBody(_ response: HTTPURLResponse) -> Bool {
        guard let value = response.value(forHTTPHeaderField: "Content-Encoding") else {
            return false
        }
        return value.split(separator: ",").contains { part in
            let encoding = String(part).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !encoding.isEmpty && encoding != "identity"
        }
    }
    
    private static func fileSize(at url: URL) throws -> Int64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = (attributes[.size] as? NSNumber)?.int64Value else {
            throw UpdateNetworkError.fileWriteFailed
        }
        return size
    }
}

final class URLSessionUpdateNetworkClient: UpdateNetworkClient {
    private let configuration: URLSessionConfiguration
    private let timeout: TimeInterval
    
    init(timeout: TimeInterval = 30) {
        self.configuration = Self.configured(URLSessionConfiguration.ephemeral, timeout: timeout)
        self.timeout = timeout
    }
    
    init(configuration: URLSessionConfiguration, timeout: TimeInterval = 30) {
        self.configuration = Self.configured(configuration, timeout: timeout)
        self.timeout = timeout
    }
    
    func data(for request: URLRequest, maximumBytes: Int64) async throws -> UpdateHTTPResponse {
        let result = try await self.perform(request: request, destination: nil, maximumBytes: maximumBytes)
        guard case .data(let data) = result.output else {
            throw UpdateNetworkError.fileWriteFailed
        }
        return UpdateHTTPResponse(
            data: data,
            finalURL: result.finalURL,
            statusCode: result.statusCode,
            expectedContentLength: result.expectedContentLength
        )
    }
    
    func download(for request: URLRequest, to destination: URL, maximumBytes: Int64) async throws -> UpdateDownloadedFile {
        let result = try await self.perform(request: request, destination: destination, maximumBytes: maximumBytes)
        guard case .file(let temporaryURL) = result.output else {
            throw UpdateNetworkError.fileWriteFailed
        }
        let fileManager = FileManager.default
        var installed = false
        defer {
            if !installed {
                try? fileManager.removeItem(at: temporaryURL)
            }
        }
        try Task.checkCancellation()
        do {
            try fileManager.moveItem(at: temporaryURL, to: destination)
            installed = true
        } catch {
            throw UpdateNetworkError.fileWriteFailed
        }
        return UpdateDownloadedFile(
            fileURL: destination,
            finalURL: result.finalURL,
            statusCode: result.statusCode,
            expectedContentLength: result.expectedContentLength
        )
    }
    
    private func perform(
        request: URLRequest,
        destination: URL?,
        maximumBytes: Int64
    ) async throws -> UpdateStreamingResult {
        guard maximumBytes >= 0 else {
            throw UpdateNetworkError.responseTooLarge
        }
        try Task.checkCancellation()
        let prepared = try self.prepare(request)
        let delegate = UpdateStreamingDelegate(
            target: prepared.target,
            maximumBytes: maximumBytes,
            destination: destination
        )
        let taskState = UpdateRequestTaskState()
        defer { taskState.invalidate() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                delegate.setContinuation(continuation)
                let queue = OperationQueue()
                queue.maxConcurrentOperationCount = 1
                queue.name = "com.dpcau.monilite.update-network"
                let session = URLSession(
                    configuration: self.configuration,
                    delegate: delegate,
                    delegateQueue: queue
                )
                let task = session.dataTask(with: prepared.request)
                let shouldCancel = taskState.install(task, session: session)
                task.resume()
                if shouldCancel {
                    task.cancel()
                }
            }
        } onCancel: {
            taskState.cancel()
        }
    }
    
    private func prepare(_ request: URLRequest) throws -> PreparedUpdateRequest {
        guard let url = request.url else {
            throw UpdateNetworkError.unsafeURL
        }
        let target: UpdateRequestTarget
        do {
            target = try UpdateRequestTarget.classify(url)
        } catch {
            throw UpdateNetworkError.unsafeURL
        }
        var prepared = request
        prepared.cachePolicy = .reloadIgnoringLocalCacheData
        prepared.timeoutInterval = self.timeout
        prepared.setValue("MoniLite", forHTTPHeaderField: "User-Agent")
        prepared.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        return PreparedUpdateRequest(request: prepared, target: target)
    }
    
    private static func configured(
        _ configuration: URLSessionConfiguration,
        timeout: TimeInterval
    ) -> URLSessionConfiguration {
        let configured = configuration.copy() as? URLSessionConfiguration ?? configuration
        configured.requestCachePolicy = .reloadIgnoringLocalCacheData
        configured.urlCache = nil
        configured.httpCookieStorage = nil
        configured.httpShouldSetCookies = false
        configured.timeoutIntervalForRequest = timeout
        configured.timeoutIntervalForResource = timeout * 4
        return configured
    }
}
