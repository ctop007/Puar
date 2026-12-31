import SwiftUI

enum RelayQuantity {
    static func bytes(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "0 B" }
        let units = ["B", "KB", "MB", "GB", "TB"]
        var index = 0, amount = value
        while amount >= 1000 && index < units.count - 1 { amount /= 1000; index += 1 }
        return amount.formatted(.number.precision(.fractionLength(amount < 10 && index > 0 ? 1 : 0))) + " " + units[index]
    }

    static func speed(_ value: Double) -> String { bytes(value) + "/s" }
}

/// 菜单只保留展示用的名称和编号，避免每次刷新实时流量都重新拼接订阅和节点配置。
struct MenuNodeList {
    struct Entry: Identifiable, Equatable {
        let id: String
        let name: String
    }

    let entries: [Entry]
    let byID: [String: Entry]
    private let queued: Set<String>

    init(_ library: RelayLibrary = RelayLibrary()) {
        var lookup = [String: Entry]()
        for source in library.sources {
            for node in source.nodes where lookup[node.id] == nil {
                lookup[node.id] = Entry(id: node.id, name: node.name)
            }
        }
        byID = lookup
        var seen = Set<String>()
        entries = library.queue.compactMap { seen.insert($0).inserted ? lookup[$0] : nil }
        queued = seen
    }

    func preview(current: String?) -> [Entry] {
        var result = Array(entries.prefix(3))
        if let current, let active = byID[current], !result.contains(active), queued.contains(current) {
            if result.count == 3 { result.removeLast() }
            result.append(active)
        }
        return result
    }

    func matching(_ query: String) -> [Entry] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return entries }
        return entries.filter { entry in terms.allSatisfy { entry.name.localizedStandardContains($0) } }
    }
}

struct MenuRelayDashboard: View {
    @ObservedObject var relay: ProxyController
    let configure: () -> Void
    let openWorkspace: (WorkspaceDestination?) -> Void
    let resize: () -> Void
    @Binding var query: String
    @State private var expanded = false
    @State private var queue = MenuNodeList()
    @State private var matches: [MenuNodeList.Entry] = []
    @State private var hoveredNodeID: String?
    private let down = Color(red: 0.40, green: 0.91, blue: 0.88)
    private let up = Color(red: 0.75, green: 0.69, blue: 1)

    private var connectionLabel: String {
        if relay.starting { return "正在连接" }
        guard relay.active else { return "未连接" }
        if relay.route == .direct { return "直连" }
        return relay.displayedNodeID.flatMap { queue.byID[$0]?.name } ?? "等待节点"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            telemetry
            VStack(alignment: .leading, spacing: 6) {
                Text("接入方式").font(HandworkStyle.rowTitle)
                HandworkSegmentedPicker(options: [
                    .init(value: RelayAccess.local, title: "本地"), .init(value: .system, title: "系统代理"), .init(value: .tun, title: "TUN")
                ], selection: Binding(get: { relay.access }, set: relay.changeAccess), title: "接入方式")
                    .disabled(relay.starting || relay.applying)
                if relay.active && relay.access == .local {
                    HStack(spacing: 8) {
                        HandworkIcon("info", size: 12.5).accessibilityHidden(true)
                        Text("仅本地端口生效"); Spacer(minLength: 0)
                        Button("启用系统代理") { relay.changeAccess(.system) }
                        Button("启用 TUN") { relay.changeAccess(.tun) }
                    }
                    .font(HandworkStyle.caption).buttonStyle(.link).disabled(relay.applying)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(HandworkTone.info.fill, in: HandworkStyle.shape(HandworkStyle.Radius.field))
                }
                if let error = relay.accessError { HandworkStatusBanner(tone: .danger, message: error) }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("路由模式").font(HandworkStyle.rowTitle)
                HandworkSegmentedPicker(options: RelayRoute.allCases.map { .init(value: $0, title: $0.rawValue) },
                                        selection: Binding(get: { relay.route }, set: relay.changeRoute), title: "路由模式")
                    .disabled(relay.applying || relay.starting)
                if relay.route == .rule, !relay.library.misconfiguredDirectPresets.isEmpty {
                    let names = relay.library.misconfiguredDirectPresets.map(\.title).joined(separator: "、")
                    HandworkStatusBanner(
                        tone: .warning,
                        message: "「\(names)」当前未设为直连，国内流量可能误走代理。",
                        actionTitle: "改为直连"
                    ) {
                        Task { await relay.fixMisconfiguredDirectPresets() }
                    }
                    .disabled(relay.applying || relay.starting)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    HandworkIcon("layers", size: 13, weight: .medium).foregroundStyle(HandworkStyle.inkAccent)
                    Picker("节点组", selection: Binding(get: { relay.library.selectedGroupID }, set: relay.selectGroup)) {
                        ForEach(relay.library.groups) { group in Text(verbatim: group.name).tag(group.id) }
                    }
                    .labelsHidden().accessibilityLabel("切换节点组").pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(relay.library.selectedGroup?.name ?? "切换节点组")
                    .disabled(relay.starting || relay.applying)
                    Spacer(minLength: 1)
                    if relay.probingAll && relay.probeTotal > 0 {
                        Text("\(relay.probeCompleted)/\(relay.probeTotal)")
                            .font(HandworkStyle.micro.monospacedDigit())
                            .foregroundStyle(HandworkStyle.textSecondary)
                            .fixedSize()
                    }
                    Button {
                        if relay.probingAll {
                            relay.cancelManualProbe()
                        } else {
                            Task { await relay.probeAllQueueNodes() }
                        }
                    } label: {
                        Group {
                            if relay.probingAll {
                                ProgressView().controlSize(.mini)
                            } else {
                                HandworkIcon("gauge", size: 13)
                            }
                        }
                        .frame(width: 24, height: 24)
                    }
                    .buttonStyle(HandworkGhostIconButtonStyle())
                    .accessibilityLabel(relay.probingAll ? "停止测速" : "一键测速")
                    .help(
                        relay.probingAll
                            ? (relay.probeTotal > 0 ? "正在测速 \(relay.probeCompleted)/\(relay.probeTotal)，点击停止" : "正在测速，点击停止")
                            : "一键测速当前节点组全部节点"
                    )
                    .disabled(relay.starting || relay.applying || relay.library.queue.isEmpty)
                    Button(action: configure) {
                        HandworkIcon("sliders-horizontal", size: 13).frame(width: 24, height: 24)
                    }.buttonStyle(HandworkGhostIconButtonStyle()).accessibilityLabel("配置智能路由").help("配置智能路由")
                }
                .padding(.horizontal, 11).frame(height: 35)

                if queue.entries.isEmpty {
                    HandworkDivider()
                    Button(queue.byID.isEmpty ? "导入订阅或配置…" : "添加代理节点…") {
                        openWorkspace(queue.byID.isEmpty ? .sources : .nodes)
                    }
                    .buttonStyle(.plain).foregroundStyle(HandworkStyle.inkAccent).padding(12)
                } else {
                    if expanded && queue.entries.count > 3 {
                        expandedNodes
                    } else {
                        ForEach(queue.preview(current: relay.displayedNodeID)) { node in
                            HandworkDivider()
                            healthRow(node)
                        }
                    }
                    if queue.entries.count > 3 {
                        Button(expanded ? "收起节点" : "查看全部 \(queue.entries.count) 个节点") {
                            expanded.toggle()
                            if !expanded { query = "" }
                            resize()
                        }
                        .font(HandworkStyle.caption).buttonStyle(.plain)
                        .foregroundStyle(HandworkStyle.inkAccent).padding(10)
                    }
                }
            }
            .background(HandworkStyle.surface, in: HandworkStyle.shape(11))
            if !relay.active && relay.status != relay.accessError && !["已断开", "未连接"].contains(relay.status) {
                Text(verbatim: relay.status).font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button { openWorkspace(nil) } label: {
                HStack { Text("打开网络代理"); Spacer(); HandworkIcon("arrow-up-right", size: 12.5, weight: .medium) }
            }.buttonStyle(HandworkSecondaryButtonStyle())
        }
        .onAppear { relay.load(); relay.setTelemetryPanelVisible(true); resize() }
        .onDisappear { relay.setTelemetryPanelVisible(false) }
        .onReceive(relay.$library) { library in
            queue = MenuNodeList(library)
            if queue.entries.count <= 3 { expanded = false; query = "" }
            matches = queue.matching(query)
            resize()
        }
        .onChange(of: query) { matches = queue.matching(query) }
        .onChange(of: relay.library.selectedGroupID) { expanded = false; query = ""; resize() }
        .onChange(of: relay.accessError) { resize() }
        .onChange(of: relay.route) { resize() }
        .onChange(of: relay.active) { resize() }
        .onChange(of: relay.status) { resize() }
        .onChange(of: relay.access) { resize() }
    }

    private var expandedNodes: some View {
        VStack(spacing: 0) {
            WorkspaceSearch(placeholder: "搜索本组节点", query: $query, findShortcut: true)
                .padding(.horizontal, 8).padding(.vertical, 5)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(matches) { node in
                            VStack(spacing: 0) {
                                HandworkDivider()
                                healthRow(node)
                            }.id(node.id)
                        }
                    }
                }
                .handworkSlimScrollbars()
                .overlay {
                    if matches.isEmpty {
                        Text("没有匹配的节点").font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                    }
                }
                .frame(height: CGFloat(min(6, queue.entries.count)) * 30)
                .onAppear {
                    if let current = relay.displayedNodeID { scroll.scrollTo(current, anchor: .center) }
                }
                .onChange(of: matches) {
                    if query.isEmpty, let current = relay.displayedNodeID { scroll.scrollTo(current, anchor: .center) }
                    else if let first = matches.first { scroll.scrollTo(first.id, anchor: .top) }
                }
            }
        }
    }

    private var telemetry: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Circle().fill(relay.active ? down : .white.opacity(0.45)).frame(width: 6, height: 6)
                Text(verbatim: connectionLabel).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    .truncationMode(.middle).help(connectionLabel)
                Spacer()
                Toggle("启用代理", isOn: Binding(get: { relay.active || relay.starting },
                                              set: { enabled in if enabled { relay.start() } else { relay.stop() } }))
                    .labelsHidden().toggleStyle(HandworkSwitchToggleStyle()).controlSize(.mini)
                    .disabled(relay.applying || (!relay.active && relay.needsRecovery))
                    .accessibilityLabel("启用代理")
            }
            HStack(spacing: 10) {
                rate("下载", icon: "arrow-down", color: down, bytes: relay.traffic.downloadRate)
                rate("上传", icon: "arrow-up", color: up, bytes: relay.traffic.uploadRate)
            }
            RelayRatePlot(samples: relay.trafficHistory, down: down, up: up).frame(height: 42)
                .accessibilityHidden(true)
            HStack {
                Text("本次流量")
                Spacer()
                Text(relay.traffic.available
                     ? "↓ " + RelayQuantity.bytes(Double(relay.traffic.downloadTotal)) + "   ↑ " + RelayQuantity.bytes(Double(relay.traffic.uploadTotal))
                     : "—")
            }.font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.white.opacity(0.76))
        }
        .padding(13).foregroundStyle(.white)
        .background(LinearGradient(colors: [Color(red: 0.09, green: 0.16, blue: 0.21),
                                            Color(red: 0.13, green: 0.13, blue: 0.23)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: HandworkStyle.shape(13))
    }

    private func rate(_ label: String, icon: String, color: Color, bytes: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HandworkLabel(label, icon: icon, size: 10.5, weight: .semibold).foregroundStyle(color).font(.system(size: 10.5, weight: .medium))
            Text(relay.traffic.available ? RelayQuantity.speed(bytes) : "—")
                .font(.system(size: 19, weight: .semibold, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func healthRow(_ node: MenuNodeList.Entry) -> some View {
        let current = node.id == relay.displayedNodeID
        let hovered = hoveredNodeID == node.id
        let delay = relay.nodeLatencies[node.id]
        let frozen = relay.frozenUntil[node.id].map { $0 > Date() } ?? false
        let health = frozen ? "冻结" : delay?.label ?? "待测"
        let healthColor: Color = if frozen {
            HandworkStyle.warningInk
        } else if let delay {
            switch delay {
            case .measured(0..<120): HandworkStyle.inkAccent
            case .measured(120..<300), .controllerUnavailable: HandworkStyle.warningInk
            default: HandworkStyle.dangerInk
            }
        } else {
            HandworkStyle.textSecondary
        }
        return Button {
            relay.selectNode(node.id)
        } label: {
            HStack(spacing: 7) {
                HandworkIcon(current ? "circle-check-big" : "circle", size: 12.5, weight: current ? .semibold : .regular)
                    .foregroundStyle(current ? HandworkStyle.inkAccent : (hovered ? HandworkStyle.inkAccent.opacity(0.75) : HandworkStyle.textTertiary))
                Text(verbatim: node.name)
                    .foregroundStyle(current ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 2)
                Text(health).monospacedDigit()
                    .foregroundStyle(healthColor)
            }
            .font(HandworkStyle.caption)
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity, minHeight: 29, maxHeight: 29, alignment: .leading)
            .background(current ? HandworkStyle.softAccent : (hovered ? HandworkStyle.canvas.opacity(0.75) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering in
            hoveredNodeID = isHovering ? node.id : (hoveredNodeID == node.id ? nil : hoveredNodeID)
        }
        .disabled(relay.starting || relay.applying)
        .help(current ? "当前节点：\(node.name)" : "点击立即切换至「\(node.name)」")
        .accessibilityElement(children: .combine).accessibilityValue(current ? (relay.active ? "使用中" : "已选") : "")
    }
}

private struct RelayRatePlot: View {
    let samples: [RelayTraffic]
    let down: Color
    let up: Color

    var body: some View {
        Canvas { context, size in
            for step in 0...2 {
                let y = (size.height - 1) * CGFloat(step) / 2
                var grid = Path()
                grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(grid, with: .color(.white.opacity(0.13)), style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
            }
            let peak = max(1, samples.filter(\.available).map { max($0.downloadRate, $0.uploadRate) }.max() ?? 0)
            func trace(_ getRate: (RelayTraffic) -> Double, color: Color) {
                var path = Path()
                var inSegment = false
                for (i, sample) in samples.enumerated() {
                    guard sample.available else { inSegment = false; continue }
                    let x = size.width * CGFloat(60 - samples.count + i) / 59
                    let y = 1 + (size.height - 2) * (1 - getRate(sample) / peak)
                    let point = CGPoint(x: x, y: y)
                    if inSegment { path.addLine(to: point) } else { path.move(to: point) }
                    inSegment = true
                }
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
            trace(\.downloadRate, color: down)
            trace(\.uploadRate, color: up)
        }
    }
}

struct MenuRelaySpeed: View {
    @ObservedObject var relay: ProxyController
    var body: some View {
        Text(relay.traffic.available ? "↓ " + RelayQuantity.speed(relay.traffic.downloadRate)
             + "  ↑ " + RelayQuantity.speed(relay.traffic.uploadRate) : "已连接")
            .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(HandworkStyle.inkAccent)
    }
}
