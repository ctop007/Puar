import SwiftUI

struct AIServiceSettings: View {
    @ObservedObject var store = AIServiceStore.shared
    @State private var editing: EditorRequest?
    @State private var removing: AIProvider?
    @State private var selectedCategory: AIProviderCategory = .all
    @State private var error: String?
    @State private var keyStatuses: [UUID: Bool] = [:]
    @State private var probeResults: [UUID: ProbeResult] = [:]
    @State private var probes: [UUID: Task<Void, Never>] = [:]
    @State private var query = ""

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
        AIProviderCatalog.search(query, category: selectedCategory)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            configuredSection
            officialCatalogSection
            if let error { HandworkStatusBanner(tone: .danger, message: error) }
        }
        .onAppear { refreshKeyStatuses() }
        .onDisappear {
            probes.values.forEach { $0.cancel() }
            probes.removeAll()
        }
        .onChange(of: store.configuration.providers) { previous, current in
            for provider in previous where !current.contains(provider) { cancelProbe(provider.id) }
            refreshKeyStatuses()
        }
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
                    cancelProbe(provider.id)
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
                        title: "尚未配置 AI 服务"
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
        let isProbing = probes[provider.id] != nil
        let isPrimary = store.configuration.translationQueue.first?.id == provider.id
        let probe = probeResults[provider.id]

        return HStack(spacing: 12) {
            AIProviderIconView(preset: preset, fallbackProtocol: provider.format, size: 34)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(provider.name)
                        .font(HandworkStyle.rowTitle)
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1).help(provider.name)
                    if isPrimary {
                        HandworkBadge(text: "首选", tone: .accent, dot: true)
                    } else if !store.configuration.translationServices.contains(provider.id) {
                        HandworkBadge(text: "未启用", tone: .neutral)
                    }
                    if !provider.requiresKey {
                        HandworkBadge(text: "免密", tone: .info)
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
                        .truncationMode(.middle).help(provider.model)
                    if case .ok(let ms) = probe {
                        HandworkBadge(text: "\(ms) ms", icon: "checkmark", tone: .accent)
                    }
                }
                if case .fail(let msg) = probe {
                    Text(msg).font(HandworkStyle.caption).foregroundStyle(HandworkStyle.dangerInk)
                        .fixedSize(horizontal: false, vertical: true)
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
                } else if !isPrimary {
                    Button("设为首选") {
                        store.setPrimary(provider)
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.small)
                }

                if !provider.requiresKey || hasKey {
                    Button {
                        if isProbing { cancelProbe(provider.id) } else { quickProbe(provider) }
                    } label: {
                        Image(systemName: isProbing ? "stop.circle" : "bolt")
                    }
                    .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                    .help(isProbing ? "取消测试" : "测试连接与延迟")
                    .accessibilityLabel((isProbing ? "取消测试 " : "测试 ") + provider.name)
                }

                Button { openEditor(for: provider) } label: { Image(systemName: "pencil") }
                    .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                    .help("编辑服务").accessibilityLabel("编辑 " + provider.name)
                Menu {
                    Button { store.move(provider, by: -1) } label: { Label("上移", systemImage: "arrow.up") }
                        .disabled(index == 0)
                    Button { store.move(provider, by: 1) } label: { Label("下移", systemImage: "arrow.down") }
                        .disabled(index == store.configuration.providers.count - 1)
                    Divider()
                    Button(role: .destructive) { removing = provider } label: { Label("删除服务", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 22, height: 22)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("排序或删除服务").accessibilityLabel(provider.name + " 的更多操作")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private var officialCatalogSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("添加服务").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textSecondary).padding(.leading, 4)
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(HandworkStyle.textSecondary)
                    TextField("搜索服务或模型", text: $query).textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(HandworkStyle.textSecondary)
                        }.buttonStyle(.plain).accessibilityLabel("清空搜索")
                    }
                }
                .padding(.horizontal, 8).frame(maxWidth: 200, minHeight: 28)
                .background(HandworkStyle.surface, in: HandworkStyle.shape(HandworkStyle.Radius.button))
                Menu {
                    Picker("类别", selection: $selectedCategory) {
                        ForEach(AIProviderCategory.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.inline)
                } label: {
                    Label(selectedCategory.rawValue, systemImage: "line.3.horizontal.decrease")
                }.fixedSize().accessibilityLabel("服务类别").accessibilityValue(selectedCategory.rawValue)
            }
            if filteredPresets.isEmpty {
                HandworkCard(padding: 16) {
                    HStack {
                        Text("没有匹配的服务").font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                        Spacer()
                        Button("清除筛选") { query = ""; selectedCategory = .all }
                            .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                    }
                }
            }
            let columns = [GridItem(.adaptive(minimum: 168, maximum: 240), spacing: 10)]
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(filteredPresets) { preset in
                    let configured = store.configuration.providers.first {
                        $0.usesOfficialEndpoint && $0.matchedPreset?.id == preset.id
                    }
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
            }
        }
    }

    private func openEditor(for provider: AIProvider) {
        cancelProbe(provider.id)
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

    private func cancelProbe(_ id: UUID) {
        probes.removeValue(forKey: id)?.cancel()
        probeResults.removeValue(forKey: id)
    }

    private func quickProbe(_ provider: AIProvider) {
        cancelProbe(provider.id)
        probes[provider.id] = Task {
            let result: ProbeResult
            do {
                try Task.checkCancellation()
                let ms = try await AIProviderEditor.test(provider: provider, key: nil)
                result = .ok(ms)
            } catch {
                result = .fail(error.localizedDescription)
            }
            guard !Task.isCancelled else { return }
            probes.removeValue(forKey: provider.id)
            guard store.configuration.providers.contains(provider) else { return }
            probeResults[provider.id] = result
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
            HStack(spacing: 9) {
                AIProviderIconView(preset: preset, fallbackProtocol: preset.format, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(preset.shortName).font(HandworkStyle.rowTitle)
                        .foregroundStyle(HandworkStyle.textPrimary).lineLimit(1)
                    Text(preset.format.shortLabel).font(HandworkStyle.micro)
                        .foregroundStyle(HandworkStyle.textSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: isAdded ? "checkmark.circle.fill" : "plus.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(isAdded || hovered ? HandworkStyle.inkAccent : HandworkStyle.textTertiary)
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
        .help((isAdded ? "编辑 " : "添加 ") + preset.name + " · " + preset.defaultModel)
        .accessibilityLabel((isAdded ? "编辑 " : "添加 ") + preset.name)
    }
}

struct AIProviderEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: AIServiceStore
    @State private var draft: AIProvider
    @State private var session = UUID()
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

    static func hasChanges(_ draft: AIProvider, original: AIProvider, key: String, deletingKey: Bool) -> Bool {
        draft != original || !key.isEmpty || deletingKey
    }

    private var hasChanges: Bool {
        Self.hasChanges(draft, original: original, key: key, deletingKey: deleteKey)
    }

    private func cancel() {
        guard !hasChanges || store.confirmDiscard() else { return }
        cancelProbe()
        dismiss()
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
                Button(probe == nil ? "测试连接" : "取消测试") {
                    if probe == nil { testConnection() } else { cancelProbe() }
                }
                .buttonStyle(HandworkSecondaryButtonStyle())
                Spacer()
                Button("取消", action: cancel)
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
        .interactiveDismissDisabled(hasChanges)
        .onChange(of: hasChanges, initial: true) { _, changed in
            store.setEdited(changed, session: session)
        }
        .onAppear {
            if !isCustomMode && draft.requiresKey {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { keyFieldFocused = true }
            }
        }
        .onDisappear {
            probe?.cancel()
            store.setEdited(false, session: session)
        }
        .onChange(of: draft) { cancelProbe() }
        .onChange(of: key) { cancelProbe() }
        .task(id: draft.requiresKey ? try? draft.endpoint.base : nil) {
            hasKey = false
            guard draft.requiresKey, let endpoint = try? draft.endpoint else { return }
            do {
                let exists = try AIServiceKeychain.hasKey(for: endpoint, provider: draft.id)
                hasKey = try exists || (draft.usesLegacyKey(endpoint) && AIServiceKeychain.hasKey(for: endpoint))
            } catch { message = error.localizedDescription }
        }
        .onChange(of: draft.baseURL) { key = ""; deleteKey = false; showKey = false }
        .onChange(of: draft.requiresKey) {
            if !draft.requiresKey { deleteKey = false; showKey = false }
        }
        .onChange(of: draft.format) { old, new in
            draft.baseURL = new.suggestedBaseURL(replacing: old, current: draft.baseURL)
        }
    }

    private var editorHeader: some View {
        let isOfficial = draft.usesOfficialEndpoint && !isCustomMode
        return HStack(spacing: 12) {
            AIProviderIconView(preset: preset, fallbackProtocol: draft.format, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text((isCustomMode ? nil : preset?.name) ?? (isEditingExisting ? "编辑自定义 AI 服务" : "添加自定义 AI 服务"))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textPrimary)
                    if !isCustomMode {
                        HandworkBadge(text: isOfficial ? "官方接口" : "自定义接口", tone: isOfficial ? .accent : .warning)
                    }
                }
                if let host = URL(string: draft.baseURL)?.host, !host.isEmpty {
                    Text(verbatim: host).font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1).truncationMode(.middle).help(host)
                }
            }
            Spacer()
            if isOfficial, draft.requiresKey, let consoleURL = preset?.consoleURL {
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
                    apiKeyField(placeholder: hasKey && !deleteKey ? "已保存，输入新密钥可替换" :
                                    (draft.usesOfficialEndpoint ? preset.keyPlaceholder : "输入 API Key"))
                }
            } else {
                HandworkStatusBanner(tone: .info, icon: "desktopcomputer", message: "此服务不使用 API Key")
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
        try Task.checkCancellation()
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
            if provider.requiresKey, entered.isEmpty, !hasKey, !deleteKey,
               !isEditingExisting || original.requiresKey != provider.requiresKey || (try? original.endpoint.base) != endpoint.base {
                message = "请先填写 API Key。"
                keyFieldFocused = true
                return
            }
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
