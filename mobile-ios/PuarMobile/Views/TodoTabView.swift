import PuarShared
import SwiftUI
import UIKit

// ─── 一、待办筛选与编辑会话模型

/// 主视图分段范围：待办、今日、已完成。
private enum TodoPrimaryScope: String, CaseIterable, Hashable, Sendable {
    case pending
    case today
    case completed

    var title: String {
        switch self {
        case .pending: "待办"
        case .today: "今日"
        case .completed: "已完成"
        }
    }
}

/// 顶栏筛选菜单的细粒度条件。
private enum TodoSecondaryFilter: Hashable, Sendable {
    case all
    case priority(TodoPriority)
    case overdue

    var activeChipTitle: String {
        switch self {
        case .all: ""
        case let .priority(level): level.title
        case .overdue: "仅看逾期"
        }
    }

    var activeTone: HandworkTone {
        switch self {
        case .all: .accent
        case .priority(.high), .overdue: .danger
        case .priority(.medium): .warning
        case .priority(.low): .info
        case .priority(.none): .neutral
        }
    }
}

/// 待办详情编辑 Sheet 启动会话。
private struct TodoEditorSession: Identifiable, Equatable, Sendable {
    let id: UUID
    let existingTodo: SyncDeskRecord?
    let initialTitle: String
    let initialPriority: TodoPriority
    let initialScheduledMillis: Int64?

    init(
        id: UUID = UUID(),
        existingTodo: SyncDeskRecord? = nil,
        initialTitle: String = "",
        initialPriority: TodoPriority = .none,
        initialScheduledMillis: Int64? = nil
    ) {
        self.id = id
        self.existingTodo = existingTodo
        self.initialTitle = initialTitle
        self.initialPriority = initialPriority
        self.initialScheduledMillis = initialScheduledMillis
    }
}

// ─── 二、待办旗舰列表主视图（对标 Things 3 / Apple Reminders，85%+ 屏效）

/// Puar iOS 待办工作台：极简顶栏 + 单行分段 + 高呼吸感纯净任务清单 + 右下角 FAB 呼出 1 秒速记弹窗。
struct TodoTabView: View {
    @Bindable var viewModel: PuarMobileViewModel
    var onOpenSettings: () -> Void = {}

    @Bindable private var themeManager = HandworkThemeManager.shared

    @State private var primaryScope: TodoPrimaryScope = .pending
    @State private var secondaryFilter: TodoSecondaryFilter = .all
    @State private var isSearchVisible: Bool = false
    @State private var searchQuery: String = ""

    @State private var showQuickAddSheet: Bool = false
    @State private var editorSession: TodoEditorSession?
    @State private var referenceDate: Date = Date()

    @Environment(\.displayScale) private var scale

    // ─── 核心派生数据集

    private var nowMillis: Int64 {
        Int64(referenceDate.timeIntervalSince1970 * 1000)
    }

    private var tomorrowStartMillis: Int64 {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: referenceDate)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? referenceDate
        return Int64(tomorrowStart.timeIntervalSince1970 * 1000)
    }

    private var allTodos: [SyncDeskRecord] {
        viewModel.activeDeskRecords
            .filter { $0.kind == SyncDeskRecord.kindTodo }
            .sorted(by: SyncDeskRecord.compareTodos)
    }

    private var notesById: [String: SyncDeskRecord] {
        var map: [String: SyncDeskRecord] = [:]
        for record in viewModel.activeDeskRecords where record.kind == SyncDeskRecord.kindNote {
            map[record.id] = record
        }
        return map
    }

    private var pendingTodos: [SyncDeskRecord] {
        allTodos.filter { $0.completed == nil }
    }

    private var completedTodos: [SyncDeskRecord] {
        allTodos
            .filter { $0.completed != nil }
            .sorted { lhs, rhs in
                let lhsTime = lhs.completed ?? lhs.updated
                let rhsTime = rhs.completed ?? rhs.updated
                if lhsTime != rhsTime { return lhsTime > rhsTime }
                return SyncDeskRecord.compareTodos(lhs, rhs)
            }
    }

    private var todayOrOverdueTodos: [SyncDeskRecord] {
        let cutoff = tomorrowStartMillis
        return pendingTodos.filter { todo in
            guard let scheduled = todo.scheduled else { return false }
            return scheduled < cutoff
        }
    }

    private var primaryScopedTodos: [SyncDeskRecord] {
        switch primaryScope {
        case .pending:
            return pendingTodos
        case .today:
            return todayOrOverdueTodos
        case .completed:
            return completedTodos
        }
    }

    private var filteredTodos: [SyncDeskRecord] {
        let current = nowMillis
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return primaryScopedTodos.filter { todo in
            let matchesSecondary: Bool = {
                switch secondaryFilter {
                case .all:
                    return true
                case let .priority(target):
                    return (TodoPriority(rawValue: todo.priority) ?? .none) == target
                case .overdue:
                    return todo.completed == nil && (todo.scheduled ?? Int64.max) < current
                }
            }()
            guard matchesSecondary else { return false }

            guard !query.isEmpty else { return true }
            return todo.title.lowercased().contains(query)
                || todo.body.lowercased().contains(query)
                || todo.tags.contains(where: { $0.lowercased().contains(query) })
        }
    }

    // ─── 主体视图

    var body: some View {
        let _ = themeManager.accentRGB

        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                VStack(spacing: 0) {
                    // ① 极简顶栏：「待办」 + 搜索 + 筛选/同步菜单 + 设置
                    PuarTabTopBar(
                        title: "待办",
                        connectionState: viewModel.connectionState,
                        onOpenSettings: onOpenSettings
                    ) {
                        PuarToolbarIconButton(
                            systemImage: "magnifyingglass",
                            accessibilityLabel: isSearchVisible ? "收起待办搜索" : "搜索待办",
                            isActive: isSearchVisible || !searchQuery.isEmpty
                        ) {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                                if isSearchVisible {
                                    searchQuery = ""
                                    isSearchVisible = false
                                } else {
                                    isSearchVisible = true
                                }
                            }
                        }

                        todoFilterAndSyncMenu
                    }

                    // ② 紧凑控制区：按需搜索框 + 单行视图分段 + 激活态微筛选胶囊
                    VStack(alignment: .leading, spacing: 9) {
                        if isSearchVisible {
                            HandworkSearchField(
                                placeholder: "搜索待办标题、备注或 #标签…",
                                text: $searchQuery
                            )
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }

                        HandworkSegmentedPicker(
                            options: [
                                .init(value: TodoPrimaryScope.pending, title: "待办", count: pendingTodos.count),
                                .init(value: TodoPrimaryScope.today, title: "今日", count: todayOrOverdueTodos.count),
                                .init(value: TodoPrimaryScope.completed, title: "已完成", count: completedTodos.count)
                            ],
                            selection: $primaryScope,
                            title: "待办视图切换"
                        )

                        if secondaryFilter != .all {
                            activeFilterClearPill
                                .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .leading)))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 10)

                    // ③ 高呼吸感纯净任务清单
                    ScrollView {
                        todoListContent
                            .padding(.horizontal, 16)
                            .padding(.top, 2)
                            .padding(.bottom, 88)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .refreshable {
                        referenceDate = Date()
                        await viewModel.syncNotesNow(silent: false)
                    }
                }

                // ④ 右下角经典 56pt 完美正圆主题色悬浮 + 按钮（呼出 1 秒速记弹窗）
                PuarFloatingActionButton(
                    symbol: "plus",
                    accessibilityLabel: "快速新建待办"
                ) {
                    showQuickAddSheet = true
                }
                .padding(.trailing, 20)
                .padding(.bottom, 20)
            }
            .background(HandworkStyle.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showQuickAddSheet) {
                TodoQuickAddSheet(
                    initialPriority: defaultNewTodoPriority,
                    defaultToToday: primaryScope == .today,
                    onQuickSave: { title, priority, scheduledMillis in
                        handleQuickSaveTodo(
                            title: title,
                            priority: priority,
                            scheduledMillis: scheduledMillis
                        )
                    },
                    onOpenFullEditor: { draftTitle, priority, scheduledMillis in
                        showQuickAddSheet = false
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(260))
                            editorSession = TodoEditorSession(
                                existingTodo: nil,
                                initialTitle: draftTitle,
                                initialPriority: priority,
                                initialScheduledMillis: scheduledMillis
                            )
                        }
                    }
                )
            }
            .sheet(item: $editorSession) { session in
                TodoDetailEditorSheet(
                    viewModel: viewModel,
                    session: session
                )
            }
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(30))
                    referenceDate = Date()
                }
            }
        }
    }

    /// 顶栏「筛选与同步」原生菜单。
    private var todoFilterAndSyncMenu: some View {
        let hasFilter = (secondaryFilter != .all)

        return Menu {
            Section("按优先级与状态筛选") {
                filterMenuOption(title: "全部待办", target: .all)
                filterMenuOption(title: "1档 · 高优", target: .priority(.high))
                filterMenuOption(title: "2档 · 中优", target: .priority(.medium))
                filterMenuOption(title: "3档 · 低优", target: .priority(.low))
                filterMenuOption(title: "仅看逾期", target: .overdue)
            }

            Section {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    referenceDate = Date()
                    Task { await viewModel.syncNotesNow(silent: false) }
                } label: {
                    Label(
                        viewModel.isSyncingNotes ? "正在同步…" : "立即双向同步",
                        systemImage: "arrow.triangle.2.circlepath"
                    )
                }
                .disabled(viewModel.isSyncingNotes)
            }
        } label: {
            Image(systemName: hasFilter ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(hasFilter ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                .frame(width: 36, height: 36)
                .background(hasFilter ? HandworkStyle.softAccent : Color.clear, in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel("筛选待办与同步")
    }

    private func filterMenuOption(title: String, target: TodoSecondaryFilter) -> some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                secondaryFilter = target
            }
        } label: {
            if secondaryFilter == target {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    /// 仅激活次级筛选时浮现的可清除微筛选胶囊。
    private var activeFilterClearPill: some View {
        let tone = secondaryFilter.activeTone
        let hairline = HandworkStyle.hairline(scale)

        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                secondaryFilter = .all
            }
        } label: {
            HStack(spacing: 5) {
                Text("筛选：\(secondaryFilter.activeChipTitle)")
                    .font(.system(size: 12, weight: .semibold))
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 12))
            }
            .foregroundStyle(tone.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(tone.fill, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(tone.ink.opacity(0.26), lineWidth: hairline)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var todoListContent: some View {
        let items = filteredTodos

        if items.isEmpty {
            emptyStateView
                .padding(.top, 36)
        } else {
            LazyVStack(spacing: 10) {
                ForEach(items) { todo in
                    let linkedNotes = todo.noteIDs.compactMap { notesById[$0] }
                    TodoCleanRowCard(
                        todo: todo,
                        linkedNotes: linkedNotes,
                        referenceDate: referenceDate,
                        onToggleCompleted: {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                viewModel.toggleTodoCompleted(todo)
                            }
                        },
                        onEdit: {
                            editorSession = TodoEditorSession(existingTodo: todo)
                        },
                        onSetPriority: { level in
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                viewModel.setTodoPriority(todo, priority: level)
                            }
                        },
                        onMoveOrder: { delta in
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                viewModel.adjustTodoOrder(todo, delta: delta)
                            }
                        },
                        onCreateLinkedNote: {
                            _ = viewModel.createLinkedNote(for: todo, navigateToNote: true)
                        },
                        onJumpToNote: { note in
                            viewModel.jumpToNoteId = note.id
                            viewModel.selectedMainTab = 2
                        },
                        onDelete: {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                                viewModel.softDeleteDeskRecord(id: todo.id)
                            }
                        }
                    )
                }
            }
        }
    }

    private var emptyStateView: some View {
        let hasQuery = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if hasQuery {
            return HandworkEmptyState(
                symbol: "magnifyingglass",
                title: "未找到匹配的待办",
                detail: "换一个关键词试试，或清空当前搜索词。",
                actionTitle: "清空搜索",
                action: { searchQuery = "" }
            )
        }
        if secondaryFilter != .all {
            return HandworkEmptyState(
                symbol: "line.3.horizontal.decrease.circle",
                title: "当前筛选下暂无待办",
                detail: "轻点清除筛选条件即可查看全部待办事项。",
                actionTitle: "清除筛选",
                action: { secondaryFilter = .all }
            )
        }
        switch primaryScope {
        case .pending:
            return HandworkEmptyState(
                symbol: "checkmark.circle",
                title: "待办已清空",
                detail: "轻点右下角「+」1 秒记录新事项，同网自动同步至你的 Mac。",
                actionTitle: "新建待办",
                action: { showQuickAddSheet = true }
            )
        case .today:
            return HandworkEmptyState(
                symbol: "sun.max",
                title: "今日暂无到期事项",
                detail: "设定今日计划时间的任务会自动汇聚于此。",
                actionTitle: "记录今日待办",
                action: { showQuickAddSheet = true }
            )
        case .completed:
            return HandworkEmptyState(
                symbol: "tray",
                title: "暂无已完成归档",
                detail: "勾选任务左侧圆环即可完成并跨端同步归档。"
            )
        }
    }

    private var defaultNewTodoPriority: TodoPriority {
        if case let .priority(level) = secondaryFilter {
            return level
        }
        return .none
    }

    private func handleQuickSaveTodo(title: String, priority: TodoPriority, scheduledMillis: Int64?) {
        if viewModel.quickCreateTodo(title: title, priority: priority, scheduledMillis: scheduledMillis) != nil {
            if primaryScope == .completed {
                primaryScope = .pending
            }
            if case let .priority(level) = secondaryFilter, level != priority {
                secondaryFilter = .all
            } else if secondaryFilter == .overdue {
                secondaryFilter = .all
            }
        }
    }
}

// ─── 三、纯净高呼吸感单行待办卡片（严禁整行染红/染黄）

/// 对标 Things 3 的纯净待办行：仅通过左侧 22pt 圆环描边与微淡圆心表达 1-3 档优先级。
private struct TodoCleanRowCard: View {
    let todo: SyncDeskRecord
    let linkedNotes: [SyncDeskRecord]
    let referenceDate: Date
    let onToggleCompleted: () -> Void
    let onEdit: () -> Void
    let onSetPriority: (TodoPriority) -> Void
    let onMoveOrder: (Double) -> Void
    let onCreateLinkedNote: () -> Void
    let onJumpToNote: (SyncDeskRecord) -> Void
    let onDelete: () -> Void

    @State private var checkScale: CGFloat = 1.0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale

    private var priority: TodoPriority {
        TodoPriority(rawValue: todo.priority) ?? .none
    }

    private var isCompleted: Bool {
        todo.completed != nil
    }

    private var plainBodyExcerpt: String {
        guard !todo.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ""
        }
        return MarkdownMediaParser.plainTextExcerpt(from: todo.body, maxLength: 72)
    }

    private var hasMetadataRow: Bool {
        todo.scheduled != nil || !linkedNotes.isEmpty || !todo.tags.isEmpty
    }

    var body: some View {
        let pColors = HandworkTheme.priorityColors(for: priority)
        let shape = HandworkStyle.shape(HandworkStyle.Radius.card)
        let hairline = HandworkStyle.hairline(scale)

        HStack(alignment: .top, spacing: 12) {
            // 左侧 22pt 精致优先级色环复选框
            checkboxRingButton(priorityColors: pColors)

            // 中间清爽内容区（轻点整行进入详情编辑 Sheet）
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: todo.title)
                    .font(.system(size: 15.5, weight: isCompleted ? .regular : .medium))
                    .foregroundStyle(isCompleted ? HandworkStyle.textTertiary : HandworkStyle.textPrimary)
                    .strikethrough(isCompleted, color: HandworkStyle.textTertiary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                if !plainBodyExcerpt.isEmpty {
                    Text(verbatim: plainBodyExcerpt)
                        .font(.system(size: 13))
                        .foregroundStyle(
                            isCompleted
                                ? HandworkStyle.textTertiary.opacity(0.8)
                                : HandworkStyle.textSecondary
                        )
                        .lineLimit(1)
                }

                if hasMetadataRow {
                    metadataChipsFlow
                        .padding(.top, 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onEdit()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
        .background {
            shape.fill(isCompleted ? HandworkStyle.surface.opacity(0.76) : HandworkStyle.surface)
                .shadow(
                    color: HandworkStyle.shadowColor(for: scheme),
                    radius: 8,
                    y: 2
                )
        }
        .overlay {
            if scheme == .dark {
                shape.strokeBorder(Color.white.opacity(0.055), lineWidth: hairline)
                    .allowsHitTesting(false)
            }
        }
        .contextMenu {
            Menu {
                ForEach([TodoPriority.high, .medium, .low, .none]) { level in
                    Button {
                        onSetPriority(level)
                    } label: {
                        if priority == level {
                            Label(level.title, systemImage: "checkmark")
                        } else {
                            Text(level.title)
                        }
                    }
                }
            } label: {
                Label("更改优先级", systemImage: "flag")
            }

            Button {
                onMoveOrder(-1.0)
            } label: {
                Label("上移一位", systemImage: "arrow.up")
            }

            Button {
                onMoveOrder(1.0)
            } label: {
                Label("下移一位", systemImage: "arrow.down")
            }

            Button {
                onCreateLinkedNote()
            } label: {
                Label("新建并关联笔记", systemImage: "doc.badge.plus")
            }

            Divider()

            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("删除待办", systemImage: "trash")
            }
        }
    }

    private func checkboxRingButton(priorityColors: HandworkTheme.PriorityColors) -> some View {
        let ringColor: Color = (priority == .none)
            ? HandworkStyle.strokeStrong
            : priorityColors.dotColor
        let innerFill: Color = (priority == .none)
            ? Color.clear
            : priorityColors.dotColor.opacity(0.11)

        return Button {
            withAnimation(.spring(response: 0.16, dampingFraction: 0.5)) {
                checkScale = 0.80
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(100))
                withAnimation(.spring(response: 0.26, dampingFraction: 0.6)) {
                    checkScale = 1.0
                }
            }
            onToggleCompleted()
        } label: {
            ZStack {
                if isCompleted {
                    Circle()
                        .fill(HandworkStyle.accent)
                        .frame(width: 22, height: 22)
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(HandworkStyle.onAccent)
                } else {
                    Circle()
                        .fill(innerFill)
                        .frame(width: 22, height: 22)
                        .overlay {
                            Circle()
                                .strokeBorder(ringColor, lineWidth: priority == .none ? 1.5 : 1.9)
                        }
                }
            }
            .scaleEffect(checkScale)
            .frame(width: 28, height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isCompleted ? "取消完成 \(todo.title)" : "完成待办 \(todo.title)")
    }

    private var metadataChipsFlow: some View {
        let currentMillis = Int64(referenceDate.timeIntervalSince1970 * 1000)
        let hairline = HandworkStyle.hairline(scale)

        return TodoBadgeFlowLayout(horizontalSpacing: 6, verticalSpacing: 5) {
            if let scheduledMillis = todo.scheduled {
                let formatted = TodoDateFormatterBox.smartRelativeSchedule(millis: scheduledMillis, now: referenceDate)
                let isOverdue = !isCompleted && scheduledMillis < currentMillis
                let isToday = !isCompleted && TodoDateFormatterBox.isSameDay(millis: scheduledMillis, as: referenceDate)

                HStack(spacing: 3.5) {
                    Image(systemName: isOverdue ? "exclamationmark.circle.fill" : "calendar")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(verbatim: isOverdue ? "逾期 · \(formatted)" : formatted)
                        .font(.system(size: 11.5, weight: (isOverdue || isToday) ? .semibold : .medium))
                }
                .foregroundStyle(
                    isOverdue
                        ? HandworkStyle.danger
                        : (isToday ? HandworkStyle.warning : HandworkStyle.textTertiary)
                )
            }

            ForEach(linkedNotes) { note in
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onJumpToNote(note)
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(verbatim: note.title)
                            .lineLimit(1)
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(HandworkStyle.inkAccent)
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 3)
                    .background(HandworkStyle.softAccent, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("打开关联笔记 \(note.title)")
                .overlay { let _ = hairline }
            }

            ForEach(Array(todo.tags.prefix(2)), id: \.self) { tag in
                Text("#\(tag)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(HandworkStyle.textTertiary)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2.5)
                    .background(HandworkStyle.softFill, in: Capsule())
            }
        }
    }
}

// ─── 四、1 秒极速录入弹窗（Quick Add Sheet）

/// 点击右下角 FAB 呼出的极速待办录入弹窗（自动聚焦标题、一键切优先级/今天/明天、回车即保存）。
private struct TodoQuickAddSheet: View {
    let initialPriority: TodoPriority
    let defaultToToday: Bool
    let onQuickSave: (String, TodoPriority, Int64?) -> Void
    let onOpenFullEditor: (String, TodoPriority, Int64?) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var scale

    @State private var title: String = ""
    @State private var priority: TodoPriority
    @State private var quickDay: QuickScheduleDay

    @FocusState private var isTitleFocused: Bool

    private enum QuickScheduleDay: Equatable {
        case none
        case today
        case tomorrow
    }

    init(
        initialPriority: TodoPriority,
        defaultToToday: Bool,
        onQuickSave: @escaping (String, TodoPriority, Int64?) -> Void,
        onOpenFullEditor: @escaping (String, TodoPriority, Int64?) -> Void
    ) {
        self.initialPriority = initialPriority
        self.defaultToToday = defaultToToday
        self.onQuickSave = onQuickSave
        self.onOpenFullEditor = onOpenFullEditor
        _priority = State(initialValue: initialPriority)
        _quickDay = State(initialValue: defaultToToday ? .today : .none)
    }

    private var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var resolvedScheduledMillis: Int64? {
        switch quickDay {
        case .none:
            return nil
        case .today:
            let target = TodoDateFormatterBox.suggestedTodayEvening(from: Date())
            return Int64(target.timeIntervalSince1970 * 1000)
        case .tomorrow:
            let target = TodoDateFormatterBox.tomorrowAt9(from: Date())
            return Int64(target.timeIntervalSince1970 * 1000)
        }
    }

    var body: some View {
        let pColors = HandworkTheme.priorityColors(for: priority)
        let inputShape = HandworkStyle.shape(16)

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Circle()
                    .strokeBorder(
                        priority == .none ? HandworkStyle.strokeStrong : pColors.dotColor,
                        lineWidth: 2
                    )
                    .frame(width: 20, height: 20)

                TextField("记一条新待办…", text: $title)
                    .font(.system(size: 16.5, weight: .medium))
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .focused($isTitleFocused)
                    .submitLabel(.done)
                    .onSubmit {
                        commitQuickAdd()
                    }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(HandworkStyle.pillTrack, in: inputShape)
            .padding(.top, 18)

            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        Button {
                            cyclePriority()
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(pColors.dotColor)
                                    .frame(width: 7, height: 7)
                                Text(priorityShortLabel(priority))
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            .foregroundStyle(priority == .none ? HandworkStyle.textSecondary : pColors.badgeInk)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(
                                priority == .none ? HandworkStyle.pillTrack : pColors.badgeFill,
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)

                        quickDayChip(title: "今天", icon: "sun.max", target: .today)
                        quickDayChip(title: "明天", icon: "sunrise", target: .tomorrow)

                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onOpenFullEditor(trimmedTitle, priority, resolvedScheduledMillis)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("更多详情")
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                            .foregroundStyle(HandworkStyle.textSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(HandworkStyle.pillTrack, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                Button {
                    commitQuickAdd()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(trimmedTitle.isEmpty ? HandworkStyle.textTertiary : HandworkStyle.onAccent)
                        .frame(width: 38, height: 38)
                        .background(
                            trimmedTitle.isEmpty ? HandworkStyle.pillTrack : HandworkStyle.accent,
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .disabled(trimmedTitle.isEmpty)
                .accessibilityLabel("保存待办")
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .background(HandworkStyle.surface.ignoresSafeArea())
        .presentationDetents([.height(225), .medium])
        .presentationDragIndicator(.visible)
        .onAppear {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(160))
                isTitleFocused = true
            }
        }
    }

    private func quickDayChip(title: String, icon: String, target: QuickScheduleDay) -> some View {
        let selected = (quickDay == target)

        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            quickDay = selected ? .none : target
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
            }
            .foregroundStyle(selected ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(selected ? HandworkStyle.softAccent : HandworkStyle.pillTrack, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func cyclePriority() {
        UISelectionFeedbackGenerator().selectionChanged()
        switch priority {
        case .none: priority = .high
        case .high: priority = .medium
        case .medium: priority = .low
        case .low: priority = .none
        }
    }

    private func priorityShortLabel(_ level: TodoPriority) -> String {
        switch level {
        case .high: "1档高优"
        case .medium: "2档中优"
        case .low: "3档低优"
        case .none: "优先级"
        }
    }

    private func commitQuickAdd() {
        guard !trimmedTitle.isEmpty else { return }
        onQuickSave(trimmedTitle, priority, resolvedScheduledMillis)
        dismiss()
    }
}

// ─── 五、原生详情编辑 Sheet（保留 4 档优先级、图形日历、关联笔记与排序/删除）

private struct TodoDetailEditorSheet: View {
    @Bindable var viewModel: PuarMobileViewModel
    @Bindable private var themeManager = HandworkThemeManager.shared
    let session: TodoEditorSession

    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var scale

    @State private var title: String
    @State private var notesBody: String
    @State private var selectedPriority: TodoPriority
    @State private var isCompleted: Bool
    @State private var hasSchedule: Bool
    @State private var scheduledDate: Date
    @State private var linkedNoteIDs: [String]

    @State private var noteSearchQuery: String = ""
    @State private var inlineNewNoteTitle: String = ""
    @State private var showDeleteConfirm: Bool = false

    @FocusState private var isTitleFocused: Bool

    init(viewModel: PuarMobileViewModel, session: TodoEditorSession) {
        self.viewModel = viewModel
        self.session = session

        if let existing = session.existingTodo {
            _title = State(initialValue: existing.title)
            _notesBody = State(initialValue: existing.body)
            _selectedPriority = State(initialValue: TodoPriority(rawValue: existing.priority) ?? .none)
            _isCompleted = State(initialValue: existing.completed != nil)
            if let millis = existing.scheduled {
                _hasSchedule = State(initialValue: true)
                _scheduledDate = State(initialValue: Date(timeIntervalSince1970: TimeInterval(millis) / 1000.0))
            } else {
                _hasSchedule = State(initialValue: false)
                _scheduledDate = State(initialValue: TodoDateFormatterBox.defaultPickerDate())
            }
            _linkedNoteIDs = State(initialValue: existing.noteIDs)
        } else {
            _title = State(initialValue: session.initialTitle)
            _notesBody = State(initialValue: "")
            _selectedPriority = State(initialValue: session.initialPriority)
            _isCompleted = State(initialValue: false)
            if let presetMillis = session.initialScheduledMillis {
                _hasSchedule = State(initialValue: true)
                _scheduledDate = State(initialValue: Date(timeIntervalSince1970: TimeInterval(presetMillis) / 1000.0))
            } else {
                _hasSchedule = State(initialValue: false)
                _scheduledDate = State(initialValue: TodoDateFormatterBox.defaultPickerDate())
            }
            _linkedNoteIDs = State(initialValue: [])
        }
    }

    private var isEditingExisting: Bool {
        session.existingTodo != nil
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isEditingExisting
    }

    private var availableNotes: [SyncDeskRecord] {
        let selectedSet = Set(linkedNoteIDs)
        let allNotes = viewModel.activeDeskRecords.filter { $0.kind == SyncDeskRecord.kindNote }
        let query = noteSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = allNotes.filter { note in
            guard !query.isEmpty else { return true }
            if note.title.lowercased().contains(query) { return true }
            if note.tags.contains(where: { $0.lowercased().contains(query) }) { return true }
            return note.body.lowercased().contains(query)
        }

        return filtered.sorted { lhs, rhs in
            let lhsLinked = selectedSet.contains(lhs.id)
            let rhsLinked = selectedSet.contains(rhs.id)
            if lhsLinked != rhsLinked { return lhsLinked }
            if lhs.pinned != rhs.pinned { return lhs.pinned }
            return lhs.updated > rhs.updated
        }
    }

    private var selectedNoteRecords: [SyncDeskRecord] {
        let dict = Dictionary(
            uniqueKeysWithValues: viewModel.activeDeskRecords
                .filter { $0.kind == SyncDeskRecord.kindNote }
                .map { ($0.id, $0) }
        )
        return linkedNoteIDs.compactMap { dict[$0] }
    }

    var body: some View {
        let _ = themeManager.accentRGB

        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    titleAndNotesCard

                    priorityGridCard

                    schedulePlannerCard

                    linkedMarkdownNotesCard

                    if let existing = session.existingTodo {
                        orderAndDeleteCard(existing)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(HandworkStyle.canvas.ignoresSafeArea())
            .navigationTitle(isEditingExisting ? "待办详情" : "新建待办")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(HandworkStyle.textSecondary)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { commitSave() }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(canSave ? HandworkStyle.inkAccent : HandworkStyle.textTertiary)
                        .disabled(!canSave)
                }
            }
            .confirmationDialog(
                "确认删除这条待办事项？",
                isPresented: $showDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("删除并同步至 Mac", role: .destructive) {
                    if let existing = session.existingTodo {
                        viewModel.softDeleteDeskRecord(id: existing.id)
                    }
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后将生成跨端同步软删除记录，关联的 Markdown 笔记不会被删除。")
            }
            .onAppear {
                if !isEditingExisting && title.isEmpty {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(220))
                        isTitleFocused = true
                    }
                }
            }
        }
    }

    private var titleAndNotesCard: some View {
        let hairline = HandworkStyle.hairline(scale)

        return HandworkCard(padding: 15) {
            VStack(alignment: .leading, spacing: 11) {
                if isEditingExisting {
                    HStack {
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                isCompleted.toggle()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: isCompleted ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 13, weight: .semibold))
                                Text(isCompleted ? "已完成" : "进行中")
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            .foregroundStyle(isCompleted ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                isCompleted ? HandworkStyle.softAccent : HandworkStyle.softFill,
                                in: Capsule()
                            )
                            .overlay {
                                Capsule()
                                    .strokeBorder(
                                        isCompleted ? HandworkStyle.accent.opacity(0.30) : HandworkStyle.stroke,
                                        lineWidth: hairline
                                    )
                            }
                        }
                        .buttonStyle(.plain)

                        Spacer()
                    }
                }

                TextField("准备推进哪件事？", text: $title, axis: .vertical)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .lineLimit(1...4)
                    .focused($isTitleFocused)

                HandworkDivider()

                TextField(
                    "添加备注或步骤说明…",
                    text: $notesBody,
                    axis: .vertical
                )
                .font(.system(size: 14.5))
                .foregroundStyle(HandworkStyle.textPrimary)
                .lineLimit(4...10)
                .frame(minHeight: 76, alignment: .topLeading)
            }
        }
    }

    private var priorityGridCard: some View {
        let columns = [
            GridItem(.flexible(), spacing: 9),
            GridItem(.flexible(), spacing: 9)
        ]

        return HandworkCard(padding: 15) {
            VStack(alignment: .leading, spacing: 11) {
                Text("优先级")
                    .font(HandworkStyle.cardTitle)
                    .foregroundStyle(HandworkStyle.textPrimary)

                LazyVGrid(columns: columns, spacing: 9) {
                    priorityTile(level: .high, title: "1档 · 高优")
                    priorityTile(level: .medium, title: "2档 · 中优")
                    priorityTile(level: .low, title: "3档 · 低优")
                    priorityTile(level: .none, title: "普通待办")
                }
            }
        }
    }

    private func priorityTile(level: TodoPriority, title: String) -> some View {
        let isSelected = (selectedPriority == level)
        let pColors = HandworkTheme.priorityColors(for: level)
        let hairline = HandworkStyle.hairline(scale)
        let shape = HandworkStyle.shape(11)

        return Button {
            guard selectedPriority != level else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                selectedPriority = level
            }
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(level == .none && isSelected ? HandworkStyle.accent : pColors.dotColor)
                    .frame(width: 9, height: 9)

                Text(title)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(
                        isSelected
                            ? (level == .none ? HandworkStyle.inkAccent : pColors.badgeInk)
                            : HandworkStyle.textPrimary
                    )
                    .lineLimit(1)

                Spacer(minLength: 2)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(level == .none ? HandworkStyle.accent : pColors.dotColor)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected
                    ? (level == .none ? HandworkStyle.softAccent : pColors.badgeFill)
                    : HandworkStyle.canvas,
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    isSelected
                        ? (level == .none ? HandworkStyle.accent : pColors.dotColor)
                        : HandworkStyle.stroke,
                    lineWidth: isSelected ? 1.4 : hairline
                )
            }
        }
        .buttonStyle(.plain)
    }

    private var schedulePlannerCard: some View {
        let hairline = HandworkStyle.hairline(scale)
        let currentMillis = Int64(Date().timeIntervalSince1970 * 1000)
        let selectedMillis = Int64(scheduledDate.timeIntervalSince1970 * 1000)
        let isPast = hasSchedule && !isCompleted && selectedMillis < currentMillis

        return HandworkCard(padding: 15) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("计划时间")
                            .font(HandworkStyle.cardTitle)
                            .foregroundStyle(HandworkStyle.textPrimary)

                        Text(
                            hasSchedule
                                ? TodoDateFormatterBox.smartRelativeSchedule(millis: selectedMillis, now: Date())
                                : "未设置提醒时间"
                        )
                        .font(.system(size: 12.5, weight: hasSchedule ? .semibold : .regular))
                        .foregroundStyle(
                            hasSchedule
                                ? (isPast ? HandworkStyle.dangerInk : HandworkStyle.inkAccent)
                                : HandworkStyle.textSecondary
                        )
                    }

                    Spacer()

                    Toggle(
                        "开启计划时间",
                        isOn: $hasSchedule.animation(.spring(response: 0.28, dampingFraction: 0.85))
                    )
                    .labelsHidden()
                    .tint(HandworkStyle.accent)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        quickScheduleChip("1 小时后") {
                            applyQuickSchedule(TodoDateFormatterBox.oneHourLater(from: Date()))
                        }
                        quickScheduleChip("今天 18:00") {
                            applyQuickSchedule(TodoDateFormatterBox.todayAt18(from: Date()))
                        }
                        quickScheduleChip("明天 09:00") {
                            applyQuickSchedule(TodoDateFormatterBox.tomorrowAt9(from: Date()))
                        }
                        quickScheduleChip("下周一 09:00") {
                            applyQuickSchedule(TodoDateFormatterBox.nextMondayAt9(from: Date()))
                        }
                        if hasSchedule {
                            Button("清除") {
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                                    hasSchedule = false
                                }
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(HandworkStyle.dangerInk)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(HandworkStyle.dangerSoft, in: Capsule())
                        }
                    }
                }

                if hasSchedule {
                    HandworkDivider()

                    DatePicker(
                        "计划日期与时间",
                        selection: $scheduledDate,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .datePickerStyle(.graphical)
                    .tint(HandworkStyle.accent)
                    .environment(\.locale, Locale(identifier: "zh_CN"))
                    .padding(8)
                    .background(HandworkStyle.canvas, in: HandworkStyle.shape(11))
                    .overlay {
                        HandworkStyle.shape(11)
                            .strokeBorder(HandworkStyle.stroke, lineWidth: hairline)
                    }
                }
            }
        }
    }

    private func quickScheduleChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            action()
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(HandworkStyle.textPrimary)
                .padding(.horizontal, 10.5)
                .padding(.vertical, 6)
                .background(HandworkStyle.canvas, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(scale))
                }
        }
        .buttonStyle(.plain)
    }

    private func applyQuickSchedule(_ targetDate: Date) {
        withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
            scheduledDate = targetDate
            hasSchedule = true
        }
    }

    private var linkedMarkdownNotesCard: some View {
        let hairline = HandworkStyle.hairline(scale)
        let notesList = availableNotes
        let trimmedNewNote = inlineNewNoteTitle.trimmingCharacters(in: .whitespacesAndNewlines)

        return HandworkCard(padding: 15) {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text("关联 Markdown 笔记")
                        .font(HandworkStyle.cardTitle)
                        .foregroundStyle(HandworkStyle.textPrimary)

                    Spacer()

                    if !selectedNoteRecords.isEmpty {
                        HandworkBadge(text: "已选 \(selectedNoteRecords.count)", tone: .accent)
                    }
                }

                if !selectedNoteRecords.isEmpty {
                    TodoBadgeFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                        ForEach(selectedNoteRecords) { note in
                            HStack(spacing: 4) {
                                Button {
                                    dismiss()
                                    viewModel.jumpToNoteId = note.id
                                    viewModel.selectedMainTab = 2
                                } label: {
                                    HStack(spacing: 3.5) {
                                        Image(systemName: "doc.text")
                                            .font(.system(size: 10, weight: .semibold))
                                        Text(verbatim: note.title)
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)

                                Button {
                                    toggleNoteLink(note.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 11))
                                        .opacity(0.75)
                                }
                                .buttonStyle(.plain)
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(HandworkStyle.inkAccent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(HandworkStyle.softAccent, in: Capsule())
                            .overlay {
                                Capsule()
                                    .strokeBorder(HandworkStyle.accent.opacity(0.28), lineWidth: hairline)
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    HandworkSoftField(
                        placeholder: "输入标题一键新建关联笔记…",
                        text: $inlineNewNoteTitle,
                        icon: "doc.badge.plus",
                        submitLabel: .done,
                        surfaceFill: HandworkStyle.canvas
                    ) {
                        createAndSelectInlineNote()
                    }

                    Button("新建") {
                        createAndSelectInlineNote()
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle(compact: true))
                    .disabled(trimmedNewNote.isEmpty)
                }

                HandworkSearchField(
                    placeholder: "搜索已有笔记…",
                    text: $noteSearchQuery,
                    surfaceFill: HandworkStyle.canvas
                )

                if !notesList.isEmpty {
                    VStack(spacing: 7) {
                        ForEach(notesList.prefix(12)) { note in
                            noteSelectionRow(note)
                        }
                    }
                }
            }
        }
    }

    private func noteSelectionRow(_ note: SyncDeskRecord) -> some View {
        let isLinked = linkedNoteIDs.contains(note.id)
        let hairline = HandworkStyle.hairline(scale)
        let shape = HandworkStyle.shape(10)

        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            toggleNoteLink(note.id)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isLinked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(isLinked ? HandworkStyle.accent : HandworkStyle.strokeStrong)

                Text(verbatim: note.title)
                    .font(.system(size: 13.5, weight: isLinked ? .semibold : .medium))
                    .foregroundStyle(isLinked ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 4)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(isLinked ? HandworkStyle.softAccent : HandworkStyle.canvas, in: shape)
            .overlay {
                shape.strokeBorder(
                    isLinked ? HandworkStyle.accent.opacity(0.35) : HandworkStyle.stroke,
                    lineWidth: isLinked ? 1.15 : hairline
                )
            }
        }
        .buttonStyle(.plain)
    }

    private func orderAndDeleteCard(_ existing: SyncDeskRecord) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    viewModel.adjustTodoOrder(existing, delta: -1.0)
                    viewModel.showToast("已上移排序")
                } label: {
                    Label("上移排序", systemImage: "arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(HandworkSecondaryButtonStyle())

                Button {
                    viewModel.adjustTodoOrder(existing, delta: 1.0)
                    viewModel.showToast("已下移排序")
                } label: {
                    Label("下移排序", systemImage: "arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(HandworkSecondaryButtonStyle())
            }

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showDeleteConfirm = true
            } label: {
                Label("删除此待办事项", systemImage: "trash")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(HandworkDestructiveButtonStyle())
        }
    }

    private func toggleNoteLink(_ noteId: String) {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
            if let index = linkedNoteIDs.firstIndex(of: noteId) {
                linkedNoteIDs.remove(at: index)
            } else {
                linkedNoteIDs.append(noteId)
            }
        }
    }

    private func createAndSelectInlineNote() {
        let cleaned = inlineNewNoteTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        let created = viewModel.createStandaloneNote(title: cleaned, body: "", tags: ["待办关联"])
        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
            if !linkedNoteIDs.contains(created.id) {
                linkedNoteIDs.insert(created.id, at: 0)
            }
            inlineNewNoteTitle = ""
        }
        viewModel.showToast("已新建并关联「\(created.title)」")
    }

    private func commitSave() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedBody = notesBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ""
            : notesBody.trimmingCharacters(in: .newlines)
        let resolvedScheduled: Int64? = hasSchedule
            ? Int64(scheduledDate.timeIntervalSince1970 * 1000)
            : nil

        var uniqueNoteIDs: [String] = []
        for id in linkedNoteIDs where !uniqueNoteIDs.contains(id) {
            uniqueNoteIDs.append(id)
        }

        if var existing = session.existingTodo {
            existing.title = cleanedTitle.isEmpty ? "新待办事项" : cleanedTitle
            existing.body = cleanedBody
            existing.priority = selectedPriority.rawValue
            existing.scheduled = resolvedScheduled
            existing.noteIDs = uniqueNoteIDs
            existing.completed = isCompleted ? (existing.completed ?? now) : nil
            existing.updated = now
            viewModel.saveDeskRecord(existing)
            viewModel.showToast("已保存待办修改")
        } else {
            let finalTitle = cleanedTitle.isEmpty ? "新待办事项" : cleanedTitle
            let record = SyncDeskRecord(
                kind: SyncDeskRecord.kindTodo,
                title: finalTitle,
                body: cleanedBody,
                created: now,
                updated: now,
                completed: nil,
                scheduled: resolvedScheduled,
                noteIDs: uniqueNoteIDs,
                priority: selectedPriority.rawValue
            )
            viewModel.saveDeskRecord(record)
            viewModel.showToast("已创建待办「\(finalTitle)」")
        }

        dismiss()
    }
}

// ─── 六、自适应流式布局器与智能中文日期工具

private struct TodoBadgeFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = computeRows(maxWidth: maxWidth, subviews: subviews)
        guard !rows.isEmpty else { return .zero }

        var totalHeight: CGFloat = 0
        var widestRow: CGFloat = 0
        for (idx, row) in rows.enumerated() {
            widestRow = max(widestRow, row.width)
            totalHeight += row.height
            if idx < rows.count - 1 {
                totalHeight += verticalSpacing
            }
        }
        return CGSize(width: proposal.width ?? widestRow, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = computeRows(maxWidth: bounds.width, subviews: subviews)
        var cursorY = bounds.minY
        for row in rows {
            var cursorX = bounds.minX
            for item in row.items {
                let yOffset = cursorY + (row.height - item.size.height) * 0.5
                item.subview.place(
                    at: CGPoint(x: cursorX, y: yOffset),
                    proposal: ProposedViewSize(width: item.size.width, height: item.size.height)
                )
                cursorX += item.size.width + horizontalSpacing
            }
            cursorY += row.height + verticalSpacing
        }
    }

    private struct PlacedItem {
        let subview: LayoutSubview
        let size: CGSize
    }

    private struct RowLine {
        var items: [PlacedItem] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func computeRows(maxWidth: CGFloat, subviews: Subviews) -> [RowLine] {
        var rows: [RowLine] = []
        var current = RowLine()
        for subview in subviews {
            let natural = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            let clampedSize = CGSize(width: min(natural.width, maxWidth), height: natural.height)
            let requiredWidth = current.items.isEmpty ? clampedSize.width : (current.width + horizontalSpacing + clampedSize.width)
            if !current.items.isEmpty && requiredWidth > maxWidth {
                rows.append(current)
                current = RowLine(items: [PlacedItem(subview: subview, size: clampedSize)], width: clampedSize.width, height: clampedSize.height)
            } else {
                current.items.append(PlacedItem(subview: subview, size: clampedSize))
                current.width = requiredWidth
                current.height = max(current.height, clampedSize.height)
            }
        }
        if !current.items.isEmpty { rows.append(current) }
        return rows
    }
}

@MainActor
private enum TodoDateFormatterBox {
    private static let zhLocale = Locale(identifier: "zh_CN")

    private static let timeOnlyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = zhLocale
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let monthDayTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = zhLocale
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    private static let fullYearDateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = zhLocale
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter
    }()

    static func isSameDay(millis: Int64, as referenceDate: Date) -> Bool {
        let target = Date(timeIntervalSince1970: TimeInterval(millis) / 1000.0)
        return Calendar.current.isDate(target, inSameDayAs: referenceDate)
    }

    static func smartRelativeSchedule(millis: Int64, now: Date) -> String {
        let target = Date(timeIntervalSince1970: TimeInterval(millis) / 1000.0)
        let calendar = Calendar.current
        let timePart = timeOnlyFormatter.string(from: target)

        let todayStart = calendar.startOfDay(for: now)
        let targetStart = calendar.startOfDay(for: target)
        let dayDiff = calendar.dateComponents([.day], from: todayStart, to: targetStart).day ?? 99

        switch dayDiff {
        case 0: return "今天 \(timePart)"
        case 1: return "明天 \(timePart)"
        case -1: return "昨天 \(timePart)"
        default:
            let nowYear = calendar.component(.year, from: now)
            let targetYear = calendar.component(.year, from: target)
            return nowYear == targetYear
                ? monthDayTimeFormatter.string(from: target)
                : fullYearDateTimeFormatter.string(from: target)
        }
    }

    static func defaultPickerDate(from now: Date = Date()) -> Date {
        let calendar = Calendar.current
        let oneHour = now.addingTimeInterval(3600)
        let comps = calendar.dateComponents([.year, .month, .day, .hour], from: oneHour)
        return calendar.date(from: comps) ?? oneHour
    }

    static func oneHourLater(from now: Date) -> Date {
        let calendar = Calendar.current
        let raw = now.addingTimeInterval(3600)
        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: raw)
        return calendar.date(from: comps) ?? raw
    }

    static func todayAt18(from now: Date) -> Date {
        Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: now) ?? now.addingTimeInterval(3600)
    }

    static func suggestedTodayEvening(from now: Date) -> Date {
        let evening = todayAt18(from: now)
        return evening > now ? evening : oneHourLater(from: now)
    }

    static func tomorrowAt9(from now: Date) -> Date {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    static func nextMondayAt9(from now: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let endOfToday = calendar.date(bySettingHour: 23, minute: 59, second: 59, of: now) ?? now
        let match = DateComponents(hour: 9, minute: 0, second: 0, weekday: 2)
        return calendar.nextDate(after: endOfToday, matching: match, matchingPolicy: .nextTime) ?? tomorrowAt9(from: now)
    }
}
