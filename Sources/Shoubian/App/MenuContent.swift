import AppKit
import SwiftUI

private struct MenuInput: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    var move: ((Int) -> Void)?
    var focusRequest = 0
    let submit: () -> Void
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: MenuInput
        init(_ parent:MenuInput) { self.parent = parent }
        func controlTextDidChange(_ obj:Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }
        func control(_ control:NSControl,textView:NSTextView,doCommandBy selector:Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            if let move = parent.move {
                if selector == #selector(NSResponder.moveDown(_:)) { move(1); return true }
                if selector == #selector(NSResponder.moveUp(_:)) { move(-1); return true }
            }
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            parent.submit(); return true
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context:Context) -> NSTextField {
        let field = InputField(string:text); field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder); field.delegate = context.coordinator
        field.isBezeled = false; field.drawsBackground = false; field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.textColor = HandworkStyle.nsTextPrimary
        field.usesSingleLineMode = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }
    func updateNSView(_ view:NSTextField,context:Context) {
        if focusRequest != context.coordinator.parent.focusRequest { (view as? InputField)?.requestFocus() }
        context.coordinator.parent = self
        if (view.currentEditor() as? NSTextView)?.hasMarkedText() != true, view.stringValue != text { view.stringValue = text }
    }
    final class InputField: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            requestFocus()
        }
        func requestFocus() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window, window.isKeyWindow else { return }
                window.makeFirstResponder(self)
            }
        }
    }
}

struct MenuContent: View {
    @ObservedObject var model: MenuPanel
    @ObservedObject var app: AppDelegate
    @ObservedObject var keys: Shortcuts
    @ObservedObject var desk: OrganizerController
    @ObservedObject private var updater = AppUpdater.shared
    let width: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var focusRequest = 0
    @StateObject private var todoDrag = TodoDragReorderState()
    private let priorityTheme = TodoPriorityTheme.shared

    private let toolboxActions: [ToolAction] = [
        .capture, .clipboard, .selectionTranslation, .regionTranslation, .regionOCR,
        .recording, .audioRecording, .translate, .pins, .todo, .notes, .cleaner, .transfer
    ]
    private var searching: Bool { model.editing == "搜索" }
    private var hasTasks: Bool { app.enabled(.todo) }
    private var tasksSelected: Bool { hasTasks && model.collapsed }
    private var pending: [DeskItem] { desk.pendingTodos }
    private var results: [MenuCommand] {
        let search = CommandSearch(model.query)
        let layouts: [ToolAction]
        if !search.isEmpty, let target = model.prior, app.windows.ignored[target.bundleIdentifier ?? ""] == nil {
            let multipleScreens = NSScreen.screens.count > 1
            layouts = WindowCommand.allCases.filter { !$0.changesDisplay || multipleScreens }.map(ToolAction.window)
        } else {
            layouts = []
        }
        let commands = (toolboxActions + [.fanControl, .proxy, .brightness] + layouts).filter(app.enabled).map(MenuCommand.tool)
            + (hasTasks ? [.quickTask] : []) + [.workspace, .settings]
        guard !search.isEmpty else { return commands }
        let destinations = WorkspaceCommand.destinations.filter {
            $0 != .destination(.notes) && $0 != .destination(.todos) && $0.isEnabled(in: app)
        }
        let links = (destinations + WorkspaceCommand.settingsPages).map(MenuCommand.open)
        return search.ranked(commands + links) { command in
            if case .tool(let tool) = command {
                return command.rank(in: search, shortcut: keys.workspaceShortcut(for: tool))
            }
            return command.rank(in: search)
        }
    }

    var body: some View {
        let panelShape = HandworkStyle.shape(HandworkStyle.Radius.panel)
        VStack(spacing: 0) {
            VStack(spacing: 11) {
                if model.editing == "窗口管理" {
                    WindowCommandMenu(model: model, manager: app.windows, keys: keys)
                        .labelStyle(MenuBackLabelStyle())
                } else if model.editing == "网络代理", app.enabled(.proxy) {
                    backButton("网络代理")
                    MenuRelayDashboard(relay: app.workspaceRelay, configure: {
                        model.close(restore: false)
                        app.showSettings(page: "智能路由")
                    }, openWorkspace: { target in
                        model.close(restore: false)
                        app.showWorkspace(.proxy)
                        if let target, app.workspacePage == .proxy { target.open(in: app) }
                    }, resize: model.resizeToContent, query: $model.nodeQuery)
                } else if searching {
                    searchView
                } else if model.editing == "待办", model.returnsToSearch, hasTasks {
                    backButton("快速记待办")
                    taskSection(expanded: true)
                } else {
                    header
                    if hasTasks { tabs }
                    if !tasksSelected && app.enabled(.brightness) {
                        BrightnessView(model: app.brightness, compact: true, resized: model.resizeToContent)
                    }
                    if app.recordActive { recordingControls }
                    if tasksSelected {
                        taskSection(expanded: true)
                    } else {
                        toolsView
                        if hasTasks { taskSection(expanded: false) }
                    }
                }
            }
            .padding(14)
            if searching {
                if !results.isEmpty {
                    HandworkDivider()
                    HStack(spacing: 6) {
                        HandworkKeycap(text: "↑↓")
                        Text("选择")
                        Spacer()
                        Button(action: runSelectedCommand) {
                            HStack(spacing: 6) { Text("执行"); HandworkKeycap(text: "↩") }
                                .padding(.horizontal, 4).frame(minHeight: 26)
                        }
                        .buttonStyle(MenuFeedbackStyle())
                        .accessibilityLabel("执行选中的命令")
                    }
                    .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                    .padding(.horizontal, 14).padding(.vertical, 5)
                }
            } else {
                HandworkDivider()
                footer
            }
        }
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(HandworkStyle.textPrimary)
        .tint(HandworkStyle.accent)
        .background {
            if reduceTransparency {
                panelShape.fill(HandworkStyle.canvas)
            } else {
                panelShape.fill(.regularMaterial)
                panelShape.fill(LinearGradient(colors: [HandworkStyle.surfaceElevated.opacity(0.89), HandworkStyle.canvas.opacity(0.80)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .clipShape(panelShape)
        .overlay { panelShape.strokeBorder(HandworkStyle.strokeStrong, lineWidth: HandworkStyle.hairline(scale)).allowsHitTesting(false) }
        .onChange(of: model.query) { model.resizeToContent() }
        .onChange(of: model.error) { model.resizeToContent() }
        .onChange(of: desk.items) { model.resizeToContent() }
        .onChange(of: desk.undoID) { model.resizeToContent() }
        .onChange(of: app.disabled) { model.resizeToContent() }
        .onChange(of: keys.errors) { model.resizeToContent() }
        .onChange(of: app.recordActive) { model.resizeToContent() }
    }

    private var header: some View {
        HStack(spacing: 9) {
            HandworkBrandMark(size: 31)
            Text(PuarBrand.name).font(.system(size: 18, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            MenuHoverButton { model.begin("搜索") } label: { hovered in
                Label("搜索", systemImage: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(hovered ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                    .padding(.horizontal, 9).frame(height: 27)
                    .background(hovered ? HandworkStyle.softAccent : HandworkStyle.surface, in: Capsule())
                    .overlay { Capsule().strokeBorder(HandworkStyle.strokeStrong, lineWidth: HandworkStyle.hairline(scale)) }
            }.accessibilityLabel("搜索命令").help("搜索命令")
        }
    }

    private func backButton(_ title: String) -> some View {
        Button(action: model.escape) { Label(title, systemImage: "chevron.left") }
            .labelStyle(MenuBackLabelStyle()).buttonStyle(.plain)
            .accessibilityLabel(model.backLabel)
    }

    private var tabs: some View {
        let track = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let fill = scheme == .dark ? Color.black.opacity(0.20) : HandworkStyle.stroke.opacity(0.60)
        return HStack(spacing: 2) {
            tab("工具箱", icon: "square.grid.2x2", selected: !tasksSelected) { model.selectTasks(false) }
            tab("待办清单", icon: "checklist", selected: tasksSelected, count: pending.count) { model.selectTasks(true) }
        }
        .padding(3)
        .background(track.fill(fill))
        .overlay { track.strokeBorder(HandworkStyle.stroke, lineWidth: 0.5).allowsHitTesting(false) }
    }

    private func tab(_ title: String, icon: String, selected: Bool, count: Int? = nil, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let raised = scheme == .dark ? HandworkStyle.surface.mix(with: HandworkStyle.stroke, by: 0.42) : HandworkStyle.surface
        return MenuHoverButton(action: action) { hovered in
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 12, weight: .medium))
                Text(title).font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                if let count, count > 0 {
                    Text(String(count)).font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 5).frame(minWidth: 17, minHeight: 16)
                        .background(selected ? HandworkStyle.softAccent : HandworkStyle.surface.opacity(0.65), in: Capsule())
                }
            }
            .frame(maxWidth: .infinity, minHeight: 29)
            .foregroundStyle(selected || hovered ? HandworkStyle.inkAccent : .secondary)
            .background {
                if selected {
                    shape.fill(raised)
                        .overlay { shape.strokeBorder(HandworkStyle.stroke.opacity(0.7), lineWidth: 0.5) }
                }
            }
        }
        .accessibilityLabel(title)
        .accessibilityValue(count.map { "\($0) 项未完成" } ?? "")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    @ViewBuilder private var toolsView: some View {
        let tools = toolboxActions.filter { $0 != .transfer && app.enabled($0) }
        let hasWindows = app.enabled(.window(.left))
        if !tools.isEmpty || hasWindows {
            VStack(spacing: 0) {
                ForEach(Array(stride(from: 0, to: tools.count, by: 2)), id: \.self) { start in
                    if start > 0 { rule }
                    HStack(spacing: 0) {
                        toolCell(tools[start])
                        if start + 1 < tools.count {
                            HandworkDivider(vertical: true).frame(height: 15)
                            toolCell(tools[start + 1])
                        } else if hasWindows {
                            HandworkDivider(vertical: true).frame(height: 15)
                            windowLayoutsButton
                        }
                    }
                }
                if hasWindows && tools.count.isMultiple(of: 2) {
                    if !tools.isEmpty { rule }
                    windowLayoutsButton
                }
            }
            .padding(3)
            .modifier(MenuCard())
        }
        if app.enabled(.fanControl) {
            MenuFanQuickStrip(fanManager: app.fanControl, metrics: app.systemMetrics) {
                model.close(restore: false)
                app.showWorkspace(.fanControl)
            }
        }
        if app.enabled(.transfer) {
            MenuHoverButton { invoke(.transfer) } label: { hovered in
                HStack(spacing: 7) {
                    Image(systemName: ToolAction.transfer.symbol).foregroundStyle(HandworkStyle.inkAccent)
                    Text("局域网快传").font(.system(size: 12.5, weight: .medium)).fixedSize()
                    Spacer(minLength: 2)
                    if app.transferActive, let controller = app.existingTransfer {
                        TransferConnectionLabel(model: controller, resized: model.resizeToContent)
                    } else {
                        Text("未开启").font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                    }
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 11).padding(.vertical, 7).frame(minHeight: 34)
                .modifier(MenuCard(fill: hovered ? HandworkStyle.softAccent : HandworkStyle.surface))
            }
        }
        if app.enabled(.proxy) {
            MenuHoverButton { model.begin("网络代理") } label: { hovered in
                HStack(spacing: 7) {
                    Image(systemName: "waveform.path.ecg").foregroundStyle(HandworkStyle.inkAccent)
                    Text("网络代理").font(.system(size: 12.5, weight: .medium))
                    Spacer()
                    if app.relayActive, let relay = app.existingRelay {
                        MenuRelaySpeed(relay: relay)
                    } else {
                        Text(app.relayStarting ? "正在连接" : "未连接")
                            .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                    }
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 11).frame(height: 34)
                .modifier(MenuCard(fill: hovered ? HandworkStyle.softAccent : HandworkStyle.surface))
            }.accessibilityLabel("网络代理").help("代理状态与控制")
        }
        if tools.isEmpty && !hasWindows && !app.enabled(.brightness) && !app.enabled(.fanControl) && !app.enabled(.proxy) && !app.enabled(.transfer) {
            HandworkEmptyState(symbol: "square.grid.2x2", title: "暂无已启用的工具", actionTitle: "管理模块") {
                model.close(restore: false)
                app.showSettings(page: "模块")
            }
        }
    }

    private var windowLayoutsButton: some View {
        MenuHoverButton { model.begin("窗口管理") } label: { hovered in
            toolRow("窗口管理", symbol: "rectangle.split.2x1", hovered: hovered) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel("窗口管理")
    }

    private var rule: some View {
        HandworkDivider().padding(.horizontal, 9)
    }

    private func toolCell(_ tool: ToolAction, selected: Bool = false) -> some View {
        let proxy = tool == .proxy ? ProxyActivity(app) : nil
        let title = searching ? WorkspaceCommand.tool(tool).title : tool.title
        return MenuHoverButton { invoke(tool) } label: { hovered in
            toolRow(title, symbol: tool.symbol, hovered: hovered, selected: selected) {
                if let proxy { proxy.dot }
                shortcutBadge(for: tool)
            }
        }
        .accessibilityLabel(title).accessibilityValue(proxy?.label ?? "")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityHint(keys.errors[tool] ?? keys.workspaceShortcut(for: tool) ?? "")
        .help(toolHelp(tool, status: proxy?.label))
    }

    private func toolRow<Trailing: View>(_ title: String, symbol: String, hovered: Bool, selected: Bool = false,
                                         @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                .foregroundStyle(hovered || selected ? HandworkStyle.inkAccent : HandworkStyle.textSecondary).frame(width: 16)
            Text(title).font(.system(size: 12.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.9)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .padding(.horizontal, 7)
        .frame(maxWidth: .infinity, minHeight: 32)
        .background(selected ? HandworkStyle.softAccent : (hovered ? HandworkStyle.canvas : .clear), in: HandworkStyle.shape(8))
        .overlay(alignment: .leading) {
            if selected {
                Capsule().fill(HandworkStyle.accent).frame(width: 2, height: 13)
                    .padding(.leading, 2).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private func shortcutBadge(for tool: ToolAction) -> some View {
        if let shortcut = keys.workspaceShortcut(for: tool) {
            HandworkKeycap(text: shortcut)
        } else if keys.errors[tool] != nil {
            Image(systemName: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
        }
    }

    private func toolHelp(_ tool: ToolAction, status: String? = nil) -> String {
        [tool.title, status, keys.workspaceShortcut(for: tool), keys.errors[tool]].compactMap { $0 }.joined(separator: "  ")
    }

    private var searchView: some View {
        let commands = results
        let rowHeight: CGFloat = 33
        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium))
                    .foregroundStyle(HandworkStyle.inkAccent).accessibilityHidden(true)
                MenuInput(placeholder: "搜索命令", text: $model.query, move: { direction in
                    model.moveSearch(direction, count: results.count)
                }, focusRequest: focusRequest, submit: runSelectedCommand)
                if !model.query.isEmpty {
                    iconButton("清除搜索", "xmark.circle.fill") {
                        model.query = ""
                        focusRequest += 1
                    }
                }
                Button(action: model.escape) { HandworkKeycap(text: "esc") }
                    .buttonStyle(.plain).accessibilityLabel("关闭搜索").help("关闭搜索")
            }
            .padding(.horizontal, 11).frame(height: 39)
            .background(HandworkStyle.surface, in: HandworkStyle.shape(HandworkStyle.Radius.field))
            .overlay {
                HandworkStyle.shape(HandworkStyle.Radius.field)
                    .strokeBorder(HandworkStyle.accent.opacity(0.72), lineWidth: 1.2).allowsHitTesting(false)
            }
            if commands.isEmpty {
                HandworkEmptyState(symbol: "magnifyingglass", title: "没有匹配的命令")
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(commands.enumerated()), id: \.element) { index, command in
                                searchRow(command, selected: index == model.searchIndex).frame(height: rowHeight).id(command)
                            }
                        }
                    }
                    .frame(height: CGFloat(min(commands.count, model.searchRowCapacity(rowHeight: rowHeight))) * rowHeight)
                    .onChange(of: model.searchIndex) {
                        if commands.indices.contains(model.searchIndex) { reader.scrollTo(commands[model.searchIndex]) }
                    }
                    .onChange(of: commands) {
                        model.moveSearch(0, count: commands.count)
                        if commands.indices.contains(model.searchIndex) {
                            reader.scrollTo(commands[model.searchIndex], anchor: .top)
                        }
                    }
                }
                .padding(4).modifier(MenuCard())
            }
        }
    }

    @ViewBuilder private func searchRow(_ command: MenuCommand, selected: Bool) -> some View {
        if case .tool(let tool) = command {
            toolCell(tool, selected: selected)
        } else {
            MenuHoverButton { invoke(command) } label: { hovered in
                toolRow(command.title, symbol: command.symbol, hovered: hovered, selected: selected) { EmptyView() }
            }
            .accessibilityLabel(command.title)
            .accessibilityAddTraits(selected ? [.isSelected] : [])
        }
    }

    private func runSelectedCommand() {
        let matches = results
        guard !model.hasMarkedText, matches.indices.contains(model.searchIndex) else { return }
        invoke(matches[model.searchIndex])
    }

    private func invoke(_ command: MenuCommand) {
        switch command {
        case .tool(let tool): invoke(tool)
        case .quickTask: model.begin("待办")
        case .workspace: model.showMain()
        case .open(let command):
            model.close(restore: false)
            if case .destination = command { app.showWorkspace() }
            command.perform(in: app)
        case .settings:
            model.close(restore: false)
            app.showSettings()
        }
    }

    private func taskSection(expanded: Bool) -> some View {
        let tasks = pending
        let maxVisibleRows = 10
        let rowHeight: CGFloat = expanded ? 33 : 28
        let rowSpacing: CGFloat = 2
        let visibleCount = min(tasks.count, maxVisibleRows)
        let listHeight = visibleCount > 0
            ? CGFloat(visibleCount) * rowHeight + CGFloat(max(0, visibleCount - 1)) * rowSpacing
            : 0
        let orderedIDs = tasks.map(\.id)
        let spaceName = expanded ? "menuTodoExpanded" : "menuTodoCompact"
        let rowsContent = VStack(spacing: rowSpacing) {
            ForEach(tasks) { item in
                MenuTodoRow(
                    item: item,
                    expanded: expanded,
                    rowHeight: rowHeight,
                    spaceName: spaceName,
                    orderedIDs: orderedIDs,
                    dragState: todoDrag,
                    onComplete: {
                        model.error = ""
                        desk.complete(item.id)
                        if desk.items.first(where: { $0.id == item.id })?.completed == nil { model.error = desk.message }
                    },
                    onOpen: {
                        model.close(restore: false)
                        app.openOrganizer("待办", selection: item.id)
                    },
                    onSetPriority: { priority in
                        model.error = ""
                        if !desk.setPriority(item, to: priority) { model.error = desk.message }
                    },
                    onCustomizeColors: {
                        model.close(restore: false)
                        app.showSettings(page: "通用")
                    },
                    onReorder: { sourceID, targetID in
                        model.error = ""
                        if !desk.moveTodo(id: sourceID, to: targetID, in: tasks) {
                            if !desk.message.isEmpty { model.error = desk.message }
                        }
                    }
                )
            }
        }
        .coordinateSpace(name: spaceName)

        return VStack(alignment: .leading, spacing: 3) {
            if model.editing == "待办" {
                HStack(spacing: 8) {
                    Image(systemName: "plus").foregroundStyle(HandworkStyle.inkAccent)
                    MenuInput(placeholder: "写一条待办，回车保存", text: $model.quick, focusRequest: focusRequest, submit: saveTask)
                        .frame(minHeight: 22)
                    iconButton("保存待办", "return", action: saveTask)
                        .disabled(model.quick.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.leading, 8).padding(.trailing, 2).frame(height: 30)
                .background(HandworkStyle.softAccent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                HStack(spacing: 4) {
                    Button { model.begin("待办") } label: {
                        HStack(spacing: 8) {
                            Image(systemName: model.quick.isEmpty ? "plus.circle" : "pencil.circle").foregroundStyle(HandworkStyle.inkAccent)
                            Text(model.quick.isEmpty ? "快速记待办" : model.quick)
                                .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Spacer(minLength: 4)
                            if tasks.count > maxVisibleRows {
                                Text("共 \(tasks.count) 项 · 可滚动")
                                    .font(.system(size: 10.5, weight: .medium)).monospacedDigit()
                                    .foregroundStyle(HandworkStyle.textSecondary)
                                    .fixedSize()
                            } else if !expanded && tasks.count > 0 {
                                Text("\(tasks.count)")
                                    .font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                                    .foregroundStyle(HandworkStyle.textSecondary)
                                    .padding(.horizontal, 6).frame(height: 17)
                                    .background(HandworkStyle.surfaceElevated, in: Capsule())
                            }
                        }.padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(MenuFeedbackStyle())
                    .accessibilityLabel(model.quick.isEmpty ? "快速记待办" : "继续编辑待办")
                    .accessibilityValue(model.quick)

                    MenuHoverButton {
                        model.close(restore: false)
                        app.showSettings(page: "通用")
                    } label: { hovered in
                        Image(systemName: "paintpalette")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(hovered ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                            .frame(width: 24, height: 24)
                            .background(hovered ? HandworkStyle.softAccent : .clear, in: HandworkStyle.shape(6))
                    }
                    .accessibilityLabel("自定义待办优先级颜色")
                    .help("自定义 1-3 档优先级颜色梯度")
                }
            }
            if !tasks.isEmpty {
                if tasks.count > maxVisibleRows {
                    ScrollView(.vertical) {
                        rowsContent
                            .padding(.vertical, 1)
                    }
                    .scrollIndicators(.automatic)
                    .frame(height: listHeight)
                } else {
                    rowsContent
                }
            }
            if expanded && tasks.isEmpty {
                Text("没有未完成的待办").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
            }
            if let id = desk.undoID, let completed = desk.items.first(where: { $0.id == id && $0.completed != nil }) {
                let outline = Capsule(style: .circular)
                MenuHoverButton {
                    model.error = ""
                    desk.complete(id)
                    if desk.undoID == id { model.error = desk.message }
                } label: { hovered in
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle")
                        Text("已完成").fontWeight(.medium)
                        Text(completed.title).lineLimit(1).foregroundStyle(HandworkStyle.textSecondary)
                        Spacer(minLength: 2)
                        Image(systemName: "arrow.uturn.backward")
                        Text("撤销").fontWeight(.semibold)
                    }
                    .font(.system(size: 11.5)).foregroundStyle(HandworkStyle.inkAccent)
                    .padding(.horizontal, 10).frame(height: 25)
                    .background(HandworkStyle.softAccent, in: outline)
                    .overlay { outline.strokeBorder(HandworkStyle.accent.opacity(hovered ? 0.65 : 0.18)) }
                }
                .padding(.horizontal, 4)
                .accessibilityLabel("撤销完成")
                .accessibilityValue(completed.title)
            }
            if expanded {
                HandworkDivider()
                Button { invoke(.todo) } label: {
                    HStack {
                        Text("查看全部待办").font(.system(size: 12, weight: .medium))
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.caption)
                    }.foregroundStyle(HandworkStyle.inkAccent).padding(.horizontal, 8).frame(height: 28)
                }
                .buttonStyle(MenuFeedbackStyle())
            }
            if !model.error.isEmpty {
                Text(model.error).foregroundStyle(HandworkStyle.dangerInk).font(.caption).padding(.horizontal, 8)
            }
        }
        .padding(5)
        .modifier(MenuCard())
        .onChange(of: orderedIDs) { _, ids in
            todoDrag.pruneFrames(keeping: Set(ids))
        }
    }

    private var recordingControls: some View {
        let recorder = app.workspaceRecorder
        let canPause = recorder.stage == .running || recorder.stage == .paused
        let countdown = recorder.stage == .countdown
        let stopTitle = countdown ? "取消录制" : "停止并保存"
        let tone: HandworkTone = app.recordPaused ? .warning : .danger
        return HStack(spacing: 6) {
            Image(systemName: recorder.mode == .audio ? "waveform" : "record.circle")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(tone.ink)
                .frame(width: 27, height: 27).background(tone.fill, in: Circle()).accessibilityHidden(true)
            Text(app.recordLabel).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                .lineLimit(1)
            Spacer(minLength: 2)
            if canPause {
                iconButton(app.recordPaused ? "继续录制" : "暂停录制",
                           app.recordPaused ? "play.fill" : "pause.fill", action: app.pauseRecording)
            }
            MenuHoverButton {
                model.close(restore: false)
                app.stopRecording()
            } label: { hovered in
                Label(stopTitle, systemImage: countdown ? "xmark" : "stop.fill")
                    .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(HandworkStyle.dangerInk)
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(HandworkStyle.dangerSoft, in: HandworkStyle.shape(7))
                    .overlay {
                        HandworkStyle.shape(7).strokeBorder(HandworkStyle.danger.opacity(hovered ? 0.58 : 0.18),
                                                           lineWidth: HandworkStyle.hairline(scale))
                    }
            }.accessibilityLabel(stopTitle)
        }.padding(6).modifier(MenuCard())
    }

    private var footer: some View {
        HStack(spacing: 4) {
            MenuHoverButton(action: model.showMain) { hovered in
                HStack(spacing: 6) {
                    Image(systemName: "macwindow").font(.system(size: 14, weight: .medium))
                    Text("打开主界面")
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hovered ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                .padding(.horizontal, 7).frame(height: 29)
                .background(hovered ? HandworkStyle.softAccent : .clear, in: HandworkStyle.shape(7))
            }.accessibilityLabel("打开主界面").help("打开主界面")
            Spacer()
            if let release = updater.availableRelease {
                menuUpdateButton(for: release)
            }
            iconButton("设置", "gearshape") {
                model.close(restore: false)
                app.showSettings()
            }
            HandworkDivider(vertical: true).frame(height: 13)
            iconButton("退出", "power", tint: HandworkStyle.dangerInk) { model.close(); NSApp.terminate(nil) }
        }
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(HandworkStyle.surface.opacity(0.52))
    }

    /// 状态栏面板底部更新胶囊（参考 Magpie 紧凑提示样式），有新版本时直观展示并一键直达更新页。
    private func menuUpdateButton(for release: AppReleaseInfo) -> some View {
        let info: (symbol: String, text: String, ready: Bool) = {
            switch updater.state {
            case .downloading(_, let progress, _, let total):
                return ("arrow.down", total > 0 ? "\(Int(progress * 100))%" : "下载中", false)
            case .readyToInstall(_, let file):
                return ("arrow.up", file.pathExtension.lowercased() == "dmg" ? "已下载" : "重启更新", true)
            default:
                return ("arrow.up", "更新", false)
            }
        }()
        return MenuHoverButton {
            model.close(restore: false)
            app.showSettings(page: "关于")
        } label: { hovered in
            HStack(spacing: 4) {
                Image(systemName: info.symbol).font(.system(size: 11, weight: .bold))
                Text(info.text).font(.system(size: 11.5, weight: .semibold)).monospacedDigit()
            }
            .foregroundStyle(info.ready ? HandworkStyle.onAccent : HandworkStyle.inkAccent)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(
                info.ready
                    ? (hovered ? HandworkStyle.accent.opacity(0.90) : HandworkStyle.accent)
                    : (hovered ? HandworkStyle.accent.opacity(0.18) : HandworkStyle.softAccent),
                in: Capsule()
            )
            .overlay {
                if !info.ready {
                    Capsule().strokeBorder(HandworkStyle.accent.opacity(hovered ? 0.55 : 0.30),
                                           lineWidth: HandworkStyle.hairline(scale))
                }
            }
        }
        .accessibilityLabel("发现新版本 \(release.tagName)，\(info.text)")
        .help("发现新版本 \(release.tagName)，点击查看更新详情")
    }

    private func iconButton(_ name: String, _ symbol: String, tint: Color = HandworkStyle.inkAccent,
                            action: @escaping () -> Void) -> some View {
        MenuHoverButton(action: action) { hovered in
            Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                .foregroundStyle(hovered ? tint : .secondary)
                .frame(width: 28, height: 28)
                .background(hovered ? tint.opacity(0.13) : .clear,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .accessibilityLabel(name).help(name)
    }

    private func invoke(_ action: ToolAction) {
        guard app.enabled(action) else { return }
        if action == .proxy { model.begin("网络代理"); return }
        let target = model.prior
        model.close(restore: action != .recording && action != .audioRecording)
        if case .window(let command) = action { app.windows.perform(command, on: target) }
        else if action == .selectionTranslation { app.translateSelection(in: target) }
        else { app.invoke(action) }
    }

    private func saveTask() {
        guard !model.hasMarkedText else { return }
        let title = model.quick.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        if desk.save(DeskItem(kind: .todo, title: title)) {
            model.quick = ""; model.error = ""
            focusRequest += 1
        } else { model.error = desk.message }
    }
}

private struct MenuTodoRow: View {
    let item: DeskItem
    let expanded: Bool
    let rowHeight: CGFloat
    let spaceName: String
    let orderedIDs: [UUID]
    @ObservedObject var dragState: TodoDragReorderState
    let onComplete: () -> Void
    let onOpen: () -> Void
    let onSetPriority: (TodoPriority) -> Void
    let onCustomizeColors: () -> Void
    let onReorder: (UUID, UUID) -> Void
    private let priorityTheme = TodoPriorityTheme.shared
    @State private var hovered = false
    @State private var overCheck = false
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDragging: Bool { dragState.draggingID == item.id }
    private var isDropTarget: Bool { dragState.dropTargetID == item.id }

    private var reorderGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(spaceName))
            .onChanged { value in
                dragState.updateDrag(id: item.id, translationY: value.translation.height, orderedIDs: orderedIDs)
            }
            .onEnded { _ in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                    dragState.finishDrag(commit: onReorder)
                }
            }
    }

    var body: some View {
        let palette = priorityTheme.palette(for: item.priority)
        let shape = HandworkStyle.shape(7)
        let rowBackground: Color = {
            if isDragging { return HandworkStyle.surface }
            if hovered { return palette?.soft ?? HandworkStyle.softAccent }
            return palette?.rowTint ?? .clear
        }()

        HStack(spacing: 2) {
            // 拖动排序手柄（悬停或拖动时清晰显现）。
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(isDragging ? HandworkStyle.inkAccent : HandworkStyle.textTertiary)
                .frame(width: 14, height: rowHeight)
                .opacity(hovered || isDragging ? 0.85 : 0.18)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .named(spaceName))
                        .onChanged { value in
                            dragState.updateDrag(id: item.id, translationY: value.translation.height, orderedIDs: orderedIDs)
                        }
                        .onEnded { _ in
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                dragState.finishDrag(commit: onReorder)
                            }
                        }
                )
                .help("按住上下拖动排序")
                .accessibilityHidden(true)

            Button(action: onComplete) {
                Image(systemName: overCheck ? "checkmark.circle" : "circle")
                    .font(.system(size: 14, weight: palette == nil ? .regular : .semibold))
                    .foregroundStyle(overCheck ? HandworkStyle.inkAccent : (palette?.fill ?? HandworkStyle.textSecondary))
                    .frame(width: 24, height: rowHeight)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { overCheck = $0 }
            .accessibilityLabel("完成" + item.title)
            .help("标记为完成")

            HStack(spacing: 4) {
                Text(verbatim: item.title)
                    .font(.system(size: 12.5, weight: item.priority == .high ? .medium : .regular))
                    .lineLimit(1)
                    .foregroundStyle(hovered ? (palette?.ink ?? HandworkStyle.inkAccent) : HandworkStyle.textPrimary)
                Spacer(minLength: 2)
                if expanded, let date = item.scheduled {
                    Text(date, format: .dateTime.month().day().hour().minute())
                        .font(.system(size: 10.5)).monospacedDigit().foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, minHeight: rowHeight, maxHeight: rowHeight)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            .gesture(reorderGesture)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("查看" + item.title)
            .accessibilityValue(([item.priority == .none ? nil : item.priority.title,
                                  expanded ? item.scheduled.map { $0.formatted(date: .abbreviated, time: .shortened) } : nil]
                .compactMap { $0 }).joined(separator: "，"))
            .help("点击查看详情，按住上下拖动排序")

            TodoPriorityMenuButton(
                priority: item.priority,
                compact: true,
                rowHovered: hovered,
                onSelect: onSetPriority,
                onCustomize: onCustomizeColors
            )
            .padding(.trailing, 4)
        }
        .padding(.leading, 3)
        .frame(height: rowHeight)
        .background(rowBackground, in: shape)
        .overlay(alignment: .leading) {
            if let palette {
                Capsule()
                    .fill(palette.fill)
                    .frame(width: 3)
                    .padding(.vertical, 5)
                    .padding(.leading, 1)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if isDragging {
                shape.strokeBorder(HandworkStyle.accent, lineWidth: 1.2).allowsHitTesting(false)
            } else if let palette {
                shape.strokeBorder(palette.border.opacity(hovered ? 0.85 : 0.45),
                                   lineWidth: HandworkStyle.hairline(scale)).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .top) {
            TodoDropIndicator(visible: isDropTarget && !dragState.dropAfter)
                .offset(y: -2)
        }
        .overlay(alignment: .bottom) {
            TodoDropIndicator(visible: isDropTarget && dragState.dropAfter)
                .offset(y: 2)
        }
        .scaleEffect(isDragging ? 1.015 : 1)
        .shadow(color: isDragging ? .black.opacity(0.16) : .clear, radius: 6, y: 3)
        .offset(y: isDragging ? dragState.dragOffsetY : 0)
        .zIndex(isDragging ? 10 : 0)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(spaceName)) } action: { frame in
            dragState.updateFrame(frame, for: item.id)
        }
        .onHover { hovered = $0 }
        .contextMenu {
            Menu("设置优先级") {
                ForEach(TodoPriority.levels) { level in
                    Button(level.title + (item.priority == level ? " ✓" : "")) { onSetPriority(level) }
                }
                Button(TodoPriority.none.title + (item.priority == .none ? " ✓" : "")) { onSetPriority(.none) }
            }
            Button("自定义优先级颜色…", action: onCustomizeColors)
            Divider()
            Button("完成待办", action: onComplete)
            Button("查看详情", action: onOpen)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
    }
}

private struct MenuCard: ViewModifier {
    var fill = HandworkStyle.surface
    @Environment(\.displayScale) private var scale
    func body(content: Content) -> some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.card)
        content.background(fill, in: shape)
            .overlay { shape.strokeBorder(HandworkStyle.strokeStrong, lineWidth: HandworkStyle.hairline(scale)).allowsHitTesting(false) }
    }
}

private struct MenuHoverButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: (Bool) -> Label
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) { label(hovered).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
    }
}

private struct MenuBackLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        BackLabel(configuration: configuration)
    }

    private struct BackLabel: View {
        let configuration: LabelStyleConfiguration
        @State private var hovered = false

        var body: some View {
            HStack(spacing: 9) {
                configuration.icon.font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(HandworkStyle.inkAccent)
                    .frame(width: 27, height: 27)
                    .background(hovered ? HandworkStyle.softAccent : HandworkStyle.surface,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(hovered ? HandworkStyle.accent : HandworkStyle.stroke)
                    }
                configuration.title.font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
        }
    }
}

private struct MenuFeedbackStyle: ButtonStyle {
    var radius: CGFloat = 6
    func makeBody(configuration: Configuration) -> some View {
        Feedback(configuration: configuration, radius: radius)
    }

    private struct Feedback: View {
        let configuration: Configuration
        let radius: CGFloat
        @State private var hovered = false
        var body: some View {
            configuration.label.overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(HandworkStyle.accent.opacity(configuration.isPressed ? 0.18 : (hovered ? 0.09 : 0)))
                    .allowsHitTesting(false)
            }
            .onHover { hovered = $0 }
        }
    }
}
