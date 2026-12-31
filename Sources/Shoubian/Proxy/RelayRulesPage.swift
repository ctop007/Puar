import SwiftUI
import UniformTypeIdentifiers

struct RelayRulesPage: View {
    @ObservedObject var model: ProxyController
    enum Section { case rules, effective, connections }
    @State var section = Section.rules
    @State private var kind = RelayRuleKind.domain
    @State private var value = ""
    @State private var action = RelayRuleAction.direct
    @State private var noResolve = true
    @State private var connectionSearch = ""
    @State private var showCustomRules = true
    @State private var importing = false
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HandworkSegmentedPicker(options: [
                .init(value: Section.rules, title: "分流规则"),
                .init(value: .effective, title: "最终规则"),
                .init(value: .connections, title: "最近连接")
            ], selection: $section, title: "规则与连接").fixedSize()
            switch section {
            case .rules:
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ruleHealthBanners
                        customRules
                        presets
                        if !model.library.appendedRules.isEmpty { appendedRules }
                        if !model.library.excludedRules.isEmpty { excludedRules }
                        finalRule
                    }.padding(.vertical, 2)
                }
            case .effective:
                RelayEffectiveRules(model: model)
            case .connections:
                recentConnections
                    .onAppear { model.setConnectionDetailVisible(true) }
                    .onDisappear { model.setConnectionDetailVisible(false) }
            }
        }
        .onAppear { showCustomRules = model.library.rules.count <= 20 }
    }

    private var customRules: some View {
        HandworkCard {
            VStack(alignment: .leading, spacing: 9) {
                HandworkSectionHeader(title: "自定义规则", count: model.library.rules.count) {
                    transferMenu
                    let label = showCustomRules ? "折叠自定义规则" : "展开自定义规则"
                    Button { showCustomRules.toggle() } label: {
                        HandworkLabel(label, icon: showCustomRules ? "chevron-up" : "chevron-down", size: 12).labelStyle(.iconOnly)
                    }.buttonStyle(HandworkGhostIconButtonStyle()).help(label)
                }
                if showCustomRules {
                    addRuleFields
                    if model.library.rules.count > 20 || !search.isEmpty {
                        WorkspaceSearch(placeholder: "搜索自定义规则", query: $search, findShortcut: true)
                    }
                    ruleRows(model.library.rules, search: search)
                }
            }
        }.disabled(model.applying || model.starting || importing)
    }

    private var transferMenu: some View {
        Menu {
            Button("导入规则…", action: chooseImport)
            Button("导出规则…", action: chooseExport)
        } label: { HandworkLabel("导入导出", icon: "arrow-up-down", size: 12) }
        .fixedSize()
    }

    private func chooseImport() {
        let panel = NSOpenPanel()
        panel.title = "导入代理规则"
        panel.prompt = "导入"
        panel.allowedContentTypes = [.json, .plainText] + ["yaml", "yml"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let file = panel.url else { return }
        importing = true
        Task {
            defer { importing = false }
            if await model.importRules(from: file) {
                search = ""
                showCustomRules = model.library.rules.count <= 20
            }
        }
    }

    private func chooseExport() {
        let panel = NSSavePanel()
        panel.title = "导出代理规则"
        panel.prompt = "导出"
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "轻拾-代理规则.json"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        model.exportRules(to: file)
    }

    private var addRuleFields: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Picker("匹配类型", selection: $kind) {
                    ForEach(RelayRuleKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden().fixedSize()
                TextField(matchExample, text: $value).relayInput().onSubmit(add)
                Picker("策略", selection: $action) {
                    ForEach(RelayRuleAction.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().fixedSize()
                Button("添加", action: add).buttonStyle(HandworkPrimaryButtonStyle())
                    .disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if kind.isIP { Toggle("跳过 DNS 解析", isOn: $noResolve).toggleStyle(.checkbox) }
        }
    }

    private var matchExample: String {
        switch kind {
        case .ipv4, .ipv6: "地址或网段"
        case .regex: #"(^|\.)example\.com$"#
        default: "example.com"
        }
    }

    private var appendedRules: some View {
        HandworkCard {
            VStack(alignment: .leading, spacing: 9) {
                HandworkSectionHeader(title: "订阅后规则", count: model.library.appendedRules.count)
                ruleRows(model.library.appendedRules, appended: true)
            }
        }.disabled(model.applying || model.starting || importing)
    }

    private var excludedRules: some View {
        HandworkCard {
            LazyVStack(alignment: .leading, spacing: 9) {
                HandworkSectionHeader(title: "排除的订阅规则", count: model.library.excludedRules.count)
                ForEach(model.library.excludedRules, id: \.self) { rule in
                    HStack {
                        Text(verbatim: rule).lineLimit(1).truncationMode(.middle).help(rule)
                        Spacer()
                        Button { Task { await model.removeRuleExclusion(rule) } } label: {
                            HandworkLabel("取消排除", icon: "circle-minus", size: 12.5).labelStyle(.iconOnly)
                        }.buttonStyle(HandworkGhostIconButtonStyle()).help("取消排除")
                    }
                }
            }
        }.disabled(model.applying || model.starting || importing)
    }

    private func ruleRows(_ rules: [RelayRule], appended: Bool = false, search: String = "") -> some View {
        let query = RelaySearch(search)
        let rows = rules.enumerated().filter { query.matches($0.element) }
        return LazyVStack(alignment: .leading, spacing: 9) {
            if !query.isEmpty, rows.isEmpty { Text("没有匹配的规则").foregroundStyle(.secondary) }
            ForEach(rows, id: \.element.id) { i, rule in
                HandworkDivider()
                HStack {
                    Text(rule.kind.title).foregroundStyle(.secondary)
                    Text(verbatim: rule.value).lineLimit(1).truncationMode(.middle).help(rule.wire)
                    Spacer()
                    Picker("规则策略", selection: Binding(get: { rule.action }, set: { target in
                        Task { await model.editRule(rule.id, appended: appended, edit: .changeAction(target)) }
                    })) {
                        ForEach(RelayRuleAction.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden().frame(width: 72).help("更改策略，保留规则优先级")
                    Button { Task { await model.editRule(rule.id, appended: appended, edit: .move(-1)) } } label: { HandworkIcon("arrow-up", size: 12) }
                        .disabled(i == 0 || !query.isEmpty).help("上移规则").accessibilityLabel("上移规则")
                    Button { Task { await model.editRule(rule.id, appended: appended, edit: .move(1)) } } label: { HandworkIcon("arrow-down", size: 12) }
                        .disabled(i == rules.count - 1 || !query.isEmpty).help("下移规则").accessibilityLabel("下移规则")
                    Button {
                        Task { await model.editRule(rule.id, appended: appended, edit: .remove) }
                    } label: { HandworkIcon("circle-minus", size: 12.5) }.help("删除规则").accessibilityLabel("删除规则")
                }.buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
            }
        }
    }

    private func add() {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        Task {
            if await model.saveRule(kind: kind, value: value, action: action, noResolve: kind.isIP && noResolve) {
                value = ""
                search = ""
            }
        }
    }

    @ViewBuilder
    private var ruleHealthBanners: some View {
        let misconfigured = model.library.misconfiguredDirectPresets
        if !misconfigured.isEmpty {
            let names = misconfigured.map(\.title).joined(separator: "、")
            HandworkStatusBanner(
                tone: .warning,
                message: "「\(names)」当前未设为「直连」，会导致对应国内域名和内网流量被送往代理节点并明显变慢。",
                actionTitle: "一键改为直连"
            ) {
                Task { await model.fixMisconfiguredDirectPresets() }
            }
            .disabled(model.applying || model.starting)
        } else if model.route == .rule,
                  !model.library.hasConfiguredDirectRouting,
                  let chinaPreset = RelayRulePreset.all.first(where: { $0.id == "cn-common" }) {
            HandworkStatusBanner(
                tone: .info,
                message: "当前未配置任何国内直连规则，规则模式下大部分国内流量将走默认代理。",
                actionTitle: "启用国内通用直连"
            ) {
                Task { await model.setPreset(chinaPreset, action: .direct) }
            }
            .disabled(model.applying || model.starting)
        }
    }

    private var presets: some View {
        HandworkCard {
            VStack(alignment: .leading, spacing: 10) {
                HandworkSectionHeader(title: "常用预设")
                ForEach(RelayRulePreset.all) { preset in
                    let currentAction = model.library.presetActions[preset.id]
                    let isDirectMisconfigured = preset.defaultAction == .direct && currentAction != nil && currentAction != .direct
                    let menuOptions: [RelayRuleAction?] = [nil, preset.defaultAction] + RelayRuleAction.allCases.filter { $0 != preset.defaultAction }
                    HStack(spacing: 7) {
                        Text(preset.title)
                        if let url = preset.source {
                            Link(destination: url) { HandworkIcon("square-arrow-out-up-right", size: 12.5) }
                                .accessibilityLabel(preset.title + "规则来源").help("查看规则来源")
                        }
                        if isDirectMisconfigured {
                            HandworkBadge(text: "建议直连", tone: .warning)
                        }
                        Spacer()
                        Text("\(preset.entries.count) 条").font(HandworkStyle.caption).foregroundStyle(.secondary)
                        Picker(preset.title, selection: Binding(get: { model.library.presetActions[preset.id] }, set: { selected in
                            Task { await model.setPreset(preset, action: selected) }
                        })) {
                            ForEach(menuOptions, id: \.self) { option in
                                Text(presetOptionTitle(option, defaultAction: preset.defaultAction)).tag(option)
                            }
                        }.labelsHidden().frame(width: 112)
                    }
                }
            }
        }.disabled(model.applying || model.starting)
    }

    private func presetOptionTitle(_ action: RelayRuleAction?, defaultAction: RelayRuleAction) -> String {
        guard let action else { return "停用" }
        return action == defaultAction ? "\(action.rawValue)（推荐）" : action.rawValue
    }

    private func actionTone(_ action: RelayRuleAction) -> HandworkTone {
        switch action {
        case .direct: .accent
        case .proxy: .info
        case .reject: .danger
        }
    }

    private var finalRule: some View {
        HandworkCard {
            HStack {
                Text("未命中规则时")
                Spacer()
                Picker("未命中规则时", selection: Binding(get: { model.library.fallback }, set: { target in
                    Task { await model.setFallback(target) }
                })) {
                    Text("跟随订阅").tag(nil as RelayRuleAction?)
                    ForEach(RelayRuleAction.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }.labelsHidden().frame(width: 90).disabled(model.applying || model.starting)
            }
        }
    }

    private var recentConnections: some View {
        let query = RelaySearch(connectionSearch)
        let rows = query.isEmpty ? model.connections : model.connections.filter { query.matches($0) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                WorkspaceSearch(placeholder: "搜索目标、规则或策略", query: $connectionSearch, findShortcut: true)
                HandworkBadge(text: "\(rows.count) 条").monospacedDigit()
            }
            ScrollView {
                HandworkCard {
                    if model.connections.isEmpty {
                        HandworkEmptyState(symbol: "network", title: model.active ? "等待新连接" : "代理未连接")
                    } else if rows.isEmpty {
                        HandworkEmptyState(symbol: "magnifyingglass", title: "没有匹配的连接",
                                           actionTitle: "清除搜索") { connectionSearch = "" }
                    } else {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(rows) { connection in
                                connectionRow(connection)
                                HandworkDivider()
                            }
                        }
                    }
                }.padding(.vertical, 2)
            }
        }
    }

    private func connectionRow(_ connection: RelayRequestRecord) -> some View {
        HStack(spacing: 7) {
            Circle().fill(connection.open ? HandworkStyle.accent : Color.secondary).frame(width: 6, height: 6)
                .accessibilityLabel(connection.open ? "进行中" : "已结束")
            Text(verbatim: connection.target).lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled).help(connection.target).layoutPriority(1)
            Spacer(minLength: 2)
            if let outbound = connection.outbound {
                HandworkBadge(text: outbound.rawValue, tone: actionTone(outbound)).fixedSize()
            }
            Text(verbatim: connection.ruleSummary).foregroundStyle(.secondary).font(HandworkStyle.caption)
                .lineLimit(1).truncationMode(.middle).help(connection.ruleSummary)
            Menu("添加规则") {
                ForEach(RelayRuleAction.allCases, id: \.self) { action in
                    Button(action.rawValue) { Task { await model.addConnectionRule(connection.target, action: action) } }
                }
            }.fixedSize().disabled(model.applying || model.starting)
        }
    }
}

private struct RelayEffectiveRules: View {
    let model: ProxyController
    @State private var search = ""
    @State private var rules = [RelayEffectiveRule]()

    var body: some View {
        let query = RelaySearch(search)
        let rows = query.isEmpty ? rules : rules.filter { query.matches($0.searchable) }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                WorkspaceSearch(placeholder: "搜索域名、网段或策略", query: $search, findShortcut: true)
                HandworkBadge(text: query.isEmpty ? "\(rows.count) 条" : "\(rows.count) / \(rules.count) 条")
                    .monospacedDigit()
            }
            ScrollView {
                HandworkCard {
                    LazyVStack(alignment: .leading, spacing: 9) {
                        if rows.isEmpty {
                            HandworkEmptyState(symbol: "magnifyingglass", title: "没有匹配的规则",
                                               actionTitle: "清除搜索") { search = "" }
                        }
                        ForEach(rows) { row in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(String(row.id)).font(HandworkStyle.caption.monospacedDigit())
                                    .foregroundStyle(HandworkStyle.textSecondary).frame(minWidth: 34, alignment: .trailing)
                                Text(verbatim: row.wire).font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .accessibilityLabel("最终规则 · 从上往下匹配")
                .padding(.vertical, 2)
            }
        }
        // 流量更新时不重新展开数千条预设与订阅规则。
        .onReceive(model.$library) { library in
            rules = library.effectiveRules.enumerated().map { RelayEffectiveRule(index: $0.offset, wire: $0.element) }
        }
    }
}
