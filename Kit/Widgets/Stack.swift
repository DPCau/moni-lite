//
//  Sensors.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 17/06/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa

public struct Stack_t: KeyValue_p {
    public var key: String
    public var value: String
    public var label: String?
    
    var index: Int {
        get { Store.shared.int(key: "stack_\(self.key)_index", defaultValue: -1) }
        set { Store.shared.set(key: "stack_\(self.key)_index", value: newValue) }
    }
    
    public init(key: String, value: String, label: String? = nil) {
        self.key = key
        self.value = value
        self.label = label
    }
}

public class StackWidget: WidgetWrapper {
    private var modeState: StackMode = .auto
    private var fixedSizeState: Bool = false
    private var monospacedFontState: Bool = false
    private var alignmentState: String = "left"
    
    private var values: [Stack_t] = []
    private let fitToContent: Bool
    private let supportsBalanced: Bool
    private var widthBeforeBalanced: CGFloat?
    private weak var displaySection: PreferencesSection?
    private var ordinaryRows: [PreferencesRow] = []
    private var stickyWidths: [String: CGFloat] = [:]
    private let textCache = WidgetTextCache(limit: 256)
    
    private var oneRowWidth: CGFloat = 45
    private var twoRowWidth: CGFloat = 32
    
    private let orderTableView: OrderTableView = OrderTableView()
    
    private var alignment: NSTextAlignment {
        if let alignmentPair = Alignments.first(where: { $0.key == self.alignmentState }) {
            return alignmentPair.additional as? NSTextAlignment ?? .left
        }
        return .left
    }
    
    internal override var preferredColumnAlignment: NSTextAlignment {
        self.queue.sync { self.modeState == .balanced ? .left : self.alignment }
    }
    
    public init(title: String, config: NSDictionary?, preview: Bool = false) {
        self.fitToContent = config?["Fit to content"] as? Bool ?? false
        self.supportsBalanced = config?["Balanced display"] as? Bool ?? false
        if let config, preview {
            if let previewConfig = config["Preview"] as? NSDictionary {
                if let value = previewConfig["Values"] as? String {
                    for (i, value) in value.split(separator: ",").enumerated() {
                        self.values.append(Stack_t(key: "\(i)", value: String(value)))
                    }
                }
            }
        }
        
        super.init(.stack, title: title, frame: CGRect(
            x: 0,
            y: Constants.Widget.margin.y,
            width: Constants.Widget.width,
            height: Constants.Widget.height - (2*Constants.Widget.margin.y)
        ))
        
        if !preview {
            let saved = Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_mode", defaultValue: self.modeState.rawValue)
            if let mode = StackMode(rawValue: saved), mode != .balanced || self.supportsBalanced {
                self.modeState = mode
            }
            if self.modeState == .balanced {
                self.widthBeforeBalanced = self.shadowSize.width
                self.shadowSize.width = BalancedSensorRenderer.columnWidth
                self.setFrameSize(self.shadowSize)
            }
            if !self.fitToContent {
                self.fixedSizeState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_size", defaultValue: self.fixedSizeState)
            }
            self.monospacedFontState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_monospacedFont", defaultValue: self.monospacedFontState)
            self.alignmentState = Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_alignment", defaultValue: self.alignmentState)
        }
        
        self.orderTableView.getList = { [weak self] in
            self?.values ?? []
        }
        self.orderTableView.setList = { [weak self] newList in
            guard let self else { return }
            self.queue.sync {
                self.values = newList
            }
        }
        self.orderTableView.reorderCallback = { [weak self] in
            self?.display()
        }
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        
        var values: [Stack_t] = []
        var mode: StackMode = .auto
        var fixedSizeState: Bool = false
        var restoredWidth: CGFloat?
        self.queue.sync {
            values = self.values
            mode = self.modeState
            fixedSizeState = self.fixedSizeState
            if mode != .balanced, let width = self.widthBeforeBalanced {
                restoredWidth = width
                self.widthBeforeBalanced = nil
            }
        }
        
        if mode == .balanced {
            self.drawBalanced(values)
            return
        }
        
        guard !values.isEmpty else {
            self.setWidth(0)
            return
        }
        
        let compactContent = self.prefersTightContent && !fixedSizeState
        let spacing: CGFloat = compactContent ? Constants.Widget.spacing/2 : Constants.Widget.spacing
        let rows = mode == .oneRow ? 1 : 2
        var x = spacing
        for i in stride(from: 0, to: values.count, by: rows) {
            let second = values.indices.contains(i + 1) ? values[i + 1] : nil
            if mode == .oneRow || (mode == .auto && second == nil) {
                x += self.drawOneRow(x, values[i], compact: compactContent)
            } else {
                x += self.drawTwoRows(x, values[i], second, compact: compactContent)
            }
            
            // Keep the legacy trailing allowance in automatic mode only.
            if i + rows < values.count || (!compactContent && values.count > rows) {
                x += spacing
            }
        }
        
        let totalWidth = x + spacing
        // Apply the ordinary 2 pt shrink tolerance to its own width, not the balanced column.
        let previousWidth = restoredWidth ?? self.frame.width
        if self.fitToContent || compactContent || totalWidth > previousWidth || previousWidth - totalWidth > 2 {
            self.setWidth(totalWidth)
        } else if let restoredWidth {
            self.setWidth(restoredWidth)
        }
    }
    
    private func drawBalanced(_ values: [Stack_t]) {
        guard !values.isEmpty else {
            self.setWidth(max(BalancedSensorRenderer.columnWidth, self.emptyView()))
            return
        }
        
        var x: CGFloat = 0
        for i in stride(from: 0, to: values.count, by: 2) {
            let bottom = values.indices.contains(i + 1) ? values[i + 1].value : nil
            x += BalancedSensorRenderer.draw(top: values[i].value, bottom: bottom, x: x, height: self.bounds.height)
        }
        self.setWidth(x)
    }
    
    private func drawOneRow(_ x: CGFloat, _ element: Stack_t, compact: Bool) -> CGFloat {
        var monospacedFontState: Bool = false
        var fixedSizeState: Bool = false
        var alignment: NSTextAlignment = .left
        self.queue.sync {
            monospacedFontState = self.monospacedFontState
            fixedSizeState = self.fixedSizeState
            alignment = self.alignment
        }
        
        let entry = self.textCache.entry(element.value, key: "one|\(monospacedFontState)|\(alignment.rawValue)") {
            let font: NSFont = monospacedFontState
                ? NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
                : NSFont.systemFont(ofSize: 13, weight: .regular)
            let style = NSMutableParagraphStyle()
            style.alignment = alignment
            return [
                NSAttributedString.Key.font: font,
                NSAttributedString.Key.foregroundColor: NSColor.textColor,
                NSAttributedString.Key.paragraphStyle: style
            ]
        }
        
        var width: CGFloat = self.oneRowWidth
        if fixedSizeState {
            width = max(width, entry.width.rounded(.up) + 2)
        } else {
            width = self.columnWidth(entry.width, key: "one|\(element.key)", compact: compact)
        }
        
        let inset: CGFloat = compact ? 1 : 0
        let rect = CGRect(x: x + inset, y: (Constants.Widget.height-13)/2, width: width - (inset*2), height: 13)
        entry.string.draw(with: rect)
        
        return width
    }
    
    private func drawTwoRows(_ x: CGFloat, _ topElement: Stack_t, _ bottomElement: Stack_t?, compact: Bool) -> CGFloat {
        let rowHeight: CGFloat = self.frame.height / 2
        var monospacedFontState: Bool = false
        var fixedSizeState: Bool = false
        var alignment: NSTextAlignment = .left
        self.queue.sync {
            monospacedFontState = self.monospacedFontState
            fixedSizeState = self.fixedSizeState
            alignment = self.alignment
        }
        
        // A 30 pt explicit column leaves 26 pt for text in tight mode.
        // Keep three-digit sensor values stable without narrowing other widgets.
        func entry(_ value: String) -> WidgetTextCache.Entry {
            let digits = value.prefix(3)
            let suffix = value.dropFirst(3)
            let narrow = compact && monospacedFontState && digits.count == 3
                && digits.allSatisfy { $0 >= "0" && $0 <= "9" }
                && ["W", "°", "°C", "°F"].contains(String(suffix))
            let key = "two|\(monospacedFontState)|\(alignment.rawValue)|\(narrow)"
            return self.textCache.entry(value, key: key) {
                var font: NSFont = monospacedFontState
                    ? NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .light)
                    : NSFont.systemFont(ofSize: 10, weight: .light)
                if narrow {
                    var traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any] ?? [:]
                    traits[.width] = -0.1
                    let descriptor = font.fontDescriptor.addingAttributes([.traits: traits])
                    font = NSFont(descriptor: descriptor, size: 10) ?? font
                }
                let style = NSMutableParagraphStyle()
                style.alignment = alignment
                return [
                    NSAttributedString.Key.font: font,
                    NSAttributedString.Key.foregroundColor: NSColor.textColor,
                    NSAttributedString.Key.paragraphStyle: style
                ]
            }
        }
        
        let top = entry(topElement.value)
        let bottom = bottomElement.map { entry($0.value) }
        
        var width: CGFloat = self.twoRowWidth
        if fixedSizeState {
            width = max(width, max(top.width, bottom?.width ?? 0).rounded(.up) + 2)
        } else {
            let key = "two|\(topElement.key)|\(bottomElement?.key ?? "")"
            width = self.columnWidth(max(top.width, bottom?.width ?? 0), key: key, minimumTextWidth: 20, compact: compact)
        }
        
        let inset: CGFloat = compact ? 1 : 0
        top.string.draw(with: CGRect(x: x + inset, y: rowHeight+1, width: width - (inset*2), height: rowHeight))
        if let bottom {
            bottom.string.draw(with: CGRect(x: x + inset, y: 1, width: width - (inset*2), height: rowHeight))
        }
        
        return width
    }
    
    private func columnWidth(_ textWidth: CGFloat, key: String, minimumTextWidth: CGFloat = 0, compact: Bool) -> CGFloat {
        let width = textWidth.rounded(.up) + 2
        if compact || self.fitToContent { return width }
        let peakWidth = max(width, self.stickyWidths[key] ?? (minimumTextWidth + 2))
        self.stickyWidths[key] = peakWidth
        return peakWidth
    }
    
    public func setValues(_ values: [Stack_t]) {
        DispatchQueue.main.async(execute: {
            var tableNeedsToBeUpdated: Bool = false
            
            self.queue.sync {
                values.forEach { (p: Stack_t) in
                    if let idx = self.values.firstIndex(where: { $0.key == p.key }) {
                        self.values[idx].value = p.value
                        return
                    }
                    tableNeedsToBeUpdated = true
                    self.values.append(p)
                }
                
                let diff = self.values.filter({ v in values.contains(where: { $0.key == v.key }) })
                if diff.count != self.values.count {
                    tableNeedsToBeUpdated = true
                }
                self.values = diff.sorted(by: { $0.index < $1.index })
            }
            
            if tableNeedsToBeUpdated {
                self.orderTableView.update()
            }
            self.needsDisplay = true
        })
    }
    
    // MARK: - Settings
    
    public override func settings() -> NSView {
        let view = SettingsContainerView()
        var modes = SensorsWidgetMode
        if self.supportsBalanced {
            modes.append(KeyValue_t(key: StackMode.balanced.rawValue, value: "Balanced display"))
        }
        
        var rows = [
            PreferencesRow(localizedString("Display mode"), component: self.selectView(
                action: #selector(self.changeDisplayMode),
                items: modes,
                selected: self.modeState.rawValue
            )),
            PreferencesRow(localizedString("Monospaced font"), component: self.switchView(
                action: #selector(self.toggleMonospacedFont),
                state: self.monospacedFontState
            )),
            PreferencesRow(localizedString("Alignment"), component: self.selectView(
                action: #selector(self.toggleAlignment),
                items: Alignments,
                selected: self.alignmentState
            ))
        ]
        if !self.fitToContent {
            rows.append(PreferencesRow(localizedString("Static width"), component: self.switchView(
                action: #selector(self.toggleSize),
                state: self.fixedSizeState
            )))
        }
        let section = PreferencesSection(rows)
        view.addArrangedSubview(section)
        if self.supportsBalanced {
            self.displaySection = section
            self.ordinaryRows = Array(rows.dropFirst())
            self.updateOrdinaryRows()
        }
        
        view.addArrangedSubview(self.orderTableView)
        
        return view
    }
    
    private func updateOrdinaryRows() {
        for row in self.ordinaryRows {
            self.displaySection?.setRowVisibility(row, newState: self.modeState != .balanced)
        }
    }
    
    @objc private func changeDisplayMode(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String, let mode = StackMode(rawValue: key),
              mode != .balanced || self.supportsBalanced else { return }
        let previousAlignment = self.preferredColumnAlignment
        self.queue.sync {
            if mode == .balanced && self.widthBeforeBalanced == nil {
                self.widthBeforeBalanced = self.shadowSize.width
            }
            self.modeState = mode
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_mode", value: key)
        self.updateOrdinaryRows()
        self.display()
        if previousAlignment != self.preferredColumnAlignment && self.shadowSize.width == self.frame.width {
            self.widthHandler?()
        }
    }
    
    @objc private func toggleSize(_ sender: NSControl) {
        let state = controlState(sender)
        self.queue.sync {
            self.fixedSizeState = state
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_size", value: self.fixedSizeState)
        self.display()
    }
    
    @objc private func toggleMonospacedFont(_ sender: NSControl) {
        let state = controlState(sender)
        self.queue.sync {
            self.monospacedFontState = state
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_monospacedFont", value: self.monospacedFontState)
        self.display()
    }
    
    @objc private func toggleAlignment(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String else { return }
        if let newAlignment = Alignments.first(where: { $0.key == key }) {
            self.queue.sync {
                self.alignmentState = newAlignment.key
            }
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_alignment", value: key)
        self.display()
        self.widthHandler?()
    }
}

private class OrderTableView: NSView, NSTableViewDelegate, NSTableViewDataSource {
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private var dragDropType = NSPasteboard.PasteboardType(rawValue: "\(Bundle.main.bundleIdentifier!).sensors-row")
    
    fileprivate var reorderCallback: () -> Void = {}
    fileprivate var getList: () -> [Stack_t] = { [] }
    fileprivate var setList: ([Stack_t]) -> Void = { _ in }
    
    init() {
        super.init(frame: NSRect.zero)
        
        self.wantsLayer = true
        self.layer?.cornerRadius = 3
        
        self.scrollView.translatesAutoresizingMaskIntoConstraints = false
        self.scrollView.documentView = self.tableView
        self.scrollView.hasHorizontalScroller = false
        self.scrollView.hasVerticalScroller = true
        self.scrollView.autohidesScrollers = true
        self.scrollView.backgroundColor = NSColor.clear
        self.scrollView.drawsBackground = true
        
        self.tableView.frame = self.scrollView.bounds
        self.tableView.delegate = self
        self.tableView.dataSource = self
        self.tableView.headerView = nil
        self.tableView.backgroundColor = NSColor.clear
        self.tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        self.tableView.registerForDraggedTypes([self.dragDropType])
        self.tableView.gridColor = .gridColor
        self.tableView.gridStyleMask = [.solidVerticalGridLineMask, .solidHorizontalGridLineMask]
        self.tableView.style = .plain
        
        self.tableView.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier(rawValue: "name")))
        
        self.addSubview(self.scrollView)
        
        NSLayoutConstraint.activate([
            self.scrollView.leftAnchor.constraint(equalTo: self.leftAnchor),
            self.scrollView.rightAnchor.constraint(equalTo: self.rightAnchor),
            self.scrollView.topAnchor.constraint(equalTo: self.topAnchor),
            self.scrollView.bottomAnchor.constraint(equalTo: self.bottomAnchor),
            
            self.heightAnchor.constraint(equalToConstant: 120)
        ])
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    fileprivate func update() {
        self.tableView.reloadData()
    }
    
    func numberOfRows(in tableView: NSTableView) -> Int {
        return self.getList().count
    }
    
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let list = self.getList()
        if !list.indices.contains(row) { return nil }
        let item = list[row]
        
        let text: NSTextField = NSTextField()
        text.drawsBackground = false
        text.isBordered = false
        text.isEditable = false
        text.isSelectable = false
        text.translatesAutoresizingMaskIntoConstraints = false
        text.identifier = NSUserInterfaceItemIdentifier(item.key)
        
        switch tableColumn?.identifier.rawValue {
        case "name": text.stringValue = item.label ?? item.key
        default: break
        }
        
        text.sizeToFit()
        
        let cell = NSTableCellView()
        cell.addSubview(text)
        
        NSLayoutConstraint.activate([
            text.widthAnchor.constraint(equalTo: cell.widthAnchor),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        
        return cell
    }
    
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let item = NSPasteboardItem()
        item.setString(String(row), forType: self.dragDropType)
        return item
    }
    
    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        if dropOperation == .above {
            return .move
        }
        return []
    }
    
    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        var oldIndexes = [Int]()
        info.enumerateDraggingItems(options: [], for: tableView, classes: [NSPasteboardItem.self], searchOptions: [:]) { dragItem, _, _ in
            if let str = (dragItem.item as! NSPasteboardItem).string(forType: self.dragDropType), let index = Int(str) {
                oldIndexes.append(index)
            }
        }
        
        var list = self.getList()
        var oldIndexOffset = 0
        var newIndexOffset = 0
        
        tableView.beginUpdates()
        for oldIndex in oldIndexes {
            let currentIdx: Int
            let newIdx: Int
            
            if oldIndex < row {
                currentIdx = oldIndex + oldIndexOffset
                newIdx = row - 1
                oldIndexOffset -= 1
            } else {
                currentIdx = oldIndex
                newIdx = row + newIndexOffset
                newIndexOffset += 1
            }
            
            if list.indices.contains(currentIdx) && list.indices.contains(newIdx) {
                list.insert(list.remove(at: currentIdx), at: newIdx)
            }
        }
        for i in list.indices {
            list[i].index = i
        }
        self.setList(list)
        self.reorderCallback()
        tableView.reloadData()
        tableView.endUpdates()
        
        return true
    }
}
