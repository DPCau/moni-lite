//
//  PackagedUpdateTests.swift
//  Tests
//
//  Exercises the production update package verifier against a real local app archive.
//

import Foundation
import XCTest

@testable import MoniLite

final class PackagedUpdateTests: XCTestCase {
    func testProductionPackageVerifierAcceptsUniversalAdHocArchive() async throws {
        let configuration = try PackagedUpdateTestConfiguration.load()
        let destination = try configuration.makeDestination(named: "accepted")
        defer { try? FileManager.default.removeItem(at: destination) }
        
        let package = try await UpdatePackageVerifier().verify(
            archiveURL: configuration.archiveURL,
            destinationDirectory: destination,
            expectedVersion: configuration.expectedVersion
        )
        
        XCTAssertEqual(package.signature, .adHoc, "Expected the local package to be ad-hoc signed")
        XCTAssertTrue(package.signature.isAdHoc)
        XCTAssertTrue(package.signature.isAllowedForManualInstallation)
        XCTAssertEqual(
            package.architectures,
            Set(["arm64", "x86_64"]),
            "Expected the local package executable to contain both supported architectures"
        )
        XCTAssertTrue(
            package.appURL.standardizedFileURL.path.hasPrefix(destination.standardizedFileURL.path + "/"),
            "The production verifier must extract only inside the test sandbox"
        )
        
        let infoURL = package.appURL.appendingPathComponent("Contents/Info.plist", isDirectory: false)
        let infoData = try Data(contentsOf: infoURL)
        let info = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any]
        )
        XCTAssertEqual(info["CFBundleIdentifier"] as? String, AppBundleVerifier.expectedBundleIdentifier)
        XCTAssertEqual(info["CFBundleExecutable"] as? String, AppBundleVerifier.expectedExecutableName)
        XCTAssertEqual(info["CFBundleShortVersionString"] as? String, configuration.expectedVersion.description)
    }
    
    func testProductionPackageVerifierRejectsWrongExpectedVersion() async throws {
        let configuration = try PackagedUpdateTestConfiguration.load()
        let destination = try configuration.makeDestination(named: "wrong-version")
        defer { try? FileManager.default.removeItem(at: destination) }
        let wrongVersionString = configuration.expectedVersion.description == "999.999.999" ? "998.999.999" : "999.999.999"
        let wrongVersion = try XCTUnwrap(SemanticVersion(wrongVersionString))
        XCTAssertNotEqual(wrongVersion, configuration.expectedVersion)
        
        do {
            _ = try await UpdatePackageVerifier().verify(
                archiveURL: configuration.archiveURL,
                destinationDirectory: destination,
                expectedVersion: wrongVersion
            )
            XCTFail("Expected UpdatePackageVerifier to reject version \(wrongVersion)")
        } catch let error as BundleVerificationError {
            XCTAssertEqual(error, .invalidBundleVersion)
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
        } catch {
            XCTFail("Expected BundleVerificationError.invalidBundleVersion, got \(error)")
        }
    }
}

struct PackagedUpdateTestConfiguration {
    private static let archiveKey = "MONILITE_UPDATE_ARCHIVE"
    private static let expectedVersionKey = "MONILITE_EXPECTED_VERSION"
    private static let testRootKey = "MONILITE_UPDATE_TEST_ROOT"
    private static let requirePackageTestsKey = "MONILITE_REQUIRE_PACKAGE_TESTS"
    
    let archiveURL: URL
    let expectedVersion: SemanticVersion
    let testRootURL: URL
    
    static func load() throws -> PackagedUpdateTestConfiguration {
        let environment = ProcessInfo.processInfo.environment
        let archivePath = environment[self.archiveKey]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !archivePath.isEmpty else {
            if environment[self.requirePackageTestsKey] == "1" {
                throw PackagedUpdateTestError.missingEnvironment(self.archiveKey)
            }
            throw XCTSkip("Set \(self.archiveKey) to run the production package verifier tests")
        }
        
        guard let rawVersion = environment[self.expectedVersionKey],
              let expectedVersion = SemanticVersion(rawVersion) else {
            throw PackagedUpdateTestError.missingEnvironment(self.expectedVersionKey)
        }
        guard let testRootPath = environment[self.testRootKey], !testRootPath.isEmpty else {
            throw PackagedUpdateTestError.missingEnvironment(self.testRootKey)
        }
        
        let archiveURL = URL(fileURLWithPath: archivePath).standardizedFileURL
        guard FileManager.default.fileExists(atPath: archiveURL.path) else {
            throw PackagedUpdateTestError.archiveNotFound(archiveURL.path)
        }
        let testRootURL = URL(fileURLWithPath: testRootPath, isDirectory: true).standardizedFileURL
        
        return PackagedUpdateTestConfiguration(
            archiveURL: archiveURL,
            expectedVersion: expectedVersion,
            testRootURL: testRootURL
        )
    }
    
    func makeDestination(named name: String) throws -> URL {
        let destination = self.testRootURL.appendingPathComponent(
            "\(name)-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        return destination
    }
}

private enum PackagedUpdateTestError: Error, CustomStringConvertible {
    case missingEnvironment(String)
    case archiveNotFound(String)
    
    var description: String {
        switch self {
        case .missingEnvironment(let name):
            return "Missing required packaged updater test environment variable: \(name)"
        case .archiveNotFound(let path):
            return "Packaged updater test archive does not exist: \(path)"
        }
    }
}
