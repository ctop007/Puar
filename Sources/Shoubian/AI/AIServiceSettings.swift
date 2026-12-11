import SwiftUI

struct AIServiceSettings: View {
    @ObservedObject private var store = AIServiceStore.shared
    @State private var editing: EditorRequest?
    @State private var removing: AIProvider?
    @State private var selectedCategory: AIProviderCategory = .all
    @State private var error: String?
    @State private var keyStatuses: [UUID: Bool] = [:]
    @State private var probeResults: [UUID: ProbeResult] = [:]
    @State private var probingIDs: Set<UUID> = []

    private struct EditorRequest: Identifiable {
        let id = UUID()
        let provider: AIProvider
        let preset: AIProviderPreset?
        let isCustomMode: Bool
    }

    private enum ProbeResult {
        case ok(Int)
        case fail(String)
    }

    private var filteredPresets: [AIProviderPreset] {
        guard selectedCategory != .all else { return AIProviderCatalog.presets }
        return AIProviderCatalog.presets.filter { $0.category == selectedCategory }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            configuredSection
            officialCatalogSection
            if let error { HandworkStatusBanner(tone: .danger, message: error) }
        }
        .onAppear { refreshKeyStatuses() }
        .onChange(of: store.configuration.providers) { refreshKeyStatuses() }
        .sheet(item: $editing, onDismiss: { refreshKeyStatuses() }) { request in
            AIProviderEditor(
                provider: request.provider,
                preset: request.preset,
                startInCustomMode: request.isCustomMode,
                store: store
            )
        }
        .alert("删除“" + (removing?.name ?? "") + "”及其密钥？", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { provider in
            Button("删除", role: .destructive) {
                do {
                    try store.remove(provider)
                    probeResults.removeValue(forKey: provider.id)
                    error = nil
                } catch {
                    self.error = error.localizedDescription
                }
            }
            Button("取消", role: .cancel) {}
        }
    }

    /// 区块一：已配置的 AI 服务队列，支持快速切换首选、查看密钥状态与就地测速。
    private var configuredSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("已配置的服务")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .padding(.leading, 4)
                HandworkBadge(text: "\(store.configuration.providers.count)", tone: .neutral)
                Spacer()
                Button {
                    editing = EditorRequest(
                        provider: AIProvider(name: "", format: .chat, baseURL: "", model: "", requiresKey: true),
                        preset: nil,
                        isCustomMode: true
                    )
                } label: {
                    Label("自定义添加", systemImage: "plus")
                }
                .buttonStyle(HandworkSecondaryButtonStyle())
                .controlSize(.small)
            }

            if store.configuration.providers.isEmpty {
                HandworkCard(padding: 20) {
                    HandworkEmptyState(
                        symbol: "cpu",
                        title: "尚未配置 AI 服务",
                        detail: "从下方选择常用官方厂商，只需填写 API Key 即可快速启用，也可自定义兼容接口。"
                    )
                }
            } else {
                HandworkCard(padding: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(store.configuration.providers.enumerated()), id: \.element.id) { index, provider in
                            if index > 0 { PreferenceRule() }
                            configuredRow(provider, index: index)
                        }
                    }
                }
            }
        }
    }

    private func configuredRow(_ provider: AIProvider, index: Int) -> some View {
        let preset = provider.matchedPreset
        let hasKey = keyStatuses[provider.id] ?? false
        let isProbing = probingIDs.contains(provider.id)
        let probe = probeResults[provider.id]

        return HStack(spacing: 12) {
            AIProviderIconView(preset: preset, fallbackProtocol: provider.format, size: 34)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(provider.name)
                        .font(HandworkStyle.rowTitle)
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)
                    if index == 0 {
                        HandworkBadge(text: "首选", tone: .accent, dot: true)
                    }
                    if !provider.requiresKey {
                        HandworkBadge(text: "本机免密", tone: .info)
                    } else if hasKey {
                        HandworkBadge(text: "已配 Key", tone: .accent)
                    } else {
                        HandworkBadge(text: "待填 Key", tone: .warning)
                    }
                }

                HStack(spacing: 6) {
                    Text(provider.format.shortLabel)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(HandworkStyle.canvas, in: HandworkStyle.shape(4))
                    Text(verbatim: provider.model)
                        .font(HandworkStyle.caption.monospaced())
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let probe {
                        switch probe {
                        case .ok(let ms):
                            HandworkBadge(text: "\(ms) ms", icon: "checkmark", tone: .accent)
                        case .fail(let msg):
                            Text(msg)
                                .font(HandworkStyle.micro)
                                .foregroundStyle(HandworkStyle.dangerInk)
                                .lineLimit(1)
                                .help(msg)
                        }
                    }
                }
            }

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                if provider.requiresKey && !hasKey {
                    Button("填写 Key") {
                        openEditor(for: provider)
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle())
                    .controlSize(.small)
                } else if index > 0 {
                    Button("设为首选") {
                        store.setPrimary(provider)
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.small)
                }

                Button {
                    quickProbe(provider)
                } label: {
                    if isProbing {
                        ProgressView().controlSize(.mini).frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "bolt")
                    }
                }
                .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                .disabled(isProbing)
                .help("测试连接与延迟")
                .accessibilityLabel("测试 " + provider.name)

                Button { store.move(provider, by: -1) } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                    .help("上移").accessibilityLabel("上移 " + provider.name)
                    .disabled(index == 0)

                Button { store.move(provider, by: 1) } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                    .help("下移").accessibilityLabel("下移 " + provider.name)
                    .disabled(index == store.configuration.providers.count - 1)

                Button { openEditor(for: provider) } label: { Image(systemName: "pencil") }
                    .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                    .help("编辑服务").accessibilityLabel("编辑 " + provider.name)

                Button { removing = provider } label: { Image(systemName: "trash") }
                    .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                    .help("删除服务").accessibilityLabel("删除 " + provider.name)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    /// 区块二：官方厂商预设网格，参考 Magpie / CC Switch，一键选定厂商仅需填 API Key。
    private var officialCatalogSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("官方服务快速接入")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textSecondary)
                    Text("选择官方厂商仅需填写 API Key 即可使用，也可自定义中转地址与协议")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textTertiary)
                }
                .padding(.leading, 4)
                Spacer()
            }

            HStack(spacing: 6) {
                ForEach(AIProviderCategory.allCases) { category in
                    let selected = selectedCategory == category
                    Button {
                        selectedCategory = category
                    } label: {
                        Text(category.rawValue)
                            .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                            .padding(.horizontal, 10).frame(height: 25)
                            .background(selected ? HandworkStyle.softAccent : HandworkStyle.surface, in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(selected ? HandworkStyle.accent.opacity(0.45) : HandworkStyle.stroke, lineWidth: 0.75)
                            }
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }

            let columns = [GridItem(.adaptive(minimum: 168, maximum: 240), spacing: 10)]
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(filteredPresets) { preset in
                    let configured = store.configuration.providers.first { $0.matchedPreset?.id == preset.id }
                    PresetCatalogCard(preset: preset, isAdded: configured != nil) {
                        if let configured {
                            openEditor(for: configured)
                        } else {
                            editing = EditorRequest(
                                provider: preset.makeProvider(),
                                preset: preset,
                                isCustomMode: false
                            )
                        }
                    }
                }
                CustomProviderCard {
                    editing = EditorRequest(
                        provider: AIProvider(name: "", format: .chat, baseURL: "", model: "", requiresKey: true),
                        preset: nil,
                        isCustomMode: true
                    )
                }
            }
        }
    }

    private func openEditor(for provider: AIProvider) {
        let preset = provider.matchedPreset
        let isCustom = preset == nil || !provider.usesOfficialEndpoint
        editing = EditorRequest(provider: provider, preset: preset, isCustomMode: isCustom)
    }

    private func refreshKeyStatuses() {
        var latest: [UUID: Bool] = [:]
        for provider in store.configuration.providers {
            guard provider.requiresKey, let endpoint = try? provider.endpoint else {
                latest[provider.id] = false
                continue
            }
            let direct = (try? AIServiceKeychain.hasKey(for: endpoint, provider: provider.id)) ?? false
            let legacy = provider.usesLegacyKey(endpoint) && ((try? AIServiceKeychain.hasKey(for: endpoint)) ?? false)
            latest[provider.id] = direct || legacy
        }
        keyStatuses = latest
    }

    private func quickProbe(_ provider: AIProvider) {
        guard !probingIDs.contains(provider.id) else { return }
        probingIDs.insert(provider.id)
        probeResults.removeValue(forKey: provider.id)
        Task {
            defer { probingIDs.remove(provider.id) }
            do {
                let ms = try await AIProviderEditor.test(provider: provider, key: nil)
                probeResults[provider.id] = .ok(ms)
            } catch {
                probeResults[provider.id] = .fail(error.localizedDescription)
            }
        }
    }
}

private struct PresetCatalogCard: View {
    let preset: AIProviderPreset
    let isAdded: Bool
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.card)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 9) {
                    AIProviderIconView(preset: preset, fallbackProtocol: preset.format, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preset.shortName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(HandworkStyle.textPrimary)
                            .lineLimit(1)
                        Text(preset.format.shortLabel)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(HandworkStyle.textTertiary)
                    }
                    Spacer(minLength: 0)
                    if isAdded {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(HandworkStyle.inkAccent)
                            .help("已配置，点击可快速编辑")
                    } else {
                        Image(systemName: "plus.circle")
                            .font(.system(size: 13))
                            .foregroundStyle(hovered ? HandworkStyle.inkAccent : HandworkStyle.textTertiary)
                    }
                }
                Text(preset.tagline)
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .lineLimit(1)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovered ? HandworkStyle.surfaceElevated : HandworkStyle.surface, in: shape)
            .overlay {
                shape.strokeBorder(
                    hovered ? HandworkStyle.accent.opacity(0.6) : (isAdded ? HandworkStyle.accent.opacity(0.28) : HandworkStyle.stroke),
                    lineWidth: hovered ? 1 : HandworkStyle.hairline(scale)
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(preset.name + (isAdded ? "，已添加" : "，快速添加"))
    }
}

private struct CustomProviderCard: View {
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.card)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 9) {
                    ZStack {
                        HandworkStyle.shape(9).fill(HandworkStyle.softAccent)
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(HandworkStyle.inkAccent)
                    }
                    .frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("自定义协议 / 网关")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(HandworkStyle.textPrimary)
                            .lineLimit(1)
                        Text("OpenAI / Claude / Gemini")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(HandworkStyle.textTertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                Text("自由配置中转地址、协议与认证方式")
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .lineLimit(1)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovered ? HandworkStyle.softAccent.opacity(0.6) : HandworkStyle.surface.opacity(0.6), in: shape)
            .overlay {
                shape.strokeBorder(
                    hovered ? HandworkStyle.accent : HandworkStyle.strokeStrong,
                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct AIProviderEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: AIServiceStore
    @State private var draft: AIProvider
    @State private var key = ""
    @State private var showKey = false
    @State private var deleteKey = false
    @State private var hasKey = false
    @State private var showAdvanced: Bool
    @State private var probe: Task<Void, Never>?
    @State private var message = ""
    @State private var success = false
    @FocusState private var keyFieldFocused: Bool

    let original: AIProvider
    let preset: AIProviderPreset?
    let isCustomMode: Bool

    init(provider: AIProvider, preset: AIProviderPreset?, startInCustomMode: Bool, store: AIServiceStore) {
        self.original = provider
        self.preset = preset
        self.isCustomMode = startInCustomMode
        self.store = store
        _draft = State(initialValue: provider)
        _showAdvanced = State(initialValue: startInCustomMode || preset == nil)
    }

    private var isEditingExisting: Bool {
        store.configuration.providers.contains(where: { $0.id == original.id })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            editorHeader

            if let preset, !isCustomMode {
                officialQuickForm(preset)
            } else {
                customFullForm
            }

            if !message.isEmpty {
                HandworkStatusBanner(tone: success ? .accent : .warning, message: message)
            }

            HandworkDivider()

            HStack(spacing: 8) {
                Button(probe == nil ? "测试连接" : "测试中…", action: testConnection)
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .disabled(probe != nil)
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(isEditingExisting ? "保存更改" : "保存并启用", action: save)
                    .buttonStyle(HandworkPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 490)
        .background(HandworkStyle.canvas)
        .tint(HandworkStyle.accent)
        .onAppear {
            if !isCustomMode && draft.requiresKey {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { keyFieldFocused = true }
            }
        }
        .onDisappear { probe?.cancel() }
        .onChange(of: draft) { cancelProbe() }
        .onChange(of: key) { cancelProbe() }
        .task(id: (try? draft.endpoint.base) ?? URL(fileURLWithPath: "/")) {
            hasKey = false
            guard let endpoint = try? draft.endpoint else { return }
            do {
                let exists = try AIServiceKeychain.hasKey(for: endpoint, provider: draft.id)
                hasKey = try exists || (draft.usesLegacyKey(endpoint) && AIServiceKeychain.hasKey(for: endpoint))
            } catch { message = error.localizedDescription }
        }
        .onChange(of: draft.baseURL) { key = ""; deleteKey = false }
        .onChange(of: draft.format) { old, new in
            if new == .anthropic && draft.baseURL == "https://api.openai.com/v1" {
                draft.baseURL = "https://api.anthropic.com/v1"
            } else if old == .anthropic && draft.baseURL == "https://api.anthropic.com/v1" {
                draft.baseURL = "https://api.openai.com/v1"
            } else if new == .gemini && (draft.baseURL.isEmpty || draft.baseURL == "https://api.openai.com/v1") {
                draft.baseURL = "https://generativelanguage.googleapis.com/v1beta"
            }
        }
    }

    private var editorHeader: some View {
        HStack(spacing: 12) {
            AIProviderIconView(preset: preset, fallbackProtocol: draft.format, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(preset != nil && !isCustomMode ? preset!.name : (isEditingExisting ? "编辑自定义 AI 服务" : "添加自定义 AI 服务"))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textPrimary)
                    if preset != nil && !isCustomMode {
                        HandworkBadge(text: "官方方式", tone: .accent)
                    }
                }
                Text(preset != nil && !isCustomMode ? preset!.tagline : "支持 OpenAI / Anthropic / Gemini 及任意兼容中转接口")
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
            }
            Spacer()
            if let consoleURL = preset?.consoleURL {
                Link(destination: consoleURL) {
                    Label("获取 Key", systemImage: "arrow.up.right")
                        .font(HandworkStyle.caption)
                }
                .buttonStyle(HandworkSecondaryButtonStyle())
                .controlSize(.small)
                .help("打开官方控制台获取 API Key")
            }
        }
    }

    /// 官方快速接入表单：只需填 API Key 与挑选模型，中转与协议收纳在可展开高级选项内。
    private func officialQuickForm(_ preset: AIProviderPreset) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if draft.requiresKey {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("API Key")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(HandworkStyle.textPrimary)
                        Spacer()
                        if hasKey && key.isEmpty {
                            Button(deleteKey ? "撤销移除" : "移除已存密钥") {
                                deleteKey.toggle()
                                cancelProbe()
                            }
                            .buttonStyle(.plain)
                            .font(HandworkStyle.caption)
                            .foregroundStyle(deleteKey ? HandworkStyle.inkAccent : HandworkStyle.dangerInk)
                        }
                    }
                    apiKeyField(placeholder: hasKey && !deleteKey ? "已安全保存至钥匙串，输入新密钥可替换" : preset.keyPlaceholder)
                }
            } else {
                HandworkStatusBanner(tone: .info, icon: "desktopcomputer", message: "本机服务无需 API Key，默认连接 \(draft.baseURL)")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("模型")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textPrimary)
                TextField("输入或点选下方推荐模型", text: $draft.model)
                    .modifier(PreferenceInputStyle())
                if !preset.suggestedModels.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(preset.suggestedModels, id: \.self) { model in
                                let selected = draft.model == model
                                Button {
                                    draft.model = model
                                } label: {
                                    Text(verbatim: model)
                                        .font(.system(size: 11, weight: selected ? .semibold : .regular).monospaced())
                                        .foregroundStyle(selected ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                                        .padding(.horizontal, 8).frame(height: 22)
                                        .background(selected ? HandworkStyle.softAccent : HandworkStyle.surface, in: Capsule())
                                        .overlay {
                                            Capsule().strokeBorder(selected ? HandworkStyle.accent.opacity(0.5) : HandworkStyle.stroke, lineWidth: 0.75)
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            DisclosureGroup("自定义接口地址与协议（可选）", isExpanded: $showAdvanced) {
                VStack(alignment: .leading, spacing: 10) {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                        GridRow {
                            Text("显示名称").font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                            TextField("服务名称", text: $draft.name).modifier(PreferenceInputStyle())
                        }
                        GridRow {
                            Text("请求协议").font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                            Picker("请求协议", selection: $draft.format) {
                                ForEach(AIProtocol.allCases) { Text($0.rawValue).tag($0) }
                            }
                            .labelsHidden()
                        }
                        GridRow {
                            Text("接口地址").font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                            TextField("https://…/v1", text: $draft.baseURL).modifier(PreferenceInputStyle())
                        }
                        GridRow {
                            Text("鉴权方式").font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                            Toggle("使用 API Key 认证", isOn: $draft.requiresKey)
                                .toggleStyle(HandworkSwitchToggleStyle())
                        }
                    }
                    if !draft.usesOfficialEndpoint {
                        Button("恢复官方默认地址与协议") {
                            draft.baseURL = preset.baseURL
                            draft.format = preset.format
                            draft.requiresKey = preset.requiresKey
                        }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                }
                .padding(.top, 10)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(HandworkStyle.textSecondary)
        }
    }

    /// 自定义服务完整表单：可自由配置任意兼容协议、中转地址、模型和认证方式。
    private var customFullForm: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 12) {
            GridRow {
                Text("名称").font(HandworkStyle.bodyFont)
                TextField("例如：中转站 / 公司内网网关", text: $draft.name)
                    .modifier(PreferenceInputStyle())
            }
            GridRow {
                Text("协议").font(HandworkStyle.bodyFont)
                Picker("协议", selection: $draft.format) {
                    ForEach(AIProtocol.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
            }
            GridRow {
                Text("服务地址").font(HandworkStyle.bodyFont)
                TextField(draft.format == .gemini ? "https://generativelanguage.googleapis.com/v1beta" : "https://…/v1", text: $draft.baseURL)
                    .modifier(PreferenceInputStyle())
            }
            GridRow {
                Text("模型").font(HandworkStyle.bodyFont)
                TextField("模型 ID，如 gpt-4o-mini", text: $draft.model)
                    .modifier(PreferenceInputStyle())
            }
            GridRow {
                Text("认证").font(HandworkStyle.bodyFont)
                Toggle("使用 API Key", isOn: $draft.requiresKey)
                    .toggleStyle(HandworkSwitchToggleStyle())
            }
            if draft.requiresKey {
                GridRow {
                    Text("API Key").font(HandworkStyle.bodyFont)
                    VStack(alignment: .trailing, spacing: 6) {
                        apiKeyField(placeholder: hasKey && !deleteKey ? "已保存，输入新密钥可替换" : "输入 API Key")
                        if hasKey && key.isEmpty {
                            Button(deleteKey ? "撤销移除" : "移除已存密钥") {
                                deleteKey.toggle()
                                cancelProbe()
                            }
                            .buttonStyle(.plain)
                            .font(HandworkStyle.caption)
                            .foregroundStyle(deleteKey ? HandworkStyle.inkAccent : HandworkStyle.dangerInk)
                        }
                    }
                }
            }
        }
    }

    private func apiKeyField(placeholder: String) -> some View {
        Group {
            if showKey {
                TextField(placeholder, text: $key)
            } else {
                SecureField(placeholder, text: $key)
            }
        }
        .focused($keyFieldFocused)
        .modifier(PreferenceInputStyle {
            Button {
                showKey.toggle()
            } label: {
                Image(systemName: showKey ? "eye.slash" : "eye")
                    .font(.system(size: 12))
                    .foregroundStyle(HandworkStyle.textSecondary)
            }
            .buttonStyle(.plain)
            .help(showKey ? "隐藏密钥" : "显示密钥")
        })
    }

    private func cancelProbe() { probe?.cancel(); probe = nil; message = ""; success = false }

    private func testConnection() {
        cancelProbe()
        let provider = draft
        let entered = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let removing = deleteKey
        probe = Task {
            defer { if !Task.isCancelled { probe = nil } }
            do {
                if provider.requiresKey && removing && entered.isEmpty { throw AIServiceError.missingKey }
                let override = provider.requiresKey && !entered.isEmpty ? entered : nil
                let ms = try await Self.test(provider: provider, key: override)
                try Task.checkCancellation()
                success = true
                message = "连接正常 · 响应延迟 " + String(ms) + " ms"
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
            }
        }
    }

    nonisolated static func test(provider: AIProvider, key: String?) async throws -> Int {
        let client = try AIServiceClient(provider: provider, key: key)
        let start = ContinuousClock.now
        _ = try await client.complete(system: "Reply briefly.", input: "OK?", timeout: 15)
        return Int(start.duration(to: .now) / .milliseconds(1))
    }

    private func save() {
        cancelProbe()
        do {
            var provider = draft
            let endpoint = try provider.endpoint
            provider.baseURL = endpoint.base.absoluteString
            provider.model = endpoint.model
            provider.name = provider.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !provider.name.isEmpty else { message = "请填写服务名称。"; return }
            let entered = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !entered.isEmpty && provider.requiresKey { try AIServiceKeychain.set(entered, for: endpoint, provider: provider.id) }
            else if deleteKey {
                try AIServiceKeychain.set("", for: endpoint, provider: provider.id)
                if provider.usesLegacyKey(endpoint) { try AIServiceKeychain.set("", for: endpoint) }
            }
            let isNew = !store.configuration.providers.contains(where: { $0.id == provider.id })
            store.save(provider)
            if isNew {
                // 新接入的官方或自定义服务默认加入翻译可用队列，减少重复勾选步骤。
                store.configuration.translationServices.insert(provider.id)
            }
            dismiss()
        } catch { message = error.localizedDescription }
    }
}
