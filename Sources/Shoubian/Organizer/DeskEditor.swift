import SwiftUI
import UniformTypeIdentifiers

struct DeskEditor: View {
    @State var item: DeskItem
    @State var existing: Bool
    let model: OrganizerController
    var cancel: () -> Void
    var change: (DeskItem?, Bool) -> Void
    var didSave: ((DeskItem) -> Void)? = nil
    var selectOnSave = true
    @State private var showDiscard = false
    @State private var original: DeskItem?
    @State private var failure = ""
    @State private var conflict = false
    @State private var tagText = ""
    @State private var mode = NoteMode.markdown
    @State private var allowsSplit = false
    @State private var showTags = false
    @State private var showLinks = false
    @State private var showDate = false
    @State private var showPriorityColors = false
    @State private var selection: TextSelection?
    @State private var editorWindow = DeskEditorWindow.Reference()
    @FocusState private var focus: Field?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum Field { case title, body }
    private enum NoteMode: String, CaseIterable {
        case markdown = "Markdown", split = "分屏", preview = "预览"
    }

    private func save(copy: Bool) {
        do {
            let savedID: UUID
            if copy { savedID = try model.saveCopy(item) } else {
                try model.persist(item, existing: existing)
                savedID = item.id
            }
            if selectOnSave { model.selection = savedID }
            change(nil, existing)
            if let didSave, let saved = model.items.first(where: { $0.id == savedID }) { didSave(saved) }
            cancel()
        } catch {
            failure = error.localizedDescription
            conflict = error is DeskRevisionConflict
        }
    }

    private func discard() {
        change(nil, existing)
        cancel()
        if conflict { model.refreshItems() }
    }

    private var tagsTitle: String {
        guard let first = item.tags.first else { return "标签" }
        return "#" + first + (item.tags.count > 1 ? " +\(item.tags.count - 1)" : "")
    }

    private var activeBodyEditor: NSTextView? {
        guard let editor = editorWindow.anchor?.window?.firstResponder as? NSTextView,
              editor.isEditable, !editor.isFieldEditor, editor.string == item.body else { return nil }
        return editor
    }

    private func insert(_ text: String, suffix: String = "", placeholder: String = "") {
        let editor = activeBodyEditor
        let range: Range<String.Index>
        if let editor, let selected = Range(editor.selectedRange(), in: item.body) { range = selected }
        else if let selection, case .selection(let selected) = selection.indices { range = selected }
        else { range = item.body.endIndex..<item.body.endIndex }
        let previousSelection = NSRange(range, in: item.body)
        let selected = String(item.body[range])
        let value = text + (selected.isEmpty ? placeholder : selected) + suffix
        let nextSelection = selected.isEmpty && !placeholder.isEmpty
            ? NSRange(location: previousSelection.location + text.utf16.count, length: placeholder.utf16.count)
            : NSRange(location: previousSelection.location + value.utf16.count, length: 0)
        let manager = editor?.undoManager ?? editorWindow.anchor?.window?.undoManager
        editorWindow.undoManager = manager
        replace(range, with: value, selecting: nextSelection, undoSelection: previousSelection, manager: manager)
    }

    private func replace(_ range: Range<String.Index>, with value: String, selecting nextSelection: NSRange,
                         undoSelection: NSRange, manager: UndoManager?) {
        let previous = String(item.body[range])
        let insertedRange = NSRange(location: range.lowerBound.utf16Offset(in: item.body), length: value.utf16.count)
        manager?.registerUndo(withTarget: editorWindow) { [weak manager] reference in
            guard reference.anchor?.window != nil, let inserted = Range(insertedRange, in: item.body),
                  item.body[inserted] == value else { return }
            replace(inserted, with: previous, selecting: undoSelection, undoSelection: nextSelection, manager: manager)
        }
        item.body.replaceSubrange(range, with: value)
        focus = .body
        let newBody = item.body
        // 正文刷新后再选中占位文字，避免输入框将光标重置到文末。
        DispatchQueue.main.async {
            guard item.body == newBody else { return }
            if let next = Range(nextSelection, in: item.body) { self.selection = TextSelection(range: next) }
            activeBodyEditor?.setSelectedRange(nextSelection)
        }
    }

    private func addPicture(_ data: Data, name: String) {
        do {
            let key = try DeskMarkdown.addImage(data, to: &item)
            let alt = name.replacingOccurrences(of: "]", with: "\\]").replacingOccurrences(of: "\n", with: " ")
            insert("\n![\(alt)](\(key))\n")
        } catch { failure = error.localizedDescription }
    }

    private func choosePicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { addPicture(try DeskMarkdown.imageData(url), name: url.deletingPathExtension().lastPathComponent) }
        catch { failure = error.localizedDescription }
    }

    private func pastePicture() {
        let board = NSPasteboard.general
        if let url = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first {
            do { addPicture(try DeskMarkdown.imageData(url), name: url.deletingPathExtension().lastPathComponent) }
            catch { failure = error.localizedDescription }
        } else if let data = board.data(forType: .png) ?? board.data(forType: .tiff) {
            addPicture(data, name: "剪贴板图片")
        } else { failure = "剪贴板里没有图片。" }
    }

    private var canSave: Bool { !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            TextField("标题", text: $item.title)
                .font(.system(size: 22, weight: .semibold)).textFieldStyle(.plain).focused($focus, equals: .title)
            DeskPillFlow {
                if item.kind == .todo {
                    DeskPill(title: item.scheduled?.formatted(date: .abbreviated, time: .shortened) ?? "安排时间",
                             icon: "calendar", accented: item.scheduled != nil) { showDate = true }
                        .popover(isPresented: $showDate) { DeskSchedule(date: $item.scheduled) { showDate = false } }
                    TodoPriorityMenuButton(
                        priority: item.priority,
                        compact: false,
                        rowHovered: true,
                        onSelect: { priority in
                            item.priority = priority
                            item.sortOrder = nil
                        },
                        onCustomize: { showPriorityColors = true }
                    )
                    .popover(isPresented: $showPriorityColors) {
                        TodoPriorityColorEditor(compact: true)
                            .background(HandworkStyle.surface)
                    }
                }
                DeskPill(title: tagsTitle,
                         icon: "tag", accented: !item.tags.isEmpty) { showTags = true }
                    .help(item.tags.isEmpty ? "添加标签" : item.tags.joined(separator: "、"))
                    .popover(isPresented: $showTags) { tagControls }
                if item.kind == .todo {
                    DeskPill(title: item.noteIDs.isEmpty ? "关联笔记" : "关联笔记 · \(item.noteIDs.count)",
                             icon: "link", accented: !item.noteIDs.isEmpty) { showLinks = true }
                        .popover(isPresented: $showLinks) {
                            DeskNoteChooser(notes: model.items.filter { $0.kind == .note }, ids: $item.noteIDs)
                                .padding(12).frame(width: 250)
                        }
                }
            }.fixedSize(horizontal: false, vertical: true)
            HandworkDivider()
            if item.kind == .note {
                markdownToolbar
                notePanes
            } else {
                bodyEditor
            }
            if !failure.isEmpty { HandworkStatusBanner(tone: .danger, message: failure) }
            HandworkDivider()
            HStack(spacing: 7) {
                DeskWordCount(markdown: item.body)
                Spacer(minLength: 0)
                Button("取消") {
                    if let original, item != original { showDiscard = true }
                    else { discard() }
                }
                .buttonStyle(HandworkSecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button(conflict ? "保存为副本" : "保存") { save(copy: conflict) }
                    .buttonStyle(HandworkPrimaryButtonStyle()).keyboardShortcut(.defaultAction).disabled(!canSave)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).frame(minHeight: 215).foregroundStyle(HandworkStyle.textPrimary)
        .onGeometryChange(for: Bool.self) { $0.size.width >= 540 } action: { wide in
            allowsSplit = wide
            if !wide && mode == .split { mode = .markdown }
        }
        .background(HandworkStyle.surface).tint(HandworkStyle.accent)
        .background {
            DeskEditorWindow(reference: editorWindow).frame(width: 0, height: 0).accessibilityHidden(true)
            Button("保存修改") { save(copy: conflict) }
                .keyboardShortcut("s").disabled(!canSave).frame(width: 0, height: 0)
                .opacity(0).accessibilityHidden(true)
        }
        .alert("放弃未保存的修改？", isPresented: $showDiscard) {
            Button("继续编辑", role: .cancel) {}
            Button("放弃修改", role: .destructive, action: discard)
        }
        .onAppear {
            guard original == nil else { return }
            original = item
            tagText = item.tags.joined(separator: " ")
            focus = existing && item.kind == .note ? .body : .title
        }
        .onChange(of: item) { _, value in change(value == original ? nil : value, existing) }
        .onDisappear {
            editorWindow.undoManager?.removeAllActions(withTarget: editorWindow)
            change(nil, existing)
        }
    }

    private func formatButton(_ title: String, symbol: String, shortcut: KeyEquivalent? = nil,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .keyboardShortcut(shortcut.map { KeyboardShortcut($0) })
            .accessibilityLabel(title)
            .help(shortcut.map { "\(title)（⌘\(String($0.character).uppercased())）" } ?? title)
    }

    private var notePanes: some View {
        HStack(spacing: 0) {
            if mode != .preview {
                bodyEditor
                    .padding(.trailing, mode == .split ? 8 : 0)
                    .frame(minWidth: 0, maxWidth: .infinity)
            }
            if mode == .split { HandworkDivider(vertical: true) }
            if mode != .markdown {
                ScrollView {
                    DeskReadingView(item: item)
                        .padding(.leading, mode == .split ? 12 : 0).padding(.vertical, 3)
                }
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .accessibilityLabel("笔记预览")
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: mode)
    }

    private var availableModes: [NoteMode] { allowsSplit ? NoteMode.allCases : [.markdown, .preview] }

    private func cycleMode() {
        let modes = availableModes
        if let index = modes.firstIndex(of: mode) { mode = modes[(index + 1) % modes.count] }
    }

    private var markdownToolbar: some View {
        DeskPillFlow {
            HandworkSegmentedPicker(options: availableModes.map { .init(value: $0, title: $0.rawValue) },
                                    selection: $mode, title: "笔记模式")
                .fixedSize()
                .help("切换笔记模式（⌘⇧P）")
                .background {
                    Button("切换笔记模式", action: cycleMode)
                        .keyboardShortcut("p", modifiers: [.command, .shift])
                        .frame(width: 0, height: 0).opacity(0).focusable(false).accessibilityHidden(true)
                }
            if mode != .preview {
                HStack(spacing: 2) {
                    formatButton("小标题", symbol: "h.square") { insert("## ", placeholder: "标题") }
                    formatButton("粗体", symbol: "bold", shortcut: "b") { insert("**", suffix: "**", placeholder: "文字") }
                    formatButton("斜体", symbol: "italic", shortcut: "i") { insert("*", suffix: "*", placeholder: "文字") }
                    formatButton("列表", symbol: "list.bullet") { insert("- ", placeholder: "列表项") }
                    formatButton("引用", symbol: "text.quote") { insert("> ", placeholder: "引用") }
                    formatButton("行内代码", symbol: "chevron.left.forwardslash.chevron.right", shortcut: "e") {
                        insert("`", suffix: "`", placeholder: "代码")
                    }
                    .contextMenu {
                        Button("插入代码块") { insert("\n```\n", suffix: "\n```\n", placeholder: "代码") }
                    }
                    .help("行内代码（⌘E），右键可插入代码块")
                    Menu {
                        Button("选择图片…", action: choosePicture)
                        Button("从剪贴板插入", action: pastePicture)
                    } label: { Image(systemName: "photo.badge.plus") }
                    .help("插入图片").accessibilityLabel("插入图片")
                }
                .fixedSize().frame(minHeight: 32)
            }
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
        .onChange(of: mode) { if mode != .preview && focus != .title { focus = .body } }
    }

    private var bodyEditor: some View {
        TextEditor(text: $item.body, selection: $selection)
            .font(item.kind == .note ? .system(size: 13, design: .monospaced) : HandworkStyle.bodyFont)
            .lineSpacing(4).focused($focus, equals: .body).scrollContentBackground(.hidden)
            .accessibilityLabel("正文")
            .onKeyPress(keys: ["v"], phases: .down) { press in
                guard item.kind == .note, press.modifiers == .command,
                      NSPasteboard.general.availableType(from: [.png, .tiff]) != nil else { return .ignored }
                pastePicture()
                return .handled
            }
    }

    private var tagControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("标签，用空格或逗号分隔", text: $tagText)
                .onChange(of: tagText) { item.tags = DeskItem.parseTags(tagText) }
                .onSubmit { showTags = false }
            let available = Array(Set(model.items.flatMap(\.tags))).sorted().filter { tag in
                !item.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
            }
            if !available.isEmpty {
                ScrollView {
                    DeskPillFlow {
                        ForEach(available, id: \.self) { tag in
                            DeskPill(title: "#" + tag) { tagText = (item.tags + [tag]).joined(separator: " ") }
                        }
                    }
                }.frame(maxHeight: 105)
            }
        }.padding(12).frame(width: 240).background(HandworkStyle.surface)
    }
}

private struct DeskEditorWindow: NSViewRepresentable {
    final class Reference {
        weak var anchor: NSView?
        weak var undoManager: UndoManager?
    }
    let reference: Reference

    func makeNSView(context: Context) -> NSView {
        let anchor = NSView()
        reference.anchor = anchor
        return anchor
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

struct DeskNoteChooser: View {
    let notes: [DeskItem]
    @Binding var ids: [UUID]
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            WorkspaceSearch(placeholder: "查找笔记", query: $search)
            let results = notes.filter { $0.matches(search) }
            if results.isEmpty {
                HandworkEmptyState(symbol: "doc.text.magnifyingglass", title: notes.isEmpty ? "还没有可关联的笔记" : "没有匹配的笔记")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        ForEach(results) { note in
                            Toggle(note.title, isOn: Binding(get: { ids.contains(note.id) }, set: { on in
                                ids.removeAll { $0 == note.id }
                                if on { ids.append(note.id) }
                            }))
                            .toggleStyle(.checkbox).lineLimit(2)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 2)
                }.frame(maxHeight: 180)
            }
        }.tint(HandworkStyle.accent)
    }
}

struct DeskSchedule: View {
    @Binding var date: Date?
    var title = "计划时间"
    var allowsRemoval = true
    let close: () -> Void
    @State private var choice = Date()

    private enum Shortcut: String, CaseIterable {
        case today = "今天", tomorrow = "明天", nextMonday = "下周一"

        func day(from now: Date, calendar: Calendar) -> Date {
            let days: Int
            switch self {
            case .today: days = 0
            case .tomorrow: days = 1
            case .nextMonday:
                let weekday = calendar.component(.weekday, from: now)
                days = (2 - weekday + 6) % 7 + 1
            }
            return calendar.date(byAdding: .day, value: days, to: now) ?? now
        }
    }

    private func select(_ shortcut: Shortcut) {
        let calendar = Calendar.current
        let day = shortcut.day(from: .now, calendar: calendar)
        date = calendar.date(bySettingHour: calendar.component(.hour, from: choice),
                             minute: calendar.component(.minute, from: choice), second: 0, of: day) ?? day
        close()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: title).font(HandworkStyle.cardTitle).accessibilityAddTraits(.isHeader)
            DatePicker(title, selection: $choice).labelsHidden().datePickerStyle(.stepperField)
                .monospacedDigit()
            HStack(spacing: 5) {
                ForEach(Shortcut.allCases, id: \.self) { shortcut in
                    DeskPill(title: shortcut.rawValue, accented: true) { select(shortcut) }
                }
            }
            HandworkDivider()
            HStack {
                if date != nil, allowsRemoval {
                    Button("移除计划时间") { date = nil; close() }
                        .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                }
                Spacer(minLength: 4)
                Button("确定") { date = choice; close() }.buttonStyle(HandworkPrimaryButtonStyle())
            }
        }
        .padding(14).frame(width: 270).background(HandworkStyle.surface).tint(HandworkStyle.accent)
        .onAppear { choice = date ?? .now }
    }
}
