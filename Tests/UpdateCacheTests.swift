//
//  UpdateCacheTests.swift
//  Moni Lite
//
//  Offline tests for cache inventory and guarded trash operations.
//

import CryptoKit
import Foundation
@testable import MoniLite
import XCTest

final class UpdateCacheTests: XCTestCase {
    func testHousekeepingRespectsUnknownFilesAndConcurrentUpdaterLeases() throws {
        let fixture = try CacheFixture()
        let root = fixture.root
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let busy = root.appendingPathComponent("update-" + UUID().uuidString)
        let unknown = root.appendingPathComponent("update-" + UUID().uuidString)
        let file = unknown.appendingPathComponent("not-an-update.txt")
        try fm.createDirectory(at: busy, withIntermediateDirectories: false)
        try fm.createDirectory(at: unknown, withIntermediateDirectories: false)
        try Data("keep".utf8).write(to: file)
        for directory in [busy, unknown] {
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: directory.path)
        }
        let download = try XCTUnwrap(UpdateCacheLease.acquire(busy, shared: true))
        let worker = try XCTUnwrap(UpdateCacheLease.acquire(busy, shared: true))
        defer { withExtendedLifetime((download, worker)) {} }
        XCTAssertNil(UpdateCacheLease.acquire(busy))
        fixture.store().prune(previous: nil)
        XCTAssertTrue(download.isCurrent(busy))
        XCTAssertEqual(try Data(contentsOf: file), Data("keep".utf8))
        try fm.moveItem(at: busy, to: root.appendingPathComponent("renamed"))
        try fm.createDirectory(at: busy, withIntermediateDirectories: false)
        XCTAssertFalse(worker.isCurrent(busy))
    }
    
    func testExpiredCleanupKeepsLastCurrentPackageAndSkipsPendingAndProtectedFolders() throws {
        let fixture = try CacheFixture()
        defer { fixture.clean() }
        let bytes = Data("current".utf8)
        let installed = try fixture.makeLegacy(id: UUID(), version: "0.2.3", archive: bytes, app: true)
        let duplicate = try fixture.makeLegacy(id: UUID(), version: nil, archive: bytes, app: false)
        let old = try fixture.makeLegacy(id: UUID(), version: "0.1.0", archive: nil, app: true)
        let busy = try fixture.makeLegacy(id: UUID(), version: "0.1.1", archive: nil, app: true)
        let active = try fixture.makeLegacy(id: UUID(), version: "0.1.2", archive: nil, app: true)
        let pending = try fixture.makeLegacy(id: UUID(), version: "0.3.0", archive: nil, app: true)
        let unrecognized = try fixture.makeLegacy(id: UUID(), version: nil, archive: Data("unknown".utf8), app: false)
        let store = fixture.store(protectedIDs: [active])
        let lease = try XCTUnwrap(UpdateCacheLease.acquire(fixture.directory(busy), shared: true))
        defer { withExtendedLifetime(lease) {} }
        store.prune(previous: nil)
        let inventory = try store.scan()
        XCTAssertEqual(inventory.count, 7)
        XCTAssertEqual(inventory.first { $0.id == busy }?.status, .inUse)
        store.prune(previous: nil, now: Date().addingTimeInterval(90000))
        for id in [old, duplicate] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.directory(id).path))
        }
        for id in [installed, busy, active, pending, unrecognized] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.directory(id).path))
        }
    }
    
    func testEmptyFoldersAreNotPackagesAndOversizedZIPsAreNotReadOrTrashed() throws {
        let fixture = try CacheFixture()
        defer { fixture.clean() }
        let empty = try fixture.makeLegacy(id: UUID(), version: nil, archive: nil, app: false)
        try Data().write(to: fixture.directory(empty).appendingPathComponent(".DS_Store"))
        let store = fixture.store()
        XCTAssertTrue(try store.scan().isEmpty)
        let oversized = try fixture.makeLegacy(id: UUID(), version: nil, archive: Data(), app: false)
        let file = try FileHandle(forWritingTo: fixture.directory(oversized).appendingPathComponent("MoniLite.zip"))
        let size = AppUpdater.maximumArchiveBytes + 1
        try file.truncate(atOffset: UInt64(size))
        try file.close()
        let entries = try store.scan()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.byteCount, size)
        XCTAssertEqual(entries.first?.status, .unknown)
        XCTAssertEqual(try store.trash(entries, batch: false), 0)
    }
    
    func testSymlinkedRootAndParentsAreNeverManaged() throws {
        let fixture = try CacheFixture()
        defer { fixture.clean() }
        let id = try fixture.makeLegacy(id: UUID(), version: "0.1.0", archive: nil, app: true)
        let folder = fixture.directory(id)
        let link = fixture.root.appendingPathComponent("alias", isDirectory: true)
        let parent = fixture.root.appendingPathComponent("outside", isDirectory: true)
        let root = parent.appendingPathComponent("Updates", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let real = root.appendingPathComponent(folder.lastPathComponent)
        try fm.moveItem(at: folder, to: real)
        try fm.createSymbolicLink(at: link, withDestinationURL: parent)
        for url in [link, link.appendingPathComponent("Updates", isDirectory: true)] {
            let store = UpdateCacheStore(root: url, currentVersion: try XCTUnwrap(SemanticVersion("0.2.3")), trashItem: { _ in XCTFail("symlinked root") })
            XCTAssertFalse(store.trustedRoot)
            XCTAssertTrue(try store.scan().isEmpty)
            store.prune(previous: nil, now: Date().addingTimeInterval(90000))
            XCTAssertTrue(fm.fileExists(atPath: real.path))
        }
    }
    
    func testLegacyBundlesAreClassifiedAndCountArchivePlusExtractedApp() throws {
        let fixture = try CacheFixture()
        defer { fixture.clean() }
        let old = try fixture.makeLegacy(id: UUID(), version: "0.2.0", archive: Data("old zip".utf8), app: true)
        let pending = try fixture.makeLegacy(id: UUID(), version: "0.4.0", archive: nil, app: true)
        let store = fixture.store()
        
        let entries = try store.scan()
        let oldEntry = try XCTUnwrap(entries.first { $0.id == old })
        let pendingEntry = try XCTUnwrap(entries.first { $0.id == pending })
        XCTAssertEqual(oldEntry.status, .old)
        XCTAssertTrue(oldEntry.canBatch)
        XCTAssertTrue(oldEntry.hasArchive)
        XCTAssertTrue(oldEntry.hasApp)
        XCTAssertGreaterThan(oldEntry.byteCount, Int64("old zip".utf8.count))
        XCTAssertEqual(pendingEntry.status, .pending)
        XCTAssertFalse(pendingEntry.canTrash)
    }
    
    func testLegacyZipOnlyMatchingAnExtractedBundleIsADeletableDuplicate() throws {
        let fixture = try CacheFixture()
        defer { fixture.clean() }
        let bytes = Data("same exact legacy archive".utf8)
        let completeID = try fixture.makeLegacy(id: UUID(), version: "0.2.0", archive: bytes, app: true)
        let archiveOnlyID = try fixture.makeLegacy(id: UUID(), version: nil, archive: bytes, app: false)
        var trashed: [URL] = []
        let store = fixture.store(trashItem: { trashed.append($0) })
        
        let entries = try store.scan()
        let complete = try XCTUnwrap(entries.first { $0.id == completeID })
        let archiveOnly = try XCTUnwrap(entries.first { $0.id == archiveOnlyID })
        XCTAssertEqual(complete.status, .old)
        XCTAssertEqual(archiveOnly.version, complete.version)
        XCTAssertEqual(archiveOnly.status, .duplicate)
        XCTAssertEqual(archiveOnly.byteCount, Int64(bytes.count))
        XCTAssertTrue(archiveOnly.canBatch)
        XCTAssertFalse(archiveOnly.hasApp)
        XCTAssertEqual(try store.trash([archiveOnly], batch: true), 1)
        XCTAssertEqual(trashed.map(\.lastPathComponent), ["update-" + archiveOnlyID.uuidString])
    }
    
    func testCurrentVersionRequiresSingleConfirmation() throws {
        let fixture = try CacheFixture()
        defer { fixture.clean() }
        let id = try fixture.makeLegacy(id: UUID(), version: "0.2.3", archive: Data("current".utf8), app: true)
        var trashed: [String] = []
        let store = fixture.store(trashItem: { trashed.append($0.lastPathComponent) })
        let entry = try XCTUnwrap(store.scan().first)
        XCTAssertEqual(entry.status, .current)
        XCTAssertTrue(entry.canTrash)
        XCTAssertFalse(entry.canBatch)
        XCTAssertEqual(try store.trash([entry], batch: true), 0)
        XCTAssertTrue(trashed.isEmpty)
        XCTAssertEqual(try store.trash([entry], batch: false), 1)
        XCTAssertEqual(trashed, [fixture.directory(id).lastPathComponent])
    }
    
    func testLegacyArchivesRequireOneUnambiguousVersionAndAnIdleSource() throws {
        let fixture = try CacheFixture()
        defer { fixture.clean() }
        let bytes = Data("shared".utf8)
        let source = try fixture.makeLegacy(id: UUID(), version: "0.2.0", archive: bytes, app: true)
        let copy = try fixture.makeLegacy(id: UUID(), version: nil, archive: bytes, app: false)
        let active = fixture.store(protectedIDs: [copy])
        XCTAssertEqual(try active.scan().first { $0.id == copy }?.status, .inUse)
        let running = fixture.store(runningApps: [fixture.appURL(source)])
        let busy = try running.scan()
        XCTAssertEqual(busy.first { $0.id == source }?.status, .inUse)
        XCTAssertFalse(try XCTUnwrap(busy.first { $0.id == copy }).canTrash)
        
        try fixture.makeLegacy(id: UUID(), version: "0.2.3", archive: bytes, app: true)
        let conflicting = try fixture.store().scan()
        XCTAssertEqual(conflicting.count, 3)
        XCTAssertTrue(conflicting.allSatisfy { $0.status == .unknown && !$0.canTrash })
    }
    
    func testUnidentifiedAndPendingArchivesStayProtected() throws {
        let fixture = try CacheFixture()
        defer { fixture.clean() }
        let future = Data("future".utf8)
        try fixture.makeLegacy(id: UUID(), version: "0.3.0", archive: future, app: true)
        try fixture.makeLegacy(id: UUID(), version: nil, archive: future, app: false)
        let orphan = try fixture.makeLegacy(id: UUID(), version: nil, archive: Data("new".utf8), app: false)
        let store = fixture.store()
        let entries = try store.scan()
        let entry = try XCTUnwrap(entries.first { $0.id == orphan })
        XCTAssertEqual(entry.status, .unknown)
        XCTAssertEqual(entry.byteCount, 3)
        XCTAssertTrue(entry.hasArchive)
        XCTAssertTrue(entries.allSatisfy { !$0.canTrash })
        XCTAssertEqual(try store.trash(entries, batch: true), 0)
    }
    
    func testDuplicateIsRetainedIfItsKeeperDisappearsAfterRescan() throws {
        let fixture = try CacheFixture()
        defer { fixture.clean() }
        let bytes = Data("same".utf8)
        let source = try fixture.makeLegacy(id: UUID(), version: "0.2.3", archive: bytes, app: true)
        let copy = try fixture.makeLegacy(id: UUID(), version: nil, archive: bytes, app: false)
        let moved = fixture.root.appendingPathComponent("moved", isDirectory: true)
        let store = fixture.store(acquireLease: { directory in
            let lease = UpdateCacheLease.acquire(directory)
            do {
                try FileManager.default.moveItem(at: fixture.directory(source), to: moved)
            } catch {
                XCTFail("Could not simulate a disappearing keeper: \(error)")
            }
            return lease
        })
        let entry = try XCTUnwrap(store.scan().first { $0.id == copy })
        XCTAssertEqual(entry.status, .duplicate)
        XCTAssertEqual(try store.trash([entry], batch: true), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.path))
    }
    
    func testSameIDDateAndSizeCannotAuthorizeReplacementDirectoryOrZIP() throws {
        let fixture = try CacheFixture()
        defer { fixture.clean() }
        let fm = FileManager.default
        let id = UUID()
        let directory = fixture.directory(id)
        let archive = directory.appendingPathComponent("MoniLite.zip")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let store = fixture.store()
        func makeEntry() throws -> UpdateCacheEntry {
            try fixture.makeLegacy(id: id, version: "0.2.0", archive: Data("abc".utf8), app: true)
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: archive.path)
            return try XCTUnwrap(store.scan().first)
        }
        
        let original = try makeEntry()
        try fm.moveItem(at: directory, to: fixture.root.appendingPathComponent("saved"))
        let replacement = try makeEntry()
        XCTAssertEqual(original.date, date)
        XCTAssertEqual(original.date, replacement.date)
        XCTAssertEqual(original.byteCount, replacement.byteCount)
        XCTAssertNotEqual(original, replacement)
        XCTAssertEqual(try store.trash([original], batch: true), 0)
        
        try Data("xyz".utf8).write(to: archive, options: .atomic)
        try fm.setAttributes([.modificationDate: date], ofItemAtPath: archive.path)
        let changed = try XCTUnwrap(store.scan().first)
        XCTAssertEqual(replacement.date, changed.date)
        XCTAssertEqual(replacement.byteCount, changed.byteCount)
        XCTAssertNotEqual(replacement, changed)
        XCTAssertEqual(try store.trash([replacement], batch: true), 0)
    }
    
    func testRunningAppIsRecheckedAtRemovalTime() throws {
        let fixture = try CacheFixture()
        defer { fixture.clean() }
        let id = try fixture.makeLegacy(id: UUID(), version: "0.2.0", archive: nil, app: true)
        let store = fixture.store(readRunningApps: { [fixture.appURL(id)] })
        let entry = try XCTUnwrap(store.scan().first)
        XCTAssertEqual(entry.status, .old)
        XCTAssertEqual(try store.trash([entry], batch: true), 0)
    }
    
    func testSafeRelativeFrameworkSymlinkIsInventoried() throws {
        let fixture = try CacheFixture()
        defer { fixture.clean() }
        let id = UUID()
        let directory = fixture.directory(id)
        let app = try fixture.makeApp(id: id, version: "0.2.0")
        try FileManager.default.createSymbolicLink(atPath: app.appendingPathComponent("Contents/Current").path, withDestinationPath: "Info.plist")
        let entry = try XCTUnwrap(fixture.store().scan().first { $0.id == id })
        XCTAssertEqual(entry.status, .old)
        XCTAssertTrue(entry.hasApp)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
    }
    
    func testUnsafeTreesUnknownObjectsAndProtectedEntriesCannotBeRemoved() throws {
        let fixture = try CacheFixture()
        defer { fixture.clean() }
        let extraID = try fixture.makeLegacy(id: UUID(), version: "0.1.0", archive: nil, app: true, extraFile: true)
        let escapedID = try fixture.makeLegacy(id: UUID(), version: "0.1.0", archive: nil, app: true, escapingLink: true)
        let protectedID = try fixture.makeLegacy(id: UUID(), version: "0.1.0", archive: nil, app: true)
        let store = fixture.store(protectedIDs: [protectedID])
        
        let entries = try store.scan()
        XCTAssertEqual(entries.first { $0.id == extraID }?.status, .unknown)
        XCTAssertEqual(entries.first { $0.id == escapedID }?.status, .unknown)
        XCTAssertEqual(entries.first { $0.id == protectedID }?.status, .inUse)
        for entry in entries {
            XCTAssertEqual(try store.trash([entry], batch: false), 0)
        }
    }
    
    func testLeaseAndFreshSnapshotAreRequiredAndFailuresAreBestEffort() throws {
        let fixture = try CacheFixture()
        defer { fixture.clean() }
        let firstID = try fixture.makeLegacy(id: UUID(), version: "0.1.0", archive: nil, app: true)
        let secondID = try fixture.makeLegacy(id: UUID(), version: "0.1.0", archive: nil, app: true)
        var trashed: [String] = []
        var denyLease = false
        let store = fixture.store(
            acquireLease: { directory in
                denyLease ? nil : UpdateCacheLease.acquire(directory)
            },
            trashItem: { url in
                if url.lastPathComponent == "update-" + firstID.uuidString { throw NSError(domain: "fixture", code: 1) }
                XCTAssertNil(UpdateCacheLease.acquire(url, shared: true))
                trashed.append(url.lastPathComponent)
            }
        )
        let snapshot = try store.scan()
        denyLease = true
        XCTAssertEqual(try store.trash(snapshot, batch: true), 0)
        denyLease = false
        XCTAssertEqual(try store.trash(snapshot, batch: true), 1)
        XCTAssertEqual(trashed, [fixture.directory(secondID).lastPathComponent])
        
        let stale = try XCTUnwrap(snapshot.first { $0.id == secondID })
        let appInfo = fixture.appURL(secondID).appendingPathComponent("Contents/Info.plist")
        try fixture.writeInfo(version: "0.3.0", to: appInfo)
        XCTAssertEqual(try store.trash([stale], batch: false), 0)
        XCTAssertEqual(trashed.count, 1)
    }
    
    func testMetadataMustAuthenticateAndArchiveMustMatchProof() throws {
        let fixture = try CacheFixture()
        defer { fixture.clean() }
        let key = Curve25519.Signing.PrivateKey()
        let id = UUID()
        let archive = Data("signed archive bytes".utf8)
        let digest = SHA256Hasher.hexDigest(of: archive)
        let tag = "v0.1.0"
        let size = Int64(archive.count)
        let payload = Data("monilite-update-v1\ncom.dpcau.monilite\n\(tag)\n\(size)\n\(digest)\n".utf8)
        let proof = ReleaseProof(tag: tag, size: size, sha256: digest, signature: try key.signature(for: payload))
        let item = UpdateDownload(id: id, proof: proof)
        let directory = fixture.directory(id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try archive.write(to: directory.appendingPathComponent("MoniLite.zip"))
        try JSONEncoder().encode(item).write(to: directory.appendingPathComponent("update.json"))
        
        let store = fixture.store(publicKey: key.publicKey.rawRepresentation)
        XCTAssertEqual(try store.scan().first?.status, .old)
        try Data("modified archive!!".utf8).write(to: directory.appendingPathComponent("MoniLite.zip"))
        XCTAssertEqual(try store.scan().first?.status, .unknown)
    }
}

private final class CacheFixture {
    let root: URL
    private let currentVersion: SemanticVersion
    private let fileManager = FileManager.default
    
    init() throws {
        self.currentVersion = try XCTUnwrap(SemanticVersion("0.2.3"))
        self.root = FileManager.default.temporaryDirectory.appendingPathComponent("monilite-cache-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
    }
    
    func clean() {
        try? self.fileManager.removeItem(at: self.root)
    }
    
    func directory(_ id: UUID) -> URL {
        self.root.appendingPathComponent("update-" + id.uuidString, isDirectory: true)
    }
    
    func appURL(_ id: UUID) -> URL {
        self.directory(id).appendingPathComponent("Extracted-\(id.uuidString)/MoniLite.app", isDirectory: true)
    }
    
    @discardableResult
    func makeLegacy(
        id: UUID,
        version: String?,
        archive: Data?,
        app: Bool,
        extraFile: Bool = false,
        escapingLink: Bool = false
    ) throws -> UUID {
        let directory = self.directory(id)
        try self.fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        if let archive { try archive.write(to: directory.appendingPathComponent("MoniLite.zip")) }
        if app, let version {
            let appURL = self.appURL(id)
            try self.fileManager.createDirectory(at: appURL.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            try self.writeInfo(version: version, to: appURL.appendingPathComponent("Contents/Info.plist"))
            try Data("fake executable".utf8).write(to: appURL.appendingPathComponent("Contents/MacOS"))
            if escapingLink {
                try self.fileManager.createSymbolicLink(atPath: appURL.appendingPathComponent("Outside").path, withDestinationPath: self.root.path)
            }
        }
        if extraFile { try Data("unmanaged".utf8).write(to: directory.appendingPathComponent("keep-me")) }
        return id
    }
    
    func makeApp(id: UUID, version: String) throws -> URL {
        let app = self.appURL(id)
        try self.fileManager.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try self.writeInfo(version: version, to: app.appendingPathComponent("Contents/Info.plist"))
        try Data("fake executable".utf8).write(to: app.appendingPathComponent("Contents/MacOS"))
        return app
    }
    
    func writeInfo(version: String, to url: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleIdentifier": AppBundleVerifier.expectedBundleIdentifier,
            "CFBundleShortVersionString": version
        ], format: .xml, options: 0)
        try data.write(to: url)
    }
    
    func store(
        publicKey: Data? = nil,
        protectedIDs: Set<UUID> = [],
        runningApps: [URL] = [],
        acquireLease: @escaping (URL) -> UpdateCacheLease? = { UpdateCacheLease.acquire($0) },
        readRunningApps: @escaping () -> [URL] = { [] },
        trashItem: @escaping (URL) throws -> Void = { _ in XCTFail("Unexpected trash request") }
    ) -> UpdateCacheStore {
        UpdateCacheStore(
            root: self.root,
            currentVersion: self.currentVersion,
            publicKey: publicKey,
            protectedIDs: protectedIDs,
            runningApps: runningApps,
            acquireLease: acquireLease,
            readRunningApps: readRunningApps,
            trashItem: trashItem
        )
    }
}
