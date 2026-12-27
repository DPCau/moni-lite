//
//  CombinedLayout.swift
//  Kit
//
//  Pure layout math for the combined modules menu bar item.
//  This file intentionally depends only on Foundation and CoreGraphics so the
//  width policy and hit mapping can be unit tested without an AppKit window.
//

import Foundation
import CoreGraphics

public enum CombinedMinimumWidthMode: String, CaseIterable {
    case automatic
    case compact
    case comfortable
    case spacious
    case wide
    case custom
}

public enum CombinedMinimumWidth {
    public static let modeKey = "CombinedModules_minimumWidth"
    public static let customWidthKey = "CombinedModules_customWidth"
    public static let defaultMode: CombinedMinimumWidthMode = .automatic
    public static let defaultCustomWidth = 64
    public static let customRange: ClosedRange<Int> = 32...160
    
    /// Preset minimum widths in points. `0` means "keep the natural width".
    public static let presets: [CombinedMinimumWidthMode: Int] = [
        .automatic: 0,
        .compact: 48,
        .comfortable: 64,
        .spacious: 80,
        .wide: 96
    ]
    
    public static func mode(for rawValue: String) -> CombinedMinimumWidthMode {
        CombinedMinimumWidthMode(rawValue: rawValue) ?? self.defaultMode
    }
    
    public static func clampCustomWidth(_ value: Int) -> Int {
        return min(max(value, self.customRange.lowerBound), self.customRange.upperBound)
    }
    
    /// Parses a persisted custom value. Malformed input falls back to the
    /// default custom width and any numeric value is clamped to `customRange`.
    public static func parseCustomWidth(_ rawValue: String) -> Int {
        guard let value = Int(rawValue.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return self.defaultCustomWidth
        }
        return self.clampCustomWidth(value)
    }
    
    /// Resolves the configured minimum width in points.
    /// Unknown modes fall back to Automatic (`0`) so older settings stay compatible.
    public static func width(mode rawMode: String, customWidth: Int) -> CGFloat {
        let resolved = self.mode(for: rawMode)
        switch resolved {
        case .custom:
            return CGFloat(self.clampCustomWidth(customWidth))
        default:
            return CGFloat(self.presets[resolved] ?? 0)
        }
    }
    
    public static func width(mode: CombinedMinimumWidthMode, customWidth: Int) -> CGFloat {
        return self.width(mode: mode.rawValue, customWidth: customWidth)
    }
}

public struct CombinedModuleLayout: Equatable {
    /// Full column, including any minimum-width padding around the module view.
    public let columnFrame: CGRect
    /// Actual module view frame. Its width is always the natural width.
    public let contentFrame: CGRect
    
    public init(columnFrame: CGRect, contentFrame: CGRect) {
        self.columnFrame = columnFrame
        self.contentFrame = contentFrame
    }
}

public struct CombinedModulesLayout: Equatable {
    public static let separatorWidth: CGFloat = 1
    public static let separatorInset: CGFloat = 3
    public static let separatorVerticalInset: CGFloat = 3
    
    public let modules: [CombinedModuleLayout]
    public let separators: [CGRect]
    public let totalWidth: CGFloat
    public let height: CGFloat
    
    public init(modules: [CombinedModuleLayout], separators: [CGRect], totalWidth: CGFloat, height: CGFloat) {
        self.modules = modules
        self.separators = separators
        self.totalWidth = totalWidth
        self.height = height
    }
    
    /// Maps a point in the combined view to the module column that receives the click.
    /// Mirrors the original behavior: the last column whose leading edge is at or
    /// before `x`, falling back to the first column for points left of all columns.
    public func moduleIndex(atX x: CGFloat) -> Int? {
        guard !self.modules.isEmpty else { return nil }
        if let index = self.modules.lastIndex(where: { $0.columnFrame.minX <= x }) {
            return index
        }
        return 0
    }
}

public enum CombinedLayout {
    /// Computes the combined menu bar layout.
    ///
    /// Each module column is `max(naturalWidth, minimumWidth)`; the module view
    /// keeps its natural width and is centered inside its column so wider
    /// minimums do not compress content or leave all padding on one side.
    public static func layout(
        naturalWidths: [CGFloat],
        minimumWidth: CGFloat,
        spacing: CGFloat,
        separator: Bool,
        height: CGFloat
    ) -> CombinedModulesLayout {
        let safeHeight = max(0, height)
        let safeSpacing = max(0, spacing)
        let safeMinimum = max(0, minimumWidth)
        var cursor: CGFloat = 0
        var modules: [CombinedModuleLayout] = []
        var separators: [CGRect] = []
        
        for (index, natural) in naturalWidths.enumerated() {
            let naturalWidth = max(0, natural)
            if index != 0 {
                cursor += safeSpacing
                if separator {
                    separators.append(CGRect(
                        x: cursor,
                        y: CombinedModulesLayout.separatorVerticalInset,
                        width: CombinedModulesLayout.separatorWidth,
                        height: max(0, safeHeight - CombinedModulesLayout.separatorVerticalInset * 2)
                    ))
                    cursor += CombinedModulesLayout.separatorInset + safeSpacing
                }
            }
            
            let columnWidth = max(naturalWidth, safeMinimum)
            let columnFrame = CGRect(x: cursor, y: 0, width: columnWidth, height: safeHeight)
            let contentFrame = CGRect(
                x: cursor + (columnWidth - naturalWidth) / 2,
                y: 0,
                width: naturalWidth,
                height: safeHeight
            )
            modules.append(CombinedModuleLayout(columnFrame: columnFrame, contentFrame: contentFrame))
            cursor += columnWidth
        }
        
        return CombinedModulesLayout(
            modules: modules,
            separators: separators,
            totalWidth: cursor,
            height: safeHeight
        )
    }
}
