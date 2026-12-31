//
//  ThreeDigitSpeed.swift
//  Kit
//

import AppKit
import CoreText

internal enum ThreeDigitSpeedRenderer {
    struct Row {
        let value: SpeedTextSlot.CompactTuple
        let isInput: Bool
        let symbol: String
        let valueColor: NSColor
        let iconColor: NSColor
    }
    
    private static let textWidth: CGFloat = 32
    private static let unitOffset: CGFloat = 22.5
    private static let integerStep: CGFloat = 5.6
    private static let iconWidth: CGFloat = 6
    private static let gap: CGFloat = 1
    private static let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .light)
    private static let unitFont = NSFont.systemFont(ofSize: 10, weight: .light)
    private static let fourDigitFont: NSFont = {
        let descriptor = numberFont.fontDescriptor
        var traits = descriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any] ?? [:]
        traits[.width] = -0.1
        let narrow = descriptor.addingAttributes([.traits: traits])
        return NSFont(descriptor: narrow, size: numberFont.pointSize) ?? numberFont
    }()
    private static let leftAligned: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.alignment = .left
        return style
    }()
    private static let iconFont = NSFont.systemFont(ofSize: 7, weight: .regular)
    
    static func width(for icon: String) -> CGFloat {
        let hasIcon = icon == "dots" || icon == "arrows" || icon == "chars"
        return self.textWidth + (hasIcon ? self.iconWidth + self.gap : 0)
    }
    
    static func draw(rows: [Row], icon: String, iconAlignment: String, height: CGFloat) -> CGFloat {
        let width = self.width(for: icon)
        let hasIcon = width > self.textWidth
        guard !rows.isEmpty, height > 0, let context = NSGraphicsContext.current?.cgContext else { return width }
        
        // Core Text moves the pen. CGContext.restoreGState() does not
        // restore the text matrix (which also includes the pen position).
        let textMatrix = context.textMatrix
        defer { context.textMatrix = textMatrix }
        
        let iconOnLeft = iconAlignment != "right"
        let textX: CGFloat = hasIcon && iconOnLeft ? self.iconWidth + self.gap : 0
        let iconX: CGFloat = iconOnLeft ? 0 : self.textWidth + self.gap
        let rowHeight = height / CGFloat(rows.count)
        // Match the two-row sensor baseline, centering a single direction.
        let lineHeight = height / 2
        for (index, row) in rows.enumerated() {
            let centerY = height - (CGFloat(index) + 0.5) * rowHeight
            let rect = CGRect(x: textX, y: centerY - lineHeight / 2 + 1, width: self.textWidth, height: lineHeight)
            self.drawValue(row, in: rect)
            if hasIcon {
                self.drawIcon(icon, row: row, x: iconX, centerY: centerY, context: context)
            }
        }
        return width
    }
    
    private static func drawValue(_ row: Row, in rect: CGRect) {
        func draw(_ text: String, font: NSFont, offset: CGFloat = 0) {
            let label = NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: row.valueColor, .paragraphStyle: Self.leftAligned
            ])
            label.draw(with: CGRect(x: rect.minX + offset, y: rect.minY, width: rect.width - offset, height: rect.height))
        }
        
        let number = row.value.number
        if number.count == 4 && number.allSatisfy(\.isNumber) {
            // Even with tabular digits, the narrowed font has slightly unequal
            // advances. Pin all four origins so 1000 → 1010 keeps the last 0 still.
            for (index, digit) in number.enumerated() {
                draw(String(digit), font: self.fourDigitFont, offset: CGFloat(index) * self.integerStep)
            }
        } else {
            draw(number, font: self.numberFont)
        }
        draw(row.value.unit, font: self.unitFont, offset: self.unitOffset)
    }
    
    private static func drawText(_ text: String, font: NSFont, color: NSColor, leadingCenter: CGPoint, context: CGContext) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color
        ]))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: leadingCenter.x, y: leadingCenter.y - (ascent - descent) / 2)
        CTLineDraw(line, context)
        context.restoreGState()
    }
    
    private static func drawIcon(_ icon: String, row: Row, x: CGFloat, centerY: CGFloat, context: CGContext) {
        context.saveGState()
        context.setFillColor(row.iconColor.cgColor)
        context.setStrokeColor(row.iconColor.cgColor)
        switch icon {
        case "dots":
            context.fillEllipse(in: CGRect(x: x + 1, y: centerY - 2, width: 4, height: 4))
        case "arrows":
            let downward = row.isInput
            let tip = centerY + (downward ? -2.5 : 2.5)
            let tail = centerY + (downward ? 2.5 : -2.5)
            let shoulder = tip + (downward ? 2 : -2)
            context.setLineWidth(0.8)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.move(to: CGPoint(x: x + 3, y: tail))
            context.addLine(to: CGPoint(x: x + 3, y: tip))
            context.move(to: CGPoint(x: x + 1, y: shoulder))
            context.addLine(to: CGPoint(x: x + 3, y: tip))
            context.addLine(to: CGPoint(x: x + 5, y: shoulder))
            context.strokePath()
        case "chars":
            let width = (row.symbol as NSString).size(withAttributes: [.font: self.iconFont]).width
            let start = CGPoint(x: x + (self.iconWidth - width) / 2, y: centerY)
            self.drawText(row.symbol, font: self.iconFont, color: row.iconColor, leadingCenter: start, context: context)
        default:
            break
        }
        context.restoreGState()
    }
}
