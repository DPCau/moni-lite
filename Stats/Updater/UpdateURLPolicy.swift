//
//  UpdateURLPolicy.swift
//  Stats
//
//  HTTPS and host allow-list policy for update requests and redirects.
//

import Foundation

enum UpdateURLValidationError: Error, Equatable {
    case invalidURL
    case insecureScheme
    case disallowedHost(String)
    case invalidPort
    case credentialsNotAllowed
}

struct UpdateURLPolicy {
    static let allowedHosts: Set<String> = [
        "api.github.com",
        "github.com",
        "release-assets.githubusercontent.com",
        "objects.githubusercontent.com"
    ]
    
    static let releaseCDNHosts: Set<String> = [
        "release-assets.githubusercontent.com",
        "objects.githubusercontent.com"
    ]
    
    static let releaseAssetNames: Set<String> = [
        "MoniLite.zip",
        "SHA256SUMS",
        "MoniLite.zip.sig"
    ]
    
    static let releasesListPath = "/repos/DPCau/moni-lite/releases"
    static let repositoryPath = "/DPCau/moni-lite"
    
    static func validate(_ url: URL) throws {
        let components = try self.components(for: url)
        let host = try self.transportHost(for: components)
        guard self.allowedHosts.contains(host) else {
            throw UpdateURLValidationError.disallowedHost(host)
        }
    }
    
    static func validated(_ url: URL) throws -> URL {
        try self.validate(url)
        return url
    }
    
    static func validateReleasesList(_ url: URL) throws {
        let components = try self.components(for: url)
        let host = try self.transportHost(for: components)
        guard host == "api.github.com" else {
            throw UpdateURLValidationError.disallowedHost(host)
        }
        guard components.fragment == nil,
              components.percentEncodedPath == self.releasesListPath else {
            throw UpdateURLValidationError.invalidURL
        }
    }
    
    static func validateAsset(_ url: URL, tag: String, name: String) throws {
        let asset = try self.releaseAsset(from: url)
        guard asset.tag == tag, asset.name == name else {
            throw UpdateURLValidationError.invalidURL
        }
    }
    
    static func validateCDN(_ url: URL) throws {
        let components = try self.components(for: url)
        let host = try self.transportHost(for: components)
        guard self.releaseCDNHosts.contains(host) else {
            throw UpdateURLValidationError.disallowedHost(host)
        }
        guard components.fragment == nil else {
            throw UpdateURLValidationError.invalidURL
        }
        let segments = try self.decodedPathSegments(components.percentEncodedPath)
        guard !segments.isEmpty else {
            throw UpdateURLValidationError.invalidURL
        }
    }
    
    static func releaseAsset(from url: URL) throws -> (tag: String, name: String) {
        let components = try self.components(for: url)
        let host = try self.transportHost(for: components)
        guard host == "github.com" else {
            throw UpdateURLValidationError.disallowedHost(host)
        }
        guard components.query == nil, components.fragment == nil else {
            throw UpdateURLValidationError.invalidURL
        }
        let segments = try self.decodedPathSegments(components.percentEncodedPath)
        guard segments.count == 6,
              "/" + segments[0] + "/" + segments[1] == self.repositoryPath,
              segments[2] == "releases",
              segments[3] == "download",
              !segments[4].isEmpty,
              self.releaseAssetNames.contains(segments[5]) else {
            throw UpdateURLValidationError.invalidURL
        }
        return (tag: segments[4], name: segments[5])
    }
    
    private static func components(for url: URL) throws -> URLComponents {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw UpdateURLValidationError.invalidURL
        }
        return components
    }
    
    private static func transportHost(for components: URLComponents) throws -> String {
        guard components.scheme?.lowercased() == "https" else {
            throw UpdateURLValidationError.insecureScheme
        }
        guard components.user == nil, components.password == nil else {
            throw UpdateURLValidationError.credentialsNotAllowed
        }
        guard components.port == nil || components.port == 443 else {
            throw UpdateURLValidationError.invalidPort
        }
        guard let rawHost = components.host, !rawHost.isEmpty else {
            throw UpdateURLValidationError.invalidURL
        }
        return rawHost.lowercased()
    }
    
    private static func decodedPathSegments(_ encodedPath: String) throws -> [String] {
        guard encodedPath.hasPrefix("/") else {
            throw UpdateURLValidationError.invalidURL
        }
        let rawSegments = encodedPath.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        var segments: [String] = []
        for rawSegment in rawSegments {
            let raw = String(rawSegment)
            guard !raw.isEmpty,
                  let decoded = raw.removingPercentEncoding,
                  !decoded.isEmpty,
                  decoded != ".",
                  decoded != "..",
                  !decoded.contains("/"),
                  !decoded.contains("\\") else {
                throw UpdateURLValidationError.invalidURL
            }
            segments.append(decoded)
        }
        return segments
    }
}
