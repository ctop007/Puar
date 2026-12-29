import AVFoundation
import AVKit
import PhotosUI
import SwiftUI
import UIKit
import PuarShared

/// 原生待办清单页（支持 1-3 档优先级配色、排序、计划时间、勾选完成与关联 Markdown 笔记跳转）。
struct TodoTabView: View {
    @Bindable var viewModel: PuarMobileViewModel
    @State private var filterMode: Int = 0 // 0:进行中 1:全部 2:已完成 3:1档 4:2档 5:3档
    @State private var editingTodo: SyncDeskRecord?

    private var allTodos: [SyncDeskRecord] {
        viewModel.activeDeskRecords
            .filter { $0.kind == SyncDeskRecord.kindTodo }
            .sorted(by: SyncDeskRecord.compareTodos)
    }

    private var allNotes: [SyncDeskRecord] {
        viewModel.activeDeskRecords.filter { $0.kind == SyncDeskRecord.kindNote }
    }

    private var filteredTodos: [SyncDeskRecord] {
        switch filterMode {
        case 0: return allTodos.filter { $0.completed == nil }
        case 2: return allTodos.filter { $0.completed != nil }
        case 3: return allTodos.filter { $0.priority == TodoPriority.high.rawValue && $0.completed == nil }
        case 4: return allTodos.filter { $0.priority == TodoPriority.medium.rawValue && $0.completed == nil }
        case 5: return allTodos.filter { $0.priority == TodoPriority.low.rawValue && $0.completed == nil }
        default: return allTodos
        }
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("待办清单")
                                .font(.system(size: 19, weight: .bold))
                                .foregroundStyle(HandworkTheme.inkPrimary)
                            Text("进行中 \(allTodos.filter { $0.completed == nil }.count) 项 · 已完成 \(allTodos.filter { $0.completed != nil }.count) 项")
                                .font(.system(size: 12))
                                .foregroundStyle(HandworkTheme.inkSecondary)
                        }
                        Spacer()
                        Button {
                            Task { await viewModel.syncNotesNow(silent: false) }
                        } label: {
                            HStack(spacing: 4) {
                                if viewModel.isSyncingNotes {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                }
                                Text("双向同步")
                            }
                            .font(.system(size: 12.5, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .tint(HandworkTheme.pineAccent)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach([(0, "进行中"), (1, "全部"), (3, "1档 · 高优"), (4, "2档 · 中优"), (5, "3档 · 低优"), (2, "已完成")], id: \.0) { code, label in
                                Button {
                                    filterMode = code
                                } label: {
                                    Text(label)
                                        .font(.system(size: 12.5, weight: filterMode == code ? .bold : .medium))
                                        .foregroundStyle(filterMode == code ? Color.white : HandworkTheme.inkPrimary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(
                                            filterMode == code ? HandworkTheme.pineAccent : HandworkTheme.cardSurface,
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if filteredTodos.isEmpty {
                        HandworkCard {
                            Text("当前筛选下暂无待办事项，轻点右下角「+」新建支持 1-3 档优先级与关联笔记的待办。")
                                .font(.system(size: 13))
                                .foregroundStyle(HandworkTheme.inkSecondary)
                        }
                    } else {
                        ForEach(filteredTodos) { todo in
                            todoRowCard(todo)
                        }
                    }
                }
                .padding(16)
            }

            Button {
                let now = Int64(Date().timeIntervalSince1970 * 1000)
                editingTodo = SyncDeskRecord(
                    kind: SyncDeskRecord.kindTodo,
                    title: "",
                    created: now,
                    updated: now,
                    priority: TodoPriority.high.rawValue
                )
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 52, height: 52)
                    .background(HandworkTheme.pineAccent, in: Circle())
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
            }
            .padding(20)
        }
        .background(HandworkTheme.canvasBackground)
        .sheet(item: $editingTodo) { todo in
            TodoEditorSheet(
                initial: todo,
                availableNotes: allNotes,
                onSave: { updated in
                    viewModel.saveDeskRecord(updated)
                    editingTodo = nil
                },
                onDelete: { id in
                    viewModel.softDeleteDeskRecord(id: id)
                    editingTodo = nil
                }
            )
        }
    }

    private func todoRowCard(_ todo: SyncDeskRecord) -> some View {
        let priority = TodoPriority(rawValue: todo.priority) ?? .none
        let pColors = HandworkTheme.priorityColors(for: priority)
        let isDone = todo.completed != nil
        let linkedNotes = allNotes.filter { todo.noteIDs.contains($0.id) }

        return HandworkCard(
            background: isDone ? HandworkTheme.cardSurface : pColors.rowTint,
            border: isDone ? HandworkTheme.cardBorder : pColors.borderColor,
            padding: 13
        ) {
            HStack(alignment: .top, spacing: 10) {
                Button {
                    viewModel.toggleTodoCompleted(todo)
                } label: {
                    Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 21))
                        .foregroundStyle(isDone ? HandworkTheme.pineAccent : pColors.badgeInk)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        if priority != .none {
                            HandworkBadge(
                                text: priority.shortLabel,
                                background: pColors.badgeFill,
                                foreground: pColors.badgeInk
                            )
                        }
                        Text(todo.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(isDone ? HandworkTheme.inkSecondary : HandworkTheme.inkPrimary)
                            .strikethrough(isDone)
                    }

                    if !todo.body.isEmpty {
                        Text(todo.body)
                            .font(.system(size: 12.5))
                            .foregroundStyle(HandworkTheme.inkSecondary)
                            .lineLimit(2)
                    }

                    HStack(spacing: 6) {
                        if let scheduled = todo.scheduled {
                            HandworkBadge(
                                text: "计划 · \(Self.formatTimestamp(scheduled))",
                                background: HandworkTheme.subtleSurface,
                                foreground: HandworkTheme.inkSecondary
                            )
                        }
                        ForEach(linkedNotes) { note in
                            Button {
                                viewModel.jumpToNoteId = note.id
                                viewModel.selectedMainTab = 2
                            } label: {
                                HandworkBadge(text: "笔记 · \(note.title)")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    editingTodo = todo
                }

                if !isDone {
                    VStack(spacing: 6) {
                        Button { viewModel.adjustTodoOrder(todo, delta: -1.0) } label: {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(HandworkTheme.inkSecondary)
                        }
                        Button { viewModel.adjustTodoOrder(todo, delta: 1.0) } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(HandworkTheme.inkSecondary)
                        }
                    }
                }
            }
        }
    }

    fileprivate static func formatTimestamp(_ millis: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(millis) / 1000.0)
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

private struct TodoEditorSheet: View {
    let initial: SyncDeskRecord
    let availableNotes: [SyncDeskRecord]
    let onSave: (SyncDeskRecord) -> Void
    let onDelete: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var title: String = ""
    @State private var bodyText: String = ""
    @State private var priority: TodoPriority = .high
    @State private var hasSchedule: Bool = false
    @State private var scheduleDate: Date = Date().addingTimeInterval(3600)
    @State private var linkedIds: Set<String> = []

    var body: some View {
        NavigationStack {
            Form {
                Section("待办内容") {
                    TextField("待办事项标题", text: $title)
                    TextField("备注说明（可选）", text: $bodyText, axis: .vertical)
                        .lineLimit(2...5)
                }

                Section("优先级档位（1-3 档颜色梯度）") {
                    Picker("优先级", selection: $priority) {
                        Text("1档 · 高优先级").tag(TodoPriority.high)
                        Text("2档 · 中优先级").tag(TodoPriority.medium)
                        Text("3档 · 低优先级").tag(TodoPriority.low)
                        Text("无优先级").tag(TodoPriority.none)
                    }
                    .pickerStyle(.segmented)
                }

                Section("计划时间") {
                    Toggle("设置计划提醒时间", isOn: $hasSchedule)
                    if hasSchedule {
                        DatePicker("时间", selection: $scheduleDate)
                    }
                }

                if !availableNotes.isEmpty {
                    Section("关联 Markdown 笔记") {
                        ForEach(availableNotes) { note in
                            Button {
                                if linkedIds.contains(note.id) {
                                    linkedIds.remove(note.id)
                                } else {
                                    linkedIds.insert(note.id)
                                }
                            } label: {
                                HStack {
                                    Text(note.title)
                                        .foregroundStyle(Color.primary)
                                    Spacer()
                                    if linkedIds.contains(note.id) {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(HandworkTheme.pineAccent)
                                    }
                                }
                            }
                        }
                    }
                }

                if !initial.title.isEmpty {
                    Section {
                        Button("删除此待办", role: .destructive) {
                            onDelete(initial.id)
                        }
                    }
                }
            }
            .navigationTitle(initial.title.isEmpty ? "新建待办" : "编辑待办")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        var copy = initial
                        copy.title = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "新待办事项" : title
                        copy.body = bodyText
                        copy.priority = priority.rawValue
                        copy.scheduled = hasSchedule ? Int64(scheduleDate.timeIntervalSince1970 * 1000) : nil
                        copy.noteIDs = Array(linkedIds)
                        copy.updated = Int64(Date().timeIntervalSince1970 * 1000)
                        onSave(copy)
                    }
                    .fontWeight(.bold)
                }
            }
            .onAppear {
                title = initial.title
                bodyText = initial.body
                priority = TodoPriority(rawValue: initial.priority) ?? .none
                if let ms = initial.scheduled {
                    hasSchedule = true
                    scheduleDate = Date(timeIntervalSince1970: TimeInterval(ms) / 1000.0)
                }
                linkedIds = Set(initial.noteIDs)
            }
        }
    }
}

/// 原生 Markdown 笔记 + 本地目录图床（`NotesVault/`）主界面。
struct NotesTabView: View {
    @Bindable var viewModel: PuarMobileViewModel
    @State private var searchQuery: String = ""
    @State private var selectedTag: String?
    @State private var activeNoteId: String?

    private var allNotes: [SyncDeskRecord] {
        viewModel.activeDeskRecords
            .filter { $0.kind == SyncDeskRecord.kindNote }
            .sorted { lhs, rhs in
                if lhs.pinned != rhs.pinned { return lhs.pinned && !rhs.pinned }
                return lhs.updated > rhs.updated
            }
    }

    private var allTags: [String] {
        Array(Set(allNotes.flatMap(\.tags))).sorted()
    }

    private var filteredNotes: [SyncDeskRecord] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allNotes.filter { note in
            let tagMatch = (selectedTag == nil) || note.tags.contains(selectedTag!)
            let qMatch = q.isEmpty ||
                note.title.lowercased().contains(q) ||
                note.body.lowercased().contains(q) ||
                note.tags.contains(where: { $0.lowercased().contains(q) })
            return tagMatch && qMatch
        }
    }

    var body: some View {
        Group {
            if let noteId = activeNoteId,
               let activeNote = allNotes.first(where: { $0.id == noteId }) {
                MarkdownNoteEditorAndReaderView(
                    note: activeNote,
                    viewModel: viewModel,
                    onBack: { activeNoteId = nil }
                )
            } else {
                noteListView
            }
        }
        .onChange(of: viewModel.jumpToNoteId) { _, targetId in
            if let targetId {
                activeNoteId = targetId
                viewModel.jumpToNoteId = nil
            }
        }
        .onAppear {
            if let targetId = viewModel.jumpToNoteId {
                activeNoteId = targetId
                viewModel.jumpToNoteId = nil
            }
        }
    }

    private var noteListView: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Markdown 笔记")
                                .font(.system(size: 19, weight: .bold))
                                .foregroundStyle(HandworkTheme.inkPrimary)
                            Text("本地目录图床 NotesVault/notes + media · 离线读写")
                                .font(.system(size: 11.5))
                                .foregroundStyle(HandworkTheme.inkSecondary)
                        }
                        Spacer()
                        Button {
                            Task { await viewModel.syncNotesNow(silent: false) }
                        } label: {
                            HStack(spacing: 4) {
                                if viewModel.isSyncingNotes {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                }
                                Text("双向同步")
                            }
                            .font(.system(size: 12.5, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .tint(HandworkTheme.pineAccent)
                    }

                    HStack {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(HandworkTheme.inkSecondary)
                        TextField("全文搜索标题、Markdown 正文或 #标签…", text: $searchQuery)
                            .font(.system(size: 14))
                    }
                    .padding(11)
                    .background(HandworkTheme.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(HandworkTheme.cardBorder, lineWidth: 1))

                    if !allTags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                tagChip(label: "全部标签", active: selectedTag == nil) {
                                    selectedTag = nil
                                }
                                ForEach(allTags, id: \.self) { tag in
                                    tagChip(label: "#\(tag)", active: selectedTag == tag) {
                                        selectedTag = (selectedTag == tag) ? nil : tag
                                    }
                                }
                            }
                        }
                    }

                    if filteredNotes.isEmpty {
                        HandworkCard {
                            Text("暂无匹配的 Markdown 笔记，点击右下角「+」新建一篇支持照片、视频与实时渲染的笔记。")
                                .font(.system(size: 13))
                                .foregroundStyle(HandworkTheme.inkSecondary)
                        }
                    } else {
                        ForEach(filteredNotes) { note in
                            HandworkCard(padding: 14) {
                                HStack {
                                    if note.pinned {
                                        HandworkBadge(text: "置顶")
                                    }
                                    Text(note.title)
                                        .font(.system(size: 15.5, weight: .bold))
                                        .foregroundStyle(HandworkTheme.inkPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                    Button {
                                        var copy = note
                                        copy.pinned.toggle()
                                        copy.updated = Int64(Date().timeIntervalSince1970 * 1000)
                                        viewModel.saveDeskRecord(copy)
                                    } label: {
                                        Image(systemName: note.pinned ? "pin.fill" : "pin")
                                            .font(.system(size: 14))
                                            .foregroundStyle(note.pinned ? HandworkTheme.pineAccent : HandworkTheme.inkSecondary)
                                    }
                                }
                                if !note.body.isEmpty {
                                    Text(note.body.replacingOccurrences(of: "\n", with: " "))
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(HandworkTheme.inkSecondary)
                                        .lineLimit(2)
                                        .padding(.top, 4)
                                }
                                HStack(spacing: 6) {
                                    Text(TodoTabView.formatTimestamp(note.updated))
                                        .font(.system(size: 11))
                                        .foregroundStyle(HandworkTheme.inkSecondary)
                                    if !note.mediaRefs.isEmpty {
                                        HandworkBadge(
                                            text: "图床 \(note.mediaRefs.count)",
                                            background: HandworkTheme.subtleSurface,
                                            foreground: HandworkTheme.inkSecondary
                                        )
                                    }
                                    ForEach(note.tags.prefix(3), id: \.self) { tag in
                                        HandworkBadge(text: "#\(tag)")
                                    }
                                }
                                .padding(.top, 8)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                activeNoteId = note.id
                            }
                        }
                    }
                }
                .padding(16)
            }

            Button {
                let now = Int64(Date().timeIntervalSince1970 * 1000)
                let fresh = SyncDeskRecord(
                    kind: SyncDeskRecord.kindNote,
                    title: "新笔记",
                    body: "",
                    created: now,
                    updated: now
                )
                viewModel.saveDeskRecord(fresh)
                activeNoteId = fresh.id
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 52, height: 52)
                    .background(HandworkTheme.pineAccent, in: Circle())
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
            }
            .padding(20)
        }
        .background(HandworkTheme.canvasBackground)
    }

    private func tagChip(label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12, weight: active ? .bold : .medium))
                .foregroundStyle(active ? Color.white : HandworkTheme.inkPrimary)
                .padding(.horizontal, 11)
                .padding(.vertical, 5.5)
                .background(active ? HandworkTheme.pineAccent : HandworkTheme.cardSurface, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// 单篇 Markdown 笔记编辑器与实时渲染阅读器（含拍照/录像、相册选图/选视频、原图双指缩放与原生 `VideoPlayer` 内联播放）。
private struct MarkdownNoteEditorAndReaderView: View {
    let note: SyncDeskRecord
    @Bindable var viewModel: PuarMobileViewModel
    let onBack: () -> Void

    @State private var title: String = ""
    @State private var bodyText: String = ""
    @State private var tagsInput: String = ""
    @State private var isPreviewMode: Bool = true
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var selectedVideoItem: PhotosPickerItem?
    @State private var showCameraCapture = false
    @State private var cameraCaptureVideo = false
    @State private var fullscreenImageURL: URL?

    var body: some View {
        VStack(spacing: 8) {
            // 顶部导航操作栏
            HStack {
                Button {
                    persistChanges()
                    onBack()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("保存返回")
                    }
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(HandworkTheme.pineAccent)
                }

                Spacer()

                Button {
                    persistChanges()
                    isPreviewMode.toggle()
                } label: {
                    Label(isPreviewMode ? "编辑源码" : "实时预览", systemImage: isPreviewMode ? "pencil" : "eye")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .tint(HandworkTheme.pineAccent)

                Button(role: .destructive) {
                    viewModel.softDeleteDeskRecord(id: note.id)
                    onBack()
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(HandworkTheme.dangerRed)
                        .padding(.leading, 6)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            if !isPreviewMode {
                editorSurface
            } else {
                renderedReaderSurface
            }
        }
        .background(HandworkTheme.canvasBackground)
        .onAppear {
            title = note.title
            bodyText = note.body
            tagsInput = note.tags.map { "#\($0)" }.joined(separator: " ")
            isPreviewMode = !note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            selectedPhotoItem = nil
            Task {
                if let temp = try? await item.loadTransferable(type: PickedMediaTempFile.self) {
                    defer { try? FileManager.default.removeItem(at: temp.fileURL) }
                    if let imported = try? viewModel.notesVault.importMediaFile(from: temp.fileURL, altLabel: "相册图片", isVideo: false) {
                        appendMarkdownSnippet(imported.markdown)
                    }
                }
            }
        }
        .onChange(of: selectedVideoItem) { _, item in
            guard let item else { return }
            selectedVideoItem = nil
            Task {
                if let temp = try? await item.loadTransferable(type: PickedMediaTempFile.self) {
                    defer { try? FileManager.default.removeItem(at: temp.fileURL) }
                    if let imported = try? viewModel.notesVault.importMediaFile(from: temp.fileURL, altLabel: "video", isVideo: true) {
                        appendMarkdownSnippet(imported.markdown)
                    }
                }
            }
        }
        .sheet(isPresented: $showCameraCapture) {
            CameraMediaPickerRepresentable(captureVideo: cameraCaptureVideo) { mediaResult in
                showCameraCapture = false
                switch mediaResult {
                case let .photo(image):
                    if let data = image.jpegData(compressionQuality: 0.88),
                       let imported = try? viewModel.notesVault.importMediaData(data, fileExtension: "jpg", altLabel: "拍照图片", isVideo: false) {
                        appendMarkdownSnippet(imported.markdown)
                    }
                case let .video(videoURL):
                    defer { try? FileManager.default.removeItem(at: videoURL) }
                    if let imported = try? viewModel.notesVault.importMediaFile(from: videoURL, altLabel: "video", isVideo: true) {
                        appendMarkdownSnippet(imported.markdown)
                    }
                case .cancelled:
                    break
                }
            }
        }
        .fullScreenCover(item: Binding(
            get: { fullscreenImageURL.map { IdentifiableURL(url: $0) } },
            set: { fullscreenImageURL = $0?.url }
        )) { wrapper in
            ZoomableOriginalImageModal(fileURL: wrapper.url) {
                fullscreenImageURL = nil
            }
        }
    }

    private var editorSurface: some View {
        VStack(spacing: 8) {
            // 快捷格式与拍照/录像/相册图床插入工具栏
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    formatButton("# 标题") { appendMarkdownSnippet("## 小节标题") }
                    formatButton("**粗体**") { bodyText += " **重点文字** " }
                    formatButton("- [ ] 清单") { appendMarkdownSnippet("- [ ] 待办子项") }
                    formatButton("代码块") { appendMarkdownSnippet("```swift\n// 示例代码\n```") }
                    formatButton("#标签") { bodyText += " #灵感 " }

                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        Label("插图", systemImage: "photo")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(HandworkTheme.pineSoft, in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(HandworkTheme.pineAccent)
                    }

                    PhotosPicker(selection: $selectedVideoItem, matching: .videos) {
                        Label("视频", systemImage: "film")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(HandworkTheme.pineSoft, in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(HandworkTheme.pineAccent)
                    }

                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button {
                            cameraCaptureVideo = false
                            showCameraCapture = true
                        } label: {
                            Image(systemName: "camera")
                                .padding(6)
                                .background(HandworkTheme.pineSoft, in: RoundedRectangle(cornerRadius: 8))
                                .foregroundStyle(HandworkTheme.pineAccent)
                        }
                        Button {
                            cameraCaptureVideo = true
                            showCameraCapture = true
                        } label: {
                            Image(systemName: "video")
                                .padding(6)
                                .background(HandworkTheme.pineSoft, in: RoundedRectangle(cornerRadius: 8))
                                .foregroundStyle(HandworkTheme.pineAccent)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }

            VStack(spacing: 8) {
                TextField("笔记标题", text: $title)
                    .font(.system(size: 17, weight: .bold))
                    .padding(11)
                    .background(HandworkTheme.cardSurface, in: RoundedRectangle(cornerRadius: 12))

                TextField("标签（如 #产品 #周记）", text: $tagsInput)
                    .font(.system(size: 13.5))
                    .padding(10)
                    .background(HandworkTheme.cardSurface, in: RoundedRectangle(cornerRadius: 12))

                TextEditor(text: $bodyText)
                    .font(.system(size: 14.5))
                    .padding(8)
                    .scrollContentBackground(.hidden)
                    .background(HandworkTheme.cardSurface, in: RoundedRectangle(cornerRadius: 14))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
    }

    private var renderedReaderSurface: some View {
        let blocks = MarkdownMediaParser.parseBlocks(bodyText)
        return ScrollView {
            HandworkCard {
                Text(title)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(HandworkTheme.inkPrimary)
                Text("NotesVault/notes/\(note.id).md")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(HandworkTheme.inkSecondary)
                    .padding(.top, 2)

                Divider().padding(.vertical, 12)

                if blocks.isEmpty {
                    Text("暂无正文内容，点击右上角「编辑源码」撰写 Markdown 或插入照片与视频。")
                        .font(.system(size: 13.5))
                        .foregroundStyle(HandworkTheme.inkSecondary)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                            renderBlock(block)
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder
    private func renderBlock(_ block: MarkdownBlock) -> some View {
        switch block {
        case let .heading(level, text):
            Text(text)
                .font(.system(size: level == 1 ? 20 : (level == 2 ? 17.5 : 15.5), weight: .bold))
                .foregroundStyle(HandworkTheme.inkPrimary)

        case let .paragraph(text):
            Text(text)
                .font(.system(size: 14.5))
                .lineSpacing(4)
                .foregroundStyle(HandworkTheme.inkPrimary)

        case let .bulletItem(text):
            HStack(alignment: .top, spacing: 6) {
                Text("•")
                    .fontWeight(.bold)
                    .foregroundStyle(HandworkTheme.pineAccent)
                Text(text)
                    .font(.system(size: 14.5))
                    .foregroundStyle(HandworkTheme.inkPrimary)
            }

        case let .taskItem(checked, text):
            HStack(spacing: 7) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(checked ? HandworkTheme.pineAccent : HandworkTheme.inkSecondary)
                Text(text)
                    .font(.system(size: 14.5))
                    .strikethrough(checked)
                    .foregroundStyle(checked ? HandworkTheme.inkSecondary : HandworkTheme.inkPrimary)
            }

        case let .quote(text):
            HStack(spacing: 10) {
                Rectangle()
                    .fill(HandworkTheme.pineAccent)
                    .frame(width: 3)
                Text(text)
                    .font(.system(size: 13.5))
                    .foregroundStyle(HandworkTheme.inkSecondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HandworkTheme.subtleSurface, in: RoundedRectangle(cornerRadius: 8))

        case let .codeBlock(language, code):
            VStack(alignment: .leading, spacing: 4) {
                if !language.isEmpty {
                    Text(language)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(HandworkTheme.pineAccent)
                }
                Text(code)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(HandworkTheme.inkPrimary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HandworkTheme.subtleSurface, in: RoundedRectangle(cornerRadius: 10))

        case .divider:
            Divider()

        case let .imageMedia(alt, _, fileName):
            if let url = viewModel.notesVault.resolveMediaFileURL(fileName),
               let data = try? Data(contentsOf: url),
               let uiImg = UIImage(data: data) {
                VStack(alignment: .leading, spacing: 5) {
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 210)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .onTapGesture { fullscreenImageURL = url }
                    Text("\(alt.isEmpty ? "本地图床图片" : alt) · 轻点查看全屏原图")
                        .font(.system(size: 11.5))
                        .foregroundStyle(HandworkTheme.inkSecondary)
                }
            } else {
                Text("图床图片待同步：\(fileName)（连接电脑后自动流式下载）")
                    .font(.system(size: 12.5))
                    .foregroundStyle(HandworkTheme.inkSecondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(HandworkTheme.subtleSurface, in: RoundedRectangle(cornerRadius: 10))
            }

        case let .videoMedia(_, _, fileName):
            if let url = viewModel.notesVault.resolveMediaFileURL(fileName),
               FileManager.default.fileExists(atPath: url.path) {
                VideoPlayer(player: AVPlayer(url: url))
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                Text("图床视频待同步：\(fileName)（连接电脑后自动流式下载）")
                    .font(.system(size: 12.5))
                    .foregroundStyle(HandworkTheme.inkSecondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(HandworkTheme.subtleSurface, in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func formatButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(HandworkTheme.inkPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(HandworkTheme.cardSurface, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private func appendMarkdownSnippet(_ snippet: String) {
        if bodyText.isEmpty || bodyText.hasSuffix("\n") {
            bodyText += "\(snippet)\n"
        } else {
            bodyText += "\n\n\(snippet)\n"
        }
        persistChanges()
    }

    private func persistChanges() {
        let manualTags = tagsInput
            .components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",")))
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "# ")) }
            .filter { !$0.isEmpty }
        var copy = note
        copy.title = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名笔记" : title
        copy.body = bodyText
        copy.tags = manualTags
        copy.updated = Int64(Date().timeIntervalSince1970 * 1000)
        viewModel.saveDeskRecord(copy)
    }
}

private struct IdentifiableURL: Identifiable {
    var id: String { url.absoluteString }
    let url: URL
}

/// 原图全屏双指缩放与平移查看器。
private struct ZoomableOriginalImageModal: View {
    let fileURL: URL
    let onClose: () -> Void

    @State private var currentScale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            if let data = try? Data(contentsOf: fileURL),
               let uiImg = UIImage(data: data) {
                Image(uiImage: uiImg)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(currentScale)
                    .offset(offset)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { val in
                                currentScale = min(5.0, max(1.0, lastScale * val))
                            }
                            .onEnded { _ in
                                lastScale = currentScale
                                if currentScale <= 1.01 { offset = .zero }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture()
                            .onChanged { value in
                                if currentScale > 1.02 {
                                    offset = value.translation
                                }
                            }
                    )
            }

            Button("关闭原图", action: onClose)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.2), in: Capsule())
                .padding(20)
        }
    }
}

/// 相机拍照或录制视频系统选择器封装。
private struct CameraMediaPickerRepresentable: UIViewControllerRepresentable {
    enum PickResult {
        case photo(UIImage)
        case video(URL)
        case cancelled
    }

    let captureVideo: Bool
    let onComplete: (PickResult) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onComplete: onComplete)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = captureVideo ? ["public.movie"] : ["public.image"]
        if captureVideo {
            picker.cameraCaptureMode = .video
            picker.videoQuality = .typeHigh
        }
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let onComplete: (PickResult) -> Void

        init(onComplete: @escaping (PickResult) -> Void) {
            self.onComplete = onComplete
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onComplete(.cancelled)
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let videoURL = info[.mediaURL] as? URL {
                let copyURL = FileManager.default.temporaryDirectory.appendingPathComponent("camera_\(UUID().uuidString).mov")
                try? FileManager.default.copyItem(at: videoURL, to: copyURL)
                onComplete(.video(copyURL))
                return
            }
            if let image = (info[.editedImage] ?? info[.originalImage]) as? UIImage {
                onComplete(.photo(image))
                return
            }
            onComplete(.cancelled)
        }
    }
}
