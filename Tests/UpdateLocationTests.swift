//
//  UpdateLocationTests.swift
//  MoniLiteTests
//
//  Offline tests for strict installed-location and read-only App Translocation
//  resolution. No test reads or writes the user's installed application, and
//  no test creates a mount; translocation scenarios use recorded mount data.
//

import Darwin
import Foundation
import XCTest

@testable import MoniLite

final class UpdateLocationTests: XCTestCase {
    // MARK: - Normal installations
    
    func testAcceptsSystemApplicationsInstallation() {
        let bundle = "/Applications/MoniLite.app"
        let world = Self.normalWorld(at: bundle)
        XCTAssertEqual(Self.resolve(bundle, world: world)?.path, bundle)
    }
    
    func testAcceptsUserApplicationsInstallation() {
        let bundle = UpdateLocationTestWorld.home + "/Applications/MoniLite.app"
        let world = Self.normalWorld(at: bundle)
        XCTAssertEqual(Self.resolve(bundle, world: world)?.path, bundle)
    }
    
    func testAcceptsDirectoryFormURLString() {
        let bundle = "/Applications/MoniLite.app"
        let world = Self.normalWorld(at: bundle)
        guard let url = URL(string: "file:///Applications/MoniLite.app/") else {
            return XCTFail("Could not build file URL")
        }
        XCTAssertEqual(UpdateLocation.installedURL(for: url, fileSystem: world.context())?.path, bundle)
    }
    
    func testRejectsNonCanonicalURLForms() {
        let world = Self.normalWorld(at: "/Applications/MoniLite.app")
        let context = world.context()
        let inputs = [
            "file:///Applications/./MoniLite.app/",
            "file:///Applications/foo/../MoniLite.app/",
            "file:///Applications//MoniLite.app/",
            "file:///Applications/MoniLite.app",
            "file:///Applications/Moni%4Cite.app/",
            "file://localhost/Applications/MoniLite.app/",
            "file:///Applications/MoniLite.app/?channel=preview",
            "file:///Applications/MoniLite.app/#fragment",
            "https://example.com/Applications/MoniLite.app/",
            "Applications/MoniLite.app"
        ]
        for input in inputs {
            guard let url = URL(string: input) else { continue }
            XCTAssertNil(UpdateLocation.installedURL(for: url, fileSystem: context), input)
        }
        let relative = URL(string: "MoniLite.app", relativeTo: URL(string: "file:///Applications/")!)
        XCTAssertNotNil(relative)
        if let relative = relative {
            XCTAssertNil(UpdateLocation.installedURL(for: relative, fileSystem: context))
        }
    }
    
    func testRejectsUntrustedLocations() {
        let desktop = UpdateLocationTestWorld.home + "/Desktop/MoniLite.app"
        XCTAssertNil(Self.resolve(desktop, world: Self.normalWorld(at: desktop)))
        let nested = "/Applications/Utilities/MoniLite.app"
        XCTAssertNil(Self.resolve(nested, world: Self.normalWorld(at: nested)))
        let renamed = "/Applications/MoniLite2.app"
        XCTAssertNil(Self.resolve(renamed, world: Self.normalWorld(at: renamed)))
    }
    
    func testRejectsMalformedBundleTree() {
        let bundle = "/Applications/MoniLite.app"
        
        var missingBundle = UpdateLocationTestWorld()
        missingBundle.addDirectory("/Applications", inode: 1000)
        XCTAssertNil(Self.resolve(bundle, world: missingBundle))
        
        var bundleIsFile = Self.normalWorld(at: bundle)
        bundleIsFile.addRegularFile(bundle, inode: 100)
        XCTAssertNil(Self.resolve(bundle, world: bundleIsFile))
        
        var missingExecutable = UpdateLocationTestWorld()
        missingExecutable.addDirectoryChain(to: bundle, inode: 100)
        missingExecutable.addDirectoryChain(to: bundle + "/Contents/MacOS", inode: 102)
        XCTAssertNil(Self.resolve(bundle, world: missingExecutable))
        
        var executableIsDirectory = Self.normalWorld(at: bundle)
        executableIsDirectory.addDirectory(bundle + "/Contents/MacOS/MoniLite", inode: 101)
        XCTAssertNil(Self.resolve(bundle, world: executableIsDirectory))
        
        var applicationsLink = Self.normalWorld(at: bundle)
        applicationsLink.addSymbolicLink("/Applications")
        XCTAssertNil(Self.resolve(bundle, world: applicationsLink))
        
        var bundleLink = Self.normalWorld(at: bundle)
        bundleLink.addSymbolicLink(bundle)
        XCTAssertNil(Self.resolve(bundle, world: bundleLink))
        
        var contentsLink = Self.normalWorld(at: bundle)
        contentsLink.addSymbolicLink(bundle + "/Contents")
        XCTAssertNil(Self.resolve(bundle, world: contentsLink))
        
        var macosLink = Self.normalWorld(at: bundle)
        macosLink.addSymbolicLink(bundle + "/Contents/MacOS")
        XCTAssertNil(Self.resolve(bundle, world: macosLink))
        
        var executableLink = Self.normalWorld(at: bundle)
        executableLink.addSymbolicLink(bundle + "/Contents/MacOS/MoniLite")
        XCTAssertNil(Self.resolve(bundle, world: executableLink))
    }
    
    // MARK: - App Translocation
    
    func testAcceptsReadOnlyNullfsTranslocation() {
        let fixture = UpdateLocationTranslocationFixture.make()
        XCTAssertEqual(fixture.resolved()?.path, fixture.sourcePath)
    }
    
    func testFoundationVarAliasMustReferToAnAuthenticatedTranslocation() {
        var fixture = UpdateLocationTranslocationFixture.make()
        let short = String(fixture.runtimePath.dropFirst("/private".count))
        let bundle = URL(fileURLWithPath: short, isDirectory: true)
        let context = fixture.world.context()
        XCTAssertEqual(UpdateLocation.installedURL(for: bundle, fileSystem: context)?.path, fixture.sourcePath)
        XCTAssertNil(UpdateLocation.installedURL(for: bundle, fileSystem: fixture.world.context(systemAlias: false)))
        fixture.world.addSymbolicLink(fixture.mountPoint + "/d")
        XCTAssertNil(UpdateLocation.installedURL(for: bundle, fileSystem: fixture.world.context()))
        fixture.world.mount = nil
        XCTAssertNil(UpdateLocation.installedURL(for: bundle, fileSystem: fixture.world.context()))
    }
    
    func testFoundationRelativeExecutableRequiresTheExactBundleAndBinary() {
        let url = URL(fileURLWithPath: "/Applications/MoniLite.app", isDirectory: true)
        let other = URL(fileURLWithPath: "/Applications/Other.app", isDirectory: true)
        let context = Self.normalWorld(at: url.path).context()
        let executable = URL(string: "Contents/MacOS/MoniLite", relativeTo: url)
        XCTAssertNotNil(executable?.baseURL)
        XCTAssertTrue(UpdateLocation.executable(executable, matchesBundleAt: url, fileSystem: context))
        XCTAssertFalse(UpdateLocation.executable(executable, matchesBundleAt: other, fileSystem: context))
        for name in ["Other", "MoniLite?bad", "MoniLite#bad", "MoniLite/"] {
            let candidate = URL(string: "Contents/MacOS/" + name, relativeTo: url)
            XCTAssertFalse(UpdateLocation.executable(candidate, matchesBundleAt: url, fileSystem: context))
        }
    }
    
    func testParentAndWorkerExecutableMustMatchTheSameRuntimeBundle() {
        let fixture = UpdateLocationTranslocationFixture.make()
        let short = String(fixture.runtimePath.dropFirst("/private".count))
        let bundle = URL(fileURLWithPath: short, isDirectory: true)
        let executable = fixture.runtimeURL.appendingPathComponent("Contents/MacOS/MoniLite", isDirectory: false)
        let context = fixture.world.context()
        XCTAssertTrue(UpdateLocation.executable(executable, matchesBundleAt: bundle, fileSystem: context))
        XCTAssertTrue(UpdateLocation.executable(
            bundle.appendingPathComponent("Contents/MacOS/MoniLite", isDirectory: false),
            matchesBundleAt: fixture.runtimeURL, fileSystem: context
        ))
        XCTAssertFalse(UpdateLocation.executable(executable, matchesBundleAt: bundle, fileSystem: fixture.world.context(systemAlias: false)))
        XCTAssertFalse(UpdateLocation.executable(nil, matchesBundleAt: bundle, fileSystem: context))
        for invalid in [
            URL(fileURLWithPath: fixture.sourcePath + "/Contents/MacOS/MoniLite", isDirectory: false),
            URL(fileURLWithPath: fixture.runtimePath.replacingOccurrences(of: UpdateLocationTestWorld.translocationIdentifier, with: UUID().uuidString)
                + "/Contents/MacOS/MoniLite", isDirectory: false),
            fixture.runtimeURL.appendingPathComponent("Contents/MacOS/Other"),
            fixture.runtimeURL.appendingPathComponent("Contents/MoniLite")
        ] {
            XCTAssertFalse(UpdateLocation.executable(invalid, matchesBundleAt: bundle, fileSystem: context))
        }
    }
    
    func testAcceptsTranslocationFromUserApplications() {
        let source = UpdateLocationTestWorld.home + "/Applications/MoniLite.app"
        let fixture = UpdateLocationTranslocationFixture.make(source: source)
        XCTAssertEqual(fixture.resolved()?.path, source)
    }
    
    func testRejectsTranslocationUnlessNullfsReadOnlyAndMounted() {
        var notNullfs = UpdateLocationTranslocationFixture.make()
        notNullfs.world.mount = notNullfs.mount(type: "apfs")
        XCTAssertNil(notNullfs.resolved())
        
        var writable = UpdateLocationTranslocationFixture.make()
        writable.world.mount = writable.mount(readOnly: false)
        XCTAssertNil(writable.resolved())
        
        var unmounted = UpdateLocationTranslocationFixture.make()
        unmounted.world.mount = nil
        XCTAssertNil(unmounted.resolved())
    }
    
    func testRejectsTranslocationWithMismatchedMountPoint() {
        var nested = UpdateLocationTranslocationFixture.make()
        nested.world.mount = nested.mount(mountPoint: nested.mountPoint + "/nested")
        XCTAssertNil(nested.resolved())
        
        let otherRoot = UpdateLocationTestWorld.tempRoot
            + "/OtherPlace/" + UpdateLocationTestWorld.translocationIdentifier
        let otherLocation = UpdateLocationTranslocationFixture.make(mountPoint: otherRoot)
        XCTAssertNil(otherLocation.resolved())
    }
    
    func testTranslocationMountPointRuleRequiresSystemTempAppTranslocationUUID() {
        let root = UpdateLocationTestWorld.tempRoot
        let rule = UpdateLocationFileSystem.translocationMountPointRule(temporaryDirectory: root)
        XCTAssertTrue(rule(root + "/AppTranslocation/" + UpdateLocationTestWorld.translocationIdentifier))
        XCTAssertFalse(rule(root + "/AppTranslocation/not-a-uuid"))
        XCTAssertFalse(rule(root + "/OtherPlace/" + UpdateLocationTestWorld.translocationIdentifier))
        XCTAssertFalse(rule(root + "/AppTranslocation"))
        XCTAssertFalse(rule(root + "/AppTranslocation/" + UpdateLocationTestWorld.translocationIdentifier + "/nested"))
        XCTAssertFalse(rule(UpdateLocationTestWorld.translocationIdentifier))
        XCTAssertFalse(UpdateLocationFileSystem.translocationMountPointRule(temporaryDirectory: "/")(root))
    }
    
    func testRejectsTranslocationWhenMountPointRuleDeclines() {
        let fixture = UpdateLocationTranslocationFixture.make()
        let context = fixture.world.context(mountPointRule: { _ in false })
        XCTAssertNil(UpdateLocation.installedURL(for: fixture.runtimeURL, fileSystem: context))
    }
    
    func testRejectsTranslocationWithUntrustedSource() {
        var fixture = UpdateLocationTranslocationFixture.make()
        fixture.world.mount = fixture.mount(source: UpdateLocationTestWorld.home + "/Desktop/MoniLite.app")
        XCTAssertNil(fixture.resolved())
    }
    
    func testRejectsTranslocationNotUnderExactDComponent() {
        var fixture = UpdateLocationTranslocationFixture.make()
        let wrongRuntime = fixture.mountPoint + "/e/MoniLite.app"
        fixture.world.addBundle(at: wrongRuntime, bundleInode: 4242, executableInode: 4343)
        let url = URL(fileURLWithPath: wrongRuntime, isDirectory: true)
        XCTAssertNil(UpdateLocation.installedURL(for: url, fileSystem: fixture.world.context()))
    }
    
    func testRejectsTranslocationWithMismatchedInodes() {
        var bundleMismatch = UpdateLocationTranslocationFixture.make()
        bundleMismatch.world.addDirectory(bundleMismatch.runtimePath, inode: 9001)
        XCTAssertNil(bundleMismatch.resolved())
        
        var executableMismatch = UpdateLocationTranslocationFixture.make()
        executableMismatch.world.addRegularFile(
            executableMismatch.runtimePath + "/Contents/MacOS/MoniLite",
            inode: 9002
        )
        XCTAssertNil(executableMismatch.resolved())
    }
    
    func testRejectsTranslocationWithMissingOrReplacedSource() {
        var missingSource = UpdateLocationTranslocationFixture.make()
        missingSource.world.entries.removeValue(forKey: missingSource.sourcePath)
        XCTAssertNil(missingSource.resolved())
        
        var replacedSource = UpdateLocationTranslocationFixture.make()
        replacedSource.world.addDirectory(replacedSource.sourcePath, inode: 7001)
        XCTAssertNil(replacedSource.resolved())
    }
    
    func testRejectsTranslocationWithSymbolicLinks() {
        var runtimeBundleLink = UpdateLocationTranslocationFixture.make()
        runtimeBundleLink.world.addSymbolicLink(runtimeBundleLink.runtimePath)
        XCTAssertNil(runtimeBundleLink.resolved())
        
        var runtimeDirectoryLink = UpdateLocationTranslocationFixture.make()
        runtimeDirectoryLink.world.addSymbolicLink(runtimeDirectoryLink.mountPoint + "/d")
        XCTAssertNil(runtimeDirectoryLink.resolved())
        
        var runtimeExecutableLink = UpdateLocationTranslocationFixture.make()
        runtimeExecutableLink.world.addSymbolicLink(runtimeExecutableLink.runtimePath + "/Contents/MacOS/MoniLite")
        XCTAssertNil(runtimeExecutableLink.resolved())
        
        var sourceRootLink = UpdateLocationTranslocationFixture.make()
        sourceRootLink.world.addSymbolicLink("/Applications")
        XCTAssertNil(sourceRootLink.resolved())
        
        var sourceBundleLink = UpdateLocationTranslocationFixture.make()
        sourceBundleLink.world.addSymbolicLink(sourceBundleLink.sourcePath)
        XCTAssertNil(sourceBundleLink.resolved())
    }
    
    func testRejectsSameNameBundleUnderAppTranslocationWithoutMount() {
        var world = UpdateLocationTestWorld()
        let runtimePath = UpdateLocationTestWorld.tempRoot + "/AppTranslocation/"
            + UpdateLocationTestWorld.translocationIdentifier + "/d/MoniLite.app"
        world.addBundle(at: runtimePath, bundleInode: 4242, executableInode: 4343)
        world.addBundle(at: "/Applications/MoniLite.app", bundleInode: 4242, executableInode: 4343)
        XCTAssertNil(Self.resolve(runtimePath, world: world))
    }
    
    // MARK: - Real temporary directories
    
    func testTemporaryDirectoryAcceptsIntactBundle() throws {
        let directory = try UpdateLocationTemporaryDirectory()
        defer { directory.remove() }
        let bundle = try directory.makeBundle()
        let resolved = UpdateLocation.installedURL(for: bundle, fileSystem: directory.context())
        XCTAssertEqual(resolved?.path, bundle.path)
    }
    
    func testTemporaryDirectoryRejectsMissingExecutable() throws {
        let directory = try UpdateLocationTemporaryDirectory()
        defer { directory.remove() }
        let bundle = try directory.makeBundle(executable: false)
        XCTAssertNil(UpdateLocation.installedURL(for: bundle, fileSystem: directory.context()))
    }
    
    func testTemporaryDirectoryRejectsUntrustedSiblingLocation() throws {
        let directory = try UpdateLocationTemporaryDirectory()
        defer { directory.remove() }
        let bundle = directory.root.appendingPathComponent("MoniLite.app", isDirectory: true)
        try directory.createBundleTree(at: bundle)
        XCTAssertNil(UpdateLocation.installedURL(for: bundle, fileSystem: directory.context()))
    }
    
    func testTemporaryDirectoryRejectsSymbolicLinkExecutableAndBundle() throws {
        let directory = try UpdateLocationTemporaryDirectory()
        defer { directory.remove() }
        let bundle = try directory.makeBundle()
        let executable = bundle.appendingPathComponent("Contents/MacOS/MoniLite")
        let savedExecutable = directory.root.appendingPathComponent("saved-executable")
        try FileManager.default.moveItem(at: executable, to: savedExecutable)
        try FileManager.default.createSymbolicLink(at: executable, withDestinationURL: savedExecutable)
        XCTAssertNil(UpdateLocation.installedURL(for: bundle, fileSystem: directory.context()))
        
        try FileManager.default.removeItem(at: executable)
        try FileManager.default.moveItem(at: savedExecutable, to: executable)
        XCTAssertNotNil(UpdateLocation.installedURL(for: bundle, fileSystem: directory.context()))
        
        let realBundle = directory.root.appendingPathComponent("MoniLite-real.app", isDirectory: true)
        try FileManager.default.moveItem(at: bundle, to: realBundle)
        try FileManager.default.createSymbolicLink(at: bundle, withDestinationURL: realBundle)
        XCTAssertNil(UpdateLocation.installedURL(for: bundle, fileSystem: directory.context()))
    }
    
    func testTemporaryDirectoryRejectsSymbolicLinkApplicationsDirectory() throws {
        let directory = try UpdateLocationTemporaryDirectory()
        defer { directory.remove() }
        let realApplications = directory.root.appendingPathComponent("Applications-real", isDirectory: true)
        let bundle = realApplications.appendingPathComponent("MoniLite.app", isDirectory: true)
        try directory.createBundleTree(at: bundle)
        let applications = directory.root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: applications, withDestinationURL: realApplications)
        let linkedBundle = applications.appendingPathComponent("MoniLite.app", isDirectory: true)
        XCTAssertNil(UpdateLocation.installedURL(for: linkedBundle, fileSystem: directory.context()))
    }
    
    func testTemporaryDirectoryRejectsNonCanonicalURLs() throws {
        let directory = try UpdateLocationTemporaryDirectory()
        defer { directory.remove() }
        let bundle = try directory.makeBundle()
        let context = directory.context()
        guard let dotted = URL(string: "file://" + bundle.path + "/../MoniLite.app/") else {
            return XCTFail("Could not build dotted URL")
        }
        XCTAssertNil(UpdateLocation.installedURL(for: dotted, fileSystem: context))
        guard let plain = URL(string: String(bundle.absoluteString.dropLast())) else {
            return XCTFail("Could not build plain URL")
        }
        XCTAssertNil(UpdateLocation.installedURL(for: plain, fileSystem: context))
    }
    
    // MARK: - Public entry
    
    func testPublicEntryRejectsMissingBundle() {
        let missing = URL(
            fileURLWithPath: "/private/var/folders/zz/UpdateLocation-no-such-bundle/MoniLite.app",
            isDirectory: true
        )
        XCTAssertNil(UpdateLocation.installedURL(for: missing))
    }
    
    // MARK: - Fixtures
    
    private static func normalWorld(at bundlePath: String) -> UpdateLocationTestWorld {
        var world = UpdateLocationTestWorld()
        world.addBundle(at: bundlePath, bundleInode: 100, executableInode: 101)
        return world
    }
    
    private static func resolve(_ path: String, world: UpdateLocationTestWorld) -> URL? {
        UpdateLocation.installedURL(
            for: URL(fileURLWithPath: path, isDirectory: true),
            fileSystem: world.context()
        )
    }
}

private struct UpdateLocationTestWorld {
    static let home = "/Users/monilite-tests"
    static let tempRoot = "/private/var/folders/zz/00000000000000000000000000000000/T"
    static let translocationIdentifier = "6C3E4062-1B2A-4F90-9A34-2D6E0C4B8A71"
    let homeDirectory: String
    let temporaryRoot: String
    var entries: [String: UpdateLocationFileStatus]
    var mount: UpdateLocationMount?
    
    init(
        homeDirectory: String = UpdateLocationTestWorld.home,
        temporaryRoot: String = UpdateLocationTestWorld.tempRoot
    ) {
        self.homeDirectory = homeDirectory
        self.temporaryRoot = temporaryRoot
        self.entries = [:]
        self.mount = nil
    }
    
    func context(systemAlias: Bool = true, mountPointRule: ((String) -> Bool)? = nil) -> UpdateLocationFileSystem {
        UpdateLocationFileSystem(
            readFileStatus: { self.entries[$0] },
            readMount: { _ in self.mount },
            homeDirectory: self.homeDirectory,
            hasSystemVarAlias: systemAlias,
            isPlausibleTranslocationMountPoint: mountPointRule ?? UpdateLocationFileSystem.translocationMountPointRule(
                temporaryDirectory: self.temporaryRoot
            )
        )
    }
    
    mutating func addDirectory(_ path: String, inode: UInt64) {
        self.entries[path] = UpdateLocationFileStatus(
            isDirectory: true,
            isRegularFile: false,
            isSymbolicLink: false,
            inode: inode
        )
    }
    
    mutating func addRegularFile(_ path: String, inode: UInt64) {
        self.entries[path] = UpdateLocationFileStatus(
            isDirectory: false,
            isRegularFile: true,
            isSymbolicLink: false,
            inode: inode
        )
    }
    
    mutating func addSymbolicLink(_ path: String) {
        self.entries[path] = UpdateLocationFileStatus(
            isDirectory: false,
            isRegularFile: false,
            isSymbolicLink: true,
            inode: 0
        )
    }
    
    mutating func addDirectoryChain(to path: String, inode: UInt64) {
        let components = path.split(separator: "/").map(String.init)
        var current = ""
        for (index, component) in components.enumerated() {
            current += "/" + component
            if index == components.count - 1 {
                self.addDirectory(current, inode: inode)
            } else if self.entries[current] == nil {
                self.addDirectory(current, inode: UInt64(1000 + index))
            }
        }
    }
    
    mutating func addBundle(at path: String, bundleInode: UInt64, executableInode: UInt64) {
        self.addDirectoryChain(to: path, inode: bundleInode)
        self.addDirectoryChain(to: path + "/Contents", inode: bundleInode + 1)
        self.addDirectoryChain(to: path + "/Contents/MacOS", inode: bundleInode + 2)
        self.addRegularFile(path + "/Contents/MacOS/MoniLite", inode: executableInode)
    }
}

private struct UpdateLocationTranslocationFixture {
    var world: UpdateLocationTestWorld
    let mountPoint: String
    let runtimePath: String
    let sourcePath: String
    
    static func make(
        source: String = "/Applications/MoniLite.app",
        mountPoint: String? = nil
    ) -> UpdateLocationTranslocationFixture {
        var world = UpdateLocationTestWorld()
        let resolvedMountPoint = mountPoint
            ?? (world.temporaryRoot + "/AppTranslocation/" + UpdateLocationTestWorld.translocationIdentifier)
        let runtimePath = resolvedMountPoint + "/d/MoniLite.app"
        world.addBundle(at: runtimePath, bundleInode: 4242, executableInode: 4343)
        world.addBundle(at: source, bundleInode: 4242, executableInode: 4343)
        world.mount = UpdateLocationMount(
            fileSystemType: "nullfs",
            isReadOnly: true,
            source: source,
            mountPoint: resolvedMountPoint
        )
        return UpdateLocationTranslocationFixture(
            world: world,
            mountPoint: resolvedMountPoint,
            runtimePath: runtimePath,
            sourcePath: source
        )
    }
    
    var runtimeURL: URL {
        URL(fileURLWithPath: self.runtimePath, isDirectory: true)
    }
    
    func resolved() -> URL? {
        UpdateLocation.installedURL(for: self.runtimeURL, fileSystem: self.world.context())
    }
    
    func mount(
        type: String = "nullfs",
        readOnly: Bool = true,
        source: String? = nil,
        mountPoint: String? = nil
    ) -> UpdateLocationMount {
        UpdateLocationMount(
            fileSystemType: type,
            isReadOnly: readOnly,
            source: source ?? self.sourcePath,
            mountPoint: mountPoint ?? self.mountPoint
        )
    }
}

private final class UpdateLocationTemporaryDirectory {
    let root: URL
    
    init() throws {
        let raw = FileManager.default.temporaryDirectory
            .appendingPathComponent("UpdateLocation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
        self.root = URL(fileURLWithPath: Self.realPath(raw.path), isDirectory: true)
    }
    
    func remove() {
        try? FileManager.default.removeItem(at: self.root)
    }
    
    func makeBundle(executable: Bool = true) throws -> URL {
        let bundle = self.root
            .appendingPathComponent("Applications", isDirectory: true)
            .appendingPathComponent("MoniLite.app", isDirectory: true)
        try self.createBundleTree(at: bundle, executable: executable)
        return bundle
    }
    
    func createBundleTree(at bundle: URL, executable: Bool = true) throws {
        let macos = bundle
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
        if executable {
            try Data("#!/bin/sh\n".utf8).write(to: macos.appendingPathComponent("MoniLite"))
        }
    }
    
    func context() -> UpdateLocationFileSystem {
        UpdateLocationFileSystem(
            readFileStatus: UpdateLocationFileSystem.readLiveFileStatus,
            readMount: UpdateLocationFileSystem.readLiveMount,
            homeDirectory: self.root.path,
            hasSystemVarAlias: false,
            isPlausibleTranslocationMountPoint: { _ in false }
        )
    }
    
    private static func realPath(_ path: String) -> String {
        var resolved = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard realpath(path, &resolved) != nil else { return path }
        return String(cString: resolved)
    }
}
