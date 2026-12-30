//
//  CombinedLayout.swift
//  Tests
//
//  Pure layout and width-policy tests for the combined modules menu bar item.
//  These tests use only geometry values and do not create an AppKit window.
//

import XCTest
import CoreGraphics
import Kit

final class CombinedLayoutTests: XCTestCase {
    func testDefaultModeAndPresetWidths() {
        XCTAssertEqual(CombinedMinimumWidth.defaultMode, .automatic)
        XCTAssertEqual(CombinedMinimumWidth.modeKey, "CombinedModules_minimumWidth")
        XCTAssertEqual(CombinedMinimumWidth.mode(for: "unknown"), .automatic)
        XCTAssertEqual(CombinedMinimumWidth.width(mode: CombinedMinimumWidth.defaultMode.rawValue, customWidth: 160), 0)
        XCTAssertEqual(CombinedMinimumWidth.width(mode: "legacy-unknown", customWidth: 160), 0)
        XCTAssertEqual(CombinedMinimumWidth.width(mode: .fit, customWidth: 64), 1)
        for width in [8, 12, 16, 20, 24, 28, 32, 36, 40, 44] {
            let rawValue = String(width)
            let mode = CombinedMinimumWidth.mode(for: rawValue)
            XCTAssertEqual(mode.rawValue, rawValue)
            XCTAssertEqual(CombinedMinimumWidth.width(mode: mode, customWidth: 64), CGFloat(width))
        }
        XCTAssertEqual(CombinedMinimumWidth.width(mode: .compact, customWidth: 0), 48)
        XCTAssertEqual(CombinedMinimumWidth.width(mode: .comfortable, customWidth: 0), 64)
        XCTAssertEqual(CombinedMinimumWidth.width(mode: .spacious, customWidth: 0), 80)
        XCTAssertEqual(CombinedMinimumWidth.width(mode: .wide, customWidth: 0), 96)
        XCTAssertEqual(CombinedMinimumWidth.width(mode: .custom, customWidth: 104), 104)
    }
    
    func testLegacyPresetRawValuesKeepTheirStoredWidths() {
        let legacyPresets: [(rawValue: String, width: CGFloat)] = [
            ("compact", 48),
            ("comfortable", 64),
            ("spacious", 80),
            ("wide", 96)
        ]
        for preset in legacyPresets {
            let mode = CombinedMinimumWidth.mode(for: preset.rawValue)
            XCTAssertEqual(mode.rawValue, preset.rawValue)
            XCTAssertEqual(CombinedMinimumWidth.width(mode: preset.rawValue, customWidth: 1), preset.width)
        }
    }
    
    func testPresetWidthsOnlyRaiseModulesBelowTheirMinimum() {
        let narrowPreset = CombinedMinimumWidth.width(mode: "20", customWidth: 64)
        let mediumPreset = CombinedMinimumWidth.width(mode: "32", customWidth: 64)
        let narrowLayout = MenuBarLayout.layout(
            naturalWidths: [18.5, 27, 40],
            widgetWidths: [narrowPreset, narrowPreset, narrowPreset],
            moduleWidth: 0,
            merged: false
        )
        let mediumLayout = MenuBarLayout.layout(
            naturalWidths: [18.5, 27, 40],
            widgetWidths: [mediumPreset, mediumPreset, mediumPreset],
            moduleWidth: 0,
            merged: false
        )
        
        XCTAssertEqual(narrowLayout.modules.map(\.columnFrame.width), [20, 27, 40])
        XCTAssertEqual(mediumLayout.modules.map(\.columnFrame.width), [32, 32, 40])
        XCTAssertEqual(narrowLayout.modules.map(\.contentFrame.width), [18.5, 27, 40])
        XCTAssertEqual(mediumLayout.modules.map(\.contentFrame.width), [18.5, 27, 40])
    }
    
    func testCustomWidthIsClampedAndMalformedValuesFallBack() {
        XCTAssertEqual(CombinedMinimumWidth.customRange, 1...320)
        XCTAssertEqual(CombinedMinimumWidth.clampCustomWidth(Int.min), 1)
        XCTAssertEqual(CombinedMinimumWidth.clampCustomWidth(-1), 1)
        XCTAssertEqual(CombinedMinimumWidth.clampCustomWidth(1), 1)
        XCTAssertEqual(CombinedMinimumWidth.clampCustomWidth(320), 320)
        XCTAssertEqual(CombinedMinimumWidth.clampCustomWidth(321), 320)
        XCTAssertEqual(CombinedMinimumWidth.clampCustomWidth(Int.max), 320)
        
        XCTAssertEqual(CombinedMinimumWidth.parseCustomWidth(""), 64)
        XCTAssertEqual(CombinedMinimumWidth.parseCustomWidth("abc"), 64)
        XCTAssertEqual(CombinedMinimumWidth.parseCustomWidth("64.5"), 64)
        XCTAssertEqual(CombinedMinimumWidth.parseCustomWidth(" 48\n"), 48)
        XCTAssertEqual(CombinedMinimumWidth.parseCustomWidth("1"), 1)
        XCTAssertEqual(CombinedMinimumWidth.parseCustomWidth("500"), 320)
        
        XCTAssertEqual(CombinedMinimumWidth.width(mode: .custom, customWidth: 1), 1)
        XCTAssertEqual(CombinedMinimumWidth.width(mode: .custom, customWidth: 999), 320)
        XCTAssertEqual(CombinedMinimumWidth.outerPadding(-1), 0)
        XCTAssertEqual(CombinedMinimumWidth.outerPadding(16), 16)
        XCTAssertEqual(CombinedMinimumWidth.outerPadding(33), 32)
        XCTAssertEqual(CombinedMinimumWidth.moduleWidthKey(for: "Network"), "CombinedModules_width_Network")
    }
    
    func testCombinedModuleTypeKeepsLegacyRawValue() {
        XCTAssertEqual(ModuleType.combined.rawValue, 10)
    }
    
    func testPerModuleMinimumsCenterContentWithoutCompressingWiderModules() {
        let layout = CombinedLayout.layout(
            naturalWidths: [30, 90, 20], minimumWidths: [64, 32, 120],
            outerPadding: 5, spacing: 4, separator: false, height: 22
        )
        
        XCTAssertEqual(layout.modules.map(\.columnFrame.minX), [5, 73, 167])
        XCTAssertEqual(layout.modules.map(\.columnFrame.width), [64, 90, 120])
        XCTAssertEqual(layout.modules.map(\.contentFrame.minX), [22, 73, 217])
        XCTAssertEqual(layout.modules.map(\.contentFrame.width), [30, 90, 20])
        XCTAssertEqual(layout.totalWidth, 292)
        XCTAssertEqual(layout.height, 22)
        XCTAssertTrue(layout.separators.isEmpty)
    }
    
    func testMissingMinimumIsAutomaticAndSeparatorGapBelongsToPreviousColumn() {
        let layout = CombinedLayout.layout(
            naturalWidths: [20, 30], minimumWidths: [64],
            outerPadding: 5, spacing: 4, separator: true, height: 22
        )
        
        XCTAssertEqual(layout.modules.map(\.columnFrame.minX), [5, 80])
        XCTAssertEqual(layout.modules.map(\.columnFrame.width), [64, 30])
        XCTAssertEqual(layout.modules.map(\.contentFrame.minX), [27, 80])
        XCTAssertEqual(layout.separators, [CGRect(x: 73, y: 3, width: 1, height: 16)])
        XCTAssertEqual(layout.totalWidth, 115)
        for x in [CGFloat(-1), 0, 4.9, 5, 27, 60, 69, 73, 73.5, 74, 79.9, 80, 110, 115, 999] {
            XCTAssertEqual(layout.moduleIndex(atX: x), x < 80 ? 0 : 1, "x=\(x)")
        }
    }
    
    func testEmptyLayoutsIgnorePaddingAndModuleWidth() {
        let layouts = [
            CombinedLayout.layout(naturalWidths: [], minimumWidths: [], outerPadding: 12, spacing: 4, separator: true, height: 22),
            MenuBarLayout.layout(naturalWidths: [], widgetWidths: [], moduleWidth: 320, merged: true),
            MenuBarLayout.layout(naturalWidths: [], widgetWidths: [], moduleWidth: 320, merged: false)
        ]
        for layout in layouts {
            XCTAssertTrue(layout.modules.isEmpty)
            XCTAssertTrue(layout.separators.isEmpty)
            XCTAssertEqual(layout.totalWidth, 0)
            XCTAssertNil(layout.moduleIndex(atX: 0))
        }
    }
    
    func testOnlyAutomaticWidgetsContributeMarginsInMergedAutoLayout() {
        let layout = MenuBarLayout.layout(naturalWidths: [20, 30, 18], widgetWidths: [0, 44, 0], moduleWidth: 0, merged: true)
        XCTAssertEqual(layout.totalWidth, 88)
        XCTAssertEqual(layout.modules.map(\.columnFrame.minX), [2, 23, 68])
        XCTAssertEqual(layout.modules.map(\.columnFrame.width), [20, 44, 18])
        XCTAssertEqual(layout.modules.map(\.contentFrame.minX), [2, 30, 68])
        self.assertColumns(layout, naturalWidths: [20, 30, 18])
    }
    
    func testSpeedMeterHonorsWidgetAndModuleMinimumsWithoutScaling() {
        let fit = CombinedMinimumWidth.width(mode: .fit, customWidth: 64)
        for merged in [false, true] {
            for (widget, module, total) in [(fit, fit, 16), (8, 12, 16), (20, fit, 20), (fit, 48, 48)] {
                let layout = MenuBarLayout.layout(
                    naturalWidths: [SpeedMeter.width], widgetWidths: [widget], moduleWidth: module, merged: merged
                )
                XCTAssertEqual(layout.totalWidth, CGFloat(total))
                XCTAssertEqual(layout.modules.first?.contentFrame.width, 16)
                XCTAssertEqual(layout.moduleIndex(atX: layout.totalWidth - 1), 0)
            }
        }
    }
    
    func testMergedWidthShrinksEdgesBeforeGaps() {
        let cases: [(target: CGFloat, total: CGFloat, starts: [CGFloat])] = [
            (0, 76, [2, 44]),
            (74, 74, [1, 43]),
            (72, 72, [0, 42]),
            (71, 71, [0, 41]),
            (1, 70, [0, 40])
        ]
        for (target, total, starts) in cases {
            let layout = MenuBarLayout.layout(naturalWidths: [40, 30], widgetWidths: [0, 0], moduleWidth: target, merged: true)
            XCTAssertEqual(layout.totalWidth, total, "target=\(target)")
            XCTAssertEqual(layout.modules.map(\.columnFrame.minX), starts, "target=\(target)")
            XCTAssertEqual(layout.modules.map(\.columnFrame.width), [40, 30])
            self.assertColumns(layout, naturalWidths: [40, 30])
        }
    }
    
    func testMergedMaximumTargetNeverClipsContent() {
        let expanded = MenuBarLayout.layout(naturalWidths: [60, 90], widgetWidths: [80, 0], moduleWidth: 320, merged: true)
        XCTAssertEqual(expanded.totalWidth, 320)
        XCTAssertEqual(expanded.modules.map(\.columnFrame.width), [80, 90])
        self.assertColumns(expanded, naturalWidths: [60, 90])
        
        let wider = MenuBarLayout.layout(naturalWidths: [200, 180], widgetWidths: [0, 0], moduleWidth: 320, merged: true)
        XCTAssertEqual(wider.totalWidth, 380)
        self.assertColumns(wider, naturalWidths: [200, 180])
    }
    
    func testIndependentItemsKeepTheirOwnMinimumsAndShareSurplusOnce() {
        for target in [CGFloat(0), 120] {
            let layout = MenuBarLayout.layout(naturalWidths: [30, 30], widgetWidths: [64, 0], moduleWidth: target, spacing: 4, merged: false)
            let widths = layout.modules.map(\.columnFrame.width)
            XCTAssertEqual(layout.totalWidth, max(94, target))
            XCTAssertEqual(widths.reduce(0, +), layout.totalWidth)
            if target == 0 {
                XCTAssertEqual(widths, [64, 30])
            }
            XCTAssertGreaterThanOrEqual(widths.first ?? 0, 64)
            self.assertColumns(layout, naturalWidths: [30, 30])
        }
    }
    
    func testExplicitWidgetWidthIncludesMarginsInAutomaticModule() {
        let cases: [(width: CGFloat, total: CGFloat)] = [(0, 76), (1, 72), (48, 72), (72, 72), (73, 73)]
        for (width, total) in cases {
            let layout = MenuBarLayout.layout(naturalWidths: [72], widgetWidths: [width], moduleWidth: 0, merged: true)
            XCTAssertEqual(layout.totalWidth, total, "widget width=\(width)")
            XCTAssertEqual(layout.modules.first?.columnFrame.minX, width == 0 ? 2 : 0)
            self.assertColumns(layout, naturalWidths: [72])
        }
    }
    
    func testWidgetAlignmentKeepsColumnAndHitGeometryStable() {
        for merged in [false, true] {
            for moduleWidth: CGFloat in [0, 120] {
                let centered = MenuBarLayout.layout(naturalWidths: [23, 20, 27], widgetWidths: [30, 40, 50], moduleWidth: moduleWidth, merged: merged)
                let aligned = MenuBarLayout.layout(naturalWidths: [23, 20, 27], widgetWidths: [30, 40, 50], alignments: [.left, .center, .right], moduleWidth: moduleWidth, merged: merged)
                XCTAssertEqual(aligned.totalWidth, centered.totalWidth)
                XCTAssertEqual(aligned.modules.map(\.columnFrame), centered.modules.map(\.columnFrame))
                XCTAssertEqual(aligned.modules[0].contentFrame.minX, aligned.modules[0].columnFrame.minX)
                XCTAssertEqual(aligned.modules[1].contentFrame.midX, aligned.modules[1].columnFrame.midX)
                XCTAssertEqual(aligned.modules[2].contentFrame.maxX, aligned.modules[2].columnFrame.maxX)
                for column in aligned.modules {
                    XCTAssertEqual(aligned.moduleIndex(atX: column.columnFrame.minX), centered.moduleIndex(atX: column.columnFrame.minX))
                }
            }
        }
        let small = MenuBarLayout.layout(naturalWidths: [23], widgetWidths: [30], alignments: [.left], moduleWidth: 0, merged: true)
        let large = MenuBarLayout.layout(naturalWidths: [29], widgetWidths: [30], alignments: [.left], moduleWidth: 0, merged: true)
        XCTAssertEqual(small.modules[0].contentFrame.minX, large.modules[0].contentFrame.minX)
        XCTAssertEqual(small.totalWidth, large.totalWidth)
        let overflow = MenuBarLayout.layout(naturalWidths: [35], widgetWidths: [30], alignments: [.left], moduleWidth: 0, merged: true)
        XCTAssertEqual(overflow.totalWidth, 35)
        XCTAssertEqual(overflow.modules[0].contentFrame.width, 35)
    }
    
    private func assertColumns(_ layout: CombinedModulesLayout, naturalWidths: [CGFloat], file: StaticString = #file, line: UInt = #line) {
        XCTAssertEqual(layout.modules.map(\.contentFrame.width), naturalWidths, file: file, line: line)
        XCTAssertEqual(layout.moduleIndex(atX: 0), 0, file: file, line: line)
        XCTAssertEqual(layout.moduleIndex(atX: layout.totalWidth), naturalWidths.count - 1, file: file, line: line)
        var end: CGFloat = 0
        for (index, module) in layout.modules.enumerated() {
            let column = module.columnFrame
            XCTAssertGreaterThanOrEqual(column.minX, end, file: file, line: line)
            XCTAssertGreaterThanOrEqual(column.width, module.contentFrame.width, file: file, line: line)
            XCTAssertEqual(column.midX, module.contentFrame.midX, file: file, line: line)
            XCTAssertEqual(layout.moduleIndex(atX: column.minX), index, file: file, line: line)
            XCTAssertEqual(layout.moduleIndex(atX: column.maxX.nextDown), index, file: file, line: line)
            end = column.maxX
        }
        XCTAssertLessThanOrEqual(end, layout.totalWidth, file: file, line: line)
    }
}
