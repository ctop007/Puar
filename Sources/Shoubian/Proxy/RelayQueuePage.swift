import SwiftUI

struct RelayQueuePage: View {
    @ObservedObject var model: ProxyController
    @State private var selected = Set<String>()
    @State private var adding = false
    @State private var editor: RelayNodeGroup?
    @State private var deletingGroup: RelayNodeGroup?
    @State private var search = ""
    @State private var reachableOnly = false

    private var queue: [String] {
        get { model.draftQueue ?? model.library.queue }
        nonmutating set { model.draftQueue = newValue }
    }
    private var editing: Bool { model.organizingQueue || model.draftQueue != nil }
    private var locked: Bool { model.starting || model.applying || model.readError }
    private var manual: Bool { model.library.selectedGroup?.matchPattern == nil }
    private var canAddNodes: Bool { queue.count < model.nodesByID.count }
    private var available: [RelayNode] {
        let queued = Set(queue)
        return model.library.nodes.filter { !queued.contains($0.id) }
    }
    private var hasMeasuredNodes: Bool {
        queue.contains { model.nodeLatencies[$0]?.milliseconds != nil }
    }

    var body: some View {
        let nodes = model.nodesByID
        let query = RelaySearch(search)
        let displayed: [(index: Int, node: RelayNode)] = queue.enumerated().compactMap { index, id in
            guard let node = nodes[id], query.matches(node) else { return nil }
            if reachableOnly, model.nodeLatencies[id]?.milliseconds == nil { return nil }
            return (index, node)
        }
        let order = RelayQueueOrder(queue: queue, visible: displayed.map(\.node.id))

        VStack(alignment: .leading, spacing: 10) {
            toolbar(order)
            if queue.isEmpty {
                HandworkCard {
                    if !manual {
                        HandworkEmptyState(symbol: "list.number", title: "没有节点命中当前正则",
                                           actionTitle: "编辑正则…") { editor = model.library.selectedGroup }
                    } else if !canAddNodes {
                        HandworkEmptyState(symbol: "list.number", title: "节点队列为空",
                                           actionTitle: "导入订阅或配置…") { model.page = "订阅" }
                    } else {
                        HandworkEmptyState(symbol: "list.number", title: "节点队列为空",
                                           actionTitle: "加入节点…") { adding = true }
                    }
                }
                Spacer(minLength: 0)
            } else if displayed.isEmpty {
                HandworkCard {
                    HandworkEmptyState(symbol: "magnifyingglass", title: "没有符合条件的节点",
                                       actionTitle: "清除筛选") {
                        search = ""
                        reachableOnly = false
                    }
                }
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(displayed.enumerated()), id: \.element.node.id) { offset, item in
                            queueRow(item.node, index: item.index, offset: offset, order: order)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .accessibilityLabel("节点队列列表")
                .onKeyPress(keys: ["a"], phases: .down) { press in
                    guard editing, press.modifiers == .command else { return .ignored }
                    selected = Set(order.visible)
                    return .handled
                }
                .onDeleteCommand(perform: editing && manual && !locked ? {
                    update(order, with: order.visible.filter { !selected.contains($0) })
                } : nil)
            }
        }
        .padding(.vertical, 2)
        .onChange(of: order.visible) { selected.formIntersection(order.visible) }
        .onChange(of: model.library.selectedGroupID, initial: true) {
            selected.removeAll()
            adding = false
            reachableOnly = false
            search = ""
        }
        .sheet(item: $editor) { RelayGroupEditor(model: model, draft: $0).handworkSlimScrollbars() }
        .alert("删除「" + (deletingGroup?.name ?? "") + "」？",
               isPresented: Binding(get: { deletingGroup != nil }, set: { if !$0 { deletingGroup = nil } })) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                if let deletingGroup { model.deleteGroup(deletingGroup.id) }
                deletingGroup = nil
            }
        }
    }

    private func toolbar(_ order: RelayQueueOrder) -> some View {
        HandworkCard(padding: 12) {
            VStack(alignment: .leading, spacing: 9) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) { groupControls; Spacer(minLength: 4); actionTools(order).fixedSize() }
                    VStack(alignment: .leading, spacing: 8) { groupControls; actionTools(order).fixedSize() }
                }
                .controlSize(.small)
                if !queue.isEmpty {
                    HStack(spacing: 8) {
                        WorkspaceSearch(placeholder: "搜索名称、地区或协议", query: $search, findShortcut: !adding)
                        if order.visible.count != queue.count {
                            HandworkBadge(text: "\(order.visible.count) / \(queue.count)").monospacedDigit()
                        }
                        if reachableOnly || hasMeasuredNodes {
                            Toggle("仅看可用", isOn: $reachableOnly)
                                .toggleStyle(HandworkSwitchToggleStyle()).controlSize(.small)
                                .font(HandworkStyle.caption).fixedSize()
                        }
                    }
                }
                if editing {
                    HandworkDivider()
                    HStack(spacing: 8) {
                        RelayPriorityTools(ids: Binding(get: { order.visible }, set: { update(order, with: $0) }),
                                           selected: $selected, allowsRemoval: manual)
                            .disabled(locked)
                        if !selected.isEmpty {
                            HandworkBadge(text: "已选 \(selected.count)", tone: .accent)
                        }
                        Spacer(minLength: 4)
                        if model.draftQueue != nil { HandworkBadge(text: "未保存", tone: .warning, dot: true) }
                        Button("保存") {
                            if model.saveQueueDraft() {
                                selected.removeAll()
                            }
                        }
                        .buttonStyle(HandworkPrimaryButtonStyle()).controlSize(.small)
                        .keyboardShortcut("s", modifiers: .command)
                        .disabled(model.draftQueue == nil || locked)
                    }
                }
            }
        }
    }

    private var sameRegionMissingNodes: [RelayNode] {
        guard manual, let groupName = model.library.selectedGroup?.name else { return [] }
        let regionPatterns: [(keywords: [String], pattern: String)] = [
            (["新加坡", "SG", "Singapore"], "新加坡|SG|Singapore"),
            (["日本", "JP", "东京", "大阪", "Japan"], "日本|JP|东京|大阪|Tokyo|Japan"),
            (["香港", "HK", "Hong"], "香港|HK|Hong\\s?Kong"),
            (["美国", "US", "United"], "美国|US|洛杉矶|硅谷|圣何塞|United\\s?States"),
            (["台湾", "台灣", "TW", "Taiwan"], "台湾|台灣|TW|台北|Taiwan"),
            (["韩国", "KR", "首尔", "Korea"], "韩国|KR|首尔|Korea")
        ]
        guard let matched = regionPatterns.first(where: { entry in
            entry.keywords.contains { groupName.localizedCaseInsensitiveContains($0) }
        }), let regex = try? NSRegularExpression(pattern: matched.pattern, options: .caseInsensitive) else {
            return []
        }
        return available.filter { $0.matchesName(regex) }
    }

    private func appendAvailableNodes(_ nodes: [RelayNode]) {
        guard !nodes.isEmpty, !locked else { return }
        var updated = queue
        updated.append(contentsOf: nodes.map(\.id))
        if editing {
            queue = updated
        } else {
            model.changeQueue(updated)
        }
    }

    private var groupControls: some View {
        HStack(spacing: 6) {
            Picker("节点组", selection: Binding(get: { model.library.selectedGroupID }, set: model.selectGroup)) {
                ForEach(model.library.groups) { group in
                    let pending = group.id != model.library.selectedGroupID && model.queueDraft(for: group) != nil
                    Text(verbatim: group.name + (pending ? " · 未保存" : "")).tag(group.id)
                }
            }
            .labelsHidden().frame(minWidth: 90, idealWidth: 105, maxWidth: 155, alignment: .leading)
            .help(model.library.selectedGroup?.name ?? "节点组")
            .disabled(locked)

            if let group = model.library.selectedGroup, let pattern = group.matchPattern {
                Button {
                    var draft = group
                    draft.nodeIDs = queue
                    editor = draft
                } label: {
                    HandworkBadge(text: "正则 · " + pattern, icon: "pencil", tone: .accent).frame(maxWidth: 180)
                }
                .buttonStyle(.plain)
                .help("编辑正则：" + pattern)
                .disabled(locked)
            }

            Menu {
                Button("新建节点组…") { editor = RelayNodeGroup(id: UUID(), name: "", nodeIDs: []) }
                if let current = model.library.selectedGroup {
                    Button("编辑「" + current.name + "」…") {
                        var draft = current
                        draft.nodeIDs = queue
                        editor = draft
                    }
                }
                if manual && canAddNodes {
                    Divider()
                    let regionMissing = sameRegionMissingNodes
                    if !regionMissing.isEmpty {
                        Button("补齐同地区新节点（+\(regionMissing.count)）") {
                            appendAvailableNodes(regionMissing)
                        }
                    }
                    Button("补齐全部未加入节点（+\(available.count)）") {
                        appendAvailableNodes(available)
                    }
                }
                if model.library.groups.count > 1, let current = model.library.selectedGroup {
                    Divider()
                    Button("删除「" + current.name + "」", role: .destructive) { deletingGroup = current }
                }
            } label: {
                HandworkIcon("sliders-horizontal", size: 13.5)
                    .frame(width: 24, height: 24)
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help("管理节点组").accessibilityLabel("管理节点组")
            .disabled(locked)
        }
    }

    private func actionTools(_ order: RelayQueueOrder) -> some View {
        HStack(spacing: 6) {
            Button {
                if model.probingAll {
                    model.cancelManualProbe()
                } else {
                    Task { await model.probeAllQueueNodes() }
                }
            } label: {
                HStack(spacing: 5) {
                    Group {
                        if model.probingAll { ProgressView().controlSize(.mini) }
                        else { HandworkIcon("gauge", size: 13) }
                    }.frame(width: 14, height: 14).accessibilityHidden(true)
                    if model.probingAll, model.probeTotal > 0 {
                        Text("测速 \(model.probeCompleted)/\(model.probeTotal)").monospacedDigit()
                    } else {
                        Text(model.probingAll ? "停止测速" : "测速")
                    }
                }
            }
            .buttonStyle(HandworkSecondaryButtonStyle()).fixedSize()
            .disabled(!model.probingAll && (locked || queue.isEmpty))
            .help(model.probingAll ? "点击停止测速" : "无需连接即可高并发测量当前队列所有节点的延迟")

            sortMenu(order)
                .menuStyle(.borderlessButton).fixedSize()

            if manual {
                Button { adding.toggle() } label: { HandworkLabel("加入", icon: "plus", size: 12) }
                    .labelStyle(.titleAndIcon).buttonStyle(HandworkSecondaryButtonStyle()).fixedSize()
                    .disabled(!canAddNodes || locked)
                    .popover(isPresented: $adding) {
                        RelayNodePicker(nodes: available, latencies: model.nodeLatencies) { ids in
                            var updated = queue
                            updated.append(contentsOf: ids)
                            if !editing {
                                model.changeQueue(updated)
                            } else {
                                queue = updated
                            }
                            if !canAddNodes { adding = false }
                        }.padding(14).frame(width: 350, height: 370)
                    }
            }

            if editing {
                Button(model.draftQueue == nil ? "取消整理" : "放弃修改") {
                    model.draftQueue = nil
                    model.organizingQueue = false
                    selected.removeAll()
                }
                .buttonStyle(HandworkSecondaryButtonStyle()).fixedSize()
            } else {
                Button { model.organizingQueue = true } label: {
                    HandworkLabel("整理", icon: "arrow-up-down", size: 12)
                }
                .buttonStyle(HandworkSecondaryButtonStyle()).fixedSize()
                .disabled(queue.isEmpty || locked)
                .help("多选、调整节点顺序或移出节点")
            }
        }
    }

    @ViewBuilder private func sortMenu(_ order: RelayQueueOrder) -> some View {
        let label = HandworkLabel("延迟排序", icon: "arrow-up-down", size: 12)
        let automatic = Toggle("测速后自动按延迟排序", isOn: $model.autoSortByLatency)
        if !locked && order.visible.contains(where: { model.nodeLatencies[$0]?.milliseconds != nil }) {
            let title = order.visible == order.queue ? "按延迟从低到高排序" : "仅对筛选结果按延迟排序"
            let sort = {
                if order.visible == order.queue {
                    _ = model.sortQueueByLatency(persist: !editing)
                } else {
                    update(order, with: ProxyController.sortByLatency(order.visible, latencies: model.nodeLatencies))
                }
            }
            Menu {
                Button(title, action: sort)
                Divider()
                automatic
            } label: { label } primaryAction: { sort() }
            .help(title)
        } else {
            Menu {
                Button("测速后可按延迟排序") {}.disabled(true)
                automatic
            } label: { label }
            .help("设置测速后是否自动排序")
        }
    }

    private func queueRow(_ node: RelayNode, index: Int, offset: Int, order: RelayQueueOrder) -> some View {
        let live = model.active && model.selectedNode == node.id
        let chosen = model.displayedNodeID == node.id
        let checked = selected.contains(node.id)
        let highlighted = editing ? checked : chosen
        return HStack(spacing: 8) {
            Button {
                if editing {
                    if !selected.insert(node.id).inserted { selected.remove(node.id) }
                } else {
                    model.selectNode(node.id)
                }
            } label: {
                HStack(spacing: 8) {
                    if editing {
                        HandworkIcon(checked ? "square-check-big" : "square", size: 14)
                            .foregroundStyle(checked ? HandworkStyle.accent : HandworkStyle.textSecondary)
                    }
                    Group {
                        if !editing && live {
                            RelayStatusLight(tone: .accent, size: 18, animates: true)
                        } else if !editing && chosen {
                            HandworkIcon("circle-check-big", size: 14.5, weight: .semibold).foregroundStyle(HandworkStyle.accent)
                        } else {
                            Text(String(index + 1)).font(HandworkStyle.micro.monospacedDigit())
                                .foregroundStyle(HandworkStyle.textSecondary)
                        }
                    }
                    .frame(minWidth: 28, minHeight: 26)
                    .background(highlighted ? HandworkStyle.softAccent : HandworkStyle.canvas,
                                in: HandworkStyle.shape(HandworkStyle.Radius.small))
                    .accessibilityLabel("第 \(index + 1) 项")
                    Text(verbatim: node.name).font(HandworkStyle.rowTitle)
                        .foregroundStyle(highlighted ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)
                        .lineLimit(1).truncationMode(.middle).help(node.name)
                    if live { HandworkBadge(text: "使用中", tone: .accent) }
                    else if !editing && chosen { HandworkBadge(text: "已选", tone: .accent) }
                    Spacer(minLength: 4)
                    if let region = node.region, !region.isEmpty { HandworkBadge(text: region) }
                    RelayProtocolBadge(kind: node.kind)
                }
                .padding(.leading, 12).padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(locked)
            .accessibilityAddTraits(highlighted ? .isSelected : [])
            .accessibilityHint(editing ? "切换勾选" : "选择节点")

            if editing {
                HStack(spacing: 2) {
                    Button { update(order, with: RelayPriorityMove.up.apply(to: order.visible, selected: [node.id])) } label: {
                        HandworkLabel("上移", icon: "arrow-up", size: 12)
                    }.disabled(offset == 0).help("上移")
                    Button { update(order, with: RelayPriorityMove.down.apply(to: order.visible, selected: [node.id])) } label: {
                        HandworkLabel("下移", icon: "arrow-down", size: 12)
                    }.disabled(offset == order.visible.count - 1).help("下移")
                    if manual {
                        Button { update(order, with: order.visible.filter { $0 != node.id }) } label: {
                            HandworkLabel("移出节点", icon: "x", size: 12)
                        }.help("移出节点")
                    }
                }
                .buttonStyle(HandworkGhostIconButtonStyle()).labelStyle(.iconOnly).controlSize(.small)
                .disabled(locked)
            } else {
                latencyBadge(model.nodeLatencies[node.id], nodeID: node.id)
            }
        }
        .padding(.trailing, 12)
        .modifier(RelayQueueRowBackground(highlighted: highlighted))
        .contextMenu {
            if !editing {
                Button { model.selectNode(node.id) } label: {
                    HandworkLabel(model.active ? "立即切换至此节点" : "设为首选节点", icon: "circle-check", size: 12)
                }.disabled(locked)
            }
            Button { Task { await model.probeNode(node.id) } } label: {
                HandworkLabel("单独测速", icon: "gauge", size: 12)
            }
            .disabled(locked || model.probingAll)
            if offset > 0 || manual { Divider() }
            if offset > 0 {
                Button {
                    update(order, with: [node.id] + order.visible.filter { $0 != node.id })
                } label: {
                    HandworkLabel(order.visible == order.queue ? "移到最前" : "移到筛选结果首位", icon: "arrow-up-to-line", size: 12)
                }.disabled(locked)
            }
            if manual {
                Button(role: .destructive) {
                    update(order, with: order.visible.filter { $0 != node.id })
                } label: {
                    HandworkLabel("移出当前组", icon: "circle-minus", size: 12)
                }.disabled(locked)
            }
        }
    }

    private func update(_ order: RelayQueueOrder, with ids: [String]) {
        // 菜单展开期间可能刚好完成订阅刷新或自动测速排序。
        guard !locked, order.queue == queue else { return }
        let updated = order.replacingVisible(with: ids)
        guard updated != queue else { return }
        if editing { queue = updated }
        else { model.changeQueue(updated) }
    }

    private func latencyBadge(_ measurement: RelayProbeOutcome?, nodeID: String) -> some View {
        Button {
            Task { await model.probeNode(nodeID) }
        } label: {
            ZStack {
                if let measurement {
                    let tone: HandworkTone = switch measurement {
                    case .measured(0..<120): .accent
                    case .measured(120..<300), .controllerUnavailable: .warning
                    default: .danger
                    }
                    Text(verbatim: measurement.label)
                        .font(HandworkStyle.micro).foregroundStyle(tone.ink).lineLimit(1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(tone.fill, in: Capsule())
                        .accessibilityLabel(measurement.milliseconds.map { "延迟 \($0) 毫秒，点击重新测速" } ?? (measurement.label + "，点击重新测速"))
                } else {
                    Text("测速")
                        .font(HandworkStyle.micro).foregroundStyle(HandworkStyle.textSecondary).lineLimit(1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(HandworkStyle.canvas, in: Capsule())
                        .accessibilityLabel("点击测量此节点延迟")
                }
            }.frame(width: 56, height: 20)
        }
        .buttonStyle(.plain)
        .disabled(model.probingAll || model.applying || model.starting)
        .help(measurement == .controllerUnavailable ? "本机核心未返回测速结果，点击重试" : "点击单独测量此节点延迟")
    }

}

private struct RelayQueueRowBackground: ViewModifier {
    let highlighted: Bool
    @State private var hovered = false

    func body(content: Content) -> some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.field)
        content.background(highlighted ? HandworkStyle.softAccent : HandworkStyle.surface, in: shape)
            .overlay {
                shape.strokeBorder(
                    highlighted ? HandworkStyle.accent.opacity(0.75)
                        : (hovered ? HandworkStyle.accent.opacity(0.4) : HandworkStyle.stroke),
                    lineWidth: highlighted ? 1.4 : 1
                ).allowsHitTesting(false)
            }
            .contentShape(shape)
            .onHover { hovered = $0 }
    }
}
