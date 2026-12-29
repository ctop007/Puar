import PuarShared
import SwiftUI
import UIKit

// ─── 一、待办筛选与编辑会话模型

/// 第一层主分段范围：待办（未完成）、今日（今日到期或已逾期）、已完成。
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

    var symbol: String {
        switch self {
        case .pending: "circle"
        case .today: "sun.max"
        case .completed: "checkmark.circle"
        }
    }
}

/// 第二层横向胶囊细粒度筛选器。
private enum TodoSecondaryFilter: Hashable, Sendable {
    case all
    case priority(TodoPriority)
    case overdue
}

/// 待办定制编辑抽屉启动会话（区分新建与编辑态）。
private struct TodoEditorSession: Identifiable, Equatable, Sendable {
    let id: UUID
    let existingTodo: SyncDeskRecord?
    let initialPriority: TodoPriority
    let initialScheduledMillis: Int64?

    init(
        id: UUID = UUID(),
        existingTodo: SyncDeskRecord? = nil,
        initialPriority: TodoPriority = .none,
        initialScheduledMillis: Int64? = nil
    ) {
        self.id = id
        self.existingTodo = existingTodo
        self.initialPriority = initialPriority
        self.initialScheduledMillis = initialScheduledMillis
    }
}

// ─── 二、待办旗舰任务工作台主视图

/// Puar iOS 待办旗舰工作台：今日聚焦环形仪表舱 + 1秒速记栏 + 双层精准过滤 + 高质感卡片与定制编辑抽屉。
struct TodoTabView: View {
    @Bindable var viewModel: PuarMobileViewModel
    @Bindable private var themeManager = HandworkThemeManager.shared

    @State private var primaryScope: TodoPrimaryScope = .pending
    @State private var secondaryFilter: TodoSecondaryFilter = .all

    @State private var quickTodoTitle: String = ""
    @State private var quickTodoPriority: TodoPriority = .none
    @FocusState private var isQuickAddFocused: Bool

    @State private var editorSession: TodoEditorSession?
    @State private var isSyncSpinning: Bool = false
    @State private var referenceDate: Date = Date()

    @Environment(\.displayScale) private var scale

    // ─── 核心派生数据集与实时统计指标

    private var nowMillis: Int64 {
        Int64(referenceDate.timeIntervalSince1970 * 1000)
    }

    private var tomorrowStartMillis: Int64 {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: referenceDate)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? referenceDate
        return Int64(tomorrowStart.timeIntervalSince1970 * 1000)
    }

    /// 本地未删除的所有待办事项（遵循桌面端一致的多维排序规则）。
    private var allTodos: [SyncDeskRecord] {
        viewModel.activeDeskRecords
            .filter { $0.kind == SyncDeskRecord.kindTodo }
            .sorted(by: SyncDeskRecord.compareTodos)
    }

    /// 本地未删除的所有 Markdown 笔记索引表（供待办卡片快速解析关联笔记胶囊）。
    private var notesById: [String: SyncDeskRecord] {
        var map: [String: SyncDeskRecord] = [:]
        for record in viewModel.activeDeskRecords where record.kind == SyncDeskRecord.kindNote {
            map[record.id] = record
        }
        return map
    }

    /// 未完成待办列表。
    private var pendingTodos: [SyncDeskRecord] {
        allTodos.filter { $0.completed == nil }
    }

    /// 已完成待办列表（按完成时间或更新时间倒序呈现最近归档）。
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

    /// 计划时间在今天内或已逾期的未完成待办。
    private var todayOrOverdueTodos: [SyncDeskRecord] {
        let cutoff = tomorrowStartMillis
        return pendingTodos.filter { todo in
            guard let scheduled = todo.scheduled else { return false }
            return scheduled < cutoff
        }
    }

    /// 所有已逾期的未完成待办。
    private var overdueTodos: [SyncDeskRecord] {
        let current = nowMillis
        return pendingTodos.filter { todo in
            guard let scheduled = todo.scheduled else { return false }
            return scheduled < current
        }
    }

    /// 未完成的 1 档高优先级待办数量。
    private var highPriorityPendingCount: Int {
        pendingTodos.filter { (TodoPriority(rawValue: $0.priority) ?? .none) == .high }.count
    }

    /// 总体完成率（0.0 ~ 1.0）。
    private var completionProgress: Double {
        let total = allTodos.count
        guard total > 0 else { return 0.0 }
        return min(1.0, max(0.0, Double(completedTodos.count) / Double(total)))
    }

    /// 总体完成百分比整数。
    private var completionPercent: Int {
        Int((completionProgress * 100.0).rounded())
    }

    /// 第一层分段选定后的基准列表。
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

    /// 当前主分段内的已逾期数量。
    private var scopedOverdueCount: Int {
        let current = nowMillis
        return primaryScopedTodos.filter { todo in
            todo.completed == nil && (todo.scheduled ?? Int64.max) < current
        }.count
    }

    /// 叠加第二层胶囊过滤后的最终待办列表。
    private var filteredTodos: [SyncDeskRecord] {
        let current = nowMillis
        return primaryScopedTodos.filter { todo in
            switch secondaryFilter {
            case .all:
                return true
            case let .priority(target):
                return (TodoPriority(rawValue: todo.priority) ?? .none) == target
            case .overdue:
                return todo.completed == nil && (todo.scheduled ?? Int64.max) < current
            }
        }
    }

    // ─── 主体视图布局

    var body: some View {
        // 订阅动态主题色变更以实时刷新环形图表与松绿关联胶囊
        let _ = themeManager.accentRGB

        ZStack(alignment: .bottomTrailing) {
            ScrollView {
                VStack(spacing: 14) {
                    focusDashboardCard

                    dualLayerFilterBar

                    todoListSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 96)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable {
                referenceDate = Date()
                await viewModel.syncNotesNow(silent: false)
            }

            floatingCreateButton
                .padding(.trailing, 18)
                .padding(.bottom, 18)
        }
        .background(HandworkStyle.canvas.ignoresSafeArea())
        .sheet(item: $editorSession) { session in
            TodoDetailEditorSheet(
                viewModel: viewModel,
                session: session
            )
        }
        .onChange(of: viewModel.isSyncingNotes, initial: true) { _, syncing in
            isSyncSpinning = syncing
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                referenceDate = Date()
            }
        }
    }

    // ─── ① 今日聚焦环形进度仪表卡 + 1秒速记栏

    private var focusDashboardCard: some View {
        let hairline = HandworkStyle.hairline(scale)
        let overdueCount = overdueTodos.count
        let quickColors = HandworkTheme.priorityColors(for: quickTodoPriority)
        let trimmedQuickTitle = quickTodoTitle.trimmingCharacters(in: .whitespacesAndNewlines)

        return HandworkCard(padding: 15, elevated: true) {
            VStack(alignment: .leading, spacing: 14) {
                // 顶部标题与双向同步胶囊按钮
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 6) {
                            Text("今日聚焦")
                                .font(HandworkStyle.sectionTitle)
                                .foregroundStyle(HandworkStyle.textPrimary)

                            if overdueCount > 0 {
                                HandworkBadge(
                                    text: "\(overdueCount) 项逾期",
                                    icon: "exclamationmark.triangle.fill",
                                    tone: .danger
                                )
                            }
                        }

                        Text(TodoDateFormatterBox.todayHeaderSubtitle(from: referenceDate))
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textSecondary)
                    }

                    Spacer(minLength: 8)

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        referenceDate = Date()
                        Task {
                            await viewModel.syncNotesNow(silent: false)
                        }
                    } label: {
                        HStack(spacing: 5.5) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 11.5, weight: .semibold))
                                .rotationEffect(.degrees(isSyncSpinning ? 360 : 0))
                                .animation(
                                    isSyncSpinning
                                        ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                                        : .easeOut(duration: 0.2),
                                    value: isSyncSpinning
                                )

                            Text(viewModel.isSyncingNotes ? "同步中" : "双向同步")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(HandworkStyle.inkAccent)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6.5)
                        .background(HandworkStyle.softAccent, in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(HandworkStyle.accent.opacity(0.30), lineWidth: hairline)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isSyncingNotes)
                    .accessibilityLabel("与电脑双向同步待办与笔记")
                }

                // 中部仪表区：左侧 72x72pt 环形进度图 + 右侧三宫格统计胶囊块
                HStack(alignment: .center, spacing: 14) {
                    ZStack {
                        Circle()
                            .stroke(HandworkStyle.softFill, lineWidth: 7)

                        Circle()
                            .trim(from: 0, to: completionProgress)
                            .stroke(
                                HandworkStyle.accent,
                                style: StrokeStyle(lineWidth: 7, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .animation(.spring(response: 0.45, dampingFraction: 0.84), value: completionProgress)

                        VStack(spacing: 1) {
                            Text("\(completionPercent)%")
                                .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(HandworkStyle.textPrimary)
                                .contentTransition(.numericText())

                            Text("\(completedTodos.count)/\(allTodos.count)")
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundStyle(HandworkStyle.textTertiary)
                        }
                    }
                    .frame(width: 72, height: 72)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("待办总体完成度 \(completionPercent)%，已完成 \(completedTodos.count) 项，共 \(allTodos.count) 项")

                    // 右侧三宫格核心统计指标胶囊块
                    HStack(spacing: 8) {
                        dashboardMetricCapsule(
                            title: "进行中",
                            value: pendingTodos.count,
                            dotColor: HandworkStyle.accent,
                            badgeText: nil,
                            isDangerAlert: false
                        ) {
                            primaryScope = .pending
                            secondaryFilter = .all
                        }

                        dashboardMetricCapsule(
                            title: overdueCount > 0 ? "今日/逾期" : "今日到期",
                            value: todayOrOverdueTodos.count,
                            dotColor: overdueCount > 0 ? HandworkStyle.danger : HandworkStyle.warning,
                            badgeText: overdueCount > 0 ? "逾期 \(overdueCount)" : nil,
                            isDangerAlert: overdueCount > 0
                        ) {
                            if overdueCount > 0 {
                                primaryScope = .pending
                                secondaryFilter = .overdue
                            } else {
                                primaryScope = .today
                                secondaryFilter = .all
                            }
                        }

                        dashboardMetricCapsule(
                            title: "1档高优",
                            value: highPriorityPendingCount,
                            dotColor: HandworkTheme.priorityColors(for: .high).dotColor,
                            badgeText: nil,
                            isDangerAlert: false
                        ) {
                            primaryScope = .pending
                            secondaryFilter = .priority(.high)
                        }
                    }
                }

                HandworkDivider()

                // 底部内置 1 秒速记栏（对齐桌面端快速新建待办体验）
                HStack(spacing: 8) {
                    // 左侧点击循环切换、长按菜单直选的预设优先级色点徽章
                    Button {
                        cycleQuickTodoPriority()
                    } label: {
                        HStack(spacing: 4.5) {
                            Circle()
                                .fill(quickColors.dotColor)
                                .frame(width: 7, height: 7)

                            Text(quickPriorityShortText(quickTodoPriority))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(quickColors.badgeInk)

                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(quickColors.badgeInk.opacity(0.75))
                        }
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 5.5)
                        .background(quickColors.badgeFill, in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(quickColors.borderColor, lineWidth: hairline)
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        ForEach([TodoPriority.high, .medium, .low, .none]) { level in
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                quickTodoPriority = level
                            } label: {
                                Label(
                                    level.title,
                                    systemImage: quickTodoPriority == level ? "checkmark.circle.fill" : "circle.fill"
                                )
                            }
                        }
                    }
                    .accessibilityLabel("速记优先级：\(quickTodoPriority.title)，轻点切换档位")

                    // 中间无框待办标题输入框
                    TextField("1 秒速记待办，回车自动同步至 Mac…", text: $quickTodoTitle)
                        .font(.system(size: 14))
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .focused($isQuickAddFocused)
                        .submitLabel(.send)
                        .onSubmit {
                            submitQuickTodo()
                        }

                    if !quickTodoTitle.isEmpty {
                        Button {
                            quickTodoTitle = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(HandworkStyle.textTertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清空速记内容")
                    }

                    // 右侧 1 秒发送加号按钮
                    Button {
                        submitQuickTodo()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(trimmedQuickTitle.isEmpty ? HandworkStyle.textTertiary : HandworkStyle.onAccent)
                            .frame(width: 29, height: 29)
                            .background(
                                trimmedQuickTitle.isEmpty ? HandworkStyle.softFill : HandworkStyle.accent,
                                in: HandworkStyle.shape(8.5)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(trimmedQuickTitle.isEmpty)
                    .accessibilityLabel("立即添加待办")
                }
                .padding(.leading, 7)
                .padding(.trailing, 6.5)
                .padding(.vertical, 5.5)
                .background(HandworkStyle.canvas, in: HandworkStyle.shape(HandworkStyle.Radius.field))
                .overlay {
                    HandworkStyle.shape(HandworkStyle.Radius.field)
                        .strokeBorder(
                            isQuickAddFocused ? HandworkStyle.accent.opacity(0.85) : HandworkStyle.stroke,
                            lineWidth: isQuickAddFocused ? 1.25 : hairline
                        )
                        .allowsHitTesting(false)
                }
                .animation(.easeOut(duration: 0.16), value: isQuickAddFocused)
            }
        }
    }

    /// 仪表盘右侧三宫格单块统计胶囊。
    private func dashboardMetricCapsule(
        title: String,
        value: Int,
        dotColor: Color,
        badgeText: String?,
        isDangerAlert: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let hairline = HandworkStyle.hairline(scale)
        let shape = HandworkStyle.shape(11)
        let fill = isDangerAlert ? HandworkStyle.dangerSoft : HandworkStyle.canvas
        let stroke = isDangerAlert ? HandworkStyle.danger.opacity(0.34) : HandworkStyle.stroke

        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                action()
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)

                    Spacer(minLength: 0)

                    if let badgeText {
                        Text(badgeText)
                            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(HandworkStyle.danger, in: Capsule())
                            .lineLimit(1)
                    }
                }

                Text(String(value))
                    .font(.system(size: 19, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(isDangerAlert ? HandworkStyle.dangerInk : HandworkStyle.textPrimary)
                    .contentTransition(.numericText())

                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isDangerAlert ? HandworkStyle.dangerInk.opacity(0.9) : HandworkStyle.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: shape)
            .overlay {
                shape.strokeBorder(stroke, lineWidth: hairline)
            }
        }
        .buttonStyle(.plain)
    }

    // ─── ② 精准双层过滤栏

    private var dualLayerFilterBar: some View {
        let overdueInScope = scopedOverdueCount
        let isOverdueSelected = (secondaryFilter == .overdue)
        let shouldHighlightOverdue = isOverdueSelected || overdueInScope > 0

        return VStack(spacing: 10) {
            // 第一层：三段弹性切换
            HandworkSegmentedPicker(
                options: [
                    .init(
                        value: TodoPrimaryScope.pending,
                        title: TodoPrimaryScope.pending.title,
                        icon: TodoPrimaryScope.pending.symbol,
                        count: pendingTodos.count
                    ),
                    .init(
                        value: TodoPrimaryScope.today,
                        title: TodoPrimaryScope.today.title,
                        icon: TodoPrimaryScope.today.symbol,
                        count: todayOrOverdueTodos.count
                    ),
                    .init(
                        value: TodoPrimaryScope.completed,
                        title: TodoPrimaryScope.completed.title,
                        icon: TodoPrimaryScope.completed.symbol,
                        count: completedTodos.count
                    )
                ],
                selection: $primaryScope,
                title: "待办主视图切换"
            )

            // 第二层：横向滚动胶囊过滤器
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    HandworkFilterPill(
                        title: "全部",
                        isSelected: secondaryFilter == .all,
                        count: primaryScopedTodos.count,
                        activeTone: .accent
                    ) {
                        secondaryFilter = .all
                    }

                    HandworkFilterPill(
                        title: "1档 · 高优",
                        isSelected: secondaryFilter == .priority(.high),
                        dotColor: HandworkTheme.priorityColors(for: .high).dotColor,
                        count: priorityCountInScope(.high),
                        activeTone: .danger
                    ) {
                        toggleSecondaryFilter(.priority(.high))
                    }

                    HandworkFilterPill(
                        title: "2档 · 中优",
                        isSelected: secondaryFilter == .priority(.medium),
                        dotColor: HandworkTheme.priorityColors(for: .medium).dotColor,
                        count: priorityCountInScope(.medium),
                        activeTone: .warning
                    ) {
                        toggleSecondaryFilter(.priority(.medium))
                    }

                    HandworkFilterPill(
                        title: "3档 · 低优",
                        isSelected: secondaryFilter == .priority(.low),
                        dotColor: HandworkTheme.priorityColors(for: .low).dotColor,
                        count: priorityCountInScope(.low),
                        activeTone: .info
                    ) {
                        toggleSecondaryFilter(.priority(.low))
                    }

                    overdueFilterPill(
                        isSelected: isOverdueSelected,
                        hasOverdueItems: shouldHighlightOverdue && overdueInScope > 0,
                        count: overdueInScope
                    )
                }
                .padding(.horizontal, 1)
            }
        }
    }

    /// 已逾期专属过滤胶囊（仅在存在逾期项或处于选中态时呈现警示高亮）。
    private func overdueFilterPill(
        isSelected: Bool,
        hasOverdueItems: Bool,
        count: Int
    ) -> some View {
        let hairline = HandworkStyle.hairline(scale)
        let highlighted = isSelected || hasOverdueItems

        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            toggleSecondaryFilter(.overdue)
        } label: {
            HStack(spacing: 5.5) {
                Image(systemName: highlighted ? "exclamationmark.triangle.fill" : "clock")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(
                        isSelected
                            ? HandworkStyle.dangerInk
                            : (hasOverdueItems ? HandworkStyle.danger : HandworkStyle.textTertiary)
                    )

                Text("已逾期")
                    .font(.system(size: 12.5, weight: highlighted ? .semibold : .medium))
                    .foregroundStyle(
                        isSelected
                            ? HandworkStyle.dangerInk
                            : (hasOverdueItems ? HandworkStyle.dangerInk : HandworkStyle.textSecondary)
                    )

                if count > 0 || isSelected {
                    Text(String(count))
                        .font(HandworkStyle.micro)
                        .foregroundStyle(
                            highlighted ? HandworkStyle.dangerInk : HandworkStyle.textTertiary
                        )
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            isSelected
                                ? HandworkStyle.surface.opacity(0.8)
                                : (hasOverdueItems ? HandworkStyle.dangerSoft : HandworkStyle.softFill),
                            in: Capsule()
                        )
                }
            }
            .padding(.horizontal, 11.5)
            .padding(.vertical, 6.5)
            .background(
                isSelected
                    ? HandworkStyle.dangerSoft
                    : (hasOverdueItems ? HandworkStyle.dangerSoft.opacity(0.55) : HandworkStyle.surface),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(
                        isSelected
                            ? HandworkStyle.danger.opacity(0.45)
                            : (hasOverdueItems ? HandworkStyle.danger.opacity(0.28) : HandworkStyle.stroke),
                        lineWidth: hairline
                    )
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // ─── ③ 待办卡片列表、空状态与悬浮新建按钮

    @ViewBuilder
    private var todoListSection: some View {
        let items = filteredTodos

        if items.isEmpty {
            emptyStateCard
        } else {
            LazyVStack(spacing: 10) {
                ForEach(items) { todo in
                    let linkedNotes = todo.noteIDs.compactMap { notesById[$0] }
                    TodoItemCardView(
                        todo: todo,
                        linkedNotes: linkedNotes,
                        referenceDate: referenceDate,
                        onToggleCompleted: {
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                                viewModel.toggleTodoCompleted(todo)
                            }
                        },
                        onEdit: {
                            editorSession = TodoEditorSession(existingTodo: todo)
                        },
                        onSetPriority: { level in
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                viewModel.setTodoPriority(todo, priority: level)
                            }
                        },
                        onMoveOrder: { delta in
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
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
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                viewModel.softDeleteDeskRecord(id: todo.id)
                            }
                        }
                    )
                }
            }
        }
    }

    /// 桌面端同款温润双光环空状态卡片。
    private var emptyStateCard: some View {
        let config = resolveEmptyStateContent()

        return HandworkCard(padding: 18) {
            HandworkEmptyState(
                symbol: config.symbol,
                title: config.title,
                detail: config.detail,
                actionTitle: config.actionTitle,
                action: config.action
            )
        }
    }

    /// 右下角带主题色柔光阴影的悬浮新建按钮。
    private var floatingCreateButton: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            openCreateTodoDrawer()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .bold))
                Text("新建待办")
                    .font(.system(size: 13.5, weight: .semibold))
            }
            .foregroundStyle(HandworkStyle.onAccent)
            .padding(.horizontal, 16)
            .frame(height: 46)
            .background(
                LinearGradient(
                    colors: [HandworkStyle.accent, HandworkStyle.accentHover],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: Capsule()
            )
            .shadow(color: HandworkStyle.accent.opacity(0.32), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开完整待办新建抽屉")
    }

    // ─── 交互辅助方法

    private func priorityCountInScope(_ level: TodoPriority) -> Int {
        primaryScopedTodos.filter { (TodoPriority(rawValue: $0.priority) ?? .none) == level }.count
    }

    private func toggleSecondaryFilter(_ target: TodoSecondaryFilter) {
        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
            if secondaryFilter == target {
                secondaryFilter = .all
            } else {
                secondaryFilter = target
            }
        }
    }

    private func cycleQuickTodoPriority() {
        UISelectionFeedbackGenerator().selectionChanged()
        switch quickTodoPriority {
        case .none:
            quickTodoPriority = .high
        case .high:
            quickTodoPriority = .medium
        case .medium:
            quickTodoPriority = .low
        case .low:
            quickTodoPriority = .none
        }
    }

    private func quickPriorityShortText(_ priority: TodoPriority) -> String {
        switch priority {
        case .high: "1档"
        case .medium: "2档"
        case .low: "3档"
        case .none: "普通"
        }
    }

    private func submitQuickTodo() {
        let trimmed = quickTodoTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let defaultScheduled: Int64? = {
            guard primaryScope == .today else { return nil }
            let oneHourLater = Date().addingTimeInterval(3600)
            return Int64(oneHourLater.timeIntervalSince1970 * 1000)
        }()

        if viewModel.quickCreateTodo(
            title: trimmed,
            priority: quickTodoPriority,
            scheduledMillis: defaultScheduled
        ) != nil {
            quickTodoTitle = ""
            if primaryScope == .completed {
                primaryScope = .pending
            }
            if case let .priority(filterLevel) = secondaryFilter, filterLevel != quickTodoPriority {
                secondaryFilter = .all
            } else if secondaryFilter == .overdue {
                secondaryFilter = .all
            }
        }
    }

    private func openCreateTodoDrawer() {
        let inheritedPriority: TodoPriority = {
            if case let .priority(level) = secondaryFilter {
                return level
            }
            return quickTodoPriority
        }()

        let inheritedSchedule: Int64? = {
            guard primaryScope == .today else { return nil }
            let target = TodoDateFormatterBox.suggestedTodayEvening(from: Date())
            return Int64(target.timeIntervalSince1970 * 1000)
        }()

        editorSession = TodoEditorSession(
            existingTodo: nil,
            initialPriority: inheritedPriority,
            initialScheduledMillis: inheritedSchedule
        )
    }

    private func resolveEmptyStateContent() -> (
        symbol: String,
        title: String,
        detail: String,
        actionTitle: String?,
        action: (() -> Void)?
    ) {
        if secondaryFilter != .all {
            return (
                symbol: "line.3.horizontal.decrease.circle",
                title: "当前筛选条件下暂无待办",
                detail: "你可以清除下方标签筛选查看全部任务，或立即创建一条新待办。",
                actionTitle: "清除筛选条件",
                action: {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        secondaryFilter = .all
                    }
                }
            )
        }

        switch primaryScope {
        case .pending:
            return (
                symbol: "checklist.checked",
                title: "待办已全部清零",
                detail: "在上方速记栏 1 秒输入新想法，或点击新建按钮规划计划时间与关联 Markdown 笔记。",
                actionTitle: "新建待办事项",
                action: { openCreateTodoDrawer() }
            )
        case .today:
            return (
                symbol: "sun.max",
                title: "今日暂无到期或逾期待办",
                detail: "所有设置了今日截止或已逾期的任务都会自动汇聚于此，助你从容掌控节奏。",
                actionTitle: "规划今日待办",
                action: { openCreateTodoDrawer() }
            )
        case .completed:
            return (
                symbol: "checkmark.seal",
                title: "暂无已完成归档",
                detail: "轻点待办卡片左侧的圆环完成任务，跨端完成记录会实时同步至你的 Mac。",
                actionTitle: pendingTodos.isEmpty ? nil : "查看进行中待办",
                action: pendingTodos.isEmpty ? nil : {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        primaryScope = .pending
                    }
                }
            )
        }
    }
}

// ─── 三、高质感单张待办卡片视图

/// 单张待办事项卡片：左侧 24pt 弹性圆环 + 中间标题/纯净摘要/智能日期与关联笔记胶囊流 + 右侧原生操作菜单。
private struct TodoItemCardView: View {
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
        return MarkdownMediaParser.plainTextExcerpt(from: todo.body, maxLength: 90)
    }

    var body: some View {
        let pColors = HandworkTheme.priorityColors(for: priority)
        let cardFill = isCompleted ? HandworkStyle.surface.opacity(0.76) : pColors.rowTint
        let cardStroke = isCompleted ? HandworkStyle.stroke : pColors.borderColor

        HandworkCard(
            padding: 13.5,
            fill: cardFill,
            stroke: cardStroke
        ) {
            HStack(alignment: .top, spacing: 11.5) {
                // 左侧 24x24pt 圆润弹性复选圆环
                checkboxButton(priorityColors: pColors)

                // 中间内容区（点击打开定制编辑抽屉）
                VStack(alignment: .leading, spacing: 6.5) {
                    titleHeaderRow(priorityColors: pColors)

                    if !plainBodyExcerpt.isEmpty {
                        Text(verbatim: plainBodyExcerpt)
                            .font(HandworkStyle.bodyFont)
                            .foregroundStyle(
                                isCompleted
                                    ? HandworkStyle.textTertiary.opacity(0.82)
                                    : HandworkStyle.textSecondary
                            )
                            .lineLimit(2)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if todo.scheduled != nil || !linkedNotes.isEmpty {
                        bottomBadgesFlow
                            .padding(.top, 1.5)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onEdit()
                }

                // 右侧优雅原生操作菜单（绝不裸露上下排序箭头）
                trailingActionMenu
            }
        }
        .contextMenu {
            todoActionMenuItems
        }
    }

    /// 左侧 24x24pt 弹性复选圆环按钮。
    private func checkboxButton(priorityColors: HandworkTheme.PriorityColors) -> some View {
        let ringColor: Color = (priority == .none)
            ? HandworkStyle.strokeStrong
            : priorityColors.dotColor

        return Button {
            withAnimation(.spring(response: 0.18, dampingFraction: 0.45)) {
                checkScale = 0.80
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(110))
                withAnimation(.spring(response: 0.28, dampingFraction: 0.56)) {
                    checkScale = 1.0
                }
            }
            onToggleCompleted()
        } label: {
            ZStack {
                if isCompleted {
                    Circle()
                        .fill(HandworkStyle.accent)
                        .frame(width: 24, height: 24)

                    Image(systemName: "checkmark")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(HandworkStyle.onAccent)
                } else {
                    Circle()
                        .fill(
                            priority == .none
                                ? HandworkStyle.surface
                                : priorityColors.badgeFill.opacity(0.45)
                        )
                        .frame(width: 24, height: 24)
                        .overlay {
                            Circle()
                                .strokeBorder(ringColor, lineWidth: 1.85)
                        }
                }
            }
            .scaleEffect(checkScale)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isCompleted ? "标记为未完成：\(todo.title)" : "完成待办：\(todo.title)")
    }

    /// 顶部优先级胶囊与待办标题行。
    private func titleHeaderRow(priorityColors: HandworkTheme.PriorityColors) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6.5) {
            if priority != .none {
                Text(verbatim: priority.shortLabel)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(isCompleted ? HandworkStyle.textTertiary : priorityColors.badgeInk)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(
                        isCompleted ? HandworkStyle.softFill : priorityColors.badgeFill,
                        in: Capsule()
                    )
            }

            Text(verbatim: todo.title)
                .font(.system(size: 15, weight: isCompleted ? .regular : .semibold))
                .foregroundStyle(isCompleted ? HandworkStyle.textTertiary : HandworkStyle.textPrimary)
                .strikethrough(isCompleted, color: HandworkStyle.textTertiary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 底部智能相对日期徽章与关联 Markdown 笔记松绿直达胶囊流。
    private var bottomBadgesFlow: some View {
        let hairline = HandworkStyle.hairline(scale)
        let currentMillis = Int64(referenceDate.timeIntervalSince1970 * 1000)

        return TodoBadgeFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
            if let scheduledMillis = todo.scheduled {
                let formatted = TodoDateFormatterBox.smartRelativeSchedule(
                    millis: scheduledMillis,
                    now: referenceDate
                )
                let isOverdue = !isCompleted && scheduledMillis < currentMillis
                let isToday = !isCompleted && TodoDateFormatterBox.isSameDay(
                    millis: scheduledMillis,
                    as: referenceDate
                )

                if isOverdue {
                    HandworkBadge(
                        text: "已逾期 · \(formatted)",
                        icon: "exclamationmark.triangle.fill",
                        tone: .danger
                    )
                } else if isToday {
                    HandworkBadge(
                        text: formatted,
                        icon: "clock.fill",
                        tone: .warning
                    )
                } else {
                    HandworkBadge(
                        text: formatted,
                        icon: "calendar",
                        tone: .neutral
                    )
                }
            }

            ForEach(linkedNotes) { note in
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onJumpToNote(note)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.text.fill")
                            .font(.system(size: 9.5, weight: .semibold))

                        Text(verbatim: note.title)
                            .lineLimit(1)

                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .opacity(0.75)
                    }
                    .font(HandworkStyle.micro)
                    .foregroundStyle(HandworkStyle.inkAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(HandworkStyle.softAccent, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(HandworkStyle.accent.opacity(0.28), lineWidth: hairline)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("直达关联笔记：\(note.title)")
            }
        }
    }

    /// 右侧温润圆圈更多菜单。
    private var trailingActionMenu: some View {
        Menu {
            todoActionMenuItems
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(HandworkStyle.textTertiary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("更多待办操作")
    }

    /// 待办菜单选项组（供右侧按钮与长按菜单共用）。
    @ViewBuilder
    private var todoActionMenuItems: some View {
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
            Label("快捷设置优先级", systemImage: "flag")
        }

        Section("排序微调") {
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
        }

        Section("创作与详情") {
            Button {
                onCreateLinkedNote()
            } label: {
                Label("新建并关联 Markdown 笔记", systemImage: "doc.badge.plus")
            }

            Button {
                onEdit()
            } label: {
                Label("编辑详情", systemImage: "slider.horizontal.3")
            }
        }

        Section {
            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("删除待办", systemImage: "trash")
            }
        }
    }
}

// ─── 四、定制化高颜值待办编辑抽屉（零系统粗糙表单）

/// 采用分组 `HandworkCard` + 4档可视化色卡网格 + 快捷时间胶囊与原生日历 + 内联关联笔记工作台构建的定制抽屉。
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
            _title = State(initialValue: "")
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

    /// 本地所有未删除的 Markdown 笔记（已关联项排前，其次置顶与最近更新）。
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

    /// 当前已关联的有效笔记实体列表。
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

                    if isEditingExisting {
                        deleteTodoFooterCard
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(HandworkStyle.canvas.ignoresSafeArea())
            .navigationTitle(isEditingExisting ? "编辑待办" : "新建待办")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismiss()
                    }
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(HandworkStyle.textSecondary)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        commitSave()
                    }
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
                Text("删除后将生成跨端同步软删除记录，关联的 Markdown 笔记本身不会被删除。")
            }
            .onAppear {
                if !isEditingExisting {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(220))
                        isTitleFocused = true
                    }
                }
            }
        }
    }

    // ─── 1. 标题与备注卡

    private var titleAndNotesCard: some View {
        let hairline = HandworkStyle.hairline(scale)

        return HandworkCard(padding: 15) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    HandworkBadge(
                        text: isEditingExisting ? "待办详情" : "新待办",
                        icon: "checklist",
                        tone: .accent
                    )

                    Spacer()

                    if isEditingExisting {
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                isCompleted.toggle()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: isCompleted ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text(isCompleted ? "已完成" : "进行中")
                                    .font(.system(size: 12, weight: .semibold))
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
                                        isCompleted ? HandworkStyle.accent.opacity(0.32) : HandworkStyle.stroke,
                                        lineWidth: hairline
                                    )
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                // 大字号无框标题输入
                TextField("准备推进哪件事？", text: $title, axis: .vertical)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .lineLimit(1...4)
                    .focused($isTitleFocused)

                HandworkDivider()

                // 多行无框备注输入区
                TextField(
                    "添加补充备注、关键步骤或交付标准（同网自动双向同步至 Mac）…",
                    text: $notesBody,
                    axis: .vertical
                )
                .font(.system(size: 14))
                .foregroundStyle(HandworkStyle.textPrimary)
                .lineLimit(4...10)
                .frame(minHeight: 84, alignment: .topLeading)
            }
        }
    }

    // ─── 2. 可视化 4 档优先级色卡选择器

    private var priorityGridCard: some View {
        let currentColors = HandworkTheme.priorityColors(for: selectedPriority)
        let columns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]

        return HandworkCard(padding: 15) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    HandworkIconTile(
                        symbol: "flag.fill",
                        size: 32,
                        cornerRadius: 9,
                        symbolSize: 14,
                        customFill: currentColors.badgeFill,
                        customInk: currentColors.dotColor
                    )

                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("优先级档位")
                            .font(HandworkStyle.cardTitle)
                            .foregroundStyle(HandworkStyle.textPrimary)
                        Text("高优事项在跨端列表中自动置顶排前")
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textSecondary)
                    }

                    Spacer()

                    HandworkBadge(
                        text: selectedPriority.title,
                        background: currentColors.badgeFill,
                        foreground: currentColors.badgeInk
                    )
                }

                LazyVGrid(columns: columns, spacing: 10) {
                    prioritySwatchTile(
                        level: .high,
                        title: "1档 · 高优",
                        subtitle: "紧急核心事项"
                    )
                    prioritySwatchTile(
                        level: .medium,
                        title: "2档 · 中优",
                        subtitle: "重点推进任务"
                    )
                    prioritySwatchTile(
                        level: .low,
                        title: "3档 · 低优",
                        subtitle: "常规排期跟进"
                    )
                    prioritySwatchTile(
                        level: .none,
                        title: "普通待办",
                        subtitle: "无特殊优先级"
                    )
                }
            }
        }
    }

    /// 单张可视化优先级色卡。
    private func prioritySwatchTile(
        level: TodoPriority,
        title: String,
        subtitle: String
    ) -> some View {
        let isSelected = (selectedPriority == level)
        let pColors = HandworkTheme.priorityColors(for: level)
        let hairline = HandworkStyle.hairline(scale)
        let shape = HandworkStyle.shape(11)

        let tileFill: Color = {
            guard isSelected else { return HandworkStyle.canvas }
            return level == .none ? HandworkStyle.softAccent : pColors.badgeFill
        }()

        let tileStroke: Color = {
            guard isSelected else { return HandworkStyle.stroke }
            return level == .none ? HandworkStyle.accent : pColors.dotColor
        }()

        let titleInk: Color = {
            guard isSelected else { return HandworkStyle.textPrimary }
            return level == .none ? HandworkStyle.inkAccent : pColors.badgeInk
        }()

        return Button {
            guard selectedPriority != level else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                selectedPriority = level
            }
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(pColors.dotColor.opacity(0.18))
                        .frame(width: 22, height: 22)
                    Circle()
                        .fill(level == .none && isSelected ? HandworkStyle.accent : pColors.dotColor)
                        .frame(width: 10, height: 10)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(titleInk)
                        .lineLimit(1)

                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(level == .none ? HandworkStyle.accent : pColors.dotColor)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tileFill, in: shape)
            .overlay {
                shape.strokeBorder(tileStroke, lineWidth: isSelected ? 1.5 : hairline)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // ─── 3. 计划提醒时间卡

    private var schedulePlannerCard: some View {
        let hairline = HandworkStyle.hairline(scale)
        let currentMillis = Int64(Date().timeIntervalSince1970 * 1000)
        let selectedMillis = Int64(scheduledDate.timeIntervalSince1970 * 1000)
        let isPast = hasSchedule && !isCompleted && selectedMillis < currentMillis

        return HandworkCard(padding: 15) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    HandworkIconTile(
                        symbol: "calendar.badge.clock",
                        tone: hasSchedule ? (isPast ? .danger : .accent) : .neutral,
                        size: 34,
                        cornerRadius: 9,
                        symbolSize: 15
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text("计划提醒时间")
                            .font(HandworkStyle.cardTitle)
                            .foregroundStyle(HandworkStyle.textPrimary)

                        if hasSchedule {
                            Text(
                                TodoDateFormatterBox.smartRelativeSchedule(
                                    millis: selectedMillis,
                                    now: Date()
                                )
                            )
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isPast ? HandworkStyle.dangerInk : HandworkStyle.inkAccent)
                        } else {
                            Text("未设置计划截止时间")
                                .font(HandworkStyle.caption)
                                .foregroundStyle(HandworkStyle.textSecondary)
                        }
                    }

                    Spacer()

                    Toggle(
                        "开启计划时间",
                        isOn: $hasSchedule.animation(.spring(response: 0.28, dampingFraction: 0.85))
                    )
                    .labelsHidden()
                    .tint(HandworkStyle.accent)
                }

                // 快捷时间胶囊排（一键激活并设定常用时间节点）
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        quickScheduleChip(title: "1 小时后", icon: "clock.arrow.circlepath") {
                            applyQuickSchedule(TodoDateFormatterBox.oneHourLater(from: Date()))
                        }

                        quickScheduleChip(title: "今天下午 18:00", icon: "sunset.fill") {
                            applyQuickSchedule(TodoDateFormatterBox.todayAt18(from: Date()))
                        }

                        quickScheduleChip(title: "明天上午 09:00", icon: "sun.horizon.fill") {
                            applyQuickSchedule(TodoDateFormatterBox.tomorrowAt9(from: Date()))
                        }

                        quickScheduleChip(title: "下周一 09:00", icon: "calendar") {
                            applyQuickSchedule(TodoDateFormatterBox.nextMondayAt9(from: Date()))
                        }

                        if hasSchedule {
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                                    hasSchedule = false
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text("清除时间")
                                        .font(.system(size: 12, weight: .semibold))
                                }
                                .foregroundStyle(HandworkStyle.dangerInk)
                                .padding(.horizontal, 10.5)
                                .padding(.vertical, 6)
                                .background(HandworkStyle.dangerSoft, in: Capsule())
                                .overlay {
                                    Capsule()
                                        .strokeBorder(HandworkStyle.danger.opacity(0.28), lineWidth: hairline)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 1)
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
                    .padding(10)
                    .background(HandworkStyle.canvas, in: HandworkStyle.shape(HandworkStyle.Radius.field))
                    .overlay {
                        HandworkStyle.shape(HandworkStyle.Radius.field)
                            .strokeBorder(HandworkStyle.stroke, lineWidth: hairline)
                    }
                }
            }
        }
    }

    /// 快捷计划时间胶囊按钮。
    private func quickScheduleChip(
        title: String,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
        let hairline = HandworkStyle.hairline(scale)

        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            action()
        } label: {
            HStack(spacing: 4.5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(HandworkStyle.inkAccent)

                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(HandworkStyle.textPrimary)
            }
            .padding(.horizontal, 10.5)
            .padding(.vertical, 6)
            .background(HandworkStyle.canvas, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(HandworkStyle.stroke, lineWidth: hairline)
            }
        }
        .buttonStyle(.plain)
    }

    private func applyQuickSchedule(_ targetDate: Date) {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            scheduledDate = targetDate
            hasSchedule = true
        }
    }

    // ─── 4. 关联 Markdown 笔记卡

    private var linkedMarkdownNotesCard: some View {
        let hairline = HandworkStyle.hairline(scale)
        let notesList = availableNotes
        let trimmedNewNote = inlineNewNoteTitle.trimmingCharacters(in: .whitespacesAndNewlines)

        return HandworkCard(padding: 15) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    HandworkIconTile(
                        symbol: "doc.text.fill",
                        tone: .accent,
                        size: 34,
                        cornerRadius: 9,
                        symbolSize: 15
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text("关联 Markdown 笔记")
                            .font(HandworkStyle.cardTitle)
                            .foregroundStyle(HandworkStyle.textPrimary)
                        Text("在待办卡片上轻点松绿胶囊即可一键直达对应文档")
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textSecondary)
                    }

                    Spacer()

                    if !selectedNoteRecords.isEmpty {
                        HandworkBadge(
                            text: "已选 \(selectedNoteRecords.count)",
                            tone: .accent
                        )
                    }
                }

                // 已选关联笔记松绿胶囊预览流（支持点击移除关联）
                if !selectedNoteRecords.isEmpty {
                    TodoBadgeFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                        ForEach(selectedNoteRecords) { note in
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                toggleNoteLink(note.id)
                            } label: {
                                HStack(spacing: 4.5) {
                                    Image(systemName: "doc.text.fill")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text(verbatim: note.title)
                                        .lineLimit(1)
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 11))
                                        .opacity(0.8)
                                }
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(HandworkStyle.inkAccent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4.5)
                                .background(HandworkStyle.softAccent, in: Capsule())
                                .overlay {
                                    Capsule()
                                        .strokeBorder(HandworkStyle.accent.opacity(0.30), lineWidth: hairline)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("取消关联笔记：\(note.title)")
                        }
                    }
                }

                // 「+ 一键新建关联笔记」内联输入栏
                HStack(spacing: 8) {
                    HandworkSoftField(
                        placeholder: "+ 一键新建关联笔记标题…",
                        text: $inlineNewNoteTitle,
                        icon: "doc.badge.plus",
                        submitLabel: .done,
                        surfaceFill: HandworkStyle.canvas
                    ) {
                        createAndSelectInlineNote()
                    }

                    Button {
                        createAndSelectInlineNote()
                    } label: {
                        Text("+ 新建关联")
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle(compact: true))
                    .disabled(trimmedNewNote.isEmpty)
                }

                // 内置现有笔记搜索框
                HandworkSearchField(
                    placeholder: "搜索现有 Markdown 笔记标题、标签或正文…",
                    text: $noteSearchQuery,
                    surfaceFill: HandworkStyle.canvas
                )

                // 多选笔记勾选列表
                if notesList.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.system(size: 14))
                            .foregroundStyle(HandworkStyle.textTertiary)
                        Text(
                            noteSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? "本地暂无可关联的笔记，可在上方直接输入标题一键新建"
                                : "未找到匹配的笔记，可直接用上方输入栏一键新建"
                        )
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 4)
                } else {
                    VStack(spacing: 7) {
                        ForEach(notesList.prefix(15)) { note in
                            noteSelectionRow(note)
                        }
                    }
                }
            }
        }
    }

    /// 关联笔记多选单行条目。
    private func noteSelectionRow(_ note: SyncDeskRecord) -> some View {
        let isLinked = linkedNoteIDs.contains(note.id)
        let hairline = HandworkStyle.hairline(scale)
        let shape = HandworkStyle.shape(10)
        let excerpt = MarkdownMediaParser.plainTextExcerpt(from: note.body, maxLength: 48)

        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            toggleNoteLink(note.id)
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    if isLinked {
                        Circle()
                            .fill(HandworkStyle.accent)
                            .frame(width: 20, height: 20)
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(HandworkStyle.onAccent)
                    } else {
                        Circle()
                            .strokeBorder(HandworkStyle.strokeStrong, lineWidth: 1.5)
                            .frame(width: 20, height: 20)
                    }
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 5) {
                        if note.pinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(HandworkStyle.inkAccent)
                        }

                        Text(verbatim: note.title)
                            .font(.system(size: 13.5, weight: isLinked ? .semibold : .medium))
                            .foregroundStyle(isLinked ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)
                            .lineLimit(1)
                    }

                    if !excerpt.isEmpty {
                        Text(verbatim: excerpt)
                            .font(.system(size: 11.5))
                            .foregroundStyle(HandworkStyle.textSecondary)
                            .lineLimit(1)
                    } else if !note.tags.isEmpty {
                        Text(note.tags.prefix(3).map { "#\($0)" }.joined(separator: " "))
                            .font(.system(size: 11))
                            .foregroundStyle(HandworkStyle.textTertiary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if !note.tags.isEmpty, let firstTag = note.tags.first {
                    Text("#\(firstTag)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(HandworkStyle.textTertiary)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(HandworkStyle.softFill, in: Capsule())
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(
                isLinked ? HandworkStyle.softAccent : HandworkStyle.canvas,
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    isLinked ? HandworkStyle.accent.opacity(0.38) : HandworkStyle.stroke,
                    lineWidth: isLinked ? 1.2 : hairline
                )
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isLinked ? .isSelected : [])
    }

    // ─── 5. 底部删除待办按钮区（仅编辑已有待办时展示）

    private var deleteTodoFooterCard: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            showDeleteConfirm = true
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "trash")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("删除此待办事项")
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(HandworkDestructiveButtonStyle())
        .padding(.top, 4)
    }

    // ─── 编辑抽屉业务动作

    private func toggleNoteLink(_ noteId: String) {
        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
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

        let created = viewModel.createStandaloneNote(
            title: cleaned,
            body: "",
            tags: ["待办关联"]
        )
        withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
            if !linkedNoteIDs.contains(created.id) {
                linkedNoteIDs.insert(created.id, at: 0)
            }
            inlineNewNoteTitle = ""
        }
        viewModel.showToast("已新建并勾选笔记「\(created.title)」")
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

        // 去重并保持用户勾选顺序的关联笔记标识数组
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

// ─── 五、自适应徽章自动换行流式布局器

/// 支持智能相对日期徽章与任意多枚关联笔记松绿胶囊自动折行排布的流式容器。
private struct TodoBadgeFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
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
        return CGSize(
            width: proposal.width ?? widestRow,
            height: totalHeight
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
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
            let clampedSize = CGSize(
                width: min(natural.width, maxWidth),
                height: natural.height
            )

            let requiredWidth = current.items.isEmpty
                ? clampedSize.width
                : (current.width + horizontalSpacing + clampedSize.width)

            if !current.items.isEmpty && requiredWidth > maxWidth {
                rows.append(current)
                current = RowLine(
                    items: [PlacedItem(subview: subview, size: clampedSize)],
                    width: clampedSize.width,
                    height: clampedSize.height
                )
            } else {
                current.items.append(PlacedItem(subview: subview, size: clampedSize))
                current.width = requiredWidth
                current.height = max(current.height, clampedSize.height)
            }
        }

        if !current.items.isEmpty {
            rows.append(current)
        }
        return rows
    }
}

// ─── 六、主线程隔离的智能中文日期计算与格式化工具箱

/// 统一承载今日聚焦副标题、智能相对计划时间展示与快捷排期时间点计算的日期工具。
@MainActor
private enum TodoDateFormatterBox {
    private static let zhLocale = Locale(identifier: "zh_CN")

    private static let headerFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = zhLocale
        formatter.dateFormat = "M月d日 · EEEE"
        return formatter
    }()

    private static let timeOnlyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = zhLocale
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let monthDayTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = zhLocale
        formatter.dateFormat = "MM月dd日 HH:mm"
        return formatter
    }()

    private static let fullYearDateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = zhLocale
        formatter.dateFormat = "yyyy年MM月dd日 HH:mm"
        return formatter
    }()

    /// 生成今日聚焦卡片副标题（例如：`12月29日 · 星期二`）。
    static func todayHeaderSubtitle(from date: Date) -> String {
        headerFormatter.string(from: date)
    }

    /// 判断毫秒时间戳是否与参考日期处于同一自然日。
    static func isSameDay(millis: Int64, as referenceDate: Date) -> Bool {
        let target = Date(timeIntervalSince1970: TimeInterval(millis) / 1000.0)
        return Calendar.current.isDate(target, inSameDayAs: referenceDate)
    }

    /// 格式化智能相对时间：`今天 15:20`、`明天 09:00`、`昨天 18:00` 或 `MM月dd日 HH:mm`。
    static func smartRelativeSchedule(millis: Int64, now: Date) -> String {
        let target = Date(timeIntervalSince1970: TimeInterval(millis) / 1000.0)
        let calendar = Calendar.current
        let timePart = timeOnlyFormatter.string(from: target)

        let todayStart = calendar.startOfDay(for: now)
        let targetStart = calendar.startOfDay(for: target)
        let dayDiff = calendar.dateComponents([.day], from: todayStart, to: targetStart).day ?? 99

        switch dayDiff {
        case 0:
            return "今天 \(timePart)"
        case 1:
            return "明天 \(timePart)"
        case -1:
            return "昨天 \(timePart)"
        default:
            let nowYear = calendar.component(.year, from: now)
            let targetYear = calendar.component(.year, from: target)
            if nowYear == targetYear {
                return monthDayTimeFormatter.string(from: target)
            } else {
                return fullYearDateTimeFormatter.string(from: target)
            }
        }
    }

    /// 打开日期选择器时的默认时间（当前时间向后取整到下一个整点）。
    static func defaultPickerDate(from now: Date = Date()) -> Date {
        let calendar = Calendar.current
        let oneHour = now.addingTimeInterval(3600)
        let comps = calendar.dateComponents([.year, .month, .day, .hour], from: oneHour)
        return calendar.date(from: comps) ?? oneHour
    }

    /// 快捷时间：1 小时后（秒数归零）。
    static func oneHourLater(from now: Date) -> Date {
        let calendar = Calendar.current
        let raw = now.addingTimeInterval(3600)
        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: raw)
        return calendar.date(from: comps) ?? raw
    }

    /// 快捷时间：今天下午 18:00。
    static func todayAt18(from now: Date) -> Date {
        Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: now) ?? now.addingTimeInterval(3600)
    }

    /// 今日默认晚间计划时间（若当前早于 18:00 则取今天 18:00，否则取 1 小时后）。
    static func suggestedTodayEvening(from now: Date) -> Date {
        let evening = todayAt18(from: now)
        return evening > now ? evening : oneHourLater(from: now)
    }

    /// 快捷时间：明天上午 09:00。
    static func tomorrowAt9(from now: Date) -> Date {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    /// 快捷时间：下周一上午 09:00。
    static func nextMondayAt9(from now: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let endOfToday = calendar.date(bySettingHour: 23, minute: 59, second: 59, of: now) ?? now
        let match = DateComponents(hour: 9, minute: 0, second: 0, weekday: 2)
        return calendar.nextDate(
            after: endOfToday,
            matching: match,
            matchingPolicy: .nextTime
        ) ?? tomorrowAt9(from: now)
    }
}
