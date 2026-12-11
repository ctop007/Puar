import SwiftUI

/// 常用地区与协议的快捷分组模板。
private struct RelayGroupQuickPreset: Identifiable {
    let id: String
    let label: String
    let defaultGroupName: String
    let pattern: String
    let isRegion: Bool

    static let all: [RelayGroupQuickPreset] = [
        .init(id: "sg", label: "新加坡", defaultGroupName: "新加坡组", pattern: "新加坡|SG|Singapore", isRegion: true),
        .init(id: "jp", label: "日本", defaultGroupName: "日本组", pattern: "日本|JP|东京|大阪|Tokyo|Japan", isRegion: true),
        .init(id: "hk", label: "香港", defaultGroupName: "香港组", pattern: "香港|HK|Hong\\s?Kong", isRegion: true),
        .init(id: "us", label: "美国", defaultGroupName: "美国组", pattern: "美国|US|洛杉矶|硅谷|圣何塞|United\\s?States", isRegion: true),
        .init(id: "tw", label: "台湾", defaultGroupName: "台湾组", pattern: "台湾|台灣|TW|台北|Taiwan", isRegion: true),
        .init(id: "kr", label: "韩国", defaultGroupName: "韩国组", pattern: "韩国|KR|首尔|Korea", isRegion: true),
        .init(id: "vless", label: "VLESS", defaultGroupName: "VLESS 节点组", pattern: "VLESS", isRegion: false),
        .init(id: "hy", label: "Hysteria", defaultGroupName: "Hysteria 节点组", pattern: "HY|Hysteria", isRegion: false)
    ]

    func matchCount(in nodes: [RelayNode]) -> Int {
        guard let expression = try? RelayNodeGroup.validatePattern(pattern) else { return 0 }
        return nodes.reduce(into: 0) { count, node in
            if node.matchesName(expression) { count += 1 }
        }
    }
}

struct RelayRoutingSettings: View {
    @ObservedObject var model: ProxyController
    var showsHeading = true
    var openSubscriptions: (() -> Void)? = nil
    @State private var editor: RelayNodeGroup?
    @State private var deleting: RelayNodeGroup?
    @State private var expandedGroupIDs = Set<UUID>()
    @State private var hoveredGroupID: UUID?
    @State private var hoveredNodeKey: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var locked: Bool { model.applying || model.starting }

    private var nodeMap: [String: RelayNode] {
        Dictionary(model.library.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// 过滤出订阅中已有匹配节点、且尚未创建的常用地区快捷分组。
    private var suggestedRegionPresets: [(preset: RelayGroupQuickPreset, count: Int)] {
        let nodes = model.library.nodes
        guard !nodes.isEmpty else { return [] }
        let existingNames = Set(model.library.groups.map(\.name))
        let existingPatterns = Set(model.library.groups.compactMap(\.matchPattern))
        return RelayGroupQuickPreset.all
            .filter(\.isRegion)
            .compactMap { preset in
                guard !existingNames.contains(preset.defaultGroupName),
                      !existingPatterns.contains(preset.pattern) else { return nil }
                let count = preset.matchCount(in: nodes)
                return count > 0 ? (preset, count) : nil
            }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            groupsSection
            policySection
        }
        .onAppear { model.load() }
        .sheet(item: $editor) { RelayGroupEditor(model: model, draft: $0) }
        .alert("删除「" + (deleting?.name ?? "") + "」？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                if let deleting {
                    expandedGroupIDs.remove(deleting.id)
                    model.deleteGroup(deleting.id)
                }
                deleting = nil
            }
        } message: {
            Text("仅删除该节点组配置，订阅与原始节点不会被删除。")
        }
    }

    // MARK: - 节点组列表区块

    private var groupsSection: some View {
        let map = nodeMap
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(showsHeading ? "智能路由 · 节点组" : "节点组")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.leading, 4)
                HandworkBadge(text: "\(model.library.groups.count)", tone: .neutral)
                Spacer(minLength: 4)
                if model.library.sources.isEmpty {
                    Button {
                        model.page = "订阅"
                        openSubscriptions?()
                    } label: {
                        Label("导入订阅…", systemImage: "tray.and.arrow.down")
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.small)
                }
                Button {
                    editor = RelayNodeGroup(id: UUID(), name: "", nodeIDs: [])
                } label: {
                    Label("新建节点组", systemImage: "plus")
                }
                .buttonStyle(HandworkPrimaryButtonStyle())
                .controlSize(.small)
                .disabled(locked)
            }

            HandworkCard(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    if model.library.sources.isEmpty {
                        HandworkStatusBanner(
                            tone: .info,
                            message: "尚未导入代理订阅，导入后即可按地区一键分组或挑选节点。",
                            actionTitle: "导入订阅…"
                        ) {
                            model.page = "订阅"
                            openSubscriptions?()
                        }
                        .padding(12)
                        PreferenceRule()
                    }

                    ForEach(Array(model.library.groups.enumerated()), id: \.element.id) { index, group in
                        if index > 0 { PreferenceRule() }
                        groupRow(group, nodeMap: map)
                    }

                    if !suggestedRegionPresets.isEmpty {
                        PreferenceRule()
                        quickRegionBar
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func groupRow(_ group: RelayNodeGroup, nodeMap: [String: RelayNode]) -> some View {
        let isActive = group.id == model.library.selectedGroupID
        let isExpanded = expandedGroupIDs.contains(group.id)
        let isHovered = hoveredGroupID == group.id
        let groupNodes = group.nodeIDs.compactMap { nodeMap[$0] }

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                // 左侧一键启用圆钮：当前启用显示实心对勾，未启用点击直接切换。
                Button {
                    if !isActive { model.selectGroup(group.id) }
                } label: {
                    Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(isActive ? HandworkStyle.accent : (isHovered ? HandworkStyle.inkAccent : HandworkStyle.textTertiary))
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(locked || isActive)
                .help(isActive ? "当前正在使用此节点组" : "点击立即启用「\(group.name)」")
                .accessibilityLabel(isActive ? "\(group.name)，当前已启用" : "启用\(group.name)")

                // 中间信息区：点击展开或收起组内节点列表。
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(verbatim: group.name)
                            .font(HandworkStyle.rowTitle)
                            .foregroundStyle(HandworkStyle.textPrimary)
                            .lineLimit(1)
                            .help(group.name)
                        if isActive {
                            HandworkBadge(text: "使用中", tone: .accent, dot: true)
                        }
                        if group.matchPattern != nil {
                            HandworkBadge(text: "自动匹配", tone: .info)
                        } else if group.followedSource != nil {
                            HandworkBadge(text: "跟随订阅", tone: .neutral)
                        } else {
                            HandworkBadge(text: "手动编排", tone: .neutral)
                        }
                        HandworkBadge(
                            text: groupNodes.isEmpty ? "暂无节点" : "\(groupNodes.count) 个节点",
                            tone: groupNodes.isEmpty ? .warning : .neutral
                        )
                    }

                    groupSummaryLine(group: group, nodes: groupNodes, isActive: isActive)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    toggleExpanded(group.id)
                }

                // 右侧直达操作栏：启用 / 查看 / 编辑 / 删除全部平铺可见。
                HStack(spacing: 6) {
                    if !isActive {
                        Button("启用") { model.selectGroup(group.id) }
                            .buttonStyle(HandworkPrimaryButtonStyle())
                            .controlSize(.small)
                            .disabled(locked)
                            .help("切换到「\(group.name)」")
                    }

                    Button {
                        toggleExpanded(group.id)
                    } label: {
                        HStack(spacing: 3) {
                            Text(isExpanded ? "收起" : "查看")
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.small)
                    .help(isExpanded ? "收起节点列表" : "展开查看组内节点")

                    Button {
                        openEditor(for: group)
                    } label: {
                        Label("编辑", systemImage: "pencil")
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.small)
                    .disabled(locked)
                    .help("编辑「\(group.name)」的节点与顺序")

                    if model.library.groups.count > 1 {
                        Button {
                            deleting = group
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(HandworkGhostIconButtonStyle())
                        .controlSize(.small)
                        .disabled(locked)
                        .help("删除「\(group.name)」")
                        .accessibilityLabel("删除「\(group.name)」")
                    }
                }
                .fixedSize()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background {
                if isActive {
                    HandworkStyle.softAccent.opacity(0.45)
                } else if isHovered {
                    HandworkStyle.canvas.opacity(0.55)
                }
            }
            .overlay(alignment: .leading) {
                if isActive {
                    Capsule()
                        .fill(HandworkStyle.accent)
                        .frame(width: 3, height: 28)
                        .padding(.leading, 5)
                }
            }
            .onHover { hovering in
                hoveredGroupID = hovering ? group.id : (hoveredGroupID == group.id ? nil : hoveredGroupID)
            }
            .contextMenu {
                if !isActive {
                    Button {
                        model.selectGroup(group.id)
                    } label: {
                        Label("启用此节点组", systemImage: "checkmark.circle")
                    }
                    .disabled(locked)
                }
                Button {
                    toggleExpanded(group.id)
                } label: {
                    Label(isExpanded ? "收起组内节点" : "查看组内节点", systemImage: isExpanded ? "chevron.up" : "list.bullet")
                }
                Button {
                    openEditor(for: group)
                } label: {
                    Label("编辑节点组…", systemImage: "pencil")
                }
                .disabled(locked)
                Button {
                    if let copy = model.duplicateGroup(group.id) {
                        expandedGroupIDs.insert(copy.id)
                    }
                } label: {
                    Label("复制为新节点组", systemImage: "doc.on.doc")
                }
                .disabled(locked)
                if model.library.groups.count > 1 {
                    Divider()
                    Button(role: .destructive) {
                        deleting = group
                    } label: {
                        Label("删除节点组", systemImage: "trash")
                    }
                    .disabled(locked)
                }
            }

            if isExpanded {
                HandworkDivider()
                expandedNodesPanel(group: group, nodes: groupNodes, isActive: isActive)
                    .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private func groupSummaryLine(group: RelayNodeGroup, nodes: [RelayNode], isActive: Bool) -> some View {
        HStack(spacing: 6) {
            if let pattern = group.matchPattern, !pattern.isEmpty {
                Text("规则：" + pattern)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(HandworkStyle.info)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(HandworkTone.info.fill, in: HandworkStyle.shape(4))
            }
            if nodes.isEmpty {
                Text(group.matchPattern != nil ? "暂未命中节点，可点「编辑」调整匹配词" : "组内暂无节点，点击「编辑」挑选节点")
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .lineLimit(1)
            } else {
                let preview = nodes.prefix(3).map(\.name).joined(separator: " · ")
                let suffix = nodes.count > 3 ? " 等 \(nodes.count) 个" : ""
                Text(verbatim: preview + suffix)
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(nodes.map(\.name).joined(separator: "\n"))
            }
        }
    }

    private func expandedNodesPanel(group: RelayNodeGroup, nodes: [RelayNode], isActive: Bool) -> some View {
        let activeNodeID = isActive ? model.displayedNodeID : group.preferredNodeID ?? nodes.first?.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(isActive ? "点击下方任意节点即可立即切换或设为首选" : "启用此节点组后将按以下优先级自动选路")
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
                Spacer(minLength: 4)
                if isActive && !nodes.isEmpty {
                    Button {
                        if model.probingAll {
                            model.cancelManualProbe()
                        } else {
                            Task { await model.probeAllQueueNodes() }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if model.probingAll {
                                ProgressView().controlSize(.mini)
                                Text(model.probeTotal > 0 ? "测速 \(model.probeCompleted)/\(model.probeTotal)" : "停止测速")
                                    .monospacedDigit()
                            } else {
                                Image(systemName: "gauge.with.dots.needle.50percent")
                                Text("全部测速")
                            }
                        }
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.small)
                    .disabled(locked)
                }
                Button {
                    if let copy = model.duplicateGroup(group.id) {
                        expandedGroupIDs.insert(copy.id)
                    }
                } label: {
                    Label("复制组", systemImage: "doc.on.doc")
                }
                .buttonStyle(HandworkSecondaryButtonStyle())
                .controlSize(.small)
                .disabled(locked)
            }

            if nodes.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "tray")
                        .foregroundStyle(HandworkStyle.textTertiary)
                    Text(group.matchPattern != nil ? "当前规则没有匹配到任何节点" : "这个节点组里还没有节点")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                    Spacer(minLength: 0)
                    Button(group.matchPattern != nil ? "调整匹配规则…" : "去添加节点…") {
                        openEditor(for: group)
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.small)
                    .disabled(locked)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(HandworkStyle.surface, in: HandworkStyle.shape(HandworkStyle.Radius.field))
            } else {
                let listContent = LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
                        expandedNodeRow(
                            node: node,
                            index: index,
                            group: group,
                            isActiveGroup: isActive,
                            isChosenNode: node.id == activeNodeID
                        )
                    }
                }
                if nodes.count > 6 {
                    ScrollView {
                        listContent
                    }
                    .frame(height: 210)
                } else {
                    listContent
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(HandworkStyle.canvas.opacity(0.6))
    }

    private func expandedNodeRow(
        node: RelayNode,
        index: Int,
        group: RelayNodeGroup,
        isActiveGroup: Bool,
        isChosenNode: Bool
    ) -> some View {
        let rowKey = "\(group.id.uuidString)-\(node.id)"
        let isHovered = hoveredNodeKey == rowKey
        let shape = HandworkStyle.shape(HandworkStyle.Radius.small)
        let measurement = model.nodeLatencies[node.id]
        let isFrozen = model.frozenUntil[node.id].map { $0 > Date() } ?? false

        return HStack(spacing: 8) {
            Text("\(index + 1)")
                .font(HandworkStyle.caption.monospacedDigit())
                .foregroundStyle(HandworkStyle.textTertiary)
                .frame(width: 22, alignment: .trailing)

            Image(systemName: isChosenNode ? "checkmark.circle.fill" : "circle.fill")
                .font(.system(size: isChosenNode ? 12 : 5))
                .foregroundStyle(isChosenNode ? HandworkStyle.accent : HandworkStyle.textTertiary.opacity(0.6))
                .frame(width: 14)

            Text(verbatim: node.name)
                .font(HandworkStyle.bodyFont)
                .foregroundStyle(HandworkStyle.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(node.name)

            if isChosenNode {
                HandworkBadge(text: isActiveGroup && model.active ? "当前出口" : "首选", tone: .accent)
            }

            Spacer(minLength: 4)

            RelayProtocolBadge(kind: node.kind)

            if isFrozen {
                HandworkBadge(text: "冻结", tone: .danger)
            } else if let measurement {
                let tone: HandworkTone = switch measurement {
                case .measured(0..<120): .accent
                case .measured(120..<300), .controllerUnavailable: .warning
                default: .danger
                }
                HandworkBadge(text: measurement.label, tone: tone)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            isChosenNode ? HandworkStyle.softAccent.opacity(0.75) : (isHovered && isActiveGroup ? HandworkStyle.surface : HandworkStyle.surface.opacity(0.7)),
            in: shape
        )
        .overlay {
            shape.strokeBorder(
                isChosenNode ? HandworkStyle.accent.opacity(0.45) : (isHovered && isActiveGroup ? HandworkStyle.strokeStrong : HandworkStyle.stroke),
                lineWidth: 1
            ).allowsHitTesting(false)
        }
        .contentShape(shape)
        .onHover { hovering in
            hoveredNodeKey = hovering ? rowKey : (hoveredNodeKey == rowKey ? nil : hoveredNodeKey)
        }
        .onTapGesture {
            guard isActiveGroup, !locked else { return }
            model.selectNode(node.id)
        }
        .help(isActiveGroup ? "点击切换到「\(node.name)」" : node.name)
    }

    private var quickRegionBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(HandworkStyle.inkAccent)
                Text("一键按地区新建分组")
                    .font(HandworkStyle.caption.weight(.medium))
                    .foregroundStyle(HandworkStyle.textSecondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(suggestedRegionPresets, id: \.preset.id) { item in
                        Button {
                            let newGroup = RelayNodeGroup(
                                id: UUID(),
                                name: item.preset.defaultGroupName,
                                nodeIDs: [],
                                matchPattern: item.preset.pattern
                            )
                            if model.saveGroup(newGroup) {
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                    _ = expandedGroupIDs.insert(newGroup.id)
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus")
                                    .font(.system(size: 10, weight: .bold))
                                Text(item.preset.defaultGroupName)
                                Text("(\(item.count))")
                                    .foregroundStyle(HandworkStyle.textSecondary)
                                    .monospacedDigit()
                            }
                        }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        .controlSize(.small)
                        .disabled(locked)
                        .help("自动创建匹配「\(item.preset.label)」节点的分组，共命中 \(item.count) 个节点")
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(HandworkStyle.canvas.opacity(0.35))
    }

    // MARK: - 自动探测与故障切换策略区块

    private var policySection: some View {
        PreferenceCard("自动探测与故障切换") {
            PreferenceSwitch(
                title: "测速后自动按延迟排序",
                detail: "批量测速完成后，自动把延迟更低的节点排到前面。",
                icon: "arrow.up.arrow.down",
                enabled: $model.autoSortByLatency
            )
            PreferenceRule()
            PreferenceSwitch(
                title: "首选节点恢复后自动切回",
                detail: "故障切换到备用节点后，当首选节点恢复可用时自动切回。",
                icon: "arrow.uturn.backward.circle",
                enabled: $model.returnToPreferred
            )
            PreferenceRule()
            secondsRow(
                title: "探测间隔",
                detail: "连接状态下每隔多久检测一次当前节点是否连通。",
                icon: "timer",
                value: $model.probeInterval,
                range: 1...3600,
                step: 5
            )
            PreferenceRule()
            secondsRow(
                title: "单节点测速超时",
                detail: "单个节点超过该时长未响应即判定为超时。",
                icon: "stopwatch",
                value: $model.probeTimeout,
                range: 1...30,
                step: 1
            )
            PreferenceRule()
            secondsRow(
                title: "故障节点冻结时间",
                detail: "节点异常失败后暂时跳过它的冷却时长。",
                icon: "snowflake",
                value: $model.freezeSeconds,
                range: 1...86400,
                step: 30
            )
        }
    }

    private func secondsRow(
        title: String,
        detail: String,
        icon: String,
        value: Binding<Int>,
        range: ClosedRange<Int>,
        step: Int
    ) -> some View {
        let clamped = Binding<Int>(
            get: { value.wrappedValue },
            set: { value.wrappedValue = min(range.upperBound, max(range.lowerBound, $0)) }
        )
        return PreferenceRow(title, detail: detail, icon: icon) {
            HStack(spacing: 6) {
                TextField(title, value: clamped, format: .number.grouping(.never))
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .relayInput()
                    .frame(width: 68)
                Stepper(title, value: clamped, in: range, step: step)
                    .labelsHidden()
                    .controlSize(.small)
                Text("秒")
                    .font(HandworkStyle.bodyFont)
                    .foregroundStyle(HandworkStyle.textSecondary)
            }
        }
    }

    // MARK: - 辅助方法

    private func toggleExpanded(_ id: UUID) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            if expandedGroupIDs.contains(id) {
                expandedGroupIDs.remove(id)
            } else {
                expandedGroupIDs.insert(id)
            }
        }
    }

    private func openEditor(for group: RelayNodeGroup) {
        var draft = group
        if group.id == model.library.selectedGroupID, let draftQueue = model.draftQueue {
            draft.nodeIDs = draftQueue
        }
        editor = draft
    }
}

// MARK: - 节点组编辑器（直观新建与编辑）

struct RelayGroupEditor: View {
    @ObservedObject var model: ProxyController
    @State var draft: RelayNodeGroup
    @State private var selected = Set<String>()
    @State private var lastPattern = ""
    @State private var saveError: String?
    @State private var activateOnSave: Bool
    @State private var hoveredID: String?
    @Environment(\.dismiss) private var dismiss

    private let isNew: Bool

    init(model: ProxyController, draft: RelayNodeGroup) {
        self.model = model
        self._draft = State(initialValue: draft)
        let creating = !model.library.groups.contains(where: { $0.id == draft.id })
        self.isNew = creating
        // 新建节点组时默认保存后直接启用，减少一次手动切换。
        self._activateOnSave = State(initialValue: creating)
    }

    private var isAlreadyActive: Bool {
        !isNew && model.library.selectedGroupID == draft.id
    }

    var body: some View {
        let nodes = model.library.nodes
        let result = Result { try draft.matchedNodeIDs(in: nodes) }
        let ids = (try? result.get()) ?? []
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(isNew ? "新建节点组" : "编辑节点组")
                    .font(HandworkStyle.pageTitle)
                    .foregroundStyle(HandworkStyle.textPrimary)
                Text("支持手动挑选节点，或按地区/关键词自动匹配订阅节点；列表越靠前优先级越高。")
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
            }

            HStack(spacing: 10) {
                TextField("节点组名称，例如：新加坡组", text: $draft.name)
                    .relayInput()
                HandworkSegmentedPicker(
                    options: [
                        .init(value: false, title: "手动挑选", icon: "checklist"),
                        .init(value: true, title: "自动匹配", icon: "sparkles")
                    ],
                    selection: mode,
                    title: "编排模式"
                )
                .fixedSize()
            }

            if draft.matchPattern != nil {
                // 使用安全空值回退绑定，避免切换模式置空 matchPattern 时触发 SwiftUI ForceUnwrapping 崩溃。
                let pattern = Binding<String>(
                    get: { draft.matchPattern ?? "" },
                    set: { draft.matchPattern = $0 }
                )
                patternFields(pattern, result: result, count: ids.count)
                priorities(ids, nodes: nodes)
            } else {
                let members = Set(ids)
                HStack(alignment: .top, spacing: 12) {
                    HandworkCard(padding: 12) {
                        RelayNodePicker(
                            nodes: nodes.filter { !members.contains($0.id) },
                            latencies: model.nodeLatencies
                        ) { added in
                            draft.nodeIDs.append(contentsOf: added)
                            selected = Set(added)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    priorities(ids, nodes: nodes)
                        .frame(maxWidth: .infinity)
                }
            }

            HStack(spacing: 10) {
                if let saveError {
                    Text(verbatim: saveError)
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.dangerInk)
                } else if !isAlreadyActive {
                    Toggle("保存后立即启用此节点组", isOn: $activateOnSave)
                        .toggleStyle(HandworkSwitchToggleStyle())
                        .controlSize(.small)
                        .font(HandworkStyle.bodyFont)
                }
                Spacer(minLength: 8)
                Button("取消") { dismiss() }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(activateOnSave && !isAlreadyActive ? "保存并启用" : "保存") {
                    if model.saveGroup(draft, activate: activateOnSave && !isAlreadyActive) {
                        dismiss()
                    } else {
                        saveError = model.status
                    }
                }
                .buttonStyle(HandworkPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(
                    draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                    (try? result.get()) == nil ||
                    model.starting ||
                    model.applying
                )
            }
        }
        .padding(20)
        .frame(width: 720, height: 540)
        .background(HandworkStyle.canvas)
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("输入地区或关键词（多个用 | 分隔，支持正则），例如：日本|JP", text: pattern)
                    .relayInput()
                HandworkBadge(text: "命中 \(count) 个", tone: count > 0 ? .accent : .warning)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Text("快捷添加：")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                    ForEach(RelayGroupQuickPreset.all) { preset in
                        Button(preset.label) {
                            applyQuickPreset(preset, to: pattern)
                        }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        .controlSize(.small)
                        .help("追加匹配规则：\(preset.pattern)")
                    }
                }
            }
            if case .failure(let error) = result {
                Text(verbatim: error.localizedDescription)
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.dangerInk)
            }
        }
    }

    private func applyQuickPreset(_ preset: RelayGroupQuickPreset, to pattern: Binding<String>) {
        let existing = pattern.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let alternatives = existing.split(separator: "|")
        let additions = preset.pattern.split(separator: "|").filter { !alternatives.contains($0) }
        if !additions.isEmpty {
            let joiner = existing.isEmpty || existing.hasSuffix("|") ? "" : "|"
            pattern.wrappedValue = existing + joiner + additions.joined(separator: "|")
        }
        // 组名为空时顺手填入地区默认名称，点一下就能直接保存。
        if draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draft.name = preset.defaultGroupName
        }
    }

    private func priorities(_ ids: [String], nodes: [RelayNode]) -> some View {
        let map = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let manual = draft.matchPattern == nil
        let order = Binding(get: { ids }, set: { draft.nodeIDs = $0 })
        return HandworkCard(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HandworkSectionHeader(
                    title: manual ? "已选节点与优先级" : "命中节点与优先级",
                    count: ids.count,
                    subtitle: ids.isEmpty ? nil : "排在越前面越优先使用"
                )
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                            let node = map[id]
                            let name = node?.name ?? id
                            let isSelected = selected.contains(id)
                            let isHovered = hoveredID == id
                            let shape = HandworkStyle.shape(HandworkStyle.Radius.small)
                            HStack(spacing: 6) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 12))
                                    .foregroundStyle(isSelected ? HandworkStyle.accent : HandworkStyle.textTertiary)
                                Text(String(i + 1))
                                    .font(HandworkStyle.caption.monospacedDigit())
                                    .foregroundStyle(HandworkStyle.textSecondary)
                                    .frame(width: 20, alignment: .trailing)
                                Text(verbatim: name)
                                    .font(HandworkStyle.bodyFont)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(name)
                                Spacer(minLength: 2)
                                if let node {
                                    RelayProtocolBadge(kind: node.kind)
                                }
                                if let ms = model.nodeLatencies[id]?.milliseconds {
                                    Text("\(ms)ms")
                                        .font(HandworkStyle.micro.monospacedDigit())
                                        .foregroundStyle(ms < 120 ? HandworkStyle.inkAccent : (ms < 300 ? HandworkStyle.warningInk : HandworkStyle.dangerInk))
                                        .fixedSize()
                                }
                                HStack(spacing: 2) {
                                    if i > 0 {
                                        Button {
                                            var updated = ids
                                            updated.remove(at: i)
                                            updated.insert(id, at: 0)
                                            draft.nodeIDs = updated
                                            draft.preferredNodeID = id
                                        } label: {
                                            Image(systemName: "arrow.up.to.line")
                                        }
                                        .help("移到最前（设为首选）")
                                    }
                                    Button {
                                        guard i > 0 else { return }
                                        var updated = ids
                                        updated.swapAt(i, i - 1)
                                        draft.nodeIDs = updated
                                    } label: {
                                        Image(systemName: "arrow.up")
                                    }
                                    .disabled(i == 0)
                                    .help("上移")
                                    Button {
                                        guard i < ids.count - 1 else { return }
                                        var updated = ids
                                        updated.swapAt(i, i + 1)
                                        draft.nodeIDs = updated
                                    } label: {
                                        Image(systemName: "arrow.down")
                                    }
                                    .disabled(i >= ids.count - 1)
                                    .help("下移")
                                    if manual {
                                        Button { draft.nodeIDs.removeAll { $0 == id } } label: {
                                            Label("移出" + name, systemImage: "xmark")
                                        }
                                        .labelStyle(.iconOnly)
                                        .help("移出节点")
                                    }
                                }
                                .buttonStyle(HandworkGhostIconButtonStyle())
                                .controlSize(.small)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(isSelected ? HandworkStyle.softAccent : (isHovered ? HandworkStyle.canvas : Color.clear), in: shape)
                            .overlay {
                                if isSelected {
                                    shape.strokeBorder(HandworkStyle.accent.opacity(0.45)).allowsHitTesting(false)
                                }
                            }
                            .contentShape(shape)
                            .onHover { hovering in
                                hoveredID = hovering ? id : (hoveredID == id ? nil : hoveredID)
                            }
                            .onTapGesture {
                                if isSelected { selected.remove(id) } else { selected.insert(id) }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .accessibilityLabel("组内优先级列表")
                .relaySelection($selected, ids: ids)
                .onDeleteCommand(perform: manual ? { draft.nodeIDs.removeAll(where: selected.contains) } : nil)
                .overlay {
                    if ids.isEmpty {
                        Text(manual ? "从左侧点击 + 加入节点" : "输入关键词或点击上方快捷地区即可匹配节点")
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                    }
                }
                HandworkDivider()
                RelayPriorityTools(ids: order, selected: $selected, allowsRemoval: manual, showsClear: manual)
            }
        }
    }
}
