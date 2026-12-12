import SwiftUI

struct RelayNodePicker: View {
    let nodes: [RelayNode]
    var latencies: [String: RelayProbeOutcome] = [:]
    let add: ([String]) -> Void
    @State private var query = ""
    @State private var usesRegex = false
    @State private var selection = RelayNodeSelection()

    private var results: Result<[RelayNode], Error> {
        Result {
            guard !query.isEmpty else { return nodes }
            if usesRegex {
                let expression = try RelayNodeGroup.validatePattern(query)
                return nodes.filter { $0.matchesName(expression) }
            }
            let search = RelaySearch(query)
            return nodes.filter { search.matches($0) }
        }
    }

    var body: some View {
        let result = results
        let visible = (try? result.get()) ?? []
        let ids = visible.map(\.id)
        let chosen = selection.ordered(in: nodes)
        VStack(alignment: .leading, spacing: 8) {
            HandworkSectionHeader(title: "可选节点", count: visible.count)
            HStack(spacing: 4) {
                WorkspaceSearch(placeholder: usesRegex ? "正则筛选节点名称" : "搜索名称、地区或协议",
                                query: $query, findShortcut: true) {
                    if ids.count == 1 { add(ids) }
                }
                Button { usesRegex.toggle() } label: {
                    Text(".*").font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(usesRegex ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                        .frame(width: 30, height: 30)
                        .background(usesRegex ? HandworkStyle.softAccent : HandworkStyle.canvas, in: HandworkStyle.shape(8))
                }.buttonStyle(.plain).accessibilityLabel("正则筛选").accessibilityValue(usesRegex ? "开启" : "关闭")
                 .help("按正则表达式筛选节点名称")
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(visible) { node in
                        let isSelected = selection.selected.contains(node.id)
                        HStack(spacing: 6) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 13))
                                .foregroundStyle(isSelected ? HandworkStyle.accent : HandworkStyle.textTertiary)
                            Text(verbatim: node.name)
                                .font(HandworkStyle.bodyFont)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(node.name)
                            Spacer(minLength: 4)
                            RelayProtocolBadge(kind: node.kind)
                            if let ms = latencies[node.id]?.milliseconds {
                                Text("\(ms)ms")
                                    .font(HandworkStyle.micro.monospacedDigit())
                                    .foregroundStyle(ms < 120 ? HandworkStyle.inkAccent : (ms < 300 ? HandworkStyle.warningInk : HandworkStyle.dangerInk))
                                    .fixedSize()
                            }
                            Button { add([node.id]) } label: { Label("加入" + node.name, systemImage: "plus") }
                                .labelStyle(.iconOnly).buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small).help("加入节点")
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .modifier(RelaySelectionBackground(selected: isSelected))
                        .onTapGesture(count: 2) {
                            add([node.id])
                        }
                        .onTapGesture { selection.toggle(node.id) }
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 2)
            }
            .accessibilityLabel("可选节点列表")
            .onChange(of: nodes.map(\.id)) { _, available in
                selection.selected.formIntersection(available)
            }
            .onKeyPress(keys: ["a"], phases: .down) { press in
                guard press.modifiers == .command else { return .ignored }
                selection.selected.formUnion(ids)
                return .handled
            }
            .overlay {
                if case .failure(let error) = result {
                    Text(verbatim: error.localizedDescription).font(HandworkStyle.caption).foregroundStyle(HandworkStyle.dangerInk)
                } else if visible.isEmpty {
                    Text(nodes.isEmpty ? "所有节点都已在组内" : "没有匹配的节点")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                }
            }
            HandworkDivider()
            HStack(spacing: 6) {
                Button(selection.selected.isSuperset(of: ids) && !ids.isEmpty ? "取消全选" : "全选") {
                    selection.toggleAll(ids)
                }.disabled(ids.isEmpty)
                if !chosen.isEmpty && chosen.count > ids.filter(selection.selected.contains).count {
                    Button("清除选择") { selection.selected.removeAll() }
                }
                Spacer(minLength: 0)
                if !chosen.isEmpty {
                    Button("加入所选 (\(chosen.count))") { add(chosen) }
                        .buttonStyle(HandworkPrimaryButtonStyle())
                } else {
                    Button(query.isEmpty ? "全部加入" : "加入全部匹配 (\(ids.count))") { add(ids) }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        .disabled(ids.isEmpty)
                }
            }.buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
        }
    }
}

/// 悬停只刷新当前行，避免鼠标移动时重新计算整份列表的正则匹配结果。
struct RelaySelectionBackground: ViewModifier {
    let selected: Bool
    @State private var hovered = false

    func body(content: Content) -> some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.small)
        content
            .background(selected ? HandworkStyle.softAccent : (hovered ? HandworkStyle.canvas : Color.clear), in: shape)
            .overlay {
                if selected { shape.strokeBorder(HandworkStyle.accent.opacity(0.45)).allowsHitTesting(false) }
            }
            .contentShape(shape)
            .onHover { hovered = $0 }
    }
}

struct RelayPriorityTools: View {
    @Binding var ids: [String]
    @Binding var selected: Set<String>
    let allowsRemoval: Bool
    var showsClear = false

    var body: some View {
        HStack(spacing: 4) {
            Button(selected.count == ids.count && !ids.isEmpty ? "取消全选" : "全选") {
                if selected.count == ids.count { selected.removeAll() } else { selected = Set(ids) }
            }
            .buttonStyle(HandworkSecondaryButtonStyle()).disabled(ids.isEmpty)
            moveButton(.up)
            moveButton(.down)
            if allowsRemoval {
                Button { ids.removeAll(where: selected.contains) } label: { Label("移出所选", systemImage: "minus.circle") }
                    .help("移出所选").disabled(selected.isEmpty)
                if showsClear {
                    Spacer(minLength: 0)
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
