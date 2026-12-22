import Foundation
import SwiftUI

enum AIProtocol: String, CaseIterable, Codable, Identifiable {
    case chat = "OpenAI Chat", responses = "OpenAI Responses", anthropic = "Anthropic Messages", gemini = "Google Gemini"
    var id: Self { self }
    var resource: String {
        switch self {
        case .chat: "chat/completions"
        case .responses: "responses"
        case .anthropic: "messages"
        case .gemini: "models"
        }
    }
    var shortLabel: String {
        switch self {
        case .chat: "OpenAI Chat"
        case .responses: "Responses"
        case .anthropic: "Anthropic"
        case .gemini: "Gemini"
        }
    }

    private var defaultBaseURL: String {
        switch self {
        case .chat, .responses: "https://api.openai.com/v1"
        case .anthropic: "https://api.anthropic.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta"
        }
    }

    func suggestedBaseURL(replacing old: Self, current: String) -> String {
        let value = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.isEmpty || value == old.defaultBaseURL || value == old.defaultBaseURL + "/" else { return current }
        return defaultBaseURL
    }
}

struct AIProvider: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var format: AIProtocol
    var baseURL: String
    var model: String
    var requiresKey = true
    var presetID: String? = nil

    var endpoint: AIEndpoint {
        get throws { try AIEndpoint(baseURL: baseURL, model: model) }
    }

    var matchedPreset: AIProviderPreset? {
        AIProviderCatalog.match(provider: self)
    }

    var usesOfficialEndpoint: Bool {
        guard let preset = matchedPreset else { return false }
        let current = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let official = preset.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        return current == official && format == preset.format
    }

    static let legacyID = UUID(uuidString: "291738EA-2808-4B48-A8B8-A29E07847A92")!
    static func legacy(from defaults: UserDefaults = .standard) -> Self {
        AIProvider(id: legacyID, name: "DeepSeek", format: .chat, baseURL: defaults.string(forKey: "translation.baseURL") ?? ProcessInfo.processInfo.environment["PUAR_AI_BASE_URL"] ?? AIEndpoint.preset,
                   model: defaults.string(forKey: "translation.model") ?? AIEndpoint.defaultModel, presetID: "deepseek")
    }
    func key(for endpoint: AIEndpoint,
             lookup: (AIEndpoint, UUID?) throws -> String? = AIServiceKeychain.savedKey,
             legacyLookup: (AIEndpoint) throws -> String = AIServiceKeychain.apiKey) throws -> String {
        if !requiresKey { return "" }
        if let value = try lookup(endpoint, id) { return value }
        if usesLegacyKey(endpoint) { return try legacyLookup(endpoint) }
        throw AIServiceError.missingKey
    }
    func usesLegacyKey(_ endpoint: AIEndpoint) -> Bool {
        id == Self.legacyID && (try? Self.legacy().endpoint.base) == endpoint.base
    }
}

enum TranslationRouting: String, Codable, CaseIterable {
    case fallback = "依次尝试", compare = "同时对照"
}

struct AIConfiguration: Codable {
    var providers: [AIProvider]
    var translationServices: Set<UUID>
    var translationRouting: TranslationRouting = .fallback
    static let key = "ai.services.v1"
    static func load(from defaults: UserDefaults) -> Self {
        if let data = defaults.data(forKey: key), let state = try? JSONDecoder().decode(Self.self, from: data) { return state }
        let initial = AIProvider.legacy(from: defaults)
        return Self(providers: [initial], translationServices: [initial.id])
    }
    var translationQueue: [AIProvider] { providers.filter { translationServices.contains($0.id) } }
}

@MainActor
final class AIServiceStore: ObservableObject {
    static let shared = AIServiceStore()
    private let defaults: UserDefaults
    // 只追踪正在修改的窗口，不在共享状态中保存未提交的密钥。
    private var editedSessions = Set<UUID>()
    var confirmDiscard: () -> Bool = {
        let alert = NSAlert()
        alert.messageText = "放弃对 AI 服务的修改？"
        alert.addButton(withTitle: "继续编辑").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "放弃修改").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    func setEdited(_ edited: Bool, session: UUID) {
        if edited { editedSessions.insert(session) }
        else { editedSessions.remove(session) }
    }

    func canLeaveEditors() -> Bool { editedSessions.isEmpty || confirmDiscard() }
    @Published var configuration: AIConfiguration {
        didSet {
            if let data = try? JSONEncoder().encode(configuration) { defaults.set(data, forKey: AIConfiguration.key) }
        }
    }
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        configuration = AIConfiguration.load(from: defaults)
    }

    func save(_ provider: AIProvider) {
        if let index = configuration.providers.firstIndex(where: { $0.id == provider.id }) {
            configuration.providers[index] = provider
        } else {
            var next = configuration
            if next.providers.isEmpty { next.translationServices.insert(provider.id) }
            next.providers.append(provider)
            configuration = next
        }
    }
    func remove(_ provider: AIProvider) throws {
        try AIServiceKeychain.removeKeys(for: provider.id)
        if provider.id == AIProvider.legacyID, let endpoint = try? AIProvider.legacy().endpoint {
            try AIServiceKeychain.set("", for: endpoint)
        }
        var next = configuration
        next.providers.removeAll { $0.id == provider.id }
        next.translationServices.remove(provider.id)
        configuration = next
    }
    func move(_ provider: AIProvider, by delta: Int) {
        guard let index = configuration.providers.firstIndex(where: { $0.id == provider.id }),
              configuration.providers.indices.contains(index + delta) else { return }
        configuration.providers.swapAt(index, index + delta)
    }
    /// 将指定服务置顶为首选服务，便于一键切换默认线路。
    func setPrimary(_ provider: AIProvider) {
        guard let index = configuration.providers.firstIndex(where: { $0.id == provider.id }) else { return }
        var next = configuration
        let item = next.providers.remove(at: index)
        next.providers.insert(item, at: 0)
        next.translationServices.insert(item.id)
        configuration = next
    }
}

// 各功能可复用同一故障切换队列；用户取消后不再请求备选服务。
enum AIServiceRouter {
    static func firstAvailable<Value>(in queue: [AIProvider], operation: (AIProvider) async throws -> Value)
        async throws -> (provider: AIProvider, value: Value) {
        var errors = [String]()
        for provider in queue {
            try Task.checkCancellation()
            do {
                let value = try await operation(provider)
                try Task.checkCancellation()
                return (provider, value)
            }
            catch is CancellationError { throw CancellationError() }
            catch {
                try Task.checkCancellation()
                if (error as? URLError)?.code == .cancelled { throw CancellationError() }
                if queue.count == 1 { throw error }
                errors.append(provider.name + " · " + error.localizedDescription)
            }
        }
        throw AIServiceError.routeFailure(errors.isEmpty ? "没有可用的 AI 服务。" : errors.joined(separator: "\n"))
    }
}

struct AICompletionOptions: Sendable {
    var timeout: TimeInterval = 35
    var temperature: Double? = nil
    var disableThinkingIfSupported: Bool = false
}

struct AIServiceClient {
    typealias Transport = (URLRequest) async throws -> (Data, URLResponse)
    let endpoint: AIEndpoint
    let format: AIProtocol
    let key: String
    let send: Transport

    init(endpoint: AIEndpoint, format: AIProtocol, key: String, send: Transport? = nil) {
        self.endpoint = endpoint
        self.format = format
        self.key = key
        self.send = send ?? { try await Self.session.data(for: $0) }
    }
    init(provider: AIProvider, key: String? = nil) throws {
        let endpoint = try provider.endpoint
        try self.init(endpoint: endpoint, format: provider.format, key: key ?? provider.key(for: endpoint))
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForResource = 120
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    /// 移除部分推理模型混入正文输出的思考过程标签，避免干扰 JSON 解析与展示。
    static func strippingThinkingTags(from text: String) -> String {
        guard text.contains("<think>") && text.contains("</think>") else { return text }
        guard let regex = try? NSRegularExpression(pattern: #"<think>[\s\S]*?</think>"#, options: [.caseInsensitive]) else {
            return text
        }
        let range = NSRange(text.startIndex..., in: text)
        let stripped = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? text : stripped
    }

    private func supportsTemperature(for model: String) -> Bool {
        let lower = model.lowercased()
        return !["reasoner", "o1", "o3", "o4", "gpt-5"].contains { lower.contains($0) }
    }

    func complete(system: String, input: String, timeout: TimeInterval = 35) async throws -> String {
        try await complete(system: system, input: input, options: AICompletionOptions(timeout: timeout))
    }

    func complete(system: String, input: String, options: AICompletionOptions) async throws -> String {
        let base = endpoint.base
        let url: URL
        if format == .gemini {
            if base.path.contains(":generateContent") {
                url = base
            } else {
                let modelPath = endpoint.model.hasPrefix("models/") ? endpoint.model : "models/\(endpoint.model)"
                url = base.appendingPathComponent(modelPath + ":generateContent")
            }
        } else {
            url = base.path.hasSuffix("/" + format.resource) ? base : base.appendingPathComponent(format.resource)
        }
        var request = URLRequest(url: url, timeoutInterval: options.timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any]
        let lowerModel = endpoint.model.lowercased()
        let lowerHost = endpoint.base.host?.lowercased() ?? ""
        switch format {
        case .chat:
            body = ["model": endpoint.model, "messages": [["role": "system", "content": system], ["role": "user", "content": input]]]
            if let temperature = options.temperature, supportsTemperature(for: endpoint.model) {
                body["temperature"] = temperature
            }
            if options.disableThinkingIfSupported,
               lowerHost.contains("bigmodel.cn"),
               lowerModel.hasPrefix("glm-4.5") || lowerModel.hasPrefix("glm-4.6") {
                body["thinking"] = ["type": "disabled"]
            }
        case .responses:
            body = ["model": endpoint.model, "instructions": system, "input": input, "store": false]
            if let temperature = options.temperature, supportsTemperature(for: endpoint.model) {
                body["temperature"] = temperature
            }
        case .anthropic:
            body = ["model": endpoint.model, "system": system, "messages": [["role": "user", "content": input]], "max_tokens": 4096]
            if let temperature = options.temperature {
                body["temperature"] = temperature
            }
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .gemini:
            body = ["contents": [["role": "user", "parts": [["text": input]]]]]
            if !system.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                body["system_instruction"] = ["parts": [["text": system]]]
            }
            var generationConfig = [String: Any]()
            if let temperature = options.temperature {
                generationConfig["temperature"] = temperature
            }
            if options.disableThinkingIfSupported && lowerModel.contains("gemini-2.5-flash") {
                generationConfig["thinkingConfig"] = ["thinkingBudget": 0]
            }
            if !generationConfig.isEmpty {
                body["generationConfig"] = generationConfig
            }
        }
        if !key.isEmpty {
            switch format {
            case .anthropic: request.setValue(key, forHTTPHeaderField: "x-api-key")
            case .gemini: request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            case .chat, .responses: request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            }
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        try Task.checkCancellation()
        let data: Data, response: URLResponse
        do { (data, response) = try await send(request) }
        catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw AIServiceError.timedOut
            case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
                 .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid: throw AIServiceError.insecureConnection
            default: throw AIServiceError.unreachable
            }
        }
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse else { throw AIServiceError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else { throw AIServiceError.http(response.statusCode) }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIServiceError.invalidResponse
        }
        let text: String?
        switch format {
        case .chat:
            let choice = (json["choices"] as? [[String: Any]])?.first
            if choice?["finish_reason"] as? String == "length" { throw AIServiceError.incomplete }
            let message = choice?["message"] as? [String: Any]
            if let string = message?["content"] as? String { text = string }
            else {
                text = (message?["content"] as? [[String: Any]])?.filter { $0["type"] as? String == "text" }
                    .compactMap { $0["text"] as? String }.joined()
            }
        case .responses:
            if json["status"] as? String == "incomplete" { throw AIServiceError.incomplete }
            guard json["status"] as? String == "completed" else { throw AIServiceError.invalidResponse }
            text = (json["output"] as? [[String: Any]])?.filter { $0["type"] as? String == "message" }
                .flatMap { ($0["content"] as? [[String: Any]]) ?? [] }
                .filter { $0["type"] as? String == "output_text" }.compactMap { $0["text"] as? String }.joined()
        case .anthropic:
            if json["stop_reason"] as? String == "max_tokens" { throw AIServiceError.incomplete }
            text = (json["content"] as? [[String: Any]])?.filter { $0["type"] as? String == "text" }
                .compactMap { $0["text"] as? String }.joined()
        case .gemini:
            let candidate = (json["candidates"] as? [[String: Any]])?.first
            if candidate?["finishReason"] as? String == "MAX_TOKENS" { throw AIServiceError.incomplete }
            let content = candidate?["content"] as? [String: Any]
            text = (content?["parts"] as? [[String: Any]])?
                .filter { $0["thought"] as? Bool != true }
                .compactMap { $0["text"] as? String }.joined()
        }
        guard let rawText = text?.trimmingCharacters(in: .whitespacesAndNewlines), !rawText.isEmpty else {
            throw AIServiceError.invalidResponse
        }
        let cleaned = Self.strippingThinkingTags(from: rawText)
        guard !cleaned.isEmpty else { throw AIServiceError.invalidResponse }
        return cleaned
    }
}
