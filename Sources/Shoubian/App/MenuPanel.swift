import AppKit
import Carbon
import SwiftUI

final class ToolboxPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 被动面板把键盘焦点留给前台应用，期间只注册退出键。
@MainActor
private final class MenuEscapeKey {
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var dismiss: (() -> Void)?
    func start() {
        guard key == nil else { return }
        let id = EventHotKeyID(signature: 0x53424553, id: 1)
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var input = EventHotKeyID()
            guard GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
                nil,MemoryLayout<EventHotKeyID>.size,nil,&input) == noErr,
                input.signature == 0x53424553, input.id == 1 else { return OSStatus(eventNotHandledErr) }
            let target = Unmanaged<MenuEscapeKey>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { target.dismiss?() }
            return noErr
        },1,&type,Unmanaged.passUnretained(self).toOpaque(),&handler)
        guard installed == noErr else { return }
        if RegisterEventHotKey(UInt32(kVK_Escape),0,id,GetApplicationEventTarget(),0,&key) != noErr { stop() }
    }
    func stop() {
        if let key { UnregisterEventHotKey(key) }; key = nil
        if let handler { RemoveEventHandler(handler) }; handler = nil
    }
}

@MainActor
final class MenuPanel: NSObject, ObservableObject {
    @Published var query = "" {
        didSet { if oldValue != query { searchIndex = 0 } }
    }
    @Published var nodeQuery = ""
    @Published var quick = ""
    @Published var searchIndex = 0
    @Published var editing: String?
    @Published var collapsed = false
    @Published var error = ""
    weak var app: AppDelegate?
    var openMain: (() -> Void)?
    static let preferredWidth: CGFloat = 360
    private var panel: ToolboxPanel?
    private var host: NSView?
    private var scroll: NSScrollView?
    private var area = CGRect.zero
    private var anchor: CGRect = .zero
    private var previousEditors: [String] = []
    var returnsToSearch: Bool { previousEditors.last == "搜索" }
    var backLabel: String { returnsToSearch ? "返回搜索" : "返回工具箱" }
    private var openedForSearch = false
    private let escapeKey = MenuEscapeKey()
    private var externalClick: Any?
    private var localEvents: Any?
    private(set) var prior: NSRunningApplication?
    private weak var button: NSStatusBarButton?
    private var observers = [NSObjectProtocol]()
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init()
    }

    func toggle(_ button: NSStatusBarButton?, deskSource: OrganizerController? = nil, startInSearch: Bool = false) {
        if let panel {
            let visible = panel.isVisible
            close(restore: visible)
            if visible { return }
        }
        guard let app else { return }
        self.button = button
        prior = NSWorkspace.shared.frontmostApplication
        openedForSearch = startInSearch
        editing = startInSearch ? "搜索" : nil
        collapsed = defaults.bool(forKey: "menu.collapsed")
        let point = button.flatMap { b in b.window?.convertToScreen(b.convert(b.bounds,to:nil)) }
        let cursor = NSEvent.mouseLocation
        let screen = button?.window?.screen ?? NSScreen.screens.first { $0.frame.contains(cursor) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let desk = deskSource ?? app.organizer
        if app.enabled(.todo) { desk.openStore() }
        let panel = prepare(app:app,desk:desk,
            anchor:point ?? CGRect(x:cursor.x,y:area.maxY,width:0,height:0),area:area)
        if startInSearch {
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.orderFrontRegardless()
            escapeKey.dismiss = { [weak self] in self?.escape() }
            escapeKey.start()
        }
        button?.highlight(true)
        externalClick = NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]) { [weak self] _ in self?.close(restore:false) }
        localEvents = NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.leftMouseDown,.rightMouseDown]) { [weak self] e in
            guard let self, let panel = self.panel, panel.isVisible else { return e }
            if e.type != .keyDown, !self.isOwnedWindow(e.window) { self.close(restore:false) }
            if e.type == .keyDown, e.keyCode == 53,
               e.window === panel || (e.window == nil && panel.isKeyWindow), !self.hasMarkedText {
                self.handleEscapeKey()
                return nil
            }
            return e
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append(center.addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close(restore:false) }
            })
        }
        observers.append(center.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let next = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                    next.processIdentifier != self.prior?.processIdentifier, next != .current else { return }
                self.close(restore:false)
            }
        })
    }

    @discardableResult
    func prepare(app:AppDelegate, desk:OrganizerController, anchor:CGRect, area:CGRect) -> ToolboxPanel {
        self.anchor = anchor; self.area = area
        if app.enabled(.brightness), !app.brightness.isRefreshing { app.brightness.refresh() }
        let panel = ToolboxPanel(contentRect:.zero,styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
        panel.isFloatingPanel = true; panel.level = .popUpMenu; panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false; panel.isOpaque = false; panel.backgroundColor = .clear
        panel.hasShadow = true; panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        panel.title = PuarBrand.name + " 快捷面板"
        panel.setAccessibilityLabel(PuarBrand.name + " 快捷面板")
        panel.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary]
        let width = min(area.width, Self.preferredWidth)
        let content = NSHostingView(rootView:MenuContent(model:self,app:app,keys:app.shortcuts,desk:desk,width:width))
        let scroll = NSScrollView()
        scroll.drawsBackground = false; scroll.borderType = .noBorder; scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true; scroll.hasVerticalScroller = true
        scroll.documentView = content
        panel.contentView = scroll
        self.panel = panel; self.scroll = scroll; host = content
        fit(resetScroll: true)
        return panel
    }
    func resizeToContent() { DispatchQueue.main.async { [weak self] in self?.fit() } }
    private func scrollToTop() {
        guard let host, let scroll else { return }
        let top = host.isFlipped ? 0 : max(0, host.bounds.height - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: top))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
    private func isOwnedWindow(_ window: NSWindow?) -> Bool {
        guard let window else { return true }
        if window === panel || window === button?.window { return true }
        var ancestor = window.parent
        while let current = ancestor {
            if current === panel { return true }
            ancestor = current.parent
        }
        let name = NSStringFromClass(type(of: window))
        return name.contains("Menu") || name.contains("Popover")
    }

    func searchRowCapacity(rowHeight: CGFloat) -> Int {
        guard area.height > 0 else { return 7 }
        let available = min(area.maxY, anchor.minY) - area.minY - 128
        return min(7, max(1, Int(available / rowHeight)))
    }
    private func fit(resetScroll: Bool = false) {
        guard let panel, let host, let scroll else { return }
        host.layoutSubtreeIfNeeded()
        let width = min(area.width, Self.preferredWidth)
        let ideal = max(100, ceil(host.fittingSize.height))
        let top = min(area.maxY,max(area.minY+1,anchor.minY))
        let height = min(ideal,max(1,top-area.minY))
        let x = max(area.minX,min(anchor.midX-width/2,area.maxX-width))
        let frame = CGRect(x:x,y:top-height,width:width,height:height)
        // 先排好新页面，再提交窗口和滚动位置，避免将旧内容按新窗口高度显示一帧。
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            host.frame = CGRect(x: 0, y: 0, width: width, height: ideal)
            if panel.frame != frame { panel.setFrame(frame, display: false) }
            scroll.layoutSubtreeIfNeeded()
            if resetScroll { scrollToTop() }
            else { scroll.reflectScrolledClipView(scroll.contentView) }
        }
    }
    var hasMarkedText: Bool {
        if let client = panel?.firstResponder as? NSTextInputClient { return client.hasMarkedText() }
        return ((panel?.firstResponder as? NSTextField)?.currentEditor() as? NSTextView)?.hasMarkedText() == true
    }
    func begin(_ name: String) {
        guard editing != name else { return }
        if let editing { previousEditors.append(editing) }
        error = ""
        if name == "搜索" { query = ""; searchIndex = 0 }
        editing = name
        fit(resetScroll: true)
        if name != "窗口管理" {
            escapeKey.stop()
            panel?.makeKeyAndOrderFront(nil)
        }
    }
    func moveSearch(_ delta: Int, count: Int) {
        guard count > 0 else { searchIndex = 0; return }
        searchIndex = min(max(0, searchIndex + delta), count - 1)
    }

    func selectTasks(_ value: Bool) {
        guard collapsed != value else { return }
        collapsed = value
        defaults.set(value, forKey: "menu.collapsed")
        fit(resetScroll: true)
    }

    func showMain() {
        close(restore: false)
        openMain?()
    }

    func handleEscapeKey() {
        guard !hasMarkedText else { return }
        if editing == "网络代理", !nodeQuery.isEmpty {
            nodeQuery = ""
            return
        }
        escape()
    }

    func escape() {
        guard !hasMarkedText else { return }
        guard let current = editing else { close(); return }
        if current == "搜索", openedForSearch, previousEditors.isEmpty { close(); return }
        if current == "待办" { quick = "" }
        if current == "网络代理" { nodeQuery = "" }
        if current == "搜索" { query = ""; searchIndex = 0 }
        editing = previousEditors.popLast()
        error = ""
        // 保留面板的焦点，避免同一次退出按键在返回后又触发关闭。
        panel?.makeFirstResponder(nil)
        fit(resetScroll: true)
    }
    func close(restore: Bool = true) {
        escapeKey.stop()
        if let externalClick { NSEvent.removeMonitor(externalClick) }; externalClick = nil
        if let localEvents { NSEvent.removeMonitor(localEvents) }; localEvents = nil
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers.removeAll()
        button?.highlight(false)
        button = nil
        if let panel {
            panel.orderOut(nil)
            scroll?.documentView = nil
            panel.contentView = nil
            panel.close()
        }
        host = nil; scroll = nil; self.panel = nil
        previousEditors.removeAll()
        openedForSearch = false
        editing = nil
        error = ""
        query = ""
        nodeQuery = ""
        searchIndex = 0
        if restore, NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
           let prior, prior.processIdentifier != ProcessInfo.processInfo.processIdentifier, !prior.isTerminated { prior.activate(options:[]) }
        prior = nil
    }
}

