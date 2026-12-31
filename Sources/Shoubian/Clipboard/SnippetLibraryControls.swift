import SwiftUI
import UniformTypeIdentifiers

// 拖拽时仅传递本地引用，避免泄露包含密码或命令的片段原文。
private struct SnippetReference: Codable, Transferable {
    enum Kind: String, Codable { case group, snippet }
    let kind: Kind
    let id: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "com.tiwei.puar.snippet-reference"))
            .visibility(.ownProcess)
    }
}

struct SnippetRowDrop: ViewModifier {
    let item: ClipItem
    let controller: ClipboardController
    @State private var targeted = false

    func body(content: Content) -> some View {
        if let group = item.snippetGroupID {
            content
                .draggable(SnippetReference(kind: .snippet, id: item.id)) { HandworkIcon("bookmark", size: 14) }
                .dropDestination(for: SnippetReference.self) { refs, _ in
                    guard let ref = refs.first, ref.kind == .snippet else { return false }
                    controller.changeSnippets { try $0.place(ref.id, in: .snippets(in: group), at: item.id) }
                    return true
                } isTargeted: { targeted = $0 }
                .overlay { if targeted { RoundedRectangle(cornerRadius: 6).strokeBorder(HandworkStyle.accent).allowsHitTesting(false) } }
        } else { content }
    }
}

struct SnippetTransferMenu: View {
    @ObservedObject var controller: ClipboardController
    @State private var working = false
    @State private var notice: Notice?

    private struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    var body: some View {
        Menu {
            Button("从本机 Clipy 导入…") { performImport { try ClipySnippets.read() } }
            Button("从文件导入…", action: chooseImport)
            Divider()
            Button("导出全部片段…", action: chooseExport)
        } label: {
            HandworkLabel("导入导出", icon: "arrow-up-down")
        }
        .fixedSize().disabled(working)
        .alert(item: $notice) { notice in
            Alert(title: Text(verbatim: notice.title), message: Text(verbatim: notice.message),
                  dismissButton: .default(Text("好")))
        }
    }

    private func performImport(_ read: @escaping @Sendable () throws -> SnippetArchive) {
        working = true
        controller.changeSnippets({ try $0.importSnippets(read()) }) { result in
            working = false
            switch result {
            case .success(let imported): notice = Notice(title: "导入完成", message: imported.message)
            case .failure(let error): notice = Notice(title: "导入失败", message: error.localizedDescription)
            }
        }
    }

    private func chooseImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.prompt = "导入"
        panel.title = "导入轻拾片段"
        present(panel) { url in performImport { try SnippetArchive.read(from: url) } }
    }

    private func chooseExport() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "轻拾-常用片段.json"
        panel.canCreateDirectories = true
        panel.prompt = "导出"
        panel.message = "JSON 文件会以明文保存所有分组和片段正文。"
        present(panel) { url in
            working = true
            controller.changeSnippets({ try $0.snippetArchive().write(to: url) }) { result in
                working = false
                if case .failure(let error) = result { notice = Notice(title: "导出失败", message: error.localizedDescription) }
            }
        }
    }

    private func present(_ panel: NSSavePanel, choose: @escaping (URL) -> Void) {
        let finish: (NSApplication.ModalResponse) -> Void = { result in
            if result == .OK, let url = panel.url { choose(url) }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: finish) }
        else { panel.begin(completionHandler: finish) }
    }
}

struct SnippetSidebar: View {
    @ObservedObject var controller: ClipboardController
    @Binding var selection: UUID?
    @State private var form: GroupForm?
    @State private var removing: SnippetGroup?
    @State private var dropGroup: UUID?
    private var groups: [SnippetGroup] { controller.snippetLibrary.groups }

    private struct GroupForm: Identifiable {
        let id = UUID()
        var group: SnippetGroup? = nil
    }

    var body: some View {
        let counts = Dictionary(grouping: controller.snippets, by: \.snippetGroupID).mapValues(\.count)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("分组").font(HandworkStyle.rowTitle).foregroundStyle(HandworkStyle.textSecondary)
                Spacer()
                Button { form = GroupForm() } label: { HandworkIcon("plus", size: 13) }
                    .buttonStyle(HandworkGhostIconButtonStyle()).accessibilityLabel("新建分组").help("新建分组")
                Menu {
                    Button("按名称排列分组") { controller.changeSnippets { try $0.sortByName(.groups) } }
                        .disabled(groups.count < 2)
                    if let group = groups.first(where: { $0.id == selection }) {
                        Divider()
                        actions(for: group)
                    }
                } label: { HandworkIcon("ellipsis", size: 13).frame(width: 20, height: 22) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("分组选项").help("分组选项")
            }.padding(.horizontal, 7)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    row("全部片段", symbol: "layout-grid", count: controller.snippets.count, id: nil)
                    ForEach(groups) { group in
                        row(group.name, symbol: group.enabled ? "folder" : "eye-off",
                            count: counts[group.id, default: 0], id: group.id)
                            .contextMenu { actions(for: group) }
                            .draggable(SnippetReference(kind: .group, id: group.id)) { HandworkIcon("folder", size: 14) }
                            .dropDestination(for: SnippetReference.self) { refs, _ in
                                guard let ref = refs.first else { return false }
                                controller.changeSnippets { store in
                                    switch ref.kind {
                                    case .group: try store.place(ref.id, in: .groups, at: group.id)
                                    case .snippet: try store.place(ref.id, in: .snippets(in: group.id), at: nil)
                                    }
                                }
                                return true
                            } isTargeted: { over in
                                if over { dropGroup = group.id }
                                else if dropGroup == group.id { dropGroup = nil }
                            }
                            .overlay {
                                if dropGroup == group.id {
                                    RoundedRectangle(cornerRadius: 6).strokeBorder(HandworkStyle.accent).allowsHitTesting(false)
                                }
                            }
                    }
                }
            }
        }
        .padding(6).frame(width: 162)
        .onChange(of: groups.map(\.id)) {
            if let selection, !groups.contains(where: { $0.id == selection }) { self.selection = nil }
        }
        .sheet(item: $form) { form in
            SnippetGroupForm(group: form.group, controller: controller) { id in
                if let id { selection = id }
                self.form = nil
            }
        }
        .alert("删除「\(removing?.name ?? "")」分组？", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { group in
            Button("取消", role: .cancel) {}
            Button("删除分组", role: .destructive) {
                controller.changeSnippets { try $0.deleteSnippetGroup(group) }
            }
        } message: { group in Text("组内片段将移到「\(group.removalDestination)」。") }
    }

    private func row(_ name: String, symbol: String, count: Int, id: UUID?) -> some View {
        let selected = selection == id
        return Button { selection = id } label: {
            HStack(spacing: 6) {
                HandworkIcon(symbol, size: 13).frame(width: 15)
                Text(verbatim: name).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 1)
                Text(String(count)).font(HandworkStyle.micro).monospacedDigit()
            }.font(HandworkStyle.bodyFont)
            .foregroundStyle(selected ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
            .padding(.horizontal, 7).frame(height: 28)
            .background(selected ? HandworkStyle.softAccent : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(name).accessibilityLabel(name).accessibilityValue("\(count) 条片段")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func actions(for group: SnippetGroup) -> some View {
        Button("重命名分组…") { form = GroupForm(group: group) }
        Button("上移分组") { controller.changeSnippets { try $0.move(group.id, in: .groups, by: -1) } }
            .disabled(groups.first?.id == group.id)
        Button("下移分组") { controller.changeSnippets { try $0.move(group.id, in: .groups, by: 1) } }
            .disabled(groups.last?.id == group.id)
        Button("按名称排列组内片段") { controller.changeSnippets { try $0.sortByName(.snippets(in: group.id)) } }
        Divider()
        Button(group.enabled ? "在快捷面板隐藏分组" : "在快捷面板显示分组") {
            controller.changeSnippets { try $0.setSnippetEnabled(!group.enabled, id: group.id, group: true) }
        }
        Button("删除分组…", role: .destructive) { removing = group }
    }
}

private struct SnippetGroupForm: View {
    let group: SnippetGroup?
    let controller: ClipboardController
    let finish: (UUID?) -> Void
    @State private var name: String
    @State private var error = ""
    @State private var saving = false
    @FocusState private var focused: Bool

    init(group: SnippetGroup?, controller: ClipboardController, finish: @escaping (UUID?) -> Void) {
        self.group = group
        self.controller = controller
        self.finish = finish
        _name = State(initialValue: group?.name ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(group == nil ? "新建分组" : "重命名分组").font(.headline)
            TextField("分组名称", text: $name).focused($focused)
            if !error.isEmpty { Text(verbatim: error).foregroundStyle(HandworkStyle.dangerInk) }
            HStack {
                Spacer()
                Button("取消") { finish(nil) }.keyboardShortcut(.cancelAction)
                Button("保存", action: save).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(18).frame(width: 295).onAppear { focused = true }.disabled(saving)
    }

    private func save() {
        saving = true
        let name = name, group = group
        controller.changeSnippets({ store in
            if let group { try store.renameSnippetGroup(group.id, to: name); return group.id }
            return try store.createSnippetGroup(name)
        }) { result in
            saving = false
            switch result {
            case .success(let id): finish(id)
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }
}
