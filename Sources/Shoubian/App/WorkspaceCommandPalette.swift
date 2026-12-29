import AppKit
import SwiftUI

enum WorkspaceCommand: Hashable, Identifiable {
    case tool(ToolAction), create(DeskItem.Kind), page(WorkspacePage), destination(WorkspaceDestination), settings, settingsPage(String)
    var id: Self { self }

    static let paletteActions: [Self] = [.tool(.capture), .tool(.regionOCR), .tool(.regionTranslation), .tool(.clipboard),
                                          .tool(.recording), .tool(.audioRecording), .settings]
    static let quickTools: [Self] = [.tool(.recording), .tool(.audioRecording), .tool(.pins),
                                      .page(.cleaner), .page(.fanControl),
                                      .page(.brightness), .page(.windows), .page(.proxy), .page(.transfer)]
    static let settingsPages = PreferencePage.allCases.map { Self.settingsPage($0.rawValue) }
    static let destinations = WorkspaceDestination.allCases.map(Self.destination)
    private static let windowLayouts = WindowCommand.allCases.map { Self.tool(.window($0)) }

    enum Section: String, CaseIterable {
        case actions = "快捷操作", pages = "工作台页面", settings = "设置", layouts = "窗口布局"
    }

    var section: Section {
        switch self {
        case .tool(.window): .layouts
        case .tool, .create, .settings: .actions
        case .page, .destination: .pages
        case .settingsPage: .settings
        }
    }

    var title: String {
        switch self {
        case .tool(.window(let layout)):
            switch layout {
            case .left, .right, .top, .bottom: layout.title + "半屏"
            case .topLeft, .topRight, .bottomLeft, .bottomRight: layout.title + "四分屏"
            default: layout.title
            }
        case .tool(let action): action.title
        case .create(let kind): kind == .note ? "写笔记" : "新建待办"
        case .page(let page): page.rawValue
        case .destination(let target): target.rawValue
        case .settings: "设置"
        case .settingsPage(let page): page == "关于" ? "关于 Puar" : page + "设置"
        }
    }

    var symbol: String {
        switch self {
        case .tool(let action): action.symbol
        case .create(let kind): kind == .note ? "square.and.pencil" : "plus.circle"
        case .page(let page): page.symbol
        case .destination(let target): target.symbol
        case .settings: "gearshape"
        case .settingsPage(let page): PreferencePage(rawValue: page)?.symbol ?? "gearshape"
        }
    }

    var paletteTitle: String {
        if case .tool(.window) = self { return title + "快捷键" }
        return title
    }

    private var searchText: String {
        switch self {
        case .settingsPage(let name): PreferencePage(rawValue: name)?.keywords ?? ""
        case .destination(let target): target.keywords
        case .settings: "偏好设置 preferences settings"
        case .page(.home): "首页 主界面 home"
        case .page(.proxy), .tool(.proxy): "proxy 网络代理 tun 虚拟网卡 系统代理 mihomo"
        case .page(.windows): "窗口布局 窗口分屏 window"
        case .page(.translation): "文字翻译 translate translation"
        case .page(.organizer): "待办笔记 效率整理"
        case .tool(.notes): WorkspaceDestination.notes.keywords
        case .tool(.todo): WorkspaceDestination.todos.keywords
        case .tool(.menu): "菜单栏 快捷面板 工具箱 搜索命令"
        case .tool(.window): "窗口管理 窗口布局 " + title + " 窗口" + title
        case .tool(.capture): title + " 截屏 屏幕快照 框选 screenshot"
        case .tool(.regionOCR): title + " OCR 识别文字 文字识别 提取文字"
        case .tool(.regionTranslation): title + " 屏幕翻译 划区翻译"
        case .tool(.selectionTranslation): title + " 选中文字 选词翻译"
        case .tool(.clipboard): title + " 粘贴 剪切板 clipboard paste"
        case .tool(.translate): title + " 翻译复制的文字"
        case .tool(.recording): title + " 屏幕录制 录制屏幕 record video"
        case .tool(.audioRecording): title + " 录制音频 audio"
        case .tool(.pins): title + " 钉图 贴在屏幕"
        case .create(.note): title + " 新建笔记 记笔记"
        case .create(.todo): title + " 添加待办 记待办 任务"
        case .page(.clipboard): title + " 历史记录 常用片段 剪贴板资料库"
        case .page(.brightness), .tool(.brightness): title + " 调节亮度 屏幕亮度 brightness"
        case .page(.cleaner), .tool(.cleaner): title + " 垃圾清理 系统清理 缓存清理 构建缓存 编译垃圾 flutter android ios web c++ cmake xcode deriveddata node_modules cleaner"
        case .page(.fanControl), .tool(.fanControl): title + " 风扇控制 散热 温度 转速 安静模式 智能模式 狂暴模式 满速 性能释放 fan smc rpm"
        case .page(.transfer), .tool(.transfer): title + " 手机快传 传文件 局域网 扫码 视频 图片 下载目录 transfer drop"
        default: title
        }
    }

    private static let index: [Self: CommandSearch.Entry] = {
        let actions = ToolAction.allCases.map(Self.tool) + [.create(.note), .create(.todo), .settings]
        let commands = actions + WorkspacePage.allCases.map(Self.page) + destinations + settingsPages
        return Dictionary(uniqueKeysWithValues: commands.map { ($0, CommandSearch.Entry(title: $0.title, keywords: $0.searchText)) })
    }()

    func rank(in search: CommandSearch, shortcut: String? = nil) -> Int? {
        guard let entry = Self.index[self] else { return nil }
        return search.rank(entry, shortcut: shortcut)
    }

    func matches(searchTerms: [Substring]) -> Bool {
        rank(in: CommandSearch(searchTerms.joined(separator: " "))) != nil
    }

    @MainActor static func results(for query: String, in app: AppDelegate) -> [Self] {
        let primary = paletteActions.filter { $0.isEnabled(in: app) } + WorkspacePage.allCases.map(Self.page)
        let search = CommandSearch(query)
        guard !search.isEmpty else { return primary }
        let additional: [Self] = [.tool(.selectionTranslation), .tool(.translate), .tool(.pins), .create(.todo), .create(.note)]
        let candidates = primary + (additional + destinations + windowLayouts).filter { $0.isEnabled(in: app) } + settingsPages
        return search.ranked(candidates) { $0.rank(in: search, shortcut: $0.shortcut(in: app.shortcuts)) }
    }

    @MainActor func shortcut(in keys: Shortcuts) -> String? {
        switch self {
        case .page(let page): page.shortcutLabel.isEmpty ? nil : page.shortcutLabel
        case .tool(let action): keys.workspaceShortcut(for: action)
        case .settings: "⌘,"
        case .create, .destination, .settingsPage: nil
        }
    }

    @MainActor func isEnabled(in app: AppDelegate) -> Bool {
        switch self {
        case .tool(let action): app.enabled(action)
        case .create: app.enabled(.todo)
        case .page(let page): page.action.map(app.enabled) ?? true
        case .destination(let target): target.page.action.map(app.enabled) ?? true
        case .settings, .settingsPage: true
        }
    }

    @MainActor func perform(in app: AppDelegate) {
        switch self {
        case .create(let kind):
            guard app.enabled(.todo), app.workspaceWindow?.attachedSheet == nil, app.navigate(to: .organizer) else { return }
            let desk = app.organizer
            let section = kind == .note ? "笔记" : "待办"
            guard desk.canLeaveWorkspace(), desk.selectWorkspaceSection(section) else { return }
            desk.pendingEdit = DeskItem(kind: kind, title: "")
        case .page(let page): app.navigate(to: page)
        case .destination(let target): target.open(in: app)
        case .settings: app.showSettings()
        case .settingsPage(let page): app.showSettings(page: page)
        case .tool(let action):
            guard app.enabled(action) else { return }
            switch action {
            case .capture, .regionTranslation, .regionOCR: app.captureFromWorkspace(action)
            case .recording, .audioRecording: app.beginRecording(audio: action == .audioRecording, fromWorkspace: true)
            // 在工作台搜索时，前台窗口就是 Puar 本身。菜单和全局快捷键仍直接操作来源窗口。
            case .window: app.showShortcutSettings(for: action)
            default: app.invoke(action)
            }
        }
    }
}

extension Shortcuts {
    func workspaceShortcut(for action: ToolAction) -> String? {
        guard errors[action] == nil || isRegistered(action) else { return nil }
        return chords[action]?.display
    }
}

struct WorkspaceCommandPalette: View {
    @ObservedObject var app: AppDelegate
    @ObservedObject var keys: Shortcuts
    let dismiss: () -> Void
    let execute: (WorkspaceCommand) -> Void
    @State private var query = ""
    @State private var selected: WorkspaceCommand?
    @State private var hovered: WorkspaceCommand?
    @State private var focusRequest = 0
    private struct ScrollEdges: Equatable {
        var above = false
        var below = false
    }
    @State private var scrollEdges = ScrollEdges()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale

    private static let rowHeight: CGFloat = 32
    private static let inset: CGFloat = 8
    private static let margin: CGFloat = 20
    private static let searchHeight: CGFloat = 54
    private static let footerHeight: CGFloat = 34
    private static let listAnchor = "workspace.commandPalette.list"

    private var results: [WorkspaceCommand] { WorkspaceCommand.results(for: query, in: app) }

    private func current(in commands: [WorkspaceCommand]) -> WorkspaceCommand? {
        if let selected, commands.contains(selected) { return selected }
        return commands.first
    }

    var body: some View {
        ZStack {
            Color.black.opacity(scheme == .dark ? 0.38 : 0.16)
                .ignoresSafeArea().onTapGesture(perform: dismiss).accessibilityHidden(true)
            GeometryReader { bounds in
                panel(availableHeight: bounds.size.height)
                    .padding(Self.margin)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onExitCommand(perform: dismiss)
    }

    private func panel(availableHeight: CGFloat) -> some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.panel)
        let commands = results
        let active = current(in: commands)
        let grouped = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let headers = grouped ? Set(commands.map(\.section)).count : 0
        let chromeHeight = Self.searchHeight + Self.footerHeight + 2 * HandworkStyle.hairline(scale)
        // 分组标题和命令共用行高，缩放窗口或筛选后也只露出完整的行。
        let space = availableHeight - 2 * Self.margin - chromeHeight - 2 * Self.inset
        let capacity = min(10, max(1, Int(space / Self.rowHeight)))
        let fullHeight = CGFloat(capacity) * Self.rowHeight + 2 * Self.inset
        let rows = min(capacity, commands.count + headers)

        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .medium))
                    .foregroundStyle(HandworkStyle.inkAccent).accessibilityHidden(true)
                PaletteSearchField(text: Binding(get: { query }, set: { query = $0; selected = nil }),
                                   focusRequest: focusRequest, move: move, submit: submit, cancel: dismiss)
                    .frame(height: 29)
                if !query.isEmpty && !commands.isEmpty {
                    Button(action: clearSearch) {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 14))
                    }.buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                        .accessibilityLabel("清除搜索").help("清除搜索")
                }
                Button(action: dismiss) { HandworkKeycap(text: "esc") }
                    .buttonStyle(.plain).accessibilityLabel("关闭命令面板").help("关闭命令面板")
            }.padding(.horizontal, 17).frame(height: Self.searchHeight)
            HandworkDivider()
            if commands.isEmpty {
                HandworkEmptyState(symbol: "magnifyingglass", title: "没有匹配的命令",
                                   actionTitle: "清除搜索", action: clearSearch)
                    .frame(height: min(136, fullHeight))
            } else {
                commandList(commands, grouped: grouped, active: active)
                    .frame(height: CGFloat(rows) * Self.rowHeight + 2 * Self.inset)
                HandworkDivider()
                HStack(spacing: 6) {
                    if grouped {
                        HStack(spacing: 6) {
                            HandworkKeycap(text: "↑↓")
                            Text("选择")
                        }.accessibilityHidden(true)
                    } else {
                        Text("\(commands.count) 个结果")
                    }
                    Spacer()
                    Button(action: submit) {
                        HStack(spacing: 6) {
                            Text(activationTitle(active))
                            HandworkKeycap(text: "↩")
                        }
                    }.buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                        .accessibilityLabel("执行选中命令").accessibilityValue(active?.title ?? "")
                }
                .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                .padding(.horizontal, 14).frame(height: Self.footerHeight)
                .background(HandworkStyle.surfaceElevated)
            }
        }
        .frame(maxWidth: 500)
        .background(HandworkStyle.surface).clipShape(shape)
        .overlay { shape.strokeBorder(HandworkStyle.strokeStrong, lineWidth: HandworkStyle.hairline(scale)).allowsHitTesting(false) }
        .shadow(color: .black.opacity(scheme == .dark ? 0.18 : 0.09), radius: 12, y: 4)
        .accessibilityElement(children: .contain).accessibilityLabel("命令面板")
        .accessibilityIdentifier("workspace.commandPalette")
        .frame(height: chromeHeight + fullHeight, alignment: .top)
    }

    private func commandList(_ commands: [WorkspaceCommand], grouped: Bool, active: WorkspaceCommand?) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(commands) { command in
                        if grouped, commands.first(where: { $0.section == command.section }) == command {
                            Text(command.section.rawValue).font(HandworkStyle.micro).foregroundStyle(HandworkStyle.textSecondary)
                                .padding(.leading, 9).frame(height: Self.rowHeight).accessibilityAddTraits(.isHeader)
                        }
                        // 定位时计入按钮上下的留白，让键盘选中的整行避开渐隐区域。
                        row(command, highlighted: command == active)
                            .padding(.vertical, Self.inset).id(command)
                            .padding(.vertical, -Self.inset)
                    }
                }.padding(Self.inset).id(Self.listAnchor)
            }
            .onScrollGeometryChange(for: ScrollEdges.self) { geometry in
                ScrollEdges(above: geometry.visibleRect.minY > 0.5,
                            below: geometry.visibleRect.maxY < geometry.contentSize.height - 0.5)
            } action: { _, edges in scrollEdges = edges }
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [scrollEdges.above ? .clear : .black, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 14)
                    Color.black
                    LinearGradient(colors: [.black, scrollEdges.below ? .clear : .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 14)
                }
            }
            .onChange(of: selected) { _, id in
                guard let id else { return }
                let commands = results
                if id == commands.first { scroll.scrollTo(Self.listAnchor, anchor: .top) }
                else if id == commands.last { scroll.scrollTo(Self.listAnchor, anchor: .bottom) }
                else { scroll.scrollTo(id) }
            }
            .onChange(of: query) {
                scroll.scrollTo(Self.listAnchor, anchor: .top)
            }
        }
    }

    private func row(_ command: WorkspaceCommand, highlighted: Bool) -> some View {
        Button { execute(command) } label: {
            HStack(spacing: 10) {
                Image(systemName: command.symbol).frame(width: 18)
                    .foregroundStyle(highlighted ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                Text(command.paletteTitle).font(HandworkStyle.rowTitle).foregroundStyle(HandworkStyle.textPrimary)
                Spacer()
                if !command.isEnabled(in: app) { HandworkBadge(text: "已关闭") }
                if let binding = command.shortcut(in: keys) { HandworkKeycap(text: binding) }
            }
            .padding(.horizontal, 9).frame(height: Self.rowHeight)
            .background(highlighted ? HandworkStyle.softAccent : (hovered == command ? HandworkStyle.canvas : Color.clear),
                        in: HandworkStyle.shape(HandworkStyle.Radius.button))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(command.paletteTitle)
        .accessibilityValue(command.isEnabled(in: app) ? "" : "模块已关闭")
        .accessibilityAddTraits(highlighted ? .isSelected : [])
        .onHover { inside in
            if inside { hovered = command }
            else if hovered == command { hovered = nil }
        }
    }

    private func clearSearch() {
        query = ""
        selected = nil
        hovered = nil
        focusRequest += 1
    }

    private func activationTitle(_ command: WorkspaceCommand?) -> String {
        switch command {
        case .tool(.window): "设置快捷键"
        case .page, .destination, .settings, .settingsPage: "打开"
        case .create: "新建"
        default: "执行"
        }
    }

    private func move(_ offset: Int) {
        let commands = results
        guard let current = current(in: commands), let index = commands.firstIndex(of: current) else { return }
        let next = commands[min(max(0, index + offset), commands.count - 1)]
        guard next != current else { return }
        selected = next
        if NSWorkspace.shared.isVoiceOverEnabled { AccessibilityNotification.Announcement(next.title).post() }
    }

    private func submit() {
        if let current = current(in: results) { execute(current) }
    }
}

// 搜索仍走原生文本系统，仅在输入法结束组词后接管列表导航键。
private struct PaletteSearchField: NSViewRepresentable {
    @Binding var text: String
    let focusRequest: Int
    let move: (Int) -> Void
    let submit: () -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = FocusedField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.font = .systemFont(ofSize: 16)
        field.textColor = HandworkStyle.nsTextPrimary
        field.placeholderString = "搜索命令或页面…"
        field.setAccessibilityLabel("搜索命令或页面")
        field.setAccessibilityHelp("按上下方向键选择，回车执行，Esc 关闭。")
        field.setAccessibilityIdentifier("workspace.commandPalette.search")
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let refocus = focusRequest != context.coordinator.parent.focusRequest
        context.coordinator.parent = self
        if refocus {
            (field.currentEditor() as? NSTextView)?.unmarkText()
            field.window?.makeFirstResponder(field)
        }
        if field.stringValue != text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = text
        }
    }

    final class FocusedField: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                window.makeFirstResponder(self)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PaletteSearchField
        init(_ parent: PaletteSearchField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch selector {
            case #selector(NSResponder.moveUp(_:)): parent.move(-1)
            case #selector(NSResponder.moveDown(_:)): parent.move(1)
            case #selector(NSResponder.insertNewline(_:)): parent.submit()
            case #selector(NSResponder.cancelOperation(_:)): parent.cancel()
            default: return false
            }
            return true
        }
    }
}
