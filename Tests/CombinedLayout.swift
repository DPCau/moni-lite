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
        XCTAssertEqual(CombinedMinimumWidth.mode(for: "unknown"), .automatic)
        XCTAssertEqual(CombinedMinimumWidth.width(mode: CombinedMinimumWidth.defaultMode.rawValue, customWidth: 160), 0)
        XCTAssertEqual(CombinedMinimumWidth.width(mode: "legacy-unknown", customWidth: 160), 0)
        XCTAssertEqual(CombinedMinimumWidth.width(mode: .compact, customWidth: 0), 48)
        XCTAssertEqual(CombinedMinimumWidth.width(mode: .comfortable, customWidth: 0), 64)
        XCTAssertEqual(CombinedMinimumWidth.width(mode: .spacious, customWidth: 0), 80)
        XCTAssertEqual(CombinedMinimumWidth.width(mode: .wide, customWidth: 0), 96)
        XCTAssertEqual(CombinedMinimumWidth.width(mode: .custom, customWidth: 104), 104)
    }
    
    func testCustomWidthIsClampedAndMalformedValuesFallBack() {
        XCTAssertEqual(CombinedMinimumWidth.customRange, 32...160)
        XCTAssertEqual(CombinedMinimumWidth.clampCustomWidth(Int.min), 32)
        XCTAssertEqual(CombinedMinimumWidth.clampCustomWidth(-1), 32)
        XCTAssertEqual(CombinedMinimumWidth.clampCustomWidth(32), 32)
        XCTAssertEqual(CombinedMinimumWidth.clampCustomWidth(160), 160)
        XCTAssertEqual(CombinedMinimumWidth.clampCustomWidth(161), 160)
        XCTAssertEqual(CombinedMinimumWidth.clampCustomWidth(Int.max), 160)
        
        XCTAssertEqual(CombinedMinimumWidth.parseCustomWidth(""), 64)
        XCTAssertEqual(CombinedMinimumWidth.parseCustomWidth("abc"), 64)
        XCTAssertEqual(CombinedMinimumWidth.parseCustomWidth("64.5"), 64)
        XCTAssertEqual(CombinedMinimumWidth.parseCustomWidth(" 48\n"), 48)
        XCTAssertEqual(CombinedMinimumWidth.parseCustomWidth("1"), 32)
        XCTAssertEqual(CombinedMinimumWidth.parseCustomWidth("500"), 160)
        
        XCTAssertEqual(CombinedMinimumWidth.width(mode: .custom, customWidth: 1), 32)
        XCTAssertEqual(CombinedMinimumWidth.width(mode: .custom, customWidth: 999), 160)
    }
    
    func testCombinedModuleTypeKeepsLegacyRawValue() {
        XCTAssertEqual(ModuleType.combined.rawValue, 10)
    }
    
    func testNaturalWidthIsNeverCompressed() {
        let layout = CombinedLayout.layout(
            naturalWidths: [90, 30],
            minimumWidth: 64,
            spacing: 4,
            separator: false,
            height: 22
        )
        
        XCTAssertEqual(layout.modules.count, 2)
        XCTAssertEqual(layout.modules[0].columnFrame.origin.x, 0)
        XCTAssertEqual(layout.modules[0].columnFrame.width, 90)
        XCTAssertEqual(layout.modules[0].contentFrame.origin.x, 0)
        XCTAssertEqual(layout.modules[0].contentFrame.width, 90)
        XCTAssertEqual(layout.modules[1].columnFrame.origin.x, 94)
        XCTAssertEqual(layout.modules[1].columnFrame.width, 64)
        XCTAssertEqual(layout.modules[1].contentFrame.origin.x, 111)
        XCTAssertEqual(layout.modules[1].contentFrame.width, 30)
        XCTAssertEqual(layout.totalWidth, 158)
        XCTAssertEqual(layout.height, 22)
        XCTAssertTrue(layout.separators.isEmpty)
    }
    
    func testMinimumWidthExpandsColumnCentersContentAndPreservesSeparatorGeometry() {
        let layout = CombinedLayout.layout(
            naturalWidths: [30, 90],
            minimumWidth: 64,
            spacing: 4,
            separator: true,
            height: 22
        )
        
        XCTAssertEqual(layout.modules.count, 2)
        XCTAssertEqual(layout.modules[0].columnFrame.origin.x, 0)
        XCTAssertEqual(layout.modules[0].columnFrame.width, 64)
        XCTAssertEqual(layout.modules[0].contentFrame.origin.x, 17)
        XCTAssertEqual(layout.modules[0].contentFrame.width, 30)
        
        XCTAssertEqual(layout.separators.count, 1)
        XCTAssertEqual(layout.separators[0].origin.x, 68)
        XCTAssertEqual(layout.separators[0].origin.y, 3)
        XCTAssertEqual(layout.separators[0].width, 1)
        XCTAssertEqual(layout.separators[0].height, 16)
        
        XCTAssertEqual(layout.modules[1].columnFrame.origin.x, 75)
        XCTAssertEqual(layout.modules[1].columnFrame.width, 90)
        XCTAssertEqual(layout.modules[1].contentFrame.origin.x, 75)
        XCTAssertEqual(layout.modules[1].contentFrame.width, 90)
        XCTAssertEqual(layout.totalWidth, 165)
        XCTAssertEqual(layout.height, 22)
        
        XCTAssertLessThanOrEqual(layout.modules[0].columnFrame.maxX, layout.separators[0].minX)
        XCTAssertLessThan(layout.separators[0].maxX, layout.modules[1].columnFrame.minX)
        XCTAssertLessThanOrEqual(layout.modules[0].columnFrame.maxX, layout.modules[1].columnFrame.minX)
    }
    
    func testHitTestingCoversCenteredPaddingSpacingSeparatorAndEdges() {
        let empty = CombinedLayout.layout(
            naturalWidths: [],
            minimumWidth: 64,
            spacing: 4,
            separator: true,
            height: 22
        )
        XCTAssertNil(empty.moduleIndex(atX: 0))
        
        let layout = CombinedLayout.layout(
            naturalWidths: [30, 90],
            minimumWidth: 64,
            spacing: 4,
            separator: true,
            height: 22
        )
        
        for x in [CGFloat(-5), 0, 5, 17, 55, 63, 64, 68, 68.5, 69, 74.9] {
            XCTAssertEqual(layout.moduleIndex(atX: x), 0, "x=\(x) should belong to the first expanded column")
        }
        for x in [CGFloat(75), 76, 100, 164, 165, 999] {
            XCTAssertEqual(layout.moduleIndex(atX: x), 1, "x=\(x) should belong to the second expanded column")
        }
    }
}
