//
//  UpdateBundleTests.swift
//  Tests
//
//  Production-compatibility tests for update bundle validation, ZIP inspection, extraction, and process I/O.
//

import Darwin
import Foundation
import XCTest
@testable import MoniLite

final class UpdateBundleProductionSignatureTests: XCTestCase {
    func testProductionArchiveRejectsTamperedInfoPlistThroughRealCodeSignature() async throws {
        let configuration = try PackagedUpdateTestConfiguration.load()
        let destination = try configuration.makeDestination(named: "tampered-info")
        defer { try? FileManager.default.removeItem(at: destination) }
        
        let package = try await UpdatePackageVerifier().verify(
            archiveURL: configuration.archiveURL,
            destinationDirectory: destination,
            expectedVersion: configuration.expectedVersion
        )
        let infoURL = package.appURL.appendingPathComponent("Contents/Info.plist", isDirectory: false)
        var info = try UpdateBundleTestSupport.plist(at: infoURL)
        info["UpdateBundleTamperMarker"] = true
        let tamperedData = try PropertyListSerialization.data(
            fromPropertyList: info,
            format: .xml,
            options: 0
        )
        try tamperedData.write(to: infoURL, options: .atomic)
        
        let extractedRoot = package.appURL.deletingLastPathComponent()
        XCTAssertThrowsError(
            try AppBundleVerifier().verify(
                extractedRoot: extractedRoot,
                expectedVersion: configuration.expectedVersion
            )
        ) { error in
            XCTAssertEqual(error as? BundleVerificationError, .invalidSignature)
        }
    }
}

final class UpdateBundleAppVerifierTests: XCTestCase {
    func testExactExecutableVersionAndArchitectureRequirements() throws {
        try self.assertFailure(executableName: "Other", expected: .invalidExecutable)
        try self.assertFailure(version: "v0.2.0", expected: .invalidBundleVersion)
        try self.assertFailure(version: "0.2.0+build.7", expected: .invalidBundleVersion)
        try self.assertFailure(version: "0.3.0", expected: .invalidBundleVersion)
        try self.assertFailure(architectures: ["x86_64"], expected: .unsupportedArchitecture)
        try self.assertFailure(architectures: [], expected: .unsupportedArchitecture)
    }
    
    func testFrameworkSymlinkChainIsAccepted() throws {
        let root = try UpdateBundleTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try UpdateBundleTestSupport.createAppBundle(in: root)
        let fileManager = FileManager.default
        let frameworkURL = app.appURL.appendingPathComponent(
            "Contents/Frameworks/Test.framework",
            isDirectory: true
        )
        let versionAURL = frameworkURL.appendingPathComponent("Versions/A", isDirectory: true)
        let resourcesURL = versionAURL.appendingPathComponent("Resources", isDirectory: true)
        try fileManager.createDirectory(at: resourcesURL, withIntermediateDirectories: true)
        try Data([0xCF, 0xFA, 0xED, 0xFE]).write(to: versionAURL.appendingPathComponent("Test"))
        try Data("plist".utf8).write(to: resourcesURL.appendingPathComponent("Info.plist"))
        
        try fileManager.createSymbolicLink(
            atPath: frameworkURL.appendingPathComponent("Versions/Current").path,
            withDestinationPath: "A"
        )
        try fileManager.createSymbolicLink(
            atPath: frameworkURL.appendingPathComponent("Test").path,
            withDestinationPath: "Versions/Current/Test"
        )
        try fileManager.createSymbolicLink(
            atPath: frameworkURL.appendingPathComponent("Resources").path,
            withDestinationPath: "Versions/Current/Resources"
        )
        
        let result = try UpdateBundleTestSupport.makeVerifier().verify(
            extractedRoot: root,
            expectedVersion: try XCTUnwrap(SemanticVersion("0.2.0"))
        )
        XCTAssertEqual(result.architectures, ["arm64"])
    }
    
    func testEscapingAbsoluteTraversingSelfAndMissingSymlinksAreRejected() throws {
        try self.assertRejectedSymlink(name: "Escape", target: "../../../etc/passwd")
        try self.assertRejectedSymlink(name: "Absolute", target: "/etc/passwd")
        try self.assertRejectedSymlink(name: "Traversal", target: "Contents/../Info.plist")
        try self.assertRejectedSymlink(name: "Loop", target: "Loop")
        try self.assertRejectedSymlink(name: "Missing", target: "Missing")
    }
    
    func testEnumerationErrorIsRejected() throws {
        guard geteuid() != 0 else {
            throw XCTSkip("Permission-based enumeration failures are not observable as root")
        }
        let root = try UpdateBundleTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try UpdateBundleTestSupport.createAppBundle(in: root)
        let privateDirectory = app.appURL.appendingPathComponent("Contents/Private", isDirectory: true)
        try FileManager.default.createDirectory(at: privateDirectory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: privateDirectory.path
            )
        }
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o000],
            ofItemAtPath: privateDirectory.path
        )
        
        let verifier = UpdateBundleTestSupport.makeVerifier()
        XCTAssertThrowsError(
            try verifier.verify(
                extractedRoot: root,
                expectedVersion: try XCTUnwrap(SemanticVersion("0.2.0"))
            )
        ) { error in
            XCTAssertEqual(error as? BundleVerificationError, .unsafeExtractionLayout)
        }
    }
    
    func testOnlyManualInstallationClassificationIsRetained() {
        XCTAssertTrue(CodeSignatureKind.developerID(teamIdentifier: "OTHER").isAllowedForManualInstallation)
        XCTAssertTrue(CodeSignatureKind.adHoc.isAllowedForManualInstallation)
        XCTAssertFalse(CodeSignatureKind.other.isAllowedForManualInstallation)
    }
    
    private func assertFailure(
        version: String = "0.2.0",
        executableName: String = "MoniLite",
        architectures: Set<String> = ["arm64"],
        expected: BundleVerificationError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let root = try UpdateBundleTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try UpdateBundleTestSupport.createAppBundle(
            in: root,
            version: version,
            executableName: executableName
        )
        let verifier = UpdateBundleTestSupport.makeVerifier(architectures: architectures)
        let expectedVersion = try XCTUnwrap(SemanticVersion("0.2.0"))
        XCTAssertThrowsError(
            try verifier.verify(extractedRoot: root, expectedVersion: expectedVersion),
            file: file,
            line: line
        ) { error in
            XCTAssertEqual(error as? BundleVerificationError, expected, file: file, line: line)
        }
    }
    
    private func assertRejectedSymlink(
        name: String,
        target: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let root = try UpdateBundleTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try UpdateBundleTestSupport.createAppBundle(in: root)
        let linkURL = app.appURL.appendingPathComponent("Contents/\(name)")
        try FileManager.default.createSymbolicLink(
            atPath: linkURL.path,
            withDestinationPath: target
        )
        let verifier = UpdateBundleTestSupport.makeVerifier()
        let expectedVersion = try XCTUnwrap(SemanticVersion("0.2.0"))
        XCTAssertThrowsError(
            try verifier.verify(extractedRoot: root, expectedVersion: expectedVersion),
            file: file,
            line: line
        ) { error in
            let bundleError = error as? BundleVerificationError
            XCTAssertTrue(
                bundleError == .unsafeSymlink(name) || bundleError == .unsafeExtractionLayout,
                "Expected symlink \(name) to be rejected, got \(error)",
                file: file,
                line: line
            )
        }
    }
}

final class UpdateBundleZIPInspectorTests: XCTestCase {
    func testFrameworkSymlinkLayoutIsAccepted() throws {
        let data = UpdateBundleZIPBuilder.archive(entries: [
            .file(
                "MoniLite.app/Contents/Frameworks/Test.framework/Versions/A/Test",
                data: Data([0xCF, 0xFA, 0xED, 0xFE])
            ),
            .file(
                "MoniLite.app/Contents/Frameworks/Test.framework/Versions/A/Resources/Info.plist",
                data: Data("plist".utf8)
            ),
            .symlink(
                "MoniLite.app/Contents/Frameworks/Test.framework/Versions/Current",
                target: "A"
            ),
            .symlink(
                "MoniLite.app/Contents/Frameworks/Test.framework/Test",
                target: "Versions/Current/Test"
            ),
            .symlink(
                "MoniLite.app/Contents/Frameworks/Test.framework/Resources",
                target: "Versions/Current/Resources"
            )
        ])
        
        let report = try ZipArchiveInspector.inspect(data: data)
        XCTAssertEqual(report.entryCount, 5)
        XCTAssertEqual(report.symlinkCount, 3)
        XCTAssertEqual(report.topLevelEntries, Set(["MoniLite.app"]))
    }
    
    func testEntryBelowSymlinkParentIsRejectedCaseInsensitively() {
        let childPath = "MoniLite.app/Contents/current/Info.plist"
        let data = UpdateBundleZIPBuilder.archive(entries: [
            .symlink("MoniLite.app/Contents/Current", target: "Real"),
            .file(childPath, data: Data("plist".utf8))
        ])
        XCTAssertThrowsError(try ZipArchiveInspector.inspect(data: data)) { error in
            XCTAssertEqual(error as? ZipSafetyError, .unsafeEntryPath(childPath))
        }
    }
    
    func testSymlinkTargetTraversalAbsoluteAndSelfReferenceAreRejected() {
        let linkPath = "MoniLite.app/Contents/Link"
        for target in ["../Info.plist", "../../../etc/passwd", "/etc/passwd", "Contents/../Info.plist", "Link"] {
            let data = UpdateBundleZIPBuilder.archive(entries: [
                .symlink(linkPath, target: target)
            ])
            XCTAssertThrowsError(try ZipArchiveInspector.inspect(data: data), target) { error in
                XCTAssertEqual(error as? ZipSafetyError, .symlinkTargetEscapes(linkPath))
            }
        }
    }
    
    func testInspectionSupportsNonZeroBasedDataSlice() throws {
        let archive = UpdateBundleZIPBuilder.archive(entries: [
            .file("MoniLite.app/Contents/Info.plist", data: Data("plist".utf8))
        ])
        var backing = Data([0xAA, 0xBB])
        backing.append(archive)
        let slice: Data = backing[2...]
        XCTAssertEqual(slice.startIndex, 2)
        
        let report = try ZipArchiveInspector.inspect(data: slice)
        XCTAssertEqual(report.entryCount, 1)
        XCTAssertEqual(report.topLevelEntries, Set(["MoniLite.app"]))
    }
}

final class UpdateBundleExtractionTests: XCTestCase {
    func testDittoExtractorPreservesExistingDestinations() throws {
        let root = try UpdateBundleTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let fileManager = FileManager.default
        let archiveURL = root.appendingPathComponent("archive.zip")
        let neverCalledRunner = UpdateBundleRecordingProcessRunner { _, _, _ in
            XCTFail("The process runner must not run for an unsafe destination")
            return ProcessOutput(status: 0, stdout: Data(), stderr: Data())
        }
        let extractor = DittoArchiveExtractor(processRunner: neverCalledRunner)
        
        let nonEmpty = root.appendingPathComponent("non-empty", isDirectory: true)
        try fileManager.createDirectory(at: nonEmpty, withIntermediateDirectories: true)
        let sentinel = nonEmpty.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: sentinel)
        XCTAssertThrowsError(try extractor.extract(archiveURL: archiveURL, to: nonEmpty)) { error in
            XCTAssertEqual(error as? BundleVerificationError, .unsafeExtractionLayout)
        }
        XCTAssertEqual(try Data(contentsOf: sentinel), Data("keep".utf8))
        
        let realDirectory = root.appendingPathComponent("real", isDirectory: true)
        try fileManager.createDirectory(at: realDirectory, withIntermediateDirectories: true)
        let realSentinel = realDirectory.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: realSentinel)
        let linkDestination = root.appendingPathComponent("linked", isDirectory: true)
        try fileManager.createSymbolicLink(
            atPath: linkDestination.path,
            withDestinationPath: realDirectory.path
        )
        XCTAssertThrowsError(try extractor.extract(archiveURL: archiveURL, to: linkDestination)) { error in
            XCTAssertEqual(error as? BundleVerificationError, .unsafeExtractionLayout)
        }
        XCTAssertEqual(try Data(contentsOf: realSentinel), Data("keep".utf8))
        XCTAssertTrue(neverCalledRunner.invocations.isEmpty)
    }
    
    func testDittoExtractorKeepsPreexistingEmptyDestinationOnFailure() throws {
        let root = try UpdateBundleTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let runner = UpdateBundleRecordingProcessRunner { _, _, _ in
            ProcessOutput(status: 1, stdout: Data(), stderr: Data("failed".utf8))
        }
        let extractor = DittoArchiveExtractor(processRunner: runner)
        
        XCTAssertThrowsError(
            try extractor.extract(
                archiveURL: root.appendingPathComponent("archive.zip"),
                to: destination
            )
        ) { error in
            XCTAssertEqual(error as? BundleVerificationError, .unsafeExtractionLayout)
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
        XCTAssertEqual(runner.invocations.count, 1)
        XCTAssertEqual(
            runner.invocations.first?.arguments,
            ["-x", "-k", root.appendingPathComponent("archive.zip").path, destination.path]
        )
    }
    
    func testPackageVerifierPreservesDestinationAndCleansOwnedExtractionOnFailure() async throws {
        let root = try UpdateBundleTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let archiveURL = try self.makeSyntheticArchive(in: root)
        let destination = root.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let sentinel = destination.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: sentinel)
        let preexisting = destination.appendingPathComponent("preexisting", isDirectory: true)
        try FileManager.default.createDirectory(at: preexisting, withIntermediateDirectories: true)
        
        let failingExtractor = UpdateBundleFakeExtractor { _, _ in
            throw UpdateBundleTestError.expectedFailure
        }
        let verifier = UpdatePackageVerifier(
            extractor: failingExtractor,
            bundleVerifier: UpdateBundleTestSupport.makeVerifier()
        )
        
        do {
            _ = try await verifier.verify(
                archiveURL: archiveURL,
                destinationDirectory: destination,
                expectedVersion: try XCTUnwrap(SemanticVersion("0.2.0"))
            )
            XCTFail("Expected extraction failure")
        } catch let error as UpdateBundleTestError {
            XCTAssertEqual(error, .expectedFailure)
        } catch {
            XCTFail("Expected the extractor error, got \(error)")
        }
        
        let remaining = try FileManager.default.contentsOfDirectory(atPath: destination.path).sorted()
        XCTAssertEqual(remaining, ["keep.txt", "preexisting"])
        XCTAssertEqual(try Data(contentsOf: sentinel), Data("keep".utf8))
    }
    
    func testPackageVerifierExtractsIntoOwnedChildAndKeepsExistingDestination() async throws {
        let root = try UpdateBundleTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let archiveURL = try self.makeSyntheticArchive(in: root)
        let destination = root.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let sentinel = destination.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: sentinel)
        
        let extractor = UpdateBundleFakeExtractor { _, extractionRoot in
            _ = try UpdateBundleTestSupport.createAppBundle(in: extractionRoot)
        }
        let bundleVerifier = UpdateBundleTestSupport.makeVerifier(
            signature: .developerID(teamIdentifier: "OTHER"),
            architectures: ["arm64"]
        )
        let verifier = UpdatePackageVerifier(
            extractor: extractor,
            bundleVerifier: bundleVerifier
        )
        let package = try await verifier.verify(
            archiveURL: archiveURL,
            destinationDirectory: destination,
            expectedVersion: try XCTUnwrap(SemanticVersion("0.2.0"))
        )
        
        let extractionRoot = try XCTUnwrap(extractor.destinations.first)
        XCTAssertEqual(extractor.destinations.count, 1)
        XCTAssertEqual(
            extractionRoot.deletingLastPathComponent().standardizedFileURL,
            destination.standardizedFileURL
        )
        XCTAssertTrue(extractionRoot.lastPathComponent.hasPrefix("Extracted-"))
        XCTAssertTrue(
            package.appURL.standardizedFileURL.path.hasPrefix(extractionRoot.standardizedFileURL.path + "/")
        )
        XCTAssertEqual(package.signature, .developerID(teamIdentifier: "OTHER"))
        XCTAssertEqual(try Data(contentsOf: sentinel), Data("keep".utf8))
    }
    
    func testPackageVerifierRejectsTraversalAndSymlinkDestinationBeforeExtraction() async throws {
        let root = try UpdateBundleTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let badPath = "MoniLite.app/Contents/../Info.plist"
        let badArchive = root.appendingPathComponent("bad.zip")
        try UpdateBundleZIPBuilder.archive(entries: [
            .file(badPath, data: Data("plist".utf8))
        ]).write(to: badArchive)
        let neverCalled = UpdateBundleFakeExtractor { _, _ in
            XCTFail("Traversal archives must be rejected before extraction")
        }
        let verifier = UpdatePackageVerifier(
            extractor: neverCalled,
            bundleVerifier: UpdateBundleTestSupport.makeVerifier()
        )
        let destination = root.appendingPathComponent("destination", isDirectory: true)
        do {
            _ = try await verifier.verify(
                archiveURL: badArchive,
                destinationDirectory: destination,
                expectedVersion: try XCTUnwrap(SemanticVersion("0.2.0"))
            )
            XCTFail("Expected traversal rejection")
        } catch let error as ZipSafetyError {
            XCTAssertEqual(error, .unsafeEntryPath(badPath))
        } catch {
            XCTFail("Expected unsafeEntryPath, got \(error)")
        }
        XCTAssertTrue(neverCalled.destinations.isEmpty)
        
        let validArchive = try self.makeSyntheticArchive(in: root)
        let realDestination = root.appendingPathComponent("real-destination", isDirectory: true)
        try FileManager.default.createDirectory(at: realDestination, withIntermediateDirectories: true)
        let sentinel = realDestination.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: sentinel)
        let linkedDestination = root.appendingPathComponent("linked-destination", isDirectory: true)
        try FileManager.default.createSymbolicLink(
            atPath: linkedDestination.path,
            withDestinationPath: realDestination.path
        )
        do {
            _ = try await verifier.verify(
                archiveURL: validArchive,
                destinationDirectory: linkedDestination,
                expectedVersion: try XCTUnwrap(SemanticVersion("0.2.0"))
            )
            XCTFail("Expected symlink destination rejection")
        } catch let error as BundleVerificationError {
            XCTAssertEqual(error, .unsafeExtractionLayout)
        } catch {
            XCTFail("Expected unsafeExtractionLayout, got \(error)")
        }
        XCTAssertEqual(try Data(contentsOf: sentinel), Data("keep".utf8))
        XCTAssertTrue(neverCalled.destinations.isEmpty)
    }
    
    private func makeSyntheticArchive(in root: URL) throws -> URL {
        let archiveURL = root.appendingPathComponent("MoniLite-\(UUID().uuidString).zip")
        let data = UpdateBundleZIPBuilder.archive(entries: [
            .file("MoniLite.app/Contents/Info.plist", data: Data("placeholder".utf8)),
            .file("MoniLite.app/Contents/MacOS/MoniLite", data: Data([0xCF, 0xFA, 0xED, 0xFE]))
        ])
        try data.write(to: archiveURL)
        return archiveURL
    }
}

final class UpdateBundleProcessRunnerTests: XCTestCase {
    func testSystemProcessRunnerDrainsLargeStdoutAndStderrWithoutDeadlock() throws {
        let byteCount = 512 * 1024
        let script = "/usr/bin/head -c \(byteCount) /dev/zero; /usr/bin/head -c \(byteCount) /dev/zero >&2"
        let output = try SystemProcessRunner().run(
            URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", script],
            timeout: 10
        )
        
        XCTAssertEqual(output.status, 0)
        XCTAssertEqual(output.stdout.count, byteCount)
        XCTAssertEqual(output.stderr.count, byteCount)
        XCTAssertTrue(output.stdout.allSatisfy { $0 == 0 })
        XCTAssertTrue(output.stderr.allSatisfy { $0 == 0 })
    }
    
    func testSystemProcessRunnerTimesOutAndTerminates() {
        let started = Date()
        XCTAssertThrowsError(
            try SystemProcessRunner().run(
                URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "exec /bin/sleep 5"],
                timeout: 0.2
            )
        ) { error in
            XCTAssertEqual(error as? ProcessRunningError, .timedOut("sh"))
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 4)
    }
    
    func testSystemProcessRunnerReportsLaunchFailure() {
        let executable = URL(fileURLWithPath: "/tmp/monilite-missing-\(UUID().uuidString)")
        XCTAssertThrowsError(
            try SystemProcessRunner().run(executable, arguments: [], timeout: 1)
        ) { error in
            XCTAssertEqual(error as? ProcessRunningError, .launchFailed(executable.lastPathComponent))
        }
    }
}

private enum UpdateBundleTestError: Error, Equatable {
    case expectedFailure
}

private enum UpdateBundleTestSupport {
    static func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "monilite-update-bundle-tests-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    
    static func createAppBundle(
        in root: URL,
        version: String = "0.2.0",
        executableName: String = "MoniLite"
    ) throws -> (appURL: URL, infoURL: URL, executableURL: URL) {
        let appURL = root.appendingPathComponent("MoniLite.app", isDirectory: true)
        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        let macOSURL = contentsURL.appendingPathComponent("MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSURL, withIntermediateDirectories: true)
        
        let info: [String: Any] = [
            "CFBundleIdentifier": "com.dpcau.monilite",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": "1",
            "CFBundleExecutable": executableName,
            "CFBundlePackageType": "APPL",
            "LSMinimumSystemVersion": "12.0"
        ]
        let infoData = try PropertyListSerialization.data(
            fromPropertyList: info,
            format: .xml,
            options: 0
        )
        let infoURL = contentsURL.appendingPathComponent("Info.plist", isDirectory: false)
        try infoData.write(to: infoURL)
        
        let executableURL = macOSURL.appendingPathComponent(executableName, isDirectory: false)
        if executableName == "MoniLite" {
            try Data([0xCF, 0xFA, 0xED, 0xFE]).write(to: executableURL)
        }
        return (appURL, infoURL, executableURL)
    }
    
    static func makeVerifier(
        signature: CodeSignatureKind = .adHoc,
        architectures: Set<String> = ["arm64"]
    ) -> AppBundleVerifier {
        AppBundleVerifier(
            currentSystemVersion: OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0),
            currentArchitecture: "arm64",
            signatureVerifier: UpdateBundleStubSignatureVerifier(kind: signature),
            architectureReader: UpdateBundleStubArchitectureReader(architectures: architectures)
        )
    }
    
    static func plist(at url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
    }
}

private struct UpdateBundleStubSignatureVerifier: CodeSignatureVerifying {
    let kind: CodeSignatureKind
    
    func verify(appURL: URL, expectedIdentifier: String) throws -> CodeSignatureInfo {
        CodeSignatureInfo(identifier: expectedIdentifier, kind: self.kind)
    }
}

private struct UpdateBundleStubArchitectureReader: MachOArchitectureReading {
    let architectures: Set<String>
    
    func architectures(of executableURL: URL) throws -> Set<String> {
        self.architectures
    }
}

private final class UpdateBundleRecordingProcessRunner: ProcessRunning {
    struct Invocation {
        let executable: URL
        let arguments: [String]
        let timeout: TimeInterval
    }
    
    private let handler: (URL, [String], TimeInterval) throws -> ProcessOutput
    private(set) var invocations: [Invocation] = []
    
    init(handler: @escaping (URL, [String], TimeInterval) throws -> ProcessOutput) {
        self.handler = handler
    }
    
    func run(_ executable: URL, arguments: [String], timeout: TimeInterval) throws -> ProcessOutput {
        self.invocations.append(Invocation(executable: executable, arguments: arguments, timeout: timeout))
        return try self.handler(executable, arguments, timeout)
    }
}

private final class UpdateBundleFakeExtractor: UpdateArchiveExtracting {
    private let handler: (URL, URL) throws -> Void
    private(set) var destinations: [URL] = []
    
    init(handler: @escaping (URL, URL) throws -> Void) {
        self.handler = handler
    }
    
    func extract(archiveURL: URL, to destinationDirectory: URL) throws {
        self.destinations.append(destinationDirectory)
        try self.handler(archiveURL, destinationDirectory)
    }
}

private struct UpdateBundleZIPEntry {
    let path: String
    var data = Data()
    var unixMode: UInt16 = 0x81A4
    
    static func file(_ path: String, data: Data) -> UpdateBundleZIPEntry {
        UpdateBundleZIPEntry(path: path, data: data)
    }
    
    static func symlink(_ path: String, target: String) -> UpdateBundleZIPEntry {
        UpdateBundleZIPEntry(path: path, data: Data(target.utf8), unixMode: 0xA1FF)
    }
}

private enum UpdateBundleZIPBuilder {
    static func archive(entries: [UpdateBundleZIPEntry]) -> Data {
        struct CentralRecord {
            let name: Data
            let entry: UpdateBundleZIPEntry
            let offset: UInt32
        }
        
        var output = Data()
        var records: [CentralRecord] = []
        for entry in entries {
            let name = Data(entry.path.utf8)
            let size = UInt32(entry.data.count)
            let offset = UInt32(output.count)
            output.updateBundleAppendLE32(0x04034B50)
            output.updateBundleAppendLE16(20)
            output.updateBundleAppendLE16(0)
            output.updateBundleAppendLE16(0)
            output.updateBundleAppendLE16(0)
            output.updateBundleAppendLE16(0)
            output.updateBundleAppendLE32(0)
            output.updateBundleAppendLE32(size)
            output.updateBundleAppendLE32(size)
            output.updateBundleAppendLE16(UInt16(name.count))
            output.updateBundleAppendLE16(0)
            output.append(name)
            output.append(entry.data)
            records.append(CentralRecord(name: name, entry: entry, offset: offset))
        }
        
        let centralOffset = UInt32(output.count)
        for record in records {
            let size = UInt32(record.entry.data.count)
            output.updateBundleAppendLE32(0x02014B50)
            output.updateBundleAppendLE16(0x0314)
            output.updateBundleAppendLE16(20)
            output.updateBundleAppendLE16(0)
            output.updateBundleAppendLE16(0)
            output.updateBundleAppendLE16(0)
            output.updateBundleAppendLE16(0)
            output.updateBundleAppendLE32(0)
            output.updateBundleAppendLE32(size)
            output.updateBundleAppendLE32(size)
            output.updateBundleAppendLE16(UInt16(record.name.count))
            output.updateBundleAppendLE16(0)
            output.updateBundleAppendLE16(0)
            output.updateBundleAppendLE16(0)
            output.updateBundleAppendLE16(0)
            output.updateBundleAppendLE32(UInt32(record.entry.unixMode) << 16)
            output.updateBundleAppendLE32(record.offset)
            output.append(record.name)
        }
        
        let centralSize = UInt32(output.count) - centralOffset
        output.updateBundleAppendLE32(0x06054B50)
        output.updateBundleAppendLE16(0)
        output.updateBundleAppendLE16(0)
        output.updateBundleAppendLE16(UInt16(records.count))
        output.updateBundleAppendLE16(UInt16(records.count))
        output.updateBundleAppendLE32(centralSize)
        output.updateBundleAppendLE32(centralOffset)
        output.updateBundleAppendLE16(0)
        return output
    }
}

private extension Data {
    mutating func updateBundleAppendLE16(_ value: UInt16) {
        self.append(UInt8(truncatingIfNeeded: value))
        self.append(UInt8(truncatingIfNeeded: value >> 8))
    }
    
    mutating func updateBundleAppendLE32(_ value: UInt32) {
        self.append(UInt8(truncatingIfNeeded: value))
        self.append(UInt8(truncatingIfNeeded: value >> 8))
        self.append(UInt8(truncatingIfNeeded: value >> 16))
        self.append(UInt8(truncatingIfNeeded: value >> 24))
    }
}
