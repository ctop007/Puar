import SwiftUI

struct RelayView: View {
    @ObservedObject var model: ProxyController
    var embedded = false
    @State private var rebuilding = false

    private var queue: [String] { model.draftQueue ?? model.library.queue }
    private var pages: [HandworkSegmentedPicker<String>.Option] {
        [.init(value: "连接", title: "连接", icon: "globe"),
         .init(value: "节点队列", title: "节点", icon: "list-ordered", count: queue.count),
         .init(value: "规则", title: "规则", icon: "waypoints"),
         .init(value: "订阅", title: "订阅", icon: "cloud-download", count: model.library.sources.count),
         .init(value: "日志", title: "日志", icon: "align-left")]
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
                            HandworkIcon("triangle-alert", size: 14, weight: .medium)
                                .foregroundStyle(HandworkTone.warning.ink)
                            Text("本地订阅库未能打开")
                                .font(HandworkStyle.rowTitle)
                            Spacer(minLength: 0)
                            Button("重试打开") { model.retryLoad() }
                                .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                            Button("备份并重建订阅库") { rebuilding = true }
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
            case "节点队列": RelayQueuePage(model: model)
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
        .handworkSlimScrollbars()
        .alert("备份并重建订阅库？", isPresented: $rebuilding) {
            Button("取消", role: .cancel) {}
            Button("备份并重建", role: .destructive) { model.resetUnreadableLibrary() }
                .disabled(!model.readError || model.active || model.starting || model.applying)
        } message: {
            Text("旧文件会保留为备份，新订阅库将从空白开始。")
        }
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
        return model.nodesByID[id]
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
                                HandworkBadge(text: "\(ms) ms", icon: "activity",
                                              tone: ms < 120 ? .accent : (ms < 300 ? .warning : .danger))
                                    .monospacedDigit().accessibilityLabel("最近探测，\(ms) 毫秒")
                            }
                        }
                    } else {
                        Text(verbatim: model.active && model.route == .direct ? "直连 · 127.0.0.1:\(model.activePort)" :
                             "\(model.library.sources.count) 个订阅 · \(model.nodesByID.count) 个节点")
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
            .init(value: .system, title: RelayAccess.system.rawValue, icon: "app-window-mac"),
            .init(value: .tun, title: RelayAccess.tun.rawValue, icon: "globe")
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
            .init(value: RelayRoute.rule, title: RelayRoute.rule.rawValue, icon: "list"),
            .init(value: .global, title: RelayRoute.global.rawValue, icon: "globe"),
            .init(value: .direct, title: RelayRoute.direct.rawValue, icon: "arrow-up-right")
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
                        Text(verbatim: model.activePort == model.port ? String(model.port) : "\(model.activePort)（配置 \(model.port)）")
                            .font(HandworkStyle.rowTitle.monospacedDigit())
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
        let endpoint = "127.0.0.1:\(model.activePort)"
        return "export https_proxy=http://\(endpoint) http_proxy=http://\(endpoint) all_proxy=socks5://\(endpoint)"
    }
}

private struct RelayProbeButton: View {
    @ObservedObject var model: ProxyController

    var body: some View {
        Button { Task { await model.probe() } } label: {
            HandworkLabel("重新探测", icon: "refresh-cw", size: 13)
        }
        .labelStyle(.iconOnly).buttonStyle(HandworkGhostIconButtonStyle())
        .accessibilityLabel("重新探测").help(model.probing ? "正在探测" : "重新探测")
        .disabled(!model.active || model.probing || model.applying)
    }
}

private struct RelayLogPage: View {
    @ObservedObject var model: ProxyController
    @State private var search = ""
    @State private var issuesOnly = false
    @State private var confirmingClear = false

    var body: some View {
        let query = RelaySearch(search)
        let filtering = issuesOnly || !query.isEmpty
        let visible = RelayLogFilter.filter(model.logs, search: query, issuesOnly: issuesOnly)
        let text = visible.reversed().joined(separator: "\n")
        VStack(alignment: .leading, spacing: 10) {
            HandworkCard(padding: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        WorkspaceSearch(placeholder: "搜索日志", query: $search, findShortcut: true)
                        HandworkSegmentedPicker(options: [.init(value: false, title: "全部"), .init(value: true, title: "仅异常")],
                                                selection: $issuesOnly, title: "日志筛选").fixedSize()
                        HandworkBadge(text: filtering ? "\(visible.count) / \(model.logs.count) 条" : "\(visible.count) 条")
                            .monospacedDigit().fixedSize()
                        Button(role: .destructive) { confirmingClear = true } label: {
                            HandworkLabel("清空日志", icon: "trash-2", size: 13).labelStyle(.iconOnly)
                        }
                        .buttonStyle(HandworkGhostIconButtonStyle()).disabled(model.logs.isEmpty)
                        .help("清空全部连接日志").accessibilityLabel("清空日志")
                        RelayCopyButton(title: "复制日志", text: text).help(filtering ? "复制匹配的日志" : "复制全部日志")
                    }
                    HandworkDivider()
                    HStack(spacing: 8) {
                        Picker("核心日志", selection: $model.coreLogLevel) {
                            ForEach(AppLogLevel.allCases, id: \.self) { level in
                                Text(level.displayName).tag(level)
                            }
                        }
                        .pickerStyle(.menu).controlSize(.small).fixedSize()
                        .help("调整 Mihomo 核心写入 mihomo.log 的日志级别")
                        Spacer(minLength: 4)
                        Button {
                            let dir = AppLog.ensureLogDirectory()
                            NSWorkspace.shared.open(dir)
                        } label: {
                            HandworkLabel("打开日志目录", icon: "folder", size: 12)
                        }
                        .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                        .help(AppLog.defaultUserLogDirectory.path)
                        if FileManager.default.fileExists(atPath: AppLog.helperLogDirectory.path) {
                            Button {
                                NSWorkspace.shared.open(AppLog.helperLogDirectory)
                            } label: {
                                HandworkLabel("服务日志", icon: "folder-cog", size: 12)
                            }
                            .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                            .help("打开特权助手与 TUN 核心系统日志目录：/Library/Logs/Puar")
                        }
                    }
                }
            }
            HandworkCard(padding: 0, elevated: true) {
                if visible.isEmpty {
                    HandworkEmptyState(symbol: model.logs.isEmpty ? "terminal" : "search",
                                       title: model.logs.isEmpty ? "暂无连接日志" : "没有匹配的日志",
                                       actionTitle: filtering ? "清除筛选" : nil) {
                        search = ""
                        issuesOnly = false
                    }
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
        .alert("清空全部连接日志？", isPresented: $confirmingClear) {
            Button("取消", role: .cancel) {}
            Button("清空日志", role: .destructive) {
                model.logs.removeAll()
                search = ""
                issuesOnly = false
            }
        } message: {
            Text("将清空当前列表的全部 \(model.logs.count) 条记录，磁盘上的日志文件会保留。")
        }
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
        case "tuic": ("TUIC", .info)
        case "anytls": ("AnyTLS", .accent)
        case "ss": ("SS", .accent)
        default: (kind.uppercased(), .neutral)
        }
        HandworkBadge(text: badge.0, tone: badge.1).fixedSize()
    }
}

struct RelayStatusLight: View {
    let tone: HandworkTone
    let size: CGFloat
    let animates: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    var body: some View {
        ZStack {
            Circle().fill(tone.fill)
            Circle().strokeBorder(tone.ink.opacity(0.22)).padding(size * 0.12)
            Circle().fill(tone.ink)
                .frame(width: size * 0.38, height: size * 0.38)
                .opacity(animates && pulsing && !reduceMotion ? 0.38 : 1)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .onAppear {
            guard animates && !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                pulsing = true
            }
        }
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
                HandworkLabel(title, icon: "copy", size: 12.5).opacity(copiedAt == nil ? 1 : 0)
                if copiedAt != nil { HandworkLabel("已复制", icon: "check", size: 12.5) }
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
