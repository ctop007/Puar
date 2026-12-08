import SwiftUI

struct AIServiceSettings: View {
    @ObservedObject private var store = AIServiceStore.shared
    @State private var editing: AIProvider?
    @State private var removing: AIProvider?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PreferenceCard("服务优先级") {
                ForEach(store.configuration.providers) { provider in
                    PreferenceRow(provider.name, detail: provider.format.rawValue + " · " + provider.model) {
                        Button { store.move(provider, by: -1) } label: { Image(systemName: "chevron.up") }
                            .help("上移").accessibilityLabel("上移 " + provider.name)
                            .disabled(store.configuration.providers.first?.id == provider.id)
                        Button { store.move(provider, by: 1) } label: { Image(systemName: "chevron.down") }
                            .help("下移").accessibilityLabel("下移 " + provider.name)
                            .disabled(store.configuration.providers.last?.id == provider.id)
                        Button { editing = provider } label: { Image(systemName: "pencil") }
                            .help("编辑服务").accessibilityLabel("编辑 " + provider.name)
                        Button { removing = provider } label: { Image(systemName: "trash") }
                            .help("删除服务").accessibilityLabel("删除 " + provider.name)
                    }
                    .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                    PreferenceRule()
                }
                Menu {
                    Button("OpenAI") { add("OpenAI", .chat, "https://api.openai.com/v1", "gpt-4o-mini") }
                    Button("Anthropic") { add("Anthropic", .anthropic, "https://api.anthropic.com/v1", "claude-sonnet-4-5") }
                    Button("DeepSeek") { add("DeepSeek", .chat, "https://api.deepseek.com/v1", "deepseek-chat") }
                    Button("本机服务") { add("本机服务", .chat, "http://127.0.0.1:1234/v1", "", key: false) }
                    Divider()
                    Button("自定义…") { add("", .chat, "", "") }
                } label: {
                    Label("添加服务", systemImage: "plus")
                }.fixedSize().padding(10)
            }
            if let error { HandworkStatusBanner(tone: .danger, message: error) }
        }
        .sheet(item: $editing) { provider in
            AIProviderEditor(provider: provider, store: store)
        }
        .alert("删除“" + (removing?.name ?? "") + "”及其密钥？", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { provider in
            Button("删除", role: .destructive) {
                do { try store.remove(provider); error = nil }
                catch { self.error = error.localizedDescription }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func add(_ name: String, _ format: AIProtocol, _ url: String, _ model: String, key: Bool = true) {
        editing = AIProvider(name: name, format: format, baseURL: url, model: model, requiresKey: key)
    }
}

private struct AIProviderEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: AIServiceStore
    @State private var draft: AIProvider
    @State private var key = ""
    @State private var deleteKey = false
    @State private var hasKey = false
    @State private var probe: Task<Void, Never>?
    @State private var message = ""
    @State private var success = false
    let original: AIProvider

    init(provider: AIProvider, store: AIServiceStore) {
        original = provider
        self.store = store
        _draft = State(initialValue: provider)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(store.configuration.providers.contains(where: { $0.id == original.id }) ? "编辑 AI 服务" : "添加 AI 服务").font(.title2.weight(.semibold))
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow { Text("名称"); TextField("服务名称", text: $draft.name) }
                GridRow {
                    Text("协议")
                    Picker("协议", selection: $draft.format) {
                        ForEach(AIProtocol.allCases) { Text($0.rawValue).tag($0) }
                    }.labelsHidden()
                }
                GridRow { Text("服务地址"); TextField("https://…/v1", text: $draft.baseURL) }
                GridRow { Text("模型"); TextField("模型 ID", text: $draft.model) }
                GridRow {
                    Text("认证")
                    Toggle("使用 API Key", isOn: $draft.requiresKey)
                }
                if draft.requiresKey {
                    GridRow {
                        Text("API Key")
                        HStack {
                            SecureField(hasKey && !deleteKey ? "已保存，输入可替换" : "输入密钥", text: $key)
                            if hasKey && key.isEmpty {
                                Button(deleteKey ? "撤销移除" : "移除") { deleteKey.toggle(); cancelProbe() }
                            }
                        }
                    }
                }
            }
            .textFieldStyle(.roundedBorder)
            if !message.isEmpty { HandworkStatusBanner(tone: success ? .accent : .warning, message: message) }
            HStack {
                Button(probe == nil ? "测试连接" : "测试中…", action: testConnection).disabled(probe != nil)
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存", action: save).keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 450)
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
                }
            }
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
                message = "连接正常 · " + String(ms) + " ms"
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
            }
        }
    }
    nonisolated private static func test(provider: AIProvider, key: String?) async throws -> Int {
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
            store.save(provider)
            dismiss()
        } catch { message = error.localizedDescription }
    }
}
