import SwiftUI

struct RelaySubscriptionPage: View {
    @ObservedObject var model: ProxyController
    @State private var deletion: RelaySource?
    @State private var pendingResetImport: RelaySource?
    @State private var maskAddress = true
    @State private var search = ""
    @State private var expanded = Set<UUID>()
    @State private var changesOnly = false
    private let collapsedCount = 6
    private var busy: Bool { model.syncing || model.applying || model.starting }

    var body: some View {
        let query = RelaySearch(search)
        let sources = model.library.sources
        VStack(alignment: .leading, spacing: 10) {
            if let preview = model.preview {
                previewCard(preview)
            } else {
                importCard
                if !search.isEmpty || sources.count > 1 || (sources.first?.nodes.count ?? 0) > collapsedCount {
                    WorkspaceSearch(placeholder: "搜索订阅、节点、地区或协议", query: $search, findShortcut: true)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if sources.isEmpty {
                            HandworkEmptyState(symbol: "tray", title: "尚未导入订阅",
                                               detail: "支持 Mihomo 配置和 SS、VMess、VLESS、Trojan、Hysteria2 链接订阅。")
                        } else {
                            let positions = Dictionary(model.library.queue.enumerated().map { ($0.element, $0.offset + 1) },
                                                       uniquingKeysWith: { first, _ in first })
                            let matches = sources.compactMap { source -> (source: RelaySource, nodes: [RelayNode])? in
                                if query.isEmpty { return (source, source.nodes) }
                                let nodes = source.nodes.filter { query.matches($0, source: source.name) }
                                return nodes.isEmpty ? nil : (source, nodes)
                            }
                            if matches.isEmpty {
                                HandworkEmptyState(symbol: "magnifyingglass", title: "没有匹配的订阅或节点",
                                                   actionTitle: "清除搜索") { search = "" }
                            }
                            ForEach(matches, id: \.source.id) { item in
                                sourceCard(item.source, nodes: item.nodes, positions: positions)
                            }
                        }
                    }.padding(.vertical, 2)
                }
            }
        }
        .onChange(of: model.preview?.id) {
            maskAddress = true
            changesOnly = false
        }
        .onChange(of: model.library.sources.map(\.id)) { previous, ids in
            expanded.formIntersection(ids)
            if ids.isEmpty || !Set(ids).isSubset(of: previous) { search = "" }
        }
        .alert("删除订阅？", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
               presenting: deletion) { source in
            Button("取消", role: .cancel) {}
            Button("删除订阅", role: .destructive) { Task { await model.removeSource(source) } }
                .disabled(busy)
        } message: { source in
            Text("将从本机移除「\(source.name)」及其队列节点。" + deletionImpact(source))
        }
        .alert("无法打开原有本地订阅库", isPresented: Binding(get: { pendingResetImport != nil }, set: { if !$0 { pendingResetImport = nil } }),
               presenting: pendingResetImport) { source in
            Button("取消", role: .cancel) {}
            Button("重试读取") {
                model.retryLoad()
                if !model.readError { Task { await model.accept(source) } }
            }
            Button("备份旧文件并导入") {
                Task { await model.resetAndAccept(source) }
            }
        } message: { _ in
            Text("原订阅库无法读取。可以重试，或先备份原文件，再将本次订阅导入新库。")
        }
    }

    private func sourceCard(_ source: RelaySource, nodes: [RelayNode], positions: [String: Int]) -> some View {
        let open = expanded.contains(source.id)
        let canFold = nodes.count > collapsedCount
        return HandworkCard(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    sourceTitle(source, matching: nodes.count)
                    Spacer(minLength: 0)
                    if source.address != nil {
                        Menu {
                            Button("从订阅地址刷新") { model.fetch(source: source, previewChanges: true) }
                            Button("用配置文件更新…") { model.importFile(replacing: source) }
                        } label: { Text("刷新") } primaryAction: { model.fetch(source: source, previewChanges: true) }
                        .fixedSize()
                    } else {
                        Button("刷新") { model.importFile(replacing: source) }
                            .buttonStyle(HandworkSecondaryButtonStyle()).help("重新选择此订阅的配置文件")
                    }
                    Button(role: .destructive) { deletion = source } label: {
                        Label("删除订阅", systemImage: "trash").labelStyle(.iconOnly)
                    }
                    .buttonStyle(HandworkGhostIconButtonStyle()).help("删除订阅").accessibilityLabel("删除订阅")
                }.disabled(busy)
                nodeList(canFold && !open ? Array(nodes.prefix(collapsedCount)) : nodes, positions: positions)
                if canFold {
                    Button(open ? "收起" : "查看全部 \(nodes.count) 个节点") {
                        if open { expanded.remove(source.id) } else { expanded.insert(source.id) }
                    }.buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                }
            }
        }
    }

    private var importCard: some View {
        HandworkCard {
            VStack(alignment: .leading, spacing: 12) {
                HandworkSectionHeader(title: "导入订阅") {
                    if model.syncing {
                        ProgressView().controlSize(.small).accessibilityLabel("正在读取订阅")
                        if !model.applying {
                            Button("取消读取", action: model.cancelSubscription)
                                .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                        }
                    }
                    Toggle("每 6 小时刷新订阅", isOn: $model.automatic)
                        .toggleStyle(HandworkSwitchToggleStyle()).controlSize(.small).font(HandworkStyle.caption)
                }
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Group {
                            if maskAddress {
                                SecureField("HTTPS 订阅地址", text: $model.address)
                            } else {
                                TextField("HTTPS 订阅地址", text: $model.address)
                            }
                        }
                        .textFieldStyle(.plain)
                        .onSubmit { if !busy { model.fetch() } }
                        if !model.address.isEmpty {
                            Button { model.address = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(HandworkStyle.textTertiary)
                            }
                            .buttonStyle(.plain)
                            .help("清空订阅地址")
                            .accessibilityLabel("清空订阅地址")
                        }
                        Button { maskAddress.toggle() } label: {
                            Image(systemName: maskAddress ? "eye" : "eye.slash")
                                .font(.system(size: 12))
                                .foregroundStyle(HandworkStyle.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .help(maskAddress ? "显示订阅地址" : "隐藏订阅地址")
                        .accessibilityLabel(maskAddress ? "显示订阅地址" : "隐藏订阅地址")
                    }
                    .relayInput()
                    Button("预览") { model.fetch() }.buttonStyle(HandworkPrimaryButtonStyle())
                        .disabled(model.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("从文件导入…") { model.importFile() }.buttonStyle(HandworkSecondaryButtonStyle())
                }.disabled(busy)
            }
        }
    }

    private func previewCard(_ source: RelaySource) -> some View {
        let original = model.library.sources.first { $0.id == source.id }
        let changes = original.map { RelaySubscriptionChanges(previous: $0.nodes, next: source.nodes) }
        return HandworkCard(elevated: true) {
            VStack(alignment: .leading, spacing: 12) {
                HandworkSectionHeader(title: original == nil ? "导入预览" : "更新预览", count: source.nodes.count, subtitle: source.name) {
                    HStack(spacing: 8) {
                        Button("取消", action: model.cancelPreview).buttonStyle(HandworkSecondaryButtonStyle())
                        Button(original == nil ? "确认导入" : "确认更新") {
                            if model.readError {
                                model.retryLoad()
                                if model.readError {
                                    pendingResetImport = source
                                } else {
                                    Task { await model.accept(source) }
                                }
                            } else {
                                Task { await model.accept(source) }
                            }
                        }
                            .buttonStyle(HandworkPrimaryButtonStyle())
                    }.disabled(busy)
                }
                if let changes {
                    HStack(spacing: 8) {
                        Text("新增 \(changes.added.count) · 参数变更 \(changes.changed.count) · 移除 \(changes.removed.count)")
                            .monospacedDigit().foregroundStyle(HandworkStyle.textSecondary)
                        Spacer(minLength: 4)
                        if !changes.isEmpty {
                            Toggle("仅看变更", isOn: $changesOnly)
                                .toggleStyle(HandworkSwitchToggleStyle()).controlSize(.small)
                        }
                    }.font(HandworkStyle.caption)
                }
                if let options = source.clientOptions, !options.isEmpty {
                    HandworkStatusBanner(tone: .warning, message: "Mihomo 将忽略其他客户端的扩展参数（" +
                                         options.joined(separator: "、") + "）。")
                }
                ScrollView {
                    if let changes {
                        let kept = changesOnly && !changes.isEmpty ? source.nodes.filter {
                            changes.added.contains($0.id) || changes.changed.contains($0.id)
                        } : source.nodes
                        nodeList(kept + changes.removed, positions: [:], changes: changes)
                    } else {
                        nodeList(source.nodes, positions: [:])
                    }
                }
            }
        }
        .overlay {
            HandworkStyle.shape(HandworkStyle.Radius.card)
                .strokeBorder(HandworkStyle.accent.opacity(0.35)).allowsHitTesting(false)
        }
    }

    private func sourceTitle(_ source: RelaySource, matching: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(verbatim: source.name).font(HandworkStyle.cardTitle).lineLimit(1).help(source.name)
                HandworkBadge(text: matching == source.nodes.count ? "\(matching) 个节点" : "\(matching) / \(source.nodes.count) 个节点")
                    .monospacedDigit()
            }
            Text("更新于 \(source.updated.formatted(date: .abbreviated, time: .shortened))")
                .font(HandworkStyle.caption.monospacedDigit()).foregroundStyle(HandworkStyle.textSecondary)
        }
    }

    private func nodeList(_ nodes: [RelayNode], positions: [String: Int], changes: RelaySubscriptionChanges? = nil) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(nodes) { node in
                HandworkDivider()
                HStack(spacing: 8) {
                    RelayNodeDetails(node: node)
                    if let changes {
                        if changes.added.contains(node.id) { HandworkBadge(text: "新增", tone: .accent) }
                        else if changes.changed.contains(node.id) { HandworkBadge(text: "参数变更", tone: .warning) }
                        else if changes.removedIDs.contains(node.id) { HandworkBadge(text: "移除", tone: .danger) }
                    }
                    if let index = positions[node.id] { HandworkBadge(text: "队列 \(index)") }
                }.padding(.vertical, 8)
            }
        }
    }

    private func deletionImpact(_ source: RelaySource) -> String {
        guard model.active, model.route != .direct else { return "" }
        let ids = Set(source.nodes.map(\.id))
        if let selected = model.selectedNode, ids.contains(selected) {
            return model.library.queue.allSatisfy(ids.contains)
                ? "队列将为空，需要代理的新连接会被拒绝。"
                : "新连接将按剩余节点的优先级重新选路。"
        }
        return ""
    }
}

private struct RelayNodeDetails: View {
    let node: RelayNode

    var body: some View {
        Text(verbatim: node.name).font(HandworkStyle.rowTitle).foregroundStyle(HandworkStyle.textPrimary)
            .lineLimit(1).help(node.name)
        Spacer(minLength: 4)
        if let region = node.region, !region.isEmpty { HandworkBadge(text: region) }
        RelayProtocolBadge(kind: node.kind)
    }
}
