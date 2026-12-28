//
//  UpdateLocation.swift
//  Moni Lite
//
//  Resolves the running app bundle to its trusted on-disk installation path.
//  Only the two normal install locations are accepted when every path
//  component is a real, non-symbolic-link directory with the expected bundle
//  layout. A system read-only App Translocation is accepted only when its
//  nullfs source, mount point, and bundle and executable inodes match one of
//  those trusted installations exactly. Writability, the effective user, the
//  bundle identifier, and the release channel are left to the caller.
//

import Darwin
import Foundation

/// One `lstat` observation used by the installed-location parser.
struct UpdateLocationFileStatus: Equatable {
    let isDirectory: Bool
    let isRegularFile: Bool
    let isSymbolicLink: Bool
    let inode: UInt64
}

/// The public `statfs` fields that matter for trusting a mount.
struct UpdateLocationMount: Equatable {
    let fileSystemType: String
    let isReadOnly: Bool
    let source: String
    let mountPoint: String
}

/// Injectable file-system and mount probes so the parser is testable offline.
/// Production callers use `.live`; tests record observations or use a real
/// temporary directory instead of touching an installed app.
struct UpdateLocationFileSystem {
    let readFileStatus: (String) -> UpdateLocationFileStatus?
    let readMount: (String) -> UpdateLocationMount?
    let homeDirectory: String
    let hasSystemVarAlias: Bool
    let isPlausibleTranslocationMountPoint: (String) -> Bool
    
    static var live: UpdateLocationFileSystem {
        let target = try? FileManager.default.destinationOfSymbolicLink(atPath: "/var")
        return UpdateLocationFileSystem(
            readFileStatus: Self.readLiveFileStatus,
            readMount: Self.readLiveMount,
            homeDirectory: Self.trimmedDirectoryPath(FileManager.default.homeDirectoryForCurrentUser.path),
            hasSystemVarAlias: target == "private/var" || target == "/private/var",
            isPlausibleTranslocationMountPoint: Self.translocationMountPointRule(
                temporaryDirectory: Self.systemTemporaryDirectory()
            )
        )
    }
}

extension UpdateLocationFileSystem {
    // Bundle may abbreviate a LaunchServices /private/var/folders URL.
    // Expand only the OS alias, never a link in a user-controlled path.
    func runtimePath(_ path: String) -> String {
        self.hasSystemVarAlias && path.hasPrefix("/var/folders/") ? "/private" + path : path
    }
    
    /// System App Translocation mounts live below the per-user temp directory as
    /// `.../T/AppTranslocation/<UUID>`; anything else is not that system mount.
    static func translocationMountPointRule(temporaryDirectory: String) -> (String) -> Bool {
        let root = Self.trimmedDirectoryPath(temporaryDirectory)
        return { mountPoint in
            guard !root.isEmpty, root != "/" else { return false }
            let prefix = root + "/AppTranslocation/"
            guard mountPoint.hasPrefix(prefix) else { return false }
            let identifier = String(mountPoint.dropFirst(prefix.count))
            guard !identifier.isEmpty, !identifier.contains("/") else { return false }
            return UUID(uuidString: identifier) != nil
        }
    }
    
    private static func trimmedDirectoryPath(_ path: String) -> String {
        var trimmed = path
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }
    
    static func readLiveFileStatus(_ path: String) -> UpdateLocationFileStatus? {
        var attributes = stat()
        guard lstat(path, &attributes) == 0 else { return nil }
        let kind = attributes.st_mode & S_IFMT
        return UpdateLocationFileStatus(
            isDirectory: kind == S_IFDIR,
            isRegularFile: kind == S_IFREG,
            isSymbolicLink: kind == S_IFLNK,
            inode: attributes.st_ino
        )
    }
    
    private static func mountString<T>(_ field: T) -> String {
        withUnsafeBytes(of: field) { bytes in
            guard let end = bytes.firstIndex(of: 0) else { return "" }
            return String(bytes: bytes[..<end], encoding: .utf8) ?? ""
        }
    }
    
    // Query the mount covering this bundle, not every mounted volume.
    static func readLiveMount(_ path: String) -> UpdateLocationMount? {
        var entry = statfs()
        guard statfs(path, &entry) == 0 else { return nil }
        return UpdateLocationMount(
            fileSystemType: Self.mountString(entry.f_fstypename),
            isReadOnly: entry.f_flags & UInt32(MNT_RDONLY) != 0,
            source: Self.mountString(entry.f_mntfromname),
            mountPoint: Self.mountString(entry.f_mntonname)
        )
    }
    
    // `confstr` reports the real per-user temp directory even inside a sandbox,
    // and `realpath` resolves the `/var` -> `/private/var` entry that Foundation
    // keeps abbreviated. App Translocation mounts are created below this path.
    private static func systemTemporaryDirectory() -> String {
        let required = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
        guard required > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: required)
        let written = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, required)
        guard written > 0, written <= required else { return "" }
        var resolved = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard realpath(buffer, &resolved) != nil else { return "" }
        return String(cString: resolved)
    }
}

enum UpdateLocation {
    private static let bundleName = "MoniLite.app"
    
    /// Returns the trusted installed bundle for `bundleURL`, or nil when the
    /// running bundle is neither installed directly nor translocated from it.
    static func installedURL(for bundleURL: URL) -> URL? {
        Self.installedURL(for: bundleURL, fileSystem: .live)
    }
    
    /// Injectable core of `installedURL(for:)`. No location is inferred from a
    /// file name or bundle identifier; the path shape and inodes must match.
    static func installedURL(for bundleURL: URL, fileSystem: UpdateLocationFileSystem) -> URL? {
        guard let rawPath = Self.canonicalPath(of: bundleURL, isDirectory: true) else { return nil }
        let allowed = Self.trustedInstallPaths(fileSystem: fileSystem)
        if allowed.contains(rawPath) {
            guard Self.bundleIdentity(at: rawPath, fileSystem: fileSystem) != nil else { return nil }
            return URL(fileURLWithPath: rawPath, isDirectory: true)
        }
        
        let path = fileSystem.runtimePath(rawPath)
        let suffix = "/d/" + Self.bundleName
        guard path.hasSuffix(suffix),
              fileSystem.isPlausibleTranslocationMountPoint(String(path.dropLast(suffix.count))),
              let mount = fileSystem.readMount(path),
              mount.fileSystemType == "nullfs", mount.isReadOnly,
              path == mount.mountPoint + suffix,
              allowed.contains(mount.source),
              let runtime = Self.bundleIdentity(at: path, fileSystem: fileSystem),
              let installed = Self.bundleIdentity(at: mount.source, fileSystem: fileSystem),
              runtime == installed else { return nil }
        return URL(fileURLWithPath: mount.source, isDirectory: true)
    }
    
    // Callers separately validate the bundle with installedURL(for:). Compare
    // the exact runtime executable path, not just the installation it maps to:
    // two distinct translocation mounts are not the same process origin.
    static func executable(
        _ executableURL: URL?, matchesBundleAt bundleURL: URL, fileSystem: UpdateLocationFileSystem = .live
    ) -> Bool {
        // Foundation may express Bundle.executableURL relative to its bundle.
        // Form its absolute URL without following symlinks on disk.
        guard let executableURL,
              let executable = Self.canonicalPath(of: executableURL.absoluteURL, isDirectory: false),
              let bundle = Self.canonicalPath(of: bundleURL, isDirectory: true) else { return false }
        let expected = fileSystem.runtimePath(bundle) + "/Contents/MacOS/" + AppBundleVerifier.expectedExecutableName
        return fileSystem.runtimePath(executable) == expected
    }
    
    private static func trustedInstallPaths(fileSystem: UpdateLocationFileSystem) -> [String] {
        let system = "/Applications/" + Self.bundleName
        guard Self.isCanonicalPath(fileSystem.homeDirectory) else { return [system] }
        return [system, fileSystem.homeDirectory + system]
    }
    
    private static func isCanonicalPath(_ path: String) -> Bool {
        let components = path.split(separator: "/")
        return !components.isEmpty && !components.contains(".") && !components.contains("..") &&
            !path.utf8.contains(0) && path == "/" + components.joined(separator: "/")
    }
    
    private static func canonicalPath(of url: URL, isDirectory: Bool) -> String? {
        guard url.isFileURL,
              url.baseURL == nil,
              url.host?.isEmpty ?? true,
              url.query == nil,
              url.fragment == nil,
              url.user == nil,
              url.password == nil,
              url.port == nil,
              Self.isCanonicalPath(url.path) else { return nil }
        let path = url.path
        guard url.absoluteString == URL(fileURLWithPath: path, isDirectory: isDirectory).absoluteString else {
            return nil
        }
        return path
    }
    
    private struct BundleIdentity: Equatable {
        let bundle: UInt64
        let executable: UInt64
    }
    
    /// Inspect each ancestor without following symbolic links. A nullfs mount
    /// uses a different device number but preserves the source file inodes.
    private static func bundleIdentity(at path: String, fileSystem: UpdateLocationFileSystem) -> BundleIdentity? {
        var current = ""
        var bundleInode: UInt64?
        for component in (path + "/Contents/MacOS").split(separator: "/") {
            current += "/" + component
            guard let status = fileSystem.readFileStatus(current),
                  status.isDirectory, !status.isSymbolicLink else { return nil }
            if current == path { bundleInode = status.inode }
        }
        guard let bundleInode,
              let executable = fileSystem.readFileStatus(current + "/" + AppBundleVerifier.expectedExecutableName),
              executable.isRegularFile, !executable.isSymbolicLink else { return nil }
        return BundleIdentity(bundle: bundleInode, executable: executable.inode)
    }
}
