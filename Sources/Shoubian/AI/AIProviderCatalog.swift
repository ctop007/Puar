import SwiftUI

/// 官方 AI 服务预设分类，便于用户快速定位国际、国内、聚合与本机服务。
enum AIProviderCategory: String, CaseIterable, Identifiable {
    case all = "全部"
    case international = "国际官方"
    case china = "国内官方"
    case aggregator = "聚合路由"
    case local = "本机服务"
    var id: Self { self }
}

/// 内置主流官方 AI 服务预设定义，提供开箱即用的地址、协议、模型与品牌视觉。
struct AIProviderPreset: Identifiable, Equatable {
    let id: String
    let name: String
    let shortName: String
    let tagline: String
    let category: AIProviderCategory
    let format: AIProtocol
    let baseURL: String
    let defaultModel: String
    let suggestedModels: [String]
    let requiresKey: Bool
    let keyPlaceholder: String
    let consoleURL: URL?
    let hostKeywords: [String]

    func makeProvider() -> AIProvider {
        AIProvider(
            name: name,
            format: format,
            baseURL: baseURL,
            model: defaultModel,
            requiresKey: requiresKey,
            presetID: id
        )
    }

}

/// 主流官方 AI 服务目录，参考 Magpie 与 CC Switch 的一键接入体验。
enum AIProviderCatalog {
    static let presets: [AIProviderPreset] = [
        // 国际官方
        AIProviderPreset(
            id: "openai",
            name: "OpenAI",
            shortName: "OpenAI",
            tagline: "GPT-4.1 / GPT-4o 官方接口",
            category: .international,
            format: .chat,
            baseURL: "https://api.openai.com/v1",
            defaultModel: "gpt-4o-mini",
            suggestedModels: ["gpt-4o-mini", "gpt-4o", "gpt-4.1-mini", "gpt-4.1", "o4-mini"],
            requiresKey: true,
            keyPlaceholder: "sk-proj-...",
            consoleURL: URL(string: "https://platform.openai.com/api-keys"),
            hostKeywords: ["api.openai.com"]
        ),
        AIProviderPreset(
            id: "anthropic",
            name: "Anthropic Claude",
            shortName: "Claude",
            tagline: "Claude Sonnet / Haiku 官方接口",
            category: .international,
            format: .anthropic,
            baseURL: "https://api.anthropic.com/v1",
            defaultModel: "claude-sonnet-4-5",
            suggestedModels: ["claude-sonnet-4-5", "claude-haiku-4-5", "claude-opus-4-5"],
            requiresKey: true,
            keyPlaceholder: "sk-ant-...",
            consoleURL: URL(string: "https://console.anthropic.com/settings/keys"),
            hostKeywords: ["api.anthropic.com"]
        ),
        AIProviderPreset(
            id: "gemini",
            name: "Google Gemini",
            shortName: "Gemini",
            tagline: "Gemini 2.5 Flash / Pro 官方接口",
            category: .international,
            format: .gemini,
            baseURL: "https://generativelanguage.googleapis.com/v1beta",
            defaultModel: "gemini-2.5-flash",
            suggestedModels: ["gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.0-flash"],
            requiresKey: true,
            keyPlaceholder: "AIzaSy...",
            consoleURL: URL(string: "https://aistudio.google.com/apikey"),
            hostKeywords: ["generativelanguage.googleapis.com"]
        ),
        AIProviderPreset(
            id: "xai",
            name: "xAI Grok",
            shortName: "Grok",
            tagline: "Grok 3 官方推理接口",
            category: .international,
            format: .chat,
            baseURL: "https://api.x.ai/v1",
            defaultModel: "grok-3-mini",
            suggestedModels: ["grok-3-mini", "grok-3"],
            requiresKey: true,
            keyPlaceholder: "xai-...",
            consoleURL: URL(string: "https://console.x.ai"),
            hostKeywords: ["api.x.ai"]
        ),
        // 国内官方
        AIProviderPreset(
            id: "deepseek",
            name: "DeepSeek",
            shortName: "DeepSeek",
            tagline: "DeepSeek-V3 / R1 高性价比官方接口",
            category: .china,
            format: .chat,
            baseURL: "https://api.deepseek.com/v1",
            defaultModel: "deepseek-chat",
            suggestedModels: ["deepseek-chat", "deepseek-reasoner"],
            requiresKey: true,
            keyPlaceholder: "sk-...",
            consoleURL: URL(string: "https://platform.deepseek.com/api_keys"),
            hostKeywords: ["api.deepseek.com"]
        ),
        AIProviderPreset(
            id: "qwen",
            name: "阿里云百炼 (Qwen)",
            shortName: "通义千问",
            tagline: "Qwen Plus / Turbo 官方兼容接口",
            category: .china,
            format: .chat,
            baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
            defaultModel: "qwen-plus",
            suggestedModels: ["qwen-plus", "qwen-turbo", "qwen-max", "qwen-long"],
            requiresKey: true,
            keyPlaceholder: "sk-...",
            consoleURL: URL(string: "https://bailian.console.aliyun.com"),
            hostKeywords: ["dashscope.aliyuncs.com"]
        ),
        AIProviderPreset(
            id: "zhipu",
            name: "智谱 GLM",
            shortName: "智谱 GLM",
            tagline: "GLM-4.5 系列官方接口",
            category: .china,
            format: .chat,
            baseURL: "https://open.bigmodel.cn/api/paas/v4",
            defaultModel: "glm-4.5-flash",
            suggestedModels: ["glm-4.5-flash", "glm-4.5", "glm-4-plus"],
            requiresKey: true,
            keyPlaceholder: "填写智谱 API Key",
            consoleURL: URL(string: "https://open.bigmodel.cn/usercenter/apikeys"),
            hostKeywords: ["open.bigmodel.cn"]
        ),
        AIProviderPreset(
            id: "moonshot",
            name: "Kimi (Moonshot)",
            shortName: "Kimi",
            tagline: "Kimi K2 / Moonshot 官方接口",
            category: .china,
            format: .chat,
            baseURL: "https://api.moonshot.cn/v1",
            defaultModel: "kimi-k2-0711-preview",
            suggestedModels: ["kimi-k2-0711-preview", "moonshot-v1-8k", "moonshot-v1-32k"],
            requiresKey: true,
            keyPlaceholder: "sk-...",
            consoleURL: URL(string: "https://platform.moonshot.cn/console/api-keys"),
            hostKeywords: ["api.moonshot.cn"]
        ),
        AIProviderPreset(
            id: "volcengine",
            name: "火山方舟 (豆包)",
            shortName: "豆包",
            tagline: "豆包大模型官方推理接入点",
            category: .china,
            format: .chat,
            baseURL: "https://ark.cn-beijing.volces.com/api/v3",
            defaultModel: "doubao-1-5-pro-32k-250115",
            suggestedModels: ["doubao-1-5-pro-32k-250115", "doubao-1-5-lite-32k-250115"],
            requiresKey: true,
            keyPlaceholder: "填写火山方舟 API Key",
            consoleURL: URL(string: "https://console.volcengine.com/ark/region:ark+cn-beijing/apiKey"),
            hostKeywords: ["volces.com"]
        ),
        AIProviderPreset(
            id: "minimax",
            name: "MiniMax",
            shortName: "MiniMax",
            tagline: "MiniMax 官方对话接口",
            category: .china,
            format: .chat,
            baseURL: "https://api.minimaxi.com/v1",
            defaultModel: "MiniMax-M1",
            suggestedModels: ["MiniMax-M1", "MiniMax-Text-01"],
            requiresKey: true,
            keyPlaceholder: "填写 MiniMax API Key",
            consoleURL: URL(string: "https://platform.minimaxi.com"),
            hostKeywords: ["minimaxi.com", "minimax.chat"]
        ),
        // 聚合与高速推理平台
        AIProviderPreset(
            id: "openrouter",
            name: "OpenRouter",
            shortName: "OpenRouter",
            tagline: "一个 Key 调用全球百款模型",
            category: .aggregator,
            format: .chat,
            baseURL: "https://openrouter.ai/api/v1",
            defaultModel: "openai/gpt-4o-mini",
            suggestedModels: ["openai/gpt-4o-mini", "anthropic/claude-sonnet-4", "google/gemini-2.5-flash", "deepseek/deepseek-chat-v3-0324"],
            requiresKey: true,
            keyPlaceholder: "sk-or-v1-...",
            consoleURL: URL(string: "https://openrouter.ai/keys"),
            hostKeywords: ["openrouter.ai"]
        ),
        AIProviderPreset(
            id: "siliconflow",
            name: "硅基流动",
            shortName: "硅基流动",
            tagline: "国内高速开源大模型托管平台",
            category: .aggregator,
            format: .chat,
            baseURL: "https://api.siliconflow.cn/v1",
            defaultModel: "deepseek-ai/DeepSeek-V3",
            suggestedModels: ["deepseek-ai/DeepSeek-V3", "Qwen/Qwen2.5-72B-Instruct", "Qwen/Qwen2.5-7B-Instruct"],
            requiresKey: true,
            keyPlaceholder: "sk-...",
            consoleURL: URL(string: "https://cloud.siliconflow.cn/account/ak"),
            hostKeywords: ["siliconflow.cn"]
        ),
        AIProviderPreset(
            id: "groq",
            name: "Groq",
            shortName: "Groq",
            tagline: "极速 LPU 推理引擎",
            category: .aggregator,
            format: .chat,
            baseURL: "https://api.groq.com/openai/v1",
            defaultModel: "llama-3.3-70b-versatile",
            suggestedModels: ["llama-3.3-70b-versatile", "llama-3.1-8b-instant"],
            requiresKey: true,
            keyPlaceholder: "gsk_...",
            consoleURL: URL(string: "https://console.groq.com/keys"),
            hostKeywords: ["api.groq.com"]
        ),
        // 本机模型
        AIProviderPreset(
            id: "ollama",
            name: "Ollama 本机",
            shortName: "Ollama",
            tagline: "免密钥本机离线大模型",
            category: .local,
            format: .chat,
            baseURL: "http://127.0.0.1:11434/v1",
            defaultModel: "qwen2.5:7b",
            suggestedModels: ["qwen2.5:7b", "llama3.2", "deepseek-r1:8b"],
            requiresKey: false,
            keyPlaceholder: "本机服务无需密钥",
            consoleURL: URL(string: "https://ollama.com"),
            hostKeywords: ["127.0.0.1:11434", "localhost:11434"]
        ),
        AIProviderPreset(
            id: "lmstudio",
            name: "LM Studio 本机",
            shortName: "LM Studio",
            tagline: "本机 OpenAI 兼容推理服务",
            category: .local,
            format: .chat,
            baseURL: "http://127.0.0.1:1234/v1",
            defaultModel: "local-model",
            suggestedModels: ["local-model"],
            requiresKey: false,
            keyPlaceholder: "本机服务无需密钥",
            consoleURL: URL(string: "https://lmstudio.ai"),
            hostKeywords: ["127.0.0.1:1234", "localhost:1234"]
        )
    ]

    static func preset(id: String?) -> AIProviderPreset? {
        guard let id else { return nil }
        return presets.first { $0.id == id }
    }

    static func search(_ query: String, category: AIProviderCategory) -> [AIProviderPreset] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return presets.filter { preset in
            guard category == .all || category == preset.category else { return false }
            let values = [preset.id, preset.name, preset.shortName, preset.defaultModel] + preset.suggestedModels
            return term.isEmpty || values.contains { $0.localizedCaseInsensitiveContains(term) }
        }
    }

    /// 优先按 presetID 匹配；兼容历史数据时按服务地址域名或名称自动识别品牌预设。
    static func match(provider: AIProvider) -> AIProviderPreset? {
        if let exact = preset(id: provider.presetID) { return exact }
        if let url = URL(string: provider.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
           let host = url.host?.lowercased(), let byHost = presets.first(where: { preset in
            preset.hostKeywords.contains { keyword in
                if let port = url.port, keyword == "\(host):\(port)" { return true }
                return host == keyword || host.hasSuffix("." + keyword)
            }
        }) {
            return byHost
        }
        let lowerName = provider.name.lowercased()
        if lowerName.contains("openai") { return preset(id: "openai") }
        if lowerName.contains("anthropic") || lowerName.contains("claude") { return preset(id: "anthropic") }
        if lowerName.contains("gemini") || lowerName.contains("google") { return preset(id: "gemini") }
        if lowerName.contains("deepseek") { return preset(id: "deepseek") }
        if lowerName.contains("qwen") || lowerName.contains("千问") || lowerName.contains("百炼") { return preset(id: "qwen") }
        if lowerName.contains("glm") || lowerName.contains("智谱") { return preset(id: "zhipu") }
        if lowerName.contains("kimi") || lowerName.contains("moonshot") { return preset(id: "moonshot") }
        if lowerName.contains("ollama") { return preset(id: "ollama") }
        return nil
    }
}


/// 预设品牌图标随应用分发，配置页面离线也可显示。
struct AIProviderIconView: View {
    let preset: AIProviderPreset?
    var size: CGFloat = 32

    private static let images: [String: NSImage] = {
        var images: [String: NSImage] = [:]
        for preset in AIProviderCatalog.presets {
            guard let url = Bundle.main.url(forResource: preset.id, withExtension: "png", subdirectory: "AIProviders"),
                  let image = NSImage(contentsOf: url) else { continue }
            images[preset.id] = image
        }
        return images
    }()

    var body: some View {
        Group {
            if let preset, let image = Self.images[preset.id] {
                Image(nsImage: image)
                    .resizable().interpolation(.high).scaledToFit()
                    .background(.white)
                    .clipShape(HandworkStyle.shape(size * 0.22))
            } else {
                Image(systemName: "server.rack")
                    .font(.system(size: size * 0.55))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
