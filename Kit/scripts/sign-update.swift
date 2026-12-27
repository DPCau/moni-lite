#!/usr/bin/env swift
// Offline release signing. The signing key never goes to the checkout or CI.
import CryptoKit
import Foundation
import Security

enum SigningError: Error {
    case usage, invalidTag, invalidArchive, missingPublicKey, mismatchedKey, invalidSignature
    case keychain(OSStatus)
}

struct ReleaseSigner {
    private let account: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.dpcau.monilite.release-signing",
        kSecAttrAccount as String: "ed25519-v1",
        kSecAttrSynchronizable as String: false
    ]
    
    // Key generation is an explicit, local bootstrap step. Never silently rotate a lost key.
    private func privateKey(create: Bool) throws -> Curve25519.Signing.PrivateKey {
        var query = self.account
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            return try Curve25519.Signing.PrivateKey(rawRepresentation: data)
        }
        guard create, status == errSecItemNotFound else { throw SigningError.keychain(status) }
        let key = Curve25519.Signing.PrivateKey()
        var item = self.account
        item[kSecAttrLabel as String] = "Moni Lite release signing (Ed25519 v1)"
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecValueData as String] = key.rawRepresentation
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw SigningError.keychain(added) }
        return key
    }
    
    func run(_ arguments: [String]) throws {
        if arguments == ["init"] {
            print(try self.privateKey(create: true).publicKey.rawRepresentation.base64EncodedString())
            return
        }
        guard arguments.count == 3, ["sign", "verify"].contains(arguments[0]) else { throw SigningError.usage }
        let tag = arguments[1]
        guard tag.range(of: #"^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\z"#, options: .regularExpression) != nil else {
            throw SigningError.invalidTag
        }
        let info = URL(fileURLWithPath: "Stats/Supporting Files/Info.plist")
        let dictionary = try PropertyListSerialization.propertyList(from: Data(contentsOf: info), format: nil) as? [String: Any]
        guard let encoded = dictionary?["MoniLiteUpdatePublicKey"] as? String,
              let bytes = Data(base64Encoded: encoded) else { throw SigningError.missingPublicKey }
        let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: bytes)
        let archive = URL(fileURLWithPath: arguments[2])
        let signature = archive.appendingPathExtension("sig")
        let archiveData = try Data(contentsOf: archive, options: .mappedIfSafe)
        let digest = SHA256.hash(data: archiveData).map { String(format: "%02x", $0) }.joined()
        let checksum = archive.deletingLastPathComponent().appendingPathComponent("SHA256SUMS")
        let manifest = try String(contentsOf: checksum, encoding: .utf8)
        guard archive.lastPathComponent == "MoniLite.zip", !archiveData.isEmpty,
              manifest == "\(digest)  MoniLite.zip\n" else { throw SigningError.invalidArchive }
        let payload = Data("monilite-update-v1\ncom.dpcau.monilite\n\(tag)\n\(archiveData.count)\n\(digest)\n".utf8)
        if arguments[0] == "sign" {
            let key = try self.privateKey(create: false)
            guard key.publicKey.rawRepresentation == bytes else { throw SigningError.mismatchedKey }
            try key.signature(for: payload).write(to: signature, options: .withoutOverwriting)
        }
        guard publicKey.isValidSignature(try Data(contentsOf: signature), for: payload) else {
            throw SigningError.invalidSignature
        }
        print("Verified \(tag) • \(digest) • MoniLite.zip.sig")
    }
}

do {
    try ReleaseSigner().run(Array(CommandLine.arguments.dropFirst()))
} catch {
    fputs("sign-update failed (\(error)). Run from the repo root with init or (sign|verify) vX.Y.Z path/to/MoniLite.zip\n", stderr)
    exit(1)
}
