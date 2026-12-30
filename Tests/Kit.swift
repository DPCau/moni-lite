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
