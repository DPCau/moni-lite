//
//  AppUpdater.swift
//  Moni Lite
//

import AppKit
import Foundation

enum UpdateFailure: Error, Equatable {
    case network, rateLimited, invalidResponse, unsafeURL, responseTooLarge, sizeMismatch
    case hashNotProvided, invalidChecksum, hashMismatch, untrustedRelease
    case invalidArchive, invalidBundle, invalidSignature, fileSystem, unknown
}

enum UpdateState: Equatable {
    case idle
    case checking
    case upToDate(SemanticVersion)
    case available(UpdateRelease)
    case downloading(UpdateRelease)
    case verifying(UpdateRelease)
    case verified(UpdateRelease, appURL: URL, signature: CodeSignatureKind)
    case installing(UpdateRelease)
    case failed(UpdateFailure)
    
    var isBusy: Bool {
        switch self {
        case .checking, .downloading, .verifying, .installing: return true
        default: return false
        }
    }
}

@MainActor
final class AppUpdater {
    // Settings windows can be closed while downloading. Keep just one operation per app.
    static let shared = AppUpdater()
    static let defaultReleasesURL = URL(string: "https://api.github.com/repos/DPCau/moni-lite/releases?per_page=100")!
    static let maximumReleaseListBytes: Int64 = 4 * 1024 * 1024
    static let maximumChecksumBytes: Int64 = 64 * 1024
    nonisolated static let maximumArchiveBytes: Int64 = 128 * 1024 * 1024
    
    let currentVersion: SemanticVersion
    let includesPreviews: Bool
    private let releasesURL: URL
    private let cacheRoot: URL
    private let publicKey: Data?
    private let networkClient: UpdateNetworkClient
    private let packageVerifier: UpdatePackageVerifying
    private let fileRevealer: (URL) -> Void
    private let installer: UpdateInstalling
    private var operationTask: Task<Void, Never>?
    private var download: UpdateDownload?
    private(set) var installationUnavailable = false
    private(set) var state: UpdateState = .idle {
        didSet { self.onStateChange?(self.state) }
    }
    var onStateChange: ((UpdateState) -> Void)?
    var verifiedDigest: String? { self.download?.proof.sha256 }
    
    init(
        currentVersion: SemanticVersion? = nil,
        includesPreviews: Bool = Bundle.main.object(forInfoDictionaryKey: "MoniLiteUpdateChannel") as? String == "preview",
        releasesURL: URL? = nil,
        cacheRoot: URL? = nil,
        publicKey: Data? = ReleaseProof.pinnedKey,
        networkClient: UpdateNetworkClient = URLSessionUpdateNetworkClient(),
        packageVerifier: UpdatePackageVerifying = UpdatePackageVerifier(),
        installer: UpdateInstalling = UpdateInstaller(),
        fileRevealer: @escaping (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    ) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        self.currentVersion = currentVersion ?? version.flatMap(SemanticVersion.init) ?? SemanticVersion("0.0.0")!
        self.includesPreviews = includesPreviews || self.currentVersion.isPrerelease
        self.releasesURL = releasesURL ?? Self.defaultReleasesURL
        self.cacheRoot = cacheRoot ?? UpdateDownload.cacheRoot
        self.publicKey = publicKey
        self.networkClient = networkClient
        self.packageVerifier = packageVerifier
        self.installer = installer
        self.fileRevealer = fileRevealer
    }
    
    func checkForUpdates() {
        guard self.operationTask == nil, !self.state.isBusy else { return }
        self.operationTask = Task {
            defer { self.operationTask = nil }
            await self.checkForUpdatesNow()
        }
    }
    
    func downloadUpdate() {
        guard self.operationTask == nil, case .available(let release) = self.state else { return }
        self.operationTask = Task {
            defer { self.operationTask = nil }
            await self.downloadUpdateNow(release)
        }
    }
    
    func cancel() {
        if case .installing = self.state { return }
        self.operationTask?.cancel()
    }
    
    func checkForUpdatesNow() async {
        guard !self.state.isBusy else { return }
        guard !Task.isCancelled else { return }
        self.state = .checking
        let previous = self.download?.id
        let root = self.cacheRoot
        self.download = nil
        self.installationUnavailable = false
        do {
            await Task.detached(priority: .utility) { UpdateDownload.prune(in: root, previous: previous) }.value
            try Task.checkCancellation()
            try UpdateURLPolicy.validateReleasesList(self.releasesURL)
            let request = Self.request(url: self.releasesURL, accept: "application/vnd.github+json")
            let response = try await self.networkClient.data(for: request, maximumBytes: Self.maximumReleaseListBytes)
            try Task.checkCancellation()
            try UpdateURLPolicy.validateReleasesList(response.finalURL)
            try Self.validateResponse(response, maximumBytes: Self.maximumReleaseListBytes)
            let releases = try JSONDecoder().decode([GitHubRelease].self, from: response.data)
            let latest = UpdateReleaseSelector.latestUpdate(
                from: releases, currentVersion: self.currentVersion, includesPreviews: self.includesPreviews
            )
            self.state = latest.map(UpdateState.available) ?? .upToDate(self.currentVersion)
        } catch {
            self.state = Task.isCancelled ? .idle : .failed(Self.failure(from: error))
        }
    }
    
    @discardableResult
    func downloadUpdateNow(_ release: UpdateRelease) async -> Bool {
        guard case .available(let selected) = self.state, selected == release, release.version > self.currentVersion else { return false }
        guard !Task.isCancelled else { return false }
        self.state = .downloading(release)
        var directory: URL?
        do {
            let zipURL = try Self.assetURL(release.zipAsset, tag: release.tagName, maximum: Self.maximumArchiveBytes)
            let proof = try await self.loadProof(for: release)
            try Task.checkCancellation()
            let item = UpdateDownload(id: UUID(), proof: proof)
            let folder = item.directory(in: self.cacheRoot)
            try FileManager.default.createDirectory(at: self.cacheRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let root = try self.cacheRoot.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            guard root.isDirectory == true, root.isSymbolicLink != true else { throw UpdateFailure.fileSystem }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            directory = folder
            let archiveURL = folder.appendingPathComponent("MoniLite.zip")
            let file = try await self.networkClient.download(
                for: Self.request(url: zipURL), to: archiveURL, maximumBytes: proof.size
            )
            try Task.checkCancellation()
            try Self.validateFinalAssetURL(file.finalURL, asset: release.zipAsset, tag: release.tagName)
            try Self.validateStatus(file.statusCode)
            guard file.fileURL.standardizedFileURL == archiveURL.standardizedFileURL else { throw UpdateFailure.fileSystem }
            if let length = file.expectedContentLength, length != proof.size { throw UpdateFailure.sizeMismatch }
            
            self.state = .verifying(release)
            try await Task.detached(priority: .userInitiated) {
                try proof.verifyArchive(archiveURL)
                try item.recordOrigin(on: archiveURL)
            }.value
            try Task.checkCancellation()
            let package = try await self.packageVerifier.verify(
                archiveURL: archiveURL, destinationDirectory: folder, expectedVersion: release.version
            )
            try Task.checkCancellation()
            guard Self.isLocalApp(package.appURL, within: folder), package.signature.isAllowedForManualInstallation else {
                throw UpdateFailure.invalidSignature
            }
            try item.recordOrigin(on: package.appURL)
            self.download = item
            self.state = .verified(release, appURL: package.appURL, signature: package.signature)
            return true
        } catch {
            if let directory { try? FileManager.default.removeItem(at: directory) }
            self.state = Task.isCancelled ? .available(release) : .failed(Self.failure(from: error))
            return false
        }
    }
    
    private func loadProof(for release: UpdateRelease) async throws -> ReleaseProof {
        guard let checksum = release.checksumAsset else { throw UpdateFailure.hashNotProvided }
        let data = try await self.metadata(checksum, tag: release.tagName, maximum: Self.maximumChecksumBytes)
        let digest = try ChecksumManifest(data: data).sha256(for: "MoniLite.zip")
        guard let asset = release.signatureAsset, asset.size == 64 else { throw UpdateFailure.untrustedRelease }
        let signature = try await self.metadata(asset, tag: release.tagName, maximum: 64)
        let proof = ReleaseProof(tag: release.tagName, size: release.assetSize, sha256: digest, signature: signature)
        try proof.authenticate(using: self.publicKey, version: release.version)
        return proof
    }
    
    private func metadata(_ asset: UpdateAsset, tag: String, maximum: Int64) async throws -> Data {
        try Task.checkCancellation()
        let url = try Self.assetURL(asset, tag: tag, maximum: maximum)
        let result = try await self.networkClient.data(for: Self.request(url: url), maximumBytes: maximum)
        try Self.validateFinalAssetURL(result.finalURL, asset: asset, tag: tag)
        try Self.validateResponse(result, maximumBytes: maximum)
        guard result.data.count == asset.size, (result.expectedContentLength ?? asset.size) == asset.size else {
            throw UpdateFailure.sizeMismatch
        }
        return result.data
    }
    
    var verifiedAppURL: URL? {
        guard case .verified(_, let appURL, _) = self.state, let download = self.download,
              Self.isLocalApp(appURL, within: download.directory(in: self.cacheRoot)) else { return nil }
        return appURL
    }
    
    var canInstall: Bool {
        !self.installationUnavailable && self.verifiedAppURL != nil && self.installer.isAvailable
    }
    
    func installAndRestart() {
        guard self.canInstall, case .verified(let release, _, _) = self.state, let download = self.download else { return }
        let previous = self.state
        self.state = .installing(release)
        self.operationTask = Task {
            defer { self.operationTask = nil }
            do {
                try await self.installer.start(download)
            } catch {
                self.installationUnavailable = true
                self.state = previous
            }
        }
    }
    
    @discardableResult
    func revealVerifiedAppInFinder() -> Bool {
        guard let appURL = self.verifiedAppURL else { return false }
        self.fileRevealer(appURL)
        return true
    }
    
    private static func isLocalApp(_ url: URL, within directory: URL) -> Bool {
        guard url.isFileURL, url.lastPathComponent == "MoniLite.app",
              url.resolvingSymlinksInPath().path.hasPrefix(directory.resolvingSymlinksInPath().path + "/"),
              let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }
    
    private static func assetURL(_ asset: UpdateAsset, tag: String, maximum: Int64) throws -> URL {
        guard let url = URL(string: asset.downloadURLString) else { throw UpdateFailure.unsafeURL }
        try UpdateURLPolicy.validateAsset(url, tag: tag, name: asset.name)
        guard asset.size > 0 else { throw UpdateFailure.sizeMismatch }
        guard asset.size <= maximum else { throw UpdateFailure.responseTooLarge }
        return url
    }
    
    private static func validateFinalAssetURL(_ url: URL, asset: UpdateAsset, tag: String) throws {
        if url.host?.lowercased() == "github.com" {
            try UpdateURLPolicy.validateAsset(url, tag: tag, name: asset.name)
        } else {
            try UpdateURLPolicy.validateCDN(url)
        }
    }
    
    private static func request(url: URL, accept: String = "application/octet-stream") -> URLRequest {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("MoniLite", forHTTPHeaderField: "User-Agent")
        return request
    }
    
    private static func validateResponse(_ response: UpdateHTTPResponse, maximumBytes: Int64) throws {
        try Self.validateStatus(response.statusCode)
        guard response.data.count <= maximumBytes, (response.expectedContentLength ?? 0) <= maximumBytes else {
            throw UpdateFailure.responseTooLarge
        }
    }
    
    private static func validateStatus(_ status: Int) throws {
        if status == 403 || status == 429 { throw UpdateFailure.rateLimited }
        guard status == 200 else { throw UpdateFailure.invalidResponse }
    }
    
    private static func failure(from error: Error) -> UpdateFailure {
        if let failure = error as? UpdateFailure { return failure }
        if error is UpdateURLValidationError { return .unsafeURL }
        if let networkError = error as? UpdateNetworkError {
            switch networkError {
            case .invalidResponse: return .invalidResponse
            case .unsafeURL: return .unsafeURL
            case .responseTooLarge: return .responseTooLarge
            case .sizeMismatch: return .sizeMismatch
            case .fileWriteFailed: return .fileSystem
            case .rateLimited: return .rateLimited
            }
        }
        if let checksumError = error as? ChecksumManifestError {
            if case .missingEntry = checksumError { return .hashNotProvided }
            return .invalidChecksum
        }
        if let bundleError = error as? BundleVerificationError {
            return bundleError == .invalidSignature ? .invalidSignature : .invalidBundle
        }
        if error is ZipSafetyError || error is ProcessRunningError { return .invalidArchive }
        if error is DecodingError { return .invalidResponse }
        if error is URLError { return .network }
        if error is CocoaError { return .fileSystem }
        return .unknown
    }
}
