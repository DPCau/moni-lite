//
//  ZipArchiveInspector.swift
//  Stats
//
//  Validates ZIP central-directory paths, types, symlinks, and bounds before extraction.
//

import Foundation

enum ZipSafetyError: Error, Equatable {
    case emptyArchive
    case truncatedArchive
    case unsupportedZIP64
    case corruptArchive
    case tooManyEntries
    case unsupportedCompression
    case encryptedEntry
    case unsafeEntryPath(String)
    case specialFileEntry(String)
    case symlinkTargetEscapes(String)
    case duplicateEntry(String)
    case expandedSizeTooLarge
}

struct ZipArchiveReport: Equatable {
    let entryCount: Int
    let topLevelEntries: Set<String>
    let symlinkCount: Int
}

struct ZipArchiveInspector {
    static let maximumEntries = 100_000
    static let maximumCentralDirectoryBytes = 64 * 1024 * 1024
    static let maximumExpandedBytes: UInt64 = 2 * 1024 * 1024 * 1024
    
    struct Entry {
        let path: String
        let components: [String]
        let flags: UInt16
        let method: UInt16
        let compressedSize: UInt64
        let uncompressedSize: UInt64
        let externalAttributes: UInt32
        let localHeaderOffset: UInt64
        let rawName: Data
    }
    
    static func inspect(fileURL: URL) throws -> ZipArchiveReport {
        let values = try fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw ZipSafetyError.corruptArchive
        }
        let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        return try self.inspect(data: data)
    }
    
    static func inspect(data: Data) throws -> ZipArchiveReport {
        guard !data.isEmpty else { throw ZipSafetyError.emptyArchive }
        guard let eocdOffset = self.findEndOfCentralDirectory(in: data) else {
            throw ZipSafetyError.truncatedArchive
        }
        guard let diskNumber = self.uint16(data, eocdOffset + 4),
              let centralDisk = self.uint16(data, eocdOffset + 6),
              let entryCount = self.uint16(data, eocdOffset + 8),
              let totalEntries = self.uint16(data, eocdOffset + 10),
              let centralSize = self.uint32(data, eocdOffset + 12),
              let centralOffset = self.uint32(data, eocdOffset + 16) else {
            throw ZipSafetyError.truncatedArchive
        }
        guard diskNumber == 0, centralDisk == 0, entryCount == totalEntries else {
            throw ZipSafetyError.corruptArchive
        }
        guard totalEntries != 0xFFFF, centralSize != 0xFFFFFFFF, centralOffset != 0xFFFFFFFF else {
            throw ZipSafetyError.unsupportedZIP64
        }
        guard totalEntries > 0, totalEntries <= self.maximumEntries else {
            if totalEntries == 0 { throw ZipSafetyError.emptyArchive }
            throw ZipSafetyError.tooManyEntries
        }
        guard centralSize <= UInt32(self.maximumCentralDirectoryBytes),
              UInt64(centralOffset) + UInt64(centralSize) <= UInt64(eocdOffset) else {
            throw ZipSafetyError.corruptArchive
        }
        
        var cursor = Int(centralOffset)
        let centralEnd = cursor + Int(centralSize)
        var topLevelEntries: Set<String> = []
        var seenPaths: Set<String> = []
        var symlinkPaths: Set<String> = []
        var entries: [Entry] = []
        var symlinkCount = 0
        var totalExpanded: UInt64 = 0
        
        for _ in 0..<Int(totalEntries) {
            guard cursor + 46 <= centralEnd,
                  self.uint32(data, cursor) == 0x02014B50,
                  let flags = self.uint16(data, cursor + 8),
                  let method = self.uint16(data, cursor + 10),
                  let compressedSize = self.uint32(data, cursor + 20),
                  let uncompressedSize = self.uint32(data, cursor + 24),
                  let nameLength = self.uint16(data, cursor + 28),
                  let extraLength = self.uint16(data, cursor + 30),
                  let commentLength = self.uint16(data, cursor + 32),
                  let diskStart = self.uint16(data, cursor + 34),
                  let externalAttributes = self.uint32(data, cursor + 38),
                  let localHeaderOffset = self.uint32(data, cursor + 42) else {
                throw ZipSafetyError.truncatedArchive
            }
            let recordLength = 46 + Int(nameLength) + Int(extraLength) + Int(commentLength)
            guard cursor + recordLength <= centralEnd else {
                throw ZipSafetyError.truncatedArchive
            }
            guard flags & 0x0001 == 0, flags & 0x0040 == 0 else {
                throw ZipSafetyError.encryptedEntry
            }
            guard method == 0 || method == 8 else {
                throw ZipSafetyError.unsupportedCompression
            }
            guard diskStart == 0 else {
                throw ZipSafetyError.corruptArchive
            }
            guard compressedSize != 0xFFFFFFFF, uncompressedSize != 0xFFFFFFFF, localHeaderOffset != 0xFFFFFFFF else {
                throw ZipSafetyError.unsupportedZIP64
            }
            
            let nameStart = cursor + 46
            let rawName = self.subdata(data, range: nameStart..<(nameStart + Int(nameLength)))
            guard let path = String(data: rawName, encoding: .utf8) else {
                throw ZipSafetyError.corruptArchive
            }
            let components = try self.validateEntryPath(path)
            let mode = UInt16((externalAttributes >> 16) & 0xFFFF)
            let fileType = mode & 0xF000
            let isSymlink = fileType == 0xA000
            if fileType != 0 && fileType != 0x4000 && fileType != 0x8000 && !isSymlink {
                throw ZipSafetyError.specialFileEntry(path)
            }
            if isSymlink {
                symlinkCount += 1
            }
            
            let expanded = UInt64(uncompressedSize)
            guard expanded <= self.maximumExpandedBytes - totalExpanded else {
                throw ZipSafetyError.expandedSizeTooLarge
            }
            totalExpanded += expanded
            
            let normalized = self.normalizedPathKey(components)
            guard !seenPaths.contains(normalized) else {
                throw ZipSafetyError.duplicateEntry(path)
            }
            seenPaths.insert(normalized)
            if isSymlink {
                symlinkPaths.insert(normalized)
            }
            topLevelEntries.insert(components[0])
            
            let entry = Entry(
                path: path,
                components: components,
                flags: flags,
                method: method,
                compressedSize: UInt64(compressedSize),
                uncompressedSize: UInt64(uncompressedSize),
                externalAttributes: externalAttributes,
                localHeaderOffset: UInt64(localHeaderOffset),
                rawName: rawName
            )
            try self.validateLocalHeader(
                data: data,
                entry: entry,
                centralOffset: UInt64(centralOffset)
            )
            if isSymlink {
                guard method == 0 else {
                    throw ZipSafetyError.symlinkTargetEscapes(path)
                }
                try self.validateStoredSymlink(
                    data: data,
                    entry: entry,
                    centralOffset: UInt64(centralOffset)
                )
            }
            entries.append(entry)
            
            cursor += recordLength
        }
        guard cursor == centralEnd else {
            throw ZipSafetyError.corruptArchive
        }
        try self.validateNoSymlinkParents(entries: entries, symlinkPaths: symlinkPaths)
        return ZipArchiveReport(
            entryCount: Int(totalEntries),
            topLevelEntries: topLevelEntries,
            symlinkCount: symlinkCount
        )
    }
    
    static func validateEntryPath(_ path: String) throws -> [String] {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.contains("\\"),
              !path.contains(":"),
              !path.unicodeScalars.contains(where: Self.isUnsafeControl) else {
            throw ZipSafetyError.unsafeEntryPath(path)
        }
        var parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if path.hasSuffix("/"), parts.last?.isEmpty == true {
            parts.removeLast()
        }
        guard !parts.isEmpty,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              parts[0] == "MoniLite.app" else {
            throw ZipSafetyError.unsafeEntryPath(path)
        }
        return parts
    }
    
    private static func validateNoSymlinkParents(entries: [Entry], symlinkPaths: Set<String>) throws {
        for entry in entries {
            var prefixParts: [String] = []
            for component in entry.components.dropLast() {
                prefixParts.append(component)
                if symlinkPaths.contains(self.normalizedPathKey(prefixParts)) {
                    throw ZipSafetyError.unsafeEntryPath(entry.path)
                }
            }
        }
    }
    
    private static func normalizedPathKey(_ components: [String]) -> String {
        components
            .map { $0.precomposedStringWithCanonicalMapping }
            .joined(separator: "/")
            .lowercased()
    }
    
    private static func subdata(_ data: Data, range: Range<Int>) -> Data {
        let start = data.startIndex + range.lowerBound
        let end = data.startIndex + range.upperBound
        return Data(data[start..<end])
    }
    
    private static func validateLocalHeader(data: Data, entry: Entry, centralOffset: UInt64) throws {
        guard data.count >= 30,
              entry.localHeaderOffset <= UInt64(data.count - 30),
              let offset = Int(exactly: entry.localHeaderOffset),
              self.uint32(data, offset) == 0x04034B50,
              let localFlags = self.uint16(data, offset + 6),
              let localMethod = self.uint16(data, offset + 8),
              let localNameLength = self.uint16(data, offset + 26),
              let localExtraLength = self.uint16(data, offset + 28) else {
            throw ZipSafetyError.corruptArchive
        }
        guard localMethod == entry.method else {
            throw ZipSafetyError.corruptArchive
        }
        guard localFlags & 0x0001 == 0, localFlags & 0x0040 == 0 else {
            throw ZipSafetyError.encryptedEntry
        }
        let nameStart = offset + 30
        let nameEnd = nameStart + Int(localNameLength)
        let dataStart = nameEnd + Int(localExtraLength)
        guard nameEnd <= data.count, dataStart <= data.count else {
            throw ZipSafetyError.corruptArchive
        }
        guard self.subdata(data, range: nameStart..<nameEnd) == entry.rawName else {
            throw ZipSafetyError.corruptArchive
        }
        guard entry.compressedSize <= UInt64(centralOffset),
              UInt64(dataStart) <= centralOffset,
              entry.compressedSize <= centralOffset - UInt64(dataStart) else {
            throw ZipSafetyError.corruptArchive
        }
    }
    
    private static func validateStoredSymlink(data: Data, entry: Entry, centralOffset: UInt64) throws {
        guard data.count >= 30,
              let offset = Int(exactly: entry.localHeaderOffset),
              offset <= data.count - 30,
              let localNameLength = self.uint16(data, offset + 26),
              let localExtraLength = self.uint16(data, offset + 28) else {
            throw ZipSafetyError.corruptArchive
        }
        let dataStart = offset + 30 + Int(localNameLength) + Int(localExtraLength)
        guard dataStart <= data.count,
              UInt64(dataStart) <= centralOffset,
              entry.compressedSize <= UInt64(data.count - dataStart),
              entry.compressedSize <= centralOffset - UInt64(dataStart),
              let compressedSize = Int(exactly: entry.compressedSize) else {
            throw ZipSafetyError.corruptArchive
        }
        let dataEnd = dataStart + compressedSize
        guard let target = String(data: self.subdata(data, range: dataStart..<dataEnd), encoding: .utf8) else {
            throw ZipSafetyError.symlinkTargetEscapes(entry.path)
        }
        try self.validateSymlinkTarget(
            target,
            entryPath: entry.path,
            linkComponents: entry.components
        )
    }
    
    private static func validateSymlinkTarget(
        _ target: String,
        entryPath: String,
        linkComponents: [String]
    ) throws {
        guard !target.isEmpty,
              !target.hasPrefix("/"),
              !target.contains("\\"),
              !target.contains(":"),
              !target.unicodeScalars.contains(where: Self.isUnsafeControl) else {
            throw ZipSafetyError.symlinkTargetEscapes(entryPath)
        }
        let targetParts = target.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !targetParts.isEmpty,
              targetParts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw ZipSafetyError.symlinkTargetEscapes(entryPath)
        }
        let resolved = Array(linkComponents.dropLast()) + targetParts
        let resolvedPath = self.normalizedPathKey(resolved)
        let linkPath = self.normalizedPathKey(linkComponents)
        guard resolved.first == "MoniLite.app", resolvedPath != linkPath else {
            throw ZipSafetyError.symlinkTargetEscapes(entryPath)
        }
    }
    
    private static func isUnsafeControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 0x20 || scalar.value == 0x7F
    }
    
    private static func findEndOfCentralDirectory(in data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        let lowest = max(0, data.count - 22 - 0xFFFF)
        var offset = data.count - 22
        while offset >= lowest {
            if self.uint32(data, offset) == 0x06054B50,
               let commentLength = self.uint16(data, offset + 20),
               offset + 22 + Int(commentLength) == data.count {
                return offset
            }
            offset -= 1
        }
        return nil
    }
    
    private static func uint16(_ data: Data, _ offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= data.count else { return nil }
        return UInt16(data[data.startIndex + offset]) |
            (UInt16(data[data.startIndex + offset + 1]) << 8)
    }
    
    private static func uint32(_ data: Data, _ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        return UInt32(data[data.startIndex + offset]) |
            (UInt32(data[data.startIndex + offset + 1]) << 8) |
            (UInt32(data[data.startIndex + offset + 2]) << 16) |
            (UInt32(data[data.startIndex + offset + 3]) << 24)
    }
}
