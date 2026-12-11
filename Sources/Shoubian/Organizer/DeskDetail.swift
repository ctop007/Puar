import SwiftUI

struct DeskDetail: View {
    let record: DeskItem
    @ObservedObject var model: OrganizerController
    let open: (DeskItem) -> Void
    let filterTag: (String) -> Void
    let didSave: (DeskItem) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var loaded: DeskItem?
    @State private var expanded = Set<UUID>()
    @State private var deleteHovered = false
    @State private var copiedAt: Date?
    @State private var showLinks = false
    @State private var showPriorityColors = false
    @State private var newTitle = ""
    @State private var linkDraft: [UUID] = []
    private var item: DeskItem { loaded ?? record }

    private func edit() {
        do {
            let current = try model.withPictures(record)
            loaded = current
            if record.kind == .note { model.editingNote = record.id }
            else { model.pendingEdit = current }
        } catch { model.message = error.localizedDescription }
    }

    var body: some View {
        Group {
            if model.editingNote == record.id {
                DeskEditor(item: item, existing: true, model: model, cancel: {
                    model.editingNote = nil
                    model.changeEditor(nil)
                }, change: model.changeEditor, didSave: didSave)
            } else {
                GeometryReader { geometry in
                    let compact = geometry.size.height < 340
                    ScrollView {
                        VStack(alignment: .leading, spacing: compact ? 7 : 12) {
                            header(compact: compact)
                            metadata
                            if !record.body.isEmpty { DeskReadingView(item: item) }
                            relationships
                        }
                        .padding(.horizontal, compact ? 14 : 20).padding(.vertical, compact ? 10 : 16)
                        .frame(maxWidth: 760, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
            }
        }
        .background(HandworkStyle.surface)
        .onChange(of: record.updated, initial: true) {
            copiedAt = nil
            do { loaded = try model.withPictures(record) } catch { model.message = error.localizedDescription }
        }
        .task(id: copiedAt) {
            guard copiedAt != nil else { return }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            copiedAt = nil
        }
    }

    private func copyMarkdown() {
        let markdown = DeskMarkdown.clipboardText(for: item)
        let board = NSPasteboard.general
        board.clearContents()
        guard board.setString(markdown, forType: .string) else {
            copiedAt = nil
            model.message = "未能复制笔记，请重试。"
            return
        }
        copiedAt = .now
    }

    private func header(compact: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(verbatim: record.title).font(.system(size: compact ? 19 : 23, weight: .semibold))
                .foregroundStyle(record.completed == nil ? HandworkStyle.textPrimary : HandworkStyle.textSecondary)
                .lineLimit(compact ? 1 : 2)
                .help(record.title).textSelection(.enabled).accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                Button(action: edit) { Image(systemName: "pencil") }.help("编辑").accessibilityLabel("编辑")
                if record.kind == .note {
                    Button(action: copyMarkdown) {
                        Image(systemName: copiedAt == nil ? "doc.on.doc" : "checkmark")
                            .foregroundStyle(copiedAt == nil ? HandworkStyle.textSecondary : HandworkStyle.inkAccent)
                    }
                    .help(copiedAt == nil ? "复制全文 Markdown" : "已复制全文")
                    .accessibilityLabel("复制 Markdown").accessibilityValue(copiedAt == nil ? "" : "已复制")
                    Button { model.export(markdown: true, note: record) } label: { Image(systemName: "square.and.arrow.up") }
                        .help("导出这篇笔记为 Markdown").accessibilityLabel("导出这篇笔记")
                }
                Button(role: .destructive) { model.delete(record) } label: {
                    Image(systemName: "trash").foregroundStyle(HandworkStyle.dangerInk)
                        .frame(width: 24, height: 24)
                        .background(deleteHovered ? HandworkStyle.dangerSoft : .clear,
                                    in: HandworkStyle.shape(HandworkStyle.Radius.button))
                }
                .onHover { deleteHovered = $0 }.help("删除").accessibilityLabel("删除")
            }
            .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small).fixedSize()
        }
    }

    private func dateBinding(_ field: WritableKeyPath<DeskItem, Date?>) -> Binding<Date?> {
        Binding(get: { record[keyPath: field] }, set: { date in
            model.updateRecord(record) { $0[keyPath: field] = date }
        })
    }

    private var metadata: some View {
        DeskPillFlow {
            if record.kind == .todo {
                if record.completed != nil {
                    DeskDetailDate(date: dateBinding(\.completed), isCompletion: true)
                    DeskPill(title: "恢复待办", icon: "arrow.uturn.backward") { model.complete(record.id) }
                }
                if record.completed == nil || record.scheduled != nil {
                    DeskDetailDate(date: dateBinding(\.scheduled))
                }
                if record.completed == nil {
                    TodoPriorityMenuButton(
                        priority: record.priority,
                        compact: false,
                        rowHovered: true,
                        onSelect: { priority in
                            _ = model.setPriority(record, to: priority)
                        },
                        onCustomize: { showPriorityColors = true }
                    )
                    .popover(isPresented: $showPriorityColors) {
                        TodoPriorityColorEditor(compact: true)
                            .background(HandworkStyle.surface)
                    }
                }
            } else {
                let updated = record.updated.formatted(.dateTime.month().day().hour().minute())
                HandworkBadge(text: updated, icon: "clock.arrow.circlepath")
                    .frame(minHeight: 23)
                    .help("更新时间：" + record.updated.formatted(date: .long, time: .shortened))
                    .accessibilityLabel("更新时间，" + updated)
                DeskWordCount(markdown: record.body, showsReadingTime: true).frame(minHeight: 23)
            }
            ForEach(record.tags.indices, id: \.self) { index in
                let tag = record.tags[index]
                DeskPill(title: "#" + tag, accented: true) { filterTag(tag) }.help("按标签筛选：" + tag)
            }
        }
    }

    @ViewBuilder private var relationships: some View {
        if record.kind == .todo {
            let linked = record.noteIDs.compactMap { id in model.items.first { $0.id == id && $0.kind == .note } }
            HandworkDivider().padding(.top, 4)
            HandworkSectionHeader(title: "关联笔记", count: linked.isEmpty ? nil : linked.count) {
                Button {
                    linkDraft = record.noteIDs
                    newTitle = ""
                    showLinks = true
                } label: { Image(systemName: "plus") }
                .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                .accessibilityLabel("添加关联笔记").help("添加关联笔记")
                .popover(isPresented: $showLinks) { linkControls }
            }
            ForEach(linked) { noteCard($0) }
        } else {
            let tasks = model.items.filter { $0.noteIDs.contains(record.id) }
            if !tasks.isEmpty {
                HandworkDivider().padding(.top, 4)
                HandworkSectionHeader(title: "关联待办", count: tasks.count)
                ForEach(tasks) { taskCard($0) }
            }
        }
    }

    private func toggle(_ id: UUID) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
        }
    }

    private func chevron(_ id: UUID) -> some View {
        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
            .foregroundStyle(HandworkStyle.textSecondary).rotationEffect(.degrees(expanded.contains(id) ? 90 : 0))
            .accessibilityHidden(true)
    }

    private func linkTitle(_ title: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
                .foregroundStyle(HandworkStyle.inkAccent).frame(width: 24, height: 24)
                .background(HandworkStyle.softAccent, in: HandworkStyle.shape(HandworkStyle.Radius.small))
                .accessibilityHidden(true)
            Text(verbatim: title).font(HandworkStyle.rowTitle).foregroundStyle(HandworkStyle.textPrimary)
                .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func noteCard(_ note: DeskItem) -> some View {
        HandworkCard(padding: 10) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Button { toggle(note.id) } label: {
                        HStack(spacing: 6) {
                            chevron(note.id)
                            linkTitle(note.title, icon: "doc.text")
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(note.title)
                    .accessibilityValue(expanded.contains(note.id) ? "已展开" : "已折叠")
                    if expanded.contains(note.id) {
                        DeskPill(title: "打开笔记", icon: "arrow.up.right", accented: true) { open(note) }
                            .fixedSize().transition(.opacity)
                    }
                }
                if expanded.contains(note.id), !note.body.isEmpty {
                    HandworkDivider()
                    LinkedReading(record: note, model: model).transition(.opacity)
                }
            }
        }
    }

    private func taskCard(_ task: DeskItem) -> some View {
        HandworkCard(padding: 10) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Button { open(task) } label: {
                        HStack(spacing: 6) {
                            linkTitle(task.title, icon: task.completed == nil ? "circle" : "checkmark.circle.fill")
                            Image(systemName: "arrow.up.right").font(HandworkStyle.caption)
                                .foregroundStyle(HandworkStyle.textSecondary).accessibilityHidden(true)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(task.title)
                    if !task.body.isEmpty {
                        Button { toggle(task.id) } label: { chevron(task.id) }
                            .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                            .accessibilityLabel("待办详情").accessibilityValue(expanded.contains(task.id) ? "已展开" : "已折叠")
                    }
                }
                if expanded.contains(task.id), !task.body.isEmpty {
                    HandworkDivider()
                    LinkedReading(record: task, model: model).transition(.opacity)
                }
            }
        }
    }

    private var linkControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            DeskNoteChooser(notes: model.items.filter { $0.kind == .note }, ids: $linkDraft)
            HStack {
                Spacer()
                Button("应用关联") {
                    if model.updateRecord(record, change: { $0.noteIDs = linkDraft }) { showLinks = false }
                }
                .buttonStyle(HandworkSecondaryButtonStyle()).disabled(linkDraft == record.noteIDs)
            }
            HandworkDivider()
            TextField("新笔记标题", text: $newTitle)
            Button("新建并打开笔记") {
                do {
                    let note = try model.createLinkedNote(title: newTitle, for: item)
                    showLinks = false
                    open(note)
                    model.editingNote = note.id
                } catch { model.message = error.localizedDescription }
            }
            .buttonStyle(HandworkPrimaryButtonStyle())
            .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || linkDraft != record.noteIDs)
        }
        .padding(14).frame(width: 270).background(HandworkStyle.surface).tint(HandworkStyle.accent)
    }
}

extension DeskMarkdown {
    static func clipboardText(for note: DeskItem) -> String {
        let title = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let heading = "# " + title
        guard !note.body.isEmpty else { return heading }
        let body = portableBody(note)

        // 只检查开头的标题及其下划线，保留正文原有的格式和缩进。
        var opening = [String]()
        note.body.enumerateLines { line, stop in
            if opening.isEmpty, line.allSatisfy(\.isWhitespace) { return }
            opening.append(line)
            stop = opening.count == 2
        }
        if opening.first == heading { return body }
        if let parsed = try? AttributedString(markdown: opening.joined(separator: "\n")),
           let intent = parsed.runs.first?.presentationIntent, intent.components.map(\.kind) == [.header(level: 1)] {
            let runs = parsed.runs.prefix { $0.presentationIntent == intent }
            let existingTitle = runs.map { String(parsed[$0.range].characters) }.joined()
            if existingTitle == title { return body }
        }
        return heading + "\n\n" + body
    }
}

private struct DeskDetailDate: View {
    @Binding var date: Date?
    var isCompletion = false
    @State private var showing = false

    var body: some View {
        let title = date.map { (isCompletion ? "完成于 " : "") + $0.formatted(date: .abbreviated, time: .shortened) }
        DeskPill(title: title ?? "安排时间", icon: isCompletion ? "checkmark.circle.fill" : "calendar", accented: true) {
            showing = true
        }
        .popover(isPresented: $showing) {
            DeskSchedule(date: $date, title: isCompletion ? "完成时间" : "计划时间", allowsRemoval: !isCompletion) { showing = false }
        }
    }
}

private struct LinkedReading: View {
    let record: DeskItem
    let model: OrganizerController
    @State private var loaded: DeskItem?

    var body: some View {
        DeskReadingView(item: loaded ?? record)
            .onChange(of: record.updated, initial: true) {
                do { loaded = try model.withPictures(record) } catch { model.message = error.localizedDescription }
            }
    }
}
