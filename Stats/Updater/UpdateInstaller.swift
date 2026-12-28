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
        Self.target(for: Bundle.main.bundleURL) != nil
    }
    
    // Both the main process and the worker derive the target independently.
    // A read-only launch mount is never itself a replacement destination.
    private static func target(for runningBundle: URL) -> URL? {
        let fm = FileManager.default
        return UpdateInstallLocationValidator.validate(
            resolvedURL: UpdateLocation.installedURL(for: runningBundle),
            applicationDirectories: fm.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask]),
            metadata: (Bundle.main.bundleIdentifier, Bundle.main.object(forInfoDictionaryKey: "MoniLiteUpdateChannel") as? String),
            isWritableDirectory: { fm.isWritableFile(atPath: $0.path) },
            effectiveUserID: geteuid()
        )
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
              caller.bundleIdentifier == AppBundleVerifier.expectedBundleIdentifier,
              UpdateLocation.executable(caller.executableURL, matchesBundleAt: Bundle.main.bundleURL),
              UpdateLocation.executable(Bundle.main.executableURL, matchesBundleAt: Bundle.main.bundleURL),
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
        // Keep LaunchServices callbacks alive. AppKit UI is initialized only for recovery.
        let port = Port()
        RunLoop.main.add(port, forMode: .default)
        RunLoop.main.run()
        exit(EXIT_FAILURE)
    }
    
    @MainActor
    private static func runWorker(_ item: UpdateDownload, parent: pid_t) async throws {
        guard let app = self.target(for: Bundle.main.bundleURL) else { throw UpdateFailure.fileSystem }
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
        guard getppid() == parent, transaction.original == original,
              self.target(for: Bundle.main.bundleURL)?.path == app.path else { throw UpdateFailure.fileSystem }
        try FileHandle.standardOutput.write(contentsOf: Data([1]))
        try FileHandle.standardOutput.close()
        for _ in 0..<300 where getppid() == parent {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard getppid() != parent else { throw UpdateFailure.fileSystem }
        
        // A process already running before the swap is not evidence that the
        // replacement started, even when LaunchServices reports the same URL.
        let identifier = AppBundleVerifier.expectedBundleIdentifier
        let previous = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        let oldPIDs = Set(previous.map(\.processIdentifier)).union([parent])
        do {
            guard self.target(for: Bundle.main.bundleURL)?.path == app.path else { throw UpdateFailure.fileSystem }
            try transaction.exchange()
        } catch {
            if (try? UpdateTransaction.identity(app)) == original, self.target(for: app)?.path == app.path {
                _ = await UpdateApplicationLauncher.open(at: app, restored: true)
            }
            throw error
        }
        // The worker may still be executing from a mount of the OLD bundle.
        // Once swapped, validate the live path, not the worker’s old mount.
        preserveBackup = true
        let outcome = await self.relaunch(transaction, oldPIDs: oldPIDs, download: item)
        preserveBackup = !transaction.canDiscardStaging(after: outcome)
    }
    
    @MainActor
    private static func relaunch(_ transaction: UpdateTransaction, oldPIDs: Set<pid_t>, download: UpdateDownload) async -> UpdateLaunchOutcome {
        let app = transaction.installed
        let environment = UpdateLaunchEnvironment(
            installedURL: app, backupURL: transaction.staged,
            originalIdentity: transaction.original, replacementIdentity: transaction.replacement,
            workerPID: getpid(), oldPIDs: oldPIDs,
            pollNanoseconds: 100_000_000, observationAttempts: 150, stableChecks: 20,
            resolveInstalledURL: { UpdateLocation.installedURL(for: $0) },
            readRunningApplications: { pid in
                UpdateRunningApplicationReader.snapshots(bundleIdentifier: AppBundleVerifier.expectedBundleIdentifier, preferredPID: pid)
            },
            readInstalledIdentity: { try? UpdateTransaction.identity(app) },
            isProcessAlive: { $0 > 0 && (kill($0, 0) == 0 || errno == EPERM) },
            revalidateInstallLocation: { self.target(for: app)?.path == app.path },
            restoreInstalled: { try transaction.restore() },
            launchApplication: { await UpdateApplicationLauncher.open(at: $0, restored: $1) },
            prompt: { await UpdateRecoveryUI.prompt(canOpenSettings: $0, isRunning: $1) },
            sleep: { try? await Task.sleep(nanoseconds: $0) },
            cleanupVerified: {
                try? FileManager.default.removeItem(at: download.directory(in: UpdateDownload.cacheRoot))
            },
            report: { message, reveal in
                NSLog("%@", message)
                if let reveal { NSWorkspace.shared.activateFileViewerSelecting([reveal]) }
            }
        )
        return await UpdateLaunchCoordinator.run(environment)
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
}

// Both directories are on the application volume. RENAME_SWAP leaves the live
// path intact when it cannot exchange them, including on unsupported volumes.
struct UpdateTransaction {
    let installed: URL
    let staged: URL
    let original: Identity
    let replacement: Identity
    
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
    
    // Never discard a backup after a concurrent replacement or an uncertain
    // launch. On rollback the staged item is the rejected new version.
    func canDiscardStaging(after outcome: UpdateLaunchOutcome) -> Bool {
        let expected: (live: Identity, staged: Identity)
        switch outcome {
        case .verifiedNewRunning: expected = (self.replacement, self.original)
        case .restoredPrevious: expected = (self.original, self.replacement)
        case .backupKept: return false
        }
        return (try? Self.identity(self.installed)) == expected.live && (try? Self.identity(self.staged)) == expected.staged
    }
    
    private func swap(live: Identity, pending: Identity) throws {
        guard try Self.identity(self.installed) == live, try Self.identity(self.staged) == pending,
              renamex_np(self.installed.path, self.staged.path, UInt32(RENAME_SWAP)) == 0 else {
            throw UpdateFailure.fileSystem
        }
    }
}
