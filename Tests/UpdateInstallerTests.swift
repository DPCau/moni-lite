//
//  UpdateInstallerTests.swift
//  MoniLiteTests
//
//  Offline tests for the atomic app swap transaction and signed release proofs.
//  Every filesystem object is temporary and every signing key is ephemeral.
//

import CryptoKit
import Foundation
import XCTest

@testable import MoniLite

final class UpdateTransactionTests: XCTestCase {
    func testExchangeAtomicallySwapsInstalledAndStagedDirectories() throws {
        let fixture = try self.makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        
        let installedIdentity = try UpdateTransaction.identity(fixture.installed)
        let stagedIdentity = try UpdateTransaction.identity(fixture.staged)
        let transaction = try UpdateTransaction(installed: fixture.installed, staged: fixture.staged)
        XCTAssertEqual(transaction.original, installedIdentity)
        XCTAssertEqual(try self.marker(in: fixture.installed), "installed")
        XCTAssertEqual(try self.marker(in: fixture.staged), "staged")
        
        try transaction.exchange()
        
        XCTAssertEqual(try UpdateTransaction.identity(fixture.installed), stagedIdentity)
        XCTAssertEqual(try UpdateTransaction.identity(fixture.staged), installedIdentity)
        XCTAssertEqual(try self.marker(in: fixture.installed), "staged")
        XCTAssertEqual(try self.marker(in: fixture.staged), "installed")
    }
    
    func testRestoreSwapsExchangedDirectoriesBack() throws {
        let fixture = try self.makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        
        let installedIdentity = try UpdateTransaction.identity(fixture.installed)
        let stagedIdentity = try UpdateTransaction.identity(fixture.staged)
        let transaction = try UpdateTransaction(installed: fixture.installed, staged: fixture.staged)
        
        try transaction.exchange()
        try transaction.restore()
        
        XCTAssertEqual(try UpdateTransaction.identity(fixture.installed), installedIdentity)
        XCTAssertEqual(try UpdateTransaction.identity(fixture.staged), stagedIdentity)
        XCTAssertEqual(try self.marker(in: fixture.installed), "installed")
        XCTAssertEqual(try self.marker(in: fixture.staged), "staged")
    }
    
    func testStagingCleanupRequiresCorrectOutcomeAndBothIdentities() throws {
        let fixture = try self.makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let transaction = try UpdateTransaction(installed: fixture.installed, staged: fixture.staged)
        XCTAssertFalse(transaction.canDiscardStaging(after: .verifiedNewRunning))
        try transaction.exchange()
        XCTAssertTrue(transaction.canDiscardStaging(after: .verifiedNewRunning))
        XCTAssertFalse(transaction.canDiscardStaging(after: .restoredPrevious))
        XCTAssertFalse(transaction.canDiscardStaging(after: .backupKept(.launchTimedOut)))
        try transaction.restore()
        XCTAssertTrue(transaction.canDiscardStaging(after: .restoredPrevious))
        XCTAssertFalse(transaction.canDiscardStaging(after: .verifiedNewRunning))
        XCTAssertFalse(transaction.canDiscardStaging(after: .backupKept(.restoreFailed)))
    }
    
    func testStagingCleanupRejectsConcurrentDirectoryReplacementAfterExchange() throws {
        let fm = FileManager.default
        for side in [TransactionPathSide.installed, .staged] {
            let fixture = try self.makeFixture()
            defer { try? fm.removeItem(at: fixture.root) }
            let transaction = try UpdateTransaction(installed: fixture.installed, staged: fixture.staged)
            try transaction.exchange()
            let victim = side == .installed ? fixture.installed : fixture.staged
            try fm.moveItem(at: victim, to: fixture.root.appendingPathComponent("displaced"))
            try fm.createDirectory(at: victim, withIntermediateDirectories: false)
            XCTAssertFalse(transaction.canDiscardStaging(after: .verifiedNewRunning))
            XCTAssertFalse(transaction.canDiscardStaging(after: .restoredPrevious))
        }
    }
    
    func testRepeatedAndOutOfOrderOperationsAreRejected() throws {
        let fixture = try self.makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        
        let installedIdentity = try UpdateTransaction.identity(fixture.installed)
        let stagedIdentity = try UpdateTransaction.identity(fixture.staged)
        let transaction = try UpdateTransaction(installed: fixture.installed, staged: fixture.staged)
        
        assertThrowsUpdateFailure(.fileSystem, try transaction.restore())
        XCTAssertEqual(try UpdateTransaction.identity(fixture.installed), installedIdentity)
        XCTAssertEqual(try UpdateTransaction.identity(fixture.staged), stagedIdentity)
        
        try transaction.exchange()
        assertThrowsUpdateFailure(.fileSystem, try transaction.exchange())
        XCTAssertEqual(try UpdateTransaction.identity(fixture.installed), stagedIdentity)
        XCTAssertEqual(try UpdateTransaction.identity(fixture.staged), installedIdentity)
        
        try transaction.restore()
        assertThrowsUpdateFailure(.fileSystem, try transaction.restore())
        XCTAssertEqual(try UpdateTransaction.identity(fixture.installed), installedIdentity)
        XCTAssertEqual(try UpdateTransaction.identity(fixture.staged), stagedIdentity)
    }
    
    func testSameDirectoryIsRejected() throws {
        let fixture = try self.makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        
        assertThrowsUpdateFailure(
            .fileSystem,
            try UpdateTransaction(installed: fixture.installed, staged: fixture.installed)
        )
        XCTAssertEqual(try self.marker(in: fixture.installed), "installed")
    }
    
    func testIdentityRejectsRegularFileAndSymbolicLink() throws {
        let root = try makeTemporaryDirectory("monilite-update-identity-tests")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        
        let fileParent = root.appendingPathComponent("file", isDirectory: true)
        try fm.createDirectory(at: fileParent, withIntermediateDirectories: false)
        let fileURL = fileParent.appendingPathComponent("MoniLite.app", isDirectory: false)
        try Data("not a directory".utf8).write(to: fileURL)
        assertThrowsUpdateFailure(.fileSystem, try UpdateTransaction.identity(fileURL))
        
        let targetURL = root
            .appendingPathComponent("target", isDirectory: true)
            .appendingPathComponent("MoniLite.app", isDirectory: true)
        try fm.createDirectory(at: targetURL, withIntermediateDirectories: true)
        
        let linkParent = root.appendingPathComponent("link", isDirectory: true)
        try fm.createDirectory(at: linkParent, withIntermediateDirectories: false)
        let symlinkURL = linkParent.appendingPathComponent("MoniLite.app", isDirectory: true)
        try fm.createSymbolicLink(at: symlinkURL, withDestinationURL: targetURL)
        assertThrowsUpdateFailure(.fileSystem, try UpdateTransaction.identity(symlinkURL))
    }
    
    func testExchangeRejectsRegularFileOrSymbolicLinkReplacement() throws {
        for side in [TransactionPathSide.installed, .staged] {
            for replacement in [TransactionPathReplacement.regularFile, .symbolicLink] {
                try self.assertExchangeRejectsReplacement(side, with: replacement)
            }
        }
    }
    
    func testExchangeRejectsInstalledDirectoryInodeChange() throws {
        try self.assertExchangeRejectsDirectoryReplacement(.installed)
    }
    
    func testExchangeRejectsStagedDirectoryInodeChange() throws {
        try self.assertExchangeRejectsDirectoryReplacement(.staged)
    }
    
    private func assertExchangeRejectsReplacement(
        _ side: TransactionPathSide,
        with replacement: TransactionPathReplacement,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let fixture = try self.makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let fm = FileManager.default
        
        let originalInstalled = try UpdateTransaction.identity(fixture.installed)
        let originalStaged = try UpdateTransaction.identity(fixture.staged)
        let transaction = try UpdateTransaction(installed: fixture.installed, staged: fixture.staged)
        let victim = side == .installed ? fixture.installed : fixture.staged
        let untouched = side == .installed ? fixture.staged : fixture.installed
        let untouchedIdentity = side == .installed ? originalStaged : originalInstalled
        let untouchedMarker = side == .installed ? "staged" : "installed"
        
        try fm.removeItem(at: victim)
        switch replacement {
        case .regularFile:
            try Data("not a directory".utf8).write(to: victim)
        case .symbolicLink:
            let target = victim
                .deletingLastPathComponent()
                .appendingPathComponent("Target.app", isDirectory: true)
            try fm.createDirectory(at: target, withIntermediateDirectories: false)
            try fm.createSymbolicLink(at: victim, withDestinationURL: target)
        }
        
        assertThrowsUpdateFailure(
            .fileSystem,
            try transaction.exchange(),
            "Expected \(side) replacement with \(replacement) to be rejected",
            file: file,
            line: line
        )
        XCTAssertEqual(try UpdateTransaction.identity(untouched), untouchedIdentity, file: file, line: line)
        XCTAssertEqual(try self.marker(in: untouched), untouchedMarker, file: file, line: line)
    }
    
    private func assertExchangeRejectsDirectoryReplacement(
        _ side: TransactionPathSide,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let fixture = try self.makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let fm = FileManager.default
        
        let originalInstalled = try UpdateTransaction.identity(fixture.installed)
        let originalStaged = try UpdateTransaction.identity(fixture.staged)
        let transaction = try UpdateTransaction(installed: fixture.installed, staged: fixture.staged)
        let victim = side == .installed ? fixture.installed : fixture.staged
        let untouched = side == .installed ? fixture.staged : fixture.installed
        let originalVictim = side == .installed ? originalInstalled : originalStaged
        let untouchedIdentity = side == .installed ? originalStaged : originalInstalled
        let untouchedMarker = side == .installed ? "staged" : "installed"
        
        let displaced = victim
            .deletingLastPathComponent()
            .appendingPathComponent("Displaced-\(UUID().uuidString).app", isDirectory: true)
        try fm.moveItem(at: victim, to: displaced)
        try fm.createDirectory(at: victim, withIntermediateDirectories: false)
        try Data("replacement".utf8).write(to: victim.appendingPathComponent("marker"))
        
        let replacementIdentity = try UpdateTransaction.identity(victim)
        XCTAssertNotEqual(replacementIdentity, originalVictim, file: file, line: line)
        
        assertThrowsUpdateFailure(
            .fileSystem,
            try transaction.exchange(),
            "Expected changed \(side) directory inode to be rejected",
            file: file,
            line: line
        )
        XCTAssertEqual(try UpdateTransaction.identity(victim), replacementIdentity, file: file, line: line)
        XCTAssertEqual(try UpdateTransaction.identity(untouched), untouchedIdentity, file: file, line: line)
        XCTAssertEqual(try self.marker(in: victim), "replacement", file: file, line: line)
        XCTAssertEqual(try self.marker(in: untouched), untouchedMarker, file: file, line: line)
    }
    
    private func makeFixture() throws -> UpdateTransactionFixture {
        let fm = FileManager.default
        let root = try makeTemporaryDirectory("monilite-update-transaction-tests")
        let installedParent = root.appendingPathComponent("installed", isDirectory: true)
        let stagedParent = root.appendingPathComponent("staged", isDirectory: true)
        try fm.createDirectory(at: installedParent, withIntermediateDirectories: true)
        try fm.createDirectory(at: stagedParent, withIntermediateDirectories: true)
        
        let installed = installedParent.appendingPathComponent("MoniLite.app", isDirectory: true)
        let staged = stagedParent.appendingPathComponent("MoniLite.app", isDirectory: true)
        try fm.createDirectory(at: installed, withIntermediateDirectories: false)
        try fm.createDirectory(at: staged, withIntermediateDirectories: false)
        try Data("installed".utf8).write(to: installed.appendingPathComponent("marker"))
        try Data("staged".utf8).write(to: staged.appendingPathComponent("marker"))
        return UpdateTransactionFixture(root: root, installed: installed, staged: staged)
    }
    
    private func marker(in app: URL) throws -> String {
        let data = try Data(contentsOf: app.appendingPathComponent("marker"))
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }
}

final class ReleaseProofTests: XCTestCase {
    func testEphemeralCryptoKitSignatureAuthenticatesAndVerifiesArchive() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let archive = Data("temporary signed release archive".utf8)
        let proof = try self.makeProof(tag: "v1.2.3", archive: archive, privateKey: privateKey)
        let payload = Self.canonicalPayload(tag: proof.tag, size: proof.size, sha256: proof.sha256)
        XCTAssertTrue(privateKey.publicKey.isValidSignature(proof.signature, for: payload))
        
        let version = try XCTUnwrap(SemanticVersion("1.2.3"))
        try proof.authenticate(using: privateKey.publicKey.rawRepresentation, version: version)
        
        let root = try makeTemporaryDirectory("monilite-release-proof-tests")
        defer { try? FileManager.default.removeItem(at: root) }
        let archiveURL = root.appendingPathComponent("MoniLite.zip", isDirectory: false)
        try archive.write(to: archiveURL)
        try proof.verifyArchive(archiveURL)
    }
    
    func testAuthenticateRejectsTamperedTagSizeDigestKeyAndSignature() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let archive = Data("temporary signed release archive".utf8)
        let proof = try self.makeProof(tag: "v1.2.3", archive: archive, privateKey: privateKey)
        let publicKey = privateKey.publicKey.rawRepresentation
        let version = try XCTUnwrap(SemanticVersion("1.2.3"))
        
        let root = try makeTemporaryDirectory("monilite-release-proof-mutation-tests")
        defer { try? FileManager.default.removeItem(at: root) }
        let archiveURL = root.appendingPathComponent("MoniLite.zip", isDirectory: false)
        try archive.write(to: archiveURL)
        
        let changedTag = ReleaseProof(
            tag: "v1.2.4",
            size: proof.size,
            sha256: proof.sha256,
            signature: proof.signature
        )
        let changedTagVersion = try XCTUnwrap(SemanticVersion("1.2.4"))
        assertThrowsUpdateFailure(
            .untrustedRelease,
            try changedTag.authenticate(using: publicKey, version: version)
        )
        assertThrowsUpdateFailure(
            .untrustedRelease,
            try changedTag.authenticate(using: publicKey, version: changedTagVersion)
        )
        
        let changedSize = ReleaseProof(
            tag: proof.tag,
            size: proof.size + 1,
            sha256: proof.sha256,
            signature: proof.signature
        )
        assertThrowsUpdateFailure(
            .untrustedRelease,
            try changedSize.authenticate(using: publicKey, version: version)
        )
        assertThrowsUpdateFailure(.sizeMismatch, try changedSize.verifyArchive(archiveURL))
        
        let changedDigest = ReleaseProof(
            tag: proof.tag,
            size: proof.size,
            sha256: Self.flipFirstHexCharacter(proof.sha256),
            signature: proof.signature
        )
        assertThrowsUpdateFailure(
            .untrustedRelease,
            try changedDigest.authenticate(using: publicKey, version: version)
        )
        assertThrowsUpdateFailure(.hashMismatch, try changedDigest.verifyArchive(archiveURL))
        
        let otherPrivateKey = Curve25519.Signing.PrivateKey()
        assertThrowsUpdateFailure(
            .untrustedRelease,
            try proof.authenticate(
                using: otherPrivateKey.publicKey.rawRepresentation,
                version: version
            )
        )
        
        XCTAssertEqual(proof.signature.count, 64)
        var signatureBytes = Array(proof.signature)
        signatureBytes[0] ^= 0x01
        let changedSignature = ReleaseProof(
            tag: proof.tag,
            size: proof.size,
            sha256: proof.sha256,
            signature: Data(signatureBytes)
        )
        assertThrowsUpdateFailure(
            .untrustedRelease,
            try changedSignature.authenticate(using: publicKey, version: version)
        )
    }
    
    func testVerifyArchiveRejectsChangedArchiveBytesAndLength() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let archive = Data("temporary signed release archive".utf8)
        let proof = try self.makeProof(tag: "v1.2.3", archive: archive, privateKey: privateKey)
        
        let root = try makeTemporaryDirectory("monilite-release-archive-tests")
        defer { try? FileManager.default.removeItem(at: root) }
        let archiveURL = root.appendingPathComponent("MoniLite.zip", isDirectory: false)
        
        try archive.write(to: archiveURL)
        try proof.verifyArchive(archiveURL)
        
        var changedBytes = archive
        changedBytes[changedBytes.startIndex] ^= 0xFF
        try changedBytes.write(to: archiveURL)
        assertThrowsUpdateFailure(.hashMismatch, try proof.verifyArchive(archiveURL))
        
        var changedLength = changedBytes
        changedLength.append(0x00)
        let extendedURL = root.appendingPathComponent("MoniLite-extended.zip", isDirectory: false)
        try changedLength.write(to: extendedURL)
        assertThrowsUpdateFailure(.sizeMismatch, try proof.verifyArchive(extendedURL))
    }
    
    private func makeProof(
        tag: String,
        archive: Data,
        privateKey: Curve25519.Signing.PrivateKey
    ) throws -> ReleaseProof {
        let sha256 = SHA256Hasher.hexDigest(of: archive)
        let size = Int64(archive.count)
        let payload = Self.canonicalPayload(tag: tag, size: size, sha256: sha256)
        let signature = try privateKey.signature(for: payload)
        return ReleaseProof(tag: tag, size: size, sha256: sha256, signature: signature)
    }
    
    private static func canonicalPayload(tag: String, size: Int64, sha256: String) -> Data {
        Data("monilite-update-v1\ncom.dpcau.monilite\n\(tag)\n\(size)\n\(sha256)\n".utf8)
    }
    
    private static func flipFirstHexCharacter(_ value: String) -> String {
        var characters = Array(value)
        guard !characters.isEmpty else { return value }
        characters[0] = characters[0] == "0" ? "1" : "0"
        return String(characters)
    }
}

private struct UpdateTransactionFixture {
    let root: URL
    let installed: URL
    let staged: URL
}

private enum TransactionPathSide {
    case installed
    case staged
}

private enum TransactionPathReplacement {
    case regularFile
    case symbolicLink
}

private func makeTemporaryDirectory(_ prefix: String) throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    return directory
}

private func assertThrowsUpdateFailure<T>(
    _ expected: UpdateFailure,
    _ expression: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    XCTAssertThrowsError(try expression(), message(), file: file, line: line) { error in
        XCTAssertEqual(error as? UpdateFailure, expected, message(), file: file, line: line)
    }
}
