import AppKit
import SwiftUI

private final class ClipKeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
private final class ClipTable: NSTableView {
    var menuForRow: ((Int) -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0 else { return nil }
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        return menuForRow?(row)
    }
    var typeToSearch: ((NSEvent) -> Void)?
    override func keyDown(with event: NSEvent) {
        if event.isClipSearchInput {
            typeToSearch?(event)
        } else { super.keyDown(with: event) }
    }
}

final class ClipRow: NSTableRowView {
    static var fill: NSColor { ClipPalette.selection }
    static let titleInk = ClipPalette.ink
    static let detailInk = ClipPalette.secondary

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func drawSelection(in dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 5, dy: 2)
        let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
        Self.fill.setFill()
        path.fill()
        let marker = NSRect(x: rect.minX + 2, y: rect.midY - 8, width: 3, height: 16)
        ClipPalette.selectionEdge.setFill()
        NSBezierPath(roundedRect: marker, xRadius: 1.5, yRadius: 1.5).fill()
        let match = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
        if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast || match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua {
            Self.titleInk.setStroke()
            path.lineWidth = 1.5
            path.stroke()
        }
    }
}

@MainActor
final class ClipPopup: NSObject, NSTableViewDelegate, NSTableViewDataSource, NSSearchFieldDelegate, NSWindowDelegate {
    let window: NSPanel = ClipKeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    var isVisible: Bool { window.isVisible }
    private unowned let owner: ClipboardController
    private let search = NSSearchField()
    private let tabs = NSSegmentedControl()
    private let groupButton = NSButton()
    private var groupID: UUID?
    private let toolbarLeading = NSView()
    private let toolbarTrailing = NSView()
    private let toolbarGap = NSView()
    private let count = NSTextField(labelWithString: "")
    private let table = ClipTable()
    private let shelf = ClipShelfModel()
    private lazy var shelfHost = ClipShelfHost(rootView: ClipShelf(model: shelf))
    private var isShelf: Bool { owner.presentation == .shelf }
    private var resultsView: NSView { isShelf ? shelfHost : table }
    private let rowsScroll = NSScrollView()
    private let body = NSView()
    private var previewPanel: ClipPreviewPanel?
    var ownsKeyWindow: Bool { window.isKeyWindow || previewPanel?.isKeyWindow == true }
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private let emptyButton = ClipPillButton()
    private let empty = NSStackView()
    private let hint = NSTextField(labelWithString: "")
    private let actionHint = ClipPillButton()
    private let more = NSButton()
    private var items: [ClipItem] = []
    private var selection: [Int: UUID] = [:]
    private var queries = ["", ""]
    private var tab = 0
    private var ignoreSelection = false
    private var monitor: Any?
    private var anchor: ClipAnchor?
    private var menuActive = false
    private var showing = false
    private var selected: ClipItem? {
        guard owner.status.isEmpty, let id = selection[tab] else { return nil }
        return items.first { $0.id == id }
    }

    init(owner: ClipboardController) {
        self.owner = owner
        super.init()
        configure()
    }

    private func configure() {
        window.delegate = self
        window.title = "快捷剪贴板"
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.level = .popUpMenu
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.isFloatingPanel = true
        let surface = ClipPanelSurface()
        surface.wantsLayer = true
        window.contentView = surface
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.distribution = .fill
        stack.spacing = 0
        fill(stack, in: surface)

        search.isBezeled = false
        (search.cell as? NSSearchFieldCell)?.searchButtonCell = nil
        search.drawsBackground = false
        search.focusRingType = .none
        search.font = .systemFont(ofSize: 13)
        search.textColor = ClipPalette.ink
        search.delegate = self
        search.setAccessibilityLabel("搜索剪贴记录")
        search.toolTip = "搜索剪贴记录（⌘F）"
        search.sendsSearchStringImmediately = true
        let searchWell = NSBox()
        searchWell.boxType = .custom
        searchWell.titlePosition = .noTitle
        searchWell.cornerRadius = 8
        searchWell.borderColor = ClipPalette.border
        searchWell.borderWidth = ClipPalette.hairline(in: surface)
        searchWell.fillColor = ClipPalette.card
        searchWell.contentViewMargins = NSSize(width: 6, height: 0)
        let searchContent = NSView()
        searchWell.contentView = searchContent
        let lens = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)!)
        lens.setAccessibilityElement(false)
        lens.contentTintColor = ClipPalette.secondary
        lens.translatesAutoresizingMaskIntoConstraints = false
        searchContent.addSubview(lens)
        search.translatesAutoresizingMaskIntoConstraints = false
        searchContent.addSubview(search)
        NSLayoutConstraint.activate([
            lens.leadingAnchor.constraint(equalTo: searchContent.leadingAnchor, constant: 2),
            lens.widthAnchor.constraint(equalToConstant: 13),
            lens.centerYAnchor.constraint(equalTo: searchContent.centerYAnchor),
            search.leadingAnchor.constraint(equalTo: lens.trailingAnchor, constant: 8),
            search.trailingAnchor.constraint(equalTo: searchContent.trailingAnchor),
            search.centerYAnchor.constraint(equalTo: searchContent.centerYAnchor),
            searchWell.heightAnchor.constraint(equalToConstant: 27)
        ])
        let optionsLabel = "剪贴板选项"
        more.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: nil)
        more.setAccessibilityLabel(optionsLabel)
        more.toolTip = optionsLabel
        more.isBordered = false
        more.contentTintColor = ClipPalette.secondary
        more.target = self
        more.action = #selector(options)
        tabs.cell = ClipTabCell()
        tabs.segmentCount = 2
        tabs.trackingMode = .selectOne
        tabs.segmentDistribution = .fillEqually
        tabs.setLabel("历史", forSegment: 0)
        tabs.setLabel("片段", forSegment: 1)
        tabs.selectedSegment = 0
        tabs.segmentStyle = .texturedRounded
        tabs.controlSize = .small
        tabs.target = self
        tabs.action = #selector(changeTab)
        tabs.setAccessibilityLabel("记录范围")
        groupButton.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        groupButton.imagePosition = .imageLeading
        groupButton.font = .systemFont(ofSize: 12)
        groupButton.isBordered = false
        groupButton.cell?.lineBreakMode = .byTruncatingTail
        groupButton.target = self
        groupButton.action = #selector(chooseGroup)
        groupButton.widthAnchor.constraint(lessThanOrEqualToConstant: 96).isActive = true
        groupButton.isHidden = true
        count.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        count.textColor = ClipPalette.secondary
        search.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tabs.setContentHuggingPriority(.required, for: .horizontal)
        toolbarGap.setContentHuggingPriority(.init(1), for: .horizontal)
        searchWell.widthAnchor.constraint(lessThanOrEqualToConstant: 260).isActive = true
        let ideal = searchWell.widthAnchor.constraint(equalToConstant: 240)
        ideal.priority = .defaultLow
        ideal.isActive = true
        tabs.heightAnchor.constraint(equalToConstant: 27).isActive = true
        addRow([toolbarLeading, tabs, groupButton, toolbarGap, searchWell, toolbarTrailing, more], height: 46, in: stack)
        toolbarLeading.widthAnchor.constraint(equalTo: toolbarTrailing.widthAnchor).isActive = true
        toolbarLeading.isHidden = true
        toolbarTrailing.isHidden = true
        divider(in: stack)

        stack.addArrangedSubview(body)
        body.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        rowsScroll.hasVerticalScroller = true
        rowsScroll.autohidesScrollers = true
        rowsScroll.drawsBackground = false
        fill(rowsScroll, in: body)
        let column = NSTableColumn(identifier: .init("record"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.autoresizingMask = [.width]
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.style = .plain
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.rowHeight = 41
        table.backgroundColor = .clear
        table.focusRingType = .none
        table.delegate = self
        table.dataSource = self
        table.allowsEmptySelection = false
        table.target = self
        table.action = #selector(clickRow)
        table.setAccessibilityLabel("剪贴记录")
        rowsScroll.documentView = table
        fill(shelfHost, in: body)
        shelfHost.sizingOptions = []
        shelf.select = { [weak self] item in self?.selectCard(item) }
        shelf.accept = { [weak self] item in self?.owner.accept(item) }
        shelf.actions = { [weak self] item in
            self?.selectCard(item)
            self?.selectedMenu()
        }
        table.menuForRow = { [weak self] row in
            guard let self, self.items.indices.contains(row) else { return nil }
            return self.actionsMenu(for: self.items[row])
        }
        table.typeToSearch = { [weak self] event in
            guard let self else { return }
            self.window.makeFirstResponder(self.search)
            (self.search.currentEditor() as? NSTextView)?.keyDown(with: event)
        }

        shelfHost.typeToSearch = table.typeToSearch
        empty.orientation = .vertical
        empty.alignment = .centerX
        empty.spacing = 8
        emptyLabel.textColor = ClipPalette.secondary
        emptyLabel.alignment = .center
        emptyLabel.font = .systemFont(ofSize: 13)
        empty.addArrangedSubview(emptyLabel)
        empty.addArrangedSubview(emptyButton)
        emptyButton.target = self
        emptyButton.action = #selector(emptyAction)
        empty.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(empty)
        NSLayoutConstraint.activate([empty.centerXAnchor.constraint(equalTo: body.centerXAnchor),
                                     empty.centerYAnchor.constraint(equalTo: body.centerYAnchor),
                                     empty.widthAnchor.constraint(lessThanOrEqualTo: body.widthAnchor, constant: -24)])
        divider(in: stack)
        hint.font = .systemFont(ofSize: 10.5)
        hint.textColor = ClipPalette.secondary
        hint.lineBreakMode = .byTruncatingTail
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        actionHint.target = self
        actionHint.action = #selector(accept)
        addRow([count, hint, NSView(), actionHint], height: 32, in: stack)
    }
    private func fill(_ child: NSView, in parent: NSView) {
        child.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(child)
        NSLayoutConstraint.activate([child.leadingAnchor.constraint(equalTo: parent.leadingAnchor), child.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
                                     child.topAnchor.constraint(equalTo: parent.topAnchor), child.bottomAnchor.constraint(equalTo: parent.bottomAnchor)])
    }
    private func addRow(_ views: [NSView], height: CGFloat, in stack: NSStackView) {
        let row = ClipChromeRow(views: views)
        row.orientation = .horizontal
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        let h = row.heightAnchor.constraint(equalToConstant: height)
        h.priority = .defaultHigh
        h.isActive = true
    }
    private func divider(in stack: NSStackView) {
        let line = NSBox()
        line.boxType = .custom
        line.titlePosition = .noTitle
        line.borderWidth = 0
        line.fillColor = ClipPalette.border
        line.contentViewMargins = .zero
        stack.addArrangedSubview(line)
        line.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        line.heightAnchor.constraint(equalToConstant: ClipPalette.hairline(in: stack)).isActive = true
    }

    func present(at anchor: ClipAnchor) {
        self.anchor = anchor
        reload()
        if isShelf && !window.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let slide = CATransition()
            slide.type = .moveIn
            switch owner.edge {
            case .bottom: slide.subtype = .fromBottom
            case .top: slide.subtype = .fromTop
            case .left: slide.subtype = .fromLeft
            case .right: slide.subtype = .fromRight
            }
            slide.duration = 0.16
            window.contentView?.layer?.add(slide, forKey: "showShelf")
        }
        showing = true
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(resultsView)
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { [weak self] event in
                guard let self, event.window === self.window || (self.previewPanel != nil && event.window === self.previewPanel),
                      self.window.attachedSheet == nil, !self.menuActive else { return event }
                if event.type == .scrollWheel {
                    return event.window === self.window && self.handleWheel(event) ? nil : event
                }
                return self.handle(event) ? nil : event
            }
        }
    }
    func hide() {
        showing = false
        closePreview(restoreFocus: false)
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        window.orderOut(nil)
    }
    func endSession() {
        if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .abort) }
        hide()
        anchor = nil
        selection.removeAll()
        queries = ["", ""]
        groupID = nil
        menuActive = false
        tab = 0
        tabs.selectedSegment = 0
        search.abortEditing()
        search.stringValue = ""
        items.removeAll()
        shelf.items = []
        shelf.selected = nil
        table.reloadData()
    }
    func windowDidResignKey(_ notification: Notification) {
        let leftPreview = notification.object as? NSWindow === previewPanel
        DispatchQueue.main.async { [weak self] in
            guard let self, self.showing, !self.menuActive, self.window.attachedSheet == nil else { return }
            if leftPreview && self.window.isKeyWindow {
                self.closePreview(restoreFocus: false)
            } else if !self.ownsKeyWindow {
                self.owner.dismiss(returnFocus: false)
            }
        }
    }
    func reload() {
        let groups = owner.snippetLibrary.groups.filter(\.enabled)
        let currentGroup = groups.first { $0.id == groupID }
        groupID = currentGroup?.id
        groupButton.title = currentGroup?.name ?? ""
        groupButton.contentTintColor = currentGroup == nil ? ClipPalette.secondary : ClipPalette.selectionEdge
        groupButton.isHidden = tab == 0 || groups.isEmpty
        let groupLabel = "选择分组（\(currentGroup?.name ?? "全部片段")）"
        groupButton.setAccessibilityLabel(groupLabel)
        groupButton.toolTip = groupLabel
        items = owner.rows(snippets: tab == 1, query: queries[tab], group: groupID, quickAccess: true)
        if let previewPanel, !owner.status.isEmpty || !items.contains(where: { $0.id == previewPanel.itemID }) {
            closePreview(restoreFocus: true)
        }
        let idx = items.firstIndex(where: { $0.id == selection[tab] }) ?? 0
        selection[tab] = items.isEmpty ? nil : items[idx].id
        if isShelf {
            shelf.edge = owner.edge
            shelf.items = items
            shelf.selected = selection[tab]
        } else {
            ignoreSelection = true
            table.reloadData()
            if !items.isEmpty { table.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false) }
            ignoreSelection = false
        }
        let wideShelf = isShelf && owner.edge.isHorizontal && (anchor?.screen.visible.width ?? 0) >= 650
        toolbarGap.isHidden = wideShelf
        toolbarLeading.isHidden = !wideShelf
        toolbarTrailing.isHidden = !wideShelf
        tabs.controlSize = isShelf ? .regular : .small
        tabs.setLabel(isShelf ? "历史记录" : "历史", forSegment: 0)
        tabs.setLabel(isShelf ? "常用片段" : "片段", forSegment: 1)
        search.placeholderString = tab == 0 ? "搜索历史" : "搜索片段"
        let hasError = !owner.status.isEmpty
        shelfHost.isHidden = !isShelf || items.isEmpty || hasError
        rowsScroll.isHidden = isShelf || items.isEmpty || hasError
        empty.isHidden = !hasError && !items.isEmpty
        emptyButton.isHidden = false
        if hasError { emptyLabel.stringValue = owner.status; emptyButton.title = "重试" }
        else if !queries[tab].isEmpty { emptyLabel.stringValue = "没有匹配的记录"; emptyButton.title = "清除搜索" }
        else if tab == 1 { emptyLabel.stringValue = groupID == nil ? "还没有可用片段" : "这个分组还没有可用片段"; emptyButton.title = "新建片段" }
        else if !owner.historyEnabled { emptyLabel.stringValue = "剪贴板历史已关闭"; emptyButton.title = "启用历史…" }
        else { emptyLabel.stringValue = owner.paused ? "历史记录已暂停" : "还没有历史记录"; emptyButton.title = "查看片段" }
        count.stringValue = items.isEmpty || hasError ? "" : "\(idx + 1) / \(items.count)"
        let arrows = isShelf && owner.edge.isHorizontal ? "← →" : "↑ ↓"
        hint.stringValue = items.isEmpty || hasError ? "esc 关闭" : "\(arrows) 选择　空格 预览"
        if owner.paused && tab == 0 { hint.stringValue = "已暂停记录" }
        actionHint.title = owner.canOfferPaste ? "↵  粘贴到\(owner.destination)" : "↵  复制并返回"
        actionHint.isHidden = items.isEmpty || hasError
        let listHeight = items.prefix(owner.caretVisibleCount).reduce(CGFloat.zero) { $0 + ClipCell.height(for: $1) + table.intercellSpacing.height }
        let wanted: CGFloat = 80 + max(86, listHeight)
        if let anchor {
            let frame = isShelf ? owner.edge.frame(in: anchor.screen.visible) : anchor.panelFrame(height: wanted)
            if window.frame != frame {
                window.setFrame(frame, display: showing)
                if let previewPanel, !previewPanel.redock(beside: window.frame, in: anchor.screen.visible) {
                    closePreview(restoreFocus: true)
                }
            }
            window.contentView?.layoutSubtreeIfNeeded()
            if !rowsScroll.isHidden, table.selectedRow >= 0 { table.scrollRowToVisible(table.selectedRow) }
        }
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        items.indices.contains(row) ? ClipCell.height(for: items[row]) : tableView.rowHeight
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("clipRow")
        let view = tableView.makeView(withIdentifier: id, owner: self) as? ClipRow ?? ClipRow()
        view.identifier = id
        return view
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard items.indices.contains(row) else { return nil }
        let item = items[row]
        let view = tableView.makeView(withIdentifier: .init("clipCell"), owner: self) as? ClipCell ?? ClipCell()
        view.configure(item, snippets: tab == 1, index: row, selected: row == tableView.selectedRow)
        view.more.target = self
        view.more.action = #selector(rowMenu(_:))
        view.more.tag = row
        return view
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        table.enumerateAvailableRowViews { row, idx in
            (row.view(atColumn: 0) as? ClipCell)?.showSelection(idx == self.table.selectedRow)
        }
        guard !isShelf, !ignoreSelection, items.indices.contains(table.selectedRow) else { return }
        let item = items[table.selectedRow]
        selection[tab] = item.id
        count.stringValue = "\(table.selectedRow + 1) / \(items.count)"
    }
    func controlTextDidChange(_ obj: Notification) {
        queries[tab] = search.stringValue
        closePreview(restoreFocus: false)
        reload()
    }
    private func handleWheel(_ event: NSEvent) -> Bool {
        guard isShelf, owner.edge.isHorizontal, !shelfHost.isHidden, !event.hasPreciseScrollingDeltas,
              event.scrollingDeltaX == 0, event.scrollingDeltaY != 0,
              shelfHost.bounds.contains(shelfHost.convert(event.locationInWindow, from: nil)),
              let current = items.firstIndex(where: { $0.id == shelf.selected }) else { return false }
        let index = max(0, min(items.count - 1, current + (event.scrollingDeltaY < 0 ? 1 : -1)))
        selectCard(items[index])
        return true
    }

    func handle(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if let previewPanel, event.window === previewPanel || event.keyCode == 53 || event.keyCode == 49 {
            switch event.keyCode {
            case 49, 53:
                closePreview(restoreFocus: true)
                return true
            case 36, 76:
                accept()
                return true
            case 123, 124, 125, 126:
                guard mods.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
                let horizontalKey = event.keyCode == 123 || event.keyCode == 124
                if horizontalKey && (!isShelf || !owner.edge.isHorizontal) { return false }
                let delta = event.keyCode == 125 || event.keyCode == 124 ? 1 : -1
                moveSelection(delta: delta, keepPreviewFocus: true)
                syncPreviewToSelection()
                return true
            default: return false
            }
        }
        let editor = search.currentEditor() as? NSTextView
        if editor?.hasMarkedText() == true { return false }
        // 全键盘控制聚焦到按钮或分段器时，激活与导航交给原生控件。
        if window.firstResponder is NSButton || window.firstResponder is NSSegmentedControl,
           [36, 49, 76, 123, 124, 125, 126].contains(event.keyCode) { return false }
        if mods.intersection([.command, .control, .option, .shift]) == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "f":
                window.makeFirstResponder(search)
                search.currentEditor()?.selectAll(nil)
                return true
            case "c" where window.firstResponder === resultsView:
                guard let selected else { return false }
                owner.accept(selected, copyOnly: true)
                return true
            default: break
            }
        }
        if mods == .command, let digits = event.charactersIgnoringModifiers,
           digits.count == 1, let digit = Int(digits), (1...9).contains(digit),
           owner.status.isEmpty, items.indices.contains(digit - 1) {
            owner.accept(items[digit - 1])
            return true
        }
        switch event.keyCode {
        case 53:
            owner.dismiss(returnFocus: true)
        case 36, 76:
            if mods.contains(.control) { selectedMenu() }
            else if !empty.isHidden { emptyButton.performClick(nil) }
            else { accept() }
        case 123, 124, 125, 126:
            let horizontalKey = event.keyCode == 123 || event.keyCode == 124
            if horizontalKey && (!isShelf || !owner.edge.isHorizontal || editor != nil) { return false }
            let delta = event.keyCode == 125 || event.keyCode == 124 ? 1 : -1
            moveSelection(delta: delta, fromEditor: editor != nil, keepPreviewFocus: false)
            if previewPanel != nil { syncPreviewToSelection() }
        case 49 where editor == nil && !mods.contains(.command):
            openPreview()
        case 48 where mods.contains(.control):
            tabs.selectedSegment = 1 - tab
            changeTab()
        default: return false
        }
        return true
    }

    private func moveSelection(delta: Int, fromEditor: Bool = false, keepPreviewFocus: Bool) {
        let previous = items.firstIndex { $0.id == selection[tab] } ?? 0
        if !keepPreviewFocus { window.makeFirstResponder(resultsView) }
        guard !items.isEmpty else { return }
        let idx = (fromEditor && delta == 1) ? max(previous, 0) : max(0, min(items.count - 1, previous + delta))
        if isShelf {
            selectCard(items[idx], takeFocus: !keepPreviewFocus)
        } else {
            table.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
            table.scrollRowToVisible(idx)
            selection[tab] = items[idx].id
            count.stringValue = "\(idx + 1) / \(items.count)"
        }
    }

    private func syncPreviewToSelection() {
        guard let panel = previewPanel, let selected, selected.id != panel.itemID,
              let screen = window.screen?.visibleFrame ?? anchor?.screen.visible ?? NSScreen.main?.visibleFrame else { return }
        if !panel.update(item: selected, owner: owner, beside: window.frame, in: screen) {
            closePreview(restoreFocus: true)
        }
    }

    private func openPreview() {
        guard let selected, let screen = window.screen?.visibleFrame ?? anchor?.screen.visible ?? NSScreen.main?.visibleFrame else { return }
        guard let panel = ClipPreviewPanel(item: selected, owner: owner, parent: window, screen: screen) else { return }
        previewPanel = panel
        panel.appearance = window.appearance
        panel.delegate = self
        window.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
    }

    private func closePreview(restoreFocus: Bool) {
        guard let panel = previewPanel else { return }
        previewPanel = nil
        panel.delegate = nil
        panel.dismiss()
        if restoreFocus && showing {
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(resultsView)
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === previewPanel {
            closePreview(restoreFocus: true)
            return false
        }
        return true
    }

    func applyPresentation() {
        closePreview(restoreFocus: true)
        reload()
        if showing { window.makeFirstResponder(resultsView) }
    }

    private func selectCard(_ item: ClipItem, takeFocus: Bool = true) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        selection[tab] = item.id
        shelf.selected = item.id
        count.stringValue = "\(index + 1) / \(items.count)"
        if takeFocus { window.makeFirstResponder(shelfHost) }
    }

    @objc private func clickRow() {
        guard items.indices.contains(table.clickedRow) else { return }
        owner.accept(items[table.clickedRow])
    }
    @objc private func accept() { if let selected { owner.accept(selected) } }
    @objc private func changeTab() {
        closePreview(restoreFocus: true)
        tab = tabs.selectedSegment
        search.stringValue = queries[tab]
        reload()
        window.makeFirstResponder(resultsView)
    }
    func selectSnippet(_ id: UUID) {
        tabs.selectedSegment = 1
        queries[1] = ""
        if let groupID, owner.snippets.first(where: { $0.id == id })?.snippetGroupID != groupID { self.groupID = nil }
        selection[1] = id
        changeTab()
    }
    @objc private func emptyAction() {
        if !owner.status.isEmpty { owner.refresh() }
        else if !queries[tab].isEmpty { search.stringValue = ""; queries[tab] = ""; reload(); window.makeFirstResponder(search) }
        else if tab == 1 { newSnippet() }
        else if !owner.historyEnabled { owner.confirmEnable(from: window) }
        else { tabs.selectedSegment = 1; changeTab() }
    }
    @objc private func options() {
        let menu = NSMenu()
        let styleMenu = NSMenu()
        for style in ClipPresentation.allCases {
            let choice = styleMenu.addItem(withTitle: style.title, action: #selector(changeStyle(_:)), keyEquivalent: "")
            choice.target = self
            choice.representedObject = style.rawValue
            choice.state = owner.presentation == style ? .on : .off
        }
        if isShelf {
            styleMenu.addItem(.separator())
            for edge in ClipPanelEdge.allCases {
                let choice = styleMenu.addItem(withTitle: edge.title, action: #selector(changeEdge(_:)), keyEquivalent: "")
                choice.target = self
                choice.representedObject = edge.rawValue
                choice.state = owner.edge == edge ? .on : .off
            }
        } else {
            styleMenu.addItem(.separator())
            for visibleCount in ClipPref.caretVisibleCountOptions {
                let choice = styleMenu.addItem(withTitle: "展示 \(visibleCount) 条", action: #selector(changeCaretVisibleCount(_:)), keyEquivalent: "")
                choice.target = self
                choice.tag = visibleCount
                choice.state = owner.caretVisibleCount == visibleCount ? .on : .off
            }
        }
        menu.addItem(withTitle: "显示方式", action: nil, keyEquivalent: "").submenu = styleMenu
        menu.addItem(withTitle: "新建片段…", action: #selector(newSnippet), keyEquivalent: "").target = self
        if owner.openSnippetLibrary != nil {
            menu.addItem(withTitle: "管理常用片段…", action: #selector(manageSnippets), keyEquivalent: "").target = self
        }
        if owner.historyEnabled {
            menu.addItem(withTitle: owner.paused ? "继续记录" : "暂停记录", action: #selector(pause), keyEquivalent: "").target = self
        }
        menu.addItem(withTitle: "剪贴板设置…", action: #selector(settings), keyEquivalent: "").target = self
        menuActive = true
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: more.bounds.minY), in: more)
        menuActive = false
    }
    @objc private func changeStyle(_ item: NSMenuItem) {
        if let raw = item.representedObject as? String, let style = ClipPresentation(rawValue: raw) {
            owner.setPresentation(style)
        }
    }
    @objc private func changeEdge(_ item: NSMenuItem) {
        if let raw = item.representedObject as? String, let edge = ClipPanelEdge(rawValue: raw) {
            owner.setPresentation(.shelf, edge: edge)
        }
    }
    @objc private func changeCaretVisibleCount(_ item: NSMenuItem) {
        owner.setPreference(item.tag, key: ClipPref.caretVisibleCount)
    }
    @objc private func pause() { owner.setPreference(!owner.paused, key: ClipPref.paused) }
    @objc private func settings() { owner.showSettings() }
    @objc private func manageSnippets() {
        owner.dismiss(returnFocus: false)
        owner.showingSnippetLibrary = true
        owner.openSnippetLibrary?()
    }
    @objc private func newSnippet() {
        let current = owner.snippetLibrary.groups.first { $0.id == groupID }
        owner.edit(nil, group: tab == 1 ? current?.name ?? "常用" : "常用")
    }
    @objc private func chooseGroup() {
        let menu = NSMenu()
        func add(_ name: String, id: UUID?) {
            let choice = menu.addItem(withTitle: name, action: #selector(switchGroup(_:)), keyEquivalent: "")
            choice.target = self
            choice.representedObject = id
            choice.state = groupID == id ? .on : .off
        }
        add("全部片段", id: nil)
        menu.addItem(.separator())
        for group in owner.snippetLibrary.groups where group.enabled { add(group.name, id: group.id) }
        menuActive = true
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: groupButton.bounds.minY), in: groupButton)
        menuActive = false
    }
    @objc private func switchGroup(_ sender: NSMenuItem) {
        groupID = sender.representedObject as? UUID
        closePreview(restoreFocus: false)
        reload()
        window.makeFirstResponder(resultsView)
    }
    @objc private func rowMenu(_ sender: NSButton) {
        table.selectRowIndexes(IndexSet(integer: sender.tag), byExtendingSelection: false)
        selectedMenu()
    }
    private func actionsMenu(for item: ClipItem) -> NSMenu {
        let menu = NSMenu()
        func add(_ name: String, _ selector: Selector) { menu.addItem(withTitle: name, action: selector, keyEquivalent: "").target = self }
        let copy = menu.addItem(withTitle: item.isImage ? "复制图片" : "复制原文", action: #selector(copyItem(_:)), keyEquivalent: "c")
        copy.target = self
        copy.representedObject = item
        if let singleLine = item.singleLineText {
            let action = menu.addItem(withTitle: "压缩为单行并复制", action: #selector(copyItem(_:)), keyEquivalent: "")
            action.target = self
            action.representedObject = item.replacingText(with: singleLine)
        }
        if !item.isImage, owner.onTranslate != nil { add("翻译所选文本", #selector(translate)) }
        if !item.isImage, owner.onTodo != nil { add("新建待办…", #selector(todo)) }
        if !item.isImage && tab == 0 { add("收藏为片段", #selector(favorite)) } else if tab == 1 {
            add("编辑片段…", #selector(edit))
            add("删除片段…", #selector(deleteItem))
        }
        menu.setAccessibilityLabel("「\(item.title)」的操作")
        return menu
    }

    private func selectedMenu() {
        guard let item = selected, let anchor else { return }
        let menu = actionsMenu(for: item)
        menuActive = true
        if isShelf {
            let mouse = NSEvent.mouseLocation
            let origin = window.frame.contains(mouse) ? mouse : CGPoint(x: window.frame.midX, y: window.frame.midY)
            menu.popUp(positioning: nil, at: origin, in: nil)
            menuActive = false
            return
        }
        let rowRect = table.convert(table.rect(ofRow: table.selectedRow), to: nil)
        let screenRow = window.convertToScreen(rowRect)
        let size = menu.size
        let right = window.frame.maxX - 2
        let left = window.frame.minX - size.width + 2
        let visible = anchor.screen.visible
        let x = max(visible.minX, min(visible.maxX - size.width, right + size.width <= visible.maxX ? right : left))
        let y = max(visible.minY + size.height, min(visible.maxY, screenRow.maxY))
        menu.popUp(positioning: nil, at: NSPoint(x: x, y: y), in: nil)
        menuActive = false
    }
    @objc private func copyItem(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? ClipItem else { return }
        owner.accept(item, copyOnly: true)
    }
    @objc private func translate() { if let selected { owner.transfer(selected, todo: false) } }
    @objc private func todo() { if let selected { owner.transfer(selected, todo: true) } }
    @objc private func favorite() { if let selected { owner.favorite(selected) } }
    @objc private func edit() { owner.edit(selected) }
    @objc private func deleteItem() { if let selected { owner.remove(selected) } }
}

final class ClipActionsButton: NSButton {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
}

private final class ClipChromeRow: NSStackView {
    override func draw(_ dirtyRect: NSRect) {
        ClipPalette.canvas.setFill()
        bounds.fill()
        super.draw(dirtyRect)
    }
}

private final class ClipPillButton: NSButton {
    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        font = .systemFont(ofSize: 11, weight: .semibold)
        contentTintColor = ClipPalette.accentInk
        lineBreakMode = .byTruncatingTail
    }
    required init?(coder: NSCoder) { nil }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
    override var intrinsicContentSize: NSSize {
        NSSize(width: super.intrinsicContentSize.width + 18, height: 23)
    }
    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let pill = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        ClipPalette.selection.setFill()
        pill.fill()
        ClipPalette.accent.withAlphaComponent(isHighlighted ? 0.65 : 0.3).setStroke()
        pill.lineWidth = ClipPalette.hairline(in: self)
        pill.stroke()
        super.draw(dirtyRect)
    }
}

private final class ClipIcon: NSImageView {
    private var kind = ClipContentKind.text
    private var isThumbnail = false
    override var wantsUpdateLayer: Bool { false }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    func show(_ item: ClipItem, snippet: Bool) {
        kind = ClipContentKind(item, snippet: snippet)
        if case .color = kind {
            isThumbnail = false
            contentTintColor = nil
            image = nil
        } else if let data = item.thumbnail, let thumbnail = NSImage(data: data) {
            isThumbnail = true
            contentTintColor = nil
            image = thumbnail
        } else {
            isThumbnail = false
            contentTintColor = kind.ink
            symbolConfiguration = .init(pointSize: 12.5, weight: .medium)
            image = NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil)
            imageScaling = .scaleNone
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let pixel = ClipPalette.hairline(in: self)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: pixel / 2, dy: pixel / 2), xRadius: 7, yRadius: 7)
        if case .color(let swatch) = kind {
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            if swatch.alpha < 1, let context = NSGraphicsContext.current?.cgContext {
                ClipPalette.checkerBase.setFill()
                bounds.fill()
                context.setFillColor(ClipPalette.checkerAlternate.cgColor)
                context.addPath(ClipboardTransparencyGrid.checks(in: bounds.size, side: 4).cgPath)
                context.fillPath()
            }
            swatch.nsColor.setFill()
            bounds.fill(using: .sourceOver)
            NSGraphicsContext.restoreGraphicsState()
            ClipPalette.ink.withAlphaComponent(0.22).setStroke()
            path.lineWidth = pixel
            path.stroke()
            return
        }
        kind.tint.setFill()
        path.fill()
        if isThumbnail, let image {
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            let side = min(image.size.width, image.size.height)
            let crop = NSRect(x: (image.size.width - side) / 2, y: (image.size.height - side) / 2, width: side, height: side)
            image.draw(in: bounds, from: crop, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
            ClipPalette.border.setStroke()
            path.lineWidth = pixel
            path.stroke()
        } else {
            super.draw(dirtyRect)
        }
    }
}

final class ClipCell: NSTableCellView {
    static func height(for item: ClipItem) -> CGFloat { item.preview.isEmpty ? 36 : 46 }
    private static let previewSpacing: CGFloat = 1
    private let shortcut = ClipKeycapView()
    private var titleCentered: NSLayoutConstraint!
    private let icon = ClipIcon()
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let metadata = NSTextField(labelWithString: "")
    let more = ClipActionsButton()

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = .init("clipCell")
        title.font = .systemFont(ofSize: 13, weight: .medium)
        title.textColor = ClipRow.titleInk
        subtitle.font = .systemFont(ofSize: 11.5)
        subtitle.textColor = ClipRow.detailInk
        metadata.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        metadata.textColor = ClipRow.detailInk
        metadata.alignment = .right
        let actionsLabel = "所选记录的更多操作"
        more.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
        more.contentTintColor = ClipPalette.accentInk
        more.setAccessibilityLabel(actionsLabel)
        more.toolTip = actionsLabel + "（⌃↩）"
        more.isBordered = false
        more.controlSize = .small
        for field in [title, subtitle, metadata] {
            field.lineBreakMode = .byTruncatingTail
            field.maximumNumberOfLines = 1
        }
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        metadata.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        metadata.lineBreakMode = .byTruncatingMiddle
        for view in [icon, title, subtitle, metadata, shortcut, more] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        titleCentered = title.centerYAnchor.constraint(equalTo: centerYAnchor)
        // 键帽与更多按钮共用右端槽位，第十行起没有键帽时也保留来源列的位置。
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 13),
            icon.widthAnchor.constraint(equalToConstant: 26), icon.heightAnchor.constraint(equalToConstant: 26),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8), titleCentered,
            title.trailingAnchor.constraint(lessThanOrEqualTo: metadata.leadingAnchor, constant: -6),
            metadata.trailingAnchor.constraint(equalTo: more.leadingAnchor, constant: -6),
            metadata.centerYAnchor.constraint(equalTo: title.centerYAnchor), metadata.widthAnchor.constraint(lessThanOrEqualToConstant: 112),
            subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: Self.previewSpacing),
            subtitle.trailingAnchor.constraint(lessThanOrEqualTo: more.leadingAnchor, constant: -6),
            more.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12), more.centerYAnchor.constraint(equalTo: centerYAnchor),
            more.widthAnchor.constraint(equalToConstant: ClipKeycapView.size.width), more.heightAnchor.constraint(equalToConstant: 24),
            shortcut.centerXAnchor.constraint(equalTo: more.centerXAnchor), shortcut.centerYAnchor.constraint(equalTo: more.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func showSelection(_ selected: Bool) {
        more.isHidden = !selected
        shortcut.isHidden = selected || shortcut.number == nil
    }

    func configure(_ item: ClipItem, snippets: Bool, index: Int? = nil, selected: Bool = false) {
        shortcut.number = index.flatMap { (0..<9).contains($0) ? $0 + 1 : nil }
        showSelection(selected)
        title.stringValue = item.title
        let formatter = Self.date
        formatter.dateFormat = Calendar.current.isDateInToday(item.date) ? "HH:mm" : "MM-dd"
        let source = snippets ? item.group : [item.source, formatter.string(from: item.date)].filter { !$0.isEmpty }.joined(separator: " · ")
        let preview = item.preview
        subtitle.isHidden = preview.isEmpty
        subtitle.stringValue = preview
        titleCentered.constant = preview.isEmpty ? 0 : -(subtitle.intrinsicContentSize.height + Self.previewSpacing) / 2
        metadata.stringValue = source
        icon.show(item, snippet: snippets)
        setAccessibilityLabel([title.stringValue, source].filter { !$0.isEmpty }.joined(separator: "，"))
    }
    private static let date = DateFormatter()
}
