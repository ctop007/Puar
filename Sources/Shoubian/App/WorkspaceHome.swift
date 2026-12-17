import SwiftUI

struct WorkspaceHome: View {
    @ObservedObject var app: AppDelegate
    @ObservedObject var keys: Shortcuts
    let desk: OrganizerController
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    featuredTools(width: geometry.size.width, compact: geometry.size.height < 445)
                    HomeQuickTools(app: app, pins: app.capture.pins)
                    if app.enabled(.transfer), app.transferActive, let controller = app.existingTransfer {
                        Button { app.showWorkspace(.transfer) } label: {
                            TransferConnectionLabel(model: controller)
                        }.buttonStyle(.plain)
                    }
                    if app.enabled(.todo) {
                        HomeOrganizerCards(desk: desk, app: app, sideBySide: geometry.size.width >= 630)
                    }
                    if app.modules.allSatisfy(app.disabled.contains) {
                        HandworkEmptyState(symbol: "switch.2", title: "尚未启用工具", actionTitle: "选择模块") {
                            app.showSettings(page: "模块")
                        }.frame(maxWidth: .infinity, minHeight: min(geometry.size.height, 320))
                    }
                }
                .padding(.horizontal, 2).padding(.top, 2).padding(.bottom, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder private func featuredTools(width: CGFloat, compact: Bool) -> some View {
        let shortcuts = [ToolAction.regionTranslation, .clipboard].filter(app.enabled)
        if app.enabled(.capture) {
            HStack(spacing: 12) {
                captureCard(compact: compact)
                if !shortcuts.isEmpty {
                    VStack(spacing: 10) {
                        ForEach(shortcuts) { shortcut($0) }
                    }.frame(width: min(238, max(158, width * 0.31)))
                }
            }.frame(height: compact ? 135 : 170)
        } else if !shortcuts.isEmpty {
            HStack(spacing: 12) {
                ForEach(shortcuts) { shortcut($0) }
            }.frame(height: 80)
        }
    }

    private func captureCard(compact: Bool) -> some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.card)
        let startCapture = { app.captureFromWorkspace(.capture) }
        let dark = scheme == .dark
        let start = dark ? Color(red: 0.10, green: 0.18, blue: 0.15) : Color(red: 0.96, green: 0.98, blue: 0.95)
        let end = dark ? Color(red: 0.10, green: 0.28, blue: 0.23) : Color(red: 0.81, green: 0.90, blue: 0.83)
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                let titleLayout = compact ? AnyLayout(HStackLayout(spacing: 9)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                titleLayout {
                    Text("区域截图").font(.system(size: compact ? 22 : 25, weight: .semibold)).foregroundStyle(HandworkStyle.textPrimary)
                    if let chord = binding(.capture) { HandworkKeycap(text: chord) }
                }
                .allowsHitTesting(false).accessibilityHidden(true)
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    Button(action: startCapture) {
                        Label("开始框选", systemImage: ToolAction.capture.symbol)
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle())
                    .accessibilityLabel("区域截图").accessibilityHint(binding(.capture) ?? "")
                    .accessibilityIdentifier("workspace.home.capture")
                    Button { app.captureFromWorkspace(.regionOCR) } label: {
                        Label("取字", systemImage: ToolAction.regionOCR.symbol)
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .accessibilityLabel("截图取字").accessibilityHint(binding(.regionOCR) ?? "")
                    .accessibilityIdentifier("workspace.home.regionOCR")
                    .help("框选屏幕区域并提取文字")
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            CaptureLandscape(dark: dark, backing: end).allowsHitTesting(false)
        }
        .padding(compact ? 16 : 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            shape.fill(LinearGradient(colors: [start, end], startPoint: .topLeading, endPoint: UnitPoint(x: 1, y: 0.7)))
                .contentShape(shape).onTapGesture(perform: startCapture).accessibilityHidden(true)
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(HandworkStyle.accent.opacity(0.24), lineWidth: 0.7).allowsHitTesting(false) }
    }

    private func binding(_ action: ToolAction) -> String? {
        app.enabled(action) ? keys.workspaceShortcut(for: action) : nil
    }

    private func shortcut(_ action: ToolAction) -> some View {
        let tone: HandworkTone = action == .clipboard ? .info : .accent
        return Button { WorkspaceCommand.tool(action).perform(in: app) } label: {
            HandworkCard(padding: 0) {
                HStack(spacing: 9) {
                    Image(systemName: action.symbol)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(tone.ink).frame(width: 34, height: 34)
                        .background(tone.fill, in: HandworkStyle.shape(HandworkStyle.Radius.field))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(action.title).font(HandworkStyle.cardTitle).foregroundStyle(HandworkStyle.textPrimary)
                        if let chord = binding(action) { HandworkKeycap(text: chord) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .buttonStyle(HomeTileButtonStyle())
        .accessibilityLabel(action.title).accessibilityHint(binding(action) ?? "")
        .contextMenu {
            if action == .clipboard {
                Button("打开剪贴板资料库") { app.navigate(to: .clipboard) }
            } else {
                Button("打开翻译工作区") { app.navigate(to: .translation) }
            }
        }
    }
}

private struct HomeTileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.displayScale) private var scale

        var body: some View {
            let shape = HandworkStyle.shape(HandworkStyle.Radius.card)
            let highlighted = enabled && hovered
            configuration.label
                .overlay {
                    shape.strokeBorder(highlighted ? HandworkStyle.accent.opacity(0.65) : .clear,
                                       lineWidth: max(1, HandworkStyle.hairline(scale))).allowsHitTesting(false)
                }
                .contentShape(shape)
                .opacity(enabled ? (configuration.isPressed ? 0.84 : 1) : 0.5)
                .offset(y: highlighted && !configuration.isPressed && !reduceMotion ? -1.5 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: highlighted)
                .onHover { hovered = $0 }
        }
    }
}

private struct HomeQuickTools: View {
    @ObservedObject var app: AppDelegate
    @ObservedObject var pins: PinCollection

    var body: some View {
        let available = WorkspaceCommand.quickTools.filter { $0.isEnabled(in: app) }
        if !available.isEmpty {
            HandworkCard(padding: 4) {
                HStack(spacing: 0) {
                    ForEach(available) { command in
                        if command != available.first { HandworkDivider(vertical: true).frame(height: 21) }
                        if command == .page(.proxy) {
                            HomeQuickButton(command: .page(.proxy),
                                            status: app.relayStarting ? .connecting : (app.relayActive ? .connected : nil)) {
                                command.perform(in: app)
                            }
                        } else if command == .page(.transfer) {
                            HomeQuickButton(command: .page(.transfer),
                                            status: app.transferActive ? .receiving : nil) {
                                command.perform(in: app)
                            }
                        } else {
                            HomeQuickButton(command: command, status: status(for: command)) { command.perform(in: app) }
                        }
                    }
                }
            }.accessibilityElement(children: .contain).accessibilityLabel("快捷工具")
        }
    }

    private func status(for command: WorkspaceCommand) -> HomeToolStatus? {
        switch command {
        case .tool(.pins) where !pins.pins.isEmpty: return .pins(pins.pins.count)
        case .tool(.recording), .tool(.audioRecording):
            guard app.recordActive, (app.workspaceRecorder.mode == .audio) == (command == .tool(.audioRecording)) else { return nil }
            return .recording(paused: app.recordPaused)
        default: return nil
        }
    }
}

private enum HomeToolStatus {
    case pins(Int), recording(paused: Bool), connecting, connected, receiving

    var label: String {
        switch self {
        case .pins(let count): "\(count) 张"
        case .recording(let paused): paused ? "已暂停" : "录制中"
        case .connecting: "连接中"
        case .connected: "已连接"
        case .receiving: "接收中"
        }
    }
}

private struct HomeQuickButton: View {
    let command: WorkspaceCommand
    let status: HomeToolStatus?
    let run: () -> Void

    var body: some View {
        Button(action: run) {
            VStack(spacing: 5) {
                HStack(spacing: 4) {
                    Image(systemName: command.symbol)
                        .font(.system(size: 16, weight: .medium))
                    if let status {
                        if case .recording(let paused) = status {
                            WorkspaceRecordingDot(paused: paused)
                        } else {
                            Text(verbatim: status.label).font(HandworkStyle.micro)
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(HandworkStyle.softAccent, in: Capsule())
                        }
                    }
                }.frame(height: 21).accessibilityHidden(true)
                Text(command.title).font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(HandworkStyle.textPrimary).lineLimit(1)
            }.foregroundStyle(HandworkStyle.inkAccent)
                .frame(maxWidth: .infinity, minHeight: 54).contentShape(Rectangle())
        }
        .buttonStyle(HomeRowButtonStyle())
        .accessibilityLabel(command.title).accessibilityValue(status?.label ?? "")
        .help([command.title, status?.label].compactMap { $0 }.joined(separator: " · "))
    }
}

private struct HomeOrganizerCards: View {
    @ObservedObject var desk: OrganizerController
    let app: AppDelegate
    let sideBySide: Bool
    private let inputHeight: CGFloat = 32
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var todoDrag = TodoDragReorderState()
    @State private var showPriorityColors = false
    private let priorityTheme = TodoPriorityTheme.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    todoCard
                    if sideBySide { notesCard }
                }
                if !sideBySide {
                    GridRow { notesCard }
                }
            }
            if let notice = desk.notice {
                HandworkStatusBanner(tone: notice.tone, message: notice.text, actionTitle: "关闭") { desk.message = "" }
            }
        }
        .onAppear { desk.openStore(); desk.refreshItems() }
    }

    private func header(_ title: String, count: Int, showsColorButton: Bool = false) -> some View {
        HandworkSectionHeader(title: title, count: count > 0 ? count : nil) {
            HStack(spacing: 2) {
                if showsColorButton {
                    Button { showPriorityColors = true } label: {
                        Image(systemName: "paintpalette").font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                    .accessibilityLabel("自定义待办优先级颜色").help("自定义 1-3 档优先级颜色梯度")
                    .popover(isPresented: $showPriorityColors) {
                        TodoPriorityColorEditor(compact: true)
                            .background(HandworkStyle.surface)
                    }
                }
                Button { app.openOrganizer(title) } label: {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                .accessibilityLabel("查看全部" + title).help("查看全部" + title)
            }
        }
    }

    private var todoCard: some View {
        let pending = desk.pendingTodos
        let maxVisibleRows = 10
        let orderedIDs = pending.map(\.id)
        let spaceName = "workspaceHomeTodoList"
        let rowsContent = ForEach(pending) { item in
            HomeTodoRow(
                item: item,
                spaceName: spaceName,
                orderedIDs: orderedIDs,
                dragState: todoDrag,
                dueLabel: dueLabel,
                onComplete: { complete(item.id) },
                onOpen: { app.openOrganizer("待办", selection: item.id) },
                onSetPriority: { priority in
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                        _ = desk.setPriority(item, to: priority)
                    }
                },
                onCustomizeColors: { showPriorityColors = true },
                onReorder: { sourceID, targetID in
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                        _ = desk.moveTodo(id: sourceID, to: targetID, in: pending)
                    }
                }
            )
            .transition(.opacity)
        }

        return HandworkCard(padding: 14) {
            VStack(alignment: .leading, spacing: 0) {
                header("待办", count: pending.count, showsColorButton: true).padding(.bottom, 7)
                HStack(spacing: 7) {
                    Image(systemName: "plus.circle").foregroundStyle(HandworkStyle.inkAccent).accessibilityHidden(true)
                    TextField("记一条待办", text: $desk.quickTodo).textFieldStyle(.plain).font(HandworkStyle.bodyFont)
                        .foregroundStyle(HandworkStyle.textPrimary).accessibilityLabel("记一条待办").onSubmit(saveTodo)
                        .accessibilityIdentifier("workspace.home.todoDraft")
                    if desk.hasQuickTodo {
                        Button("添加", action: saveTodo).buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.mini)
                    }
                }.padding(.horizontal, 3).frame(height: inputHeight)
                HandworkDivider().padding(.bottom, 5)
                if let id = desk.undoID, let finished = desk.items.first(where: { $0.id == id && $0.completed != nil }) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(HandworkStyle.inkAccent)
                        Text("已完成「\(finished.title)」").lineLimit(1)
                        Spacer(minLength: 0)
                        Button("撤销完成") { complete(id) }.buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.mini)
                    }
                    .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textPrimary)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(HandworkStyle.softAccent, in: HandworkStyle.shape(HandworkStyle.Radius.button))
                    .padding(.bottom, 5).transition(.opacity)
                }
                if pending.isEmpty {
                    emptyRow("暂无待办", symbol: "checkmark.circle")
                } else if pending.count > maxVisibleRows {
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 3) { rowsContent }
                            .coordinateSpace(name: spaceName).padding(.vertical, 1)
                    }
                    .scrollIndicators(.automatic)
                    .frame(height: CGFloat(maxVisibleRows) * 37)
                } else {
                    VStack(spacing: 3) { rowsContent }.coordinateSpace(name: spaceName)
                }
            }.frame(maxWidth: .infinity, minHeight: 136, maxHeight: .infinity, alignment: .topLeading)
        }
        .onChange(of: orderedIDs) { _, ids in
            todoDrag.pruneFrames(keeping: Set(ids))
        }
    }

    private func complete(_ id: UUID) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.20)) { desk.complete(id) }
    }

    private func dueLabel(_ date: Date) -> String {
        let format = Date.FormatStyle.dateTime.locale(Locale(identifier: "zh_CN"))
        return date.formatted(Calendar.current.isDateInToday(date) ? format.hour().minute() : format.month().day().hour().minute())
    }

    private func saveTodo() {
        desk.addQuickTodo()
    }

    private var notesCard: some View {
        let notes = desk.items.filter { $0.kind == .note }
        let limit = 3
        let featured = Array(notes.lazy.filter(\.pinned).prefix(limit))
        let shown = featured + notes.lazy.filter { !$0.pinned }.prefix(limit - featured.count)
        return HandworkCard(padding: 14) {
            VStack(alignment: .leading, spacing: 0) {
                header("笔记", count: notes.count).padding(.bottom, 7)
                Button { app.openOrganizer("笔记", newNote: true) } label: {
                    Label("写笔记", systemImage: "square.and.pencil")
                        .font(HandworkStyle.bodyFont).foregroundStyle(HandworkStyle.inkAccent)
                        .padding(.horizontal, 3).frame(maxWidth: .infinity, alignment: .leading).frame(height: inputHeight)
                        .contentShape(Rectangle())
                }.buttonStyle(HomeRowButtonStyle()).accessibilityLabel("写笔记")
                HandworkDivider().padding(.bottom, 5)
                if shown.isEmpty { emptyRow("暂无笔记", symbol: "note.text") }
                ForEach(shown) { item in
                    Button { app.openOrganizer("笔记", selection: item.id) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Image(systemName: item.pinned ? "pin.fill" : "doc.text")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(item.pinned ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: item.title).font(HandworkStyle.rowTitle)
                                    .foregroundStyle(HandworkStyle.textPrimary).lineLimit(1)
                                if !item.excerpt.isEmpty {
                                    Text(verbatim: item.excerpt).font(HandworkStyle.caption)
                                        .foregroundStyle(HandworkStyle.textSecondary).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 1)
                            Text(item.updated, format: .dateTime.locale(Locale(identifier: "zh_CN")).month().day())
                                .font(HandworkStyle.micro).foregroundStyle(HandworkStyle.textSecondary).fixedSize()
                        }
                        .padding(.horizontal, 3).padding(.vertical, 5).frame(minHeight: 34).contentShape(Rectangle())
                    }
                    .buttonStyle(HomeRowButtonStyle()).accessibilityLabel(item.title)
                    .accessibilityValue([item.pinned ? "已置顶" : "", item.excerpt,
                                         item.updated.formatted(date: .abbreviated, time: .omitted)]
                        .filter { !$0.isEmpty }.joined(separator: "，"))
                }
            }.frame(maxWidth: .infinity, minHeight: 136, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func emptyRow(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(HandworkStyle.bodyFont).foregroundStyle(HandworkStyle.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading).padding(.leading, 3)
    }
}

private struct HomeTodoRow: View {
    let item: DeskItem
    let spaceName: String
    let orderedIDs: [UUID]
    @ObservedObject var dragState: TodoDragReorderState
    let dueLabel: (Date) -> String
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
        let shape = HandworkStyle.shape(HandworkStyle.Radius.button)
        let rowBackground: Color = {
            if isDragging { return HandworkStyle.surface }
            if hovered { return palette?.soft ?? HandworkStyle.softAccent }
            return palette?.rowTint ?? .clear
        }()

        HStack(spacing: 4) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isDragging ? HandworkStyle.inkAccent : HandworkStyle.textTertiary)
                .frame(width: 14, height: 28)
                .opacity(hovered || isDragging ? 0.85 : 0.16)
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
                    .font(.system(size: 16, weight: palette == nil ? .regular : .semibold))
                    .foregroundStyle(overCheck ? HandworkStyle.inkAccent : (palette?.fill ?? HandworkStyle.inkAccent))
                    .frame(width: 24, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { overCheck = $0 }
            .accessibilityLabel("完成" + item.title).help("标记为完成")
            .accessibilityIdentifier("workspace.home.complete." + item.id.uuidString)

            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: item.title).font(HandworkStyle.rowTitle).foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)
                    if item.scheduled != nil || !item.tags.isEmpty {
                        HStack(spacing: 4) {
                            if let date = item.scheduled {
                                HandworkBadge(text: dueLabel(date), icon: "clock", tone: .neutral)
                            }
                            if let tag = item.tags.first { HandworkBadge(text: tag, icon: "number", tone: .accent) }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 3).padding(.vertical, 4).frame(minHeight: 34).contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            .gesture(reorderGesture)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onOpen() }
            .accessibilityLabel("查看" + item.title)
            .accessibilityIdentifier("workspace.home.todo." + item.id.uuidString)
            .accessibilityValue(([item.priority == .none ? nil : item.priority.title, item.scheduled.map(dueLabel)]
                .compactMap { $0 } + item.tags).joined(separator: "，"))
            .help("点击查看详情，按住上下拖动排序")

            TodoPriorityMenuButton(
                priority: item.priority,
                compact: true,
                rowHovered: hovered,
                onSelect: onSetPriority,
                onCustomize: onCustomizeColors
            )
            .padding(.trailing, 5)
        }
        .padding(.leading, 3)
        .background(rowBackground, in: shape)
        .overlay(alignment: .leading) {
            if let palette {
                Capsule()
                    .fill(palette.fill)
                    .frame(width: 3)
                    .padding(.vertical, 6)
                    .padding(.leading, 1)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if isDragging {
                shape.strokeBorder(HandworkStyle.accent, lineWidth: 1.2).allowsHitTesting(false)
            } else if let palette {
                shape.strokeBorder(palette.border.opacity(hovered ? 0.85 : 0.42),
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
        .shadow(color: isDragging ? .black.opacity(0.15) : .clear, radius: 6, y: 3)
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

private struct HomeRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovered = false

        var body: some View {
            configuration.label
                .background(hovered || configuration.isPressed ? HandworkStyle.softAccent : .clear,
                            in: HandworkStyle.shape(HandworkStyle.Radius.button))
                .onHover { hovered = $0 }
        }
    }
}

private struct CaptureLandscape: View {
    let dark: Bool
    let backing: Color
    @Environment(\.displayScale) private var scale

    var body: some View {
        Canvas { context, size in
            let inset: CGFloat = 4
            let width = min(300, size.width - 2 * inset)
            guard width >= 60 else { return }
            let height = min(size.height - 2 * inset, width * 0.64)
            let frame = CGRect(x: size.width - width - inset, y: (size.height - height) * 0.5,
                               width: width, height: height)
            let image = Path(roundedRect: frame, cornerSize: CGSize(width: 9, height: 9))
            context.drawLayer { layer in
                layer.addFilter(.shadow(color: .black.opacity(dark ? 0.27 : 0.13), radius: 5, y: 3))
                layer.fill(image, with: .color(backing))
            }
            var picture = context
            picture.clip(to: image)
            drawScenery(in: picture, frame: frame, dark: dark)
            context.stroke(image, with: .color(.white.opacity(dark ? 0.18 : 0.6)), lineWidth: HandworkStyle.hairline(scale))
            drawCorners(in: context, frame: frame.insetBy(dx: -3, dy: -3))
        }.accessibilityHidden(true)
    }

    private func drawScenery(in context: GraphicsContext, frame: CGRect, dark: Bool) {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: frame.minX + x * frame.width, y: frame.minY + y * frame.height)
        }
        let sky = dark ? Color(red: 0.23, green: 0.40, blue: 0.40) : Color(red: 0.64, green: 0.81, blue: 0.77)
        let light = dark ? Color(red: 0.61, green: 0.66, blue: 0.51) : Color(red: 0.94, green: 0.92, blue: 0.76)
        context.fill(Path(frame), with: .linearGradient(Gradient(colors: [sky, light]),
                                                        startPoint: point(0.25, 0), endPoint: point(0.7, 1)))
        let sun = point(0.74, 0.26)
        let radius = frame.height * 0.105
        let halo = Path(ellipseIn: CGRect(x: sun.x - radius * 2.9, y: sun.y - radius * 2.9,
                                          width: radius * 5.8, height: radius * 5.8))
        var glow = context
        glow.blendMode = .screen
        glow.fill(halo, with: .radialGradient(Gradient(colors: [light.opacity(0.45), light.opacity(0)]),
                                              center: sun, startRadius: radius * 0.4, endRadius: radius * 2.9))
        context.fill(Path(ellipseIn: CGRect(x: sun.x - radius, y: sun.y - radius, width: radius * 2, height: radius * 2)),
                     with: .color(dark ? Color(red: 0.88, green: 0.84, blue: 0.64) : Color(red: 1, green: 0.96, blue: 0.78)))

        var distant = Path()
        distant.move(to: point(0, 0.66))
        distant.addQuadCurve(to: point(0.31, 0.42), control: point(0.18, 0.53))
        distant.addQuadCurve(to: point(0.41, 0.47), control: point(0.35, 0.38))
        distant.addQuadCurve(to: point(0.68, 0.53), control: point(0.58, 0.62))
        distant.addQuadCurve(to: point(1, 0.40), control: point(0.88, 0.36))
        distant.addLine(to: point(1, 1)); distant.addLine(to: point(0, 1)); distant.closeSubpath()
        context.fill(distant, with: .color(dark ? Color(red: 0.32, green: 0.49, blue: 0.45) : Color(red: 0.50, green: 0.67, blue: 0.57)))

        var middle = Path()
        middle.move(to: point(0, 0.52))
        middle.addQuadCurve(to: point(0.21, 0.57), control: point(0.10, 0.45))
        middle.addCurve(to: point(0.62, 0.67), control1: point(0.34, 0.71), control2: point(0.48, 0.72))
        middle.addQuadCurve(to: point(1, 0.53), control: point(0.88, 0.53))
        middle.addLine(to: point(1, 1)); middle.addLine(to: point(0, 1)); middle.closeSubpath()
        context.fill(middle, with: .color(dark ? Color(red: 0.16, green: 0.36, blue: 0.31) : Color(red: 0.28, green: 0.52, blue: 0.42)))

        var water = Path()
        water.move(to: point(0, 0.84))
        water.addCurve(to: point(0.77, 0.70), control1: point(0.23, 0.67), control2: point(0.54, 0.77))
        water.addQuadCurve(to: point(1, 0.69), control: point(0.90, 0.67))
        water.addLine(to: point(1, 1)); water.addLine(to: point(0, 1)); water.closeSubpath()
        context.fill(water, with: .linearGradient(Gradient(colors: [light.opacity(0.88), sky]),
                                                  startPoint: point(0.75, 0.62), endPoint: point(0.35, 1)))

        var bank = Path()
        bank.move(to: point(0.08, 1))
        bank.addCurve(to: point(0.68, 0.82), control1: point(0.28, 0.84), control2: point(0.46, 0.92))
        bank.addQuadCurve(to: point(1, 0.72), control: point(0.86, 0.72))
        bank.addLine(to: point(1, 1)); bank.closeSubpath()
        context.fill(bank, with: .color(dark ? Color(red: 0.10, green: 0.25, blue: 0.22) : Color(red: 0.16, green: 0.37, blue: 0.28)))
    }

    private func drawCorners(in context: GraphicsContext, frame: CGRect) {
        let arm: CGFloat = 8
        let bend: CGFloat = 4
        var corners = Path()
        for x in [frame.minX, frame.maxX] {
            for y in [frame.minY, frame.maxY] {
                let dx: CGFloat = x == frame.minX ? 1 : -1
                let dy: CGFloat = y == frame.minY ? 1 : -1
                corners.move(to: CGPoint(x: x, y: y + dy * arm))
                corners.addLine(to: CGPoint(x: x, y: y + dy * bend))
                corners.addQuadCurve(to: CGPoint(x: x + dx * bend, y: y), control: CGPoint(x: x, y: y))
                corners.addLine(to: CGPoint(x: x + dx * arm, y: y))
            }
        }
        context.stroke(corners, with: .color(HandworkStyle.inkAccent), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
    }
}

struct TransferConnectionLabel: View {
    @ObservedObject var model: TransferController
    var resized: (() -> Void)?

    var body: some View {
        Group {
            if !model.activePhones.isEmpty {
                Text(verbatim: "已连接 " + model.connectedNames)
                    .foregroundStyle(HandworkStyle.inkAccent)
            } else if resized != nil {
                Text("等待连接").foregroundStyle(HandworkStyle.textSecondary)
            }
        }
        .font(HandworkStyle.caption)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: model.connectedNames) { resized?() }
    }
}
