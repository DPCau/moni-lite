//
//  AppUpdater.swift
//  Tests
//
//  Offline unit tests for the in-app updater, archive safety, and metadata validation.
//

import CryptoKit
import Foundation
import XCTest

@testable import MoniLite

final class SemanticVersionTests: XCTestCase {
    func testSemanticVersionPrecedenceFollowsSemVerTwo() throws {
        let ordered = [
            "1.0.0-alpha",
            "1.0.0-alpha.1",
            "1.0.0-alpha.beta",
            "1.0.0-beta",
            "1.0.0-beta.2",
            "1.0.0-beta.11",
            "1.0.0-rc.1",
            "1.0.0"
        ]
        let versions = try ordered.map { try XCTUnwrap(SemanticVersion($0)) }
        XCTAssertEqual(versions.sorted(), versions)
        XCTAssertLessThan(try XCTUnwrap(SemanticVersion("1.0.0-rc.1")), try XCTUnwrap(SemanticVersion("1.0.0")))
        XCTAssertLessThan(try XCTUnwrap(SemanticVersion("1.9.9")), try XCTUnwrap(SemanticVersion("2.0.0")))
    }
    
    func testBuildMetadataDoesNotAffectEqualityOrOrdering() throws {
        let plain = try XCTUnwrap(SemanticVersion("1.2.3"))
        let buildA = try XCTUnwrap(SemanticVersion("1.2.3+build.1"))
        let buildB = try XCTUnwrap(SemanticVersion("1.2.3+build.9"))
        XCTAssertEqual(plain, buildA)
        XCTAssertEqual(buildA, buildB)
        XCTAssertFalse(plain < buildA)
        XCTAssertFalse(buildA < plain)
        XCTAssertEqual(buildB.description, "1.2.3+build.9")
    }
    
    func testInvalidSemanticVersionsAreRejected() {
        let invalid = [
            "",
            "v",
            "1",
            "1.2",
            "1.2.3.4",
            "01.2.3",
            "1.02.3",
            "1.2.03",
            "1.2.3-",
            "1.2.3-01",
            "1.2.3-alpha..1",
            "1.2.3+",
            "1.2.3+build..1",
            "1.2.3-alpha_beta",
            "1.2.3+meta data"
        ]
        for raw in invalid {
            XCTAssertNil(SemanticVersion(raw), "Expected \(raw) to be rejected")
        }
        XCTAssertNotNil(SemanticVersion("v1.2.3-rc.1"))
        XCTAssertEqual(SemanticVersion("v1.2.3-rc.1")?.description, "1.2.3-rc.1")
    }
}

final class UpdateReleaseSelectionTests: XCTestCase {
    func testStableChannelFiltersDraftsAndPrereleasesAndSortsBySemVer() throws {
        let releases = try self.decodeReleases()
        let current = try XCTUnwrap(SemanticVersion("0.1.0"))
        let candidates = UpdateReleaseSelector.candidates(from: releases, currentVersion: current)
        XCTAssertEqual(candidates.map(\.version.description), ["0.3.0", "0.2.0"])
        XCTAssertEqual(candidates.first?.title, "Moni Lite 0.3.0")
        XCTAssertEqual(candidates.first?.releaseNotes, "Stable notes")
        XCTAssertNotNil(candidates.first?.publishedDate)
        XCTAssertEqual(candidates.first?.checksumAsset?.name, "SHA256SUMS")
        XCTAssertEqual(UpdateReleaseSelector.latestUpdate(from: releases, currentVersion: current)?.version.description, "0.3.0")
        XCTAssertNil(UpdateReleaseSelector.latestUpdate(from: releases, currentVersion: try XCTUnwrap(SemanticVersion("0.3.0"))))
    }
    
    func testPrereleaseChannelIncludesNewerPrereleaseAndSkipsDuplicateAssets() throws {
        let releases = try self.decodeReleases()
        let current = try XCTUnwrap(SemanticVersion("0.2.0-beta.1"))
        let candidates = UpdateReleaseSelector.candidates(from: releases, currentVersion: current)
        XCTAssertEqual(candidates.map(\.version.description), ["0.5.0-beta.1", "0.3.0", "0.2.0"])
        XCTAssertEqual(UpdateReleaseSelector.latestUpdate(from: releases, currentVersion: current)?.version.description, "0.5.0-beta.1")
        XCTAssertFalse(candidates.contains { $0.tagName == "v0.6.0" })
        XCTAssertFalse(candidates.contains { $0.tagName == "v0.1.5" })
    }
    
    func testGitHubReleaseJSONDecodesExpectedFields() throws {
        let releases = try self.decodeReleases()
        XCTAssertEqual(releases.count, 7)
        XCTAssertEqual(releases[0].assets.first?.browserDownloadURL, "https://github.com/DPCau/moni-lite/releases/download/v0.3.0/MoniLite.zip")
    }
    
    private func decodeReleases() throws -> [GitHubRelease] {
        let json = """
        [
          {
            "tag_name": "v0.3.0",
            "name": "Moni Lite 0.3.0",
            "body": "Stable notes",
            "draft": false,
            "prerelease": false,
            "published_at": "2026-02-01T12:00:00Z",
            "created_at": "2026-02-01T11:00:00Z",
            "assets": [
              {"name": "MoniLite.zip", "size": 300, "browser_download_url": "https://github.com/DPCau/moni-lite/releases/download/v0.3.0/MoniLite.zip"},
              {"name": "SHA256SUMS", "size": 80, "browser_download_url": "https://github.com/DPCau/moni-lite/releases/download/v0.3.0/SHA256SUMS"}
            ]
          },
          {
            "tag_name": "v0.4.0",
            "name": "Draft",
            "body": "Draft notes",
            "draft": true,
            "prerelease": false,
            "published_at": "2026-03-01T12:00:00Z",
            "created_at": null,
            "assets": [{"name": "MoniLite.zip", "size": 400, "browser_download_url": "https://github.com/DPCau/moni-lite/releases/download/v0.4.0/MoniLite.zip"}]
          },
          {
            "tag_name": "v0.5.0-beta.1",
            "name": "",
            "body": "Beta notes",
            "draft": false,
            "prerelease": true,
            "published_at": null,
            "created_at": "2026-02-10T12:00:00Z",
            "assets": [
              {"name": "MoniLite.zip", "size": 500, "browser_download_url": "https://github.com/DPCau/moni-lite/releases/download/v0.5.0-beta.1/MoniLite.zip"},
              {"name": "SHA256SUMS", "size": 80, "browser_download_url": "https://github.com/DPCau/moni-lite/releases/download/v0.5.0-beta.1/SHA256SUMS"}
            ]
          },
          {
            "tag_name": "v0.2.0",
            "name": "Moni Lite 0.2.0",
            "body": "Older stable",
            "draft": false,
            "prerelease": false,
            "published_at": "2026-01-01T12:00:00Z",
            "created_at": null,
            "assets": [{"name": "MoniLite.zip", "size": 200, "browser_download_url": "https://github.com/DPCau/moni-lite/releases/download/v0.2.0/MoniLite.zip"}]
          },
          {
            "tag_name": "v0.6.0",
            "name": "Duplicate zip",
            "body": "",
            "draft": false,
            "prerelease": true,
            "published_at": "2026-03-02T12:00:00Z",
            "created_at": null,
            "assets": [
              {"name": "MoniLite.zip", "size": 600, "browser_download_url": "https://github.com/DPCau/moni-lite/releases/download/v0.6.0/MoniLite.zip"},
              {"name": "MoniLite.zip", "size": 601, "browser_download_url": "https://github.com/DPCau/moni-lite/releases/download/v0.6.1/MoniLite.zip"}
            ]
          },
          {
            "tag_name": "not-semver",
            "name": "Invalid tag",
            "body": "",
            "draft": false,
            "prerelease": false,
            "published_at": null,
            "created_at": null,
            "assets": [{"name": "MoniLite.zip", "size": 1, "browser_download_url": "https://github.com/DPCau/moni-lite/releases/download/bad/MoniLite.zip"}]
          },
          {
            "tag_name": "v0.1.5",
            "name": "No zip",
            "body": "",
            "draft": false,
            "prerelease": false,
            "published_at": null,
            "created_at": null,
            "assets": [{"name": "Other.zip", "size": 1, "browser_download_url": "https://github.com/DPCau/moni-lite/releases/download/v0.1.5/Other.zip"}]
          }
        ]
        """
        return try JSONDecoder().decode([GitHubRelease].self, from: Data(json.utf8))
    }
}

final class BasicUpdateURLPolicyTests: XCTestCase {
    func testAllowedHTTPSHostsAreAccepted() throws {
        let allowed = [
            "https://api.github.com/repos/DPCau/moni-lite/releases?per_page=30",
            "https://github.com/DPCau/moni-lite/releases/download/v0.2.0/MoniLite.zip",
            "https://release-assets.githubusercontent.com/asset",
            "https://objects.githubusercontent.com/asset",
            "https://API.GITHUB.COM/repos/DPCau/moni-lite/releases",
            "https://api.github.com:443/repos/DPCau/moni-lite/releases"
        ]
        for raw in allowed {
            XCTAssertNoThrow(try UpdateURLPolicy.validate(try XCTUnwrap(URL(string: raw))), raw)
        }
    }
    
    func testNonHTTPSDisallowedHostsPortsAndCredentialsAreRejected() throws {
        let cases: [(String, UpdateURLValidationError)] = [
            ("http://api.github.com/repos/DPCau/moni-lite/releases", .insecureScheme),
            ("file:///tmp/MoniLite.zip", .insecureScheme),
            ("https://api.github.com.evil.example/releases", .disallowedHost("api.github.com.evil.example")),
            ("https://github.com.evil.example/MoniLite.zip", .disallowedHost("github.com.evil.example")),
            ("https://raw.githubusercontent.com/DPCau/moni-lite/main/file", .disallowedHost("raw.githubusercontent.com")),
            ("https://api.github.com:444/releases", .invalidPort),
            ("https://user:pass@api.github.com/releases", .credentialsNotAllowed),
            ("https://user@api.github.com/releases", .credentialsNotAllowed)
        ]
        for (raw, expected) in cases {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertThrowsError(try UpdateURLPolicy.validate(url)) { error in
                XCTAssertEqual(error as? UpdateURLValidationError, expected, raw)
            }
        }
    }
    
}

final class ChecksumManifestTests: XCTestCase {
    func testManifestParsesBinaryMarkerAndDotSlashPrefix() throws {
        let digest = String(repeating: "A", count: 64)
        let manifest = try ChecksumManifest(text: """
        # comment
        \(digest) *MoniLite.zip
        \(digest.lowercased())  ./ReleaseNotes.txt
        """)
        XCTAssertEqual(try manifest.sha256(for: "MoniLite.zip"), digest.lowercased())
        XCTAssertEqual(try manifest.sha256(for: "ReleaseNotes.txt"), digest.lowercased())
        XCTAssertThrowsError(try manifest.sha256(for: "Other.zip")) { error in
            XCTAssertEqual(error as? ChecksumManifestError, .missingEntry("Other.zip"))
        }
    }
    
    func testManifestRejectsConflictingEntriesAndInvalidUTF8() throws {
        let first = String(repeating: "a", count: 64)
        let second = String(repeating: "b", count: 64)
        XCTAssertThrowsError(try ChecksumManifest(text: "\(first)  MoniLite.zip\n\(second)  MoniLite.zip\n")) { error in
            XCTAssertEqual(error as? ChecksumManifestError, .conflictingEntry("MoniLite.zip"))
        }
        XCTAssertThrowsError(try ChecksumManifest(data: Data([0xFF, 0xFE]))) { error in
            XCTAssertEqual(error as? ChecksumManifestError, .invalidUTF8)
        }
    }
    
    func testSHA256HasherMatchesKnownVector() {
        XCTAssertEqual(
            SHA256Hasher.hexDigest(of: Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }
}

final class ZipArchiveInspectorTests: XCTestCase {
    func testValidArchiveReportsTopLevelEntriesAndSymlinks() throws {
        let data = TestZIPBuilder.archive(entries: [
            .directory("MoniLite.app/"),
            .file("MoniLite.app/Contents/Info.plist", data: Data("plist".utf8)),
            .symlink("MoniLite.app/Contents/Current", target: "Info.plist")
        ])
        let report = try ZipArchiveInspector.inspect(data: data)
        XCTAssertEqual(report.entryCount, 3)
        XCTAssertEqual(report.topLevelEntries, ["MoniLite.app"])
        XCTAssertEqual(report.symlinkCount, 1)
    }
    
    func testUnsafePathsAreRejected() {
        let invalidPaths = [
            "/MoniLite.app/Contents/Info.plist",
            "MoniLite.app\\Contents\\Info.plist",
            "MoniLite.app/../evil",
            "MoniLite.app/./Contents/Info.plist",
            "MoniLite.app//Contents/Info.plist",
            "Other.app/Contents/Info.plist",
            "MoniLite.app/Contents:stream",
            "MoniLite.app/Contents/Info\u{0}.plist"
        ]
        for path in invalidPaths {
            XCTAssertThrowsError(try ZipArchiveInspector.validateEntryPath(path), path) { error in
                XCTAssertEqual(error as? ZipSafetyError, .unsafeEntryPath(path))
            }
        }
    }
    
    func testDuplicateCaseInsensitiveEntryIsRejected() {
        let data = TestZIPBuilder.archive(entries: [
            .file("MoniLite.app/Contents/Info.plist", data: Data("a".utf8)),
            .file("MoniLite.app/Contents/info.plist", data: Data("b".utf8))
        ])
        XCTAssertThrowsError(try ZipArchiveInspector.inspect(data: data)) { error in
            XCTAssertEqual(error as? ZipSafetyError, .duplicateEntry("MoniLite.app/Contents/info.plist"))
        }
    }
    
    func testEncryptedSpecialCompressedSymlinkAndOversizedEntriesAreRejected() {
        let encrypted = TestZIPBuilder.archive(entries: [
            .file("MoniLite.app/Contents/Info.plist", data: Data(), flags: 0x0001)
        ])
        XCTAssertThrowsError(try ZipArchiveInspector.inspect(data: encrypted)) { error in
            XCTAssertEqual(error as? ZipSafetyError, .encryptedEntry)
        }
        
        let special = TestZIPBuilder.archive(entries: [
            TestZIPEntry(path: "MoniLite.app/FIFO", unixMode: 0x11A4)
        ])
        XCTAssertThrowsError(try ZipArchiveInspector.inspect(data: special)) { error in
            XCTAssertEqual(error as? ZipSafetyError, .specialFileEntry("MoniLite.app/FIFO"))
        }
        
        let compressedSymlink = TestZIPBuilder.archive(entries: [
            TestZIPEntry(path: "MoniLite.app/Link", data: Data("Info.plist".utf8), method: 8, unixMode: 0xA1FF)
        ])
        XCTAssertThrowsError(try ZipArchiveInspector.inspect(data: compressedSymlink)) { error in
            XCTAssertEqual(error as? ZipSafetyError, .symlinkTargetEscapes("MoniLite.app/Link"))
        }
        
        let oversized = TestZIPBuilder.archive(entries: [
            TestZIPEntry(
                path: "MoniLite.app/Big",
                uncompressedSizeOverride: UInt32(ZipArchiveInspector.maximumExpandedBytes + 1)
            )
        ])
        XCTAssertThrowsError(try ZipArchiveInspector.inspect(data: oversized)) { error in
            XCTAssertEqual(error as? ZipSafetyError, .expandedSizeTooLarge)
        }
    }
    
    func testSymlinkTargetsCannotEscapeBundle() {
        let escaping = TestZIPBuilder.archive(entries: [
            .symlink("MoniLite.app/Contents/Escape", target: "../../../etc/passwd")
        ])
        XCTAssertThrowsError(try ZipArchiveInspector.inspect(data: escaping)) { error in
            XCTAssertEqual(error as? ZipSafetyError, .symlinkTargetEscapes("MoniLite.app/Contents/Escape"))
        }
        
        let absolute = TestZIPBuilder.archive(entries: [
            .symlink("MoniLite.app/Contents/Absolute", target: "/etc/passwd")
        ])
        XCTAssertThrowsError(try ZipArchiveInspector.inspect(data: absolute)) { error in
            XCTAssertEqual(error as? ZipSafetyError, .symlinkTargetEscapes("MoniLite.app/Contents/Absolute"))
        }
    }
    
    func testLocalAndCentralMethodMismatchIsRejected() {
        let data = TestZIPBuilder.archive(entries: [
            TestZIPEntry(path: "MoniLite.app/Contents/Info.plist", method: 8, localMethod: 0)
        ])
        XCTAssertThrowsError(try ZipArchiveInspector.inspect(data: data)) { error in
            XCTAssertEqual(error as? ZipSafetyError, .corruptArchive)
        }
    }
}

final class AppBundleVerifierTests: XCTestCase {
    func testValidBundleMetadataArchitectureAndSignaturePass() throws {
        let root = try self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let appURL = try TestBundleBuilder.create(in: root)
        let verifier = self.makeVerifier(
            signature: .developerID(teamIdentifier: "TEAM123"),
            architectures: ["x86_64", "arm64"]
        )
        let result = try verifier.verify(extractedRoot: root, expectedVersion: try XCTUnwrap(SemanticVersion("0.2.0")))
        XCTAssertEqual(
            result.appURL.resolvingSymlinksInPath().path,
            appURL.resolvingSymlinksInPath().path
        )
        XCTAssertEqual(result.signature, .developerID(teamIdentifier: "TEAM123"))
        XCTAssertEqual(result.architectures, ["x86_64", "arm64"])
        XCTAssertEqual(result.minimumSystemVersion, "12.0")
    }
    
    func testInvalidBundleIdentifierVersionMinimumSystemAndExecutableFail() throws {
        try self.assertVerificationFailure(
            expected: .invalidBundleIdentifier,
            bundleID: "com.example.fake",
            infoOverrides: [:]
        )
        try self.assertVerificationFailure(
            expected: .invalidBundleVersion,
            infoOverrides: ["CFBundleShortVersionString": "0.3.0"]
        )
        try self.assertVerificationFailure(
            expected: .minimumSystemTooHigh,
            infoOverrides: ["LSMinimumSystemVersion": "15.0"]
        )
        try self.assertVerificationFailure(
            expected: .invalidMinimumSystemVersion,
            infoOverrides: ["LSMinimumSystemVersion": "not-a-version"]
        )
        try self.assertVerificationFailure(
            expected: .invalidExecutable,
            infoOverrides: ["CFBundleExecutable": "../outside"]
        )
    }
    
    func testCurrentArchitectureMustBeSupported() throws {
        try self.assertVerificationFailure(
            expected: .unsupportedArchitecture,
            architectures: ["x86_64"]
        )
    }
    
    func testBundleSymlinkEscapingRootIsRejected() throws {
        let root = try self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let appURL = try TestBundleBuilder.create(in: root)
        let linkURL = appURL.appendingPathComponent("Contents/Escape")
        try FileManager.default.createSymbolicLink(atPath: linkURL.path, withDestinationPath: "../../../etc/passwd")
        let verifier = self.makeVerifier()
        XCTAssertThrowsError(try verifier.verify(extractedRoot: root, expectedVersion: try XCTUnwrap(SemanticVersion("0.2.0")))) { error in
            XCTAssertEqual(error as? BundleVerificationError, .unsafeSymlink("Escape"))
        }
    }
    
    func testManualSignatureClassification() {
        XCTAssertTrue(CodeSignatureKind.adHoc.isAllowedForManualInstallation)
        XCTAssertFalse(CodeSignatureKind.other.isAllowedForManualInstallation)
    }
    
    private func assertVerificationFailure(
        expected: BundleVerificationError,
        bundleID: String = "com.dpcau.monilite",
        infoOverrides: [String: Any] = [:],
        architectures: Set<String> = ["arm64"]
    ) throws {
        let root = try self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try TestBundleBuilder.create(in: root, bundleID: bundleID, infoOverrides: infoOverrides)
        let verifier = self.makeVerifier(architectures: architectures)
        XCTAssertThrowsError(try verifier.verify(extractedRoot: root, expectedVersion: try XCTUnwrap(SemanticVersion("0.2.0")))) { error in
            XCTAssertEqual(error as? BundleVerificationError, expected)
        }
    }
    
    private func makeVerifier(
        signature: CodeSignatureKind = .developerID(teamIdentifier: "TEAM123"),
        architectures: Set<String> = ["arm64"]
    ) -> AppBundleVerifier {
        AppBundleVerifier(
            currentSystemVersion: OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0),
            currentArchitecture: "arm64",
            signatureVerifier: StubSignatureVerifier(kind: signature),
            architectureReader: StubArchitectureReader(architectures: architectures)
        )
    }
    
    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("monilite-updater-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

final class SystemCodeSignatureVerifierTests: XCTestCase {
    func testDeveloperIDSignatureIsClassifiedWithTeamIdentifier() throws {
        let runner = SequenceProcessRunner(outputs: [
            ProcessOutput(status: 0, stdout: Data(), stderr: Data()),
            ProcessOutput(status: 0, stdout: Data(), stderr: Data("""
            Identifier=com.dpcau.monilite
            TeamIdentifier=TEAM123
            Authority=Developer ID Application: Moni Lite (TEAM123)
            """.utf8))
        ])
        let verifier = SystemCodeSignatureVerifier(processRunner: runner)
        let appURL = URL(fileURLWithPath: "/tmp/MoniLite.app")
        let signature = try verifier.verify(appURL: appURL, expectedIdentifier: "com.dpcau.monilite")
        XCTAssertEqual(signature.kind, .developerID(teamIdentifier: "TEAM123"))
        XCTAssertEqual(runner.invocations[0].arguments, ["--verify", "--deep", "--strict", "--verbose=2", appURL.path])
        XCTAssertEqual(runner.invocations[1].arguments, ["-dv", "--verbose=4", appURL.path])
    }
    
    func testAdHocAndOtherSignatureClassification() throws {
        let adHocRunner = SequenceProcessRunner(outputs: [
            ProcessOutput(status: 0, stdout: Data(), stderr: Data()),
            ProcessOutput(status: 0, stdout: Data(), stderr: Data("Identifier=com.dpcau.monilite\nTeamIdentifier=not set\nSignature=adhoc\n".utf8))
        ])
        let adHoc = try SystemCodeSignatureVerifier(processRunner: adHocRunner).verify(
            appURL: URL(fileURLWithPath: "/tmp/MoniLite.app"),
            expectedIdentifier: "com.dpcau.monilite"
        )
        XCTAssertEqual(adHoc.kind, .adHoc)
        XCTAssertTrue(adHoc.kind.isAllowedForManualInstallation)
        
        let otherRunner = SequenceProcessRunner(outputs: [
            ProcessOutput(status: 0, stdout: Data(), stderr: Data()),
            ProcessOutput(status: 0, stdout: Data(), stderr: Data("Identifier=com.dpcau.monilite\nAuthority=Apple Development: Test\n".utf8))
        ])
        let other = try SystemCodeSignatureVerifier(processRunner: otherRunner).verify(
            appURL: URL(fileURLWithPath: "/tmp/MoniLite.app"),
            expectedIdentifier: "com.dpcau.monilite"
        )
        XCTAssertEqual(other.kind, .other)
        XCTAssertFalse(other.kind.isAllowedForManualInstallation)
    }
    
    func testVerificationFailureAndIdentifierMismatchAreRejected() {
        let failedRunner = SequenceProcessRunner(outputs: [
            ProcessOutput(status: 1, stdout: Data(), stderr: Data("invalid signature".utf8))
        ])
        XCTAssertThrowsError(try SystemCodeSignatureVerifier(processRunner: failedRunner).verify(
            appURL: URL(fileURLWithPath: "/tmp/MoniLite.app"),
            expectedIdentifier: "com.dpcau.monilite"
        )) { error in
            XCTAssertEqual(error as? BundleVerificationError, .invalidSignature)
        }
        
        let mismatchRunner = SequenceProcessRunner(outputs: [
            ProcessOutput(status: 0, stdout: Data(), stderr: Data()),
            ProcessOutput(status: 0, stdout: Data(), stderr: Data("Identifier=com.example.other\nSignature=adhoc\n".utf8))
        ])
        XCTAssertThrowsError(try SystemCodeSignatureVerifier(processRunner: mismatchRunner).verify(
            appURL: URL(fileURLWithPath: "/tmp/MoniLite.app"),
            expectedIdentifier: "com.dpcau.monilite"
        )) { error in
            XCTAssertEqual(error as? BundleVerificationError, .invalidSignature)
        }
    }
}

@MainActor
final class AppUpdaterTests: XCTestCase {
    func testCheckAndDownloadProducesVerifiedLocalAppAndRevealsOnlyLocalFile() async throws {
        let fixture = try self.makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.cacheRoot) }
        var states: [String] = []
        fixture.updater.onStateChange = { state in
            states.append(Self.phaseName(state))
        }
        XCTAssertTrue(fixture.network.dataRequests.isEmpty)
        
        await fixture.updater.checkForUpdatesNow()
        guard case .available(let release) = fixture.updater.state else {
            return XCTFail("Expected an available update, got \(fixture.updater.state)")
        }
        XCTAssertEqual(release.version.description, "0.2.0")
        XCTAssertFalse(fixture.updater.revealVerifiedAppInFinder())
        XCTAssertTrue(fixture.revealed.values.isEmpty)
        
        let success = await fixture.updater.downloadUpdateNow(release)
        XCTAssertTrue(success)
        guard case .verified(let verifiedRelease, let appURL, let signature) = fixture.updater.state else {
            return XCTFail("Expected a verified update, got \(fixture.updater.state)")
        }
        XCTAssertEqual(verifiedRelease, release)
        XCTAssertEqual(signature, .developerID(teamIdentifier: "TEAMID"))
        XCTAssertEqual(fixture.verifier.verifyCallCount, 1)
        XCTAssertEqual(fixture.network.downloadRequests.count, 1)
        XCTAssertEqual(fixture.network.dataRequests.map(\.url), [fixture.releasesURL, fixture.checksumURL, fixture.signatureURL])
        XCTAssertEqual(fixture.network.dataRequests.map(\.maximumBytes), [
            AppUpdater.maximumReleaseListBytes,
            AppUpdater.maximumChecksumBytes,
            64
        ])
        XCTAssertEqual(appURL.scheme, "file")
        XCTAssertTrue(appURL.path.hasPrefix(fixture.cacheRoot.path + "/"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: appURL.path))
        XCTAssertTrue(self.archiveExists(in: fixture.cacheRoot))
        XCTAssertEqual(states, ["checking", "available", "downloading", "verifying", "verified"])
        
        XCTAssertTrue(fixture.updater.revealVerifiedAppInFinder())
        XCTAssertEqual(fixture.revealed.values, [appURL])
        XCTAssertEqual(fixture.revealed.values.first?.scheme, "file")
    }
    
    func testStableChannelReportsUpToDateWhenOnlyPrereleaseIsNewer() async throws {
        let releaseData = Data("""
        [{
          "tag_name": "v0.5.0-beta.1",
          "name": "Beta",
          "body": "",
          "draft": false,
          "prerelease": true,
          "published_at": null,
          "created_at": null,
          "assets": [{"name": "MoniLite.zip", "size": 100, "browser_download_url": "https://github.com/DPCau/moni-lite/releases/download/v0.5.0-beta.1/MoniLite.zip"}]
        }]
        """.utf8)
        let fixture = try self.makeFixture(releasesData: releaseData)
        defer { try? FileManager.default.removeItem(at: fixture.cacheRoot) }
        await fixture.updater.checkForUpdatesNow()
        XCTAssertEqual(fixture.updater.state, .upToDate(try XCTUnwrap(SemanticVersion("0.1.0"))))
        XCTAssertTrue(fixture.network.downloadRequests.isEmpty)
    }
    
    func testPrereleaseCurrentVersionCanSelectNewerPrerelease() async throws {
        let releaseData = Data("""
        [{
          "tag_name": "v0.5.0-beta.1",
          "name": "Beta",
          "body": "Beta notes",
          "draft": false,
          "prerelease": true,
          "published_at": "2026-02-10T12:00:00Z",
          "created_at": null,
          "assets": [{"name": "MoniLite.zip", "size": 300, "browser_download_url": "https://github.com/DPCau/moni-lite/releases/download/v0.5.0-beta.1/MoniLite.zip"}]
        }]
        """.utf8)
        let fixture = try self.makeFixture(
            releasesData: releaseData,
            currentVersion: try XCTUnwrap(SemanticVersion("0.5.0-beta.0"))
        )
        defer { try? FileManager.default.removeItem(at: fixture.cacheRoot) }
        await fixture.updater.checkForUpdatesNow()
        guard case .available(let release) = fixture.updater.state else {
            return XCTFail("Expected prerelease update, got \(fixture.updater.state)")
        }
        XCTAssertEqual(release.version.description, "0.5.0-beta.1")
    }
    
    func testNumericPreviewTracksGitHubPrereleasesAndStableDoesNot() async throws {
        let preview = try self.makeFixture(isPreview: true, includesPreviews: true)
        let stable = try self.makeFixture(isPreview: true)
        defer {
            try? FileManager.default.removeItem(at: preview.cacheRoot)
            try? FileManager.default.removeItem(at: stable.cacheRoot)
        }
        let release = try await self.availableRelease(from: preview)
        XCTAssertTrue(release.isPreview)
        XCTAssertEqual(release.version.description, "0.2.0")
        await stable.updater.checkForUpdatesNow()
        XCTAssertEqual(stable.updater.state, .upToDate(stable.updater.currentVersion))
    }
    
    func testMissingOrUntrustedPublisherFailsBeforeDownload() async throws {
        for fixture in [try self.makeFixture(includeSignature: false), try self.makeFixture(corruptSignature: true)] {
            defer { try? FileManager.default.removeItem(at: fixture.cacheRoot) }
            let release = try await self.availableRelease(from: fixture)
            await fixture.updater.downloadUpdateNow(release)
            XCTAssertEqual(fixture.updater.state, .failed(.untrustedRelease))
            XCTAssertTrue(fixture.network.downloadRequests.isEmpty)
            XCTAssertEqual(fixture.verifier.verifyCallCount, 0)
            XCTAssertFalse(fixture.updater.canInstall)
        }
    }
    
    func testRejectsCrossRepoAndCrossTagAssets() async throws {
        let badZIP = "https://github.com/other/moni-lite/releases/download/v0.2.0/MoniLite.zip"
        let badChecksum = "https://github.com/DPCau/moni-lite/releases/download/v0.3.0/SHA256SUMS"
        for fixture in [try self.makeFixture(zipURLString: badZIP), try self.makeFixture(checksumURLString: badChecksum)] {
            defer { try? FileManager.default.removeItem(at: fixture.cacheRoot) }
            let release = try await self.availableRelease(from: fixture)
            await fixture.updater.downloadUpdateNow(release)
            XCTAssertEqual(fixture.updater.state, .failed(.unsafeURL))
            XCTAssertTrue(fixture.network.downloadRequests.isEmpty)
        }
    }
    
    func testExplicitInstallIsSingleFlightAndFallsBackOnPreflightFailure() async throws {
        let fixture = try self.makeFixture(verifierMode: .success(.adHoc))
        defer { try? FileManager.default.removeItem(at: fixture.cacheRoot) }
        let release = try await self.availableRelease(from: fixture)
        fixture.updater.installAndRestart()
        await fixture.updater.downloadUpdateNow(release)
        XCTAssertTrue(fixture.updater.canInstall)
        XCTAssertEqual(fixture.installer.starts, 0)
        fixture.installer.isAvailable = false
        fixture.updater.installAndRestart()
        XCTAssertFalse(fixture.updater.canInstall)
        fixture.installer.isAvailable = true
        let finished = self.expectation(description: "Rejected installation restores the verified download")
        fixture.updater.onStateChange = { state in
            if case .verified = state { finished.fulfill() }
        }
        fixture.updater.installAndRestart()
        fixture.updater.installAndRestart()
        XCTAssertEqual(fixture.updater.state, .installing(release))
        await self.fulfillment(of: [finished], timeout: 4)
        XCTAssertEqual(fixture.installer.starts, 1)
        XCTAssertFalse(fixture.updater.canInstall)
        XCTAssertTrue(fixture.updater.revealVerifiedAppInFinder())
    }
    
    func testRecheckCleansOnlyPreviousAndExpiredPrivateDownloads() async throws {
        let fixture = try self.makeFixture()
        let root = fixture.cacheRoot
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let release = try await self.availableRelease(from: fixture)
        await fixture.updater.downloadUpdateNow(release)
        let app = try XCTUnwrap(fixture.updater.verifiedAppURL)
        let zip = try XCTUnwrap(fixture.network.downloadRequests.first?.destination)
        for url in [zip, app] {
            let properties = try url.resourceValues(forKeys: [.quarantinePropertiesKey])
            XCTAssertNotNil(properties.quarantineProperties)
        }
        let other = root.appendingPathComponent("unrelated")
        let old = root.appendingPathComponent("update-" + UUID().uuidString)
        let recent = root.appendingPathComponent("update-" + UUID().uuidString)
        let symlink = root.appendingPathComponent("update-" + UUID().uuidString)
        for folder in [other, old, recent] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        }
        try fm.createSymbolicLink(at: symlink, withDestinationURL: other)
        for folder in [old, other] {
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: folder.path)
        }
        await fixture.updater.checkForUpdatesNow()
        XCTAssertFalse(fm.fileExists(atPath: old.path))
        XCTAssertFalse(fm.fileExists(atPath: app.path))
        XCTAssertFalse(fm.fileExists(atPath: zip.path))
        for url in [other, recent, symlink] {
            XCTAssertTrue(fm.fileExists(atPath: url.path))
        }
        XCTAssertNil(fixture.updater.verifiedDigest)
    }
    
    func testLocalInventoryDoesNotRequestUpdatesOrDiscardVerifiedDownload() async throws {
        let fixture = try self.makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.cacheRoot) }
        let updater = fixture.updater
        let empty = try await updater.cachedUpdates()
        XCTAssertTrue(empty.isEmpty && fixture.network.dataRequests.isEmpty)
        XCTAssertTrue(updater.revealUpdateCache())
        XCTAssertEqual(fixture.revealed.values, [fixture.cacheRoot])
        let release = try await self.availableRelease(from: fixture)
        await updater.downloadUpdateNow(release)
        let before = updater.state
        let requests = fixture.network.dataRequests.count
        let folder = try XCTUnwrap(fixture.network.downloadRequests.first?.destination.deletingLastPathComponent())
        let receipt = try JSONDecoder().decode(UpdateDownload.self, from: Data(contentsOf: folder.appendingPathComponent("update.json")))
        let inventory = try await updater.cachedUpdates()
        let item = try XCTUnwrap(inventory.first)
        XCTAssertEqual(item.id, receipt.id)
        XCTAssertEqual(receipt.proof.sha256, updater.verifiedDigest)
        XCTAssertEqual(item.version, release.version)
        XCTAssertEqual(item.status, .inUse)
        XCTAssertTrue(inventory.count == 1 && item.hasApp && item.hasArchive && !item.canTrash)
        XCTAssertNil(UpdateCacheLease.acquire(folder))
        XCTAssertEqual(updater.state, before)
        XCTAssertTrue(updater.canInstall)
        XCTAssertEqual(fixture.network.dataRequests.count, requests)
        XCTAssertEqual(fixture.network.downloadRequests.count, 1)
    }
    
    func testDuplicateClickAndCancellationKeepAReusableDownload() async throws {
        let fixture = try self.makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.cacheRoot) }
        let release = try await self.availableRelease(from: fixture)
        let started = self.expectation(description: "one transfer started")
        let stopped = self.expectation(description: "cancelled transfer is retryable")
        let handler = fixture.network.downloadHandler
        fixture.network.downloadHandler = { _, destination, _ in
            try Data([0]).write(to: destination)
            started.fulfill()
            try await Task.sleep(nanoseconds: 10_000_000_000)
            throw StubError.unexpectedDownload
        }
        fixture.updater.onStateChange = { state in
            if case .available = state { stopped.fulfill() }
        }
        fixture.updater.downloadUpdate()
        fixture.updater.downloadUpdate()
        await self.fulfillment(of: [started], timeout: 3)
        fixture.updater.cancel()
        await self.fulfillment(of: [stopped], timeout: 3)
        XCTAssertEqual(fixture.network.downloadRequests.count, 1)
        XCTAssertEqual(fixture.updater.state, .available(release))
        XCTAssertFalse(self.archiveExists(in: fixture.cacheRoot))
        XCTAssertNil(fixture.updater.verifiedDigest)
        fixture.network.downloadHandler = handler
        let retried = await fixture.updater.downloadUpdateNow(release)
        XCTAssertTrue(retried)
    }
    
    func testMissingChecksumManifestIsExplicitAndNeverVerified() async throws {
        let fixture = try self.makeFixture(includeChecksumAsset: false)
        defer { try? FileManager.default.removeItem(at: fixture.cacheRoot) }
        let release = try await self.availableRelease(from: fixture)
        let success = await fixture.updater.downloadUpdateNow(release)
        XCTAssertFalse(success)
        XCTAssertEqual(fixture.updater.state, .failed(.hashNotProvided))
        XCTAssertTrue(fixture.network.downloadRequests.isEmpty)
        XCTAssertEqual(fixture.verifier.verifyCallCount, 0)
        XCTAssertFalse(fixture.updater.revealVerifiedAppInFinder())
    }
    
    func testMissingZipEntryInChecksumManifestIsHashNotProvided() async throws {
        let fixture = try self.makeFixture(checksumData: Data("\(String(repeating: "a", count: 64))  Other.zip\n".utf8))
        defer { try? FileManager.default.removeItem(at: fixture.cacheRoot) }
        let release = try await self.availableRelease(from: fixture)
        let success = await fixture.updater.downloadUpdateNow(release)
        XCTAssertFalse(success)
        XCTAssertEqual(fixture.updater.state, .failed(.hashNotProvided))
        XCTAssertTrue(fixture.network.downloadRequests.isEmpty)
        XCTAssertEqual(fixture.verifier.verifyCallCount, 0)
    }
    
    func testConflictingChecksumManifestFailsBeforeDownload() async throws {
        let digestA = String(repeating: "a", count: 64)
        let digestB = String(repeating: "b", count: 64)
        let fixture = try self.makeFixture(checksumData: Data("\(digestA)  MoniLite.zip\n\(digestB)  MoniLite.zip\n".utf8))
        defer { try? FileManager.default.removeItem(at: fixture.cacheRoot) }
        let release = try await self.availableRelease(from: fixture)
        let success = await fixture.updater.downloadUpdateNow(release)
        XCTAssertFalse(success)
        XCTAssertEqual(fixture.updater.state, .failed(.invalidChecksum))
        XCTAssertTrue(fixture.network.downloadRequests.isEmpty)
        XCTAssertEqual(fixture.verifier.verifyCallCount, 0)
    }
    
    func testHashMismatchDoesNotVerifyOrExposeFinders() async throws {
        let fixture = try self.makeFixture(checksumData: Data("\(String(repeating: "0", count: 64))  MoniLite.zip\n".utf8))
        defer { try? FileManager.default.removeItem(at: fixture.cacheRoot) }
        let release = try await self.availableRelease(from: fixture)
        let success = await fixture.updater.downloadUpdateNow(release)
        XCTAssertFalse(success)
        XCTAssertEqual(fixture.updater.state, .failed(.hashMismatch))
        XCTAssertEqual(fixture.verifier.verifyCallCount, 0)
        XCTAssertNil(fixture.updater.verifiedAppURL)
        XCTAssertFalse(fixture.updater.revealVerifiedAppInFinder())
        XCTAssertTrue(fixture.revealed.values.isEmpty)
    }
    
    func testArchiveSizeMismatchAndOversizeFailBeforeVerification() async throws {
        let mismatch = try self.makeFixture(zipAssetSize: 10)
        defer { try? FileManager.default.removeItem(at: mismatch.cacheRoot) }
        let release = try await self.availableRelease(from: mismatch)
        let mismatchSuccess = await mismatch.updater.downloadUpdateNow(release)
        XCTAssertFalse(mismatchSuccess)
        XCTAssertEqual(mismatch.updater.state, .failed(.sizeMismatch))
        XCTAssertEqual(mismatch.verifier.verifyCallCount, 0)
        
        let oversized = try self.makeFixture(zipAssetSize: AppUpdater.maximumArchiveBytes + 1)
        defer { try? FileManager.default.removeItem(at: oversized.cacheRoot) }
        let oversizedRelease = try await self.availableRelease(from: oversized)
        let dataRequestCount = oversized.network.dataRequests.count
        let oversizedSuccess = await oversized.updater.downloadUpdateNow(oversizedRelease)
        XCTAssertFalse(oversizedSuccess)
        XCTAssertEqual(oversized.updater.state, .failed(.responseTooLarge))
        XCTAssertEqual(oversized.network.dataRequests.count, dataRequestCount)
        XCTAssertTrue(oversized.network.downloadRequests.isEmpty)
        XCTAssertEqual(oversized.verifier.verifyCallCount, 0)
    }
    
    func testChecksumResponseContentLengthMustMatchReleaseAssetSize() async throws {
        let fixture = try self.makeFixture(checksumExpectedLength: 999)
        defer { try? FileManager.default.removeItem(at: fixture.cacheRoot) }
        let release = try await self.availableRelease(from: fixture)
        let success = await fixture.updater.downloadUpdateNow(release)
        XCTAssertFalse(success)
        XCTAssertEqual(fixture.updater.state, .failed(.sizeMismatch))
        XCTAssertTrue(fixture.network.downloadRequests.isEmpty)
    }
    
    func testRedirectFinalURLsAreValidatedForReleaseListChecksumAndArchive() async throws {
        let evilURL = try XCTUnwrap(URL(string: "https://evil.example/payload"))
        
        let releaseRedirect = try self.makeFixture(releasesFinalURL: evilURL)
        defer { try? FileManager.default.removeItem(at: releaseRedirect.cacheRoot) }
        await releaseRedirect.updater.checkForUpdatesNow()
        XCTAssertEqual(releaseRedirect.updater.state, .failed(.unsafeURL))
        
        let checksumRedirect = try self.makeFixture(checksumFinalURL: evilURL)
        defer { try? FileManager.default.removeItem(at: checksumRedirect.cacheRoot) }
        let checksumRelease = try await self.availableRelease(from: checksumRedirect)
        let checksumSuccess = await checksumRedirect.updater.downloadUpdateNow(checksumRelease)
        XCTAssertFalse(checksumSuccess)
        XCTAssertEqual(checksumRedirect.updater.state, .failed(.unsafeURL))
        XCTAssertTrue(checksumRedirect.network.downloadRequests.isEmpty)
        
        let archiveRedirect = try self.makeFixture(downloadFinalURL: evilURL)
        defer { try? FileManager.default.removeItem(at: archiveRedirect.cacheRoot) }
        let archiveRelease = try await self.availableRelease(from: archiveRedirect)
        let archiveSuccess = await archiveRedirect.updater.downloadUpdateNow(archiveRelease)
        XCTAssertFalse(archiveSuccess)
        XCTAssertEqual(archiveRedirect.updater.state, .failed(.unsafeURL))
        XCTAssertEqual(archiveRedirect.verifier.verifyCallCount, 0)
        XCTAssertNil(archiveRedirect.updater.verifiedAppURL)
    }
    
    func testInitialReleaseURLMustPassHTTPSAllowListWithoutNetworkCall() async throws {
        let network = FakeUpdateNetworkClient()
        let cacheRoot = FileManager.default.temporaryDirectory.appendingPathComponent("monilite-updater-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: cacheRoot) }
        let updater = AppUpdater(
            currentVersion: try XCTUnwrap(SemanticVersion("0.1.0")),
            releasesURL: try XCTUnwrap(URL(string: "http://api.github.com/repos/DPCau/moni-lite/releases")),
            cacheRoot: cacheRoot,
            networkClient: network,
            packageVerifier: StubPackageVerifier(mode: .failure(.invalidSignature))
        )
        await updater.checkForUpdatesNow()
        XCTAssertEqual(updater.state, .failed(.unsafeURL))
        XCTAssertTrue(network.dataRequests.isEmpty)
    }
    
    func testInvalidSignatureAndUnexpectedSignatureKindNeverBecomeInstallable() async throws {
        let invalid = try self.makeFixture(verifierMode: .failure(.invalidSignature))
        defer { try? FileManager.default.removeItem(at: invalid.cacheRoot) }
        let invalidRelease = try await self.availableRelease(from: invalid)
        let invalidSuccess = await invalid.updater.downloadUpdateNow(invalidRelease)
        XCTAssertFalse(invalidSuccess)
        XCTAssertEqual(invalid.updater.state, .failed(.invalidSignature))
        XCTAssertNil(invalid.updater.verifiedAppURL)
        
        let other = try self.makeFixture(verifierMode: .success(.other))
        defer { try? FileManager.default.removeItem(at: other.cacheRoot) }
        let otherRelease = try await self.availableRelease(from: other)
        let otherSuccess = await other.updater.downloadUpdateNow(otherRelease)
        XCTAssertFalse(otherSuccess)
        XCTAssertEqual(other.updater.state, .failed(.invalidSignature))
        XCTAssertNil(other.updater.verifiedAppURL)
        XCTAssertFalse(other.updater.revealVerifiedAppInFinder())
    }
    
    func testAdHocPackageWaitsForExplicitApproval() async throws {
        let fixture = try self.makeFixture(verifierMode: .success(.adHoc))
        defer { try? FileManager.default.removeItem(at: fixture.cacheRoot) }
        let release = try await self.availableRelease(from: fixture)
        let success = await fixture.updater.downloadUpdateNow(release)
        XCTAssertTrue(success)
        guard case .verified(_, let appURL, let signature) = fixture.updater.state else {
            return XCTFail("Expected verified ad-hoc package, got \(fixture.updater.state)")
        }
        XCTAssertEqual(signature, .adHoc)
        XCTAssertTrue(signature.isAllowedForManualInstallation)
        XCTAssertTrue(fixture.updater.revealVerifiedAppInFinder())
        XCTAssertEqual(fixture.revealed.values, [appURL])
    }
    
    func testNetworkAndResponseErrorsMapToExplicitFailedStates() async throws {
        let offline = try self.makeFixture(releasesError: URLError(.notConnectedToInternet))
        defer { try? FileManager.default.removeItem(at: offline.cacheRoot) }
        await offline.updater.checkForUpdatesNow()
        XCTAssertEqual(offline.updater.state, .failed(.network))
        
        let limited = try self.makeFixture(releasesStatus: 429)
        defer { try? FileManager.default.removeItem(at: limited.cacheRoot) }
        await limited.updater.checkForUpdatesNow()
        XCTAssertEqual(limited.updater.state, .failed(.rateLimited))
        
        let invalidStatus = try self.makeFixture(releasesStatus: 503)
        defer { try? FileManager.default.removeItem(at: invalidStatus.cacheRoot) }
        await invalidStatus.updater.checkForUpdatesNow()
        XCTAssertEqual(invalidStatus.updater.state, .failed(.invalidResponse))
        
        let tooLarge = try self.makeFixture(releasesExpectedLength: AppUpdater.maximumReleaseListBytes + 1)
        defer { try? FileManager.default.removeItem(at: tooLarge.cacheRoot) }
        await tooLarge.updater.checkForUpdatesNow()
        XCTAssertEqual(tooLarge.updater.state, .failed(.responseTooLarge))
    }
    
    private func availableRelease(from fixture: UpdaterFixture) async throws -> UpdateRelease {
        await fixture.updater.checkForUpdatesNow()
        guard case .available(let release) = fixture.updater.state else {
            throw StubError.unavailableRelease
        }
        return release
    }
    
    private func archiveExists(in directory: URL) -> Bool {
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) else {
            return false
        }
        for case let url as URL in enumerator where url.lastPathComponent == "MoniLite.zip" {
            return true
        }
        return false
    }
    
    private static func phaseName(_ state: UpdateState) -> String {
        switch state {
        case .idle:
            return "idle"
        case .checking:
            return "checking"
        case .upToDate:
            return "upToDate"
        case .available:
            return "available"
        case .downloading:
            return "downloading"
        case .verifying:
            return "verifying"
        case .verified:
            return "verified"
        case .installing:
            return "installing"
        case .failed:
            return "failed"
        }
    }
    
    private func makeFixture(
        archiveData: Data? = nil,
        checksumData: Data? = nil,
        includeChecksumAsset: Bool = true,
        includeSignature: Bool = true,
        corruptSignature: Bool = false,
        isPreview: Bool = false,
        includesPreviews: Bool = false,
        zipAssetSize: Int64? = nil,
        checksumAssetSize: Int64? = nil,
        zipURLString: String? = nil,
        checksumURLString: String? = nil,
        releasesFinalURL: URL? = nil,
        releasesStatus: Int = 200,
        releasesExpectedLength: Int64? = nil,
        releasesData: Data? = nil,
        releasesError: Error? = nil,
        checksumFinalURL: URL? = nil,
        checksumStatus: Int = 200,
        checksumExpectedLength: Int64? = nil,
        downloadFinalURL: URL? = nil,
        downloadStatus: Int = 200,
        downloadExpectedLength: Int64? = nil,
        verifierMode: StubPackageVerifier.Mode = .success(.developerID(teamIdentifier: "TEAMID")),
        currentVersion: SemanticVersion? = nil
    ) throws -> UpdaterFixture {
        let archive = archiveData ?? TestZIPBuilder.validArchive()
        let checksum = checksumData ?? Data("\(SHA256Hasher.hexDigest(of: archive))  MoniLite.zip\n".utf8)
        let zipURL = try XCTUnwrap(URL(string: zipURLString ?? "https://github.com/DPCau/moni-lite/releases/download/v0.2.0/MoniLite.zip"))
        let checksumURL = try XCTUnwrap(URL(string: checksumURLString ?? "https://github.com/DPCau/moni-lite/releases/download/v0.2.0/SHA256SUMS"))
        let signatureURL = try XCTUnwrap(URL(string: "https://github.com/DPCau/moni-lite/releases/download/v0.2.0/MoniLite.zip.sig"))
        let privateKey = Curve25519.Signing.PrivateKey()
        let digest = String(bytes: checksum.prefix(64), encoding: .utf8) ?? ""
        let size = zipAssetSize ?? Int64(archive.count)
        let payload = Data("monilite-update-v1\ncom.dpcau.monilite\nv0.2.0\n\(size)\n\(digest)\n".utf8)
        let signature = try privateKey.signature(for: corruptSignature ? Data() : payload)
        let releasesURL = AppUpdater.defaultReleasesURL
        let version = try XCTUnwrap(currentVersion ?? SemanticVersion("0.1.0"))
        
        var assets: [[String: Any]] = [[
            "name": "MoniLite.zip",
            "size": zipAssetSize ?? Int64(archive.count),
            "browser_download_url": zipURL.absoluteString
        ]]
        if includeChecksumAsset {
            assets.append([
                "name": "SHA256SUMS",
                "size": checksumAssetSize ?? Int64(checksum.count),
                "browser_download_url": checksumURL.absoluteString
            ])
        }
        if includeSignature {
            assets.append(["name": "MoniLite.zip.sig", "size": 64, "browser_download_url": signatureURL.absoluteString])
        }
        let releaseJSON: [[String: Any]] = [[
            "tag_name": "v0.2.0",
            "name": "Moni Lite 0.2.0",
            "body": "Release notes",
            "draft": false,
            "prerelease": isPreview,
            "published_at": "2026-01-15T12:00:00Z",
            "created_at": "2026-01-15T11:00:00Z",
            "assets": assets
        ]]
        let encodedReleases = try JSONSerialization.data(withJSONObject: releaseJSON)
        let responseData = releasesData ?? encodedReleases
        
        let network = FakeUpdateNetworkClient()
        network.dataHandler = { request, _ in
            if let releasesError {
                throw releasesError
            }
            if request.url == releasesURL {
                return UpdateHTTPResponse(
                    data: responseData,
                    finalURL: releasesFinalURL ?? releasesURL,
                    statusCode: releasesStatus,
                    expectedContentLength: releasesExpectedLength ?? Int64(responseData.count)
                )
            }
            if includeSignature, request.url == signatureURL {
                return UpdateHTTPResponse(data: signature, finalURL: signatureURL, statusCode: 200, expectedContentLength: 64)
            }
            if includeChecksumAsset, request.url == checksumURL {
                return UpdateHTTPResponse(
                    data: checksum,
                    finalURL: checksumFinalURL ?? checksumURL,
                    statusCode: checksumStatus,
                    expectedContentLength: checksumExpectedLength ?? Int64(checksum.count)
                )
            }
            throw StubError.unexpectedRequest
        }
        network.downloadHandler = { request, destination, _ in
            try archive.write(to: destination)
            return UpdateDownloadedFile(
                fileURL: destination,
                finalURL: downloadFinalURL ?? request.url ?? zipURL,
                statusCode: downloadStatus,
                expectedContentLength: downloadExpectedLength ?? Int64(archive.count)
            )
        }
        
        let cacheRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("monilite-updater-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        let verifier = StubPackageVerifier(mode: verifierMode)
        let revealed = URLBox()
        let installer = StubInstaller()
        let updater = AppUpdater(
            currentVersion: version,
            includesPreviews: includesPreviews,
            releasesURL: releasesURL,
            cacheRoot: cacheRoot,
            publicKey: privateKey.publicKey.rawRepresentation,
            networkClient: network,
            packageVerifier: verifier,
            installer: installer,
            fileRevealer: { url in revealed.values.append(url) }
        )
        return UpdaterFixture(
            cacheRoot: cacheRoot,
            releasesURL: releasesURL,
            checksumURL: checksumURL,
            signatureURL: signatureURL,
            installer: installer,
            network: network,
            verifier: verifier,
            updater: updater,
            revealed: revealed
        )
    }
}

private enum StubError: Error {
    case unavailableRelease
    case unexpectedRequest
    case unexpectedDownload
}

private struct UpdaterFixture {
    let cacheRoot: URL
    let releasesURL: URL
    let checksumURL: URL
    let signatureURL: URL
    let installer: StubInstaller
    let network: FakeUpdateNetworkClient
    let verifier: StubPackageVerifier
    let updater: AppUpdater
    let revealed: URLBox
}

private final class StubInstaller: UpdateInstalling {
    var isAvailable = true
    private(set) var starts = 0
    
    @MainActor
    func start(_ item: UpdateDownload) async throws {
        self.starts += 1
        throw UpdateFailure.fileSystem
    }
}

private final class URLBox {
    var values: [URL] = []
}

private final class FakeUpdateNetworkClient: UpdateNetworkClient {
    var dataHandler: ((URLRequest, Int64) async throws -> UpdateHTTPResponse)?
    var downloadHandler: ((URLRequest, URL, Int64) async throws -> UpdateDownloadedFile)?
    private(set) var dataRequests: [(url: URL, maximumBytes: Int64)] = []
    private(set) var downloadRequests: [(url: URL, destination: URL, maximumBytes: Int64)] = []
    
    func data(for request: URLRequest, maximumBytes: Int64) async throws -> UpdateHTTPResponse {
        guard let url = request.url else { throw StubError.unexpectedRequest }
        self.dataRequests.append((url: url, maximumBytes: maximumBytes))
        guard let handler = self.dataHandler else { throw StubError.unexpectedRequest }
        return try await handler(request, maximumBytes)
    }
    
    func download(for request: URLRequest, to destination: URL, maximumBytes: Int64) async throws -> UpdateDownloadedFile {
        guard let url = request.url else { throw StubError.unexpectedDownload }
        self.downloadRequests.append((url: url, destination: destination, maximumBytes: maximumBytes))
        guard let handler = self.downloadHandler else { throw StubError.unexpectedDownload }
        return try await handler(request, destination, maximumBytes)
    }
}

private final class StubPackageVerifier: UpdatePackageVerifying {
    enum Mode {
        case success(CodeSignatureKind)
        case failure(BundleVerificationError)
    }
    
    let mode: Mode
    private(set) var verifyCallCount = 0
    
    init(mode: Mode) {
        self.mode = mode
    }
    
    func verify(
        archiveURL: URL,
        destinationDirectory: URL,
        expectedVersion: SemanticVersion
    ) async throws -> VerifiedPackage {
        self.verifyCallCount += 1
        switch self.mode {
        case .success(let signature):
            let appURL = destinationDirectory.appendingPathComponent("Extracted-" + UUID().uuidString, isDirectory: true)
                .appendingPathComponent("MoniLite.app", isDirectory: true)
            let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": AppBundleVerifier.expectedBundleIdentifier, "CFBundleShortVersionString": expectedVersion.description]
            try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
            return VerifiedPackage(appURL: appURL, signature: signature, architectures: ["arm64"])
        case .failure(let error):
            throw error
        }
    }
}

private struct StubSignatureVerifier: CodeSignatureVerifying {
    let kind: CodeSignatureKind
    
    func verify(appURL: URL, expectedIdentifier: String) throws -> CodeSignatureInfo {
        CodeSignatureInfo(identifier: expectedIdentifier, kind: self.kind)
    }
}

private struct StubArchitectureReader: MachOArchitectureReading {
    let architectures: Set<String>
    
    func architectures(of executableURL: URL) throws -> Set<String> {
        self.architectures
    }
}

private final class SequenceProcessRunner: ProcessRunning {
    struct Invocation {
        let executable: URL
        let arguments: [String]
        let timeout: TimeInterval
    }
    
    private var outputs: [ProcessOutput]
    private(set) var invocations: [Invocation] = []
    
    init(outputs: [ProcessOutput]) {
        self.outputs = outputs
    }
    
    func run(_ executable: URL, arguments: [String], timeout: TimeInterval) throws -> ProcessOutput {
        self.invocations.append(Invocation(executable: executable, arguments: arguments, timeout: timeout))
        guard !self.outputs.isEmpty else {
            throw ProcessRunningError.launchFailed(executable.lastPathComponent)
        }
        return self.outputs.removeFirst()
    }
}

private struct TestZIPEntry {
    let path: String
    var data = Data()
    var method: UInt16 = 0
    var flags: UInt16 = 0
    var unixMode: UInt16 = 0x81A4
    var compressedSizeOverride: UInt32?
    var uncompressedSizeOverride: UInt32?
    var localMethod: UInt16?
    var localFlags: UInt16?
    
    static func file(_ path: String, data: Data, flags: UInt16 = 0) -> TestZIPEntry {
        TestZIPEntry(path: path, data: data, flags: flags)
    }
    
    static func directory(_ path: String) -> TestZIPEntry {
        TestZIPEntry(path: path, unixMode: 0x41ED)
    }
    
    static func symlink(_ path: String, target: String) -> TestZIPEntry {
        TestZIPEntry(path: path, data: Data(target.utf8), unixMode: 0xA1FF)
    }
}

private enum TestZIPBuilder {
    static func validArchive() -> Data {
        self.archive(entries: [
            .directory("MoniLite.app/"),
            .file("MoniLite.app/Contents/Info.plist", data: Data("plist".utf8))
        ])
    }
    
    static func archive(entries: [TestZIPEntry]) -> Data {
        struct CentralRecord {
            let name: Data
            let entry: TestZIPEntry
            let offset: UInt32
            let compressedSize: UInt32
            let uncompressedSize: UInt32
        }
        
        var output = Data()
        var records: [CentralRecord] = []
        for entry in entries {
            let name = Data(entry.path.utf8)
            let compressedSize = entry.compressedSizeOverride ?? UInt32(entry.data.count)
            let uncompressedSize = entry.uncompressedSizeOverride ?? UInt32(entry.data.count)
            let offset = UInt32(output.count)
            output.appendLE32(0x04034B50)
            output.appendLE16(20)
            output.appendLE16(entry.localFlags ?? entry.flags)
            output.appendLE16(entry.localMethod ?? entry.method)
            output.appendLE16(0)
            output.appendLE16(0)
            output.appendLE32(0)
            output.appendLE32(compressedSize)
            output.appendLE32(uncompressedSize)
            output.appendLE16(UInt16(name.count))
            output.appendLE16(0)
            output.append(name)
            output.append(entry.data)
            records.append(CentralRecord(
                name: name,
                entry: entry,
                offset: offset,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize
            ))
        }
        
        let centralOffset = UInt32(output.count)
        for record in records {
            output.appendLE32(0x02014B50)
            output.appendLE16(0x0314)
            output.appendLE16(20)
            output.appendLE16(record.entry.flags)
            output.appendLE16(record.entry.method)
            output.appendLE16(0)
            output.appendLE16(0)
            output.appendLE32(0)
            output.appendLE32(record.compressedSize)
            output.appendLE32(record.uncompressedSize)
            output.appendLE16(UInt16(record.name.count))
            output.appendLE16(0)
            output.appendLE16(0)
            output.appendLE16(0)
            output.appendLE16(0)
            output.appendLE32(UInt32(record.entry.unixMode) << 16)
            output.appendLE32(record.offset)
            output.append(record.name)
        }
        let centralSize = UInt32(output.count) - centralOffset
        output.appendLE32(0x06054B50)
        output.appendLE16(0)
        output.appendLE16(0)
        output.appendLE16(UInt16(records.count))
        output.appendLE16(UInt16(records.count))
        output.appendLE32(centralSize)
        output.appendLE32(centralOffset)
        output.appendLE16(0)
        return output
    }
}

private enum TestBundleBuilder {
    static func create(
        in root: URL,
        bundleID: String = "com.dpcau.monilite",
        version: String = "0.2.0",
        infoOverrides: [String: Any] = [:]
    ) throws -> URL {
        let appURL = root.appendingPathComponent("MoniLite.app", isDirectory: true)
        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        let macOSURL = contentsURL.appendingPathComponent("MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSURL, withIntermediateDirectories: true)
        
        var info: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleShortVersionString": version,
            "CFBundleVersion": "1",
            "CFBundleExecutable": "MoniLite",
            "CFBundlePackageType": "APPL",
            "LSMinimumSystemVersion": "12.0"
        ]
        for (key, value) in infoOverrides {
            info[key] = value
        }
        let infoData = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try infoData.write(to: contentsURL.appendingPathComponent("Info.plist", isDirectory: false))
        let executablePath = info["CFBundleExecutable"] as? String ?? "MoniLite"
        if executablePath == "MoniLite" {
            try Data([0xCF, 0xFA, 0xED, 0xFE]).write(to: macOSURL.appendingPathComponent("MoniLite", isDirectory: false))
        }
        return appURL
    }
}

private extension Data {
    mutating func appendLE16(_ value: UInt16) {
        self.append(UInt8(truncatingIfNeeded: value))
        self.append(UInt8(truncatingIfNeeded: value >> 8))
    }
    
    mutating func appendLE32(_ value: UInt32) {
        self.append(UInt8(truncatingIfNeeded: value))
        self.append(UInt8(truncatingIfNeeded: value >> 8))
        self.append(UInt8(truncatingIfNeeded: value >> 16))
        self.append(UInt8(truncatingIfNeeded: value >> 24))
    }
}
