import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class OrganizerController: NSObject, ObservableObject, NSWindowDelegate {
    @Published var items = [DeskItem]()
    struct Notice {
        let text: String
        let tone: HandworkTone
    }
    @Published private(set) var notice: Notice?
    var message: String {
        get { notice?.text ?? "" }
        set { notice = newValue.isEmpty ? nil : Notice(text: newValue, tone: .danger) }
    }
    @Published var section = "待办"
    // 两个入口属于同一个工作台。切页或收起工作台后仍能继续输入，不把未提交文字写入磁盘。
    @Published var quickTodo = ""
    var hasQuickTodo: Bool { !quickTodo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    @discardableResult
    func addQuickTodo(make: (String) -> DeskItem = { DeskItem(kind: .todo, title: $0) }) -> DeskItem? {
        let title = quickTodo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let item = make(title)
        guard save(item) else { return nil }
        quickTodo = ""
        return item
    }

    @Published var pendingEdit: DeskItem?
    // 编辑器保留打开时的版本。其他窗口刷新列表，甚至删除原文，都不应让草稿消失。
    @Published private(set) var editingRecord: DeskItem?
    var editingNote: UUID? {
        get { editingRecord?.id }
        set {
            guard let newValue else { editingRecord = nil; return }
            if let note = items.first(where: { $0.id == newValue && $0.kind == .note }) { beginEditing(note) }
        }
    }
    @Published var selection: DeskItem.ID?
    let revealRecord = PassthroughSubject<DeskItem, Never>()
    @Published var undoID: UUID?
    private var store: OrganizerStore?
    private let database: URL?
    init(database: URL? = nil) {
        self.database = database
        super.init()
        // 仅当为主应用默认数据库时绑定跨端同步引擎，避免隔离单元测试覆盖全局单例回调。
        if database == nil {
            wireNotesVaultSync()
        }
    }

    /// 绑定本地目录图床（NotesVault）与手机跨端双向增量同步桥接。
    func wireNotesVaultSync(engine: NotesVaultSyncEngine = .shared) {
        engine.readLocalItems = { [weak self] in
            if Thread.isMainThread {
                return MainActor.assumeIsolated {
                    guard let self else { return [] }
                    self.openStore()
                    return (try? self.store?.items(includeImages: true)) ?? []
                }
            }
            return DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    guard let self else { return [] }
                    self.openStore()
                    return (try? self.store?.items(includeImages: true)) ?? []
                }
            }
        }
        engine.applySyncedChanges = { [weak self] upserts, deletions in
            let applyOnMain: @MainActor () -> Void = { [weak self] in
                guard let self else { return }
                self.openStore()
                guard let store = self.store else { return }
                var changed = false
                for id in deletions {
                    try? store.remove(id)
                    changed = true
                }
                for item in upserts {
                    try? store.save(item)
                    changed = true
                }
                if changed {
                    try? self.reload(mirrorVault: false)
                }
            }
            if Thread.isMainThread {
                MainActor.assumeIsolated { applyOnMain() }
            } else {
                DispatchQueue.main.async { applyOnMain() }
            }
        }
    }

    /// 在访达中打开本地 Markdown 笔记与图床目录（`NotesVault`）。
    func openNotesVaultInFinder() {
        let engine = NotesVaultSyncEngine.shared
        engine.ensureDirectories()
        if let fullItems = try? store?.items(includeImages: true) {
            engine.mirrorLocalItemsToVault(fullItems)
        }
        NSWorkspace.shared.open(engine.vaultDirectory)
    }
    private var window: NSWindow?
    private final class Draft {
        let window: NSWindow
        let onClose: () -> Void
        var edited: DeskItem?
        init(window: NSWindow, onClose: @escaping () -> Void) {
            self.window = window
            self.onClose = onClose
        }
    }
    private var drafts = [Draft]()
    private var editedItem: DeskItem?
    private var editingExisting = false
    func changeEditor(_ item: DeskItem?, existing: Bool = true) {
        editedItem = item
        editingExisting = existing
    }
    func beginEditing(_ record: DeskItem) {
        guard editingRecord == nil, pendingEdit == nil else { return }
        do {
            let current = try withPictures(record)
            selection = current.id
            if current.kind == .note { editingRecord = current }
            else { pendingEdit = current }
        } catch { message = error.localizedDescription }
    }
    private func confirmLeave(_ item: DeskItem?, existing: Bool) -> Bool {
        guard let item else { return true }
        let alert = NSAlert()
        alert.messageText = "要保留尚未保存的修改吗？"
        alert.addButton(withTitle: "继续编辑")
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "放弃修改")
        switch alert.runModal() {
        case .alertSecondButtonReturn:
            do { try persist(item, existing: existing); return true }
            catch {
                let issue = NSAlert()
                issue.messageText = error.localizedDescription
                issue.addButton(withTitle: "继续编辑")
                if error is DeskRevisionConflict { issue.addButton(withTitle: "保存为副本") }
                if issue.runModal() == .alertSecondButtonReturn {
                    do { try saveCopy(item); return true }
                    catch { message = error.localizedDescription }
                }
                return false
            }
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
    func canQuit() -> Bool {
        for draft in drafts.reversed() where draft.edited != nil {
            draft.window.makeKeyAndOrderFront(nil)
            guard confirmLeave(draft.edited, existing: false) else { return false }
            draft.window.close()
        }
        // 后面的传输等检查仍可能否决退出。已保存的编辑器不能继续持有旧版本。
        return editedItem == nil || canLeaveWorkspace()
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if let draft = drafts.first(where: { $0.window === sender }) {
            return confirmLeave(draft.edited, existing: false)
        }
        return canLeaveWorkspace()
    }
    func canLeaveWorkspace() -> Bool {
        guard confirmLeave(editedItem, existing: editingExisting) else { return false }
        editedItem = nil
        pendingEdit = nil
        editingNote = nil
        return true
    }
    @discardableResult func selectWorkspaceSection(_ name: String, selection requestedID: UUID? = nil) -> Bool {
        openStore()
        if section != name || (editingNote != nil && requestedID != nil && requestedID != selection) {
            guard canLeaveWorkspace() else { return false }
            section = name
        }
        if editingNote == nil && pendingEdit == nil { refreshItems() }
        if let requestedID, let item = items.first(where: { $0.id == requestedID }) {
            revealRecord.send(item)
            selection = item.id
        }
        return true
    }
    /// 按优先级与手动排序排列的全部未完成待办。
    var pendingTodos: [DeskItem] {
        items.filter { $0.kind == .todo && $0.completed == nil }.sorted(by: DeskItem.compareTodos)
    }

    /// 快捷展示的前 10 条未完成待办。
    var recent: [DeskItem] { Array(pendingTodos.prefix(10)) }
    func openStore() {
        guard store == nil else { return }
        do {
            let url = try database ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("Shoubian/organizer.sqlite")
            store = try OrganizerStore(url: url)
            try reload()
        } catch { message = error.localizedDescription }
    }
    private func reload(mirrorVault: Bool = true) throws {
        let refreshed = try store?.items(includeImages: false) ?? []
        // 撤销只针对刚完成的那一版。其他窗口更新、恢复或删除后不再保留失效的操作。
        if let id = undoID {
            let revision = items.first { $0.id == id }?.updated
            if !refreshed.contains(where: { $0.id == id && $0.completed != nil && $0.updated == revision }) {
                undoID = nil
            }
        }
        items = refreshed
        if mirrorVault, database == nil, let fullItems = try? store?.items(includeImages: true) {
            Task.detached(priority: .utility) {
                NotesVaultSyncEngine.shared.mirrorLocalItemsToVault(fullItems)
            }
        }
    }
    func withPictures(_ item: DeskItem) throws -> DeskItem {
        var loaded = item
        loaded.images = try store?.pictures(for: item.id)
        return loaded
    }
    func refreshItems() {
        do { try reload() } catch { message = error.localizedDescription }
    }
    func persist(_ item: DeskItem, existing: Bool) throws {
        openStore()
        guard let store else { throw DeskError("本机资料暂时无法打开。") }
        var updated = item
        updated.updated = Date()
        if existing, updated.images == nil { updated.images = try store.pictures(for: item.id) }
        updated.images = updated.images?.filter { updated.body.contains($0.key) }
        try store.save(updated, replacing: existing ? item.updated : nil)
        try reload()
    }
    @discardableResult func updateRecord(_ record: DeskItem, change: (inout DeskItem) -> Void) -> Bool {
        do {
            var updated = try withPictures(record)
            change(&updated)
            try persist(updated, existing: true)
            return true
        } catch { message = error.localizedDescription; refreshItems(); return false }
    }
    func createLinkedNote(title: String, for task: DeskItem) throws -> DeskItem {
        guard let store else { throw DeskError("本机资料暂时无法打开。") }
        let note = DeskItem(kind: .note, title: title.trimmingCharacters(in: .whitespacesAndNewlines))
        try store.createLinkedNote(note, for: withPictures(task))
        try reload()
        return note
    }
    @discardableResult func saveCopy(_ item: DeskItem) throws -> UUID {
        var copy = item
        copy.id = UUID()
        copy.created = Date()
        try persist(copy, existing: false)
        return copy.id
    }
    @discardableResult func save(_ item: DeskItem) -> Bool {
        openStore()
        do {
            try persist(item, existing: items.contains { $0.id == item.id })
            return true
        } catch { message = error.localizedDescription; return false }
    }
    func complete(_ id: UUID) {
        guard let record = items.first(where: { $0.id == id && $0.kind == .todo }) else { return }
        var item: DeskItem
        do { item = try withPictures(record) } catch { message = error.localizedDescription; return }
        item.completed = item.completed == nil ? Date() : nil
        if save(item) { undoID = item.completed == nil ? nil : id }
    }

    /// 设置待办优先级，并重置手动权重使其自动排入目标优先级档位顶部。
    @discardableResult func setPriority(_ record: DeskItem, to priority: TodoPriority) -> Bool {
        guard record.kind == .todo, record.priority != priority else { return true }
        return updateRecord(record) {
            $0.priority = priority
            $0.sortOrder = nil
        }
    }

    /// 手动拖动重排待办：跨优先级拖动时自动同步目标档位，确保优先级排序与拖放落点一致。
    @discardableResult func moveTodo(id draggedID: UUID, to targetID: UUID, in visibleList: [DeskItem],
                                     syncSchedule: Bool = false) -> Bool {
        guard draggedID != targetID,
              let fromIndex = visibleList.firstIndex(where: { $0.id == draggedID }),
              let toIndex = visibleList.firstIndex(where: { $0.id == targetID }) else { return false }
        openStore()
        guard let store else { message = "本机资料暂时无法打开。"; return false }
        let targetItem = visibleList[toIndex]
        let moved = visibleList[fromIndex]
        let adoptedPriority = targetItem.priority
        // 状态栏只展示前十条，搜索也会隐藏一部分任务。按完整目标档位确定落点，
        // 保留未显示任务的相对次序，防止它们在刷新时挤到刚拖动的任务前面。
        let pending = pendingTodos
        var reordered = pending.filter { $0.priority == adoptedPriority && $0.id != draggedID }
        guard pending.contains(where: { $0.id == draggedID && $0.updated == moved.updated }),
              let targetIndex = reordered.firstIndex(where: { $0.id == targetID && $0.updated == targetItem.updated })
        else {
            message = DeskRevisionConflict().localizedDescription
            refreshItems()
            return false
        }
        let scheduledPatch: Date??
        if syncSchedule {
            let calendar = Calendar.current
            let sameDay: Bool = {
                switch (moved.scheduled, targetItem.scheduled) {
                case (nil, nil): return true
                case let (a?, b?): return calendar.isDate(a, inSameDayAs: b)
                default: return false
                }
            }()
            if !sameDay {
                if let targetDate = targetItem.scheduled {
                    if let existing = moved.scheduled {
                        let hour = calendar.component(.hour, from: existing)
                        let minute = calendar.component(.minute, from: existing)
                        scheduledPatch = .some(calendar.date(bySettingHour: hour, minute: minute, second: 0, of: targetDate) ?? targetDate)
                    } else {
                        scheduledPatch = .some(targetDate)
                    }
                } else {
                    scheduledPatch = .some(nil)
                }
            } else {
                scheduledPatch = nil
            }
        } else {
            scheduledPatch = nil
        }
        reordered.insert(moved, at: targetIndex + (fromIndex < toIndex ? 1 : 0))
        let patches = reordered.enumerated().map { index, item in
            TodoReorderPatch(
                id: item.id,
                expectedRevision: item.updated,
                priority: item.id == draggedID ? adoptedPriority : item.priority,
                sortOrder: Double(index + 1) * 1000,
                scheduledUpdate: item.id == draggedID ? scheduledPatch : nil
            )
        }
        do {
            try store.reorderTodos(patches)
            try reload()
            return true
        } catch {
            message = error.localizedDescription
            refreshItems()
            return false
        }
    }
    func delete(_ item: DeskItem) {
        let alert = NSAlert()
        alert.messageText = "删除「" + item.title + "」？"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "删除")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        do {
            try store?.remove(item)
            if database == nil {
                NotesVaultSyncEngine.shared.recordLocalDeletion(id: item.id)
            }
            try reload()
        }
        catch { message = error.localizedDescription; refreshItems() }
    }
    func show(_ name: String = "待办") {
        guard selectWorkspaceSection(name) else { window?.makeKeyAndOrderFront(nil); return }
        if window == nil {
            let new = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 850, height: 570),
                               styleMask: [.titled,.closable,.miniaturizable,.resizable], backing: .buffered, defer: false)
            new.title = "待办与笔记"
            new.contentView = NSHostingView(rootView: DeskView(model: self))
            new.minSize = .init(width: 600, height: 380)
            new.isReleasedWhenClosed = false
            new.delegate = self
            new.setFrameAutosaveName("Organizer")
            window = new
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
    func draft(_ text: String, returnToCaller: @escaping () -> Void) {
        openStore()
        let new = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 320),
                           styleMask: [.titled,.closable,.resizable], backing: .buffered, defer: false)
        new.title = "从剪贴记录新建待办"
        new.contentMinSize = NSSize(width: 340, height: 240)
        new.isReleasedWhenClosed = false
        new.delegate = self
        // 连续从剪贴板新建时，每条内容有独立的输入和关闭回调，不会覆盖正在编辑的笔记。
        let draft = Draft(window: new, onClose: returnToCaller)
        new.contentView = NSHostingView(rootView: DeskEditor(item: splitTodoDraft(text), existing: false, model: self,
            cancel: { [weak new] in new?.close() }, change: { [weak draft] item, _ in draft?.edited = item },
            selectOnSave: false))
        new.center()
        if let previous = drafts.last?.window, let screen = previous.screen {
            let offset = previous.frame.offsetBy(dx: 22, dy: -22)
            if screen.visibleFrame.contains(offset) { new.setFrame(offset, display: false) }
        }
        drafts.append(draft)
        NSApp.activate(ignoringOtherApps: true)
        new.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let index = drafts.firstIndex(where: { $0.window === window }) else { return }
        let callback = drafts.remove(at: index).onClose
        DispatchQueue.main.async { callback() }
    }
    func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, DeskMarkdown.fileType, UTType(filenameExtension: "markdown") ?? .plainText]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        do {
            openStore()
            guard let store else { throw DeskError("本机资料暂时无法打开。") }
            let incoming = try panel.urls.flatMap { url -> [DeskItem] in
                if url.pathExtension.lowercased() == "json" {
                    return try JSONDecoder().decode(DeskArchive.self, from: Data(contentsOf: url)).checked()
                }
                return [try DeskMarkdown.read(url)]
            }
            let archive = DeskArchive(version: 2, items: incoming)
            let review = try store.preview(archive)
            let conflicts = review.filter { !$0.local.isEmpty }
            let alert = NSAlert()
            alert.messageText = "导入 \(review.count) 条待办与笔记？"
            var choice = DeskConflict.skip
            if !conflicts.isEmpty {
                alert.informativeText = "\(conflicts.count) 条记录与本机资料同名或使用相同编号。"
                let view = NSHostingView(rootView: DeskImportComparison(entries: conflicts) { choice = $0 })
                view.frame.size = view.fittingSize
                alert.accessoryView = view
            }
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "导入")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            let count = try store.apply(archive, conflict: choice, reviewed: review)
            try reload()
            notice = Notice(text: "已导入 \(count) 条。", tone: .accent)
        } catch { message = "无法导入。\(error.localizedDescription)" }
    }
    func export(markdown: Bool, note: DeskItem? = nil) {
        openStore()
        guard let store else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (note?.title.replacingOccurrences(of: "/", with: "-").prefix(100).description ?? "Puar 待办与笔记") + "." + (markdown ? "md" : "json")
        panel.allowedContentTypes = markdown ? [UTType(filenameExtension: "md") ?? .plainText] : [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.export(to: url, markdown: markdown, noteID: note?.id)
            message = ""
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch { message = "导出失败，可重新选择位置。\(error.localizedDescription)" }
    }
}

struct DeskPill: View {
    let title: String
    var icon: String? = nil
    var accented = false
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 10, weight: .medium)).accessibilityHidden(true)
                }
                Text(verbatim: title).lineLimit(1)
            }
            .font(HandworkStyle.caption.weight(.medium)).monospacedDigit()
            .foregroundStyle(accented || hovered ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
            .padding(.horizontal, 8).frame(minHeight: 23)
            .background(accented || hovered ? HandworkStyle.softAccent : HandworkStyle.surfaceElevated, in: Capsule())
            .overlay {
                Capsule().strokeBorder(hovered ? HandworkStyle.accent : HandworkStyle.stroke,
                                       lineWidth: HandworkStyle.hairline(scale)).allowsHitTesting(false)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
    }
}

struct DeskWordCount: View {
    let markdown: String
    var showsReadingTime = false
    @State private var count = 0

    var body: some View {
        let minutes = (count + 299) / 300
        HandworkBadge(text: showsReadingTime ? "\(count) 字 · 约 \(minutes) 分钟" : "\(count) 字",
                      icon: showsReadingTime ? "book" : "text.alignleft")
            .help(showsReadingTime ? "按每分钟 300 字估算阅读时间" : "统计正文中的非空白字符")
            .task(id: markdown) {
                let result = await Self.countCharacters(in: markdown)
                if !Task.isCancelled { count = result }
            }
    }

    private nonisolated static func countCharacters(in markdown: String) async -> Int {
        guard !Task.isCancelled else { return 0 }
        if let document = try? AttributedString(markdown: markdown) {
            return document.characters.count { !$0.isWhitespace }
        }
        return markdown.count { !$0.isWhitespace }
    }
}

struct DeskPillFlow: Layout {
    private let spacing: CGFloat = 5

    private func frames(for subviews: Subviews, width: CGFloat?) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        return subviews.map { view in
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if let width, x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            return frame
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let frames = frames(for: subviews, width: width)
        return CGSize(width: width ?? frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(for: subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }
}

private struct DeskImportComparison: View {
    let entries: [DeskImportEntry]
    let choose: (DeskConflict) -> Void
    @State private var choice = DeskConflict.skip

    private func detail(_ item: DeskItem) -> some View {
        let kind = item.kind == .note ? "笔记" : (item.completed == nil ? "待办" : "已完成")
        return VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: item.title).font(HandworkStyle.rowTitle)
            Text(kind + " · " + item.updated.formatted(date: .abbreviated, time: .standard))
                .font(HandworkStyle.caption).monospacedDigit().foregroundStyle(HandworkStyle.textSecondary)
            if !item.body.isEmpty { Text(item.body).textSelection(.enabled) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("已有记录").frame(maxWidth: .infinity, alignment: .leading)
                Text("导入文件").frame(maxWidth: .infinity, alignment: .leading)
            }.font(HandworkStyle.cardTitle)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(entries) { entry in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 6) { ForEach(entry.local) { detail($0) } }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            detail(entry.item)
                        }
                        HandworkDivider()
                    }
                }
            }.frame(height: entries.count == 1 ? 115 : 190)
            HandworkSegmentedPicker(options: DeskConflict.allCases.map { .init(value: $0, title: $0.rawValue) },
                                    selection: Binding(get: { choice }, set: { value in
                choice = value
                choose(value)
            }), title: "处理方式")
            if entries.contains(where: { $0.mergeTarget == nil }) {
                Text("采用较新记录时，无法唯一对应的项目会保留本机版本。").font(.callout)
            }
        }.frame(width: 430)
    }
}

