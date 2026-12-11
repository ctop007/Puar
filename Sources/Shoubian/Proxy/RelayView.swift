import SwiftUI

struct RelayView: View {
    @ObservedObject var model: ProxyController
    var embedded = false
    @State private var selected = Set<String>()

    private var queue: [String] { model.draftQueue ?? model.library.queue }
    private var pages: [HandworkSegmentedPicker<String>.Option] {
        [.init(value: "连接", title: "连接", icon: "network"),
         .init(value: "节点队列", title: "节点", icon: "list.number", count: queue.count),
         .init(value: "规则", title: "规则", icon: "point.3.connected.trianglepath.dotted"),
         .init(value: "订阅", title: "订阅", icon: "tray.and.arrow.down", count: model.library.sources.count),
         .init(value: "日志", title: "日志", icon: "text.alignleft")]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HandworkSegmentedPicker(options: pages, selection: $model.page, title: "页面")
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityRepresentation {
                    // 保留分页的单选语义，辅助技术可区分「连接」标签与同名操作按钮。
                    Picker("页面", selection: $model.page) {
                        ForEach(pages) { page in
                            Text(verbatim: page.value).tag(page.value)
                                .accessibilityValue(page.count.map { "\($0) 项" } ?? "")
                        }
                    }.pickerStyle(.radioGroup)
                }
            if model.readError {
                HandworkCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(HandworkTone.warning.ink)
                            Text("本地订阅库未能打开")
                                .font(HandworkStyle.rowTitle)
                            Spacer(minLength: 0)
                            Button("重试打开") { model.retryLoad() }
                                .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                            Button("备份并重建订阅库") { model.resetUnreadableLibrary() }
                                .buttonStyle(HandworkPrimaryButtonStyle()).controlSize(.small)
                                .disabled(model.active || model.starting || model.applying)
                        }
                        Text(verbatim: model.readErrorMessage ?? "可能是重新安装应用后钥匙串访问权限变更导致无法解密旧文件。原文件已保留，可备份后重建本地订阅库。")
                            .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .overlay {
                    HandworkStyle.shape(HandworkStyle.Radius.card)
                        .strokeBorder(HandworkTone.warning.ink.opacity(0.35)).allowsHitTesting(false)
                }
            }
            switch model.page {
            case "连接": RelayConnectionPage(model: model)
            case "节点队列": RelayQueuePage(model: model, selected: $selected)
            case "规则": RelayRulesPage(model: model)
            case "订阅": RelaySubscriptionPage(model: model)
            default: RelayLogPage(model: model)
            }
            if showsStatus || (model.active && model.page != "连接") {
                HStack(spacing: 8) {
                    if showsStatus {
                        Text(verbatim: model.status).font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textSecondary).lineLimit(3).textSelection(.enabled)
                    }
                    Spacer(minLength: 0)
                    if model.active && model.page != "连接" {
                        RelayProbeButton(model: model)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .scenePadding(embedded ? [] : .all)
        .background(HandworkStyle.canvas).tint(HandworkStyle.accent)
        .foregroundStyle(HandworkStyle.textPrimary)
        .onChange(of: model.library.selectedGroupID) { selected.removeAll() }
    }

    private var showsStatus: Bool {
        guard model.page != "日志", model.status != "未连接",
              model.page != "连接" || (model.status != model.accessError && model.status != model.helperMessage) else { return false }
        return !(model.page == "订阅" && model.preview != nil && model.status == "核对节点后确认导入。")
    }
}

private struct RelayConnectionPage: View {
    @ObservedObject var model: ProxyController
    @State private var invalidPortText: String?
    @State private var probeExpanded = false

    private var node: RelayNode? {
        guard let id = model.displayedNodeID else { return nil }
        return model.library.nodes.first { $0.id == id }
    }
    private var locked: Bool { model.active || model.starting }
    private var validPort: Bool { invalidPortText == nil && (1...65535).contains(model.port) }
    private var connection: (title: String, tone: HandworkTone) {
        if model.starting { return ("正在连接", .warning) }
        guard model.active else { return ("未连接", .neutral) }
        if model.route != .direct && model.selectedNode == nil { return ("等待可用节点", .warning) }
        return ("已连接", .accent)
    }
    private var portField: Binding<String> {
        Binding(get: { invalidPortText ?? String(model.port) }, set: { text in
            guard let port = Int(text), (1...65535).contains(port) else {
                invalidPortText = text
                return
            }
            invalidPortText = nil
            model.port = port
        })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                hero
                if model.needsRecovery && !model.active {
                    VStack(alignment: .trailing, spacing: 4) {
                        HandworkStatusBanner(tone: .warning, message: "上次连接的系统代理设置待恢复。",
                                             actionTitle: "恢复连接前设置") { model.recover(keep: false) }
                        Button("保留系统现状") { model.recover(keep: true) }
                            .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                    }
                }
                HandworkCard {
                    VStack(alignment: .leading, spacing: 10) {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 12) { accessHeading.fixedSize(); Spacer(minLength: 0); accessPicker.frame(width: 320) }
                            VStack(alignment: .leading, spacing: 8) { accessHeading; accessPicker }
                        }
                        Text(verbatim: accessDescription).font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textSecondary).fixedSize(horizontal: false, vertical: true)
                        if let error = model.accessError { HandworkStatusBanner(tone: .danger, message: error) }
                        HandworkDivider()
                        helperRow
                        HandworkDivider()
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 14) {
                                routeHeading.fixedSize(horizontal: true, vertical: false)
                                Spacer(minLength: 0)
                                routePicker.frame(width: 240)
                            }
                            VStack(alignment: .leading, spacing: 10) { routeHeading; routePicker }
                        }
                    }
                }
                RelayRoutingSettings(model: model)
                settings
            }.padding(.vertical, 2)
        }
        .onChange(of: model.port) { invalidPortText = nil }
        .onChange(of: locked) { if locked { invalidPortText = nil } }
        .onAppear { model.refreshHelperState() }
    }

    private var helperRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("免密授权服务").font(HandworkStyle.rowTitle)
                HandworkBadge(text: model.helperState.badgeText,
                              tone: model.helperState.isReady ? .accent : .neutral)
                Spacer(minLength: 4)
                if model.updatingHelper {
                    ProgressView().controlSize(.small)
                } else {
                    switch model.helperState {
                    case .ready:
                        Button("卸载服务") { model.uninstallHelper() }
                            .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                            .disabled(model.active && model.access == .tun)
                    case .outdated:
                        Button("更新服务") { model.installHelper() }
                            .buttonStyle(HandworkPrimaryButtonStyle()).controlSize(.small)
                    case .notInstalled, .installedNotRunning:
                        Button("启用免密授权") { model.installHelper() }
                            .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                    }
                }
            }
            Text(verbatim: model.helperState.summaryText)
                .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let helperMessage = model.helperMessage {
                HandworkStatusBanner(tone: model.helperState.isReady ? .accent : .warning, message: helperMessage)
                    .padding(.top, 2)
            }
        }
    }

    private var hero: some View {
        HandworkCard(padding: 0, elevated: true) {
            HStack(spacing: 16) {
                RelayStatusLight(tone: connection.tone, size: 48, animates: locked)
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: connection.title).font(HandworkStyle.pageTitle)
                        .accessibilityAddTraits(.isHeader)
                    if let node {
                        let shownLatency = model.active ? model.latency : model.nodeLatencies[node.id]?.milliseconds
                        HStack(spacing: 6) {
                            if !model.active {
                                HandworkBadge(text: "已选", tone: .neutral)
                            }
                            Text(verbatim: node.name).font(HandworkStyle.rowTitle).lineLimit(1).help(node.name)
                                .accessibilityLabel((model.active ? "当前节点，" : "已选节点，") + node.name)
                            RelayProtocolBadge(kind: node.kind)
                            if let ms = shownLatency {
                                HandworkBadge(text: "\(ms) ms", icon: "waveform.path.ecg",
                                              tone: ms < 120 ? .accent : (ms < 300 ? .warning : .danger))
                                    .monospacedDigit().accessibilityLabel("最近探测，\(ms) 毫秒")
                            }
                        }
                    } else {
                        Text(verbatim: model.active && model.route == .direct ? "直连 · 127.0.0.1:\(model.port)" :
                             "\(model.library.sources.count) 个订阅 · \(model.library.nodes.count) 个节点")
                            .font(HandworkStyle.caption.monospacedDigit()).foregroundStyle(HandworkStyle.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    if model.active { RelayProbeButton(model: model) }
                    Group {
                        if model.active || model.starting {
                            Button(model.starting ? "取消连接" : "断开连接") { model.stop() }
                        } else if model.library.sources.isEmpty && model.route != .direct {
                            Button("导入订阅…") { model.page = "订阅" }
                        } else {
                            Button("连接", action: model.start)
                                .disabled(model.needsRecovery || model.applying || !validPort)
                        }
                    }.buttonStyle(HandworkPrimaryButtonStyle()).fixedSize()
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 18)
            .background(LinearGradient(colors: [connection.tone.ink.opacity(0.07), .clear],
                                       startPoint: .leading, endPoint: .trailing),
                        in: HandworkStyle.shape(HandworkStyle.Radius.card))
        }
    }

    private var accessHeading: some View {
        Text("接入方式").font(HandworkStyle.sectionTitle).accessibilityAddTraits(.isHeader)
    }

    private var accessPicker: some View {
        HandworkSegmentedPicker(options: [
            .init(value: RelayAccess.local, title: RelayAccess.local.rawValue, icon: "terminal"),
            .init(value: .system, title: RelayAccess.system.rawValue, icon: "macwindow"),
            .init(value: .tun, title: RelayAccess.tun.rawValue, icon: "network")
        ], selection: Binding(get: { model.access }, set: model.changeAccess), title: "接入方式")
        .disabled(model.starting || model.applying)
    }

    private var accessDescription: String {
        switch model.access {
        case .local: model.active ? "开启系统代理或虚拟网卡可接管浏览器流量。" : "应用可手动连接本地代理端口。"
        case .system: model.active ? "系统代理已开启，遵循系统代理设置的应用将使用本地端口。" : "连接时将为当前网络服务设置系统代理。"
        case .tun: model.active ? "TUN 虚拟网卡已接管系统与终端流量。" : "虚拟网卡（TUN）模式将接管所有应用流量，启动时需管理员授权。"
        }
    }

    private var routeHeading: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("路由策略").font(HandworkStyle.sectionTitle).accessibilityAddTraits(.isHeader)
            if model.route == .rule {
                Button("编辑分流规则…") { model.page = "规则" }.buttonStyle(.link).font(HandworkStyle.caption)
            } else {
                Text(verbatim: routeDescription).font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
            }
        }
    }

    private var routeDescription: String {
        switch model.route {
        case .rule: "按规则决定哪些连接经过代理。"
        case .global: "所有新连接都经过节点队列。"
        case .direct: "所有连接都直接访问目标。"
        }
    }

    private var routePicker: some View {
        HandworkSegmentedPicker(options: [
            .init(value: RelayRoute.rule, title: RelayRoute.rule.rawValue, icon: "list.bullet"),
            .init(value: .global, title: RelayRoute.global.rawValue, icon: "globe"),
            .init(value: .direct, title: RelayRoute.direct.rawValue, icon: "arrow.up.right")
        ], selection: Binding(get: { model.route }, set: model.changeRoute), title: "路由策略")
        .disabled(model.starting || model.applying)
    }

    private var settings: some View {
        HandworkCard {
            VStack(alignment: .leading, spacing: 10) {
                HandworkSectionHeader(title: "本地核心")
                HStack(spacing: 8) {
                    Text("本地端口")
                    Spacer(minLength: 4)
                    if validPort {
                        RelayCopyButton(title: "复制终端代理命令", text: terminalCommand)
                    } else {
                        HandworkBadge(text: "有效范围 1–65535", tone: .warning)
                    }
                    if locked {
                        Text(verbatim: String(model.port)).font(HandworkStyle.rowTitle.monospacedDigit())
                            .textSelection(.enabled)
                    } else {
                        TextField("本地端口", text: portField)
                            .multilineTextAlignment(.trailing).monospacedDigit().relayInput().frame(width: 78)
                    }
                }
                HandworkDivider()
                HStack(spacing: 8) {
                    Text("代理核心").fixedSize()
                    Spacer(minLength: 8)
                    if model.corePath == model.bundledCore.path {
                        Text("内置 Mihomo").foregroundStyle(HandworkStyle.textSecondary)
                    } else if !model.corePath.isEmpty {
                        Text(verbatim: model.corePath).font(HandworkStyle.caption).lineLimit(1)
                            .truncationMode(.middle).foregroundStyle(HandworkStyle.textSecondary)
                            .help(model.corePath).textSelection(.enabled)
                    }
                    if model.corePath != model.bundledCore.path && ProxyController.isExecutableCore(at: model.bundledCore.path) {
                        Button("使用内置核心") { model.corePath = model.bundledCore.path }
                            .buttonStyle(.link).disabled(locked || model.applying)
                    } else if !ProxyController.isExecutableCore(at: model.corePath) {
                        Link("下载 Mihomo", destination: URL(string: "https://github.com/MetaCubeX/mihomo/releases/tag/v1.19.34")!)
                    }
                    Button("选择…", action: model.pickCore)
                        .buttonStyle(HandworkSecondaryButtonStyle()).disabled(locked || model.applying)
                }
                HandworkDivider()
                DisclosureGroup("探测设置", isExpanded: $probeExpanded) {
                    TextField("HTTP 或 HTTPS 探测网址", text: $model.probeURL)
                        .relayInput().padding(.top, 6).disabled(locked)
                }
            }
            .font(HandworkStyle.bodyFont)
        }
    }

    private var terminalCommand: String {
        let endpoint = "127.0.0.1:\(model.port)"
        return "export https_proxy=http://\(endpoint) http_proxy=http://\(endpoint) all_proxy=socks5://\(endpoint)"
    }
}

private struct RelayProbeButton: View {
    @ObservedObject var model: ProxyController

    var body: some View {
        Button { Task { await model.probe() } } label: {
            Label("重新探测", systemImage: "arrow.clockwise")
        }
        .labelStyle(.iconOnly).buttonStyle(HandworkGhostIconButtonStyle())
        .accessibilityLabel("重新探测").help(model.probing ? "正在探测" : "重新探测")
        .disabled(!model.active || model.probing || model.applying)
    }
}

private struct RelayQueuePage: View {
    @ObservedObject var model: ProxyController
    @Binding var selected: Set<String>
    @State private var adding = false
    @State private var editor: RelayNodeGroup?
    @State private var deletingGroup: RelayNodeGroup?
    @State private var search = ""
    @State private var reachableOnly = false
    @State private var organizing = false
    @State private var hoveredID: String?

    private var queue: [String] {
        get { model.draftQueue ?? model.library.queue }
        nonmutating set { model.draftQueue = newValue == model.library.queue ? nil : newValue }
    }
    private var manual: Bool { model.library.selectedGroup?.matchPattern == nil }
    private var available: [RelayNode] {
        let queued = Set(queue)
        return model.library.nodes.filter { !queued.contains($0.id) }
    }
    private var hasMeasuredNodes: Bool {
        queue.contains { model.nodeLatencies[$0]?.milliseconds != nil }
    }

    var body: some View {
        let nodes = Dictionary(model.library.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayed: [(index: Int, node: RelayNode)] = queue.enumerated().compactMap { index, id in
            guard let node = nodes[id] else { return nil }
            if reachableOnly, model.nodeLatencies[id]?.milliseconds == nil { return nil }
            if !query.isEmpty {
                let matched = node.name.localizedCaseInsensitiveContains(query)
                    || node.kind.localizedCaseInsensitiveContains(query)
                    || (node.region?.localizedCaseInsensitiveContains(query) ?? false)
                if !matched { return nil }
            }
            return (index, node)
        }

        VStack(alignment: .leading, spacing: 10) {
            HandworkCard(padding: 12) {
                VStack(alignment: .leading, spacing: 9) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { groupControls; Spacer(minLength: 8); actionTools }
                        VStack(alignment: .leading, spacing: 8) { groupControls; actionTools }
                    }
                    if !queue.isEmpty {
                        HStack(spacing: 8) {
                            HStack(spacing: 6) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 12))
                                    .foregroundStyle(HandworkStyle.textTertiary)
                                    .accessibilityHidden(true)
                                TextField("搜索节点名称、地区或协议（单击卡片直接切换）", text: $search)
                                    .textFieldStyle(.plain)
                                if !search.isEmpty {
                                    Button { search = "" } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(HandworkStyle.textTertiary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("清空搜索")
                                }
                            }
                            .relayInput()
                            if hasMeasuredNodes {
                                Toggle("仅看可用", isOn: $reachableOnly)
                                    .toggleStyle(HandworkSwitchToggleStyle())
                                    .controlSize(.small)
                                    .font(HandworkStyle.caption)
                                    .fixedSize()
                            }
                        }
                    }
                    if organizing || model.draftQueue != nil {
                        HandworkDivider()
                        HStack(spacing: 8) {
                            Text("调整优先级后点击保存；普通模式下单击任意节点即可直接切换。")
                                .font(HandworkStyle.caption)
                                .foregroundStyle(HandworkStyle.textSecondary)
                            Spacer(minLength: 4)
                            if model.draftQueue != nil {
                                HandworkBadge(text: "未保存", tone: .warning, dot: true)
                                Button("放弃修改") { model.draftQueue = nil }
                                    .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                            }
                            Button("保存") {
                                model.changeQueue(queue)
                                organizing = false
                            }
                            .buttonStyle(HandworkPrimaryButtonStyle()).controlSize(.small)
                            .disabled(model.draftQueue == nil || model.applying || model.starting)
                        }
                    }
                }
            }
            if queue.isEmpty {
                HandworkCard {
                    if !manual {
                        HandworkEmptyState(symbol: "list.number", title: "没有节点命中当前正则",
                                           actionTitle: "编辑正则…") { editor = model.library.selectedGroup }
                    } else if available.isEmpty {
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
                        ForEach(displayed, id: \.node.id) { item in
                            queueRow(item.node, index: item.index)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .accessibilityLabel("节点队列列表")
            }
        }
        .padding(.vertical, 2)
        .onChange(of: queue, initial: true) { selected.formIntersection(queue) }
        .onChange(of: model.library.selectedGroupID) {
            adding = false
            reachableOnly = false
            search = ""
        }
        .sheet(item: $editor) { RelayGroupEditor(model: model, draft: $0) }
        .alert("删除「" + (deletingGroup?.name ?? "") + "」？",
               isPresented: Binding(get: { deletingGroup != nil }, set: { if !$0 { deletingGroup = nil } })) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                if let deletingGroup { model.deleteGroup(deletingGroup.id) }
                deletingGroup = nil
            }
        }
    }

    private var groupControls: some View {
        HStack(spacing: 6) {
            Picker("节点组", selection: Binding(get: { model.library.selectedGroupID }, set: model.selectGroup)) {
                ForEach(model.library.groups) { group in
                    Text(verbatim: group.name).tag(group.id)
                }
            }
            .labelsHidden().fixedSize()
            .disabled(model.starting || model.applying)

            if let group = model.library.selectedGroup, let pattern = group.matchPattern {
                Button {
                    var draft = group
                    draft.nodeIDs = queue
                    editor = draft
                } label: {
                    HandworkBadge(text: "正则 · " + pattern, icon: "pencil", tone: .accent)
                }
                .buttonStyle(.plain)
                .help("编辑正则：" + pattern)
                .disabled(model.starting || model.applying)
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
                if model.library.groups.count > 1, let current = model.library.selectedGroup {
                    Divider()
                    Button("删除「" + current.name + "」", role: .destructive) { deletingGroup = current }
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .frame(width: 24, height: 24)
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help("管理节点组")
            .disabled(model.starting || model.applying)
        }
    }

    private var actionTools: some View {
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
                        else { Image(systemName: "gauge.with.dots.needle.50percent") }
                    }.frame(width: 14, height: 14).accessibilityHidden(true)
                    if model.probingAll, model.probeTotal > 0 {
                        Text("测速 \(model.probeCompleted)/\(model.probeTotal)").monospacedDigit()
                    } else {
                        Text(model.probingAll ? "停止测速" : "测速")
                    }
                }.frame(minWidth: 58)
            }
            .buttonStyle(HandworkSecondaryButtonStyle()).fixedSize()
            .disabled(model.applying || model.starting || queue.isEmpty)
            .help(model.probingAll ? "点击停止测速" : "无需连接即可高并发测量当前队列所有节点的延迟")

            Menu {
                Button {
                    _ = model.sortQueueByLatency(persist: model.draftQueue == nil)
                } label: {
                    Label("立即按延迟从低到高排序", systemImage: "arrow.up.arrow.down")
                }
                .disabled(!hasMeasuredNodes || model.applying || model.starting)
                Divider()
                Toggle("测速后自动按延迟排序", isOn: $model.autoSortByLatency)
            } label: {
                Label("延迟排序", systemImage: "arrow.up.arrow.down")
            } primaryAction: {
                if hasMeasuredNodes && !model.applying && !model.starting {
                    _ = model.sortQueueByLatency(persist: model.draftQueue == nil)
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(hasMeasuredNodes ? "点击立即按延迟排序，点击箭头切换自动排序" : "测速后可按延迟排序，点击箭头设置自动排序")

            if manual {
                Button { adding.toggle() } label: { Label("加入", systemImage: "plus") }
                    .labelStyle(.titleAndIcon).buttonStyle(HandworkSecondaryButtonStyle()).disabled(available.isEmpty)
                    .popover(isPresented: $adding) {
                        RelayNodePicker(nodes: available) { ids in
                            var updated = queue
                            updated.append(contentsOf: ids)
                            if model.draftQueue == nil && !organizing {
                                model.changeQueue(updated)
                            } else {
                                queue = updated
                            }
                            if available.isEmpty { adding = false }
                        }.padding(14).frame(width: 350, height: 370)
                    }
            }

            Button {
                organizing.toggle()
            } label: {
                Label(organizing ? "完成整理" : "整理", systemImage: organizing ? "checkmark" : "arrow.up.arrow.down.circle")
            }
            .labelStyle(.titleAndIcon)
            .buttonStyle(HandworkSecondaryButtonStyle())
            .fixedSize()
            .disabled(queue.isEmpty || model.applying || model.starting)
            .help(organizing ? "退出顺序整理模式" : "手动微调节点顺序或移出节点")
        }
    }

    private func queueRow(_ node: RelayNode, index: Int) -> some View {
        let isLiveActive = model.active && model.selectedNode == node.id
        let isChosen = model.displayedNodeID == node.id
        let isHovered = hoveredID == node.id
        let shape = HandworkStyle.shape(HandworkStyle.Radius.field)

        return HStack(spacing: 10) {
            ZStack {
                if isLiveActive {
                    RelayStatusLight(tone: .accent, size: 18, animates: true)
                } else if isChosen {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(HandworkStyle.accent)
                } else {
                    Text(String(index + 1))
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(isHovered ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                }
            }
            .frame(width: 28, height: 26)
            .background(isChosen ? HandworkStyle.softAccent : HandworkStyle.canvas,
                        in: HandworkStyle.shape(HandworkStyle.Radius.small))
            .accessibilityLabel(isLiveActive ? "第 \(index + 1) 项，使用中" : (isChosen ? "第 \(index + 1) 项，已选节点" : "第 \(index + 1) 项"))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: node.name)
                        .font(HandworkStyle.rowTitle)
                        .foregroundStyle(isChosen ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(node.name)
                    if isLiveActive {
                        HandworkBadge(text: "使用中", tone: .accent)
                    } else if isChosen {
                        HandworkBadge(text: "已选", tone: .accent)
                    }
                }
            }
            Spacer(minLength: 4)
            if let region = node.region, !region.isEmpty { HandworkBadge(text: region) }
            RelayProtocolBadge(kind: node.kind)
            latencyBadge(model.nodeLatencies[node.id], nodeID: node.id)

            if organizing {
                HStack(spacing: 2) {
                    Button { moveNode(at: index, delta: -1) } label: { Image(systemName: "arrow.up") }
                        .disabled(index == 0).help("上移")
                    Button { moveNode(at: index, delta: 1) } label: { Image(systemName: "arrow.down") }
                        .disabled(index >= queue.count - 1).help("下移")
                    if manual {
                        Button { queue.removeAll { $0 == node.id } } label: { Image(systemName: "xmark") }
                            .help("移出节点")
                    }
                }
                .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(
            isChosen ? HandworkStyle.softAccent : (isHovered ? HandworkStyle.surface.opacity(0.95) : HandworkStyle.surface),
            in: shape
        )
        .overlay {
            shape.strokeBorder(
                isChosen ? HandworkStyle.accent.opacity(0.75)
                    : (isHovered ? HandworkStyle.accent.opacity(0.32) : HandworkStyle.stroke),
                lineWidth: isChosen ? 1.4 : 1
            ).allowsHitTesting(false)
        }
        .contentShape(shape)
        .onHover { hovering in
            hoveredID = hovering ? node.id : (hoveredID == node.id ? nil : hoveredID)
        }
        .onTapGesture {
            guard !model.applying, !model.starting else { return }
            model.selectNode(node.id)
        }
        .contextMenu {
            Button {
                model.selectNode(node.id)
            } label: {
                Label(model.active ? "立即切换至此节点" : "设为首选节点", systemImage: "checkmark.circle")
            }
            Button {
                Task { await model.probeNode(node.id) }
            } label: {
                Label("单独测速", systemImage: "gauge.with.dots.needle.50percent")
            }
            .disabled(model.probingAll)
            Divider()
            if index > 0 {
                Button {
                    var updated = queue
                    updated.remove(at: index)
                    updated.insert(node.id, at: 0)
                    applyInlineReorder(updated)
                } label: {
                    Label("移到最前", systemImage: "arrow.up.to.line")
                }
            }
            if manual {
                Button(role: .destructive) {
                    var updated = queue
                    updated.removeAll { $0 == node.id }
                    applyInlineReorder(updated)
                } label: {
                    Label("移出当前组", systemImage: "trash")
                }
            }
        }
    }

    private func moveNode(at index: Int, delta: Int) {
        let target = index + delta
        guard queue.indices.contains(index), queue.indices.contains(target) else { return }
        var updated = queue
        updated.swapAt(index, target)
        queue = updated
    }

    private func applyInlineReorder(_ updated: [String]) {
        if model.draftQueue == nil && !organizing {
            model.changeQueue(updated)
        } else {
            queue = updated
        }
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
                        .font(HandworkStyle.micro).foregroundStyle(HandworkStyle.textTertiary).lineLimit(1)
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

private struct RelaySubscriptionPage: View {
    @ObservedObject var model: ProxyController
    @State private var deletion: RelaySource?
    @State private var pendingResetImport: RelaySource?
    @State private var maskAddress = false
    private var busy: Bool { model.syncing || model.applying || model.starting }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let preview = model.preview {
                    previewCard(preview)
                } else {
                    importCard
                    if model.library.sources.isEmpty {
                        HandworkEmptyState(symbol: "tray", title: "尚未导入订阅",
                                           detail: "支持 Mihomo 配置和 SS、VMess、VLESS、Trojan、Hysteria2 链接订阅。")
                    } else {
                        let positions = Dictionary(model.library.queue.enumerated().map { ($0.element, $0.offset + 1) },
                                                   uniquingKeysWith: { first, _ in first })
                        ForEach(model.library.sources) { source in
                            HandworkCard(padding: 14) {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(spacing: 8) {
                                        sourceTitle(source)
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
                                        Button("删除订阅", role: .destructive) { deletion = source }
                                            .buttonStyle(HandworkDestructiveButtonStyle())
                                    }.disabled(busy)
                                    nodeList(source.nodes, positions: positions)
                                }
                            }
                        }
                    }
                }
            }.padding(.vertical, 2)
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
            Text("检测到旧订阅库因重装应用或钥匙串授权变更无法解密。是否先将原文件备份为副本并重建本地订阅库，然后立即完成本次导入？")
        }
    }

    private var importCard: some View {
        HandworkCard {
            VStack(alignment: .leading, spacing: 12) {
                HandworkSectionHeader(title: "导入订阅") {
                    if model.syncing { ProgressView().controlSize(.small).accessibilityLabel("正在读取订阅") }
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
                            Image(systemName: maskAddress ? "eye.slash" : "eye")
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
                if let original {
                    let previous = Dictionary(uniqueKeysWithValues: original.nodes.map { ($0.id, $0.config) })
                    let added = source.nodes.filter { previous[$0.id] == nil }.count
                    let changed = source.nodes.filter { node in previous[node.id].map { $0 != node.config } ?? false }.count
                    Text("新增 \(added) · 连接参数变更 \(changed) · 移除 \(original.nodes.count - source.nodes.count + added)")
                        .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                }
                if let options = source.clientOptions, !options.isEmpty {
                    HandworkStatusBanner(tone: .warning, message: "Mihomo 将忽略其他客户端的扩展参数（" +
                                         options.joined(separator: "、") + "）。")
                }
                nodeList(source.nodes, positions: [:])
            }
        }
        .overlay {
            HandworkStyle.shape(HandworkStyle.Radius.card)
                .strokeBorder(HandworkStyle.accent.opacity(0.35)).allowsHitTesting(false)
        }
    }

    private func sourceTitle(_ source: RelaySource) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(verbatim: source.name).font(HandworkStyle.cardTitle).lineLimit(1).help(source.name)
                HandworkBadge(text: "\(source.nodes.count) 个节点")
            }
            Text("更新于 \(source.updated.formatted(date: .abbreviated, time: .shortened))")
                .font(HandworkStyle.caption.monospacedDigit()).foregroundStyle(HandworkStyle.textSecondary)
        }
    }

    private func nodeList(_ nodes: [RelayNode], positions: [String: Int]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(nodes) { node in
                HandworkDivider()
                HStack(spacing: 8) {
                    RelayNodeDetails(node: node)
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

private struct RelayLogPage: View {
    @ObservedObject var model: ProxyController
    @State private var search = ""
    @State private var issuesOnly = false
    private static let issueKeywords = [
        "失败", "超时", "错误", "不可用", "待恢复", "退出", "异常", "无法", "未能",
        "未响应", "失去响应", "无效", "待核对", "已变更"
    ]

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtering = issuesOnly || !query.isEmpty
        let visible = filtering ? model.logs.filter { entry in
            (query.isEmpty || entry.localizedCaseInsensitiveContains(query)) &&
            (!issuesOnly || Self.issueKeywords.contains(where: entry.contains))
        } : model.logs
        let text = visible.joined(separator: "\n")
        VStack(alignment: .leading, spacing: 10) {
            HandworkCard(padding: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass").foregroundStyle(HandworkStyle.textSecondary).accessibilityHidden(true)
                            TextField("搜索日志", text: $search)
                            if !search.isEmpty {
                                Button { search = "" } label: { Label("清除搜索", systemImage: "xmark.circle.fill") }
                                    .labelStyle(.iconOnly).buttonStyle(.plain).help("清除搜索")
                            }
                        }.relayInput()
                        HandworkSegmentedPicker(options: [.init(value: false, title: "全部"), .init(value: true, title: "仅异常")],
                                                selection: $issuesOnly, title: "日志筛选").fixedSize()
                        HandworkBadge(text: filtering ? "\(visible.count) / \(model.logs.count) 条" : "\(visible.count) 条")
                        Button("清空日志", role: .destructive) { model.logs.removeAll(); search = "" }
                            .buttonStyle(HandworkDestructiveButtonStyle()).disabled(model.logs.isEmpty).help("清空全部连接日志")
                        RelayCopyButton(title: "复制日志", text: text).help(filtering ? "复制匹配的日志" : "复制全部日志")
                    }
                    HandworkDivider()
                    HStack(spacing: 8) {
                        Image(systemName: "doc.text.magnifyingglass").foregroundStyle(HandworkStyle.textSecondary).accessibilityHidden(true)
                        Text(verbatim: "本地日志：" + AppLog.defaultUserLogDirectory.path)
                            .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                            .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        Spacer(minLength: 4)
                        Picker("核心日志", selection: $model.coreLogLevel) {
                            ForEach(AppLogLevel.allCases, id: \.self) { level in
                                Text(level.displayName).tag(level)
                            }
                        }
                        .pickerStyle(.menu).controlSize(.small).frame(width: 138)
                        .help("调整 Mihomo 核心写入 mihomo.log 的日志级别")
                        Button {
                            let dir = AppLog.ensureLogDirectory()
                            NSWorkspace.shared.open(dir)
                        } label: {
                            Label("打开日志目录", systemImage: "folder")
                        }
                        .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                        if FileManager.default.fileExists(atPath: AppLog.helperLogDirectory.path) {
                            Button {
                                NSWorkspace.shared.open(AppLog.helperLogDirectory)
                            } label: {
                                Label("服务日志", systemImage: "folder.badge.gearshape")
                            }
                            .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                            .help("打开特权助手与 TUN 核心系统日志目录：/Library/Logs/Puar")
                        }
                    }
                }
            }
            HandworkCard(padding: 0, elevated: true) {
                if visible.isEmpty {
                    HandworkEmptyState(symbol: model.logs.isEmpty ? "terminal" : "magnifyingglass",
                                       title: model.logs.isEmpty ? "暂无连接日志" : "没有匹配的日志")
                        .frame(maxHeight: .infinity)
                } else {
                    ScrollView {
                        Text(verbatim: text).font(.system(size: 12, design: .monospaced)).monospacedDigit()
                            .foregroundStyle(HandworkStyle.textPrimary).lineSpacing(5).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .topLeading).padding(14)
                    }
                }
            }
        }.padding(.vertical, 2)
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

struct RelayProtocolBadge: View {
    let kind: String

    var body: some View {
        let badge: (String, HandworkTone) = switch kind.lowercased() {
        case "vless": ("VLESS", .accent)
        case "vmess": ("VMess", .info)
        case "trojan": ("Trojan", .warning)
        case "hysteria2": ("Hysteria2", .info)
        case "ss": ("SS", .accent)
        default: (kind.uppercased(), .neutral)
        }
        HandworkBadge(text: badge.0, tone: badge.1).fixedSize()
    }
}

private struct RelayStatusLight: View {
    let tone: HandworkTone
    let size: CGFloat
    let animates: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().fill(tone.fill)
            Circle().strokeBorder(tone.ink.opacity(0.22)).padding(size * 0.12)
            Image(systemName: "circle.fill").resizable().scaledToFit()
                .foregroundStyle(tone.ink).frame(width: size * 0.38, height: size * 0.38)
                .symbolEffect(.pulse, options: .repeating, isActive: animates && !reduceMotion)
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

private struct RelayCopyButton: View {
    let title: String
    let text: String
    @State private var copiedAt: Date?

    var body: some View {
        Button {
            let board = NSPasteboard.general
            board.clearContents()
            if board.setString(text, forType: .string) { copiedAt = .now }
        } label: {
            ZStack {
                Label(title, systemImage: "doc.on.doc").opacity(copiedAt == nil ? 1 : 0)
                if copiedAt != nil { Label("已复制", systemImage: "checkmark") }
            }
        }
        .buttonStyle(HandworkSecondaryButtonStyle()).disabled(text.isEmpty)
        .accessibilityLabel(title).accessibilityValue(copiedAt == nil ? "" : "已复制")
        .onChange(of: text) { copiedAt = nil }
        .task(id: copiedAt) {
            guard copiedAt != nil else { return }
            do { try await Task.sleep(for: .milliseconds(1500)); copiedAt = nil }
            catch {}
        }
    }
}

extension View {
    func relayInput() -> some View {
        textFieldStyle(.plain).font(HandworkStyle.bodyFont)
            .padding(.horizontal, 9).frame(minHeight: 30)
            .background(HandworkStyle.surfaceElevated, in: HandworkStyle.shape(HandworkStyle.Radius.field))
            .overlay { HandworkStyle.shape(HandworkStyle.Radius.field).strokeBorder(HandworkStyle.strokeStrong).allowsHitTesting(false) }
    }
}
