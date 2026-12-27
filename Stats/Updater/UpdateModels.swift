//
//  UpdateModels.swift
//  Stats
//
//  GitHub Releases models, SemVer selection, and SHA256SUMS parsing.
//

import Foundation

struct GitHubReleaseAsset: Decodable, Equatable {
    let name: String
    let size: Int64
    let browserDownloadURL: String
    
    enum CodingKeys: String, CodingKey {
        case name
        case size
        case browserDownloadURL = "browser_download_url"
    }
}

struct GitHubRelease: Decodable, Equatable {
    let tagName: String
    let name: String?
    let body: String?
    let draft: Bool
    let prerelease: Bool
    let publishedAt: String?
    let createdAt: String?
    let assets: [GitHubReleaseAsset]
    
    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case draft
        case prerelease
        case publishedAt = "published_at"
        case createdAt = "created_at"
        case assets
    }
}

struct UpdateAsset: Equatable {
    let name: String
    let size: Int64
    let downloadURLString: String
}

struct UpdateRelease: Equatable {
    let version: SemanticVersion
    let tagName: String
    let title: String
    let publishedDate: Date?
    let releaseNotes: String
    let zipAsset: UpdateAsset
    let checksumAsset: UpdateAsset?
    let signatureAsset: UpdateAsset?
    let isPreview: Bool
    
    var assetSize: Int64 {
        self.zipAsset.size
    }
}

enum UpdateReleaseSelector {
    static func candidates(from releases: [GitHubRelease], currentVersion: SemanticVersion, includesPreviews: Bool = false) -> [UpdateRelease] {
        let allowsPrereleases = includesPreviews || currentVersion.isPrerelease
        var candidates: [UpdateRelease] = []
        
        for release in releases where !release.draft {
            guard let version = SemanticVersion(release.tagName), release.tagName == "v\(version)" else { continue }
            if !allowsPrereleases && (release.prerelease || version.isPrerelease) {
                continue
            }
            
            let zipAssets = release.assets.filter { $0.name == "MoniLite.zip" }
            guard zipAssets.count == 1, let zipAsset = zipAssets.first else { continue }
            let checksumAssets = release.assets.filter { $0.name == "SHA256SUMS" }
            let signatures = release.assets.filter { $0.name == "MoniLite.zip.sig" }
            guard checksumAssets.count <= 1, signatures.count <= 1 else { continue }
            
            let candidate = UpdateRelease(
                version: version,
                tagName: release.tagName,
                title: release.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    ? (release.name ?? release.tagName)
                    : release.tagName,
                publishedDate: Self.parseDate(release.publishedAt) ?? Self.parseDate(release.createdAt),
                releaseNotes: release.body ?? "",
                zipAsset: UpdateAsset(
                    name: zipAsset.name,
                    size: zipAsset.size,
                    downloadURLString: zipAsset.browserDownloadURL
                ),
                checksumAsset: checksumAssets.first.map {
                    UpdateAsset(name: $0.name, size: $0.size, downloadURLString: $0.browserDownloadURL)
                },
                signatureAsset: signatures.first.map {
                    UpdateAsset(name: $0.name, size: $0.size, downloadURLString: $0.browserDownloadURL)
                },
                isPreview: release.prerelease || version.isPrerelease
            )
            candidates.append(candidate)
        }
        
        return candidates.sorted { lhs, rhs in
            if lhs.version != rhs.version {
                return lhs.version > rhs.version
            }
            if lhs.publishedDate != rhs.publishedDate {
                return (lhs.publishedDate ?? .distantPast) > (rhs.publishedDate ?? .distantPast)
            }
            return lhs.tagName > rhs.tagName
        }
    }
    
    static func latestUpdate(from releases: [GitHubRelease], currentVersion: SemanticVersion, includesPreviews: Bool = false) -> UpdateRelease? {
        self.candidates(from: releases, currentVersion: currentVersion, includesPreviews: includesPreviews)
            .first { $0.version > currentVersion }
    }
    
    private static func parseDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: raw) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
    }
}

enum ChecksumManifestError: Error, Equatable {
    case invalidUTF8
    case missingEntry(String)
    case conflictingEntry(String)
}

struct ChecksumManifest {
    let entries: [String: String]
    
    init(data: Data) throws {
        guard let text = String(data: data, encoding: .utf8) else {
            throw ChecksumManifestError.invalidUTF8
        }
        try self.init(text: text)
    }
    
    init(text: String) throws {
        var parsed: [String: String] = [:]
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            guard let separator = line.firstIndex(where: \.isWhitespace) else { continue }
            let digest = String(line[..<separator])
            guard digest.count == 64, digest.allSatisfy(\.isHexDigit) else { continue }
            var filename = line[separator...].trimmingCharacters(in: .whitespacesAndNewlines)
            if filename.hasPrefix("*") {
                filename.removeFirst()
            }
            if filename.hasPrefix("./") {
                filename.removeFirst(2)
            }
            guard !filename.isEmpty else { continue }
            let normalized = digest.lowercased()
            if let existing = parsed[filename], existing != normalized {
                throw ChecksumManifestError.conflictingEntry(filename)
            }
            parsed[filename] = normalized
        }
        self.entries = parsed
    }
    
    func sha256(for filename: String) throws -> String {
        guard let value = self.entries[filename] else {
            throw ChecksumManifestError.missingEntry(filename)
        }
        return value
    }
}
