import SwiftUI

struct RelayRoutingSettings: View {
    @ObservedObject var model: ProxyController
    var showsHeading = true
    var openSubscriptions: (() -> Void)? = nil
    @State private var editor: RelayNodeGroup?
    @State private var deleting: RelayNodeGroup?

    var body: some View {
        HandworkCard {
            VStack(alignment: .leading, spacing: 12) {
                if showsHeading { HandworkSectionHeader(title: "智能路由") }
                HStack {
                    Text("当前节点组")
                    Spacer()
                    Picker("当前节点组", selection: Binding(get: { model.library.selectedGroupID }, set: model.selectGroup)) {
                        ForEach(model.library.groups) { group in Text(group.name).tag(group.id) }
                    }.labelsHidden().fixedSize()
                    Menu {
                        Button("新建节点组…") { editor = RelayNodeGroup(id: UUID(), name: "", nodeIDs: []) }
                        Divider()
                        ForEach(model.library.groups) { group in
                            Button("编辑「" + group.name + "」…") { editor = group }
                        }
                        if model.library.groups.count > 1 {
                            Divider()
                            Menu("删除节点组") {
                                ForEach(model.library.groups) { group in Button(group.name) { deleting = group } }
                            }
                        }
                    } label: { Label("管理节点组", systemImage: "slider.horizontal.3") }
                    .fixedSize()
                }
                .disabled(model.applying || model.starting)
                if model.library.sources.isEmpty {
                    Button("导入订阅…") {
                        model.page = "订阅"
                        openSubscriptions?()
                    }.buttonStyle(HandworkSecondaryButtonStyle())
                }
                HandworkDivider()
                secondsField("探测间隔", value: $model.probeInterval, range: 1...3600)
                secondsField("单节点测速超时", value: $model.probeTimeout, range: 1...30)
                secondsField("故障节点冻结时间", value: $model.freezeSeconds, range: 1...86400)
                HStack {
                    Text("首选节点恢复后自动切回")
                    Spacer()
                    Toggle("首选节点恢复后自动切回", isOn: $model.returnToPreferred)
                        .labelsHidden().toggleStyle(HandworkSwitchToggleStyle())
                }
            }.font(HandworkStyle.bodyFont)
        }
        .onAppear { model.load() }
        .sheet(item: $editor) { RelayGroupEditor(model: model, draft: $0) }
        .alert("删除「" + (deleting?.name ?? "") + "」？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("取消", role: .cancel) { }
            Button("删除", role: .destructive) { if let deleting { model.deleteGroup(deleting.id) }; deleting = nil }
        }
    }

    private func secondsField(_ title: String, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(title, value: Binding(get: { value.wrappedValue }, set: {
                value.wrappedValue = min(range.upperBound, max(range.lowerBound, $0))
            }), format: .number.grouping(.never))
                .multilineTextAlignment(.trailing).monospacedDigit().relayInput().frame(width: 72)
            Text("秒").foregroundStyle(.secondary)
        }
    }
}

struct RelayGroupEditor: View {
    @ObservedObject var model: ProxyController
    @State var draft: RelayNodeGroup
    @State private var selected = Set<String>()
    @State private var lastPattern = ""
    @State private var saveError: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let nodes = model.library.nodes
        let result = Result { try draft.matchedNodeIDs(in: nodes) }
        let ids = (try? result.get()) ?? []
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("节点组名称", text: $draft.name).relayInput()
                Spacer()
                HandworkSegmentedPicker(options: [.init(value: false, title: "手动编排"), .init(value: true, title: "正则动态匹配")],
                                        selection: mode, title: "编排模式").fixedSize()
            }
            if let pattern = Binding($draft.matchPattern) {
                patternFields(pattern, result: result, count: ids.count)
                priorities(ids, nodes: nodes)
            } else {
                let members = Set(ids)
                HStack(alignment: .top, spacing: 12) {
                    HandworkCard(padding: 12) {
                        RelayNodePicker(nodes: nodes.filter { !members.contains($0.id) }) { added in
                            draft.nodeIDs.append(contentsOf: added)
                            selected = Set(added)
                        }
                    }.frame(maxWidth: .infinity)
                    priorities(ids, nodes: nodes).frame(maxWidth: .infinity)
                }
            }
            HStack {
                if let saveError { Text(verbatim: saveError).font(HandworkStyle.caption).foregroundStyle(HandworkStyle.dangerInk) }
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(HandworkSecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button("保存") {
                    if model.saveGroup(draft) { dismiss() } else { saveError = model.status }
                }.buttonStyle(HandworkPrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                 .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                           (try? result.get()) == nil || model.starting || model.applying)
            }
        }.padding(18).frame(width: 680, height: 500).background(HandworkStyle.canvas)
         .onChange(of: draft) { saveError = nil }
    }

    private var mode: Binding<Bool> {
        Binding(get: { draft.matchPattern != nil }, set: { dynamic in
            guard dynamic != (draft.matchPattern != nil) else { return }
            if dynamic {
                draft.matchPattern = lastPattern
            } else {
                lastPattern = draft.matchPattern ?? ""
                if let matched = try? draft.matchedNodeIDs(in: model.library.nodes) { draft.nodeIDs = matched }
                draft.matchPattern = nil
            }
            selected.removeAll()
        })
    }

    private func patternFields(_ pattern: Binding<String>, result: Result<[String], Error>, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                TextField("按节点名称匹配，例如 日本|JP", text: pattern).relayInput()
                HandworkBadge(text: "命中 \(count) 个", tone: .accent)
            }
            HStack(spacing: 5) {
                ForEach(["新加坡|SG", "日本|JP", "香港|HK", "美国|US", "VLESS", "HY|Hysteria"], id: \.self) { preset in
                    Button(preset) {
                        let existing = pattern.wrappedValue
                        let alternatives = existing.split(separator: "|")
                        let additions = preset.split(separator: "|").filter { !alternatives.contains($0) }
                        guard !additions.isEmpty else { return }
                        let joiner = existing.isEmpty || existing.hasSuffix("|") ? "" : "|"
                        pattern.wrappedValue = existing + joiner + additions.joined(separator: "|")
                    }.buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                }
            }
            if case .failure(let error) = result {
                Text(verbatim: error.localizedDescription).font(HandworkStyle.caption).foregroundStyle(HandworkStyle.dangerInk)
            }
        }
    }

    private func priorities(_ ids: [String], nodes: [RelayNode]) -> some View {
        let names = Dictionary(nodes.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let manual = draft.matchPattern == nil
        let order = Binding(get: { ids }, set: { draft.nodeIDs = $0 })
        return HandworkCard(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HandworkSectionHeader(title: manual ? "组内优先级" : "命中节点优先级", count: manual ? ids.count : nil)
                List(selection: $selected) {
                    ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                        HStack(spacing: 6) {
                            Text(String(i + 1)).monospacedDigit().foregroundStyle(HandworkStyle.textSecondary)
                            Text(verbatim: names[id] ?? id).lineLimit(1).help(names[id] ?? id)
                            Spacer(minLength: 2)
                            if manual {
                                Button { draft.nodeIDs.removeAll { $0 == id } } label: {
                                    Label("移出" + (names[id] ?? id), systemImage: "xmark")
                                }.labelStyle(.iconOnly).buttonStyle(HandworkGhostIconButtonStyle()).help("移出节点")
                            }
                        }.contentShape(Rectangle()).tag(id)
                    }.onMove { order.wrappedValue.move(fromOffsets: $0, toOffset: $1) }
                }.listStyle(.plain).scrollContentBackground(.hidden)
                 .accessibilityLabel("组内优先级列表").relaySelection($selected, ids: ids)
                 .onDeleteCommand(perform: manual ? { draft.nodeIDs.removeAll(where: selected.contains) } : nil)
                HandworkDivider()
                RelayPriorityTools(ids: order, selected: $selected, allowsRemoval: manual, showsClear: manual)
            }
        }
    }
}
