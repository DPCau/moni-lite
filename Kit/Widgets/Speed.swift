//
//  Speed.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 24/05/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import CoreText

public class SpeedWidget: WidgetWrapper {
    private var icon: String = "dots"
    private var valueState: Bool = true
    private var unitsState: Bool = true
    private var monochromeState: Bool = false
    private var valueColorState: String = "none"
    private var iconColorState: String = "default"
    private var valueAlignmentState: String = "right"
    private var modeState: String = "twoRows"
    private var iconAlignmentState: String = "left"
    private var displayValueState: String = "oi"
    private var stableTextSlotState: Bool = false
    private let supportsMeter: Bool
    private let supportsThreeDigit: Bool
    private var meter: SpeedMeter?
    private var threeDigit = false
    private var hasSample = false
    private weak var pictogramSection: PreferencesSection?
    private weak var numberSection: PreferencesSection?
    private var ordinaryNumberRows: [PreferencesRow] = []
    
    private var inputColorState: SColor = .secondBlue
    private var outputColorState: SColor = .secondRed
    
    private var symbols: (input: String, output: String) = ("I", "O")
    private var words: (input: String, output: String) = ("Input", "Output")
    
    private var _inputValue: Int64 = 0
    private var _outputValue: Int64 = 0
    private var inputValue: Int64 {
        get { self.queue.sync { self._inputValue } }
        set { self.queue.sync { self._inputValue = newValue } }
    }
    private var outputValue: Int64 {
        get { self.queue.sync { self._outputValue } }
        set { self.queue.sync { self._outputValue = newValue } }
    }
    
    private var width: CGFloat = 58
    
    private var valueColorView: NSPopUpButton? = nil
    private var valueAlignmentView: NSPopUpButton? = nil
    private var iconAlignmentView: NSPopUpButton? = nil
    private var iconColorView: NSPopUpButton? = nil
    private var displayModeView: NSPopUpButton? = nil
    
    private func inputColor(_ state: String) -> NSColor {
        self.speedColor(state, isInput: true, rate: self.inputValue)
    }
    private func outputColor(_ state: String) -> NSColor {
        self.speedColor(state, isInput: false, rate: self.outputValue)
    }
    private func speedColor(_ state: String, isInput: Bool, rate: @autoclosure () -> Int64) -> NSColor {
        if state == "none" { return .textColor }
        if state != "constant" && rate() < 1024 {
            if state == "transparent" { return .clear }
            if state == "default" { return .textColor }
        }
        if isInput {
            return self.monochromeState ? MonochromeColor.blue : (self.inputColorState.additional as? NSColor ?? NSColor.systemBlue)
        }
        return self.monochromeState ? MonochromeColor.red : (self.outputColorState.additional as? NSColor ?? NSColor.red)
    }
    
    private var valueAlignment: NSTextAlignment {
        get {
            if let alignmentPair = Alignments.first(where: { $0.key == self.valueAlignmentState }) {
                return alignmentPair.additional as? NSTextAlignment ?? .left
            }
            return .left
        }
    }
    
    internal override var preferredColumnAlignment: NSTextAlignment {
        return self.queue.sync { self.threeDigit } ? .left : self.valueAlignment
    }
    
    // Selecting a single direction in three-digit mode must not overwrite
    // the normal two-row preference.
    private var ordinaryMode: String {
        self.supportsThreeDigit && self.displayValueState.count == 1 ? "oneRow" : self.modeState
    }
    
    private var base: DataSizeBase {
        DataSizeBase(rawValue: Store.shared.string(key: "\(self.title)_base", defaultValue: "byte")) ?? .byte
    }
    private var speedUnit: String {
        networkSpeedUnit(from: Store.shared.string(key: "\(self.title)_speedUnit", defaultValue: NetworkSpeedUnitAuto)).key
    }
    
    public init(title: String, config: NSDictionary?, preview: Bool = false) {
        let widgetTitle: String = title
        self.supportsMeter = config?["Bidirectional meter"] as? Bool ?? false
        self.supportsThreeDigit = config?["Three-digit display"] as? Bool ?? false
        if config != nil {
            if let symbols = config!["Symbols"] as? NSDictionary {
                if let i = symbols["Input"] as? String { self.symbols.input = i }
                if let o = symbols["Output"] as? String { self.symbols.output = o }
            }
            if let icon = config!["Icon"] as? String { self.icon = icon }
            if let words = config!["Words"] as? NSDictionary {
                if let i = words["Input"] as? String { self.words.input = i }
                if let o = words["Output"] as? String { self.words.output = o }
            }
        }
        
        super.init(.speed, title: widgetTitle, frame: CGRect(
            x: 0,
            y: Constants.Widget.margin.y,
            width: self.width,
            height: Constants.Widget.height - (2*Constants.Widget.margin.y)
        ))
        self.canDrawConcurrently = true
        
        if !preview {
            self.valueState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_value", defaultValue: self.valueState)
            self.icon = Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_icon", defaultValue: self.icon)
            self.unitsState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_units", defaultValue: self.unitsState)
            self.monochromeState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_monochrome", defaultValue: self.monochromeState)
            self.valueColorState = Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_valueColor", defaultValue: self.valueColorState)
            if self.valueColorState == "0" {
                self.valueColorState = "none"
            }
            self.inputColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_downloadColor", defaultValue: self.inputColorState.key))
            self.outputColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_uploadColor", defaultValue: self.outputColorState.key))
            self.valueAlignmentState = Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_valueAlignment", defaultValue: self.valueAlignmentState)
            self.modeState = Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_mode", defaultValue: self.modeState)
            self.iconAlignmentState = Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_iconAlignment", defaultValue: self.iconAlignmentState)
            self.iconColorState = Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_iconColor", defaultValue: self.iconColorState)
            self.displayValueState = Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_displayValue", defaultValue: self.displayValueState)
            self.stableTextSlotState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_stableTextSlot", defaultValue: self.stableTextSlotState)
            self.threeDigit = self.supportsThreeDigit && Store.shared.bool(key: self.threeDigitKey, defaultValue: false)
            if self.threeDigit {
                // Lay out a restored widget at its final width before the first sample.
                self.shadowSize.width = ThreeDigitSpeedRenderer.width(for: self.icon)
                self.setFrameSize(self.shadowSize)
            } else if self.supportsMeter && self.displayValueState.count == 2 && Store.shared.bool(key: self.meterKey, defaultValue: false) {
                self.meter = SpeedMeter()
            }
        }
        
        if preview {
            self.inputValue = 8947141
            self.outputValue = 478678
            self.hasSample = true
        }
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func stableTextSlotWidth(attributes: [NSAttributedString.Key: Any]) -> CGFloat {
        guard self.stableTextSlotState else { return 0 }
        let samples = SpeedTextSlot.autoSamples(
            base: self.base,
            unit: self.speedUnit,
            omitUnits: !self.unitsState
        )
        return samples.reduce(0) { width, sample in
            let measured = NSAttributedString(string: sample, attributes: attributes).size().width
            return max(width, ceil(measured))
        }
    }
    
    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        
        let (digits, meter) = self.queue.sync {
            (self.threeDigit ? (self._inputValue, self._outputValue, self.hasSample) : nil, self.meter)
        }
        if let digits {
            self.setWidth(self.drawThreeDigit(input: digits.0, output: digits.1, available: digits.2))
            return
        }
        if let meter {
            self.drawMeter(meter)
            self.setWidth(SpeedMeter.width)
            return
        }
        
        var width: CGFloat = 0
        switch self.ordinaryMode {
        case "oneRow":
            width = self.drawOneRow()
        case "twoRows":
            width = self.drawTwoRows()
        default:
            width = 0
        }
        
        self.setWidth(width)
    }
    
    // MARK: - one row
    
    private func drawOneRow() -> CGFloat {
        var width: CGFloat = Constants.Widget.margin.x
        
        if self.displayValueState.first == "i" {
            width = self.drawRowItem(
                initWidth: width,
                symbol: self.symbols.input,
                iconColor: self.inputColor(self.iconColorState),
                value: self.inputValue,
                valueColor: self.inputColor(self.valueColorState)
            )
        } else {
            width = self.drawRowItem(
                initWidth: width,
                symbol: self.symbols.output,
                iconColor: self.outputColor(self.iconColorState),
                value: self.outputValue,
                valueColor: self.outputColor(self.valueColorState)
            )
        }
        
        if self.displayValueState.count > 1 {
            width += self.prefersTightContent ? Constants.Widget.spacing : Constants.Widget.spacing*3
            if self.displayValueState.last == "i" {
                width = self.drawRowItem(
                    initWidth: width,
                    symbol: self.symbols.input,
                    iconColor: self.inputColor(self.iconColorState),
                    value: self.inputValue,
                    valueColor: self.inputColor(self.valueColorState)
                )
            } else {
                width = self.drawRowItem(
                    initWidth: width,
                    symbol: self.symbols.output,
                    iconColor: self.outputColor(self.iconColorState),
                    value: self.outputValue,
                    valueColor: self.outputColor(self.valueColorState)
                )
            }
        }
        
        return width + Constants.Widget.margin.x
    }
    
    private func drawRowItem(initWidth: CGFloat, symbol: String, iconColor: NSColor, value: Int64, valueColor: NSColor) -> CGFloat {
        var width = initWidth
        
        if self.iconAlignmentState == "left" {
            switch self.icon {
            case "dots":
                width += self.drawDot(CGPoint(x: width, y: 0), color: iconColor)
            case "arrows":
                width += self.drawArrow(CGPoint(x: width, y: 0), symbol: symbol, color: iconColor)
            case "chars":
                width += self.drawChar(CGPoint(x: width, y: 0), symbol: symbol, color: iconColor)
            default: break
            }
            width += self.valueState && self.icon != "none" ? 2 : 0
        }
        
        if self.valueState {
            width += self.drawValue(value, offset: CGPoint(x: width, y: 0), color: valueColor)
        }
        
        if self.iconAlignmentState == "right" {
            if self.valueState && self.icon != "none" {
                width += 2
            }
            switch self.icon {
            case "dots":
                width += self.drawDot(CGPoint(x: width, y: 0), color: iconColor)
            case "arrows":
                width += self.drawArrow(CGPoint(x: width, y: 0), symbol: symbol, color: iconColor)
            case "chars":
                width += self.drawChar(CGPoint(x: width, y: 0), symbol: symbol, color: iconColor)
            default: break
            }
        }
        
        return width
    }
    
    private func drawValue(_ value: Int64, offset: CGPoint, color: NSColor) -> CGFloat {
        let height: CGFloat = self.frame.height
        let style = NSMutableParagraphStyle()
        style.alignment = self.valueAlignment
        let size: CGFloat = 10
        
        let inputStringAttributes = [
            NSAttributedString.Key.font: NSFont.systemFont(ofSize: 11, weight: .regular),
            NSAttributedString.Key.foregroundColor: color,
            NSAttributedString.Key.paragraphStyle: style
        ]
        
        let value = NSAttributedString.init(
            string: Units(bytes: value).getReadableSpeed(base: self.base, unit: self.speedUnit, omitUnits: !self.unitsState),
            attributes: inputStringAttributes
        )
        let horizontalInset = Constants.Widget.margin.x*2
        let reserved: CGFloat = self.prefersTightContent ? 0 : (self.unitsState ? 58 : 32)
        let rowWidth = SpeedTextSlot.rowWidth(
            stableTextWidth: self.stableTextSlotWidth(attributes: inputStringAttributes),
            measuredTextWidth: ceil(value.size().width),
            reservedWidth: reserved,
            horizontalInset: horizontalInset
        )
        let rect = CGRect(x: offset.x, y: (height-size)/2 + offset.y + 1, width: rowWidth - horizontalInset, height: size)
        value.draw(with: rect)
        
        return rowWidth
    }
    
    private func drawDot(_ offset: CGPoint, color: NSColor) -> CGFloat {
        var size: CGFloat = 8
        var height: CGFloat = self.frame.height
        
        if self.ordinaryMode == "twoRows" {
            size = 6
            height /= 2
        }
        
        var circle = NSBezierPath()
        circle = NSBezierPath(ovalIn: CGRect(x: offset.x, y: (height-size)/2 + offset.y, width: size, height: size))
        color.set()
        circle.fill()
        
        return size
    }
    
    private func drawArrow(_ offset: CGPoint, symbol: String, color: NSColor) -> CGFloat {
        let height = self.frame.height
        let size = height * 0.8
        let scaleFactor = NSScreen.main?.backingScaleFactor ?? 1
        let lineWidth: CGFloat = 1
        let arrowSize: CGFloat = 3 + (scaleFactor/2)
        let x = arrowSize + (lineWidth / 2)
        let y = (height - size)/2
        
        let endpoints = SpeedWidgetLayout.arrowEndpoints(
            x: offset.x + x,
            top: y,
            bottom: size + y,
            symbol: symbol
        )
        
        let arrow = NSBezierPath()
        arrow.addArrow(
            start: endpoints.start,
            end: endpoints.end,
            pointerLineLength: arrowSize,
            arrowAngle: CGFloat(Double.pi / 5)
        )
        
        color.set()
        arrow.lineWidth = lineWidth
        arrow.stroke()
        arrow.close()
        
        return self.arrowVisualWidth
    }
    
    private var arrowVisualWidth: CGFloat {
        SpeedWidgetLayout.arrowWidth(scaleFactor: NSScreen.main?.backingScaleFactor ?? 1)
    }
    
    private var twoRowIconWidth: CGFloat {
        SpeedWidgetLayout.iconWidth(
            icon: self.icon,
            mode: self.ordinaryMode,
            scaleFactor: NSScreen.main?.backingScaleFactor ?? 1
        )
    }
    
    private func drawChar(_ offset: CGPoint, symbol: String, color: NSColor) -> CGFloat {
        let rowHeight: CGFloat = self.frame.height
        let height: CGFloat = 10
        let inputAttributes = [
            NSAttributedString.Key.font: NSFont.systemFont(ofSize: 12, weight: .regular),
            NSAttributedString.Key.foregroundColor: color,
            NSAttributedString.Key.paragraphStyle: NSMutableParagraphStyle()
        ]
        let rect = CGRect(x: offset.x, y: offset.y + ((rowHeight-height)/2) + 1, width: 10, height: height)
        let str = NSAttributedString.init(string: symbol, attributes: inputAttributes)
        str.draw(with: rect)
        
        return 10
    }
    
    // MARK: - two rows
    
    private func drawTwoRows() -> CGFloat {
        if self.usesCompactTwoRowLayout {
            return self.drawCompactTwoRows()
        }
        
        var width = self.twoRowIconWidth
        let x: CGFloat = self.iconAlignmentState == "right" ? 0 : width
        
        if self.valueState {
            let reserved: CGFloat = self.prefersTightContent ? 0 : (self.unitsState ? 48 : 30)
            let rowHeight: CGFloat = self.frame.height / 2
            let style = NSMutableParagraphStyle()
            style.alignment = self.valueAlignment
            
            let inputStringAttributes = [
                NSAttributedString.Key.font: NSFont.systemFont(ofSize: 9, weight: .light),
                NSAttributedString.Key.foregroundColor: self.inputColor(self.valueColorState),
                NSAttributedString.Key.paragraphStyle: style
            ]
            let outputStringAttributes = [
                NSAttributedString.Key.font: NSFont.systemFont(ofSize: 9, weight: .light),
                NSAttributedString.Key.foregroundColor: self.outputColor(self.valueColorState),
                NSAttributedString.Key.paragraphStyle: style
            ]
            
            let inputY: CGFloat = self.displayValueState == "io" ? rowHeight + 1 : 1
            let outputY: CGFloat = self.displayValueState == "io" ? 1 : rowHeight + 1
            
            let input = NSAttributedString.init(
                string: Units(bytes: self.inputValue).getReadableSpeed(base: self.base, unit: self.speedUnit, omitUnits: !self.unitsState),
                attributes: inputStringAttributes
            )
            let output = NSAttributedString.init(
                string: Units(bytes: self.outputValue).getReadableSpeed(base: self.base, unit: self.speedUnit, omitUnits: !self.unitsState),
                attributes: outputStringAttributes
            )
            let horizontalInset = Constants.Widget.margin.x*2
            let measuredWidth = ceil(max(input.size().width, output.size().width))
            let rowWidth = SpeedTextSlot.rowWidth(
                stableTextWidth: self.stableTextSlotWidth(attributes: inputStringAttributes),
                measuredTextWidth: measuredWidth,
                reservedWidth: reserved,
                horizontalInset: horizontalInset
            )
            
            var rect = CGRect(x: Constants.Widget.margin.x + x, y: inputY, width: rowWidth - horizontalInset, height: rowHeight)
            input.draw(with: rect)
            
            rect = CGRect(x: Constants.Widget.margin.x + x, y: outputY, width: rowWidth - horizontalInset, height: rowHeight)
            output.draw(with: rect)
            
            width += rowWidth
        }
        
        switch self.icon {
        case "dots":
            self.drawDots(width)
        case "arrows":
            self.drawArrows(width)
        case "chars":
            self.drawChars(width)
        default: break
        }
        
        return width
    }
    
    private func drawDots(_ width: CGFloat, compact: Bool = false) {
        let rowHeight: CGFloat = self.frame.height / 2
        let size = SpeedWidgetLayout.CompactColumns.dotSize
        let y: CGFloat = (rowHeight-size)/2
        let x: CGFloat = compact
            ? 0
            : (self.iconAlignmentState == "left" ? Constants.Widget.margin.x : Constants.Widget.margin.x + width - size)
        let inputY: CGFloat = self.displayValueState == "io" ? 10.5 : y-0.2
        let outputdY: CGFloat = self.displayValueState == "io" ? y-0.2 : 10.5
        
        var inputCircle = NSBezierPath()
        inputCircle = NSBezierPath(ovalIn: CGRect(x: x, y: inputY, width: size, height: size))
        self.inputColor(self.iconColorState).set()
        inputCircle.fill()
        
        var outputCircle = NSBezierPath()
        outputCircle = NSBezierPath(ovalIn: CGRect(x: x, y: outputdY, width: size, height: size))
        self.outputColor(self.iconColorState).set()
        outputCircle.fill()
    }
    
    private func drawArrows(_ width: CGFloat) {
        let arrowAngle = CGFloat(Double.pi / 5)
        let half = self.frame.size.height / 2
        let scaleFactor = NSScreen.main?.backingScaleFactor ?? 1
        let lineWidth: CGFloat = 1
        let arrowSize: CGFloat = 3 + (scaleFactor/2)
        var x = Constants.Widget.margin.x + arrowSize + (lineWidth / 2)
        if self.iconAlignmentState == "right" {
            x += width - self.twoRowIconWidth
        }
        
        let inputYStart: CGFloat = self.displayValueState == "io" ? self.frame.size.height : half - Constants.Widget.spacing/2
        let inputYEnd: CGFloat = self.displayValueState == "io" ? (half + Constants.Widget.spacing/2)+1 : 1
        
        let outputYStart: CGFloat = self.displayValueState == "io" ? 0 : half + Constants.Widget.spacing/2
        let uploadYEnd: CGFloat = self.displayValueState == "io" ? (half - Constants.Widget.spacing/2)-1 : self.frame.size.height-1
        
        let inputArrow = NSBezierPath()
        inputArrow.addArrow(
            start: CGPoint(x: x, y: inputYStart),
            end: CGPoint(x: x, y: inputYEnd),
            pointerLineLength: arrowSize,
            arrowAngle: arrowAngle
        )
        
        self.inputColor(self.iconColorState).set()
        inputArrow.lineWidth = lineWidth
        inputArrow.stroke()
        inputArrow.close()
        
        let outputArrow = NSBezierPath()
        outputArrow.addArrow(
            start: CGPoint(x: x, y: outputYStart),
            end: CGPoint(x: x, y: uploadYEnd),
            pointerLineLength: arrowSize,
            arrowAngle: arrowAngle
        )
        
        self.outputColor(self.iconColorState).set()
        outputArrow.lineWidth = lineWidth
        outputArrow.stroke()
        outputArrow.close()
    }
    
    private func drawChars(_ width: CGFloat) {
        let rowHeight: CGFloat = self.frame.height / 2
        let inputY: CGFloat = self.displayValueState == "io" ? rowHeight+1 : 1
        let outputY: CGFloat = self.displayValueState == "io" ? 1 : rowHeight+1
        let x: CGFloat = self.iconAlignmentState == "left" ? Constants.Widget.margin.x : Constants.Widget.margin.x+(width-8)
        
        let inputAttributes = [
            NSAttributedString.Key.font: NSFont.systemFont(ofSize: 9, weight: .regular),
            NSAttributedString.Key.foregroundColor: self.inputColor(self.iconColorState),
            NSAttributedString.Key.paragraphStyle: NSMutableParagraphStyle()
        ]
        var rect = CGRect(x: x, y: inputY, width: 8, height: rowHeight)
        var str = NSAttributedString.init(string: self.symbols.input, attributes: inputAttributes)
        str.draw(with: rect)
        
        let outputAttributes = [
            NSAttributedString.Key.font: NSFont.systemFont(ofSize: 9, weight: .regular),
            NSAttributedString.Key.foregroundColor: self.outputColor(self.iconColorState),
            NSAttributedString.Key.paragraphStyle: NSMutableParagraphStyle()
        ]
        rect = CGRect(x: x, y: outputY, width: 8, height: rowHeight)
        str = NSAttributedString.init(string: self.symbols.output, attributes: outputAttributes)
        str.draw(with: rect)
    }
    
    // MARK: - settings
    
    public override func settings() -> NSView {
        let view = SettingsContainerView()
        
        let valueAlignment = self.selectView(
            action: #selector(self.toggleValueAlignment),
            items: Alignments,
            selected: self.valueAlignmentState
        )
        valueAlignment.isEnabled = self.valueState
        self.valueAlignmentView = valueAlignment
        
        let iconAlignment = self.selectView(
            action: #selector(self.toggleIconAlignment),
            items: Alignments.filter({ $0.key != "center" }),
            selected: self.iconAlignmentState
        )
        iconAlignment.isEnabled = self.icon != "none"
        self.iconAlignmentView = iconAlignment
        
        let iconColor = self.selectView(
            action: #selector(self.toggleIconColor),
            items: SpeedPictogramColor.filter({ $0.key != "none" }),
            selected: self.iconColorState
        )
        iconColor.isEnabled = self.icon != "none"
        self.iconColorView = iconColor
        
        let valueColor = self.selectView(
            action: #selector(self.toggleValueColor),
            items: SpeedPictogramColor,
            selected: self.valueColorState
        )
        let (threeDigit, metering) = self.queue.sync { (self.threeDigit, self.meter != nil) }
        valueColor.isEnabled = self.valueState || threeDigit
        self.valueColorView = valueColor
        
        var modes = SensorsWidgetMode.filter { $0.key == "oneRow" || $0.key == "twoRows" }
        if self.supportsThreeDigit {
            modes.append(KeyValue_t(key: "threeDigit", value: "Three-digit display"))
        }
        if self.supportsMeter {
            modes.append(KeyValue_t(key: "meter", value: "Bidirectional meter"))
        }
        let displayMode = self.selectView(
            action: #selector(self.changeDisplayMode),
            items: modes,
            selected: threeDigit ? "threeDigit" : (metering ? "meter" : self.ordinaryMode)
        )
        self.displayModeView = displayMode
        self.updateDisplayModeOptions()
        
        let sensorWidgetValue = SensorsWidgetValue.map { v in
            var value = v.value.replacingOccurrences(of: "input", with: localizedString(self.words.input), options: .literal, range: nil)
            value = value.replacingOccurrences(of: "output", with: localizedString(self.words.output), options: .literal, range: nil)
            return KeyValue_t(key: v.key, value: value)
        }
        
        view.addArrangedSubview(PreferencesSection([
            PreferencesRow(localizedString("Value"), component: self.selectView(
                action: #selector(self.changeDisplayValue),
                items: sensorWidgetValue,
                selected: self.displayValueState
            )),
            PreferencesRow(localizedString("Display mode"), component: displayMode)
        ]))
        
        let pictogramSection = PreferencesSection([
            PreferencesRow(localizedString("Pictogram"), component: self.selectView(
                action: #selector(self.toggleIcon),
                items: SpeedPictogram,
                selected: self.icon
            )),
            PreferencesRow(localizedString("Colorize"), component: iconColor),
            PreferencesRow(localizedString("Alignment"), component: iconAlignment)
        ])
        view.addArrangedSubview(pictogramSection)
        self.pictogramSection = pictogramSection
        pictogramSection.isHidden = metering
        
        let valueRow = PreferencesRow(localizedString("Value"), component: self.switchView(
            action: #selector(self.toggleValue),
            state: self.valueState
        ))
        let alignmentRow = PreferencesRow(localizedString("Alignment"), component: valueAlignment)
        let unitsRow = PreferencesRow(localizedString("Units"), component: self.switchView(
            action: #selector(self.toggleUnits),
            state: self.unitsState
        ))
        let widthRow = PreferencesRow(localizedString("Static width"), component: self.switchView(
            action: #selector(self.toggleStableTextSlot),
            state: self.stableTextSlotState
        ))
        self.ordinaryNumberRows = [valueRow, alignmentRow, unitsRow, widthRow]
        let numberSection = PreferencesSection([
            valueRow, PreferencesRow(localizedString("Colorize value"), component: valueColor), alignmentRow, unitsRow, widthRow
        ])
        view.addArrangedSubview(numberSection)
        self.numberSection = numberSection
        self.updateNumberRows(threeDigit: threeDigit)
        numberSection.isHidden = metering
        
        view.addArrangedSubview(PreferencesSection([
            PreferencesRow(localizedString("Monochrome accent"), component: self.switchView(
                action: #selector(self.toggleMonochrome),
                state: self.monochromeState
            )),
            PreferencesRow(localizedString("Color of download"), component: self.colorSelectView(
                action: #selector(self.toggleInputColor),
                items: SColor.allColors,
                selected: self.inputColorState.key
            )),
            PreferencesRow(localizedString("Color of upload"), component: self.colorSelectView(
                action: #selector(self.toggleOutputColor),
                items: SColor.allColors,
                selected: self.outputColorState.key
            ))
        ]))
        
        return view
    }
    
    @objc private func changeDisplayValue(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String else { return }
        self.displayValueState = key
        
        if key.count == 1 && !self.queue.sync(execute: { self.threeDigit }) {
            self.setDisplayMode("oneRow")
            self.displayModeView?.selectItem(at: 0)
        }
        self.updateDisplayModeOptions()
        
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_displayValue", value: key)
        self.display()
    }
    
    @objc private func changeDisplayMode(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String else { return }
        guard key == "oneRow" || key == "threeDigit" || self.displayValueState.count > 1 else {
            self.updateDisplayModeOptions()
            return
        }
        self.setDisplayMode(key)
        self.display()
    }
    
    @objc private func toggleValue(_ sender: NSControl) {
        self.valueState = controlState(sender)
        
        self.valueColorView?.isEnabled = self.valueState
        self.valueAlignmentView?.isEnabled = self.valueState
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_value", value: self.valueState)
        self.display()
    }
    
    @objc private func toggleUnits(_ sender: NSControl) {
        self.unitsState = controlState(sender)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_units", value: self.unitsState)
        self.display()
    }
    
    @objc private func toggleStableTextSlot(_ sender: NSControl) {
        self.stableTextSlotState = controlState(sender)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_stableTextSlot", value: self.stableTextSlotState)
        self.display()
    }
    
    @objc private func toggleIcon(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String else { return }
        self.icon = key
        self.iconColorView?.isEnabled = self.icon != "none"
        self.iconAlignmentView?.isEnabled = self.icon != "none"
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_icon", value: key)
        self.display()
    }
    
    @objc private func toggleMonochrome(_ sender: NSControl) {
        self.monochromeState = controlState(sender)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_monochrome", value: self.monochromeState)
        self.display()
    }
    
    @objc private func toggleValueColor(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String else { return }
        if let newColor = SpeedPictogramColor.first(where: { $0.key == key }) {
            self.valueColorState = newColor.key
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_valueColor", value: key)
        self.display()
    }
    
    @objc private func toggleOutputColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.outputColorState = SColor.fromString(key, defaultValue: self.outputColorState)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_uploadColor", value: self.outputColorState.key)
        self.display()
    }
    @objc private func toggleInputColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.inputColorState = SColor.fromString(key, defaultValue: self.inputColorState)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_downloadColor", value: self.inputColorState.key)
        self.display()
    }
    
    public func setValue(input: Int64, output: Int64) {
        self.setValue(input: input, output: output, available: true)
    }
    
    public func setValue(input: Int64, output: Int64, available: Bool) {
        let input = Int64(clamping: input.magnitude)
        let output = Int64(clamping: output.magnitude)
        let updated = self.queue.sync { () -> Bool in
            var updated = self.threeDigit && self.hasSample != available
            self.hasSample = available
            if self._inputValue != input {
                self._inputValue = input
                updated = true
            }
            if self._outputValue != output {
                self._outputValue = output
                updated = true
            }
            if updated {
                self.meter?.update(download: input, upload: output)
            }
            return updated
        }
        
        if updated {
            DispatchQueue.main.async(execute: {
                self.needsDisplay = true
            })
        }
    }
}

// MARK: - Display settings

private extension SpeedWidget {
    @objc func toggleValueAlignment(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String else { return }
        if let newAlignment = Alignments.first(where: { $0.key == key }) {
            self.valueAlignmentState = newAlignment.key
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_valueAlignment", value: key)
        self.display()
        self.widthHandler?()
    }
    
    @objc func toggleIconAlignment(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String else { return }
        if let newAlignment = Alignments.first(where: { $0.key == key }) {
            self.iconAlignmentState = newAlignment.key
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_iconAlignment", value: key)
        self.display()
    }
    
    @objc func toggleIconColor(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String else { return }
        if let newColor = SpeedPictogramColor.first(where: { $0.key == key }) {
            self.iconColorState = newColor.key
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_iconColor", value: key)
        self.display()
    }
    
    // Keep the last text mode readable by older versions of the app.
    var meterKey: String { "\(self.title)_\(self.type.rawValue)_meter" }
    var threeDigitKey: String { "\(self.title)_\(self.type.rawValue)_threeDigit" }
    
    func setDisplayMode(_ key: String) {
        let threeDigit = self.supportsThreeDigit && key == "threeDigit"
        let metering = self.supportsMeter && key == "meter"
        let threeDigitChanged = self.queue.sync { () -> Bool in
            let changed = self.threeDigit != threeDigit
            self.threeDigit = threeDigit
            self.meter = metering ? SpeedMeter() : nil
            self.meter?.update(download: self._inputValue, upload: self._outputValue)
            return changed
        }
        if self.supportsThreeDigit { Store.shared.set(key: self.threeDigitKey, value: threeDigit) }
        if self.supportsMeter { Store.shared.set(key: self.meterKey, value: metering) }
        if key == "oneRow" || key == "twoRows" {
            self.modeState = key
            Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_mode", value: key)
        }
        self.pictogramSection?.isHidden = metering
        self.numberSection?.isHidden = metering
        if threeDigitChanged {
            self.updateNumberRows(threeDigit: threeDigit)
            self.valueColorView?.isEnabled = threeDigit || self.valueState
            self.widthHandler?()
        }
    }
    
    func updateNumberRows(threeDigit: Bool) {
        for row in self.ordinaryNumberRows {
            self.numberSection?.setRowVisibility(row, newState: !threeDigit)
        }
    }
    
    func updateDisplayModeOptions() {
        guard let displayMode = self.displayModeView else { return }
        let bidirectional = self.displayValueState.count > 1
        displayMode.isEnabled = bidirectional || self.supportsThreeDigit
        guard self.supportsThreeDigit else { return }
        displayMode.menu?.autoenablesItems = false
        for item in displayMode.itemArray {
            let key = item.representedObject as? String
            item.isEnabled = bidirectional || (key != "twoRows" && key != "meter")
        }
    }
}

// MARK: - Three-digit display

private extension SpeedWidget {
    func drawThreeDigit(input: Int64, output: Int64, available: Bool) -> CGFloat {
        let base = self.base
        let rows = self.displayValueState.map { direction -> ThreeDigitSpeedRenderer.Row in
            let isInput = direction == "i"
            let value = isInput ? input : output
            return ThreeDigitSpeedRenderer.Row(
                text: SpeedTextSlot.threeDigit(bytes: available ? value : nil, base: base).text,
                isInput: isInput,
                symbol: isInput ? self.symbols.input : self.symbols.output,
                valueColor: available ? self.speedColor(self.valueColorState, isInput: isInput, rate: value) : .secondaryLabelColor,
                iconColor: self.speedColor(self.iconColorState, isInput: isInput, rate: value)
            )
        }
        return ThreeDigitSpeedRenderer.draw(rows: rows, icon: self.icon, iconAlignment: self.iconAlignmentState, height: self.frame.height)
    }
}

// MARK: - Bidirectional meter

private extension SpeedWidget {
    func drawMeter(_ meter: SpeedMeter) {
        let inputFirst = self.displayValueState == "io"
        let right = SpeedMeter.width - 7
        self.drawMeterColumn(x: inputFirst ? 0 : right, level: meter.download, downward: true, color: self.inputColor("constant"))
        self.drawMeterColumn(x: inputFirst ? right : 0, level: meter.upload, downward: false, color: self.outputColor("constant"))
    }
    
    func drawMeterColumn(x: CGFloat, level: Int, downward: Bool, color: NSColor) {
        let height = min(self.bounds.height, 18)
        let bottom = floor((self.bounds.height - height) / 2)
        let step = height / CGFloat(SpeedMeter.segmentCount + 1)
        let barHeight = step * 2 / 3
        let dim = NSColor.labelColor.withAlphaComponent(0.2)
        for index in 0..<SpeedMeter.segmentCount {
            let offset = CGFloat(index) * step
            let y = downward ? bottom + height - offset - barHeight : bottom + offset
            let bar = CGRect(x: x + 1, y: y, width: 5, height: barHeight)
            (index < level ? color : dim).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 0.5, yRadius: 0.5).fill()
        }
        let tip = downward ? bottom : bottom + height
        let base = downward ? tip + step : tip - step
        let arrow = NSBezierPath()
        arrow.move(to: CGPoint(x: x, y: base))
        arrow.line(to: CGPoint(x: x + 3.5, y: tip))
        arrow.line(to: CGPoint(x: x + 7, y: base))
        arrow.close()
        (level > 0 ? color : dim).setFill()
        arrow.fill()
    }
}

// MARK: - Compact automatic speed columns

private extension SpeedWidget {
    var usesCompactTwoRowLayout: Bool {
        SpeedWidgetLayout.usesCompactTwoRow(
            stableWidth: self.stableTextSlotState,
            automaticUnit: self.speedUnit == NetworkSpeedUnitAuto,
            valueWithUnits: self.valueState && self.unitsState,
            icon: self.icon,
            iconAlignment: self.iconAlignmentState
        )
    }
    
    func drawCompactTwoRows() -> CGFloat {
        let base = self.base
        let rowHeight = self.frame.height / 2
        let inputFirst = self.displayValueState == "io"
        let alignment = self.valueAlignment
        let digits = self.queue.sync { (self._inputValue, self._outputValue) }
        let input = SpeedTextSlot.compactTuple(bytes: digits.0, base: base)
        let output = SpeedTextSlot.compactTuple(bytes: digits.1, base: base)
        let rows: [(text: SpeedTextSlot.CompactTuple, color: NSColor, y: CGFloat)] = [
            (text: input, color: self.inputColor(self.valueColorState), y: inputFirst ? rowHeight + 1 : 1),
            (text: output, color: self.outputColor(self.valueColorState), y: inputFirst ? 1 : rowHeight + 1)
        ]
        let values = rows.map { Self.compactNumberString($0.text.number, color: $0.color, alignment: alignment) }
        let columns = SpeedWidgetLayout.CompactColumns(
            numberWidth: values.reduce(Self.compactNumberWidth) { max($0, $1.size().width) },
            prefixWidth: Self.compactPrefixWidth,
            suffixWidth: Self.compactSuffixWidth,
            iconWidth: self.twoRowIconWidth,
            iconAlignment: self.iconAlignmentState
        )
        let unitStyle = NSMutableParagraphStyle()
        unitStyle.alignment = .left
        for (row, value) in zip(rows, values) {
            value.draw(with: CGRect(x: columns.numberX, y: row.y, width: columns.numberWidth, height: rowHeight))
            let unit = row.text.unit
            NSAttributedString(string: String(unit.prefix(1)), attributes: [
                .font: Self.compactUnitPrefixFont, .foregroundColor: row.color, .paragraphStyle: unitStyle
            ]).draw(with: CGRect(x: columns.prefixX, y: row.y, width: columns.prefixWidth, height: rowHeight))
            NSAttributedString(string: String(unit.dropFirst()), attributes: [
                .font: Self.compactUnitSuffixFont, .foregroundColor: row.color, .paragraphStyle: unitStyle
            ]).draw(with: CGRect(x: columns.suffixX, y: row.y, width: columns.suffixWidth, height: rowHeight))
        }
        self.drawCompactIcon(columns)
        return columns.width
    }
    
    /// Draws the selected compact icon without changing its configured type.
    /// Text-slot stability and pictogram selection are deliberately separate.
    private func drawCompactIcon(_ columns: SpeedWidgetLayout.CompactColumns) {
        guard self.icon != "none", columns.iconWidth > 0 else { return }
        let rowHeight = self.frame.height / 2
        let inputFirst = self.displayValueState == "io"
        let rows: [(isInput: Bool, y: CGFloat)] = [
            (isInput: true, y: inputFirst ? rowHeight + 1 : 1),
            (isInput: false, y: inputFirst ? 1 : rowHeight + 1)
        ]
        
        for row in rows {
            let color = row.isInput
                ? self.inputColor(self.iconColorState)
                : self.outputColor(self.iconColorState)
            switch self.icon {
            case "dots":
                let size = SpeedWidgetLayout.CompactColumns.dotSize
                let y = row.y + max(0, (rowHeight - size) / 2)
                let circle = NSBezierPath(ovalIn: CGRect(
                    x: columns.iconX, y: y, width: size, height: size
                ))
                color.set()
                circle.fill()
            case "chars":
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 9, weight: .regular),
                    .foregroundColor: color,
                    .paragraphStyle: NSMutableParagraphStyle()
                ]
                let symbol = SpeedWidgetLayout.compactCharacter(
                    icon: self.icon,
                    inputSymbol: self.symbols.input,
                    outputSymbol: self.symbols.output,
                    isInput: row.isInput
                ) ?? ""
                NSAttributedString(string: symbol, attributes: attributes).draw(with: CGRect(
                    x: columns.iconX, y: row.y, width: columns.iconWidth, height: rowHeight
                ))
            case "arrows":
                let scaleFactor = NSScreen.main?.backingScaleFactor ?? 1
                let arrowSize = 3 + (scaleFactor / 2)
                let x = columns.iconX + (columns.iconWidth / 2)
                let top = row.y + 1
                let bottom = row.y + rowHeight - 1
                let symbol = row.isInput ? self.symbols.input : self.symbols.output
                let endpoints = SpeedWidgetLayout.arrowEndpoints(
                    x: x, top: top, bottom: bottom, symbol: symbol
                )
                let arrow = NSBezierPath()
                arrow.addArrow(
                    start: endpoints.start,
                    end: endpoints.end,
                    pointerLineLength: min(arrowSize, max(1, rowHeight / 2)),
                    arrowAngle: CGFloat(Double.pi / 5)
                )
                color.set()
                arrow.lineWidth = 1
                arrow.stroke()
                arrow.close()
            default:
                break
            }
        }
    }
    
    // Measure each format once. On macOS 12 a font descriptor can fall back
    // to wider glyphs; reserve that width for every sample, not just the live unit.
    static let compactNumberWidth = ["1.00", "10.3", "108 ", "1010", "888", "1000", "8.8", "88.8", "888.8", "1000.0"].reduce(CGFloat.zero) {
        max($0, SpeedWidget.compactNumberString($1, color: .textColor, alignment: .left).size().width)
    }
    static let compactPrefixWidth = ["K", "M", "G", "T"].reduce(CGFloat.zero) {
        max($0, NSAttributedString(string: $1, attributes: [.font: SpeedWidget.compactUnitPrefixFont]).size().width)
    }
    static let compactSuffixWidth = ["B/s", "b/s"].reduce(CGFloat.zero) {
        max($0, NSAttributedString(string: $1, attributes: [.font: SpeedWidget.compactUnitSuffixFont]).size().width)
    }
    
    static let compactUnitPrefixFont = NSFont.monospacedSystemFont(ofSize: 9, weight: .light)
    static let compactUnitSuffixFont = SpeedWidget.makeWidthFont(SpeedWidget.condensedWidth)
    static let compactIntegerFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .light)
    static let compactTwoDigitFractionFont = SpeedWidget.makeCompactNumberFont(width: -0.1, tabular: true)
    static let compactFourDigitIntegerFont = SpeedWidget.makeCompactNumberFont(width: SpeedWidget.condensedWidth, tabular: true)
    static let compactThreeDigitFractionFont = SpeedWidget.makeCompactNumberFont(width: SpeedWidget.compressedWidth, tabular: true)
    static let compactFourDigitFractionFont = SpeedWidget.makeCompactNumberFont(width: SpeedWidget.compressedWidth, tabular: false)
    
    static var condensedWidth: CGFloat {
        if #available(macOS 13.0, *) { return NSFont.Width.condensed.rawValue }
        return -0.1
    }
    
    static var compressedWidth: CGFloat {
        if #available(macOS 13.0, *) { return NSFont.Width.compressed.rawValue }
        return -0.3
    }
    
    static func makeCompactNumberFont(width: CGFloat, tabular: Bool) -> NSFont {
        let font = self.makeWidthFont(width)
        guard tabular else { return font }
        let descriptor = font.fontDescriptor.addingAttributes([
            .featureSettings: [[
                NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector
            ]]
        ])
        return NSFont(descriptor: descriptor, size: 9) ?? font
    }
    
    static func makeWidthFont(_ width: CGFloat) -> NSFont {
        if #available(macOS 13.0, *) {
            return NSFont.systemFont(ofSize: 9, weight: .light, width: NSFont.Width(rawValue: width))
        }
        let base = NSFont.systemFont(ofSize: 9, weight: .light)
        let descriptor = base.fontDescriptor.addingAttributes([
            .traits: [NSFontDescriptor.TraitKey.width: width]
        ])
        return NSFont(descriptor: descriptor, size: 9) ?? base
    }
    
    static func compactNumberFont(for number: String) -> NSFont {
        let normalized = number.trimmingCharacters(in: .whitespaces)
        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        let integerDigits = parts.first?.count ?? normalized.count
        let hasFraction = parts.count > 1
        if hasFraction {
            switch integerDigits {
            case 1: return self.compactIntegerFont
            case 2: return self.compactTwoDigitFractionFont
            case 3: return self.compactThreeDigitFractionFont
            default: return self.compactFourDigitFractionFont
            }
        }
        return integerDigits <= 3 ? self.compactIntegerFont : self.compactFourDigitIntegerFont
    }
    
    static func compactNumberString(_ number: String, color: NSColor, alignment: NSTextAlignment) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        return NSAttributedString(string: number, attributes: [
            .font: self.compactNumberFont(for: number),
            .foregroundColor: color,
            .paragraphStyle: style,
            // The last sample before GB/s rolls over to TB/s rounds to 1000.0.
            .kern: number == "1000.0" ? -0.34 : 0
        ])
    }
}
