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
    case fit
    case width8 = "8"
    case width12 = "12"
    case width16 = "16"
    case width20 = "20"
    case width24 = "24"
    case width28 = "28"
    case width32 = "32"
    case width36 = "36"
    case width40 = "40"
    case width44 = "44"
    case compact
    case comfortable
    case spacious
    case wide
    case custom
}

public enum CombinedMinimumWidth {
    public static let modeKey = "CombinedModules_minimumWidth"
    public static let customWidthKey = "CombinedModules_customWidth"
    private static let moduleWidthKeyPrefix = "CombinedModules_width_"
    public static let defaultMode: CombinedMinimumWidthMode = .automatic
    public static let defaultCustomWidth = 64
    public static let customRange: ClosedRange<Int> = 1...320
    
    public static let outerPaddingKey = "CombinedModules_outerPadding"
    public static let outerPaddingRange = 0...32
    
    public static func outerPadding(_ value: Int) -> Int {
        min(max(value, self.outerPaddingRange.lowerBound), self.outerPaddingRange.upperBound)
    }
    
    /// Preset minimum widths in points. `0` means "keep the natural width".
    public static let presets: [CombinedMinimumWidthMode: Int] = [
        .automatic: 0,
        .fit: 1,
        .width8: 8,
        .width12: 12,
        .width16: 16,
        .width20: 20,
        .width24: 24,
        .width28: 28,
        .width32: 32,
        .width36: 36,
        .width40: 40,
        .width44: 44,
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
    
    /// Use the stable configuration name, independent of language and order.
    public static func moduleWidthKey(for module: String) -> String {
        let safeName = module.replacingOccurrences(of: " ", with: "_")
        return "\(self.moduleWidthKeyPrefix)\(safeName)"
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

public enum MenuColumnAlignment {
    case left, center, right
}

public enum CombinedLayout {
    /// Computes the combined menu bar layout.
    ///
    /// Each view keeps its drawing width. Padding belongs to the two ends of the row.
    public static func layout(
        naturalWidths: [CGFloat],
        minimumWidths: [CGFloat] = [],
        alignments: [MenuColumnAlignment] = [],
        outerPadding: CGFloat = 0,
        spacing: CGFloat,
        separator: Bool,
        height: CGFloat
    ) -> CombinedModulesLayout {
        self.row(naturalWidths: naturalWidths, minimumWidths: minimumWidths, alignments: alignments, separator: separator, height: height) { boundary in
            boundary == 0 || boundary == naturalWidths.count ? outerPadding : spacing
        }
    }
    
    /// Boundary 0 is the leading edge; boundary count is the trailing edge.
    fileprivate static func row(
        naturalWidths: [CGFloat],
        minimumWidths: [CGFloat],
        alignments: [MenuColumnAlignment] = [],
        separator: Bool,
        height: CGFloat,
        spacingAt: (Int) -> CGFloat
    ) -> CombinedModulesLayout {
        let safeHeight = max(0, height)
        var cursor: CGFloat = 0
        var modules: [CombinedModuleLayout] = []
        var separators: [CGRect] = []
        
        for (index, natural) in naturalWidths.enumerated() {
            let naturalWidth = max(0, natural)
            let gap = max(0, spacingAt(index))
            cursor += gap
            if index > 0 && separator {
                separators.append(CGRect(
                    x: cursor,
                    y: CombinedModulesLayout.separatorVerticalInset,
                    width: CombinedModulesLayout.separatorWidth,
                    height: max(0, safeHeight - CombinedModulesLayout.separatorVerticalInset * 2)
                ))
                cursor += CombinedModulesLayout.separatorInset + gap
            }
            
            let requestedWidth = index < minimumWidths.count ? max(0, minimumWidths[index]) : 0
            let columnWidth = max(naturalWidth, requestedWidth)
            let columnFrame = CGRect(x: cursor, y: 0, width: columnWidth, height: safeHeight)
            let alignment = alignments.indices.contains(index) ? alignments[index] : .center
            let surplus = columnWidth - naturalWidth
            let offset: CGFloat
            switch alignment {
            case .left: offset = 0
            case .center: offset = surplus / 2
            case .right: offset = surplus
            }
            let contentFrame = CGRect(
                x: cursor + offset,
                y: 0,
                width: naturalWidth,
                height: safeHeight
            )
            modules.append(CombinedModuleLayout(columnFrame: columnFrame, contentFrame: contentFrame))
            cursor += columnWidth
        }
        if !naturalWidths.isEmpty {
            cursor += max(0, spacingAt(naturalWidths.count))
        }
        
        return CombinedModulesLayout(
            modules: modules,
            separators: separators,
            totalWidth: cursor,
            height: safeHeight
        )
    }
}

/// Resolve one module before merging it or splitting it into status items.
/// Only the original drawing widths participate in the next layout pass.
public enum MenuBarLayout {
    public static func layout(
        naturalWidths: [CGFloat],
        widgetWidths: [CGFloat],
        alignments: [MenuColumnAlignment] = [],
        moduleWidth: CGFloat,
        spacing: CGFloat = 2,
        merged: Bool,
        height: CGFloat = 0
    ) -> CombinedModulesLayout {
        var widths = naturalWidths.enumerated().map { index, width in
            max(0, width, widgetWidths.indices.contains(index) ? widgetWidths[index] : 0)
        }
        let gap = merged ? max(0, spacing) : 0
        if merged && moduleWidth <= 0 {
            // Automatic widgets own the outside padding and half each adjacent
            // gap. An explicit widget width already includes its own whitespace.
            func margin(_ index: Int) -> CGFloat {
                widgetWidths.indices.contains(index) && widgetWidths[index] > 0 ? 0 : gap
            }
            return CombinedLayout.row(naturalWidths: naturalWidths, minimumWidths: widths, alignments: alignments, separator: false, height: height) { boundary in
                if boundary == 0 { return margin(0) }
                if boundary == widths.count { return margin(boundary - 1) }
                return (margin(boundary - 1) + margin(boundary)) / 2
            }
        }
        
        let count = CGFloat(widths.count)
        let extra = max(0, moduleWidth - widths.reduce(0, +))
        let innerGap = count > 1 ? min(gap, extra / (count - 1)) : 0
        let padding = merged ? (extra - innerGap * (count - 1)) / 2 : 0
        
        // Standalone items have no shared frame. Distribute only surplus
        // points, once, without touching system-controlled gaps.
        if !merged && extra > 0 {
            var assigned: CGFloat = 0
            for index in widths.indices {
                let end = index == widths.count - 1 ? extra : (extra * CGFloat(index + 1) / count).rounded(.down)
                widths[index] += end - assigned
                assigned = end
            }
        }
        
        return CombinedLayout.layout(
            naturalWidths: naturalWidths,
            minimumWidths: widths,
            alignments: alignments,
            outerPadding: padding,
            spacing: innerGap,
            separator: false,
            height: height
        )
    }
}
