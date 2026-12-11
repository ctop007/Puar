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

    func includes(_ item: DeskItem) -> Bool {
        item.matches(query) && matchesTag(item) && matchesSchedule(item) && matchesPriority(item)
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

    private func matchesSchedule(_ item: DeskItem) -> Bool {
        guard item.kind == .todo, item.completed == nil else { return true }
        switch schedule {
        case "今天": return item.scheduled.map(Calendar.current.isDateInToday) == true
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
    @State private var quickTitle = ""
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
    var filtered: [DeskItem] {
        let matches = library.filter(filters.includes)
        guard model.section == "笔记" else { return matches }
        return matches.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }
            if noteSort == "标题", a.title != b.title { return a.title.localizedStandardCompare(b.title) == .orderedAscending }
            return (a.updated, a.id.uuidString) > (b.updated, b.id.uuidString)
        }
    }
    var completionDays: [DeskDay] { DeskDay.timeline(filtered, history: true) }

    private func draft(_ kind: DeskItem.Kind, title: String = "") -> DeskItem {
        DeskItem(kind: kind, title: title, scheduled: kind == .todo && filters.schedule == "今天" ? .now : nil,
                 tags: filters.tag.map { [$0] } ?? [],
                 priority: kind == .todo ? (filters.priority ?? .none) : .none)
    }

    private func newItem() {
        model.pendingEdit = draft(model.section == "笔记" ? .note : .todo)
    }

    private func quickAdd() {
        let title = quickTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let item = draft(.todo, title: title)
        guard model.save(item) else { return }
        showSaved(item)
        quickTitle = ""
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

    private func row(_ item: DeskItem, ordered: [DeskItem], draggable: Bool) -> some View {
        DeskListRow(
            item: item,
            selected: model.selection == item.id,
            query: filters.query,
            draggable: draggable,
            spaceName: "deskTodoSidebar",
            orderedIDs: ordered.map(\.id),
            dragState: todoDrag,
            select: {
                model.selection = item.id
                browsing = true
            },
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
                Button(item.completed == nil ? "完成待办" : "恢复待办",
                       systemImage: item.completed == nil ? "checkmark" : "arrow.uturn.backward") { model.complete(item.id) }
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
            WorkspaceSearch(placeholder: model.section == "笔记" ? "搜索笔记" : "搜索待办",
                            query: $filters.query, findShortcut: true)
                .frame(minWidth: 94, maxWidth: 192)
            Menu {
                Button("导入 Markdown 或 JSON…", action: model.importFile)
                Button("导出 JSON") { model.export(markdown: false) }
                Button("导出 Markdown") { model.export(markdown: true) }
            } label: { Image(systemName: "square.and.arrow.up") }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(HandworkGhostIconButtonStyle())
            .fixedSize().accessibilityLabel("导入与导出").help("导入与导出")
            Button(action: newItem) { Label("新建", systemImage: "plus") }
                .buttonStyle(HandworkPrimaryButtonStyle()).fixedSize()
                .accessibilityLabel("新增").keyboardShortcut("n")
        }
        .padding(.horizontal, 13).padding(.vertical, 8)
        .background(HandworkStyle.surface).disabled(model.editingNote != nil)
    }

    private var filterMenu: some View {
        Menu {
            if model.section == "笔记" {
                Picker("排序", selection: $noteSort) {
                    Text("最近修改").tag("最近修改")
                    Text("标题").tag("标题")
                }
                Divider()
            } else if model.section == "待办" {
                Picker("时间", selection: $filters.schedule) {
                    ForEach(["全部时间", "今天", "未安排"], id: \.self) { Text($0).tag($0) }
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
            let title = filters.tag.map { "#" + $0 }
                ?? (model.section == "待办" ? filters.priority?.shortLabel : nil)
                ?? (model.section == "待办" && filters.schedule != "全部时间" ? filters.schedule : "筛选")
            ViewThatFits(in: .horizontal) {
                Label(title, systemImage: "line.3.horizontal.decrease").fixedSize()
                Image(systemName: "line.3.horizontal.decrease")
            }
            .font(HandworkStyle.caption).padding(.horizontal, 4)
            .foregroundStyle(filters.tag != nil || filters.schedule != "全部时间" || filters.priority != nil ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
        .accessibilityLabel("按标签筛选").help("筛选与排序")
    }

    private var quickEntry: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.field)
        return HStack(spacing: 6) {
            Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(HandworkStyle.inkAccent).accessibilityHidden(true)
            TextField("快速添加待办", text: $quickTitle)
                .textFieldStyle(.plain).font(HandworkStyle.bodyFont)
                .focused($adding).onSubmit(quickAdd).accessibilityHint("输入标题，按回车保存")
            Button(action: quickAdd) { Image(systemName: "return") }
                .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.mini)
                .disabled(quickTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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

    private func timelineHeader(count: Int) -> some View {
        TimelineView(.everyMinute) { context in
            let progress = DeskDay.progress(on: context.date, in: model.items)
            HStack(spacing: 0) {
                Text("时间轴").font(HandworkStyle.sectionTitle).fixedSize().accessibilityAddTraits(.isHeader)
                if progress.total > 0 {
                    let cleared = progress.completed == progress.total
                    HandworkBadge(text: cleared ? "今日已清" : "今日 \(progress.completed)/\(progress.total)",
                                  icon: cleared ? "checkmark" : nil, tone: .accent)
                        .padding(.leading, 5).layoutPriority(1)
                        .accessibilityLabel("今日待办，共 \(progress.total) 项，已完成 \(progress.completed) 项")
                } else {
                    HandworkBadge(text: String(count)).padding(.leading, 5)
                }
                Spacer(minLength: 3)
                Button { showPriorityColors = true } label: {
                    Image(systemName: "paintpalette").font(.system(size: 11.5, weight: .medium))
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
    }

    private func sidebar(rows: [DeskItem], days: [DeskDay], ordered: [DeskItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if model.section == "待办" {
                    timelineHeader(count: rows.count)
                } else {
                    HandworkSectionHeader(title: model.section == "笔记" ? "笔记本" : "完成记录", count: rows.count) { filterMenu }
                }
            }
            .padding(.leading, 13).padding(.trailing, 9).padding(.top, 10).padding(.bottom, 8)
            if model.section == "待办" { quickEntry }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        if model.section == "笔记" {
                            ForEach(rows) { row($0, ordered: ordered, draggable: false) }
                        } else {
                            let canDrag = model.section == "待办"
                            ForEach(days) { day in
                                TimelineView(.periodic(from: .now, by: 60)) { context in
                                    HStack(spacing: 7) {
                                        Circle().strokeBorder(HandworkStyle.accent, lineWidth: 1.5)
                                            .background(day.id == nil ? .clear : HandworkStyle.softAccent, in: Circle())
                                            .frame(width: 8, height: 8).accessibilityHidden(true)
                                        Text(day.title(today: context.date))
                                            .font(HandworkStyle.caption.weight(.semibold)).monospacedDigit()
                                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                                            .foregroundStyle(HandworkStyle.inkAccent)
                                        HandworkDivider()
                                    }
                                    .padding(.horizontal, 6).padding(.top, 9).padding(.bottom, 3)
                                    .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                                }
                                ForEach(day.items) { row($0, ordered: ordered, draggable: canDrag) }
                            }
                        }
                    }
                    .coordinateSpace(name: "deskTodoSidebar")
                    .padding(.horizontal, 7).padding(.bottom, 10)
                }
                .focusable().focusEffectDisabled().focused($browsing)
                .onMoveCommand { direction in
                    guard direction == .up || direction == .down, !ordered.isEmpty else { return }
                    let index = ordered.firstIndex { $0.id == model.selection } ?? 0
                    let next = min(ordered.count - 1, max(0, index + (direction == .up ? -1 : 1)))
                    model.selection = ordered[next].id
                }
                .onChange(of: model.selection) { _, id in if let id { proxy.scrollTo(id) } }
                .onChange(of: ordered.map(\.id)) { _, ids in
                    todoDrag.pruneFrames(keeping: Set(ids))
                }
            }
        }
        .frame(minWidth: 175, idealWidth: 226, maxWidth: 258)
        .background(HandworkStyle.surfaceElevated).disabled(model.editingNote != nil)
    }

    private var emptyState: some View {
        let symbol = model.section == "笔记" ? "book.pages" : "calendar"
        let isFiltered = !filters.query.isEmpty || filters.tag != nil || (model.section == "待办" && (filters.schedule != "全部时间" || filters.priority != nil))
        return Group {
            if isFiltered {
                HandworkEmptyState(symbol: "magnifyingglass", title: model.section == "完成历史" ? "没有匹配的完成记录" : "没有匹配的记录",
                                   actionTitle: "清除筛选") {
                    filters = DeskLibraryFilters()
                }
            } else if model.section == "完成历史" {
                let hasTodos = model.items.contains { $0.kind == .todo }
                HandworkEmptyState(symbol: "checklist", title: "还没有完成记录", actionTitle: hasTodos ? "查看待办" : "添加待办") {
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
            Image(systemName: tone == .danger ? "exclamationmark.circle" : "checkmark.circle.fill")
                .foregroundStyle(tone.ink).accessibilityHidden(true)
            Text(verbatim: model.notice?.text ?? "待办已完成").font(HandworkStyle.caption)
                .textSelection(.enabled).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            if let id = model.undoID {
                Button("撤销完成") { model.complete(id) }.keyboardShortcut("z")
                    .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small).disabled(model.editingNote != nil)
            }
            Button { model.message = ""; model.undoID = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small).accessibilityLabel("关闭")
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(tone.fill, in: HandworkStyle.shape(HandworkStyle.Radius.field))
        .padding(.horizontal, 10).padding(.vertical, 5)
    }

    var body: some View {
        let rows = filtered
        let days = model.section == "笔记" ? [] : DeskDay.timeline(rows, history: model.section == "完成历史")
        let ordered = model.section == "笔记" ? rows : days.flatMap(\.items)
        VStack(spacing: 0) {
            toolbar
            HandworkDivider()
            HSplitView {
                sidebar(rows: rows, days: days, ordered: ordered)
                if let record = rows.first(where: { $0.id == model.selection }) {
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
        .onChange(of: model.section) { filters.tag = nil; filters.schedule = "全部时间"; filters.priority = nil }
        .onChange(of: ordered.map(\.id), initial: true) { _, ids in
            if !ids.contains(where: { $0 == model.selection }) { model.selection = ids.first }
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
                        .interactiveDismissDisabled()
                }
            }
        }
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
                    Image(systemName: item.completed != nil ? "checkmark.circle.fill" : (overCheck ? "checkmark.circle" : "circle"))
                        .font(.system(size: 16, weight: palette == nil ? .medium : .semibold))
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
                        Image(systemName: "pin.fill").font(.system(size: 9))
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
                ForEach(item.tags.prefix(2).indices, id: \.self) { index in
                    HandworkBadge(text: "#" + item.tags[index])
                }
                if item.tags.count > 2 { Text("+\(item.tags.count - 2)").fixedSize() }
                if !item.noteIDs.isEmpty { Label("\(item.noteIDs.count)", systemImage: "link").fixedSize() }
            }
            .font(HandworkStyle.micro).foregroundStyle(HandworkStyle.textSecondary)
        }
    }
}
