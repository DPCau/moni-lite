//
//  Kit.swift
//  Tests
//
//  Created by Serhiy Mytrovtsiy on 04/07/2026.
//  Using Swift 6.0.
//  Running on macOS 26.5.
//
//  Copyright © 2026 Serhiy Mytrovtsiy. All rights reserved.
//

import XCTest
import AppKit
import Kit

class KitTests: XCTestCase {
    func testIsNewestVersion_release() throws {
        XCTAssertFalse(isNewestVersion(currentVersion: "v2.11.0", latestVersion: "v2.11.0"))
        XCTAssertTrue(isNewestVersion(currentVersion: "v2.11.0", latestVersion: "v2.11.1"))
        XCTAssertFalse(isNewestVersion(currentVersion: "v2.11.1", latestVersion: "v2.11.0"))
        XCTAssertTrue(isNewestVersion(currentVersion: "v2.11.0", latestVersion: "v2.12.0"))
        XCTAssertFalse(isNewestVersion(currentVersion: "v2.12.0", latestVersion: "v2.11.5"))
        XCTAssertTrue(isNewestVersion(currentVersion: "v2.11.0", latestVersion: "v3.0.0"))
        XCTAssertFalse(isNewestVersion(currentVersion: "v3.0.0", latestVersion: "v2.99.99"))
    }
    
    func testIsNewestVersion_beta() throws {
        XCTAssertFalse(isNewestVersion(currentVersion: "v2.11.0-beta1", latestVersion: "v2.11.0-beta1"))
        XCTAssertFalse(isNewestVersion(currentVersion: "v2.11.0-beta2", latestVersion: "v2.11.0-beta1"))
        XCTAssertTrue(isNewestVersion(currentVersion: "v2.11.0-beta1", latestVersion: "v2.11.0-beta2"))
        XCTAssertTrue(isNewestVersion(currentVersion: "v2.11.0-beta1", latestVersion: "v2.11.0"))
        XCTAssertFalse(isNewestVersion(currentVersion: "v2.11.0-beta1", latestVersion: "v2.10.9"))
        XCTAssertFalse(isNewestVersion(currentVersion: "v2.11.0", latestVersion: "v2.11.1-beta1"))
        XCTAssertTrue(isNewestVersion(currentVersion: "v2.11.0-beta1", latestVersion: "v2.11.1-beta1"))
    }
    
    func testIsNewestVersion_malformed() throws {
        XCTAssertFalse(isNewestVersion(currentVersion: "v3", latestVersion: "v3.0.0"))
        XCTAssertTrue(isNewestVersion(currentVersion: "v3", latestVersion: "v3.0.1"))
        XCTAssertFalse(isNewestVersion(currentVersion: "v3.0", latestVersion: "v3.0.0"))
        XCTAssertFalse(isNewestVersion(currentVersion: "", latestVersion: ""))
    }
    
    func testProcessList_truncatedUTF8() throws {
        let arguments = ["42 龙猫云-官\\346\\226 12.5\n43 Usługa 10.0\n"]
        XCTAssertNil(process(path: "/usr/bin/printf", arguments: arguments))
        let output = processList(path: "/usr/bin/printf", arguments: arguments)
        XCTAssertEqual(output, "42 龙猫云-官\u{FFFD} 12.5\n43 Usługa 10.0\n")
    }
    
    func testProcessList_truncatedUTF8WithTimeout() throws {
        let arguments = ["龙猫云-官\\346\\226.42,100,200\nSafari.43,300,400\n"]
        XCTAssertNil(process(path: "/usr/bin/printf", arguments: arguments, timeout: 5))
        let output = processList(path: "/usr/bin/printf", arguments: arguments, timeout: 5)
        XCTAssertEqual(output, "龙猫云-官\u{FFFD}.42,100,200\nSafari.43,300,400\n")
    }
    
    func testProcess_emptyOutput() throws {
        XCTAssertNil(process(path: "/usr/bin/printf", arguments: [""]))
        XCTAssertNil(processList(path: "/usr/bin/printf", arguments: [""]))
        XCTAssertNil(process(path: "/usr/bin/printf", arguments: [""], timeout: 5))
        XCTAssertNil(processList(path: "/usr/bin/printf", arguments: [""], timeout: 5))
    }
    
    func testProcess_closesOutputPipes() throws {
        func pipeCount() -> Int {
            var info = stat()
            return (0..<getdtablesize()).count { fd in
                fstat(fd, &info) == 0 && (info.st_mode & S_IFMT) == S_IFIFO
            }
        }
        
        let before = pipeCount()
        let iterations = 10
        for _ in 0..<iterations {
            XCTAssertEqual(process(path: "/usr/bin/printf", arguments: ["ok"]), "ok")
            XCTAssertNil(processList(path: "/usr/bin/printf", arguments: [""]))
            XCTAssertNil(process(path: "/nonexistent", arguments: []))
        }
        // Other readers in the test host can open pipes during the loop.
        XCTAssertLessThan(pipeCount() - before, iterations)
    }
    
    func testProcess_environment() throws {
        let environment = ["STATS_TEST": "Usługa"]
        XCTAssertEqual(process(path: "/usr/bin/printenv", arguments: ["STATS_TEST"], environment: environment, timeout: 5), "Usługa\n")
    }
    
    func testProcessList_timeout() throws {
        let arguments = ["-c", "printf partial && exec /bin/sleep 5"]
        XCTAssertNil(processList(path: "/bin/sh", arguments: arguments, timeout: 1))
    }
    
    func testTextWidgetParseText_overlappingVariables() throws {
        XCTAssertEqual(TextWidget.parseText("$upload $upload.total").map { $0.value }, ["total", ""])
        XCTAssertEqual(TextWidget.parseText("$download $download.total").map { $0.value }, ["total", ""])
        XCTAssertEqual(TextWidget.parseText("$addr.public $addr.publicV6").map { $0.value }, ["publicV6", "public"])
        XCTAssertEqual(TextWidget.parseText("$wifi.channel $wifi.channelWidth").map { $0.value }, ["channelWidth", "channel"])
        XCTAssertEqual(TextWidget.parseText("$upload.total $upload").map { $0.value }, ["total", ""])
    }
    func testUnitsGetReadableSpeed_byte() throws {
        XCTAssertEqual(Units(bytes: 0).getReadableSpeed(base: .byte), "0 KB/s")
        XCTAssertEqual(Units(bytes: 999).getReadableSpeed(base: .byte), "0 KB/s")
        XCTAssertEqual(Units(bytes: 1_000).getReadableSpeed(base: .byte), "1 KB/s")
        XCTAssertEqual(Units(bytes: 500_000).getReadableSpeed(base: .byte), "500 KB/s")
        XCTAssertEqual(Units(bytes: 2_500_000).getReadableSpeed(base: .byte), "2.5 MB/s")
        XCTAssertEqual(Units(bytes: 150_000_000).getReadableSpeed(base: .byte), "150 MB/s")
        XCTAssertEqual(Units(bytes: 2_000_000_000).getReadableSpeed(base: .byte), "2.0 GB/s")
        XCTAssertEqual(Units(bytes: 2_000_000_000_000).getReadableSpeed(base: .byte), "2.0 TB/s")
        XCTAssertEqual(Units(bytes: -5).getReadableSpeed(base: .byte), "0 KB/s")
    }
    
    func testUnitsGetReadableSpeed_bit() throws {
        XCTAssertEqual(Units(bytes: 100).getReadableSpeed(base: .bit), "0 Kb/s")
        XCTAssertEqual(Units(bytes: 50_000).getReadableSpeed(base: .bit), "400 Kb/s")
        XCTAssertEqual(Units(bytes: 500_000).getReadableSpeed(base: .bit), "4.0 Mb/s")
        XCTAssertEqual(Units(bytes: 200_000_000).getReadableSpeed(base: .bit), "1.6 Gb/s")
        XCTAssertEqual(Units(bytes: 200_000_000_000).getReadableSpeed(base: .bit), "1.6 Tb/s")
    }
    
    func testUnitsGetReadableSpeed_fixedUnit() throws {
        XCTAssertEqual(Units(bytes: 500_000).getReadableSpeed(base: .byte, unit: "KB"), "500.00 KB/s")
        XCTAssertEqual(Units(bytes: 500_000).getReadableSpeed(base: .byte, unit: "MB"), "0.50 MB/s")
        XCTAssertEqual(Units(bytes: 500_000).getReadableSpeed(base: .bit, unit: "MB"), "4.00 Mb/s")
        XCTAssertEqual(Units(bytes: 1_250_000_000).getReadableSpeed(base: .byte, unit: "GB"), "1.25 GB/s")
        XCTAssertEqual(Units(bytes: 1_250_000_000_000).getReadableSpeed(base: .byte, unit: "TB"), "1.25 TB/s")
    }
    
    func testUnitsGetReadableSpeed_fixedUnitZero() throws {
        for unit in ["KB", "MB", "GB", "TB"] {
            for base in [DataSizeBase.byte, .bit] {
                XCTAssertEqual(Units(bytes: 0).getReadableSpeed(base: base, unit: unit, omitUnits: true), "0.00")
                XCTAssertEqual(Units(bytes: 1).getReadableSpeed(base: base, unit: unit, omitUnits: true), base == .bit && unit == "KB" ? "0.01" : "0.00")
            }
        }
    }
    
    func testUnitsGetReadableSpeed_fixedUnitPrecision() throws {
        XCTAssertEqual(Units(bytes: 4_900).getReadableSpeed(unit: "MB"), "0.00 MB/s")
        XCTAssertEqual(Units(bytes: 5_100).getReadableSpeed(unit: "MB"), "0.01 MB/s")
        XCTAssertEqual(Units(bytes: 10_000).getReadableSpeed(unit: "MB"), "0.01 MB/s")
        XCTAssertEqual(Units(bytes: 350_000).getReadableSpeed(unit: "MB"), "0.35 MB/s")
        XCTAssertEqual(Units(bytes: 1_260_000).getReadableSpeed(unit: "MB"), "1.26 MB/s")
        XCTAssertEqual(Units(bytes: 9_999_000).getReadableSpeed(unit: "MB"), "10.00 MB/s")
        XCTAssertEqual(Units(bytes: 12_340_000).getReadableSpeed(unit: "MB"), "12.34 MB/s")
        XCTAssertEqual(Units(bytes: 99_999_000).getReadableSpeed(unit: "MB"), "100.00 MB/s")
        XCTAssertEqual(Units(bytes: 123_450_000).getReadableSpeed(unit: "MB"), "123.45 MB/s")
        XCTAssertEqual(Units(bytes: 1_000_000_000).getReadableSpeed(unit: "KB"), "1000000.00 KB/s")
    }
    
    func testUnitsGetReadableSpeed_automaticBoundaries() throws {
        XCTAssertEqual(Units(bytes: 999).getReadableSpeed(), "0 KB/s")
        XCTAssertEqual(Units(bytes: 999_499).getReadableSpeed(), "999 KB/s")
        XCTAssertEqual(Units(bytes: 999_500).getReadableSpeed(), "1000 KB/s")
        XCTAssertEqual(Units(bytes: 1_000_000).getReadableSpeed(), "1.0 MB/s")
        XCTAssertEqual(Units(bytes: 99_949_999).getReadableSpeed(), "99.9 MB/s")
        XCTAssertEqual(Units(bytes: 99_950_000).getReadableSpeed(), "100.0 MB/s")
        XCTAssertEqual(Units(bytes: 100_000_000).getReadableSpeed(), "100 MB/s")
        XCTAssertEqual(Units(bytes: 999_499_999).getReadableSpeed(), "999 MB/s")
        XCTAssertEqual(Units(bytes: 999_500_000).getReadableSpeed(), "1000 MB/s")
        XCTAssertEqual(Units(bytes: 1_000_000_000).getReadableSpeed(), "1.0 GB/s")
        XCTAssertEqual(Units(bytes: 999_949_999_999).getReadableSpeed(), "999.9 GB/s")
        XCTAssertEqual(Units(bytes: 999_950_000_000).getReadableSpeed(), "1000.0 GB/s")
        XCTAssertEqual(Units(bytes: 1_000_000_000_000).getReadableSpeed(), "1.0 TB/s")
        XCTAssertEqual(Units(bytes: 999_900_000_000_000).getReadableSpeed(), "999.9 TB/s")
    }
    
    func testSpeedTextSlot_compactThreeSignificantDigits() throws {
        let cases: [(input: Double, expected: String)] = [
            (0, "0.00"),
            (1, "1.00"),
            (1.0, "1.00"),
            (9.999, "10.0"),
            (10.3, "10.3"),
            (99.95, "100 "),
            (108, "108 "),
            (999, "999 "),
            (999.5, "1000"),
            (1000.0, "1000"),
            (1010, "1010"),
            (1023, "1023"),
            (12.34, "12.3")
        ]
        for item in cases {
            let compact = SpeedTextSlot.compactTuple(value: item.input, unit: "KB/s")
            XCTAssertEqual(compact.number, item.expected, "\(item.input)")
            XCTAssertEqual(compact.number.count, 4, "\(item.input)")
            XCTAssertEqual(compact.unit, "KB/s")
        }
    }
    
    func testSpeedTextSlot_compactPreservesUnitsAndBoundaries() throws {
        let one = SpeedTextSlot.compactTuple(bytes: 1_000_000)
        XCTAssertEqual(one.number, "1.00")
        XCTAssertEqual(one.unit, "MB/s")
        XCTAssertEqual(one.text, "1.00MB/s")
        
        let three = SpeedTextSlot.compactTuple(bytes: 108_000)
        XCTAssertEqual(three.number, "108 ")
        XCTAssertEqual(three.unit, "KB/s")
        XCTAssertEqual(three.text, "108 KB/s")
        
        let four = SpeedTextSlot.compactTuple(bytes: 999_500)
        XCTAssertEqual(four.number, "1000")
        XCTAssertEqual(four.unit, "KB/s")
        
        let fixedNumeric = Units(bytes: 12_340_000).getReadableNumericTuple(unit: "MB")
        let fixed = SpeedTextSlot.compactTuple(value: fixedNumeric.0, unit: fixedNumeric.1)
        XCTAssertEqual(fixed.number, "12.3")
        XCTAssertEqual(fixed.unit, "MB/s")
    }
    
    func testSpeedTextSlot_threeDigitCases() throws {
        let cases: [(input: Int64?, base: DataSizeBase, expected: String)] = [
            (0, .byte, "0.00B"),
            (1, .byte, "1.00B"),
            (10_800_333, .byte, "10.3M"),
            (110_592, .byte, "108 K"),
            (1_034_240, .byte, "1010K"),
            (1_000, .byte, "1000B"),
            (1_023, .byte, "1023B"),
            (1_024, .byte, "1.00K"),
            (10_234, .byte, "9.99K"),
            (10_235, .byte, "10.0K"),
            (10_239, .byte, "10.0K"),
            (102_348, .byte, "99.9K"),
            (102_349, .byte, "100 K"),
            (102_359, .byte, "100 K"),
            (1_023_487, .byte, "999 K"),
            (1_023_488, .byte, "1000K"),
            (1_023_590, .byte, "1000K"),
            (1_048_474, .byte, "1023K"),
            (1_048_575, .byte, "1023K"),
            (1_048_576, .byte, "1.00M"),
            ((1 << 60) - 1, .byte, "1023P"),
            (1 << 60, .byte, "1.00E"),
            (nil, .byte, "—    ")
        ]
        
        for item in cases {
            let result = SpeedTextSlot.threeDigit(bytes: item.input, base: item.base)
            XCTAssertEqual(result.text, item.expected, "input=\(String(describing: item.input)), base=\(item.base)")
            XCTAssertEqual(result.number.count, 4, "input=\(String(describing: item.input))")
            XCTAssertEqual(result.unit.count, 1, "input=\(String(describing: item.input))")
        }
    }
    
    func testSpeedTextSlot_threeDigitBitAndExtremeInputs() throws {
        let cases: [(input: Int64, base: DataSizeBase, expected: String)] = [
            (0, .bit, "0.00b"),
            (127, .bit, "1016b"),
            (128, .bit, "1.00K"),
            ((9 << 57) - 1, .byte, "1.12E"),
            (9 << 57, .byte, "1.13E"),
            ((9 << 54) - 1, .bit, "1.12E"),
            (9 << 54, .bit, "1.13E"),
            (-1, .byte, "1.00B"),
            (Int64.min, .byte, "8.00E"),
            (Int64.max, .byte, "8.00E"),
            (Int64.max, .bit, "64.0E")
        ]
        
        for item in cases {
            let result = SpeedTextSlot.threeDigit(bytes: item.input, base: item.base)
            XCTAssertEqual(result.text, item.expected, "input=\(item.input), base=\(item.base)")
            XCTAssertEqual(result.text.count, 5, "input=\(item.input)")
        }
    }
    
    func testSpeedTextSlot_automaticSamplesByte() throws {
        let samples = Set(SpeedTextSlot.autoSamples(base: .byte))
        let expected = Set([
            "999 KB/s",
            "1000 KB/s",
            "1.0 MB/s",
            "99.9 MB/s",
            "100.0 MB/s",
            "100 MB/s",
            "999 MB/s",
            "1000 MB/s",
            "1.0 GB/s",
            "999.9 GB/s",
            "1000.0 GB/s",
            "1.0 TB/s",
            "999.9 TB/s"
        ])
        
        XCTAssertTrue(samples.isSuperset(of: expected), "Missing byte samples: \(expected.subtracting(samples))")
    }
    
    func testSpeedTextSlot_automaticSamplesBitAndUnitVisibility() throws {
        let samples = Set(SpeedTextSlot.autoSamples(base: .bit))
        let expected = Set([
            "1000 Kb/s",
            "100.0 Mb/s",
            "1000 Mb/s",
            "1000.0 Gb/s",
            "999.9 Tb/s"
        ])
        
        XCTAssertTrue(samples.isSuperset(of: expected), "Missing bit samples: \(expected.subtracting(samples))")
        let unitless = SpeedTextSlot.autoSamples(base: .byte, omitUnits: true)
        XCTAssertFalse(unitless.isEmpty)
        XCTAssertFalse(unitless.contains(where: { $0.contains(" ") || $0.contains("/s") }))
        for unit in ["KB", "MB", "GB", "TB"] {
            XCTAssertTrue(SpeedTextSlot.autoSamples(unit: unit).isEmpty, unit)
        }
    }
    
    func testSpeedTextSlot_widthPolicy() throws {
        XCTAssertEqual(SpeedTextSlot.rowWidth(
            stableTextWidth: 40,
            measuredTextWidth: 30,
            horizontalInset: 4
        ), 44)
        XCTAssertEqual(SpeedTextSlot.rowWidth(
            stableTextWidth: 40,
            measuredTextWidth: 52,
            horizontalInset: 4
        ), 56)
        XCTAssertEqual(SpeedTextSlot.rowWidth(
            stableTextWidth: 40,
            measuredTextWidth: 30,
            reservedWidth: 58,
            horizontalInset: 4
        ), 58)
        XCTAssertEqual(SpeedTextSlot.rowWidth(
            stableTextWidth: 40,
            measuredTextWidth: 80,
            reservedWidth: 58,
            horizontalInset: 4
        ), 84)
        XCTAssertEqual(SpeedTextSlot.rowWidth(
            stableTextWidth: 0,
            measuredTextWidth: 30,
            horizontalInset: 4
        ), 34)
    }
    
    func testSpeedWidgetLayout_iconModes() throws {
        XCTAssertEqual(SpeedWidgetLayout.itemWidth(
            icon: "dots",
            mode: "oneRow",
            valueVisible: true,
            textWidth: 30
        ), 40)
        XCTAssertEqual(SpeedWidgetLayout.itemWidth(
            icon: "dots",
            mode: "twoRows",
            valueVisible: true,
            textWidth: 30
        ), 37)
        XCTAssertEqual(SpeedWidgetLayout.itemWidth(
            icon: "chars",
            mode: "oneRow",
            valueVisible: true,
            textWidth: 30
        ), 42)
        XCTAssertEqual(SpeedWidgetLayout.itemWidth(
            icon: "chars",
            mode: "twoRows",
            valueVisible: true,
            textWidth: 30
        ), 39)
        XCTAssertEqual(SpeedWidgetLayout.itemWidth(
            icon: "none",
            mode: "oneRow",
            valueVisible: true,
            textWidth: 30
        ), 30)
        XCTAssertEqual(SpeedWidgetLayout.itemWidth(
            icon: "dots",
            mode: "oneRow",
            valueVisible: false,
            textWidth: 30
        ), 8)
        XCTAssertEqual(SpeedWidgetLayout.itemWidth(
            icon: "arrows",
            mode: "oneRow",
            valueVisible: true,
            textWidth: 30,
            scaleFactor: 2
        ), 40)
    }
    
    func testSpeedWidgetLayout_compactTwoRows() {
        for stable in [false, true] {
            for auto in [false, true] {
                for visible in [false, true] {
                    for icon in ["dots", "arrows", "chars", "none"] {
                        for side in ["left", "right"] {
                            let compact = SpeedWidgetLayout.usesCompactTwoRow(
                                stableWidth: stable, automaticUnit: auto, valueWithUnits: visible, icon: icon, iconAlignment: side
                            )
                            XCTAssertEqual(compact, stable && auto && visible && (side == "left" || side == "right"))
                        }
                    }
                }
            }
        }
        
        let small = SpeedWidgetLayout.CompactColumns(numberWidth: 7)
        XCTAssertEqual(small.numberX, 7.5)
        XCTAssertEqual(small.prefixX, 27)
        XCTAssertEqual(small.suffixX, 33)
        XCTAssertEqual(small.width, 44)
        XCTAssertEqual(SpeedWidgetLayout.CompactColumns(numberWidth: 17.9).width, small.width)
        let large = SpeedWidgetLayout.CompactColumns(numberWidth: 19.7, prefixWidth: 6.3, suffixWidth: 12.1)
        XCTAssertEqual(large.numberX, small.numberX)
        XCTAssertEqual(large.prefixX, 29)
        XCTAssertEqual(large.suffixX, 36)
        XCTAssertEqual(large.width, 49)
        
        let right = SpeedWidgetLayout.CompactColumns(
            numberWidth: 17.9,
            prefixWidth: 6.3,
            suffixWidth: 12.1,
            iconWidth: 9,
            iconAlignment: "right"
        )
        XCTAssertEqual(right.numberX, 0)
        XCTAssertEqual(right.prefixX, 19.5)
        XCTAssertEqual(right.suffixX, 26.5)
        XCTAssertEqual(right.iconX, 41)
        XCTAssertEqual(right.width, 50)
        let left = SpeedWidgetLayout.CompactColumns(numberWidth: 17.9, prefixWidth: 6.3, suffixWidth: 12.1, iconWidth: 9)
        XCTAssertEqual(right.width, left.width)
        XCTAssertGreaterThanOrEqual(right.iconX, right.suffixX + right.suffixWidth)
        XCTAssertEqual(SpeedWidgetLayout.usesCompactTwoRow(
            stableWidth: true, automaticUnit: true, valueWithUnits: true,
            icon: "arrows", iconAlignment: "right"
        ), true)
        XCTAssertEqual(SpeedWidgetLayout.usesCompactTwoRow(
            stableWidth: true, automaticUnit: true, valueWithUnits: true,
            icon: "chars", iconAlignment: "left"
        ), true)
        
        let none = SpeedWidgetLayout.CompactColumns(
            numberWidth: 17.9, iconWidth: 0, iconAlignment: "left"
        )
        XCTAssertEqual(none.numberX, 0)
        XCTAssertEqual(none.iconX, 0)
        XCTAssertEqual(none.width, none.textWidth)
        XCTAssertNil(SpeedWidgetLayout.compactCharacter(
            icon: "none", inputSymbol: "⇣", outputSymbol: "⇡", isInput: true
        ))
        
        XCTAssertEqual(SpeedWidgetLayout.compactCharacter(
            icon: "chars", inputSymbol: "⇣", outputSymbol: "⇡", isInput: true
        ), "⇣")
        XCTAssertEqual(SpeedWidgetLayout.compactCharacter(
            icon: "chars", inputSymbol: "⇣", outputSymbol: "⇡", isInput: false
        ), "⇡")
        
        let customDown = SpeedWidgetLayout.arrowEndpoints(
            x: 3, top: 1, bottom: 8, symbol: "D"
        )
        XCTAssertEqual(customDown.start.y, 8)
        XCTAssertEqual(customDown.end.y, 1)
        let customUp = SpeedWidgetLayout.arrowEndpoints(
            x: 3, top: 1, bottom: 8, symbol: "U"
        )
        XCTAssertEqual(customUp.start.y, 1)
        XCTAssertEqual(customUp.end.y, 8)
    }
    
    func testSpeedMeterUsesIndependentByteRates() {
        let thresholds: [Int64] = [1, 10_000, 100_000, 1_000_000, 10_000_000]
        XCTAssertEqual(SpeedMeter.segmentCount, thresholds.count)
        for (index, threshold) in thresholds.enumerated() {
            var meter = SpeedMeter()
            meter.update(download: threshold - 1, upload: threshold)
            XCTAssertEqual(meter.download, index)
            XCTAssertEqual(meter.upload, index + 1)
            meter.update(download: threshold, upload: 0)
            XCTAssertEqual(meter.download, index + 1)
            XCTAssertEqual(meter.upload, 0)
        }
        var meter = SpeedMeter()
        meter.update(download: .max, upload: -1)
        XCTAssertEqual(meter.download, 5)
        XCTAssertEqual(meter.upload, 0)
        meter.update(download: 0, upload: .max)
        XCTAssertEqual(meter.download, 0)
        XCTAssertEqual(meter.upload, 5)
    }
    
    func testSpeedMeterReleaseDoesNotFlickerOrDelayIdle() {
        for (index, threshold) in [Int64(10_000), 100_000, 1_000_000, 10_000_000].enumerated() {
            var meter = SpeedMeter()
            meter.update(download: threshold, upload: 0)
            let release = threshold - threshold / 10
            meter.update(download: release, upload: release)
            XCTAssertEqual(meter.download, index + 2)
            XCTAssertEqual(meter.upload, index + 1)
            meter.update(download: release - 1, upload: threshold)
            XCTAssertEqual(meter.download, index + 1)
            XCTAssertEqual(meter.upload, index + 2)
            meter.update(download: 0, upload: 0)
            XCTAssertEqual(meter.download, 0)
            XCTAssertEqual(meter.upload, 0)
        }
    }
}

// MARK: - Widget controls and drawing

@MainActor
private func popUp(_ view: NSView, option: String) -> NSPopUpButton? {
    if let button = view as? NSPopUpButton, button.itemArray.contains(where: { $0.representedObject as? String == option }) {
        return button
    }
    for child in view.subviews {
        if let match = popUp(child, option: option) { return match }
    }
    return nil
}

@MainActor
private func select(_ option: String, in button: NSPopUpButton) throws {
    let index = try XCTUnwrap(button.itemArray.firstIndex { $0.representedObject as? String == option })
    button.selectItem(at: index)
    XCTAssertTrue(button.sendAction(button.action, to: button.target))
}

@MainActor
private func drawStack(_ widget: StackWidget, values: [Stack_t], in context: NSGraphicsContext) async {
    widget.setValues(values)
    // Wait for the ordered snapshot and any previous frame resize on the main queue.
    await withCheckedContinuation { continuation in
        DispatchQueue.main.async { continuation.resume() }
    }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    context.cgContext.clear(context.cgContext.boundingBoxOfClipPath)
    widget.draw(widget.bounds)
}

extension KitTests {
    @MainActor
    func testBalancedSensorModeIsOptInAndRestoresOrdinarySettings() throws {
        let title = "SensorModeTest-\(UUID().uuidString)"
        let prefix = "\(title)_sensors_"
        let store = Store.shared
        defer {
            for key in ["mode", "alignment", "size", "monospacedFont"] {
                store.remove(prefix + key)
            }
        }
        store.set(key: prefix + "size", value: true)
        store.set(key: prefix + "monospacedFont", value: false)
        let config: NSDictionary = ["Balanced display": true]
        let widget = StackWidget(title: title, config: config)
        let controls = widget.settings()
        let mode = try XCTUnwrap(popUp(controls, option: "balanced"))
        let alignment = try XCTUnwrap(popUp(controls, option: "right"))
        XCTAssertEqual(mode.itemArray.compactMap { $0.representedObject as? String }, ["automatic", "oneRow", "twoRows", "balanced"])
        XCTAssertEqual(mode.selectedItem?.representedObject as? String, "automatic")
        try select("right", in: alignment)
        try select("balanced", in: mode)
        XCTAssertTrue(alignment.isHiddenOrHasHiddenAncestor)
        
        let reopened = StackWidget(title: title, config: config)
        XCTAssertEqual(reopened.frame.width, 26)
        XCTAssertEqual(popUp(reopened.settings(), option: "balanced")?.selectedItem?.representedObject as? String, "balanced")
        // Clock and Bluetooth use the same stack class but must not load or offer this mode.
        let ordinary = StackWidget(title: title, config: nil).settings()
        XCTAssertNil(popUp(ordinary, option: "balanced"))
        XCTAssertEqual(popUp(ordinary, option: "automatic")?.selectedItem?.representedObject as? String, "automatic")
        
        try select("twoRows", in: mode)
        XCTAssertFalse(alignment.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(alignment.selectedItem?.representedObject as? String, "right")
        XCTAssertEqual(store.string(key: prefix + "mode", defaultValue: ""), "twoRows")
        XCTAssertEqual(store.string(key: prefix + "alignment", defaultValue: ""), "right")
        XCTAssertTrue(store.bool(key: prefix + "size", defaultValue: false))
        XCTAssertFalse(store.bool(key: prefix + "monospacedFont", defaultValue: true))
    }
    
    @MainActor
    func testBalancedSensorRoundTripKeepsOrdinaryShrinkToleranceSeparate() async throws {
        let title = "SensorWidthTest-\(UUID().uuidString)"
        defer { Store.shared.remove("\(title)_sensors_mode") }
        let widget = StackWidget(title: title, config: ["Balanced display": true])
        let controls = widget.settings()
        let mode = try XCTUnwrap(popUp(controls, option: "balanced"))
        let image = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: Int(widget.bounds.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32
        ))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: image))
        let values = [Stack_t(key: title, value: "11°")]
        await drawStack(widget, values: values, in: context)
        let original = widget.shadowSize.width
        try select("balanced", in: mode)
        await drawStack(widget, values: values, in: context)
        XCTAssertEqual(widget.shadowSize.width, 26)
        try select("automatic", in: mode)
        await drawStack(widget, values: values, in: context)
        XCTAssertEqual(widget.shadowSize.width, original)
    }
    
    @MainActor
    func testBalancedSensorPairsKeepTheirUnitsAndNeighborStill() async throws {
        let title = "SensorPairsTest-\(UUID().uuidString)"
        let prefix = "\(title)_sensors_"
        let store = Store.shared
        let keys = (0..<4).map { "\(title)-\($0)" }
        for (i, key) in keys.enumerated() { store.set(key: "stack_\(key)_index", value: i) }
        store.set(key: prefix + "mode", value: "balanced")
        store.set(key: prefix + "size", value: true)
        store.set(key: prefix + "alignment", value: "right")
        defer {
            for key in keys { store.remove("stack_\(key)_index") }
            for key in ["mode", "size", "alignment"] { store.remove(prefix + key) }
        }
        let widget = StackWidget(title: title, config: ["Balanced display": true])
        let height = Int(widget.bounds.height)
        for scale in [1, 2] {
            let image = try XCTUnwrap(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 96 * scale, pixelsHigh: height * scale,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32
            ))
            let pixels = try XCTUnwrap(image.bitmapData)
            let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: image))
            context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            func render(_ values: [String]) async {
                let readings = zip(keys, values).map { Stack_t(key: $0, value: $1) }
                await drawStack(widget, values: readings, in: context)
            }
            func columns(_ range: Range<Int>) -> Data {
                var data = Data()
                for y in 0..<image.pixelsHigh {
                    data.append(pixels + y * image.bytesPerRow + range.lowerBound * scale * 4, count: range.count * scale * 4)
                }
                return data
            }
            
            await render([])
            XCTAssertEqual(widget.shadowSize.width, 26)
            await render(["18W", "58°", "12W", "42°"])
            let units = columns(16..<26)
            let neighbor = columns(26..<52)
            XCTAssertTrue(units.contains { $0 != 0 })
            XCTAssertTrue(neighbor.contains { $0 != 0 })
            for (power, temperature) in [("0.0W", "9°"), ("9.9W", "35°"), ("10W", "99°"), ("99W", "100°"), ("100W", "108°"), ("999W", "248°")] {
                await render([power, temperature, "12W", "42°"])
                XCTAssertEqual(widget.shadowSize.width, 52)
                XCTAssertEqual(columns(16..<26), units, power)
                XCTAssertEqual(columns(26..<52), neighbor, power)
                XCTAssertFalse(columns(52..<96).contains { $0 != 0 })
            }
            await render(["100Wh", "1000W", "12W", "42°"])
            let width = Int(widget.shadowSize.width)
            XCTAssertGreaterThan(width, 52)
            XCTAssertEqual(columns((width - 26)..<width), neighbor)
            await render(["18W", "58°", "12W"])
            XCTAssertEqual(widget.shadowSize.width, 52)
            XCTAssertTrue(columns(26..<52).contains { $0 != 0 })
            await render(["18W"])
            XCTAssertEqual(widget.shadowSize.width, 26)
        }
    }
    
    @MainActor
    func testSpeedMeterModeKeepsWidthAndRestoresTextSettings() throws {
        let title = "MeterTest-\(UUID().uuidString)"
        let prefix = "\(title)_speed_"
        let store = Store.shared
        defer {
            for key in ["meter", "mode", "icon", "stableTextSlot", "displayValue"] {
                store.remove(prefix + key)
            }
        }
        store.set(key: prefix + "icon", value: "none")
        store.set(key: prefix + "stableTextSlot", value: true)
        let config: NSDictionary = ["Bidirectional meter": true]
        let widget = SpeedWidget(title: title, config: config)
        let controls = widget.settings()
        let mode = try XCTUnwrap(popUp(controls, option: "meter"))
        XCTAssertEqual(mode.selectedItem?.representedObject as? String, "twoRows")
        XCTAssertNil(popUp(SpeedWidget(title: title, config: nil).settings(), option: "meter"))
        let image = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 128, pixelsHigh: Int(widget.bounds.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: image))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        defer { NSGraphicsContext.restoreGraphicsState() }
        widget.draw(widget.bounds)
        let textWidth = widget.shadowSize.width
        XCTAssertGreaterThan(textWidth, 16)
        try select("meter", in: mode)
        for rate: Int64 in [0, 1, 10_000, 100_000, 1_000_000, 10_000_000, .max, .min] {
            widget.setValue(input: rate, output: rate == 0 ? .max : 0)
            widget.draw(widget.bounds)
            XCTAssertEqual(widget.shadowSize.width, 16)
        }
        let direction = try XCTUnwrap(popUp(controls, option: "io"))
        for (order, activeX, idleX) in [("oi", 12, 3), ("io", 3, 12)] {
            try select(order, in: direction)
            context.cgContext.clear(CGRect(origin: .zero, size: image.size))
            widget.draw(widget.bounds)
            // The bitmap counts from the top. An odd extra row sits above the meter.
            let y = (image.pixelsHigh + 1) / 2
            XCTAssertGreaterThan(try XCTUnwrap(image.colorAt(x: activeX, y: y)).alphaComponent, 0.9)
            let idleAlpha = try XCTUnwrap(image.colorAt(x: idleX, y: y - 1)).alphaComponent
            XCTAssertGreaterThan(idleAlpha, 0.1)
            XCTAssertLessThan(idleAlpha, 0.3)
            XCTAssertEqual(try XCTUnwrap(image.colorAt(x: 16, y: y)).alphaComponent, 0)
        }
        let reopened = SpeedWidget(title: title, config: config)
        reopened.draw(reopened.bounds)
        XCTAssertEqual(reopened.shadowSize.width, 16)
        try select("twoRows", in: mode)
        widget.setValue(input: 0, output: 0)
        widget.draw(widget.bounds)
        XCTAssertEqual(widget.shadowSize.width, textWidth)
        XCTAssertEqual(store.string(key: prefix + "icon", defaultValue: ""), "none")
        XCTAssertTrue(store.bool(key: prefix + "stableTextSlot", defaultValue: false))
        try select("meter", in: mode)
        try select("i", in: direction)
        XCTAssertFalse(mode.isEnabled)
        XCTAssertEqual(mode.selectedItem?.representedObject as? String, "oneRow")
        XCTAssertFalse(store.bool(key: prefix + "meter", defaultValue: true))
    }
    
    @MainActor
    func testSpeedThreeDigitModeIsIndependentAndSupportsSingleDirections() throws {
        let title = "SpeedModeTest-\(UUID().uuidString)"
        let prefix = "\(title)_speed_"
        let store = Store.shared
        defer {
            for key in ["meter", "threeDigit", "mode", "value", "units", "stableTextSlot", "valueAlignment", "displayValue"] {
                store.remove(prefix + key)
            }
            store.remove(title + "_speedUnit")
        }
        store.set(key: title + "_speedUnit", value: "MB")
        store.set(key: prefix + "mode", value: "twoRows")
        store.set(key: prefix + "valueAlignment", value: "right")
        for key in ["value", "units", "stableTextSlot"] {
            store.set(key: prefix + key, value: false)
        }
        let config: NSDictionary = ["Bidirectional meter": true, "Three-digit display": true]
        let widget = SpeedWidget(title: title, config: config)
        let controls = widget.settings()
        let mode = try XCTUnwrap(popUp(controls, option: "threeDigit"))
        let direction = try XCTUnwrap(popUp(controls, option: "io"))
        let alignment = try XCTUnwrap(popUp(controls, option: "center"))
        XCTAssertEqual(mode.itemArray.compactMap { $0.representedObject as? String }, ["oneRow", "twoRows", "threeDigit", "meter"])
        try select("threeDigit", in: mode)
        XCTAssertTrue(alignment.isHiddenOrHasHiddenAncestor)
        XCTAssertNil(popUp(SpeedWidget(title: title, config: nil).settings(), option: "threeDigit"))
        for option in ["i", "o"] {
            try select(option, in: direction)
            XCTAssertTrue(mode.isEnabled)
            XCTAssertEqual(mode.itemArray.filter(\.isEnabled).compactMap { $0.representedObject as? String }, ["oneRow", "threeDigit"])
            let reopened = SpeedWidget(title: title, config: config)
            XCTAssertEqual(reopened.frame.width, 39)
            let selection = popUp(reopened.settings(), option: "threeDigit")?.selectedItem?.representedObject as? String
            XCTAssertEqual(selection, "threeDigit")
            XCTAssertEqual(store.string(key: prefix + "mode", defaultValue: ""), "twoRows")
        }
        try select("io", in: direction)
        XCTAssertTrue(mode.itemArray.allSatisfy(\.isEnabled))
        try select("meter", in: mode)
        XCTAssertFalse(store.bool(key: prefix + "threeDigit", defaultValue: true))
        try select("threeDigit", in: mode)
        XCTAssertFalse(store.bool(key: prefix + "meter", defaultValue: true))
        try select("twoRows", in: mode)
        XCTAssertFalse(alignment.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(alignment.selectedItem?.representedObject as? String, "right")
        XCTAssertEqual(store.string(key: title + "_speedUnit", defaultValue: ""), "MB")
        for key in ["value", "units", "stableTextSlot", "threeDigit", "meter"] {
            XCTAssertFalse(store.bool(key: prefix + key, defaultValue: true), key)
        }
    }
    
    @MainActor
    func testSpeedThreeDigitRowsKeepTheirTextAndSymbolColumns() throws {
        let title = "SpeedRowsTest-\(UUID().uuidString)"
        let prefix = "\(title)_speed_"
        let store = Store.shared
        defer {
            for key in ["threeDigit", "icon", "iconColor", "iconAlignment", "displayValue", "value", "units"] {
                store.remove(prefix + key)
            }
            store.remove(title + "_speedUnit")
        }
        store.set(key: title + "_speedUnit", value: "MB")
        store.set(key: prefix + "value", value: false)
        store.set(key: prefix + "units", value: false)
        store.set(key: prefix + "threeDigit", value: true)
        store.set(key: prefix + "iconColor", value: "constant")
        let config: NSDictionary = ["Three-digit display": true, "Symbols": ["Input": "D", "Output": "U"]]
        let widget = SpeedWidget(title: title, config: config)
        let controls = widget.settings()
        let direction = try XCTUnwrap(popUp(controls, option: "oi"))
        let symbol = try XCTUnwrap(popUp(controls, option: "dots"))
        let alignment = try XCTUnwrap(popUp(controls, option: "left"))
        let textWidth = 32
        let symbolWidth = 7
        let canvasWidth = textWidth + symbolWidth + 2
        let image = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: canvasWidth * 2, pixelsHigh: Int(widget.bounds.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32
        ))
        let pixels = try XCTUnwrap(image.bitmapData)
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: image))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        defer { NSGraphicsContext.restoreGraphicsState() }
        context.cgContext.scaleBy(x: 2, y: 2)
        func draw() {
            context.cgContext.clear(CGRect(x: 0, y: 0, width: CGFloat(canvasWidth), height: widget.bounds.height))
            widget.draw(widget.bounds)
        }
        // Compare the two text regions with symbol-free reference rows
        // from this same system font, not OS-specific golden screenshots.
        func text(_ x: Int, row: Int) -> Data {
            var data = Data()
            let height = image.pixelsHigh / 2
            for y in 0..<height {
                data.append(pixels + (y + row * height) * image.bytesPerRow + x * 8, count: textWidth * 8)
            }
            return data
        }
        try select("none", in: symbol)
        XCTAssertEqual(SpeedWidget(title: title, config: config).frame.width, CGFloat(textWidth))
        draw()
        let missing = text(0, row: 0)
        let values: [Int64] = [0, 1, 10_800_333, 110_592, 1_034_240]
        var reference = [Int64: [Data]]()
        for value in values {
            widget.setValue(input: value, output: value)
            draw()
            reference[value] = [text(0, row: 0), text(0, row: 1)]
        }
        XCTAssertEqual(Set(reference.values.map { $0[0] }).count, values.count)
        XCTAssertNotEqual(missing, reference[0]?[0])
        widget.setValue(input: 0, output: 0, available: false)
        draw()
        XCTAssertEqual(text(0, row: 0), missing)
        for order in ["oi", "io"] {
            try select(order, in: direction)
            for icon in ["none", "dots", "arrows", "chars"] {
                try select(icon, in: symbol)
                for side in (icon == "none" ? ["none"] : ["left", "right"]) {
                    if side != "none" { try select(side, in: alignment) }
                    let x = side == "left" ? symbolWidth : 0
                    let expectedWidth = CGFloat(icon == "none" ? textWidth : textWidth + symbolWidth)
                    for upload in values {
                        for download in values {
                            widget.setValue(input: download, output: upload)
                            draw()
                            let label = "\(order) \(icon) \(side) ↑\(upload) ↓\(download)"
                            XCTAssertEqual(widget.shadowSize.width, expectedWidth, label)
                            XCTAssertEqual(text(x, row: 0), reference[order == "oi" ? upload : download]?[0], label)
                            XCTAssertEqual(text(x, row: 1), reference[order == "oi" ? download : upload]?[1], label)
                        }
                    }
                    if icon == "dots" {
                        let iconX = side == "left" ? 0 : textWidth + 1
                        let center = (iconX + 3) * 2
                        let top = try XCTUnwrap(image.colorAt(x: center, y: image.pixelsHigh / 4))
                        let bottom = try XCTUnwrap(image.colorAt(x: center, y: image.pixelsHigh * 3 / 4))
                        XCTAssertGreaterThan(top.alphaComponent, 0.9)
                        XCTAssertGreaterThan(bottom.alphaComponent, 0.9)
                        XCTAssertEqual(top.redComponent > top.blueComponent, order == "oi")
                        XCTAssertEqual(bottom.redComponent > bottom.blueComponent, order == "io")
                    }
                }
            }
        }
    }
    
    @MainActor
    func testSpeedThreeDigitKeepsUnitAndUnchangedLastDigitStill() throws {
        let title = "SpeedColumnsTest-\(UUID().uuidString)"
        let key = title + "_speed_threeDigit"
        Store.shared.set(key: key, value: true)
        defer { Store.shared.remove(key) }
        let widget = SpeedWidget(title: title, config: ["Three-digit display": true, "Icon": "none"])
        XCTAssertEqual(widget.frame.width, 32)
        
        for scale in [1, 2] {
            let image = try XCTUnwrap(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 34 * scale, pixelsHigh: Int(widget.bounds.height) * scale,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32
            ))
            let pixels = try XCTUnwrap(image.bitmapData)
            let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: image))
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = context
            context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            func render(_ bytes: Int64) {
                widget.setValue(input: bytes, output: bytes)
                context.cgContext.clear(CGRect(x: 0, y: 0, width: 34, height: widget.bounds.height))
                widget.draw(widget.bounds)
                XCTAssertEqual(widget.shadowSize.width, 32)
            }
            func columns(_ range: Range<Int>) -> Data {
                var data = Data()
                for y in 0..<image.pixelsHigh {
                    data.append(pixels + y * image.bytesPerRow + range.lowerBound * 4, count: range.count * 4)
                }
                return data
            }
            
            // Only compare whole pixels on either side of the unit boundary.
            let unitStart = 22.5 * CGFloat(scale)
            let unit = Int(ceil(unitStart))..<(32 * scale)
            let lastDigit = (17 * scale)..<Int(floor(unitStart))
            render(1_024)
            let kilo = columns(unit)
            XCTAssertTrue(kilo.contains { $0 != 0 })
            for rate: Int64 in [10_234, 10_235, 102_348, 102_349, 1_023_487, 1_023_488, 1_048_575] {
                render(rate)
                XCTAssertEqual(columns(unit), kilo, "\(scale)x: \(rate) B/s")
            }
            var digits = [Int: Data]()
            for value in 1_000...1_023 {
                render(Int64(value) * 1_024)
                let digit = value % 10
                let glyph = columns(lastDigit)
                if let reference = digits[digit] {
                    XCTAssertEqual(glyph, reference, "\(scale)x: last digit of \(value)K")
                } else {
                    digits[digit] = glyph
                }
                XCTAssertEqual(columns(unit), kilo)
            }
            XCTAssertEqual(Set(digits.values).count, 10)
            render(1_048_576)
            XCTAssertNotEqual(columns(unit), kilo)
            XCTAssertFalse(columns((32 * scale)..<(34 * scale)).contains { $0 != 0 })
        }
    }
}

// MARK: - App capabilities

extension KitTests {
    func testAppCapabilitiesTeamIdentifier() throws {
        XCTAssertEqual(AppCapabilities.validTeamIdentifier("ABCDE12345"), "ABCDE12345")
        XCTAssertEqual(AppCapabilities.validTeamIdentifier("a1B2c3D4e5"), "a1B2c3D4e5")
        XCTAssertNil(AppCapabilities.validTeamIdentifier(nil))
        XCTAssertNil(AppCapabilities.validTeamIdentifier(""))
        XCTAssertNil(AppCapabilities.validTeamIdentifier("$(DEVELOPMENT_TEAM)"))
        XCTAssertNil(AppCapabilities.validTeamIdentifier("ABCDE1234"))
        XCTAssertNil(AppCapabilities.validTeamIdentifier("ABCDE123456"))
        XCTAssertNil(AppCapabilities.validTeamIdentifier("ABCDE-1234"))
        XCTAssertNil(AppCapabilities.validTeamIdentifier("ABCDE 1234"))
        XCTAssertNil(AppCapabilities.appGroupIdentifier(teamID: nil))
        XCTAssertNil(AppCapabilities.appGroupIdentifier(teamID: "ABCDE1234"))
        XCTAssertEqual(AppCapabilities.appGroupIdentifier(teamID: "ABCDE12345"), "ABCDE12345.com.dpcau.monilite.widgets")
        XCTAssertNil(AppCapabilities.appGroupDefaults(teamID: nil))
        XCTAssertNil(AppCapabilities.appGroupDefaults(teamID: ""))
    }
    func testAppCapabilitiesDesktopWidgetsAvailability() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent("MoniLiteCapabilities-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        let extensionURL = root.appendingPathComponent(AppCapabilities.widgetsExtensionRelativePath, isDirectory: true)
        try fileManager.createDirectory(at: extensionURL, withIntermediateDirectories: true)
        XCTAssertTrue(AppCapabilities.isDesktopWidgetsAvailable(teamID: "ABCDE12345", bundleURL: root))
        XCTAssertFalse(AppCapabilities.isDesktopWidgetsAvailable(teamID: "", bundleURL: root))
        XCTAssertFalse(AppCapabilities.isDesktopWidgetsAvailable(teamID: "$(DEVELOPMENT_TEAM)", bundleURL: root))
        try fileManager.removeItem(at: extensionURL)
        XCTAssertFalse(AppCapabilities.isDesktopWidgetsAvailable(teamID: "ABCDE12345", bundleURL: root))
    }
    func testAppCapabilitiesSMCHelperRequiresTeamBindingAndAssets() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent("MoniLiteCapabilities-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        let helperURL = root.appendingPathComponent("Contents/Library/LaunchServices/\(AppCapabilities.smcHelperIdentifier)")
        let smcURL = root.appendingPathComponent("Contents/Resources/smc")
        try fileManager.createDirectory(at: helperURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: smcURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        XCTAssertTrue(fileManager.createFile(atPath: helperURL.path, contents: Data()))
        XCTAssertTrue(fileManager.createFile(atPath: smcURL.path, contents: Data()))
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helperURL.path)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: smcURL.path)
        let team = "ABCDE12345"
        let requirement = "anchor apple generic and identifier \"\(AppCapabilities.smcHelperIdentifier)\" and certificate leaf[subject.OU] = \"\(team)\""
        let info: [String: Any] = [
            "TeamId": team,
            "SMPrivilegedExecutables": [AppCapabilities.smcHelperIdentifier: requirement]
        ]
        XCTAssertTrue(AppCapabilities.isSMCHelperAvailable(teamID: team, bundleInfo: info, bundleURL: root))
        XCTAssertFalse(AppCapabilities.isSMCHelperAvailable(teamID: "$(DEVELOPMENT_TEAM)", bundleInfo: info, bundleURL: root))
        XCTAssertFalse(AppCapabilities.isSMCHelperAvailable(teamID: team, bundleInfo: ["TeamId": team], bundleURL: root))
        let wrongInfo: [String: Any] = [
            "TeamId": team,
            "SMPrivilegedExecutables": [AppCapabilities.smcHelperIdentifier: requirement.replacingOccurrences(of: team, with: "ZZZZZ99999")]
        ]
        XCTAssertFalse(AppCapabilities.isSMCHelperAvailable(teamID: team, bundleInfo: wrongInfo, bundleURL: root))
        try fileManager.removeItem(at: helperURL)
        XCTAssertFalse(AppCapabilities.isSMCHelperAvailable(teamID: team, bundleInfo: info, bundleURL: root))
    }
    @MainActor
    func testMenuBarIconTemplateAndBundleAssets() throws {
        let icon = AppIcon()
        XCTAssertNotNil(icon.image)
        XCTAssertEqual(icon.image?.isTemplate, true)
        let resourceURL = try XCTUnwrap(Bundle.main.resourceURL)
        for (name, size) in [("MenuBarIcon.png", 16), ("MenuBarIcon@2x.png", 32)] {
            let data = try Data(contentsOf: resourceURL.appendingPathComponent(name))
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data), name)
            XCTAssertEqual(bitmap.pixelsWide, size, name)
            XCTAssertEqual(bitmap.pixelsHigh, size, name)
            var visiblePixels = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 {
                    visiblePixels += 1
                }
            }
            XCTAssertGreaterThan(visiblePixels, 0, "\(name) should contain a visible glyph")
            XCTAssertLessThan(visiblePixels, (bitmap.pixelsWide * bitmap.pixelsHigh) / 2, "\(name) should have a transparent background")
        }
    }
}
