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
