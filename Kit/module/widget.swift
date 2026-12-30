//
//  widget.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 10/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa

public enum widget_t: String {
    case unknown = ""
    case mini = "mini"
    case lineChart = "line_chart"
    case barChart = "bar_chart"
    case pieChart = "pie_chart"
    case networkChart = "network_chart"
    case speed = "speed"
    case battery = "battery"
    case batteryDetails = "battery_details"
    case stack = "sensors" // to replace
    case memory = "memory"
    case label = "label"
    case tachometer = "tachometer"
    case state = "state"
    case text = "text"
    case icon = "icon"
    
    public func new(module: String, config: NSDictionary, defaultWidget: widget_t, icon: NSImage? = nil) -> SWidget? {
        guard let widgetConfig: NSDictionary = config[self.rawValue] as? NSDictionary else { return nil }
        
        guard let item = self.newView(module: module, config: widgetConfig, icon: icon, preview: false) else { return nil }
        
        return SWidget(self, defaultWidget: defaultWidget, module: module, item: item, image: self.previewImage(module: module, config: widgetConfig, icon: icon))
    }
    
    private func newView(module: String, config widgetConfig: NSDictionary, icon: NSImage?, preview: Bool) -> widget_p? {
        switch self {
        case .mini:
            return Mini(title: module, config: widgetConfig, preview: preview)
        case .lineChart:
            return LineChart(title: module, config: widgetConfig, preview: preview)
        case .barChart:
            return BarChart(title: module, config: widgetConfig, preview: preview)
        case .pieChart:
            return PieChart(title: module, config: widgetConfig, preview: preview)
        case .networkChart:
            return NetworkChart(title: module, config: widgetConfig, preview: preview)
        case .speed:
            return SpeedWidget(title: module, config: widgetConfig, preview: preview)
        case .battery:
            return BatteryWidget(title: module, preview: preview)
        case .batteryDetails:
            return BatteryDetailsWidget(title: module, preview: preview)
        case .stack:
            return StackWidget(title: module, config: widgetConfig, preview: preview)
        case .memory:
            return MemoryWidget(title: module, config: widgetConfig, preview: preview)
        case .label:
            return Label(title: module, config: widgetConfig)
        case .tachometer:
            return Tachometer(title: module, preview: preview)
        case .state:
            return DotWidget(title: module, config: widgetConfig, preview: preview)
        case .text:
            return TextWidget(title: module, preview: preview)
        case .icon:
            return IconWidget(title: module, config: widgetConfig, icon: icon, preview: preview)
        default: return nil
        }
    }
    
    private func previewImage(module: String, config: NSDictionary, icon: NSImage?) -> NSImage {
        if self == .icon, let image = icon?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)) ?? icon {
            return image
        }
        
        if let view = self.newView(module: module, config: config, icon: icon, preview: true) {
            var width: CGFloat = view.bounds.width
            
            switch view {
            case is Mini:
                if module == "Battery" {
                    width = view.bounds.width + 3
                }
            case is BarChart:
                if module == "GPU" || module == "RAM" || module == "Disk" || module == "Battery" {
                    width = 11 + (Constants.Widget.margin.x*2)
                } else if module == "Sensors" {
                    width = 22 + (Constants.Widget.margin.x*2)
                } else if module == "CPU" {
                    width = 30 + (Constants.Widget.margin.x*2)
                }
            case is StackWidget:
                if module == "Sensors" {
                    width = 25
                } else if module == "Clock" {
                    width = 114
                }
            case is MemoryWidget:
                width = view.bounds.width + 8 + Constants.Widget.spacing*2
            case is BatteryWidget:
                width = view.bounds.width - 3
            default: width = view.bounds.width
            }
            
            let r = NSRect(
                x: -view.frame.origin.x/2,
                y: 0,
                width: width - view.frame.origin.x,
                height: view.bounds.height
            )
            return NSImage(data: view.dataWithPDF(inside: r)) ?? NSImage()
        }
        
        return NSImage()
    }
    
    public func name() -> String {
        switch self {
        case .mini: return localizedString("Mini widget")
        case .lineChart: return localizedString("Line chart widget")
        case .barChart: return localizedString("Bar chart widget")
        case .pieChart: return localizedString("Pie chart widget")
        case .networkChart: return localizedString("Network chart widget")
        case .speed: return localizedString("Speed widget")
        case .battery: return localizedString("Battery widget")
        case .batteryDetails: return localizedString("Battery details widget")
        case .stack: return localizedString("Stack widget")
        case .memory: return localizedString("Memory widget")
        case .label: return localizedString("Label widget")
        case .tachometer: return localizedString("Tachometer widget")
        case .state: return localizedString("State widget")
        case .text: return localizedString("Text widget")
        case .icon: return localizedString("Icon widget")
        default: return ""
        }
    }
}
extension widget_t: CaseIterable {}

public struct MenuWidthPreferences {
    public static let didChange = Notification.Name("MenuWidthPreferences.didChange")
    
    private let module: String
    private let modeKey: String
    private let customKey: String
    
    public init(module: String, widget: widget_t? = nil) {
        self.module = module
        let prefix = CombinedMinimumWidth.moduleWidthKey(for: module) + (widget.map { ".\($0.rawValue)" } ?? "")
        self.modeKey = prefix + ".mode"
        self.customKey = prefix + ".custom"
    }
    
    public var mode: CombinedMinimumWidthMode {
        let raw = Store.shared.string(key: self.modeKey, defaultValue: CombinedMinimumWidth.defaultMode.rawValue)
        return CombinedMinimumWidth.mode(for: raw)
    }
    
    public var customWidth: Int {
        CombinedMinimumWidth.clampCustomWidth(Store.shared.int(key: self.customKey, defaultValue: CombinedMinimumWidth.defaultCustomWidth))
    }
    
    fileprivate var requestedWidth: CGFloat {
        CombinedMinimumWidth.width(mode: self.mode, customWidth: self.customWidth)
    }
    
    public func setMode(_ mode: CombinedMinimumWidthMode) {
        guard mode != self.mode else { return }
        Store.shared.set(key: self.modeKey, value: mode.rawValue)
        NotificationCenter.default.post(name: Self.didChange, object: self.module)
    }
    
    public func setCustomWidth(_ value: Int) {
        let width = CombinedMinimumWidth.clampCustomWidth(value)
        guard width != self.customWidth else { return }
        Store.shared.set(key: self.customKey, value: width)
        NotificationCenter.default.post(name: Self.didChange, object: self.module)
    }
    
    // v0.2.1 applied a single setting to all modules, only while combined.
    // Snapshot it once, so toggling the container never changes a module's width.
    fileprivate func migrateLegacyModuleWidth(combined: Bool) {
        let store = Store.shared
        guard !store.exist(key: self.modeKey), store.exist(key: CombinedMinimumWidth.modeKey) else { return }
        let oldMode = store.string(key: CombinedMinimumWidth.modeKey, defaultValue: "")
        let mode = combined ? CombinedMinimumWidth.mode(for: oldMode) : .automatic
        store.set(key: self.modeKey, value: mode.rawValue)
        if !store.exist(key: self.customKey), store.exist(key: CombinedMinimumWidth.customWidthKey) {
            let value = store.int(key: CombinedMinimumWidth.customWidthKey, defaultValue: CombinedMinimumWidth.defaultCustomWidth)
            store.set(key: self.customKey, value: CombinedMinimumWidth.clampCustomWidth(value))
        }
    }
}

public protocol widget_p: NSView {
    var widthHandler: (() -> Void)? { get set }
    var onClick: (() -> Void)? { get set }
    
    func settings() -> NSView
}

open class WidgetWrapper: NSView, widget_p {
    public var type: widget_t
    public var title: String
    public var widthHandler: (() -> Void)? = nil
    public var onClick: (() -> Void)? = nil
    public var shadowSize: CGSize
    internal var queue: DispatchQueue
    private var tightContent = false
    internal var preferredColumnAlignment: NSTextAlignment { .center }
    
    // Live widgets may draw concurrently. Preview instances keep their default size.
    internal fileprivate(set) var prefersTightContent: Bool {
        get { self.queue.sync { self.tightContent } }
        set {
            guard self.prefersTightContent != newValue else { return }
            self.queue.sync { self.tightContent = newValue }
            self.needsDisplay = true
        }
    }
    
    public init(_ type: widget_t, title: String, frame: NSRect) {
        self.type = type
        self.title = title
        self.shadowSize = frame.size
        self.queue = DispatchQueue(label: "com.dpcau.monilite.WidgetWrapper.\(type.rawValue).\(title)")
        
        super.init(frame: frame)
    }
    
    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public func setWidth(_ width: CGFloat) {
        var newWidth = width
        if width == 0 || width == 1 {
            newWidth = self.emptyView()
        }
        
        guard self.shadowSize.width != newWidth else { return }
        self.shadowSize.width = newWidth
        
        DispatchQueue.main.async {
            self.setFrameSize(NSSize(width: newWidth, height: self.frame.size.height))
            self.widthHandler?()
        }
    }
    
    public func emptyView() -> CGFloat {
        let size: CGFloat = 15
        let lineWidth = 1 / (NSScreen.main?.backingScaleFactor ?? 1)
        let offset = lineWidth / 2
        let width: CGFloat = (Constants.Widget.margin.x*2) + size + (lineWidth*2)
        
        NSColor.textColor.set()
        
        var circle = NSBezierPath()
        circle = NSBezierPath(ovalIn: CGRect(x: Constants.Widget.margin.x+offset, y: 1+offset, width: size, height: size))
        circle.stroke()
        circle.lineWidth = lineWidth
        
        let line = NSBezierPath()
        line.move(to: NSPoint(x: 3, y: 3.5))
        line.line(to: NSPoint(x: 13.5, y: 14))
        line.lineWidth = lineWidth
        line.stroke()
        
        return width
    }
    
    public func redraw() {
        DispatchQueue.main.async { [weak self] in
            self?.needsDisplay = true
        }
    }
    
    open func settings() -> NSView { return NSView() }
    
    open override func mouseDown(with event: NSEvent) {
        if let f = self.onClick {
            f()
            return
        }
        super.mouseDown(with: event)
    }
}

public class SWidget {
    public let type: widget_t
    public let defaultWidget: widget_t
    public let module: String
    public private(set) lazy var image: NSImage = self.imageProvider()
    public var item: widget_p
    
    public var isActive: Bool {
        get { self.list.contains{ $0 == self.type } }
        set {
            if newValue {
                self.list.append(self.type)
            } else {
                self.list.removeAll{ $0 == self.type }
            }
        }
    }
    
    public var toggleCallback: ((widget_t, Bool) -> Void)? = nil
    public var sizeCallback: (() -> Void)? = nil
    
    public var log: NextLog {
        NextLog.shared.copy(category: self.module)
    }
    public var position: Int {
        get { Store.shared.int(key: "\(self.module)_\(self.type)_position", defaultValue: 0) }
        set { Store.shared.set(key: "\(self.module)_\(self.type)_position", value: newValue) }
    }
    
    private var keepMenuBarPosition: Bool {
       Store.shared.bool(key: "keep_menubar_positions", defaultValue: false)
    }
    
    private var list: [widget_t] {
        get {
            let string = Store.shared.string(key: "\(self.module)_widget", defaultValue: self.defaultWidget.rawValue)
            return string.split(separator: ",").map{ (widget_t(rawValue: String($0)) ?? .unknown)}
        }
        set { Store.shared.set(key: "\(self.module)_widget", value: newValue.map{ $0.rawValue }.joined(separator: ",")) }
    }
    
    private let imageProvider: () -> NSImage
    private var menuBarItem: NSStatusItem? = nil
    fileprivate let widthPreferences: MenuWidthPreferences
    
    public init(_ type: widget_t, defaultWidget: widget_t, module: String, item: widget_p, image: @autoclosure @escaping () -> NSImage) {
        self.type = type
        self.module = module
        self.item = item
        self.defaultWidget = defaultWidget
        self.imageProvider = image
        self.widthPreferences = MenuWidthPreferences(module: module, widget: type)
        
        self.item.widthHandler = { [weak self] in self?.sizeCallback?() }
        self.item.identifier = NSUserInterfaceItemIdentifier(self.type.rawValue)
    }
    
    // show item in the menu bar
    public func enable() {
        guard self.isActive else { return }
        self.toggleCallback?(self.type, true)
        debug("widget \(self.type.rawValue) enabled", log: self.log)
    }
    
    // remove item from the menu bar
    public func disable() {
        self.toggleCallback?(self.type, false)
        debug("widget \(self.type.rawValue) disabled", log: self.log)
    }
    
    // toggle the widget
    public func toggle(_ state: Bool? = nil) {
        var newState: Bool = !self.isActive
        if let state = state {
            newState = state
        }
        
        if self.isActive == newState {
            return
        }
        
        self.isActive = newState
        
        if !self.isActive {
            self.disable()
        } else {
            self.enable()
        }
        
        NotificationCenter.default.post(name: .toggleWidget, object: nil, userInfo: ["module": self.module])
    }
    
    public func setMenuBarItem(state: Bool) {
        if state {
            DispatchQueue.main.async(execute: {
                guard self.menuBarItem == nil else { return }
                restoreNSStatusItemPosition(id: "\(self.module)_\(self.type.rawValue)")
                self.menuBarItem = NSStatusBar.system.statusItem(withLength: self.item.frame.width)
                DispatchQueue.main.async(execute: {
                    self.menuBarItem?.autosaveName = "\(self.module)_\(self.type.rawValue)"
                })
                self.menuBarItem?.button?.addSubview(self.item)
                self.menuBarItem?.button?.image = NSImage()
                self.menuBarItem?.button?.toolTip = "\(localizedString(self.module)): \(self.type.name())"
                
                if let item = self.menuBarItem, !item.isVisible {
                    self.menuBarItem?.isVisible = true
                }
                
                self.menuBarItem?.button?.target = self
                self.menuBarItem?.button?.action = #selector(self.togglePopup)
                self.menuBarItem?.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
                self.sizeCallback?()
            })
        } else {
            let preservePosition = self.keepMenuBarPosition || Store.shared.bool(key: "CombinedModules", defaultValue: false)
            DispatchQueue.main.async(execute: {
                guard let item = self.menuBarItem else { return }
                if preservePosition {
                    saveNSStatusItemPosition(id: "\(self.module)_\(self.type.rawValue)")
                }
                NSStatusBar.system.removeStatusItem(item)
                self.menuBarItem = nil
                self.sizeCallback?()
            })
        }
    }
    
    fileprivate func applyStandaloneLayout(_ column: CombinedModuleLayout) {
        guard let statusItem = self.menuBarItem else { return }
        if statusItem.length != column.columnFrame.width {
            statusItem.length = column.columnFrame.width
        }
        let x = column.contentFrame.minX - column.columnFrame.minX
        self.item.setFrameOrigin(NSPoint(x: x, y: self.item.frame.minY))
    }
    
    @objc private func togglePopup() {
        if let item = self.menuBarItem, let window = item.button?.window {
            NotificationCenter.default.post(name: .togglePopup, object: nil, userInfo: [
                "module": self.module,
                "widget": self.type,
                "origin": window.frame.origin,
                "center": window.frame.width/2
            ])
        }
    }
}

public class MenuBar {
    public var callback: (() -> Void)? = nil
    public var widgets: [SWidget] = []
    
    private let moduleName: String
    private let widthPreferences: MenuWidthPreferences
    private var menuBarItem: NSStatusItem? = nil
    private var queue: DispatchQueue
    
    private var combinedModules: Bool {
        Store.shared.bool(key: "CombinedModules", defaultValue: false)
    }
    
    public var view: MenuBarView = MenuBarView()
    public var oneView: Bool = false
    public var activeWidgets: [SWidget] {
        self.widgets.filter({ $0.isActive })
    }
    private var orderedWidgets: [SWidget] {
        self.activeWidgets.sorted { $0.position < $1.position }
    }
    public var sortedWidgets: [widget_t] {
        self.orderedWidgets.map(\.type)
    }
    
    private var _active: Bool = false
    public var active: Bool {
        get { self.queue.sync { self._active } }
        set { self.queue.sync { self._active = newValue } }
    }
    
    init(moduleName: String) {
        self.moduleName = moduleName
        self.widthPreferences = MenuWidthPreferences(module: moduleName)
        self.queue = DispatchQueue(label: "com.dpcau.monilite.MenuBar.\(moduleName)")
        self.oneView = Store.shared.bool(key: "\(self.moduleName)_oneView", defaultValue: self.oneView)
        self.view.identifier = NSUserInterfaceItemIdentifier(rawValue: moduleName)
        self.widthPreferences.migrateLegacyModuleWidth(combined: self.combinedModules)
        
        if self.combinedModules {
            self.oneView = true
        } else {
            self.setupMenuBarItem(self.oneView)
        }
        
        NotificationCenter.default.addObserver(self, selector: #selector(self.listenForOneView), name: .toggleOneView, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(self.listenForWidgetRearrange), name: .widgetRearrange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(self.listenForWidthChange), name: MenuWidthPreferences.didChange, object: nil)
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    public func append(_ widget: SWidget) {
        widget.toggleCallback = { [weak self, weak widget] _, state in
            guard let self, let widget else { return }
            if self.oneView {
                DispatchQueue.main.async {
                    if state && self.active && self.oneView && widget.isActive {
                        if widget.item.superview !== self.view {
                            self.view.addSubview(widget.item)
                        }
                    } else if widget.item.superview === self.view {
                        widget.item.removeFromSuperview()
                    }
                    self.recalculateWidth()
                }
            } else {
                widget.setMenuBarItem(state: state)
            }
        }
        widget.sizeCallback = { [weak self] in
            self?.recalculateWidth()
        }
        self.widgets.append(widget)
    }
    
    public func enable() {
        if self.oneView && !self.combinedModules {
            self.setupMenuBarItem(true)
        }
        self.active = true
        self.widgets.forEach{ $0.enable() }
        self.callback?()
    }
    
    public func disable() {
        self.widgets.forEach{ $0.disable() }
        self.active = false
        if self.oneView {
            self.setupMenuBarItem(false)
        }
        self.callback?()
    }
    
    private func setupMenuBarItem(_ state: Bool) {
        DispatchQueue.main.async(execute: {
            if state && self.active {
                guard self.menuBarItem == nil else { return }
                restoreNSStatusItemPosition(id: self.moduleName)
                self.menuBarItem = NSStatusBar.system.statusItem(withLength: 0)
                DispatchQueue.main.async(execute: {
                    self.menuBarItem?.autosaveName = self.moduleName
                })
                self.menuBarItem?.isVisible = true
                
                self.view.setFrameOrigin(.zero)
                self.menuBarItem?.button?.addSubview(self.view)
                self.menuBarItem?.button?.image = NSImage()
                self.menuBarItem?.button?.toolTip = "\(localizedString(self.moduleName))"
                self.menuBarItem?.button?.target = self
                self.menuBarItem?.button?.action = #selector(self.togglePopup)
                self.menuBarItem?.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
                
                self.recalculateWidth()
            } else if let item = self.menuBarItem {
                saveNSStatusItemPosition(id: self.moduleName)
                NSStatusBar.system.removeStatusItem(item)
                self.menuBarItem = nil
            }
        })
    }
    
    private func recalculateWidth() {
        guard self.active else { return }
        let widgets = self.orderedWidgets
        let moduleWidth = self.widthPreferences.requestedWidth
        let widgetWidths = widgets.map { $0.widthPreferences.requestedWidth }
        for (widget, width) in zip(widgets, widgetWidths) {
            (widget.item as? WidgetWrapper)?.prefersTightContent = moduleWidth > 0 || width > 0
        }
        
        let layout = MenuBarLayout.layout(
            naturalWidths: widgets.map { $0.item.frame.width },
            widgetWidths: widgetWidths,
            alignments: widgets.map { widget in
                switch (widget.item as? WidgetWrapper)?.preferredColumnAlignment {
                case .left: return .left
                case .right: return .right
                default: return .center
                }
            },
            moduleWidth: moduleWidth,
            spacing: Constants.Widget.spacing,
            merged: self.oneView,
            height: Constants.Widget.height
        )
        if self.oneView {
            self.view.apply(layout, widgets: widgets)
            if self.menuBarItem?.length != layout.totalWidth {
                self.menuBarItem?.length = layout.totalWidth
            }
            self.callback?()
        } else {
            for (widget, column) in zip(widgets, layout.modules) {
                widget.applyStandaloneLayout(column)
            }
        }
    }
    
    @objc private func togglePopup() {
        if let item = self.menuBarItem, let window = item.button?.window {
            NotificationCenter.default.post(name: .togglePopup, object: nil, userInfo: [
                "module": self.moduleName,
                "origin": window.frame.origin,
                "center": window.frame.width/2
            ])
        }
    }
    
    @objc private func listenForOneView(_ notification: Notification) {
        if notification.userInfo?["module"] as? String == nil {
            self.toggleOneView()
        } else if let name = notification.userInfo?["module"] as? String, name == self.moduleName, self.active {
            self.toggleOneView()
        }
    }
    
    private func toggleOneView() {
        self.activeWidgets.forEach { (w: SWidget) in
            w.disable()
        }
        
        if self.combinedModules {
            self.oneView = true
            self.setupMenuBarItem(false)
        } else {
            self.oneView = Store.shared.bool(key: "\(self.moduleName)_oneView", defaultValue: false)
            self.setupMenuBarItem(self.oneView && self.active)
        }
        
        guard self.active else { return }
        
        self.activeWidgets.forEach { (w: SWidget) in
            w.enable()
        }
    }
    
    @objc private func listenForWidgetRearrange(_ notification: Notification) {
        guard let name = notification.userInfo?["module"] as? String, name == self.moduleName else {
            return
        }
        self.recalculateWidth()
    }
    
    @objc private func listenForWidthChange(_ notification: Notification) {
        guard let module = notification.object as? String, module == self.moduleName else { return }
        self.recalculateWidth()
    }
}

public class MenuBarView: NSView {
    private var widgetTypes: [widget_t] = []
    private var widgetLayout: CombinedModulesLayout?
    
    init() {
        super.init(frame: NSRect.zero)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    fileprivate func apply(_ layout: CombinedModulesLayout, widgets: [SWidget]) {
        self.widgetTypes = widgets.map(\.type)
        self.widgetLayout = layout
        self.setFrameSize(NSSize(width: layout.totalWidth, height: layout.height))
        for (widget, column) in zip(widgets, layout.modules) {
            widget.item.setFrameOrigin(NSPoint(x: column.contentFrame.minX, y: widget.item.frame.minY))
        }
    }
    
    public func widget(atX x: CGFloat) -> widget_t? {
        guard let index = self.widgetLayout?.moduleIndex(atX: x) else { return nil }
        return self.widgetTypes[index]
    }
}
