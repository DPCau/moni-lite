//
//  AppUpdater.swift
//  Stats
//
//  User-initiated in-app update checking, bounded download, and verification orchestration.
//

import AppKit
import Foundation

enum UpdateFailure: Error, Equatable {
    case network
    case invalidResponse
    case unsafeURL
    case responseTooLarge
    case sizeMismatch
    case hashNotProvided
    case invalidChecksum
    case hashMismatch
    case invalidArchive
    case invalidBundle
    case invalidSignature
    case fileSystem
    case unknown
}

enum UpdateState: Equatable {
    case idle
    case checking
    case upToDate(SemanticVersion)
    case available(UpdateRelease)
    case downloading(UpdateRelease)
    case verifying(UpdateRelease)
    case verified(UpdateRelease, appURL: URL, signature: CodeSignatureKind)
    case failed(UpdateFailure)

    var isBusy: Bool {
        switch self {
        case .checking, .downloading, .verifying:
            return true
        case .idle, .upToDate, .available, .verified, .failed:
            return false
        }
    }

    var verifiedAppURL: URL? {
        if case .verified(_, let appURL, _) = self {
            return appURL
        }
        return nil
    }
}

@MainActor
final class AppUpdater {
    static let defaultReleasesURL = URL(string: "https://api.github.com/repos/DPCau/moni-lite/releases?per_page=30")!
    static let maximumReleaseListBytes: Int64 = 2 * 1024 * 1024
    static let maximumChecksumBytes: Int64 = 1024 * 1024
    static let maximumArchiveBytes: Int64 = 500 * 1024 * 1024

    let currentVersion: SemanticVersion
    let currentVersionString: String
    let releasesURL: URL
    let cacheRoot: URL

    private(set) var state: UpdateState = .idle {
        didSet {
            self.onStateChange?(self.state)
        }
    }

    var onStateChange: ((UpdateState) -> Void)?

    private let networkClient: UpdateNetworkClient
    private let packageVerifier: UpdatePackageVerifying
    private let fileManager: FileManager
    private let fileRevealer: (URL) -> Void
    private var operationTask: Task<Void, Never>?

    init(
        currentVersion: SemanticVersion? = nil,
        currentVersionString: String? = nil,
        releasesURL: URL? = nil,
        cacheRoot: URL? = nil,
        networkClient: UpdateNetworkClient = URLSessionUpdateNetworkClient(),
        packageVerifier: UpdatePackageVerifying = UpdatePackageVerifier(),
        fileManager: FileManager = .default,
        fileRevealer: @escaping (URL) -> Void = { url in
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    ) {
        self.currentVersion = currentVersion ?? Self.bundleVersion()
        self.currentVersionString = currentVersionString ?? Self.bundleVersionString()
        self.releasesURL = releasesURL ?? Self.defaultReleasesURL
        self.cacheRoot = cacheRoot ?? Self.defaultCacheRoot(fileManager: fileManager)
        self.networkClient = networkClient
        self.packageVerifier = packageVerifier
        self.fileManager = fileManager
        self.fileRevealer = fileRevealer
    }

    static func bundleVersion() -> SemanticVersion {
        let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        return SemanticVersion(raw) ?? SemanticVersion(major: 0, minor: 0, patch: 0)!
    }

    static func bundleVersionString() -> String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    static func defaultCacheRoot(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fileManager.temporaryDirectory
        return base
            .appendingPathComponent("com.dpcau.monilite", isDirectory: true)
            .appendingPathComponent("Updates", isDirectory: true)
    }

    func checkForUpdates() {
        guard !self.state.isBusy else { return }
        self.operationTask?.cancel()
        self.operationTask = Task { [weak self] in
            await self?.checkForUpdatesNow()
        }
    }

    func downloadUpdate() {
        guard case .available(let release) = self.state else { return }
        self.operationTask?.cancel()
        self.operationTask = Task { [weak self] in
            await self?.downloadUpdateNow(release)
        }
    }

    func checkForUpdatesNow() async {
        guard !self.state.isBusy else { return }
        self.state = .checking

        do {
            try UpdateURLPolicy.validate(self.releasesURL)
            let request = Self.request(url: self.releasesURL, accept: "application/vnd.github+json")
            let response = try await self.networkClient.data(
                for: request,
                maximumBytes: Self.maximumReleaseListBytes
            )
            try Self.validateHTTPResponse(response, maximumBytes: Self.maximumReleaseListBytes)
            let releases = try JSONDecoder().decode([GitHubRelease].self, from: response.data)
            if let release = UpdateReleaseSelector.latestUpdate(from: releases, currentVersion: self.currentVersion) {
                self.state = .available(release)
            } else {
                self.state = .upToDate(self.currentVersion)
            }
        } catch {
            self.state = .failed(Self.failure(from: error))
        }
    }

    @discardableResult
    func downloadUpdateNow(_ release: UpdateRelease) async -> Bool {
        guard case .available = self.state else { return false }
        self.state = .downloading(release)

        var operationDirectory: URL?
        do {
            guard let zipURL = URL(string: release.zipAsset.downloadURLString) else {
                throw UpdateFailure.unsafeURL
            }
            try UpdateURLPolicy.validate(zipURL)
            guard release.zipAsset.size > 0 else {
                throw UpdateFailure.sizeMismatch
            }
            guard release.zipAsset.size <= Self.maximumArchiveBytes else {
                throw UpdateFailure.responseTooLarge
            }
            guard let checksumAsset = release.checksumAsset else {
                throw UpdateFailure.hashNotProvided
            }
            guard checksumAsset.size > 0 else {
                throw UpdateFailure.invalidChecksum
            }
            guard checksumAsset.size <= Self.maximumChecksumBytes else {
                throw UpdateFailure.responseTooLarge
            }
            guard let checksumURL = URL(string: checksumAsset.downloadURLString) else {
                throw UpdateFailure.unsafeURL
            }
            try UpdateURLPolicy.validate(checksumURL)

            let directory = try self.makeOperationDirectory(for: release)
            operationDirectory = directory

            let checksumRequest = Self.request(url: checksumURL, accept: "application/octet-stream")
            let checksumResponse = try await self.networkClient.data(
                for: checksumRequest,
                maximumBytes: Self.maximumChecksumBytes
            )
            try Self.validateHTTPResponse(
                checksumResponse,
                maximumBytes: Self.maximumChecksumBytes,
                expectedSize: checksumAsset.size
            )
            let manifest = try ChecksumManifest(data: checksumResponse.data)
            let expectedDigest: String
            do {
                expectedDigest = try manifest.sha256(for: release.zipAsset.name)
            } catch ChecksumManifestError.missingEntry {
                throw UpdateFailure.hashNotProvided
            }

            let archiveURL = directory.appendingPathComponent(release.zipAsset.name, isDirectory: false)
            let archiveRequest = Self.request(url: zipURL, accept: "application/octet-stream")
            let downloaded = try await self.networkClient.download(
                for: archiveRequest,
                to: archiveURL,
                maximumBytes: Self.maximumArchiveBytes
            )
            try Self.validateDownload(
                downloaded,
                expectedURL: archiveURL,
                expectedSize: release.zipAsset.size,
                maximumBytes: Self.maximumArchiveBytes
            )

            let actualDigest = try await Task.detached(priority: .userInitiated) {
                try SHA256Hasher.hexDigest(ofFileAt: archiveURL)
            }.value
            guard actualDigest.lowercased() == expectedDigest.lowercased() else {
                throw UpdateFailure.hashMismatch
            }

            self.state = .verifying(release)
            let verifiedPackage = try await self.packageVerifier.verify(
                archiveURL: archiveURL,
                destinationDirectory: directory,
                expectedVersion: release.version
            )
            guard self.isValidVerifiedAppURL(verifiedPackage.appURL, within: directory),
                  verifiedPackage.signature.isAllowedForManualInstallation else {
                throw UpdateFailure.invalidSignature
            }

            try? self.fileManager.removeItem(at: archiveURL)
            self.state = .verified(
                release,
                appURL: verifiedPackage.appURL,
                signature: verifiedPackage.signature
            )
            return true
        } catch {
            if let operationDirectory {
                try? self.fileManager.removeItem(at: operationDirectory)
            }
            self.state = .failed(Self.failure(from: error))
            return false
        }
    }

    var verifiedAppURL: URL? {
        guard case .verified(_, let appURL, _) = self.state,
              self.isVerifiedAppURLInCache(appURL) else {
            return nil
        }
        return appURL
    }

    @discardableResult
    func revealVerifiedAppInFinder() -> Bool {
        guard let appURL = self.verifiedAppURL else { return false }
        self.fileRevealer(appURL)
        return true
    }

    private func makeOperationDirectory(for release: UpdateRelease) throws -> URL {
        let cacheRoot = self.cacheRoot.standardizedFileURL
        let directory = cacheRoot.appendingPathComponent(
            "update-\(release.version.description)-\(UUID().uuidString)",
            isDirectory: true
        )
        do {
            try self.fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw UpdateFailure.fileSystem
        }
        return directory
    }

    private func isValidVerifiedAppURL(_ appURL: URL, within directory: URL) -> Bool {
        let directoryPath = directory.standardizedFileURL.path
        let appPath = appURL.standardizedFileURL.path
        guard appURL.lastPathComponent == "MoniLite.app",
              appPath.hasPrefix(directoryPath + "/") else {
            return false
        }
        guard let values = try? appURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
            return false
        }
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    private func isVerifiedAppURLInCache(_ appURL: URL) -> Bool {
        let cachePath = self.cacheRoot.standardizedFileURL.path
        let appPath = appURL.standardizedFileURL.path
        guard appURL.lastPathComponent == "MoniLite.app",
              appPath.hasPrefix(cachePath + "/"),
              self.fileManager.fileExists(atPath: appURL.path),
              let values = try? appURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
            return false
        }
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    private static func request(url: URL, accept: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("MoniLite", forHTTPHeaderField: "User-Agent")
        return request
    }

    private static func validateHTTPResponse(
        _ response: UpdateHTTPResponse,
        maximumBytes: Int64,
        expectedSize: Int64? = nil
    ) throws {
        do {
            try UpdateURLPolicy.validate(response.finalURL)
        } catch {
            throw UpdateFailure.unsafeURL
        }
        guard (200...299).contains(response.statusCode) else {
            throw UpdateFailure.invalidResponse
        }
        guard Int64(response.data.count) <= maximumBytes else {
            throw UpdateFailure.responseTooLarge
        }
        if let expectedContentLength = response.expectedContentLength {
            guard expectedContentLength <= maximumBytes else {
                throw UpdateFailure.responseTooLarge
            }
            if let expectedSize, expectedContentLength != expectedSize {
                throw UpdateFailure.sizeMismatch
            }
        }
        if let expectedSize, Int64(response.data.count) != expectedSize {
            throw UpdateFailure.sizeMismatch
        }
    }

    private static func validateDownload(
        _ download: UpdateDownloadedFile,
        expectedURL: URL,
        expectedSize: Int64,
        maximumBytes: Int64
    ) throws {
        do {
            try UpdateURLPolicy.validate(download.finalURL)
        } catch {
            throw UpdateFailure.unsafeURL
        }
        guard (200...299).contains(download.statusCode) else {
            throw UpdateFailure.invalidResponse
        }
        guard download.fileURL.standardizedFileURL == expectedURL.standardizedFileURL else {
            throw UpdateFailure.fileSystem
        }
        if let expectedContentLength = download.expectedContentLength {
            guard expectedContentLength <= maximumBytes else {
                throw UpdateFailure.responseTooLarge
            }
            guard expectedContentLength == expectedSize else {
                throw UpdateFailure.sizeMismatch
            }
        }
        guard let values = try? download.fileURL.resourceValues(
            forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        ),
        values.isRegularFile == true,
        values.isSymbolicLink != true,
        let fileSize = values.fileSize,
        fileSize > 0 else {
            throw UpdateFailure.fileSystem
        }
        guard Int64(fileSize) == expectedSize else {
            throw UpdateFailure.sizeMismatch
        }
        guard Int64(fileSize) <= maximumBytes else {
            throw UpdateFailure.responseTooLarge
        }
    }

    private static func failure(from error: Error) -> UpdateFailure {
        if let failure = error as? UpdateFailure {
            return failure
        }
        if error is UpdateURLValidationError {
            return .unsafeURL
        }
        if let networkError = error as? UpdateNetworkError {
            switch networkError {
            case .invalidResponse:
                return .invalidResponse
            case .unsafeURL:
                return .unsafeURL
            case .responseTooLarge:
                return .responseTooLarge
            case .sizeMismatch:
                return .sizeMismatch
            case .fileWriteFailed:
                return .fileSystem
            }
        }
        if let checksumError = error as? ChecksumManifestError {
            switch checksumError {
            case .missingEntry:
                return .hashNotProvided
            case .invalidUTF8, .conflictingEntry:
                return .invalidChecksum
            }
        }
        if let bundleError = error as? BundleVerificationError {
            return bundleError == .invalidSignature ? .invalidSignature : .invalidBundle
        }
        if error is ZipSafetyError || error is ProcessRunningError {
            return .invalidArchive
        }
        if error is DecodingError {
            return .invalidResponse
        }
        if error is URLError {
            return .network
        }
        return .fileSystem
    }
}
