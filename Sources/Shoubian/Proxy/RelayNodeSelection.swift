import SwiftUI

struct RelayNodePicker: View {
    let nodes: [RelayNode]
    var latencies: [String: RelayProbeOutcome] = [:]
    let add: ([String]) -> Void
    @State private var query = ""
    @State private var usesRegex = false
    @State private var selected = Set<String>()
    @State private var hoveredID: String?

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
            HandworkSectionHeader(title: "可选节点", count: visible.count, subtitle: "点右侧 + 直接加入，也可多选批量加入")
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(HandworkStyle.textTertiary)
                    .accessibilityHidden(true)
                TextField(usesRegex ? "正则筛选节点名称" : "搜索名称、地区或协议", text: $query)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(HandworkStyle.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .help("清空搜索")
                }
                Button { usesRegex.toggle() } label: {
                    Text(".*").font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(usesRegex ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(usesRegex ? HandworkStyle.softAccent : .clear, in: HandworkStyle.shape(4))
                }.buttonStyle(.plain).accessibilityLabel("正则筛选").accessibilityValue(usesRegex ? "开启" : "关闭")
                 .help("按正则表达式筛选节点名称")
            }.relayInput()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(visible) { node in
                        let isSelected = selected.contains(node.id)
                        let isHovered = hoveredID == node.id
                        let shape = HandworkStyle.shape(HandworkStyle.Radius.small)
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
                        .background(isSelected ? HandworkStyle.softAccent : (isHovered ? HandworkStyle.canvas : Color.clear), in: shape)
                        .overlay {
                            if isSelected {
                                shape.strokeBorder(HandworkStyle.accent.opacity(0.45)).allowsHitTesting(false)
                            }
                        }
                        .contentShape(shape)
                        .onHover { hovering in
                            hoveredID = hovering ? node.id : (hoveredID == node.id ? nil : hoveredID)
                        }
                        .onTapGesture(count: 2) {
                            add([node.id])
                        }
                        .onTapGesture {
                            if isSelected { selected.remove(node.id) } else { selected.insert(node.id) }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .accessibilityLabel("可选节点列表")
            .relaySelection($selected, ids: ids)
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
                Button(selected.count == ids.count && !ids.isEmpty ? "取消全选" : "全选") {
                    if selected.count == ids.count { selected.removeAll() } else { selected = Set(ids) }
                }.disabled(ids.isEmpty)
                if !selected.isEmpty {
                    Button("加入所选 (\(selected.count))") { add(ids.filter(selected.contains)) }
                        .buttonStyle(HandworkPrimaryButtonStyle())
                } else {
                    Spacer(minLength: 0)
                    Button(query.isEmpty ? "全部加入" : "加入全部匹配 (\(ids.count))") { add(ids) }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        .disabled(ids.isEmpty)
                }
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
            Button(selected.count == ids.count && !ids.isEmpty ? "取消全选" : "全选") {
                if selected.count == ids.count { selected.removeAll() } else { selected = Set(ids) }
            }
            .buttonStyle(HandworkSecondaryButtonStyle()).disabled(ids.isEmpty)
            moveButton(.up)
            moveButton(.down)
            if allowsRemoval {
                Button { ids.removeAll(where: selected.contains) } label: { Label("移出所选", systemImage: "minus.circle") }
                    .help("移出所选").disabled(selected.isEmpty)
                Spacer(minLength: 0)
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
