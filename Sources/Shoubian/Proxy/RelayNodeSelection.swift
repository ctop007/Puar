import SwiftUI

struct RelayNodePicker: View {
    let nodes: [RelayNode]
    let add: ([String]) -> Void
    @State private var query = ""
    @State private var usesRegex = false
    @State private var selected = Set<String>()

    private var results: Result<[RelayNode], Error> {
        Result {
            guard !query.isEmpty else { return nodes }
            if usesRegex {
                let expression = try RelayNodeGroup.validatePattern(query)
                return nodes.filter { $0.matchesName(expression) }
            }
            return nodes.filter {
                $0.name.localizedCaseInsensitiveContains(query) || $0.kind.localizedCaseInsensitiveContains(query) ||
                $0.region?.localizedCaseInsensitiveContains(query) == true
            }
        }
    }

    var body: some View {
        let result = results
        let visible = (try? result.get()) ?? []
        let ids = visible.map(\.id)
        VStack(alignment: .leading, spacing: 8) {
            HandworkSectionHeader(title: "可选节点", count: visible.count)
            HStack(spacing: 4) {
                TextField(usesRegex ? "正则筛选节点名称" : "搜索名称、地区或协议", text: $query)
                Button { usesRegex.toggle() } label: {
                    Text(".*").font(.system(.body, design: .monospaced).weight(.semibold))
                        .foregroundStyle(usesRegex ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                        .padding(.horizontal, 4)
                        .background(usesRegex ? HandworkStyle.softAccent : .clear, in: HandworkStyle.shape(4))
                }.buttonStyle(.plain).accessibilityLabel("正则筛选").accessibilityValue(usesRegex ? "开启" : "关闭")
                 .help("按正则表达式筛选节点名称")
            }.relayInput()
            List(selection: $selected) {
                ForEach(visible) { node in
                    HStack {
                        Text(verbatim: node.name).lineLimit(1).help(node.name)
                        Spacer(minLength: 2)
                        Button { add([node.id]) } label: { Label("加入" + node.name, systemImage: "plus") }
                            .labelStyle(.iconOnly).buttonStyle(HandworkGhostIconButtonStyle()).help("加入节点")
                    }.contentShape(Rectangle()).tag(node.id)
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .accessibilityLabel("可选节点列表")
            .relaySelection($selected, ids: ids)
            .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { selection in
                add(ids.filter(selection.contains))
            }
            .overlay {
                if case .failure(let error) = result {
                    Text(verbatim: error.localizedDescription).foregroundStyle(HandworkStyle.dangerInk)
                } else if visible.isEmpty {
                    Text(nodes.isEmpty ? "没有可加入的节点" : "没有匹配的节点").foregroundStyle(HandworkStyle.textSecondary)
                }
            }
            HandworkDivider()
            HStack(spacing: 6) {
                Button("全选") { selected = Set(ids) }.disabled(ids.isEmpty)
                Button("取消选择") { selected.removeAll() }.disabled(selected.isEmpty)
                Spacer(minLength: 0)
                Button("加入所选") { add(ids.filter(selected.contains)) }
                    .buttonStyle(HandworkPrimaryButtonStyle()).disabled(selected.isEmpty)
            }.buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
        }
    }
}

struct RelayPriorityTools: View {
    @Binding var ids: [String]
    @Binding var selected: Set<String>
    let allowsRemoval: Bool
    var showsClear = false

    var body: some View {
        HStack(spacing: 4) {
            Button("全选") { selected = Set(ids) }
                .buttonStyle(HandworkSecondaryButtonStyle()).disabled(ids.isEmpty)
            moveButton(.up)
            moveButton(.down)
            if allowsRemoval {
                Button { ids.removeAll(where: selected.contains) } label: { Label("移出所选", systemImage: "minus.circle") }
                    .help("移出所选").disabled(selected.isEmpty)
                if showsClear {
                    Button("清空") { ids = [] }.buttonStyle(HandworkSecondaryButtonStyle()).disabled(ids.isEmpty)
                }
            }
        }.buttonStyle(HandworkGhostIconButtonStyle()).labelStyle(.iconOnly).controlSize(.small)
    }

    private func moveButton(_ move: RelayPriorityMove) -> some View {
        let next = move.apply(to: ids, selected: selected)
        let title = move == .up ? "上移" : "下移"
        return Button { ids = next } label: { Label(title, systemImage: move == .up ? "arrow.up" : "arrow.down") }
            .keyboardShortcut(move == .up ? .upArrow : .downArrow, modifiers: .option)
            .help(title).disabled(next == ids)
    }
}

extension View {
    func relaySelection(_ selected: Binding<Set<String>>, ids: [String]) -> some View {
        onKeyPress(keys: ["a"], phases: .down) { press in
            guard press.modifiers == .command else { return .ignored }
            selected.wrappedValue = Set(ids)
            return .handled
        }.onChange(of: ids) { selected.wrappedValue.formIntersection(ids) }
    }
}
