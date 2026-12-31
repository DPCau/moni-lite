//
//  BalancedSensors.swift
//  Kit
//

import AppKit
import CoreText

/// A pair of sensor readings shares one unit anchor. The column includes its own insets.
internal enum BalancedSensorRenderer {
    static let columnWidth: CGFloat = 26
    private static let inset: CGFloat = 1.625
    private static let numberWidth: CGFloat = 13.5
    private static let decimalStep: CGFloat = 7.5
    private static let tripleStep: CGFloat = 4.5625
    private static let digitFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .light)
    private static let symbolFont = NSFont.systemFont(ofSize: 10, weight: .light)
    private static let leftAligned: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.alignment = .left
        return style
    }()
    private static let units: [Character: NSAttributedString] = ["W": label("W", symbolFont), "°": label("°", symbolFont)]
    private static let point = label(".", symbolFont)
    private static let decimal = Digits(width: 90, maxAdvance: numberWidth - decimalStep)
    private static let triple = Digits(width: 58, maxAdvance: 4.75, fallbackAdvance: numberWidth - 2 * tripleStep)
    
    private static func label(_ text: String, _ font: NSFont) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.textColor, .paragraphStyle: self.leftAligned])
    }
    
    /// Use the system font's width axis rather than reducing the point size.
    /// Some older fonts ignore the axis. In that case fit only the digit, never its unit or decimal point.
    private struct Digits {
        let glyphs: [Character: NSAttributedString]
        let scale: CGFloat
        
        init(width: Int, maxAdvance: CGFloat, fallbackAdvance: CGFloat? = nil) {
            let variation = NSFontDescriptor.AttributeName(kCTFontVariationAttribute as String)
            let widthAxis = NSNumber(value: 0x77647468) // 'wdth'
            let descriptor = digitFont.fontDescriptor.addingAttributes([variation: [widthAxis: NSNumber(value: width)]])
            let font = NSFont(descriptor: descriptor, size: digitFont.pointSize) ?? digitFont
            self.glyphs = Dictionary(uniqueKeysWithValues: "0123456789".map { ($0, label(String($0), font)) })
            let widest = self.glyphs.values.map {
                CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString($0), nil, nil, nil))
            }.max() ?? 0
            // Native narrow glyphs have side bearings. On fallback, fit even the final advance in the number slot.
            self.scale = widest > maxAdvance ? (fallbackAdvance ?? maxAdvance) / widest : 1
        }
        
        func draw(_ digit: Character, in rect: CGRect, context: CGContext) {
            guard self.scale < 1 else {
                self.glyphs[digit]?.draw(with: rect)
                return
            }
            context.saveGState()
            context.translateBy(x: rect.minX, y: rect.minY)
            context.scaleBy(x: self.scale, y: 1)
            self.glyphs[digit]?.draw(with: CGRect(origin: .zero, size: rect.size))
            context.restoreGState()
        }
    }
    
    static func draw(top: String, bottom: String?, x: CGFloat, height: CGFloat) -> CGFloat {
        guard let context = NSGraphicsContext.current?.cgContext, height > 0 else { return self.columnWidth }
        let textMatrix = context.textMatrix
        defer { context.textMatrix = textMatrix }
        
        // Snap the column as a whole, not the individual glyphs. A preceding widget can end on a half point.
        var origin = context.convertToDeviceSpace(CGPoint(x: x, y: 0))
        origin.x.round()
        let left = context.convertToUserSpace(origin).x + self.inset
        let lineHeight = height / 2
        let rect = CGRect(x: left, y: 1, width: self.columnWidth - self.inset, height: lineHeight)
        let topRect = rect.offsetBy(dx: 0, dy: bottom == nil ? lineHeight / 2 : lineHeight)
        let topWidth = self.drawRow(top, in: topRect, context: context)
        guard let bottom else { return topWidth }
        return max(topWidth, self.drawRow(bottom, in: rect, context: context))
    }
    
    private static func drawRow(_ value: String, in rect: CGRect, context: CGContext) -> CGFloat {
        // Keep the sensor's original formatting and precision. Other units, signs and longer values
        // use their measured width so a mixed pair never clips or moves the next column on top of it.
        func naturalWidth() -> CGFloat {
            let text = self.label(value, self.digitFont)
            let width = max(self.columnWidth, ceil(text.size().width + 2 * self.inset))
            text.draw(with: CGRect(x: rect.minX, y: rect.minY, width: width - self.inset, height: rect.height))
            return width
        }
        
        guard let suffix = value.last, let unit = self.units[suffix] else { return naturalWidth() }
        let number = value.dropLast()
        let digits = Array(number)
        func isDigit(_ c: Character) -> Bool { c.isASCII && c.isNumber }
        if digits.count == 3 && digits[1] == "." && isDigit(digits[0]) && isDigit(digits[2]) {
            self.decimal.draw(digits[0], in: rect, context: context)
            self.point.draw(with: rect.offsetBy(dx: 5.3, dy: 0))
            self.decimal.draw(digits[2], in: rect.offsetBy(dx: self.decimalStep, dy: 0), context: context)
        } else if (1...3).contains(digits.count) && digits.allSatisfy(isDigit) {
            if digits.count == 3 {
                // The narrowed font has unequal advances; pin each position independently.
                for (index, digit) in digits.enumerated() {
                    self.triple.draw(digit, in: rect.offsetBy(dx: CGFloat(index) * self.tripleStep, dy: 0), context: context)
                }
            } else {
                self.label(String(number), self.digitFont).draw(with: rect)
            }
        } else {
            return naturalWidth()
        }
        unit.draw(with: rect.offsetBy(dx: self.numberWidth, dy: 0))
        return self.columnWidth
    }
}
