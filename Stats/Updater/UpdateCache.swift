//
//  UpdateCache.swift
//  Moni Lite
//
//  Offline inventory and guarded removal of updater-owned cache entries.
//

import CryptoKit
import Darwin
import Foundation

struct UpdateCacheEntry: Equatable {
    let id: UUID
    let version: SemanticVersion?
    let date: Date
    let byteCount: Int64
    let status: UpdateCacheStatus
    let hasArchive: Bool
    let hasApp: Bool
    fileprivate var snapshot: CacheSnapshot?
    
    init(id: UUID, version: SemanticVersion?, date: Date, byteCount: Int64, status: UpdateCacheStatus, hasArchive: Bool, hasApp: Bool) {
        self.id = id
        self.version = version
        self.date = date
        self.byteCount = byteCount
        self.status = status
        self.hasArchive = hasArchive
        self.hasApp = hasApp
    }
    
    var canTrash: Bool {
        self.canBatch || self.status == .current
    }
    
    var canBatch: Bool {
        self.status == .old || self.status == .duplicate
    }
    
    fileprivate func classified(_ status: UpdateCacheStatus, version: SemanticVersion?) -> Self {
        var copy = Self(id: self.id, version: version, date: self.date, byteCount: self.byteCount, status: status, hasArchive: self.hasArchive, hasApp: self.hasApp)
        copy.snapshot = self.snapshot
        return copy
    }
}

enum UpdateCacheStatus: Equatable {
    case old
    case current
    case duplicate
    case pending
    case inUse
    case unknown
}

// Keep identity and content in the confirmation snapshot, independent of the displayed date.
private struct CacheSnapshot: Equatable {
    let directory: CacheFile
    let archive: CacheFile?
    let digest: String?
    let receipt: CacheFile?
    let app: [String: CacheFile]
}

struct UpdateCacheStore {
    let root: URL
    private let currentVersion: SemanticVersion
    private let publicKey: Data?
    private let protectedIDs: Set<UUID>
    private let runningApps: [URL]
    private let fileManager: FileManager
    private let acquireLease: (URL) -> UpdateCacheLease?
    private let readRunningApps: () -> [URL]
    private let trashItem: (URL) throws -> Void
    
    init(
        root: URL,
        currentVersion: SemanticVersion,
        publicKey: Data? = nil,
        protectedIDs: Set<UUID> = [],
        runningApps: [URL] = [],
        fileManager: FileManager = .default,
        acquireLease: @escaping (URL) -> UpdateCacheLease? = { UpdateCacheLease.acquire($0) },
        readRunningApps: @escaping () -> [URL] = UpdateCacheLease.runningAppURLs,
        trashItem: @escaping (URL) throws -> Void
    ) {
        self.root = root
        self.currentVersion = currentVersion
        self.publicKey = publicKey
        self.protectedIDs = protectedIDs
        self.runningApps = runningApps
        self.fileManager = fileManager
        self.acquireLease = acquireLease
        self.readRunningApps = readRunningApps
        self.trashItem = trashItem
    }
    
    func scan() throws -> [UpdateCacheEntry] {
        try Task.checkCancellation()
        guard self.trustedRoot else { return [] }
        var entries: [UpdateCacheEntry] = []
        var groups: [String: [Int]] = [:]
        for name in try self.fileManager.contentsOfDirectory(atPath: self.root.path) {
            guard let id = Self.id(name, prefix: "update-") else { continue }
            let directory = self.directory(id)
            guard let folder = CacheFile(directory), folder.kind == S_IFDIR else { continue }
            var entry = self.inspect(id, folder: folder)
            try Task.checkCancellation()
            if !entry.hasArchive && !entry.hasApp && entry.status == .unknown,
               (try? self.children(directory).isEmpty) == true { continue }
            // A different updater instance may be holding a shared lease.
            // Probe without waiting; removal still has to take its own lease.
            if entry.snapshot != nil, entry.status != .inUse, UpdateCacheLease.acquire(directory) == nil {
                entry = entry.classified(.inUse, version: entry.version)
            }
            if let digest = entry.snapshot?.digest {
                groups[digest, default: []].append(entries.count)
            }
            entries.append(entry)
        }
        
        for indices in groups.values where indices.count > 1 {
            // SemVer precedence ignores build metadata. Attribution requires the exact text.
            let versions = Set(indices.compactMap { entries[$0].version?.description })
            guard versions.count == 1 else {
                for i in indices where entries[i].canTrash {
                    entries[i] = entries[i].classified(.unknown, version: nil)
                }
                continue
            }
            let known = indices.filter { entries[$0].canTrash }
            guard let keeper = known.min(by: { lhs, rhs in
                let a = entries[lhs], b = entries[rhs]
                if a.hasApp != b.hasApp { return a.hasApp }
                if a.date != b.date { return a.date > b.date }
                return a.id.uuidString < b.id.uuidString
            }), let version = entries[keeper].version else { continue }
            for i in indices where i != keeper && (entries[i].canTrash || entries[i].status == .unknown) {
                entries[i] = entries[i].classified(.duplicate, version: version)
            }
        }
        return entries.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
    
    func trash(_ entries: [UpdateCacheEntry], batch: Bool) throws -> Int {
        guard !entries.isEmpty, batch || entries.count == 1 else { return 0 }
        let selected = entries.filter { batch ? $0.canBatch : $0.canTrash }
        guard !selected.isEmpty else { return 0 }
        return try self.remove(selected, from: self.scan(), using: self.trashItem)
    }
    
    // Only an explicit update check triggers housekeeping. Preserve the original
    // 24-hour expiry, but never age out unknown, active or last-current packages.
    // Checking again also supersedes this session's previous signed download.
    func prune(previous: UpdateDownload?, now: Date = Date()) {
        guard self.trustedRoot, let names = try? self.fileManager.contentsOfDirectory(atPath: self.root.path) else { return }
        var expired = Set<UUID>()
        for name in names {
            guard let id = Self.id(name, prefix: "update-"), !self.protectedIDs.contains(id) else { continue }
            let directory = self.directory(id)
            guard let folder = CacheFile(directory), folder.kind == S_IFDIR, folder.owner == geteuid(),
                  now.timeIntervalSince(folder.modified) > 24 * 60 * 60 else { continue }
            guard (try? self.fileManager.contentsOfDirectory(atPath: directory.path).isEmpty) == true else {
                expired.insert(id)
                continue
            }
            // rmdir fails safely if a file has appeared since enumeration.
            guard let lease = self.acquireLease(directory) else { continue }
            defer { withExtendedLifetime(lease) {} }
            guard self.trustedRoot, lease.isCurrent(directory), CacheFile(directory) == folder else { continue }
            _ = rmdir(directory.path)
        }
        guard previous != nil || !expired.isEmpty, let scanned = try? self.scan() else { return }
        let selected = scanned.filter { entry in
            guard let snapshot = entry.snapshot else { return false }
            if let previous, previous.id == entry.id, entry.status == .pending,
               snapshot.receipt != nil, snapshot.digest == previous.proof.sha256 { return true }
            return entry.canBatch && expired.contains(entry.id) && now.timeIntervalSince(snapshot.directory.modified) > 24 * 60 * 60
        }
        _ = self.remove(selected, from: scanned, using: self.fileManager.removeItem(at:))
    }
    
    // Both paths revalidate the selected snapshot under the same exclusive lease.
    private func remove(_ entries: [UpdateCacheEntry], from scanned: [UpdateCacheEntry], using operation: (URL) throws -> Void) -> Int {
        var current: [UUID: UpdateCacheEntry] = [:]
        var keepers: [String: UpdateCacheEntry] = [:]
        for entry in scanned {
            current[entry.id] = entry
            if entry.canTrash, entry.status != .duplicate, let digest = entry.snapshot?.digest { keepers[digest] = entry }
        }
        
        var removed = 0
        let ordered = entries.sorted { $0.status == .duplicate && $1.status != .duplicate }
        for requested in ordered {
            guard current.removeValue(forKey: requested.id) == requested,
                  let snapshot = requested.snapshot, self.trustedRoot else { continue }
            let directory = self.directory(requested.id)
            guard let lease = self.acquireLease(directory) else { continue }
            defer { withExtendedLifetime(lease) {} }
            guard lease.isCurrent(directory), CacheFile(directory) == snapshot.directory else { continue }
            let fresh = self.inspect(requested.id, folder: snapshot.directory)
            if requested.status == .duplicate {
                guard fresh.classified(.duplicate, version: requested.version) == requested else { continue }
            } else if fresh != requested { continue }
            
            // A ZIP-only duplicate must still have an independently identified copy.
            // Keep that directory locked through removal, even across processes.
            var keeperLease: UpdateCacheLease?
            defer { withExtendedLifetime(keeperLease) {} }
            let running = self.readRunningApps()
            guard !Self.isRunning(in: directory, apps: running) else { continue }
            if requested.status == .duplicate {
                guard let digest = snapshot.digest, let keeper = keepers[digest], let saved = keeper.snapshot else { continue }
                let other = self.directory(keeper.id)
                keeperLease = UpdateCacheLease.acquire(other, shared: true)
                guard keeperLease?.isCurrent(other) == true, CacheFile(other) == saved.directory,
                      CacheFile(other.appendingPathComponent("MoniLite.zip", isDirectory: false)) == saved.archive else { continue }
            }
            guard self.trustedRoot, CacheFile(directory) == snapshot.directory, lease.isCurrent(directory) else { continue }
            do {
                try operation(directory)
                removed += 1
            } catch {
                continue
            }
        }
        return removed
    }
    
    private func directory(_ id: UUID) -> URL {
        self.root.appendingPathComponent("update-" + id.uuidString, isDirectory: true)
    }
    
    private static func id(_ name: String, prefix: String) -> UUID? {
        guard name.hasPrefix(prefix), let id = UUID(uuidString: String(name.dropFirst(prefix.count))),
              name == prefix + id.uuidString else { return nil }
        return id
    }
    
    private static func isRunning(in directory: URL, apps: [URL]) -> Bool {
        let prefix = directory.resolvingSymlinksInPath().path + "/"
        return apps.contains { $0.path.hasPrefix(directory.path + "/") || $0.path.hasPrefix(prefix) }
    }
    
    var trustedRoot: Bool { Self.isTrustedRoot(self.root) }
    
    static func isTrustedRoot(_ root: URL) -> Bool {
        guard root.isFileURL, root.path != "/", let folder = CacheFile(root),
              folder.kind == S_IFDIR, folder.owner == geteuid() else { return false }
        let path = root.path
        let resolved = root.resolvingSymlinksInPath().path
        return resolved == path || ((path.hasPrefix("/var/") || path.hasPrefix("/tmp/")) && resolved == "/private" + path)
    }
    
    private func children(_ directory: URL) throws -> Set<String> {
        var names = Set(try self.fileManager.contentsOfDirectory(atPath: directory.path))
        if names.remove(".DS_Store") != nil {
            let finder = directory.appendingPathComponent(".DS_Store", isDirectory: false)
            guard CacheFile(finder)?.isPlainFile == true else { throw UpdateFailure.fileSystem }
        }
        return names
    }
    
    private func inspect(_ id: UUID, folder: CacheFile) -> UpdateCacheEntry {
        let directory = self.directory(id)
        let active = self.protectedIDs.contains(id) || Self.isRunning(in: directory, apps: self.runningApps)
        var date = folder.created
        var archive: CacheFile?
        var receipt: CacheFile?
        var app: [String: CacheFile] = [:]
        var bytes: Int64 = 0
        func entry(_ version: SemanticVersion?, status: UpdateCacheStatus) -> UpdateCacheEntry {
            UpdateCacheEntry(id: id, version: version, date: date, byteCount: bytes,
                             status: active ? .inUse : status, hasArchive: archive != nil, hasApp: !app.isEmpty)
        }
        
        do {
            guard folder.owner == geteuid() else { return entry(nil, status: .unknown) }
            var names = try self.children(directory)
            let zip = directory.appendingPathComponent("MoniLite.zip", isDirectory: false)
            if names.remove("MoniLite.zip") != nil {
                guard let file = CacheFile(zip), file.isPlainFile else { return entry(nil, status: .unknown) }
                archive = file
                bytes = file.size
                date = file.modified
                guard file.size > 0, file.size <= AppUpdater.maximumArchiveBytes else { return entry(nil, status: .unknown) }
            }
            
            var version: SemanticVersion?
            var proof: ReleaseProof?
            if names.remove("update.json") != nil {
                let url = directory.appendingPathComponent("update.json", isDirectory: false)
                guard let file = CacheFile(url) else { return entry(nil, status: .unknown) }
                let data = try file.data(at: url, limit: 64 * 1024)
                let item = try JSONDecoder().decode(UpdateDownload.self, from: data)
                guard item.id == id, let parsed = SemanticVersion(item.proof.tag),
                      item.proof.size == archive?.size else { return entry(nil, status: .unknown) }
                try item.proof.authenticate(using: self.publicKey, version: parsed)
                receipt = file
                proof = item.proof
                date = file.modified
                version = parsed
            }
            
            if let name = names.first {
                guard names.count == 1, Self.id(name, prefix: "Extracted-") != nil else { return entry(nil, status: .unknown) }
                let extracted = directory.appendingPathComponent(name, isDirectory: true)
                guard CacheFile(extracted)?.kind == S_IFDIR, try self.children(extracted) == ["MoniLite.app"] else {
                    return entry(nil, status: .unknown)
                }
                let url = extracted.appendingPathComponent("MoniLite.app", isDirectory: true)
                let parsed = try self.appVersion(at: url, files: &app, bytes: &bytes)
                guard version == nil || version?.description == parsed.description else { return entry(nil, status: .unknown) }
                version = parsed
            }
            
            let digest = try archive?.digest(at: zip)
            guard archive != nil || !app.isEmpty, proof == nil || proof?.sha256 == digest,
                  CacheFile(directory) == folder else { return entry(nil, status: .unknown) }
            var result = entry(version, status: self.status(for: version))
            result.snapshot = CacheSnapshot(directory: folder, archive: archive, digest: digest, receipt: receipt, app: app)
            return result
        } catch {
            return entry(nil, status: .unknown)
        }
    }
    
    private func status(for version: SemanticVersion?) -> UpdateCacheStatus {
        guard let version else { return .unknown }
        if version > self.currentVersion { return .pending }
        return version == self.currentVersion ? .current : .old
    }
    
    private func appVersion(at url: URL, files: inout [String: CacheFile], bytes: inout Int64) throws -> SemanticVersion {
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        let plist = contents.appendingPathComponent("Info.plist", isDirectory: false)
        guard CacheFile(url)?.kind == S_IFDIR, CacheFile(contents)?.kind == S_IFDIR,
              let file = CacheFile(plist) else { throw UpdateFailure.invalidBundle }
        let data = try file.data(at: plist, limit: 1024 * 1024)
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == AppBundleVerifier.expectedBundleIdentifier,
              let raw = info["CFBundleShortVersionString"] as? String,
              let version = SemanticVersion(raw), raw == version.description else { throw UpdateFailure.invalidBundle }
        
        // Visit real directories only. Validate framework link chains against the
        // collected paths, without resolving or enumerating a link on disk.
        var links: [String: [String]] = [:]
        var pending = [""]
        while let relative = pending.popLast() {
            try Task.checkCancellation()
            let directory = relative.isEmpty ? url : url.appendingPathComponent(relative, isDirectory: true)
            guard let parent = CacheFile(directory), parent.kind == S_IFDIR else { throw UpdateFailure.invalidBundle }
            files[relative] = parent
            for name in try self.children(directory) {
                let path = relative.isEmpty ? name : relative + "/" + name
                let child = directory.appendingPathComponent(name, isDirectory: false)
                guard files.count < ZipArchiveInspector.maximumEntries,
                      let item = CacheFile(child) else { throw UpdateFailure.invalidBundle }
                switch item.kind {
                case S_IFDIR:
                    pending.append(path)
                case S_IFREG:
                    guard item.isPlainFile, item.size <= Int64.max - bytes else { throw UpdateFailure.invalidBundle }
                    bytes += item.size
                case S_IFLNK:
                    let target = try self.fileManager.destinationOfSymbolicLink(atPath: child.path)
                    let parts = try ZipArchiveInspector.validateEntryPath("MoniLite.app/" + target)
                    guard parts.count > 1 else { throw UpdateFailure.invalidBundle }
                    links[path] = Array(parts.dropFirst())
                default:
                    throw UpdateFailure.invalidBundle
                }
                files[path] = item
            }
        }
        guard files["Contents/Info.plist"] == file else { throw UpdateFailure.invalidBundle }
        for link in links.keys {
            var parts = link.split(separator: "/").map(String.init)
            var resolved: [String] = []
            var hops = 0
            while !parts.isEmpty {
                let name = parts.removeFirst()
                let path = (resolved + [name]).joined(separator: "/")
                guard let node = files[path] else { throw UpdateFailure.invalidBundle }
                if let target = links[path] {
                    hops += 1
                    guard hops <= 32 else { throw UpdateFailure.invalidBundle }
                    parts.insert(contentsOf: target, at: 0)
                } else {
                    guard parts.isEmpty || node.kind == S_IFDIR else { throw UpdateFailure.invalidBundle }
                    resolved.append(name)
                }
            }
        }
        return version
    }
}

// lstat never follows the final component. Compare the descriptor before and
// after each bounded read, including ctime for same-size in-place changes.
private struct CacheFile: Equatable {
    let device: dev_t
    let inode: ino_t
    let kind: mode_t
    let owner: uid_t
    let size: Int64
    let isPlainFile: Bool
    let created: Date
    let modified: Date
    let changedSeconds: Int
    let changedNanos: Int
    
    init?(_ url: URL) {
        var value = stat()
        guard lstat(url.path, &value) == 0 else { return nil }
        self.init(value)
    }
    
    private init(_ value: stat) {
        self.device = value.st_dev
        self.inode = value.st_ino
        self.kind = value.st_mode & S_IFMT
        self.owner = value.st_uid
        self.size = value.st_size
        self.isPlainFile = self.kind == S_IFREG && value.st_nlink == 1 && self.size >= 0
        self.created = Date(timeIntervalSince1970: Double(value.st_birthtimespec.tv_sec) + Double(value.st_birthtimespec.tv_nsec) / 1e9)
        self.modified = Date(timeIntervalSince1970: Double(value.st_mtimespec.tv_sec) + Double(value.st_mtimespec.tv_nsec) / 1e9)
        self.changedSeconds = value.st_ctimespec.tv_sec
        self.changedNanos = value.st_ctimespec.tv_nsec
    }
    
    private func read(_ url: URL, limit: Int64, consume: (Data) -> Void) throws {
        guard self.isPlainFile, self.size > 0, self.size <= limit else { throw UpdateFailure.fileSystem }
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw UpdateFailure.fileSystem }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var value = stat()
        guard fstat(descriptor, &value) == 0, Self(value) == self else { throw UpdateFailure.fileSystem }
        var remaining = Int(self.size)
        while remaining > 0 {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: min(remaining, 1_048_576)), !chunk.isEmpty else { throw UpdateFailure.fileSystem }
            consume(chunk)
            remaining -= chunk.count
        }
        guard fstat(descriptor, &value) == 0, Self(value) == self, Self(url) == self else { throw UpdateFailure.fileSystem }
    }
    
    func data(at url: URL, limit: Int64) throws -> Data {
        var result = Data()
        try self.read(url, limit: limit) { result.append($0) }
        return result
    }
    
    func digest(at url: URL) throws -> String {
        var hash = SHA256()
        try self.read(url, limit: AppUpdater.maximumArchiveBytes) { hash.update(data: $0) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
