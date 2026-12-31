import SwiftUI

struct DeskDay: Identifiable {
    let id: Date?
    let items: [DeskItem]

    static func progress(on day: Date, in items: [DeskItem], calendar: Calendar = .current) -> (completed: Int, total: Int) {
        func fallsOnDay(_ date: Date?) -> Bool {
            date.map { calendar.isDate($0, inSameDayAs: day) } ?? false
        }
        return items.reduce(into: (completed: 0, total: 0)) { progress, item in
            guard item.kind == .todo, fallsOnDay(item.scheduled) || fallsOnDay(item.completed) else { return }
            progress.total += 1
            if item.completed != nil { progress.completed += 1 }
        }
    }

    static func timeline(_ items: [DeskItem], history: Bool, calendar: Calendar = .current) -> [DeskDay] {
        let groups = Dictionary(grouping: items) { item in
            (history ? item.completed : item.scheduled).map { calendar.startOfDay(for: $0) }
        }
        return groups.map { day, values in
            let sorted = values.sorted { a, b in
                if history {
                    if a.completed != b.completed { return (a.completed ?? .distantPast) > (b.completed ?? .distantPast) }
                    return (a.updated, a.id.uuidString) > (b.updated, b.id.uuidString)
                }
                return DeskItem.compareTodos(a, b)
            }
            return DeskDay(id: day, items: sorted)
        }.sorted { lhs, rhs in
            guard let a = lhs.id else { return false }
            guard let b = rhs.id else { return true }
            return history ? a > b : a < b
        }
    }

    func title(today: Date) -> String {
        guard let id else { return "未安排" }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: calendar.startOfDay(for: id)).day
        let format = Date.FormatStyle.dateTime.locale(Locale(identifier: "zh_CN"))
        let date = id.formatted(format.month().day())
        switch days {
        case 0: return "今天 · " + date
        case 1: return "明天 · " + date
        case -1: return "昨天 · " + date
        default:
            if calendar.isDate(id, equalTo: today, toGranularity: .year) {
                return date + " " + id.formatted(format.weekday(.abbreviated))
            }
            return id.formatted(format.year().month().day())
        }
    }
}

struct DeskLibraryFilters: Equatable {
    var query = ""
    var tag: String?
    var schedule = "全部时间"
    var priority: TodoPriority?

    static let schedules = ["全部时间", "已逾期", "今天", "明天", "未安排"]
    var hasFilters: Bool { tag != nil || schedule != "全部时间" || priority != nil }

    func includes(_ item: DeskItem, now: Date = .now, calendar: Calendar = .current) -> Bool {
        item.matches(query) && matchesTag(item) && matchesSchedule(item, now: now, calendar: calendar) && matchesPriority(item)
    }

    func draftDate(now: Date = .now, calendar: Calendar = .current) -> Date? {
        switch schedule {
        case "今天": return now
        case "明天": return calendar.date(byAdding: .day, value: 1, to: now)
        default: return nil
        }
    }

    mutating func clearFilters() {
        tag = nil
        priority = nil
        schedule = "全部时间"
    }

    mutating func reveal(_ item: DeskItem) {
        if !item.matches(query) { query = "" }
        if !matchesTag(item) { tag = nil }
        if !matchesSchedule(item) { schedule = "全部时间" }
        if !matchesPriority(item) { priority = nil }
    }

    private func matchesTag(_ item: DeskItem) -> Bool {
        guard let tag else { return true }
        return item.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
    }

    private func matchesSchedule(_ item: DeskItem, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard item.kind == .todo, item.completed == nil else { return true }
        switch schedule {
        case "今天", "明天":
            guard let due = item.scheduled, let day = draftDate(now: now, calendar: calendar) else { return false }
            return calendar.isDate(due, inSameDayAs: day)
        case "已逾期": return item.scheduled.map { $0 < now } ?? false
        case "未安排": return item.scheduled == nil
        default: return true
        }
    }

    private func matchesPriority(_ item: DeskItem) -> Bool {
        guard item.kind == .todo, item.completed == nil, let priority else { return true }
        return item.priority == priority
    }
}

struct DeskView: View {
    @ObservedObject var model: OrganizerController
    @State private var filters = DeskLibraryFilters()
    @AppStorage("organizer.noteSort") private var noteSort = "最近修改"
    @FocusState private var adding: Bool
    @Environment(\.displayScale) private var scale
    @FocusState private var browsing: Bool
    @StateObject private var todoDrag = TodoDragReorderState()
    @State private var showPriorityColors = false
    private let priorityTheme = TodoPriorityTheme.shared
    private var library: [DeskItem] {
        model.items.filter {
            model.section == "笔记" ? $0.kind == .note :
            $0.kind == .todo && ($0.completed != nil) == (model.section == "完成历史")
        }
    }
    private func filtered(now: Date) -> [DeskItem] {
        let matches = library.filter { filters.includes($0, now: now) }
        guard model.section == "笔记" else { return matches }
        return matches.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }
            if noteSort == "标题", a.title != b.title { return a.title.localizedStandardCompare(b.title) == .orderedAscending }
            return (a.updated, a.id.uuidString) > (b.updated, b.id.uuidString)
        }
    }
    var filtered: [DeskItem] { filtered(now: .now) }
    var completionDays: [DeskDay] { DeskDay.timeline(filtered, history: true) }

    private func draft(_ kind: DeskItem.Kind, title: String = "") -> DeskItem {
        DeskItem(kind: kind, title: title, scheduled: kind == .todo ? filters.draftDate() : nil,
                 tags: filters.tag.map { [$0] } ?? [],
                 priority: kind == .todo ? (filters.priority ?? .none) : .none)
    }

    private func newItem() {
        model.pendingEdit = draft(model.section == "笔记" ? .note : .todo)
    }

    private func quickAdd() {
        guard let item = model.addQuickTodo(make: { draft(.todo, title: $0) }) else { return }
        showSaved(item)
        adding = true
    }

    private func open(_ item: DeskItem) {
        filters = DeskLibraryFilters()
        select(item)
    }

    private func showSaved(_ item: DeskItem) {
        filters.reveal(item)
        select(item)
    }

    private func select(_ item: DeskItem) {
        model.section = item.kind == .note ? "笔记" : (item.completed == nil ? "待办" : "完成历史")
        model.selection = item.id
    }

    private func row(_ item: DeskItem, ordered: [DeskItem], ids: [UUID], draggable: Bool) -> some View {
        DeskListRow(
            item: item,
            selected: model.selection == item.id,
            query: filters.query,
            draggable: draggable,
            spaceName: "deskTodoSidebar",
            orderedIDs: ids,
            dragState: todoDrag,
            select: {
                model.selection = item.id
                browsing = true
            },
            edit: { model.beginEditing(item) },
            complete: { model.complete(item.id) },
            setPriority: { priority in
                _ = model.setPriority(item, to: priority)
            },
            customizeColors: { showPriorityColors = true },
            reorder: { sourceID, targetID in
                _ = model.moveTodo(id: sourceID, to: targetID, in: ordered, syncSchedule: true)
            }
        )
        .contextMenu {
            Button { model.beginEditing(item) } label: { HandworkLabel("编辑…", icon: "pencil", size: 12) }
            if item.kind == .note {
                Button(item.pinned ? "取消置顶" : "置顶笔记") { model.updateRecord(item) { $0.pinned.toggle() } }
                Button("导出这篇笔记…") { model.export(markdown: true, note: item) }
            } else {
                if item.completed == nil {
                    Menu("设置优先级") {
                        ForEach(TodoPriority.levels) { level in
                            Button(level.title + (item.priority == level ? " ✓" : "")) { _ = model.setPriority(item, to: level) }
                        }
                        Button(TodoPriority.none.title + (item.priority == .none ? " ✓" : "")) { _ = model.setPriority(item, to: .none) }
                    }
                    Button("自定义优先级颜色…") { showPriorityColors = true }
                    Divider()
                }
                Button { model.complete(item.id) } label: {
                    HandworkLabel(item.completed == nil ? "完成待办" : "恢复待办",
                                  icon: item.completed == nil ? "check" : "undo-2", size: 12)
                }
            }
            Button("删除…", role: .destructive) { model.delete(item) }
        }
        .id(item.id)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            HandworkSegmentedPicker(options: [
                .init(value: "待办", title: "待办", count: model.items.count { $0.kind == .todo && $0.completed == nil }),
                .init(value: "完成历史", title: "完成历史"), .init(value: "笔记", title: "笔记")
            ], selection: $model.section, title: "待办与笔记")
            .fixedSize()
            Spacer(minLength: 0)
            WorkspaceSearch(placeholder: model.section == "笔记" ? "搜索笔记" : (model.section == "完成历史" ? "搜索已完成" : "搜索待办"),
                            query: $filters.query, findShortcut: true, submit: { browsing = true })
                .frame(minWidth: 94, maxWidth: 192)
            Menu {
                Button("导入 Markdown 或 JSON…", action: model.importFile)
                Button("导出 JSON") { model.export(markdown: false) }
                Button("导出 Markdown") { model.export(markdown: true) }
            } label: { HandworkIcon("upload", size: 13.5) }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(HandworkGhostIconButtonStyle())
            .fixedSize().accessibilityLabel("导入与导出").help("导入与导出")
            Button(action: newItem) { HandworkLabel("新建", icon: "plus") }
                .buttonStyle(HandworkPrimaryButtonStyle()).fixedSize()
                .accessibilityLabel("新增").keyboardShortcut("n")
        }
        .padding(.horizontal, 13).padding(.vertical, 8)
        .background(HandworkStyle.surface).disabled(model.editingNote != nil)
    }

    private var filterMenu: some View {
        Menu {
            if filters.hasFilters {
                Button("清除筛选") { filters.clearFilters() }
                Divider()
            }
            if model.section == "笔记" {
                Picker("排序", selection: $noteSort) {
                    Text("最近修改").tag("最近修改")
                    Text("标题").tag("标题")
                }
                Divider()
            } else if model.section == "待办" {
                Picker("时间", selection: $filters.schedule) {
                    ForEach(DeskLibraryFilters.schedules, id: \.self) { Text($0).tag($0) }
                }
                Picker("优先级", selection: $filters.priority) {
                    Text("全部优先级").tag(nil as TodoPriority?)
                    ForEach(TodoPriority.levels) { level in
                        Text(level.title).tag(Optional(level))
                    }
                    Text(TodoPriority.none.title).tag(Optional(TodoPriority.none))
                }
                Button("自定义优先级颜色…") { showPriorityColors = true }
                Divider()
            }
            Picker("标签", selection: $filters.tag) {
                Text("全部标签").tag(nil as String?)
                ForEach(Array(Set(library.flatMap(\.tags))).sorted(), id: \.self) { value in
                    Text(verbatim: "#" + value).tag(Optional(value))
                }
            }.pickerStyle(.inline)
        } label: {
            ViewThatFits(in: .horizontal) {
                HandworkLabel("筛选", icon: "list-filter", size: 12.5).fixedSize()
                HandworkIcon("list-filter", size: 13)
            }
            .font(HandworkStyle.caption).padding(.horizontal, 4)
            .foregroundStyle(filters.hasFilters ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
        .accessibilityLabel("筛选与排序").help("筛选与排序")
    }

    private func removableFilter(_ name: String, remove: @escaping () -> Void) -> some View {
        DeskPill(title: name, icon: "xmark", accented: true, action: remove)
            .accessibilityLabel("移除筛选「\(name)」").help("移除筛选「\(name)」")
    }

    private var activeFilters: some View {
        DeskPillFlow {
            if model.section == "待办" {
                if filters.schedule != "全部时间" {
                    removableFilter(filters.schedule) { filters.schedule = "全部时间" }
                }
                if let priority = filters.priority {
                    removableFilter(priority == .none ? "无优先级" : priority.shortLabel) { filters.priority = nil }
                }
            }
            if let tag = filters.tag { removableFilter("#" + tag) { filters.tag = nil } }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10).padding(.bottom, 7)
    }

    private var quickEntry: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.field)
        return HStack(spacing: 6) {
            HandworkIcon("plus", size: 12.5, weight: .semibold)
                .foregroundStyle(HandworkStyle.inkAccent).accessibilityHidden(true)
            TextField("快速添加待办", text: $model.quickTodo)
                .textFieldStyle(.plain).font(HandworkStyle.bodyFont)
                .focused($adding).onSubmit(quickAdd).accessibilityHint("输入标题，按回车保存")
            Button(action: quickAdd) { HandworkIcon("corner-down-left", size: 12) }
                .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.mini)
                .disabled(!model.hasQuickTodo)
                .accessibilityLabel("添加待办").help("回车添加待办")
        }
        .padding(.leading, 9).padding(.trailing, 3).frame(height: 31)
        .background(HandworkStyle.surface, in: shape)
        .overlay {
            shape.strokeBorder(adding ? HandworkStyle.accent : HandworkStyle.strokeStrong,
                               lineWidth: adding ? 1.5 : HandworkStyle.hairline(scale)).allowsHitTesting(false)
        }
        .padding(.horizontal, 10).padding(.bottom, 4)
    }

    private func timelineHeader(count: Int, now: Date) -> some View {
        let progress = DeskDay.progress(on: now, in: model.items)
        return HStack(spacing: 0) {
            Text("时间轴").font(HandworkStyle.sectionTitle).fixedSize().accessibilityAddTraits(.isHeader)
            if progress.total > 0 {
                let cleared = progress.completed == progress.total
                HandworkBadge(text: cleared ? "今日已清" : "今日 \(progress.completed)/\(progress.total)",
                              icon: cleared ? "check" : nil, tone: .accent)
                    .padding(.leading, 5).layoutPriority(1)
                    .accessibilityLabel("今日待办，共 \(progress.total) 项，已完成 \(progress.completed) 项")
            } else {
                HandworkBadge(text: String(count)).padding(.leading, 5)
            }
            Spacer(minLength: 3)
            Button { showPriorityColors = true } label: {
                HandworkIcon("palette", size: 12, weight: .medium)
            }
            .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
            .accessibilityLabel("自定义待办优先级颜色").help("自定义 1-3 档优先级颜色梯度")
            .popover(isPresented: $showPriorityColors) {
                TodoPriorityColorEditor(compact: true)
                    .background(HandworkStyle.surface)
            }
            filterMenu
        }
    }

    private func sidebar(rows: [DeskItem], days: [DeskDay], ordered: [DeskItem], ids: [UUID], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if model.section == "待办" {
                    timelineHeader(count: rows.count, now: now)
                } else {
                    HandworkSectionHeader(title: model.section == "笔记" ? "笔记本" : "完成记录", count: rows.count) { filterMenu }
                }
            }
            .padding(.leading, 13).padding(.trailing, 9).padding(.top, 10).padding(.bottom, 8)
            if filters.hasFilters { activeFilters }
            if model.section == "待办" { quickEntry }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        if model.section == "笔记" {
                            ForEach(rows) { row($0, ordered: ordered, ids: ids, draggable: false) }
                        } else {
                            let canDrag = model.section == "待办"
                            ForEach(days) { day in
                                HStack(spacing: 7) {
                                    Circle().strokeBorder(HandworkStyle.accent, lineWidth: 1.5)
                                        .background(day.id == nil ? .clear : HandworkStyle.softAccent, in: Circle())
                                        .frame(width: 8, height: 8).accessibilityHidden(true)
                                    Text(day.title(today: now))
                                        .font(HandworkStyle.caption.weight(.semibold)).monospacedDigit()
                                        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                                        .foregroundStyle(HandworkStyle.inkAccent)
                                    HandworkDivider()
                                }
                                .padding(.horizontal, 6).padding(.top, 9).padding(.bottom, 3)
                                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                                ForEach(day.items) { row($0, ordered: ordered, ids: ids, draggable: canDrag) }
                            }
                        }
                    }
                    .coordinateSpace(name: "deskTodoSidebar")
                    .padding(.horizontal, 7).padding(.bottom, 10)
                }
                .focusable().focusEffectDisabled().focused($browsing)
                .onKeyPress(.return) {
                    guard browsing, let record = ordered.first(where: { $0.id == model.selection }) else { return .ignored }
                    model.beginEditing(record)
                    return .handled
                }
                .onMoveCommand { direction in
                    guard direction == .up || direction == .down, !ordered.isEmpty else { return }
                    let index = ordered.firstIndex { $0.id == model.selection } ?? 0
                    let next = min(ordered.count - 1, max(0, index + (direction == .up ? -1 : 1)))
                    model.selection = ordered[next].id
                }
                .onChange(of: model.selection) { _, id in if let id { proxy.scrollTo(id) } }
                .onChange(of: ids) { _, ids in
                    todoDrag.pruneFrames(keeping: Set(ids))
                }
            }
        }
        .frame(minWidth: 175, idealWidth: 226, maxWidth: 258)
        .background(HandworkStyle.surfaceElevated).disabled(model.editingNote != nil)
    }

    private var emptyState: some View {
        let symbol = model.section == "笔记" ? "book-open-text" : "calendar"
        let isFiltered = !filters.query.isEmpty || filters.tag != nil || (model.section == "待办" && (filters.schedule != "全部时间" || filters.priority != nil))
        return Group {
            if isFiltered {
                HandworkEmptyState(symbol: "search", title: model.section == "完成历史" ? "没有匹配的完成记录" : "没有匹配的记录",
                                   actionTitle: "清除筛选") {
                    filters = DeskLibraryFilters()
                }
            } else if model.section == "完成历史" {
                let hasTodos = model.items.contains { $0.kind == .todo }
                HandworkEmptyState(symbol: "list-todo", title: "还没有完成记录", actionTitle: hasTodos ? "查看待办" : "添加待办") {
                    if hasTodos { model.section = "待办" } else { newItem() }
                }
            } else {
                HandworkEmptyState(symbol: symbol, title: "还没有\(model.section)",
                                   actionTitle: model.section == "笔记" ? "写第一篇笔记" : "添加待办", action: newItem)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var statusBar: some View {
        let tone = model.notice?.tone ?? .accent
        return HStack(spacing: 8) {
            HandworkIcon(tone == .danger ? "circle-alert" : "circle-check-big", size: 13.5, weight: .medium)
                .foregroundStyle(tone.ink).accessibilityHidden(true)
            Text(verbatim: model.notice?.text ?? "待办已完成").font(HandworkStyle.caption)
                .textSelection(.enabled).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            if let id = model.undoID {
                Button("撤销完成") { model.complete(id) }
                    .keyboardShortcut(browsing ? KeyboardShortcut("z", modifiers: .command) : nil)
                    .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small).disabled(model.editingNote != nil)
            }
            Button { model.message = ""; model.undoID = nil } label: { HandworkIcon("x", size: 11.5) }
                .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small).accessibilityLabel("关闭")
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(tone.fill, in: HandworkStyle.shape(HandworkStyle.Radius.field))
        .padding(.horizontal, 10).padding(.vertical, 5)
    }

    var body: some View {
        TimelineView(.everyMinute) { context in
            content(now: context.date)
        }
    }

    private func content(now: Date) -> some View {
        let rows = filtered(now: now)
        let days = model.section == "笔记" ? [] : DeskDay.timeline(rows, history: model.section == "完成历史")
        let ordered = model.section == "笔记" ? rows : days.flatMap(\.items)
        let ids = ordered.map(\.id)
        return VStack(spacing: 0) {
            toolbar
            HandworkDivider()
            HSplitView {
                sidebar(rows: rows, days: days, ordered: ordered, ids: ids, now: now)
                if let record = model.editingRecord ?? rows.first(where: { $0.id == model.selection }) {
                    DeskDetail(record: record, model: model, open: open, filterTag: { filters.tag = $0 }, didSave: showSaved)
                        .id(record.id).frame(minWidth: 230, maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    emptyState
                }
            }
            if model.undoID != nil || model.notice != nil { statusBar }
        }
        .foregroundStyle(HandworkStyle.textPrimary).background(HandworkStyle.surface).tint(HandworkStyle.accent)
        .onReceive(model.revealRecord) { item in filters.reveal(item) }
        .onChange(of: model.section) { filters.clearFilters() }
        .onChange(of: ids, initial: true) { before, after in
            guard model.editingRecord == nil, !after.contains(where: { $0 == model.selection }) else { return }
            // 单项完成或删除时，保持阅读位置。换页或更换搜索条件则从首条开始。
            if let selected = model.selection, let index = before.firstIndex(of: selected),
               !after.isEmpty, before.count == after.count + 1, before.filter({ $0 != selected }) == after {
                model.selection = after[min(index, after.count - 1)]
            } else { model.selection = after.first }
        }
        .onChange(of: model.editingNote) { _, id in
            if id == nil, !ids.contains(where: { $0 == model.selection }) { model.selection = ids.first }
        }
        .background {
            GeometryReader { geometry in
                // 新建面板不能拖宽，给笔记留出双栏空间，并保留主窗口两侧的边距。
                let noteWidth = min(720, max(430, geometry.size.width - 64))
                Color.clear.sheet(item: $model.pendingEdit) { item in
                    DeskEditor(item: item, existing: model.items.contains { $0.id == item.id }, model: model,
                               cancel: { model.pendingEdit = nil }, change: model.changeEditor, didSave: showSaved)
                        .frame(minWidth: item.kind == .note ? noteWidth : 430, idealWidth: item.kind == .note ? noteWidth : 500,
                               minHeight: 305, idealHeight: 400)
                        .handworkSlimScrollbars()
                        .interactiveDismissDisabled()
                }
            }
        }
        .handworkSlimScrollbars()
    }
}

private struct DeskListRow: View {
    let item: DeskItem
    let selected: Bool
    let query: String
    let draggable: Bool
    let spaceName: String
    let orderedIDs: [UUID]
    @ObservedObject var dragState: TodoDragReorderState
    let select: () -> Void
    let edit: () -> Void
    let complete: () -> Void
    let setPriority: (TodoPriority) -> Void
    let customizeColors: () -> Void
    let reorder: (UUID, UUID) -> Void
    private let priorityTheme = TodoPriorityTheme.shared
    @State private var hovered = false
    @State private var overCheck = false
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var completionDescription: String? {
        item.completed.map { "完成于 " + $0.formatted(date: .long, time: .shortened) }
    }
    private var isDragging: Bool { draggable && dragState.draggingID == item.id }
    private var isDropTarget: Bool { draggable && dragState.dropTargetID == item.id }

    private var reorderGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(spaceName))
            .onChanged { value in
                guard draggable else { return }
                dragState.updateDrag(id: item.id, translationY: value.translation.height, orderedIDs: orderedIDs)
            }
            .onEnded { _ in
                guard draggable else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                    dragState.finishDrag(commit: reorder)
                }
            }
    }

    var body: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.field)
        let palette = item.kind == .todo && item.completed == nil ? priorityTheme.palette(for: item.priority) : nil
        let backgroundColor: Color = {
            if isDragging { return HandworkStyle.surface }
            if selected { return palette?.soft ?? HandworkStyle.softAccent }
            if hovered { return palette?.soft.opacity(0.75) ?? HandworkStyle.canvas }
            return palette?.rowTint ?? .clear
        }()

        HStack(alignment: .top, spacing: 0) {
            if item.kind == .todo {
                Button(action: complete) {
                    HandworkIcon(
                        item.completed != nil ? "circle-check-big" : (overCheck ? "circle-check" : "circle"),
                        size: 15.5,
                        weight: palette == nil ? .medium : .semibold
                    )
                        .foregroundStyle(overCheck || item.completed != nil ? HandworkStyle.inkAccent : (palette?.fill ?? HandworkStyle.textSecondary))
                        .frame(width: 24, height: 24).contentShape(Circle())
                }
                .buttonStyle(.plain).onHover { overCheck = $0 }
                .help(item.completed == nil ? "完成待办" : "恢复待办")
                .accessibilityLabel((item.completed == nil ? "完成" : "恢复") + "「" + item.title + "」")
                .padding(.leading, 7).padding(.top, 5)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(verbatim: item.title).font(HandworkStyle.rowTitle).lineLimit(1)
                        .foregroundStyle(item.completed == nil ? HandworkStyle.textPrimary : HandworkStyle.textSecondary)
                    if item.pinned {
                        HandworkIcon("pin", size: 10, weight: .medium)
                            .foregroundStyle(HandworkStyle.inkAccent).accessibilityLabel("已置顶")
                    }
                    Spacer(minLength: 0)
                }
                if item.kind == .note {
                    let excerpt = item.excerpt(matching: query)
                    if !excerpt.isEmpty {
                        Text(verbatim: excerpt).lineLimit(1).font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                    }
                }
                metadata
            }
            .padding(.leading, item.kind == .todo ? 4 : 12).padding(.trailing, item.kind == .todo && item.completed == nil ? 4 : 8).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: edit)
            .onTapGesture(perform: select)
            .gesture(reorderGesture)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityLabel(item.title)
            .accessibilityValue(([item.pinned ? "已置顶" : nil, item.priority == .none ? nil : item.priority.title, completionDescription].compactMap { $0 } + item.tags).joined(separator: "，"))

            if item.kind == .todo, item.completed == nil {
                TodoPriorityMenuButton(
                    priority: item.priority,
                    compact: true,
                    rowHovered: hovered,
                    onSelect: setPriority,
                    onCustomize: customizeColors
                )
                .padding(.trailing, 6)
                .padding(.top, 7)
            }
        }
        .background(backgroundColor, in: shape)
        .overlay {
            if isDragging {
                shape.strokeBorder(HandworkStyle.accent, lineWidth: 1.2).allowsHitTesting(false)
            } else if selected {
                shape.strokeBorder((palette?.fill ?? HandworkStyle.accent).opacity(0.32), lineWidth: HandworkStyle.hairline(scale))
                    .allowsHitTesting(false)
            } else if let palette {
                shape.strokeBorder(palette.border.opacity(hovered ? 0.78 : 0.42), lineWidth: HandworkStyle.hairline(scale))
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .leading) {
            if selected || palette != nil {
                Capsule()
                    .fill(palette?.fill ?? HandworkStyle.accent)
                    .frame(width: 3)
                    .padding(.vertical, 7)
                    .padding(.leading, 1)
                    .allowsHitTesting(false)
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
            if draggable { dragState.updateFrame(frame, for: item.id) }
        }
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: hovered)
    }

    private func tagSummary(limit: Int) -> some View {
        HStack(spacing: 4) {
            ForEach(item.tags.prefix(limit).indices, id: \.self) { index in
                HandworkBadge(text: "#" + item.tags[index])
            }
            if item.tags.count > limit { Text("+\(item.tags.count - limit)") }
        }
        .fixedSize()
    }

    @ViewBuilder private var metadata: some View {
        if item.kind == .note || item.completed != nil || item.scheduled != nil || !item.tags.isEmpty || !item.noteIDs.isEmpty {
            HStack(spacing: 4) {
                if item.kind == .note {
                    Text(item.updated, format: .dateTime.month().day()).fixedSize()
                } else if let date = item.completed {
                    HandworkBadge(text: date.formatted(date: .omitted, time: .shortened) + " 完成", tone: .accent)
                        .fixedSize()
                        .overlay { Capsule().strokeBorder(HandworkStyle.accent.opacity(0.26), lineWidth: HandworkStyle.hairline(scale)) }
                        .help(completionDescription ?? "")
                } else if let date = item.scheduled {
                    HandworkBadge(text: date.formatted(date: .omitted, time: .shortened), icon: "clock", tone: .accent).fixedSize()
                }
                if !item.tags.isEmpty {
                    // 窄栏优先保留可辨认的完整标签，不把多个标签挤成几个省略号。
                    ViewThatFits(in: .horizontal) {
                        if item.tags.count > 1 { tagSummary(limit: 2) }
                        tagSummary(limit: 1)
                        HandworkLabel("\(item.tags.count)", icon: "tag", size: 10.5).fixedSize()
                        HandworkIcon("tag", size: 10.5)
                    }
                    .help(item.tags.joined(separator: "、"))
                }
                if !item.noteIDs.isEmpty { HandworkLabel("\(item.noteIDs.count)", icon: "link", size: 10.5).fixedSize() }
            }
            .font(HandworkStyle.micro).foregroundStyle(HandworkStyle.textSecondary)
        }
    }
}
