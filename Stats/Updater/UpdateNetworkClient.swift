//
//  UpdateNetworkClient.swift
//  Stats
//
//  Injectable HTTP client with redirect validation and bounded responses.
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
}

protocol UpdateNetworkClient {
    func data(for request: URLRequest, maximumBytes: Int64) async throws -> UpdateHTTPResponse
    func download(for request: URLRequest, to destination: URL, maximumBytes: Int64) async throws -> UpdateDownloadedFile
}

enum UpdateRedirectPolicy {
    static func allowedRequest(_ request: URLRequest) -> URLRequest? {
        guard let url = request.url, (try? UpdateURLPolicy.validate(url)) != nil else {
            return nil
        }
        return request
    }
}

final class UpdateRedirectGuard: NSObject, URLSessionTaskDelegate {
    private(set) var rejectedURL: URL?

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let allowedRequest = UpdateRedirectPolicy.allowedRequest(request) else {
            self.rejectedURL = request.url
            completionHandler(nil)
            return
        }
        completionHandler(allowedRequest)
    }
}

final class URLSessionUpdateNetworkClient: UpdateNetworkClient {
    private let session: URLSession
    private let timeout: TimeInterval

    init(timeout: TimeInterval = 30) {
        self.timeout = timeout
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout * 4
        self.session = URLSession(configuration: configuration)
    }

    deinit {
        self.session.invalidateAndCancel()
    }

    func data(for request: URLRequest, maximumBytes: Int64) async throws -> UpdateHTTPResponse {
        let prepared = try self.prepare(request)
        let redirectGuard = UpdateRedirectGuard()
        let (data, response) = try await self.session.data(for: prepared, delegate: redirectGuard)
        guard redirectGuard.rejectedURL == nil else {
            throw UpdateNetworkError.unsafeURL
        }
        guard let http = response as? HTTPURLResponse, let finalURL = http.url else {
            throw UpdateNetworkError.invalidResponse
        }
        try UpdateURLPolicy.validate(finalURL)
        guard data.count <= maximumBytes else {
            throw UpdateNetworkError.responseTooLarge
        }
        return UpdateHTTPResponse(
            data: data,
            finalURL: finalURL,
            statusCode: http.statusCode,
            expectedContentLength: Self.expectedLength(http)
        )
    }

    func download(for request: URLRequest, to destination: URL, maximumBytes: Int64) async throws -> UpdateDownloadedFile {
        let prepared = try self.prepare(request)
        let redirectGuard = UpdateRedirectGuard()
        let (temporaryURL, response) = try await self.session.download(for: prepared, delegate: redirectGuard)
        guard redirectGuard.rejectedURL == nil else {
            throw UpdateNetworkError.unsafeURL
        }
        guard let http = response as? HTTPURLResponse, let finalURL = http.url else {
            throw UpdateNetworkError.invalidResponse
        }
        try UpdateURLPolicy.validate(finalURL)
        let expected = Self.expectedLength(http)
        if let expected, expected >= 0, expected > maximumBytes {
            throw UpdateNetworkError.responseTooLarge
        }
        let fileManager = FileManager.default
        let attributes = try fileManager.attributesOfItem(atPath: temporaryURL.path)
        let actual = (attributes[.size] as? NSNumber)?.int64Value ?? -1
        guard actual >= 0, actual <= maximumBytes else {
            throw UpdateNetworkError.responseTooLarge
        }
        if let expected, expected >= 0, expected != actual {
            throw UpdateNetworkError.sizeMismatch
        }
        do {
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: temporaryURL, to: destination)
            try? fileManager.removeItem(at: temporaryURL)
        } catch {
            throw UpdateNetworkError.fileWriteFailed
        }
        return UpdateDownloadedFile(
            fileURL: destination,
            finalURL: finalURL,
            statusCode: http.statusCode,
            expectedContentLength: expected
        )
    }

    private func prepare(_ request: URLRequest) throws -> URLRequest {
        guard let url = request.url, (try? UpdateURLPolicy.validate(url)) != nil else {
            throw UpdateNetworkError.unsafeURL
        }
        var prepared = request
        prepared.cachePolicy = .reloadIgnoringLocalCacheData
        prepared.timeoutInterval = self.timeout
        prepared.setValue("MoniLite", forHTTPHeaderField: "User-Agent")
        return prepared
    }

    private static func expectedLength(_ response: HTTPURLResponse) -> Int64? {
        if let value = response.value(forHTTPHeaderField: "Content-Length"), let length = Int64(value) {
            return length
        }
        return response.expectedContentLength >= 0 ? response.expectedContentLength : nil
    }
}
