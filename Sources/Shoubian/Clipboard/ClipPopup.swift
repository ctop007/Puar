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
        let pixel = ClipPalette.hairline(in: self)
        ClipPalette.selectionEdge.withAlphaComponent(0.24).setStroke()
        path.lineWidth = pixel
        path.stroke()
        let marker = NSRect(x: rect.minX + 2.5, y: rect.midY - 8, width: 3, height: 16)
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
    private let viewport = ClipShelfViewportView()
    private let surface = ClipPanelSurface()
    private let search = NSSearchField()
    private let searchWell = NSBox()
    private let searchLens = NSImageView()
    private let tabs = NSSegmentedControl()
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
    private let body = NSStackView()
    private let contentArea = NSView()
    private let snippetTopBar = NSView()
    private let snippetTopScroll = NSScrollView()
    private let snippetTopStack = NSStackView()
    private let snippetTopDivider = NSBox()
    private let snippetSideRail = NSView()
    private let snippetSideScroll = NSScrollView()
    private let snippetSideStack = NSStackView()
    private let snippetSideDivider = NSBox()
    private var snippetFilterSignature = ""
    private weak var filterToReveal: NSButton?
    private var previewPanel: ClipPreviewPanel?
    var ownsKeyWindow: Bool { window.isKeyWindow || previewPanel?.isKeyWindow == true }
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private let emptyButton = ClipPillButton()
    private let empty = NSStackView()
    private let historyOffBanner = NSView()
    private let historyOffDivider = NSBox()
    private let hint = NSTextField(labelWithString: "")
    private let actionHint = ClipPillButton()
    private let more = NSButton()
    private var items: [ClipItem] = []
    private var selection: [Int: UUID] = [:]
    private var followsNewest = true
    private var queries = ["", "", ""]
    private var tab = 0
    private var showsPhoneTab: Bool {
        owner.phoneSyncConfig.enabled || !owner.phoneHistory.isEmpty
    }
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
        window.contentView = viewport
        surface.wantsLayer = true
        fill(surface, in: viewport)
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
        searchWell.boxType = .custom
        searchWell.titlePosition = .noTitle
        searchWell.cornerRadius = 8
        searchWell.borderColor = ClipPalette.border
        searchWell.borderWidth = ClipPalette.hairline(in: surface)
        searchWell.fillColor = ClipPalette.card
        searchWell.contentViewMargins = NSSize(width: 7, height: 0)
        let searchContent = NSView()
        searchWell.contentView = searchContent
        searchLens.image = Lucide.nsImage("search", size: 13.5, weight: .medium)
        searchLens.setAccessibilityElement(false)
        searchLens.contentTintColor = ClipPalette.secondary
        searchLens.translatesAutoresizingMaskIntoConstraints = false
        searchContent.addSubview(searchLens)
        search.translatesAutoresizingMaskIntoConstraints = false
        searchContent.addSubview(search)
        NSLayoutConstraint.activate([
            searchLens.leadingAnchor.constraint(equalTo: searchContent.leadingAnchor, constant: 2),
            searchLens.widthAnchor.constraint(equalToConstant: 13),
            searchLens.centerYAnchor.constraint(equalTo: searchContent.centerYAnchor),
            search.leadingAnchor.constraint(equalTo: searchLens.trailingAnchor, constant: 7),
            search.trailingAnchor.constraint(equalTo: searchContent.trailingAnchor),
            search.centerYAnchor.constraint(equalTo: searchContent.centerYAnchor),
            searchWell.heightAnchor.constraint(equalToConstant: 28)
        ])
        let optionsLabel = "剪贴板选项"
        more.image = Lucide.nsImage("sliders-horizontal", size: 13.5, weight: .medium)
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
        count.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        count.textColor = ClipPalette.secondary
        search.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        searchWell.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tabs.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        tabs.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        toolbarGap.setContentHuggingPriority(.init(1), for: .horizontal)
        searchWell.widthAnchor.constraint(lessThanOrEqualToConstant: 260).isActive = true
        let ideal = searchWell.widthAnchor.constraint(equalToConstant: 240)
        ideal.priority = .defaultLow
        ideal.isActive = true
        tabs.heightAnchor.constraint(equalToConstant: 28).isActive = true
        addRow([toolbarLeading, tabs, toolbarGap, searchWell, toolbarTrailing, more], height: 46, in: stack)
        toolbarLeading.widthAnchor.constraint(equalTo: toolbarTrailing.widthAnchor).isActive = true
        toolbarLeading.isHidden = true
        toolbarTrailing.isHidden = true
        divider(in: stack)
        configureHistoryOffBanner(in: stack)
        configureSnippetTopBar(in: stack)

        body.orientation = .horizontal
        body.alignment = .top
        body.distribution = .fill
        body.spacing = 0
        stack.addArrangedSubview(body)
        body.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        configureSnippetSideRail(in: body)
        body.addArrangedSubview(contentArea)
        contentArea.heightAnchor.constraint(equalTo: body.heightAnchor).isActive = true

        rowsScroll.hasVerticalScroller = true
        rowsScroll.autohidesScrollers = true
        rowsScroll.drawsBackground = false
        HandworkSlimScrollInstaller.apply(to: rowsScroll)
        fill(rowsScroll, in: contentArea)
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
        fill(shelfHost, in: contentArea)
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
        contentArea.addSubview(empty)
        NSLayoutConstraint.activate([empty.centerXAnchor.constraint(equalTo: contentArea.centerXAnchor),
                                     empty.centerYAnchor.constraint(equalTo: contentArea.centerYAnchor),
                                     empty.widthAnchor.constraint(lessThanOrEqualTo: contentArea.widthAnchor, constant: -24)])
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

    /// 当历史记录已关闭但列表仍有旧数据时显示醒目提示条，避免误以为新复制内容未被采集是数据错乱。
    private func configureHistoryOffBanner(in stack: NSStackView) {
        let icon = NSImageView()
        icon.image = Lucide.nsImage("circle-alert", size: 14, weight: .medium)
        icon.contentTintColor = .systemOrange
        icon.translatesAutoresizingMaskIntoConstraints = false
        let label = NSTextField(labelWithString: "历史已关闭，不再保存新内容")
        label.font = .systemFont(ofSize: 11.5, weight: .medium)
        label.textColor = ClipPalette.ink
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let enableButton = ClipPillButton()
        enableButton.title = "启用历史…"
        enableButton.target = self
        enableButton.action = #selector(enableHistory)
        let row = NSStackView(views: [icon, label, NSView(), enableButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        fill(row, in: historyOffBanner)
        icon.widthAnchor.constraint(equalToConstant: 13).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 13).isActive = true
        stack.addArrangedSubview(historyOffBanner)
        historyOffBanner.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        let bannerHeight = historyOffBanner.heightAnchor.constraint(equalToConstant: 34)
        bannerHeight.priority = .defaultHigh
        bannerHeight.isActive = true
        historyOffBanner.isHidden = true

        historyOffDivider.boxType = .custom
        historyOffDivider.titlePosition = .noTitle
        historyOffDivider.borderWidth = 0
        historyOffDivider.fillColor = ClipPalette.border
        historyOffDivider.contentViewMargins = .zero
        stack.addArrangedSubview(historyOffDivider)
        historyOffDivider.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        historyOffDivider.heightAnchor.constraint(equalToConstant: ClipPalette.hairline(in: stack)).isActive = true
        historyOffDivider.isHidden = true
    }

    /// 配置片段页顶部横向分类标签栏（默认选中“全部”，支持滚轮横向滚动）。
    private func configureSnippetTopBar(in stack: NSStackView) {
        snippetTopScroll.drawsBackground = false
        snippetTopScroll.hasHorizontalScroller = false
        snippetTopScroll.hasVerticalScroller = false
        snippetTopScroll.borderType = .noBorder
        snippetTopStack.orientation = .horizontal
        snippetTopStack.alignment = .centerY
        snippetTopStack.spacing = 6
        snippetTopStack.edgeInsets = NSEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        snippetTopStack.translatesAutoresizingMaskIntoConstraints = false
        let doc = ClipFlippedDocumentView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(snippetTopStack)
        NSLayoutConstraint.activate([
            snippetTopStack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            snippetTopStack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            snippetTopStack.topAnchor.constraint(equalTo: doc.topAnchor),
            snippetTopStack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
            doc.heightAnchor.constraint(equalToConstant: 34)
        ])
        snippetTopScroll.documentView = doc
        fill(snippetTopScroll, in: snippetTopBar)
        stack.addArrangedSubview(snippetTopBar)
        snippetTopBar.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        let barHeight = snippetTopBar.heightAnchor.constraint(equalToConstant: 34)
        barHeight.priority = .defaultHigh
        barHeight.isActive = true
        snippetTopBar.isHidden = true

        snippetTopDivider.boxType = .custom
        snippetTopDivider.titlePosition = .noTitle
        snippetTopDivider.borderWidth = 0
        snippetTopDivider.fillColor = ClipPalette.border
        snippetTopDivider.contentViewMargins = .zero
        stack.addArrangedSubview(snippetTopDivider)
        snippetTopDivider.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        snippetTopDivider.heightAnchor.constraint(equalToConstant: ClipPalette.hairline(in: stack)).isActive = true
        snippetTopDivider.isHidden = true
    }

    /// 配置仿 Magpie 风格的片段页左侧图标栏（顶部为“全部”，下方为各启用分组图标）。
    private func configureSnippetSideRail(in container: NSStackView) {
        snippetSideScroll.drawsBackground = false
        snippetSideScroll.hasVerticalScroller = false
        snippetSideScroll.hasHorizontalScroller = false
        snippetSideScroll.borderType = .noBorder
        snippetSideStack.orientation = .vertical
        snippetSideStack.alignment = .centerX
        snippetSideStack.spacing = 6
        snippetSideStack.edgeInsets = NSEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)
        snippetSideStack.translatesAutoresizingMaskIntoConstraints = false
        let doc = ClipFlippedDocumentView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(snippetSideStack)
        NSLayoutConstraint.activate([
            snippetSideStack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            snippetSideStack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            snippetSideStack.topAnchor.constraint(equalTo: doc.topAnchor),
            snippetSideStack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
            doc.widthAnchor.constraint(equalToConstant: 42)
        ])
        snippetSideScroll.documentView = doc
        fill(snippetSideScroll, in: snippetSideRail)
        container.addArrangedSubview(snippetSideRail)
        snippetSideRail.widthAnchor.constraint(equalToConstant: 42).isActive = true
        snippetSideRail.heightAnchor.constraint(equalTo: container.heightAnchor).isActive = true
        snippetSideRail.isHidden = true

        snippetSideDivider.boxType = .custom
        snippetSideDivider.titlePosition = .noTitle
        snippetSideDivider.borderWidth = 0
        snippetSideDivider.fillColor = ClipPalette.border
        snippetSideDivider.contentViewMargins = .zero
        container.addArrangedSubview(snippetSideDivider)
        snippetSideDivider.widthAnchor.constraint(equalToConstant: ClipPalette.hairline(in: container)).isActive = true
        snippetSideDivider.heightAnchor.constraint(equalTo: container.heightAnchor).isActive = true
        snippetSideDivider.isHidden = true
    }

    /// 刷新片段分类筛选条（支持顶部标签与侧边图标两种模式），仅在分组、选中项或样式变化时重建。
    private func refreshSnippetFilters(groups: [SnippetGroup], style: ClipSnippetFilterStyle, visible: Bool) {
        let showTop = visible && style == .topTabs
        let showSide = visible && style == .sideIcons
        snippetTopBar.isHidden = !showTop
        snippetTopDivider.isHidden = !showTop
        snippetSideRail.isHidden = !showSide
        snippetSideDivider.isHidden = !showSide
        guard visible else { return }

        let counts = Dictionary(grouping: owner.snippets.filter(\.snippetEnabled), by: \.snippetGroupID)
            .mapValues(\.count)
        let totalCount = groups.reduce(0) { $0 + counts[$1.id, default: 0] }
        let signature = "\(style.rawValue)|\(groupID?.uuidString ?? "all")|\(totalCount)|"
            + groups.map { "\($0.id.uuidString):\($0.name):\(counts[$0.id, default: 0])" }.joined(separator: ",")
        guard signature != snippetFilterSignature else { return }
        snippetFilterSignature = signature

        if showTop {
            for view in snippetTopStack.arrangedSubviews {
                snippetTopStack.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            let allChip = ClipFilterChipButton(title: "全部", selected: groupID == nil)
            allChip.groupID = nil
            allChip.toolTip = "全部片段（\(totalCount)）"
            allChip.target = self
            allChip.action = #selector(selectSnippetGroupControl(_:))
            snippetTopStack.addArrangedSubview(allChip)
            if groupID == nil { filterToReveal = allChip }
            for group in groups {
                let chip = ClipFilterChipButton(title: group.name, selected: groupID == group.id)
                chip.groupID = group.id
                chip.toolTip = "\(group.name)（\(counts[group.id, default: 0])）"
                chip.target = self
                chip.action = #selector(selectSnippetGroupControl(_:))
                snippetTopStack.addArrangedSubview(chip)
                if groupID == group.id { filterToReveal = chip }
            }
        }

        if showSide {
            for view in snippetSideStack.arrangedSubviews {
                snippetSideStack.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            let allButton = ClipSideRailIconButton(
                symbol: "layout-grid",
                accessibilityTitle: "全部片段",
                selected: groupID == nil
            )
            allButton.groupID = nil
            allButton.toolTip = "全部片段（\(totalCount)）"
            allButton.target = self
            allButton.action = #selector(selectSnippetGroupControl(_:))
            snippetSideStack.addArrangedSubview(allButton)
            if groupID == nil { filterToReveal = allButton }
            for group in groups {
                let button = ClipSideRailIconButton(
                    symbol: SnippetGroupIcon.symbol(for: group.name),
                    accessibilityTitle: group.name,
                    selected: groupID == group.id
                )
                button.groupID = group.id
                button.toolTip = "\(group.name)（\(counts[group.id, default: 0])）"
                button.target = self
                button.action = #selector(selectSnippetGroupControl(_:))
                snippetSideStack.addArrangedSubview(button)
                if groupID == group.id { filterToReveal = button }
            }
        }
    }

    @objc private func selectSnippetGroupControl(_ sender: AnyObject) {
        if let chip = sender as? ClipFilterChipButton {
            selectGroup(chip.groupID)
        } else if let railButton = sender as? ClipSideRailIconButton {
            selectGroup(railButton.groupID)
        }
    }

    private func selectGroup(_ id: UUID?) {
        groupID = id
        closePreview(restoreFocus: false)
        reload()
        window.makeFirstResponder(resultsView)
    }

    private func cycleGroup(by delta: Int) -> Bool {
        guard tab == 1 else { return false }
        let ids: [UUID?] = [nil] + owner.snippetLibrary.groups.filter(\.enabled).map(\.id)
        guard ids.count > 1, let index = ids.firstIndex(of: groupID) else { return false }
        selectGroup(ids[(index + delta + ids.count) % ids.count])
        return true
    }

    /// 计算屏幕边缘面板滑入动画的起始位移（图层坐标系下从屏幕边缘外滑入目标位置）。
    static func shelfSlideStartOffset(edge: ClipPanelEdge, size: CGSize, flipped: Bool) -> CGPoint {
        let yDown: CGFloat = flipped ? 1 : -1
        switch edge {
        case .bottom: return CGPoint(x: 0, y: yDown * size.height)
        case .top: return CGPoint(x: 0, y: -yDown * size.height)
        case .left: return CGPoint(x: -size.width, y: 0)
        case .right: return CGPoint(x: size.width, y: 0)
        }
    }

    /// 以单图层位移动画滑入屏幕边缘面板，避免复用窗口时 CATransition 叠加旧图层快照产生重影或二次弹出感。
    private func addShelfSlideInAnimation() {
        viewport.layer?.masksToBounds = true
        let size = surface.bounds.isEmpty ? window.frame.size : surface.bounds.size
        guard size.width > 0, size.height > 0, let layer = surface.layer else { return }
        let offset = Self.shelfSlideStartOffset(
            edge: owner.edge,
            size: size,
            flipped: viewport.layer?.isGeometryFlipped == true
        )
        let slide = CABasicAnimation(keyPath: "transform")
        slide.fromValue = CATransform3DMakeTranslation(offset.x, offset.y, 0)
        slide.toValue = CATransform3DIdentity
        slide.duration = 0.16
        slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
        slide.fillMode = .backwards
        slide.isRemovedOnCompletion = true
        layer.add(slide, forKey: "showShelf")
    }

    func present(at anchor: ClipAnchor) {
        self.anchor = anchor
        reload()
        surface.layer?.removeAnimation(forKey: "showShelf")
        if isShelf && !window.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            addShelfSlideInAnimation()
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
        surface.layer?.removeAnimation(forKey: "showShelf")
        closePreview(restoreFocus: false)
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        window.orderOut(nil)
    }
    func endSession() {
        if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .abort) }
        hide()
        anchor = nil
        selection.removeAll()
        followsNewest = true
        queries = ["", "", ""]
        groupID = nil
        snippetFilterSignature = ""
        menuActive = false
        tab = 0
        tabs.selectedSegment = 0
        search.abortEditing()
        search.stringValue = ""
        refreshSearchFocusAppearance(focused: false)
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
    private func refreshSearchFocusAppearance(focused: Bool) {
        searchWell.borderColor = focused ? ClipPalette.accent.withAlphaComponent(0.65) : ClipPalette.border
        searchWell.borderWidth = focused ? 1.2 : ClipPalette.hairline(in: surface)
        searchLens.contentTintColor = focused ? ClipPalette.accentInk : ClipPalette.secondary
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        refreshSearchFocusAppearance(focused: true)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        refreshSearchFocusAppearance(focused: false)
    }

    func reload() {
        let desiredSegments = showsPhoneTab ? 3 : 2
        if tabs.segmentCount != desiredSegments {
            tabs.segmentCount = desiredSegments
            if tab >= desiredSegments {
                tab = 0
                tabs.selectedSegment = 0
            }
        }
        let groups = owner.snippetLibrary.groups.filter(\.enabled)
        let currentGroup = groups.first { $0.id == groupID }
        groupID = currentGroup?.id
        let showSnippetFilter = tab == 1 && !groups.isEmpty
        refreshSnippetFilters(groups: groups, style: owner.snippetFilterStyle, visible: showSnippetFilter)
        items = owner.rows(snippets: tab == 1, phone: tab == 2, query: queries[tab], group: groupID, quickAccess: true)
        if let previewPanel, !owner.status.isEmpty || !items.contains(where: { $0.id == previewPanel.itemID }) {
            closePreview(restoreFocus: true)
        }
        // 刚复制后立即呼出时，存储队列可能稍晚才返回最新项。用户开始选择或预览后则固定原条目。
        let idx = (tab == 0 || tab == 2) && followsNewest ? 0 : (items.firstIndex(where: { $0.id == selection[tab] }) ?? 0)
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
        let wideHorizontalShelf = isShelf && owner.edge.isHorizontal
        let wideShelf = wideHorizontalShelf && (anchor?.screen.visible.width ?? 0) >= 650
        toolbarGap.isHidden = wideShelf
        toolbarLeading.isHidden = !wideShelf
        toolbarTrailing.isHidden = !wideShelf
        tabs.controlSize = wideHorizontalShelf ? .regular : .small
        tabs.setLabel(wideHorizontalShelf ? "历史记录" : "历史", forSegment: 0)
        tabs.setLabel(wideHorizontalShelf ? "常用片段" : "片段", forSegment: 1)
        if showsPhoneTab {
            let countBadge = owner.phoneHistory.isEmpty ? "" : " \(owner.phoneHistory.count)"
            tabs.setLabel((wideHorizontalShelf ? "手机剪贴" : "手机") + (wideHorizontalShelf ? countBadge : ""), forSegment: 2)
        }
        search.placeholderString = tab == 0 ? "搜索历史" : (tab == 1 ? "搜索片段" : "搜索手机剪贴板")
        let hasError = !owner.status.isEmpty
        let showHistoryOffBanner = tab == 0 && !owner.historyEnabled && !items.isEmpty && !hasError
        historyOffBanner.isHidden = !showHistoryOffBanner
        historyOffDivider.isHidden = !showHistoryOffBanner
        shelfHost.isHidden = !isShelf || items.isEmpty || hasError
        rowsScroll.isHidden = isShelf || items.isEmpty || hasError
        empty.isHidden = !hasError && !items.isEmpty
        emptyButton.isHidden = false
        if hasError { emptyLabel.stringValue = owner.status; emptyButton.title = "重试" }
        else if !queries[tab].isEmpty { emptyLabel.stringValue = "没有匹配的记录"; emptyButton.title = "清除搜索" }
        else if tab == 2 {
            emptyLabel.stringValue = "尚未收到手机剪贴板内容\n同一网络连接手机 App 后复制即可同步"
            emptyButton.title = "剪贴板同步设置…"
        }
        else if tab == 1 { emptyLabel.stringValue = groupID == nil ? "还没有可用片段" : "这个分组还没有可用片段"; emptyButton.title = "新建片段" }
        else if !owner.historyEnabled { emptyLabel.stringValue = "剪贴板历史已关闭"; emptyButton.title = "启用历史…" }
        else { emptyLabel.stringValue = owner.paused ? "历史记录已暂停" : "还没有历史记录"; emptyButton.title = "查看片段" }
        count.stringValue = items.isEmpty || hasError ? "" : "\(idx + 1) / \(items.count)"
        updateHint()
        actionHint.title = owner.canOfferPaste ? "↵  粘贴到\(owner.destination)" : "↵  复制并返回"
        actionHint.isHidden = items.isEmpty || hasError
        let listHeight = items.prefix(owner.caretVisibleCount).reduce(CGFloat.zero) { $0 + ClipCell.height(for: $1) + table.intercellSpacing.height }
        let bannerExtra: CGFloat = showHistoryOffBanner ? 35 : 0
        let topFilterExtra: CGFloat = (!snippetTopBar.isHidden) ? 35 : 0
        let rawWanted: CGFloat = 80 + bannerExtra + topFilterExtra + max(86, listHeight)
        let wanted: CGFloat = min(owner.caretMaxHeight, rawWanted)
        if let anchor {
            let frame = isShelf ? owner.edge.frame(in: anchor.screen.visible)
                : anchor.panelFrame(height: wanted, width: owner.caretWidth)
            if window.frame != frame {
                window.setFrame(frame, display: showing)
                if let previewPanel, !previewPanel.redock(beside: window.frame, in: anchor.screen.visible) {
                    closePreview(restoreFocus: true)
                }
            }
            window.contentView?.layoutSubtreeIfNeeded()
            if showSnippetFilter, let filter = filterToReveal {
                filter.scrollToVisible(filter.bounds.insetBy(dx: -5, dy: -3))
                filterToReveal = nil
            }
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
        if tab == 0 { followsNewest = false }
        let item = items[table.selectedRow]
        selection[tab] = item.id
        count.stringValue = "\(table.selectedRow + 1) / \(items.count)"
        updateHint()
    }

    private func updateHint() {
        let hasError = !owner.status.isEmpty
        let arrows = isShelf && owner.edge.isHorizontal ? "← →" : "↑ ↓"
        if items.isEmpty || hasError {
            hint.stringValue = "esc 关闭"
        } else if tab == 0 && owner.historyEnabled && owner.paused {
            hint.stringValue = "已暂停记录"
        } else if selected?.isImage == true && owner.onPinImage != nil {
            hint.stringValue = "\(arrows) 选择　空格 预览　⌘P 贴图"
        } else {
            hint.stringValue = "\(arrows) 选择　空格 预览"
        }
    }
    func controlTextDidChange(_ obj: Notification) {
        queries[tab] = search.stringValue
        selection[tab] = nil
        if tab == 0 { followsNewest = queries[0].isEmpty }
        closePreview(restoreFocus: false)
        reload()
    }
    private func handleWheel(_ event: NSEvent) -> Bool {
        // 普通鼠标只有纵向滚轮，用它也能浏览超出窗口宽度的片段分组。
        if !snippetTopBar.isHidden, event.scrollingDeltaX == 0, event.scrollingDeltaY != 0,
           snippetTopBar.bounds.contains(snippetTopBar.convert(event.locationInWindow, from: nil)),
           let document = snippetTopScroll.documentView {
            let clip = snippetTopScroll.contentView
            let limit = document.frame.width - clip.bounds.width
            guard limit > 0 else { return false }
            let step = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 24)
            clip.scroll(to: NSPoint(x: min(limit, max(0, clip.bounds.minX - step)), y: 0))
            snippetTopScroll.reflectScrolledClipView(clip)
            return true
        }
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
            if mods.intersection([.command, .control, .option, .shift]) == .command,
               event.charactersIgnoringModifiers?.lowercased() == "p",
               let selected, selected.isImage, owner.onPinImage != nil {
                owner.pinFromPopup(selected)
                return true
            }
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
            case "p" where window.firstResponder === resultsView:
                guard let selected, selected.isImage, owner.onPinImage != nil else { return false }
                owner.pinFromPopup(selected)
                return true
            case "[": return cycleGroup(by: -1)
            case "]": return cycleGroup(by: 1)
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
            if editor != nil, !queries[tab].isEmpty {
                clearSearch()
                window.makeFirstResponder(resultsView)
            } else { owner.dismiss(returnFocus: true) }
        case 36, 76:
            if mods.contains(.control) { selectedMenu() }
            else if !empty.isHidden { emptyButton.performClick(nil) }
            else { accept() }
        case 123, 124, 125, 126:
            guard mods.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
            let horizontalKey = event.keyCode == 123 || event.keyCode == 124
            if horizontalKey && (!isShelf || !owner.edge.isHorizontal || editor != nil) { return false }
            let delta = event.keyCode == 125 || event.keyCode == 124 ? 1 : -1
            moveSelection(delta: delta, fromEditor: editor != nil, keepPreviewFocus: false)
            if previewPanel != nil { syncPreviewToSelection() }
        case 49 where editor == nil && !mods.contains(.command):
            openPreview()
        case 48 where mods.contains(.control):
            let total = max(2, tabs.segmentCount)
            tabs.selectedSegment = (tab + 1) % total
            changeTab()
        default: return false
        }
        return true
    }

    private func moveSelection(delta: Int, fromEditor: Bool = false, keepPreviewFocus: Bool) {
        let previous = items.firstIndex { $0.id == selection[tab] } ?? 0
        if !keepPreviewFocus { window.makeFirstResponder(resultsView) }
        guard !items.isEmpty else { return }
        if tab == 0 { followsNewest = false }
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
        if tab == 0 { followsNewest = false }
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
        surface.layer?.removeAnimation(forKey: "showShelf")
        closePreview(restoreFocus: true)
        reload()
        if showing { window.makeFirstResponder(resultsView) }
    }

    private func selectCard(_ item: ClipItem, takeFocus: Bool = true) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        if tab == 0 { followsNewest = false }
        selection[tab] = item.id
        shelf.selected = item.id
        count.stringValue = "\(index + 1) / \(items.count)"
        updateHint()
        if takeFocus { window.makeFirstResponder(shelfHost) }
    }

    @objc private func clickRow() {
        guard items.indices.contains(table.clickedRow) else { return }
        owner.accept(items[table.clickedRow])
    }
    @objc private func accept() { if let selected { owner.accept(selected) } }
    @objc private func changeTab() {
        guard queries.indices.contains(tabs.selectedSegment) else { return }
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
        else if !queries[tab].isEmpty { clearSearch(); window.makeFirstResponder(search) }
        else if tab == 2 { owner.showSettings() }
        else if tab == 1 { newSnippet() }
        else if !owner.historyEnabled { owner.confirmEnable(from: window) }
        else { tabs.selectedSegment = 1; changeTab() }
    }
    private func clearSearch() {
        search.stringValue = ""
        queries[tab] = ""
        selection[tab] = nil
        if tab == 0 { followsNewest = true }
        reload()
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
        if tab == 1, owner.snippetLibrary.groups.contains(where: \.enabled) {
            menu.addItem(withTitle: "切换分组", action: nil, keyEquivalent: "").submenu = groupMenu()
        }
        let filterMenu = NSMenu()
        for style in ClipSnippetFilterStyle.allCases {
            let choice = filterMenu.addItem(withTitle: style.title, action: #selector(changeSnippetFilterStyle(_:)), keyEquivalent: "")
            choice.target = self
            choice.representedObject = style.rawValue
            choice.state = owner.snippetFilterStyle == style ? .on : .off
        }
        menu.addItem(withTitle: "片段筛选样式", action: nil, keyEquivalent: "").submenu = filterMenu
        menu.addItem(withTitle: "新建片段…", action: #selector(newSnippet), keyEquivalent: "").target = self
        if owner.openSnippetLibrary != nil {
            menu.addItem(withTitle: "管理常用片段…", action: #selector(manageSnippets), keyEquivalent: "").target = self
        }
        if owner.historyEnabled {
            menu.addItem(withTitle: owner.paused ? "继续记录" : "暂停记录", action: #selector(pause), keyEquivalent: "").target = self
        } else {
            menu.addItem(withTitle: "启用历史记录…", action: #selector(enableHistory), keyEquivalent: "").target = self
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
    @objc private func changeSnippetFilterStyle(_ item: NSMenuItem) {
        if let raw = item.representedObject as? String, let style = ClipSnippetFilterStyle(rawValue: raw) {
            owner.setPreference(style.rawValue, key: ClipPref.snippetFilterStyle)
        }
    }
    @objc private func pause() { owner.setPreference(!owner.paused, key: ClipPref.paused) }
    @objc private func enableHistory() { owner.confirmEnable(from: window) }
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
    private func groupMenu() -> NSMenu {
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
        return menu
    }
    @objc private func switchGroup(_ sender: NSMenuItem) {
        selectGroup(sender.representedObject as? UUID)
    }
    @objc private func rowMenu(_ sender: NSButton) {
        table.selectRowIndexes(IndexSet(integer: sender.tag), byExtendingSelection: false)
        selectedMenu()
    }
    private func actionsMenu(for item: ClipItem) -> NSMenu {
        if tab == 0 { followsNewest = false }
        let menu = NSMenu()
        func add(_ name: String, _ selector: Selector) {
            let action = menu.addItem(withTitle: name, action: selector, keyEquivalent: "")
            action.target = self
            action.representedObject = item
        }
        let copy = menu.addItem(withTitle: item.isImage ? "复制图片" : "复制原文", action: #selector(copyItem(_:)), keyEquivalent: "c")
        copy.target = self
        copy.representedObject = item
        if item.isImage, owner.onPinImage != nil {
            let pin = menu.addItem(withTitle: "贴图到桌面", action: #selector(pinItem(_:)), keyEquivalent: "p")
            pin.target = self
            pin.representedObject = item
        }
        if let singleLine = item.singleLineText {
            let action = menu.addItem(withTitle: "压缩为单行并复制", action: #selector(copyItem(_:)), keyEquivalent: "")
            action.target = self
            action.representedObject = item.replacingText(with: singleLine)
        }
        if !item.isImage, owner.onTranslate != nil { add("翻译所选文本", #selector(translate(_:))) }
        if !item.isImage, owner.onTodo != nil { add("新建待办…", #selector(todo(_:))) }
        if !item.isImage && tab == 0 {
            if owner.hasSelectableFavoriteGroups {
                let submenu = NSMenu()
                for folder in owner.snippetLibrary.groups {
                    let choice = submenu.addItem(withTitle: folder.name, action: #selector(favoriteToGroup(_:)), keyEquivalent: "")
                    choice.target = self
                    choice.representedObject = FavoriteGroupTarget(item: item, group: folder.name)
                }
                submenu.addItem(.separator())
                let custom = submenu.addItem(withTitle: "编辑并选择分组…", action: #selector(editFromHistory(_:)), keyEquivalent: "")
                custom.target = self
                custom.representedObject = item
                let parent = menu.addItem(withTitle: "收藏为片段", action: nil, keyEquivalent: "")
                parent.submenu = submenu
            } else {
                add("收藏为片段", #selector(favorite(_:)))
            }
        }
        if tab == 1 { add("编辑片段…", #selector(edit(_:))) }
        menu.addItem(.separator())
        add(tab == 1 ? "删除片段…" : "删除记录…", #selector(deleteItem(_:)))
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
    @objc private func pinItem(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? ClipItem else { return }
        owner.pinFromPopup(item)
    }
    @objc private func translate(_ sender: NSMenuItem) {
        if let item = sender.representedObject as? ClipItem { owner.transfer(item, todo: false) }
    }
    @objc private func todo(_ sender: NSMenuItem) {
        if let item = sender.representedObject as? ClipItem { owner.transfer(item, todo: true) }
    }
    private final class FavoriteGroupTarget: NSObject {
        let item: ClipItem
        let group: String
        init(item: ClipItem, group: String) {
            self.item = item
            self.group = group
        }
    }

    @objc private func favorite(_ sender: NSMenuItem) {
        if let item = sender.representedObject as? ClipItem { owner.favorite(item) }
    }
    @objc private func favoriteToGroup(_ sender: NSMenuItem) {
        if let target = sender.representedObject as? FavoriteGroupTarget {
            owner.favorite(target.item, group: target.group)
        }
    }
    @objc private func editFromHistory(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? ClipItem else { return }
        let preferred = owner.snippetLibrary.groups.first(where: { $0.name == "常用" })?.name
            ?? owner.snippetLibrary.groups.first?.name ?? "常用"
        owner.edit(nil, group: preferred, prefilledText: item.text)
    }
    @objc private func edit(_ sender: NSMenuItem) {
        if let item = sender.representedObject as? ClipItem { owner.edit(item) }
    }
    @objc private func deleteItem(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? ClipItem else { return }
        if tab == 2 { owner.removePhoneClipItem(item) }
        else if item.snippetGroupID != nil { owner.remove(item) }
        else { owner.confirmRemoveHistoryItem(item, from: window) }
    }
}

/// 透明裁切容器：固定贴合窗口边界，使屏幕边缘模式滑入动画仅平移内层面板而不越界或叠影。
private final class ClipShelfViewportView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { nil }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = true
    }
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
            image = Lucide.nsImage(kind.symbol, size: 13, weight: .medium)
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
        more.image = Lucide.nsImage("ellipsis", size: 14, weight: .medium)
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

/// 顶部对齐翻转容器，使横向标签栏与左侧图标栏从顶部/左侧自然排布。
private final class ClipFlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// 片段页顶部横向分类胶囊按钮。
private final class ClipFilterChipButton: NSButton {
    var groupID: UUID?
    private let selectedState: Bool
    private var hovered = false
    private var tracking: NSTrackingArea?

    init(title: String, selected: Bool) {
        self.selectedState = selected
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        wantsLayer = true
        font = .systemFont(ofSize: 11.5, weight: selected ? .semibold : .medium)
        lineBreakMode = .byTruncatingTail
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setAccessibilityLabel(title)
        setAccessibilityValue(selected ? "已选中" : "")
        updateAppearance()
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: min(152, max(36, base.width + 16)), height: 22)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; updateAppearance(); super.mouseEntered(with: event) }
    override func mouseExited(with event: NSEvent) { hovered = false; updateAppearance(); super.mouseExited(with: event) }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateAppearance() }

    private func updateAppearance() {
        let textColor = selectedState ? ClipPalette.accentInk : ClipPalette.secondary
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: font ?? NSFont.systemFont(ofSize: 11.5), .foregroundColor: textColor]
        )
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.cornerRadius = 6
            if selectedState {
                layer?.backgroundColor = ClipPalette.selection.cgColor
                layer?.borderWidth = 1
                layer?.borderColor = ClipPalette.selectionEdge.withAlphaComponent(0.35).cgColor
            } else {
                layer?.backgroundColor = hovered ? ClipPalette.card.cgColor : NSColor.clear.cgColor
                layer?.borderWidth = 0
                layer?.borderColor = nil
            }
        }
    }
}

/// 仿 Magpie 风格的左侧图标筛选按钮。
private final class ClipSideRailIconButton: NSButton {
    var groupID: UUID?
    private let selectedState: Bool
    private var hovered = false
    private var tracking: NSTrackingArea?

    init(symbol: String, accessibilityTitle: String, selected: Bool) {
        self.selectedState = selected
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        imagePosition = .imageOnly
        image = Lucide.nsImage(
            symbol,
            size: 13.5,
            weight: selected ? .semibold : .regular,
            accessibilityDescription: accessibilityTitle
        )
        setAccessibilityLabel(accessibilityTitle)
        setAccessibilityValue(selected ? "已选中" : "")
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 30),
            heightAnchor.constraint(equalToConstant: 30)
        ])
        updateAppearance()
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; updateAppearance(); super.mouseEntered(with: event) }
    override func mouseExited(with event: NSEvent) { hovered = false; updateAppearance(); super.mouseExited(with: event) }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateAppearance() }

    private func updateAppearance() {
        contentTintColor = selectedState ? ClipPalette.accentInk : ClipPalette.secondary
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.cornerRadius = 8
            if selectedState {
                layer?.backgroundColor = ClipPalette.selection.cgColor
            } else {
                layer?.backgroundColor = hovered ? ClipPalette.card.cgColor : NSColor.clear.cgColor
            }
        }
    }
}
