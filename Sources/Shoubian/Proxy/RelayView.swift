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
        guard let id = model.selectedNode else { return nil }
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
                        HStack(spacing: 6) {
                            Text(verbatim: node.name).font(HandworkStyle.rowTitle).lineLimit(1).help(node.name)
                                .accessibilityLabel("当前节点，\(node.name)")
                            RelayProtocolBadge(kind: node.kind)
                            if let ms = model.latency {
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

    private var queue: [String] {
        get { model.draftQueue ?? model.library.queue }
        nonmutating set { model.draftQueue = newValue == model.library.queue ? nil : newValue }
    }
    private var manual: Bool { model.library.selectedGroup?.matchPattern == nil }
    private var available: [RelayNode] {
        let queued = Set(queue)
        return model.library.nodes.filter { !queued.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HandworkCard(padding: 12) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { queueHeading; Spacer(); tools }
                    VStack(alignment: .leading, spacing: 8) { queueHeading; tools }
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
            } else {
                let nodes = Dictionary(model.library.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                List(selection: $selected) {
                    ForEach(Array(queue.enumerated()), id: \.element) { index, id in
                        if let node = nodes[id] {
                            queueRow(node, index: index).tag(id)
                                .listRowSeparator(.hidden).listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets(top: 3, leading: 0, bottom: 3, trailing: 0))
                        }
                    }.onMove { indices, target in queue.move(fromOffsets: indices, toOffset: target) }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .contentMargins(.horizontal, 0, for: .scrollContent)
                .accessibilityLabel("节点队列列表")
                .relaySelection($selected, ids: queue)
                .onDeleteCommand(perform: manual ? { queue.removeAll(where: selected.contains) } : nil)
            }
        }.padding(.vertical, 2)
         .onChange(of: queue, initial: true) { selected.formIntersection(queue) }
         .onChange(of: model.library.selectedGroupID) { adding = false }
         .sheet(item: $editor) { RelayGroupEditor(model: model, draft: $0) }
    }

    @ViewBuilder private var queueHeading: some View {
        if let group = model.library.selectedGroup, let pattern = group.matchPattern {
            Button {
                var draft = group
                draft.nodeIDs = queue
                editor = draft
            } label: {
                HandworkBadge(text: "正则 · " + pattern, icon: "pencil", tone: .accent)
            }.buttonStyle(.plain).help("编辑正则：" + pattern).accessibilityLabel("编辑正则：" + pattern)
             .disabled(model.starting || model.applying)
        } else {
            Text("从上到下接替新连接").font(HandworkStyle.rowTitle).fixedSize()
        }
    }

    private var tools: some View {
        HStack(spacing: 6) {
            if model.active {
                Button {
                    Task { await model.probeAllQueueNodes() }
                } label: {
                    HStack(spacing: 5) {
                        Group {
                            if model.probingAll { ProgressView().controlSize(.mini) }
                            else { Image(systemName: "gauge.with.dots.needle.50percent") }
                        }.frame(width: 14, height: 14).accessibilityHidden(true)
                        Text(model.probingAll ? "测速中" : "测速")
                    }.frame(minWidth: 58)
                }
                .buttonStyle(HandworkSecondaryButtonStyle()).fixedSize()
                .disabled(model.probingAll || model.applying || model.library.queue.isEmpty)
                .help("测量已保存队列中所有节点的延迟")
            }
            if manual {
                Button { adding.toggle() } label: { Label("加入节点", systemImage: "plus") }
                    .labelStyle(.titleAndIcon).buttonStyle(HandworkSecondaryButtonStyle()).disabled(available.isEmpty)
                    .popover(isPresented: $adding) {
                        RelayNodePicker(nodes: available) { ids in
                            queue.append(contentsOf: ids)
                            selected = Set(ids)
                            if available.isEmpty { adding = false }
                        }.padding(14).frame(width: 350, height: 370)
                    }
            }
            RelayPriorityTools(ids: Binding(get: { queue }, set: { queue = $0 }), selected: $selected, allowsRemoval: manual)
            if model.draftQueue != nil { HandworkBadge(text: "未保存", tone: .warning, dot: true) }
            Button("保存") { model.changeQueue(queue) }.buttonStyle(HandworkPrimaryButtonStyle())
                .disabled(model.draftQueue == nil || model.applying || model.starting)
        }
        .buttonStyle(HandworkGhostIconButtonStyle()).labelStyle(.iconOnly)
    }

    private func queueRow(_ node: RelayNode, index: Int) -> some View {
        let active = model.active && model.selectedNode == node.id
        let isSelected = selected.contains(node.id)
        let shape = HandworkStyle.shape(HandworkStyle.Radius.field)
        return HStack(spacing: 10) {
            Text(String(index + 1)).font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(active ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                .frame(minWidth: 30, minHeight: 26)
                .background(active ? HandworkStyle.softAccent : HandworkStyle.canvas,
                            in: HandworkStyle.shape(HandworkStyle.Radius.small))
                .overlay(alignment: .bottomTrailing) {
                    if active { RelayStatusLight(tone: .accent, size: 13, animates: true).offset(x: 3, y: 2) }
                }
                .accessibilityLabel(active ? "第 \(index + 1) 项，当前节点" : "第 \(index + 1) 项")
            RelayNodeDetails(node: node)
            if model.active { latencyBadge(model.nodeLatencies[node.id]) }
            if manual {
                Button { queue.removeAll { $0 == node.id } } label: { Label("移出" + node.name, systemImage: "xmark") }
                    .labelStyle(.iconOnly).buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small).help("移出节点")
            }
            Image(systemName: "line.3.horizontal").font(HandworkStyle.caption)
                .foregroundStyle(HandworkStyle.textTertiary).accessibilityHidden(true)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(isSelected ? HandworkStyle.softAccent : HandworkStyle.surface, in: shape)
        .overlay { shape.strokeBorder(isSelected ? HandworkStyle.accent.opacity(0.55) : HandworkStyle.stroke).allowsHitTesting(false) }
        .contentShape(shape)
    }

    private func latencyBadge(_ measurement: RelayProbeOutcome?) -> some View {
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
                    .accessibilityLabel(measurement.milliseconds.map { "延迟 \($0) 毫秒" } ?? measurement.label)
                    .help(measurement == .controllerUnavailable ? "本机核心未返回测速结果，稍后重试" : measurement.label)
            }
        }.frame(width: 54, height: 18)
    }

}

private struct RelaySubscriptionPage: View {
    @ObservedObject var model: ProxyController
    @State private var deletion: RelaySource?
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
                    SecureField("HTTPS 订阅地址", text: $model.address).relayInput()
                        .onSubmit { if !busy { model.fetch() } }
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
                        Button(original == nil ? "确认导入" : "确认更新") { Task { await model.accept(source) } }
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

private struct RelayProtocolBadge: View {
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
