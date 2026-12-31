//
//  ThreeDigitSpeed.swift
//  Kit
//

import AppKit
import CoreText

internal enum ThreeDigitSpeedRenderer {
    struct Row {
        let text: String
        let isInput: Bool
        let symbol: String
        let valueColor: NSColor
        let iconColor: NSColor
    }
    
    private static let textWidth: CGFloat = 25
    private static let iconWidth: CGFloat = 6
    private static let gap: CGFloat = 1
    private static let textFont = NSFont.monospacedSystemFont(ofSize: 8, weight: .regular)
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
        // The five 8 pt monospaced glyphs occupy 24.73 pt. Keep the same
        // leading edge for every row, including the padded three-digit form.
        for (index, row) in rows.enumerated() {
            let centerY = height - (CGFloat(index) + 0.5) * rowHeight
            let start = CGPoint(x: textX + 0.25, y: centerY)
            self.drawText(row.text, font: self.textFont, color: row.valueColor, leadingCenter: start, context: context)
            if hasIcon {
                self.drawIcon(icon, row: row, x: iconX, centerY: centerY, context: context)
            }
        }
        return width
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
