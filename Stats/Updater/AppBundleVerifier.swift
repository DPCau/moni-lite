//
//  AppBundleVerifier.swift
//  Stats
//
//  Validates metadata, architecture, symlinks, and code signatures of an extracted update.
//

import Foundation

enum CodeSignatureKind: Equatable {
    case developerID(teamIdentifier: String?)
    case adHoc
    case other

    var isAdHoc: Bool {
        self == .adHoc
    }

    var isTrustedForAutomaticInstallation: Bool {
        if case .developerID(let teamIdentifier) = self, let teamIdentifier, !teamIdentifier.isEmpty {
            return true
        }
        return false
    }

    var isAllowedForManualInstallation: Bool {
        switch self {
        case .developerID, .adHoc:
            return true
        case .other:
            return false
        }
    }
}

struct CodeSignatureInfo: Equatable {
    let identifier: String
    let kind: CodeSignatureKind
}

protocol CodeSignatureVerifying {
    func verify(appURL: URL, expectedIdentifier: String) throws -> CodeSignatureInfo
}

protocol MachOArchitectureReading {
    func architectures(of executableURL: URL) throws -> Set<String>
}

enum BundleVerificationError: Error, Equatable {
    case unsafeExtractionLayout
    case unsafeSymlink(String)
    case invalidInfoPlist
    case invalidBundleIdentifier
    case invalidBundleVersion
    case invalidMinimumSystemVersion
    case minimumSystemTooHigh
    case invalidExecutable
    case unsupportedArchitecture
    case invalidSignature
}

struct VerifiedAppBundle: Equatable {
    let appURL: URL
    let signature: CodeSignatureKind
    let architectures: Set<String>
    let minimumSystemVersion: String
}

struct AppBundleVerifier {
    static let expectedBundleIdentifier = "com.dpcau.monilite"

    let fileManager: FileManager
    let currentSystemVersion: OperatingSystemVersion
    let currentArchitecture: String
    let signatureVerifier: CodeSignatureVerifying
    let architectureReader: MachOArchitectureReading

    init(
        fileManager: FileManager = .default,
        currentSystemVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
        currentArchitecture: String = Self.runningArchitecture,
        signatureVerifier: CodeSignatureVerifying = SystemCodeSignatureVerifier(),
        architectureReader: MachOArchitectureReading = LipoArchitectureReader()
    ) {
        self.fileManager = fileManager
        self.currentSystemVersion = currentSystemVersion
        self.currentArchitecture = currentArchitecture
        self.signatureVerifier = signatureVerifier
        self.architectureReader = architectureReader
    }

    static var runningArchitecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }

    func verify(extractedRoot: URL, expectedVersion: SemanticVersion) throws -> VerifiedAppBundle {
        let children = try self.fileManager.contentsOfDirectory(
            at: extractedRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        )
        guard children.count == 1, children[0].lastPathComponent == "MoniLite.app" else {
            throw BundleVerificationError.unsafeExtractionLayout
        }
        let appURL = children[0]
        let rootValues = try appURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw BundleVerificationError.unsafeExtractionLayout
        }
        try self.validateTree(at: appURL)

        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        let macOSURL = contentsURL.appendingPathComponent("MacOS", isDirectory: true)
        let infoURL = contentsURL.appendingPathComponent("Info.plist")
        guard try self.isPlainDirectory(contentsURL), try self.isPlainDirectory(macOSURL), try self.isPlainFile(infoURL) else {
            throw BundleVerificationError.unsafeExtractionLayout
        }

        guard let infoData = try? Data(contentsOf: infoURL),
              let info = try? PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any] else {
            throw BundleVerificationError.invalidInfoPlist
        }
        guard let bundleIdentifier = info["CFBundleIdentifier"] as? String,
              bundleIdentifier == Self.expectedBundleIdentifier else {
            throw BundleVerificationError.invalidBundleIdentifier
        }
        guard let versionString = info["CFBundleShortVersionString"] as? String,
              let bundleVersion = SemanticVersion(versionString),
              bundleVersion == expectedVersion else {
            throw BundleVerificationError.invalidBundleVersion
        }
        guard let minimumString = info["LSMinimumSystemVersion"] as? String,
              let minimum = SystemVersionNumber(minimumString) else {
            throw BundleVerificationError.invalidMinimumSystemVersion
        }
        guard minimum <= SystemVersionNumber(self.currentSystemVersion) else {
            throw BundleVerificationError.minimumSystemTooHigh
        }
        guard let executableName = info["CFBundleExecutable"] as? String,
              Self.isSafeSinglePathComponent(executableName) else {
            throw BundleVerificationError.invalidExecutable
        }
        let executableURL = macOSURL.appendingPathComponent(executableName)
        guard try self.isPlainFile(executableURL) else {
            throw BundleVerificationError.invalidExecutable
        }

        let architectures = try self.architectureReader.architectures(of: executableURL)
        guard !self.currentArchitecture.isEmpty,
              architectures.contains(self.currentArchitecture) else {
            throw BundleVerificationError.unsupportedArchitecture
        }
        let signature = try self.signatureVerifier.verify(
            appURL: appURL,
            expectedIdentifier: Self.expectedBundleIdentifier
        )
        return VerifiedAppBundle(
            appURL: appURL,
            signature: signature.kind,
            architectures: architectures,
            minimumSystemVersion: minimumString
        )
    }

    private func validateTree(at appURL: URL) throws {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let enumerator = self.fileManager.enumerator(
            at: appURL,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            throw BundleVerificationError.unsafeExtractionLayout
        }
        for case let itemURL as URL in enumerator {
            let values = try itemURL.resourceValues(forKeys: Set(keys))
            if values.isSymbolicLink == true {
                let target = try self.fileManager.destinationOfSymbolicLink(atPath: itemURL.path)
                try self.validateSymlink(target: target, linkURL: itemURL, rootURL: appURL)
            } else if values.isDirectory != true && values.isRegularFile != true {
                throw BundleVerificationError.unsafeExtractionLayout
            }
        }
    }

    private func validateSymlink(target: String, linkURL: URL, rootURL: URL) throws {
        guard !target.isEmpty,
              !target.hasPrefix("/"),
              !target.contains("\\"),
              !target.contains(":"),
              !target.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            throw BundleVerificationError.unsafeSymlink(linkURL.lastPathComponent)
        }
        let rootPrefix = rootURL.standardizedFileURL.path + "/"
        guard linkURL.standardizedFileURL.path.hasPrefix(rootPrefix) else {
            throw BundleVerificationError.unsafeSymlink(linkURL.lastPathComponent)
        }
        let relativePath = String(linkURL.standardizedFileURL.path.dropFirst(rootPrefix.count))
        var parts = relativePath.split(separator: "/").map(String.init)
        guard !parts.isEmpty else {
            throw BundleVerificationError.unsafeSymlink(linkURL.lastPathComponent)
        }
        parts.removeLast()

        for component in target.split(separator: "/", omittingEmptySubsequences: false) {
            let value = String(component)
            if value.isEmpty {
                throw BundleVerificationError.unsafeSymlink(linkURL.lastPathComponent)
            }
            if value == "." {
                continue
            }
            if value == ".." {
                guard !parts.isEmpty else {
                    throw BundleVerificationError.unsafeSymlink(linkURL.lastPathComponent)
                }
                parts.removeLast()
            } else {
                parts.append(value)
            }
        }
        let resolved = rootURL.appendingPathComponent(parts.joined(separator: "/")).standardizedFileURL
        guard resolved.path == rootURL.standardizedFileURL.path || resolved.path.hasPrefix(rootPrefix) else {
            throw BundleVerificationError.unsafeSymlink(linkURL.lastPathComponent)
        }
        let realRoot = rootURL.resolvingSymlinksInPath().path
        let realResolved = resolved.resolvingSymlinksInPath().path
        guard realResolved == realRoot || realResolved.hasPrefix(realRoot + "/") else {
            throw BundleVerificationError.unsafeSymlink(linkURL.lastPathComponent)
        }
        guard self.fileManager.fileExists(atPath: resolved.path) else {
            throw BundleVerificationError.unsafeSymlink(linkURL.lastPathComponent)
        }
    }

    private func isPlainDirectory(_ url: URL) throws -> Bool {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    private func isPlainFile(_ url: URL) throws -> Bool {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        return values.isRegularFile == true && values.isSymbolicLink != true
    }

    private static func isSafeSinglePathComponent(_ value: String) -> Bool {
        !value.isEmpty &&
            value != "." &&
            value != ".." &&
            !value.contains("/") &&
            !value.contains("\\") &&
            !value.contains(":") &&
            !value.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F })
    }
}

struct SystemVersionNumber: Comparable {
    let major: Int
    let minor: Int
    let patch: Int

    init?(_ raw: String) {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ".", omittingEmptySubsequences: false)
            .map(String.init)
        guard (1...3).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              let major = Int(parts[0]) else {
            return nil
        }
        self.major = major
        self.minor = parts.count > 1 ? Int(parts[1]) ?? -1 : 0
        self.patch = parts.count > 2 ? Int(parts[2]) ?? -1 : 0
        guard self.minor >= 0, self.patch >= 0 else { return nil }
    }

    init(_ version: OperatingSystemVersion) {
        self.major = version.majorVersion
        self.minor = version.minorVersion
        self.patch = version.patchVersion
    }

    static func < (lhs: SystemVersionNumber, rhs: SystemVersionNumber) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

struct SystemCodeSignatureVerifier: CodeSignatureVerifying {
    let processRunner: ProcessRunning

    init(processRunner: ProcessRunning = SystemProcessRunner()) {
        self.processRunner = processRunner
    }

    func verify(appURL: URL, expectedIdentifier: String) throws -> CodeSignatureInfo {
        let codesign = URL(fileURLWithPath: "/usr/bin/codesign")
        let verification: ProcessOutput
        do {
            verification = try self.processRunner.run(
                codesign,
                arguments: ["--verify", "--deep", "--strict", "--verbose=2", appURL.path],
                timeout: 60
            )
        } catch {
            throw BundleVerificationError.invalidSignature
        }
        guard verification.status == 0 else {
            throw BundleVerificationError.invalidSignature
        }
        let details: ProcessOutput
        do {
            details = try self.processRunner.run(
                codesign,
                arguments: ["-dv", "--verbose=4", appURL.path],
                timeout: 30
            )
        } catch {
            throw BundleVerificationError.invalidSignature
        }
        guard details.status == 0 else {
            throw BundleVerificationError.invalidSignature
        }
        var values: [String: String] = [:]
        var authorities: [String] = []
        for rawLine in details.combinedText.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let separator = line.firstIndex(of: "=") else { continue }
            let key = line[..<separator].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            if key == "Authority" {
                authorities.append(value)
            } else {
                values[key] = value
            }
        }
        guard values["Identifier"] == expectedIdentifier else {
            throw BundleVerificationError.invalidSignature
        }
        let teamIdentifier = values["TeamIdentifier"].flatMap { $0 == "not set" ? nil : $0 }
        let kind: CodeSignatureKind
        if values["Signature"]?.lowercased() == "adhoc" {
            kind = .adHoc
        } else if authorities.contains(where: { $0.hasPrefix("Developer ID Application:") }) {
            kind = .developerID(teamIdentifier: teamIdentifier)
        } else {
            kind = .other
        }
        return CodeSignatureInfo(identifier: expectedIdentifier, kind: kind)
    }
}

struct LipoArchitectureReader: MachOArchitectureReading {
    let processRunner: ProcessRunning

    init(processRunner: ProcessRunning = SystemProcessRunner()) {
        self.processRunner = processRunner
    }

    func architectures(of executableURL: URL) throws -> Set<String> {
        let result: ProcessOutput
        do {
            result = try self.processRunner.run(
                URL(fileURLWithPath: "/usr/bin/lipo"),
                arguments: ["-archs", executableURL.path],
                timeout: 15
            )
        } catch {
            throw BundleVerificationError.unsupportedArchitecture
        }
        guard result.status == 0 else {
            throw BundleVerificationError.unsupportedArchitecture
        }
        let architectures = Set(
            result.combinedText
                .split(whereSeparator: \.isWhitespace)
                .map(String.init)
                .filter { !$0.isEmpty }
        )
        guard !architectures.isEmpty else {
            throw BundleVerificationError.unsupportedArchitecture
        }
        return architectures
    }
}

protocol UpdateArchiveExtracting {
    func extract(archiveURL: URL, to destinationDirectory: URL) throws
}

struct DittoArchiveExtractor: UpdateArchiveExtracting {
    let processRunner: ProcessRunning

    init(processRunner: ProcessRunning = SystemProcessRunner()) {
        self.processRunner = processRunner
    }

    func extract(archiveURL: URL, to destinationDirectory: URL) throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: destinationDirectory.path) {
            try fileManager.removeItem(at: destinationDirectory)
        }
        try fileManager.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        let result: ProcessOutput
        do {
            result = try self.processRunner.run(
                URL(fileURLWithPath: "/usr/bin/ditto"),
                arguments: ["-x", "-k", archiveURL.path, destinationDirectory.path],
                timeout: 120
            )
        } catch {
            throw BundleVerificationError.unsafeExtractionLayout
        }
        guard result.status == 0 else {
            throw BundleVerificationError.unsafeExtractionLayout
        }
    }
}

struct VerifiedPackage: Equatable {
    let appURL: URL
    let signature: CodeSignatureKind
    let architectures: Set<String>
}

protocol UpdatePackageVerifying {
    func verify(
        archiveURL: URL,
        destinationDirectory: URL,
        expectedVersion: SemanticVersion
    ) async throws -> VerifiedPackage
}

final class UpdatePackageVerifier: UpdatePackageVerifying {
    private let fileManager: FileManager
    private let extractor: UpdateArchiveExtracting
    private let bundleVerifier: AppBundleVerifier

    init(
        fileManager: FileManager = .default,
        extractor: UpdateArchiveExtracting = DittoArchiveExtractor(),
        bundleVerifier: AppBundleVerifier = AppBundleVerifier()
    ) {
        self.fileManager = fileManager
        self.extractor = extractor
        self.bundleVerifier = bundleVerifier
    }

    func verify(
        archiveURL: URL,
        destinationDirectory: URL,
        expectedVersion: SemanticVersion
    ) async throws -> VerifiedPackage {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let report = try ZipArchiveInspector.inspect(fileURL: archiveURL)
                    guard report.topLevelEntries == Set(["MoniLite.app"]) else {
                        throw BundleVerificationError.unsafeExtractionLayout
                    }
                    let extractedRoot = destinationDirectory.appendingPathComponent("Extracted", isDirectory: true)
                    if self.fileManager.fileExists(atPath: extractedRoot.path) {
                        try self.fileManager.removeItem(at: extractedRoot)
                    }
                    try self.fileManager.createDirectory(at: extractedRoot, withIntermediateDirectories: true)
                    do {
                        try self.extractor.extract(archiveURL: archiveURL, to: extractedRoot)
                        let result = try self.bundleVerifier.verify(
                            extractedRoot: extractedRoot,
                            expectedVersion: expectedVersion
                        )
                        continuation.resume(returning: VerifiedPackage(
                            appURL: result.appURL,
                            signature: result.signature,
                            architectures: result.architectures
                        ))
                    } catch {
                        try? self.fileManager.removeItem(at: extractedRoot)
                        continuation.resume(throwing: error)
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
