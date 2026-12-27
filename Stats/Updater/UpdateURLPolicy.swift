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

    static func validate(_ url: URL) throws {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw UpdateURLValidationError.invalidURL
        }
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
        let host = rawHost.lowercased()
        guard self.allowedHosts.contains(host) else {
            throw UpdateURLValidationError.disallowedHost(host)
        }
    }

    static func validated(_ url: URL) throws -> URL {
        try self.validate(url)
        return url
    }
}
