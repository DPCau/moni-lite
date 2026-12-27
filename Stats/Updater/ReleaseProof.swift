//
//  ReleaseProof.swift
//  Moni Lite
//

import CryptoKit
import Foundation

// The publisher signs a canonical representation of the exact release, not metadata
// chosen by the network. Keep this format in sync with Kit/scripts/sign-update.swift.
struct ReleaseProof: Codable, Equatable {
    let tag: String
    let size: Int64
    let sha256: String
    let signature: Data
    
    static var pinnedKey: Data? {
        guard let key = Bundle.main.object(forInfoDictionaryKey: "MoniLiteUpdatePublicKey") as? String else { return nil }
        return Data(base64Encoded: key)
    }
    
    func authenticate(using keyData: Data?, version: SemanticVersion) throws {
        let payload = Data("monilite-update-v1\ncom.dpcau.monilite\n\(self.tag)\n\(self.size)\n\(self.sha256)\n".utf8)
        guard self.tag == "v\(version)", self.size > 0, self.sha256.utf8.count == 64,
              self.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let keyData, let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              key.isValidSignature(self.signature, for: payload) else {
            throw UpdateFailure.untrustedRelease
        }
    }
    
    func verifyArchive(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, values.fileSize == Int(exactly: self.size) else {
            throw UpdateFailure.sizeMismatch
        }
        guard try SHA256Hasher.hexDigest(ofFileAt: url) == self.sha256 else {
            throw UpdateFailure.hashMismatch
        }
    }
}
