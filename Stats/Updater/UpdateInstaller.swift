//
//  UpdateInstaller.swift
//  Moni Lite
//

import AppKit
import CoreServices
import Darwin
import Foundation

// IPC carries no file paths. Both instances derive the cache location from a UUID
// and the only possible replacement target is their own installed bundle.
struct UpdateDownload: Codable {
    let id: UUID
    let proof: ReleaseProof
    
    static var cacheRoot: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        return base.appendingPathComponent("com.dpcau.monilite/Updates", isDirectory: true)
    }
    
    // A streamed URLSession response written with FileHandle is not a browser
    // download. Record its public origin, never the temporary signed CDN URL.
    func recordOrigin(on url: URL) throws {
        guard let source = URL(string: "https://github.com/DPCau/moni-lite/releases/download/\(self.proof.tag)/MoniLite.zip"),
              let release = URL(string: "https://github.com/DPCau/moni-lite/releases/tag/\(self.proof.tag)") else {
            throw UpdateFailure.unsafeURL
        }
        if try url.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil { return }
        let properties: [String: Any] = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
            kLSQuarantineDataURLKey as String: source,
            kLSQuarantineOriginURLKey as String: release
        ]
        try (url as NSURL).setResourceValue(properties, forKey: .quarantinePropertiesKey)
    }
    
    // Discard only our own UUID-named cache directories. Do not delete a
    // manually opened copy of the app or a different process's recent download.
    static func prune(in root: URL, previous: UUID?, now: Date = Date()) {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard let base = try? root.resourceValues(forKeys: keys), base.isDirectory == true, base.isSymbolicLink != true,
              let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys)) else { return }
        let installed = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        for directory in entries {
            let name = directory.lastPathComponent
            guard let id = UUID(uuidString: String(name.dropFirst(7))), name == "update-" + id.uuidString,
                  let values = try? directory.resourceValues(forKeys: keys), values.isDirectory == true, values.isSymbolicLink != true,
                  let changed = values.contentModificationDate,
                  id == previous || now.timeIntervalSince(changed) > 24 * 60 * 60,
                  !installed.hasPrefix(directory.resolvingSymlinksInPath().path + "/") else { continue }
            try? fm.removeItem(at: directory)
        }
    }
    
    func directory(in root: URL) -> URL {
        root.appendingPathComponent("update-" + self.id.uuidString, isDirectory: true)
    }
}

protocol UpdateInstalling {
    var isAvailable: Bool { get }
    @MainActor func start(_ item: UpdateDownload) async throws
}

struct UpdateInstaller: UpdateInstalling {
    private static let workerFlag = "--monilite-install-update"
    static let rolledBackFlag = "--monilite-update-restored"
    
    var isAvailable: Bool {
        let fm = FileManager.default
        let app = Bundle.main.bundleURL
        let locations = fm.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask])
        return Bundle.main.bundleIdentifier == AppBundleVerifier.expectedBundleIdentifier &&
            Bundle.main.object(forInfoDictionaryKey: "MoniLiteUpdateChannel") as? String == "preview" &&
            app.lastPathComponent == "MoniLite.app" &&
            app.resolvingSymlinksInPath().path == app.path &&
            locations.contains { $0.standardizedFileURL.path == app.deletingLastPathComponent().path } &&
            fm.isWritableFile(atPath: app.deletingLastPathComponent().path) && geteuid() != 0
    }
    
    // Run the already-installed executable without mounting modules. Keep the
    // parent alive until its worker has staged and authenticated the whole update.
    @MainActor
    func start(_ item: UpdateDownload) async throws {
        guard self.isAvailable, let executable = Bundle.main.executableURL else { throw UpdateFailure.fileSystem }
        let process = Process()
        let pipe = Pipe()
        process.executableURL = executable
        process.arguments = [Self.workerFlag, try JSONEncoder().encode(item).base64EncodedString()]
        process.standardOutput = pipe
        try process.run()
        let ready = await Task.detached(priority: .userInitiated) {
            let handle = pipe.fileHandleForReading
            defer { try? handle.close() }
            var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&descriptor, 1, 180_000) > 0 else { return false }
            return (try? handle.read(upToCount: 1)) == Data([1])
        }.value
        guard ready, process.isRunning else {
            if process.isRunning { process.terminate() }
            throw UpdateFailure.fileSystem
        }
        NSApplication.shared.terminate(nil)
    }
    
    @MainActor
    static func runWorkerIfRequested() {
        let arguments = CommandLine.arguments
        guard arguments.dropFirst().first == self.workerFlag else { return }
        let parent = getppid()
        guard arguments.count == 3, self.init().isAvailable,
              let caller = NSRunningApplication(processIdentifier: parent),
              caller.executableURL == Bundle.main.executableURL,
              let data = Data(base64Encoded: arguments[2]),
              let item = try? JSONDecoder().decode(UpdateDownload.self, from: data) else {
            exit(EXIT_FAILURE)
        }
        
        Task { @MainActor in
            do {
                try await self.runWorker(item, parent: parent)
                exit(EXIT_SUCCESS)
            } catch {
                NSLog("Moni Lite could not complete the update: %@", String(describing: error))
                exit(EXIT_FAILURE)
            }
        }
        // LaunchServices needs the main run loop but not a second NSApplication.
        let port = Port()
        RunLoop.main.add(port, forMode: .default)
        RunLoop.main.run()
        exit(EXIT_FAILURE)
    }
    
    @MainActor
    private static func runWorker(_ item: UpdateDownload, parent: pid_t) async throws {
        let app = Bundle.main.bundleURL
        let original = try UpdateTransaction.identity(app)
        let fm = FileManager.default
        let staging = app.deletingLastPathComponent().appendingPathComponent(".monilite-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var preserveBackup = false
        defer {
            if !preserveBackup { try? fm.removeItem(at: staging) }
        }
        let prepared = try await self.prepare(item, in: staging)
        let transaction = try UpdateTransaction(installed: app, staged: prepared.appURL)
        guard getppid() == parent, transaction.original == original else { throw UpdateFailure.fileSystem }
        try FileHandle.standardOutput.write(contentsOf: Data([1]))
        try FileHandle.standardOutput.close()
        for _ in 0..<300 where getppid() == parent {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard getppid() != parent else { throw UpdateFailure.fileSystem }
        
        do {
            try transaction.exchange()
        } catch {
            if (try? UpdateTransaction.identity(app)) == original {
                _ = await self.launch(app, restored: true)
            }
            throw error
        }
        // Once exchanged, never discard the backup on an ambiguous launch or a
        // failed rollback. Only delete our private directory on a known outcome.
        preserveBackup = true
        switch await self.launch(app, restored: false) {
        case .started:
            preserveBackup = false
            try? fm.removeItem(at: item.directory(in: UpdateDownload.cacheRoot))
        case .failed:
            try transaction.restore()
            preserveBackup = false
            _ = await self.launch(app, restored: true)
        case .uncertain:
            NSWorkspace.shared.activateFileViewerSelecting([prepared.appURL])
        }
    }
    
    private static func prepare(_ item: UpdateDownload, in directory: URL) async throws -> VerifiedPackage {
        guard let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let version = SemanticVersion(current), let update = SemanticVersion(item.proof.tag),
              update > version, item.proof.size <= AppUpdater.maximumArchiveBytes else {
            throw UpdateFailure.invalidBundle
        }
        try item.proof.authenticate(using: ReleaseProof.pinnedKey, version: update)
        let source = item.directory(in: UpdateDownload.cacheRoot).appendingPathComponent("MoniLite.zip")
        let copy = directory.appendingPathComponent("MoniLite.zip")
        // Never install the extracted copy exposed in Finder. Verify a fresh,
        // private copy of the signed archive immediately before unpacking.
        try FileManager.default.copyItem(at: source, to: copy)
        try item.proof.verifyArchive(copy)
        let package = try await UpdatePackageVerifier().verify(
            archiveURL: copy, destinationDirectory: directory, expectedVersion: update
        )
        guard package.signature.isAllowedForManualInstallation else { throw UpdateFailure.invalidSignature }
        if try copy.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil {
            try item.recordOrigin(on: package.appURL)
        }
        return package
    }
    
    private enum LaunchResult {
        case started, failed, uncertain
    }
    
    @MainActor
    private static func launch(_ app: URL, restored: Bool) async -> LaunchResult {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = restored ? [self.rolledBackFlag] : []
        let launched: NSRunningApplication? = await withCheckedContinuation { completion in
            NSWorkspace.shared.openApplication(at: app, configuration: configuration) { running, _ in
                completion.resume(returning: running)
            }
        }
        guard let running = launched else { return .failed }
        guard running.bundleURL?.standardizedFileURL.path == app.standardizedFileURL.path else { return .uncertain }
        do {
            for _ in 0..<150 {
                if running.isTerminated { return .failed }
                if running.isFinishedLaunching {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    return running.isTerminated ? .failed : .started
                }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            return .uncertain
        } catch {
            return .failed
        }
    }
}

// Both directories are on the application volume. RENAME_SWAP leaves the live
// path intact when it cannot exchange them, including on unsupported volumes.
struct UpdateTransaction {
    let installed: URL
    let staged: URL
    let original: Identity
    private let replacement: Identity
    
    struct Identity: Equatable {
        let device: dev_t
        let inode: ino_t
    }
    
    init(installed: URL, staged: URL) throws {
        self.installed = installed
        self.staged = staged
        self.original = try Self.identity(installed)
        self.replacement = try Self.identity(staged)
        guard self.original != self.replacement, self.original.device == self.replacement.device else { throw UpdateFailure.fileSystem }
    }
    
    static func identity(_ url: URL) throws -> Identity {
        var attributes = stat()
        guard url.isFileURL, url.lastPathComponent == "MoniLite.app", lstat(url.path, &attributes) == 0,
              attributes.st_mode & S_IFMT == S_IFDIR else { throw UpdateFailure.fileSystem }
        return Identity(device: attributes.st_dev, inode: attributes.st_ino)
    }
    
    func exchange() throws {
        try self.swap(live: self.original, pending: self.replacement)
    }
    
    func restore() throws {
        try self.swap(live: self.replacement, pending: self.original)
    }
    
    private func swap(live: Identity, pending: Identity) throws {
        guard try Self.identity(self.installed) == live, try Self.identity(self.staged) == pending,
              renamex_np(self.installed.path, self.staged.path, UInt32(RENAME_SWAP)) == 0 else {
            throw UpdateFailure.fileSystem
        }
    }
}
