//
//  SemanticVersion.swift
//  Stats
//
//  SemVer 2.0 parsing and precedence for Moni Lite updates.
//

import Foundation

struct SemanticVersion: Hashable, Comparable, CustomStringConvertible {
    enum PrereleaseIdentifier: Hashable, Comparable, CustomStringConvertible {
        case numeric(Int)
        case alphanumeric(String)
        
        var description: String {
            switch self {
            case .numeric(let value):
                return String(value)
            case .alphanumeric(let value):
                return value
            }
        }
        
        static func < (lhs: PrereleaseIdentifier, rhs: PrereleaseIdentifier) -> Bool {
            switch (lhs, rhs) {
            case (.numeric(let left), .numeric(let right)):
                return left < right
            case (.numeric, .alphanumeric):
                return true
            case (.alphanumeric, .numeric):
                return false
            case (.alphanumeric(let left), .alphanumeric(let right)):
                return left < right
            }
        }
    }
    
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: [PrereleaseIdentifier]
    let buildMetadata: [String]
    
    init?(major: Int, minor: Int, patch: Int, prerelease: [PrereleaseIdentifier] = [], buildMetadata: [String] = []) {
        guard major >= 0, minor >= 0, patch >= 0 else { return nil }
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
        self.buildMetadata = buildMetadata
    }
    
    init?(_ raw: String) {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value.hasPrefix("v") || value.hasPrefix("V") {
            value.removeFirst()
        }
        guard !value.isEmpty else { return nil }
        
        let buildParts = value.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        guard buildParts.count <= 2 else { return nil }
        let versionAndPrerelease = String(buildParts[0])
        
        var buildIdentifiers: [String] = []
        if buildParts.count == 2 {
            let rawBuild = String(buildParts[1])
            guard !rawBuild.isEmpty else { return nil }
            buildIdentifiers = rawBuild.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard buildIdentifiers.allSatisfy({ Self.isValidBuildIdentifier($0) }) else { return nil }
        }
        
        let prereleaseParts = versionAndPrerelease.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard prereleaseParts.count <= 2 else { return nil }
        let coreParts = String(prereleaseParts[0]).split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard coreParts.count == 3,
              let major = Self.parseCoreNumber(coreParts[0]),
              let minor = Self.parseCoreNumber(coreParts[1]),
              let patch = Self.parseCoreNumber(coreParts[2]) else {
            return nil
        }
        
        var prereleaseIdentifiers: [PrereleaseIdentifier] = []
        if prereleaseParts.count == 2 {
            let rawPrerelease = String(prereleaseParts[1])
            guard !rawPrerelease.isEmpty else { return nil }
            let identifiers = rawPrerelease.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard !identifiers.isEmpty else { return nil }
            for identifier in identifiers {
                guard Self.isValidPrereleaseIdentifier(identifier) else { return nil }
                if identifier.unicodeScalars.allSatisfy(Self.isASCIIDigit) {
                    guard !(identifier.count > 1 && identifier.hasPrefix("0")), let number = Int(identifier) else {
                        return nil
                    }
                    prereleaseIdentifiers.append(.numeric(number))
                } else {
                    prereleaseIdentifiers.append(.alphanumeric(identifier))
                }
            }
        }
        
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prereleaseIdentifiers
        self.buildMetadata = buildIdentifiers
    }
    
    var isPrerelease: Bool {
        !self.prerelease.isEmpty
    }
    
    var description: String {
        var value = "\(self.major).\(self.minor).\(self.patch)"
        if !self.prerelease.isEmpty {
            value += "-" + self.prerelease.map(\.description).joined(separator: ".")
        }
        if !self.buildMetadata.isEmpty {
            value += "+" + self.buildMetadata.joined(separator: ".")
        }
        return value
    }
    
    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        
        if lhs.prerelease.isEmpty || rhs.prerelease.isEmpty {
            return !lhs.prerelease.isEmpty && rhs.prerelease.isEmpty
        }
        
        let sharedCount = min(lhs.prerelease.count, rhs.prerelease.count)
        for index in 0..<sharedCount {
            let left = lhs.prerelease[index]
            let right = rhs.prerelease[index]
            if left != right {
                return left < right
            }
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
    
    static func == (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        lhs.major == rhs.major &&
            lhs.minor == rhs.minor &&
            lhs.patch == rhs.patch &&
            lhs.prerelease == rhs.prerelease
    }
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(self.major)
        hasher.combine(self.minor)
        hasher.combine(self.patch)
        hasher.combine(self.prerelease)
    }
    
    private static func parseCoreNumber(_ value: String) -> Int? {
        guard !value.isEmpty, value.unicodeScalars.allSatisfy(Self.isASCIIDigit) else { return nil }
        guard value == "0" || !value.hasPrefix("0") else { return nil }
        return Int(value)
    }
    
    private static func isASCIIDigit(_ scalar: Unicode.Scalar) -> Bool {
        (48...57).contains(scalar.value)
    }
    
    private static func isASCIINumericOrHyphen(_ scalar: Unicode.Scalar) -> Bool {
        (48...57).contains(scalar.value) || scalar.value == 45
    }
    
    private static func isValidPrereleaseIdentifier(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            Self.isASCIINumericOrHyphen(scalar) || (65...90).contains(scalar.value) || (97...122).contains(scalar.value)
        }
    }
    
    private static func isValidBuildIdentifier(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            Self.isASCIINumericOrHyphen(scalar) || (65...90).contains(scalar.value) || (97...122).contains(scalar.value)
        }
    }
}
