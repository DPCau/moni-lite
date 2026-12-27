//
//  UpdateNetworkTests.swift
//  MoniLiteTests
//
//  Offline tests for update URL policy, redirects, and bounded streaming.
//

import Foundation
import XCTest

@testable import MoniLite

final class UpdateURLPolicyTests: XCTestCase {
    func testGenericValidationEnforcesAllowedHostHTTPSPortAndNoCredentials() throws {
        let valid = try XCTUnwrap(URL(string: "https://api.github.com:443/repos/DPCau/moni-lite/releases"))
        XCTAssertEqual(try UpdateURLPolicy.validated(valid), valid)
        
        self.assertError(.insecureScheme, "http://api.github.com/repos/DPCau/moni-lite/releases", UpdateURLPolicy.validate)
        self.assertError(.invalidPort, "https://api.github.com:8443/repos/DPCau/moni-lite/releases", UpdateURLPolicy.validate)
        self.assertError(
            .credentialsNotAllowed,
            "https://user:secret@api.github.com/repos/DPCau/moni-lite/releases",
            UpdateURLPolicy.validate
        )
        self.assertError(.disallowedHost("example.com"), "https://example.com/MoniLite.zip", UpdateURLPolicy.validate)
    }
    
    func testReleaseListIsBoundToRepositoryEndpoint() {
        let list = "https://api.github.com/repos/DPCau/moni-lite/releases?per_page=100"
        XCTAssertNoThrow(try UpdateURLPolicy.validateReleasesList(XCTUnwrap(URL(string: list))))
        
        self.assertError(
            .invalidURL,
            "https://api.github.com/repos/other/moni-lite/releases",
            UpdateURLPolicy.validateReleasesList
        )
        self.assertError(
            .invalidURL,
            "https://api.github.com/repos/DPCau/moni-lite/releases/tags/v0.2.0",
            UpdateURLPolicy.validateReleasesList
        )
        self.assertError(
            .invalidURL,
            "https://api.github.com/repos/DPCau/moni-lite/releases/",
            UpdateURLPolicy.validateReleasesList
        )
        self.assertError(
            .invalidURL,
            "https://api.github.com/repos/DPCau/moni-lite/releases#latest",
            UpdateURLPolicy.validateReleasesList
        )
        self.assertError(
            .disallowedHost("github.com"),
            "https://github.com/DPCau/moni-lite/releases",
            UpdateURLPolicy.validateReleasesList
        )
    }
    
    func testAssetValidationRequiresExactRepositoryTagAndName() throws {
        let names = ["MoniLite.zip", "SHA256SUMS", "MoniLite.zip.sig"]
        for name in names {
            let url = try XCTUnwrap(
                URL(string: "https://github.com/DPCau/moni-lite/releases/download/v0.2.0/\(name)")
            )
            XCTAssertNoThrow(try UpdateURLPolicy.validateAsset(url, tag: "v0.2.0", name: name))
        }
        
        let validateZip = { (url: URL) throws in
            try UpdateURLPolicy.validateAsset(url, tag: "v0.2.0", name: "MoniLite.zip")
        }
        self.assertError(
            .invalidURL,
            "https://github.com/DPCau/other/releases/download/v0.2.0/MoniLite.zip",
            validateZip
        )
        self.assertError(
            .invalidURL,
            "https://github.com/DPCau/moni-lite/releases/download/v0.2.1/MoniLite.zip",
            validateZip
        )
        self.assertError(
            .invalidURL,
            "https://github.com/DPCau/moni-lite/releases/download/v0.2.0/SHA256SUMS",
            validateZip
        )
        self.assertError(
            .invalidURL,
            "https://github.com/DPCau/moni-lite/releases/download/v0.2.0/MoniLite.zip?download=1",
            validateZip
        )
        self.assertError(
            .invalidURL,
            "https://github.com/DPCau/moni-lite/releases/download/v0.2.0/MoniLite.zip#fragment",
            validateZip
        )
        self.assertError(
            .invalidURL,
            "https://github.com/DPCau%2Fmoni-lite/releases/download/v0.2.0/MoniLite.zip",
            validateZip
        )
        self.assertError(
            .invalidURL,
            "https://github.com/DPCau/moni-lite/releases/download/v0.2.0/Other.zip",
            validateZip
        )
        self.assertError(
            .invalidPort,
            "https://github.com:8443/DPCau/moni-lite/releases/download/v0.2.0/MoniLite.zip",
            validateZip
        )
        self.assertError(
            .insecureScheme,
            "http://github.com/DPCau/moni-lite/releases/download/v0.2.0/MoniLite.zip",
            validateZip
        )
        self.assertError(
            .credentialsNotAllowed,
            "https://user@github.com/DPCau/moni-lite/releases/download/v0.2.0/MoniLite.zip",
            validateZip
        )
    }
    
    func testCDNValidationAllowsSignedQueryOnlyOnReleaseCDNHosts() throws {
        let releaseAssets = try XCTUnwrap(
            URL(string: "https://release-assets.githubusercontent.com/github-production-release-asset/123/MoniLite.zip?sp=r&sv=2024-11-04&sr=b&s=abc")
        )
        XCTAssertNoThrow(try UpdateURLPolicy.validateCDN(releaseAssets))
        let objects = try XCTUnwrap(
            URL(string: "https://objects.githubusercontent.com/github-production-release-asset/456/MoniLite.zip?X-Amz-Signature=abc")
        )
        XCTAssertNoThrow(try UpdateURLPolicy.validateCDN(objects))
        
        self.assertError(
            .disallowedHost("github.com"),
            "https://github.com/DPCau/moni-lite/releases/download/v0.2.0/MoniLite.zip",
            UpdateURLPolicy.validateCDN
        )
        self.assertError(
            .disallowedHost("example.com"),
            "https://example.com/MoniLite.zip",
            UpdateURLPolicy.validateCDN
        )
        self.assertError(
            .invalidURL,
            "https://release-assets.githubusercontent.com/",
            UpdateURLPolicy.validateCDN
        )
        self.assertError(
            .invalidURL,
            "https://release-assets.githubusercontent.com/a/MoniLite.zip?sig=abc#fragment",
            UpdateURLPolicy.validateCDN
        )
        self.assertError(
            .insecureScheme,
            "http://release-assets.githubusercontent.com/a/MoniLite.zip?sig=abc",
            UpdateURLPolicy.validateCDN
        )
        self.assertError(
            .credentialsNotAllowed,
            "https://user@release-assets.githubusercontent.com/a/MoniLite.zip?sig=abc",
            UpdateURLPolicy.validateCDN
        )
        self.assertError(
            .invalidPort,
            "https://release-assets.githubusercontent.com:8443/a/MoniLite.zip?sig=abc",
            UpdateURLPolicy.validateCDN
        )
    }
    
    private func assertError(
        _ expected: UpdateURLValidationError,
        _ rawURL: String,
        _ validation: (URL) throws -> Void,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let url = URL(string: rawURL) else {
            return XCTFail("Invalid test URL: \(rawURL)", file: file, line: line)
        }
        XCTAssertThrowsError(try validation(url), file: file, line: line) { error in
            XCTAssertEqual(error as? UpdateURLValidationError, expected, file: file, line: line)
        }
    }
}

final class UpdateNetworkClientTests: XCTestCase {
    func testIdentityDataRequestReportsDeclaredLengthAndSendsIdentityEncoding() async throws {
        let token = self.makeToken()
        let url = try self.apiURL(token: token)
        let body = Data("[]".utf8)
        UpdateTestURLProtocol.register(
            .init(headers: ["Content-Length": "\(body.count)"], chunks: [body]),
            for: url
        )
        
        let response = try await self.makeClient().data(for: URLRequest(url: url), maximumBytes: 16)
        
        XCTAssertEqual(response.data, body)
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(response.finalURL, url)
        XCTAssertEqual(response.expectedContentLength, Int64(body.count))
        let requests = UpdateTestURLProtocol.recordedRequests(containing: token)
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "Accept-Encoding"), "identity")
    }
    
    func testEncodedResponseUsesDecodedBytesInsteadOfCompressedContentLength() async throws {
        let token = self.makeToken()
        let url = try self.apiURL(token: token)
        let body = Data(repeating: 0x41, count: 256)
        UpdateTestURLProtocol.register(
            .init(
                headers: ["Content-Encoding": "gzip", "Content-Length": "31"],
                chunks: [Data(body.prefix(128)), Data(body.dropFirst(128))]
            ),
            for: url
        )
        
        let response = try await self.makeClient().data(for: URLRequest(url: url), maximumBytes: 256)
        
        XCTAssertEqual(response.data, body)
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertNil(response.expectedContentLength)
        let requests = UpdateTestURLProtocol.recordedRequests(containing: token)
        XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "Accept-Encoding"), "identity")
    }
    
    func testDecodedAndChunkedBodyLimitsDoNotRelyOnContentLength() async throws {
        let encodedToken = self.makeToken()
        let encodedURL = try self.apiURL(token: encodedToken)
        UpdateTestURLProtocol.register(
            .init(
                headers: ["Content-Encoding": "gzip", "Content-Length": "24"],
                chunks: [Data(repeating: 0x41, count: 65)]
            ),
            for: encodedURL
        )
        let client = self.makeClient()
        await self.assertNetworkError(.responseTooLarge) {
            _ = try await client.data(for: URLRequest(url: encodedURL), maximumBytes: 64)
        }
        
        let chunkedToken = self.makeToken()
        let chunkedURL = try self.apiURL(token: chunkedToken)
        UpdateTestURLProtocol.register(.init(chunks: [Data(repeating: 0x42, count: 33)]), for: chunkedURL)
        await self.assertNetworkError(.responseTooLarge) {
            _ = try await client.data(for: URLRequest(url: chunkedURL), maximumBytes: 32)
        }
    }
    
    func testRateLimitStatusIsNeverOverwrittenByResponseSize() async throws {
        let client = self.makeClient()
        
        let smallToken = self.makeToken()
        let smallURL = try self.apiURL(token: smallToken)
        let body = Data("busy".utf8)
        UpdateTestURLProtocol.register(
            .init(statusCode: 429, headers: ["Content-Length": "4"], chunks: [body]),
            for: smallURL
        )
        let response = try await client.data(for: URLRequest(url: smallURL), maximumBytes: 16)
        XCTAssertEqual(response.statusCode, 429)
        XCTAssertEqual(response.data, body)
        
        let headerToken = self.makeToken()
        let headerURL = try self.apiURL(token: headerToken)
        UpdateTestURLProtocol.register(
            .init(statusCode: 403, headers: ["Content-Length": "64"], chunks: [Data(repeating: 0x43, count: 64)]),
            for: headerURL
        )
        await self.assertNetworkError(.rateLimited) {
            _ = try await client.data(for: URLRequest(url: headerURL), maximumBytes: 16)
        }
        
        let encodedToken = self.makeToken()
        let encodedURL = try self.apiURL(token: encodedToken)
        UpdateTestURLProtocol.register(
            .init(
                statusCode: 429,
                headers: ["Content-Encoding": "gzip", "Content-Length": "12"],
                chunks: [Data(repeating: 0x44, count: 64)]
            ),
            for: encodedURL
        )
        await self.assertNetworkError(.rateLimited) {
            _ = try await client.data(for: URLRequest(url: encodedURL), maximumBytes: 32)
        }
    }
    
    func testDownloadWritesDecodedBodyAndNeverOverwritesExistingFile() async throws {
        let directory = try self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("MoniLite.zip")
        let client = self.makeClient()
        
        let body = Data(repeating: 0x5A, count: 256)
        let firstURL = try self.assetURL(tag: "v0.2.0-\(self.makeToken())")
        UpdateTestURLProtocol.register(
            .init(
                headers: ["Content-Encoding": "gzip", "Content-Length": "24"],
                chunks: [Data(body.prefix(100)), Data(body.dropFirst(100))]
            ),
            for: firstURL
        )
        let result = try await client.download(
            for: URLRequest(url: firstURL), to: destination, maximumBytes: Int64(body.count)
        )
        XCTAssertEqual(result.fileURL, destination)
        XCTAssertEqual(result.statusCode, 200)
        XCTAssertNil(result.expectedContentLength)
        XCTAssertEqual(try Data(contentsOf: destination), body)
        XCTAssertTrue(try self.partialFiles(in: directory).isEmpty)
        
        let existing = Data("existing".utf8)
        try existing.write(to: destination)
        let secondURL = try self.assetURL(tag: "v0.2.0-\(self.makeToken())")
        UpdateTestURLProtocol.register(.init(headers: ["Content-Length": "3"], chunks: [Data("new".utf8)]), for: secondURL)
        await self.assertNetworkError(.fileWriteFailed) {
            _ = try await client.download(
                for: URLRequest(url: secondURL), to: destination, maximumBytes: 16
            )
        }
        XCTAssertEqual(try Data(contentsOf: destination), existing)
        XCTAssertTrue(try self.partialFiles(in: directory).isEmpty)
    }
    
    func testOversizedDownloadRemovesPartialFileWithoutTouchingDestination() async throws {
        let directory = try self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("MoniLite.zip")
        let url = try self.assetURL(tag: "v0.2.0-\(self.makeToken())")
        UpdateTestURLProtocol.register(
            .init(
                headers: ["Content-Encoding": "gzip", "Content-Length": "12"],
                chunks: [Data(repeating: 0x55, count: 65)]
            ),
            for: url
        )
        
        await self.assertNetworkError(.responseTooLarge) {
            _ = try await self.makeClient().download(
                for: URLRequest(url: url), to: destination, maximumBytes: 64
            )
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertTrue(try self.partialFiles(in: directory).isEmpty)
    }
    
    func testRedirectPolicyAllowsOnlyOneAssetRedirectToSignedReleaseCDN() async throws {
        let token = self.makeToken()
        let assetURL = try self.assetURL(tag: "v0.2.0-\(token)")
        let cdnURL = try self.cdnURL(token: token)
        UpdateTestURLProtocol.register(.init(statusCode: 302, redirectURL: cdnURL), for: assetURL)
        UpdateTestURLProtocol.register(.init(headers: ["Content-Length": "2"], chunks: [Data("ok".utf8)]), for: cdnURL)
        var request = URLRequest(url: assetURL)
        request.setValue("Bearer secret", forHTTPHeaderField: "Authorization")
        request.setValue("session=secret", forHTTPHeaderField: "Cookie")
        request.setValue("Basic secret", forHTTPHeaderField: "Proxy-Authorization")
        
        let response = try await self.makeClient().data(for: request, maximumBytes: 16)
        
        XCTAssertEqual(response.finalURL, cdnURL)
        XCTAssertEqual(response.data, Data("ok".utf8))
        let requests = UpdateTestURLProtocol.recordedRequests(containing: token)
        let hosts = Set(requests.compactMap { $0.url?.host })
        XCTAssertEqual(hosts, ["github.com", "release-assets.githubusercontent.com"])
        let cdnRequest = try XCTUnwrap(requests.last)
        XCTAssertEqual(cdnRequest.url, cdnURL)
        XCTAssertNil(cdnRequest.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(cdnRequest.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(cdnRequest.value(forHTTPHeaderField: "Proxy-Authorization"))
        XCTAssertEqual(cdnRequest.value(forHTTPHeaderField: "Accept-Encoding"), "identity")
    }
    
    func testAPIAndAssetRedirectsRejectForeignHostsAndSecondHops() async throws {
        let client = self.makeClient()
        
        let apiToken = self.makeToken()
        let apiURL = try self.apiURL(token: apiToken)
        let apiTarget = try self.cdnURL(token: apiToken)
        UpdateTestURLProtocol.register(.init(statusCode: 302, redirectURL: apiTarget), for: apiURL)
        UpdateTestURLProtocol.register(.init(chunks: [Data("bad".utf8)]), for: apiTarget)
        await self.assertNetworkError(.unsafeURL) {
            _ = try await client.data(for: URLRequest(url: apiURL), maximumBytes: 16)
        }
        XCTAssertEqual(UpdateTestURLProtocol.recordedRequests(containing: apiToken).compactMap { $0.url?.host }, ["api.github.com"])
        
        let foreignToken = self.makeToken()
        let foreignURL = try self.assetURL(tag: "v0.2.0-\(foreignToken)")
        let foreignTarget = try XCTUnwrap(URL(string: "https://example.com/\(foreignToken)/MoniLite.zip"))
        UpdateTestURLProtocol.register(.init(statusCode: 302, redirectURL: foreignTarget), for: foreignURL)
        await self.assertNetworkError(.unsafeURL) {
            _ = try await client.data(for: URLRequest(url: foreignURL), maximumBytes: 16)
        }
        XCTAssertEqual(UpdateTestURLProtocol.recordedRequests(containing: foreignToken).compactMap { $0.url?.host }, ["github.com"])
        
        let secondToken = self.makeToken()
        let assetURL = try self.assetURL(tag: "v0.2.0-\(secondToken)")
        let firstCDN = try XCTUnwrap(
            URL(string: "https://release-assets.githubusercontent.com/release/\(secondToken)/MoniLite.zip?sig=first")
        )
        let secondCDN = try XCTUnwrap(
            URL(string: "https://objects.githubusercontent.com/release/\(secondToken)/MoniLite.zip?sig=second")
        )
        UpdateTestURLProtocol.register(.init(statusCode: 302, redirectURL: firstCDN), for: assetURL)
        UpdateTestURLProtocol.register(.init(statusCode: 302, redirectURL: secondCDN), for: firstCDN)
        UpdateTestURLProtocol.register(.init(chunks: [Data("bad".utf8)]), for: secondCDN)
        await self.assertNetworkError(.unsafeURL) {
            _ = try await client.data(for: URLRequest(url: assetURL), maximumBytes: 16)
        }
        let secondHosts = Set(UpdateTestURLProtocol.recordedRequests(containing: secondToken).compactMap { $0.url?.host })
        XCTAssertEqual(secondHosts, ["github.com", "release-assets.githubusercontent.com"])
    }
    
    func testCancellationPreservesExistingDestinationAndRemovesPartialFiles() async throws {
        let directory = try self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("MoniLite.zip")
        let existing = Data("existing".utf8)
        try existing.write(to: destination)
        
        let token = self.makeToken()
        let url = try self.assetURL(tag: "v0.2.0-\(token)")
        UpdateTestURLProtocol.register(
            .init(headers: ["Content-Length": "16"], chunks: [Data(repeating: 0x41, count: 16)], holdOpen: true),
            for: url
        )
        let client = self.makeClient()
        let request = URLRequest(url: url)
        let task = Task {
            try await client.download(for: request, to: destination, maximumBytes: 1024)
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()
        
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(try Data(contentsOf: destination), existing)
        XCTAssertTrue(try self.partialFiles(in: directory).isEmpty)
    }
    
    private func makeClient() -> URLSessionUpdateNetworkClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [UpdateTestURLProtocol.self]
        return URLSessionUpdateNetworkClient(configuration: configuration, timeout: 2)
    }
    
    private func makeToken() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }
    
    private func apiURL(token: String) throws -> URL {
        try XCTUnwrap(URL(string: "https://api.github.com/repos/DPCau/moni-lite/releases?nonce=\(token)"))
    }
    
    private func assetURL(tag: String) throws -> URL {
        try XCTUnwrap(URL(string: "https://github.com/DPCau/moni-lite/releases/download/\(tag)/MoniLite.zip"))
    }
    
    private func cdnURL(token: String) throws -> URL {
        try XCTUnwrap(
            URL(string: "https://release-assets.githubusercontent.com/release/\(token)/MoniLite.zip?sp=r&sig=\(token)")
        )
    }
    
    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("monilite-network-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }
    
    private func partialFiles(in directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".partial") }
    }
    
    private func assertNetworkError(
        _ expected: UpdateNetworkError,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch let error as UpdateNetworkError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("Unexpected error: \(error)", file: file, line: line)
        }
    }
}

private final class UpdateTestURLProtocol: URLProtocol {
    struct Response {
        var statusCode = 200
        var headers: [String: String] = [:]
        var chunks: [Data] = []
        var redirectURL: URL?
        var holdOpen = false
    }
    
    private static let routeLock = NSLock()
    private static var routes: [String: Response] = [:]
    private static var recordedRequests: [URLRequest] = []
    private let stateLock = NSLock()
    private var stopped = false
    private var finished = false
    
    static func register(_ response: Response, for url: URL) {
        self.routeLock.lock()
        self.routes[url.absoluteString] = response
        self.routeLock.unlock()
    }
    
    static func recordedRequests(containing token: String) -> [URLRequest] {
        self.routeLock.lock()
        defer { self.routeLock.unlock() }
        return self.recordedRequests.filter { ($0.url?.absoluteString ?? "").contains(token) }
    }
    
    override static func canInit(with request: URLRequest) -> Bool {
        true
    }
    
    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }
    
    override func startLoading() {
        guard let url = self.request.url else {
            self.finish(with: URLError(.badURL))
            return
        }
        Self.routeLock.lock()
        Self.recordedRequests.append(self.request)
        let response = Self.routes[url.absoluteString]
        Self.routeLock.unlock()
        guard let response else {
            self.finish(with: URLError(.resourceUnavailable))
            return
        }
        if let redirectURL = response.redirectURL {
            var headers = response.headers
            headers["Location"] = redirectURL.absoluteString
            guard let http = HTTPURLResponse(
                url: url, statusCode: response.statusCode, httpVersion: "HTTP/1.1", headerFields: headers
            ) else {
                self.finish(with: URLError(.badServerResponse))
                return
            }
            var redirected = self.request
            redirected.url = redirectURL
            self.client?.urlProtocol(self, wasRedirectedTo: redirected, redirectResponse: http)
            return
        }
        guard let http = HTTPURLResponse(
            url: url, statusCode: response.statusCode, httpVersion: "HTTP/1.1", headerFields: response.headers
        ) else {
            self.finish(with: URLError(.badServerResponse))
            return
        }
        self.client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        for chunk in response.chunks {
            self.client?.urlProtocol(self, didLoad: chunk)
        }
        if response.holdOpen {
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self else {
                    return
                }
                self.stateLock.lock()
                let stopped = self.stopped
                self.stateLock.unlock()
                if !stopped {
                    self.finish(with: URLError(.timedOut))
                }
            }
        } else {
            self.finish()
        }
    }
    
    override func stopLoading() {
        self.stateLock.lock()
        self.stopped = true
        self.stateLock.unlock()
    }
    
    private func finish(with error: Error? = nil) {
        self.stateLock.lock()
        guard !self.stopped, !self.finished else {
            self.stateLock.unlock()
            return
        }
        self.finished = true
        self.stateLock.unlock()
        if let error {
            self.client?.urlProtocol(self, didFailWithError: error)
        } else {
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }
}
