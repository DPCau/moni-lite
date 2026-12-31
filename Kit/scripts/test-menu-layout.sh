#!/usr/bin/env bash
# Pure Swift menu-bar layout regression checks for Command Line Tools.
set -euo pipefail

kit_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
swiftc_path="$(xcrun --find swiftc)"
tmp_base="${TMPDIR:-/tmp}"
sandbox="$(mktemp -d "${tmp_base%/}/monilite-menu-layout.XXXXXX")"
trap '/bin/rm -rfx "$sandbox"' EXIT
mkdir -p "$sandbox/tmp" "$sandbox/module-cache"
export TMPDIR="$sandbox/tmp" CLANG_MODULE_CACHE_PATH="$sandbox/module-cache" SWIFT_MODULECACHE_PATH="$sandbox/module-cache"

swift_flags=(-swift-version 5 -target "$(uname -m)-apple-macos12.0" -sdk "$(xcrun --show-sdk-path)")
# Hide only a duplicate SwiftBridging definition in the selected CLT installation.
clt_swift="/Library/Developer/CommandLineTools/usr/include/swift"
if [[ "$swiftc_path" == /Library/Developer/CommandLineTools/* \
      && -f "$clt_swift/module.modulemap" && -f "$clt_swift/bridging.modulemap" ]] \
   && grep -q '^module SwiftBridging {' "$clt_swift/module.modulemap" \
   && cmp -s <(sed '/^\/\//d' "$clt_swift/module.modulemap") <(sed '/^\/\//d' "$clt_swift/bridging.modulemap"); then
    touch "$sandbox/empty.modulemap"
    cat > "$sandbox/overlay.yaml" <<EOF
{"version":0,"overlay-relative":true,"roots":[{"type":"file","name":"$clt_swift/module.modulemap","external-contents":"empty.modulemap"}]}
EOF
    swift_flags+=(-vfsoverlay "$sandbox/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$sandbox/overlay.yaml")
fi

cat > "$sandbox/main.swift" <<'SWIFT'
import CoreGraphics
import Darwin

func check(_ condition: Bool, _ context: String, line: Int = #line) {
    if !condition {
        fputs("FAIL main.swift:\(line) \(context)\n", stderr)
        exit(1)
    }
}

func checkColumns(_ row: CombinedModulesLayout, _ natural: [CGFloat], _ minimum: [CGFloat], _ context: String) {
    check(row.modules.count == natural.count, context)
    var end: CGFloat = 0
    for (i, item) in row.modules.enumerated() {
        let column = item.columnFrame, content = item.contentFrame
        let label = "\(context) column \(i): \(column), content \(content)"
        check(column.minX >= end && column.maxX <= row.totalWidth, label)
        check(column.width >= minimum[i] && content.width == natural[i], label)
        check(content.minX >= column.minX && content.maxX <= column.maxX && content.midX == column.midX, label)
        check(row.moduleIndex(atX: column.minX) == i && row.moduleIndex(atX: column.maxX.nextDown) == i, label)
        end = column.maxX
    }
}

let fit = CombinedMinimumWidth.width(mode: .fit, customWidth: 64)
check(fit == 1 && CombinedMinimumWidth.customRange == 1...320, "width policy")
for width in 1...320 {
    let single = MenuBarLayout.layout(naturalWidths: [72], widgetWidths: [CGFloat(width)], moduleWidth: 0, merged: true)
    check(single.totalWidth == CGFloat(max(72, width)), "single widget=\(width) total=\(single.totalWidth)")
}

// Only automatic widgets contribute outside margins and half of each adjacent gap.
let samples: [(natural: [CGFloat], widgets: [CGFloat], margins: CGFloat)] = [
    ([23], [0], 4), ([19.5, 37, 12], [0, 48, 0], 6),
    ([60, 30], [fit, 25], 0), ([200, 180], [0, 0], 6)
]
for merged in [false, true] {
    let empty = MenuBarLayout.layout(naturalWidths: [], widgetWidths: [], moduleWidth: 320, merged: merged)
    check(empty.totalWidth == 0 && empty.moduleIndex(atX: 0) == nil, "empty module")
    for (natural, widgets, margins) in samples {
        let minimum = zip(natural, widgets).map { max($0, $1) }
        let base = minimum.reduce(0, +)
        func layout(_ width: CGFloat) -> CombinedModulesLayout {
            MenuBarLayout.layout(naturalWidths: natural, widgetWidths: widgets, moduleWidth: width, merged: merged)
        }
        let automatic = layout(0)
        let mode = "merged=\(merged) natural=\(natural) widgets=\(widgets)"
        checkColumns(automatic, natural, minimum, mode)
        check(automatic.modules.map(\.columnFrame.width) == minimum, mode)
        let expected = base + (merged ? margins : 0)
        check(automatic.totalWidth == expected, "\(mode) auto=\(automatic.totalWidth) expected=\(expected)")
        if merged && margins > 0 { check(layout(fit).totalWidth < automatic.totalWidth, mode) }
        for width in 1...320 {
            let row = layout(CGFloat(width))
            let context = "\(mode) target=\(width) total=\(row.totalWidth)"
            check(row.totalWidth == max(base, CGFloat(width)), context)
            checkColumns(row, natural, minimum, context)
            if !merged {
                check(row.modules.reduce(0) { $0 + $1.columnFrame.width } == row.totalWidth, context)
            }
        }
    }
}

// Alignment only moves content inside its existing column; widths and clicks stay put.
for merged in [false, true] {
    for target: CGFloat in [0, 120] {
        let base = MenuBarLayout.layout(naturalWidths: [23, 20, 27], widgetWidths: [30, 40, 50], moduleWidth: target, merged: merged)
        let row = MenuBarLayout.layout(naturalWidths: [23, 20, 27], widgetWidths: [30, 40, 50], alignments: [.left, .center, .right], moduleWidth: target, merged: merged)
        check(row.totalWidth == base.totalWidth && row.modules.map(\.columnFrame) == base.modules.map(\.columnFrame), "alignment geometry")
        check(row.modules[0].contentFrame.minX == row.modules[0].columnFrame.minX, "left")
        check(row.modules[1].contentFrame.midX == row.modules[1].columnFrame.midX, "center")
        check(row.modules[2].contentFrame.maxX == row.modules[2].columnFrame.maxX, "right")
        for item in row.modules {
            check(row.moduleIndex(atX: item.columnFrame.minX) == base.moduleIndex(atX: item.columnFrame.minX), "alignment hit")
        }
    }
}
for natural: CGFloat in [23, 29, 35] {
    let row = MenuBarLayout.layout(naturalWidths: [natural], widgetWidths: [30], alignments: [.left], moduleWidth: 0, merged: true)
    check(row.totalWidth == max(30, natural) && row.modules[0].contentFrame.minX == 0, "left anchored width \(natural)")
}

let empty = CombinedLayout.layout(naturalWidths: [], minimumWidths: [], outerPadding: 12, spacing: 3, separator: true, height: 22)
check(empty.totalWidth == 0 && empty.separators.isEmpty && empty.moduleIndex(atX: 0) == nil, "empty row")
for separator in [false, true] {
    for padding in [CGFloat(0), 5, 32] {
        let row = CombinedLayout.layout(naturalWidths: [18, 27, 36], minimumWidths: [40], outerPadding: padding,
                                        spacing: 3, separator: separator, height: 22)
        let context = "separator=\(separator) padding=\(padding)"
        checkColumns(row, [18, 27, 36], [40, 27, 36], context)
        check(row.totalWidth == 103 + 2 * padding + (separator ? 18 : 6), context)
        check(row.modules.first?.columnFrame.minX == padding && row.modules.last?.columnFrame.maxX == row.totalWidth - padding, context)
        check(row.moduleIndex(atX: 0) == 0 && row.moduleIndex(atX: row.totalWidth) == 2, context)
        check(row.separators.count == (separator ? 2 : 0), context)
        for (i, line) in row.separators.enumerated() {
            check(line == CGRect(x: row.modules[i].columnFrame.maxX + 3, y: 3, width: 1, height: 16), context)
            check(row.moduleIndex(atX: line.midX) == i, context)
        }
    }
}
print("menu layout smoke tests passed")
SWIFT

"$swiftc_path" "${swift_flags[@]}" "$kit_dir/CombinedLayout.swift" "$sandbox/main.swift" -o "$sandbox/test-menu-layout"
"$sandbox/test-menu-layout"

# Exercise the ordinary Stack width budget and the actual balanced renderer.
cat > "$sandbox/main.swift" <<'SWIFT'
import AppKit
import Darwin
let base = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .light)
var traits = base.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any] ?? [:]
traits[.width] = -0.1
let font = NSFont(descriptor: base.fontDescriptor.addingAttributes([.traits: traits]), size: 10) ?? base
func width(_ text: String, _ font: NSFont) -> CGFloat {
    NSAttributedString(string: text, attributes: [.font: font]).size().width
}
for value in ["11W", "9.9W"] {
    guard ceil(width(value, base)) + 4 <= 30 else { fatalError("\(value) exceeds 30 pt") }
}
for value in 100...999 {
    for suffix in ["W", "°"] {
        guard ceil(width("\(value)\(suffix)", font)) + 4 <= 30 else { fatalError("\(value)\(suffix) exceeds 30 pt") }
    }
}
let temperatureWidth = ceil(width("100°C", font)) + 4
print("100°C requires \(temperatureWidth) pt including insets")
print("stack font width checks passed (100...999W and °)")

for scale in [1, 2] {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 32 * scale, pixelsHigh: 18 * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32
    )!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    func columns(_ range: Range<Int>) -> Data {
        var result = Data()
        for y in 0..<bitmap.pixelsHigh {
            result.append(bitmap.bitmapData! + bitmap.bytesPerRow * y + range.lowerBound * scale * 4, count: range.count * scale * 4)
        }
        return result
    }
    func render(_ value: String) -> Data {
        context.cgContext.clear(CGRect(x: 0, y: 0, width: 32, height: 18))
        let w = BalancedSensorRenderer.draw(top: value, bottom: "35°", x: 2, height: 18)
        precondition(w == 26 && !columns(28..<32).contains { $0 != 0 }, "overflow: \(value)")
        return columns(18..<28)
    }
    let units = render("18W")
    precondition(units.contains { $0 != 0 })
    let decimals = (0..<100).map { "\($0 / 10).\($0 % 10)W" }
    let readings = decimals + (10...999).map { "\($0)W" }
    var numbers = Set<Data>()
    for value in readings {
        precondition(render(value) == units, "\(scale)x: unit drift at \(value)")
        precondition(numbers.insert(columns(2..<18)).inserted, "\(scale)x: indistinguishable digits at \(value)")
    }
    precondition(BalancedSensorRenderer.draw(top: "100Wh", bottom: "35°", x: 0, height: 18) > 26)
    print("balanced sensor checks passed (\(scale)x, \(numbers.count) distinct readings)")
}
SWIFT
"$swiftc_path" "${swift_flags[@]}" "$kit_dir/Widgets/BalancedSensors.swift" "$sandbox/main.swift" -o "$sandbox/font-check"
mkdir -p "$sandbox/home" "$sandbox/cache"
env HOME="$sandbox/home" XDG_CACHE_HOME="$sandbox/cache" "$sandbox/font-check"
