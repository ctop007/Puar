import Foundation
import Security

struct AIEndpoint {
    static let preset = "https://api.deepseek.com/v1"
    static let defaultModel = "deepseek-chat"
    let base: URL
    let model: String

    init(baseURL: String, model: String) throws {
        let value = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let invalidHost = CharacterSet(charactersIn: "/@?#\\").union(.whitespacesAndNewlines).union(.controlCharacters)
        guard !value.contains(where: { $0.isWhitespace || $0 == "\\" }),
              var parts = URLComponents(string: value),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              host.rangeOfCharacter(from: invalidHost) == nil,
              parts.rangeOfPort == nil || (1...65535).contains(parts.port ?? 0),
              (parts.scheme?.lowercased() == "https" || (parts.scheme?.lowercased() == "http" && ["localhost","127.0.0.1","[::1]","::1"].contains(host.lowercased()))),
              parts.query == nil, parts.fragment == nil else { throw AIServiceError.invalidURL }
        parts.scheme = parts.scheme?.lowercased(); parts.host = host.lowercased()
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = parts.url else { throw AIServiceError.invalidURL }
        guard !name.isEmpty else { throw AIServiceError.missingModel }
        self.base = url; self.model = name
    }

    static var savedURL: String {
        UserDefaults.standard.string(forKey: "translation.baseURL") ??
            ProcessInfo.processInfo.environment["PUAR_AI_BASE_URL"] ?? preset
    }
    static var savedModel: String {
        UserDefaults.standard.string(forKey: "translation.model") ?? defaultModel
    }

}

enum AIServiceError: LocalizedError {
    case invalidURL, missingModel, missingKey, keychain, invalidResponse, incomplete, http(Int)
    case timedOut, unreachable, insecureConnection, routeFailure(String)
    var errorDescription: String? {
        switch self {
        case .routeFailure(let message): return message
        case .invalidURL: return "请填写 HTTPS 服务地址。本机服务也支持 HTTP。"
        case .missingModel: return "请填写模型名称。"
        case .missingKey: return "请在「AI 服务」中填写此服务的 API Key。"
        case .keychain: return "无法访问 API Key，请检查登录钥匙串后重试。"
        case .invalidResponse: return "服务返回格式异常，请重试或更换模型。"
        case .incomplete: return "服务输出被截断，请缩短原文或更换模型。"
        case .timedOut: return "连接超时，请检查网络后重试。"
        case .unreachable: return "无法连接 AI 服务，请检查网络和服务地址。"
        case .insecureConnection: return "无法建立安全连接，请检查服务地址和 HTTPS 证书。"
        case .http(300..<400): return "服务地址发生了重定向，请填写最终的 HTTPS 地址。"
        case .http(401), .http(403): return "服务拒绝访问，请检查 API Key 和模型权限。"
        case .http(402): return "服务账户余额不足，请检查账户额度。"
        case .http(429): return "服务请求受限，请检查额度或稍后重试。"
        case .http(404): return "找不到该接口或模型，请检查服务地址和模型名称。"
        case .http(let status): return "AI 服务返回 HTTP \(status)，请稍后重试。"
        }
    }
}

enum AIServiceKeychain {
    private static func query(_ endpoint: AIEndpoint, provider: UUID?) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: provider.map { "com.shoubian.toolbox.ai." + $0.uuidString } ?? "com.shoubian.toolbox.deepseek",
         kSecAttrAccount as String: endpoint.base.absoluteString]
    }

    static func hasKey(for endpoint: AIEndpoint, provider: UUID? = nil) throws -> Bool {
        let status = SecItemCopyMatching(query(endpoint, provider: provider) as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw AIServiceError.keychain }
        return status == errSecSuccess
    }

    static func savedKey(for endpoint: AIEndpoint, provider: UUID? = nil) throws -> String? {
        var fields = query(endpoint, provider: provider)
        fields[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(fields as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data, let key = String(data: data, encoding: .utf8)
        else { throw AIServiceError.keychain }
        return key
    }

    static func set(_ key: String, for endpoint: AIEndpoint, provider: UUID? = nil) throws {
        let fields = query(endpoint, provider: provider)
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            let status = SecItemDelete(fields as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw AIServiceError.keychain }
            return
        }
        let value: [String: Any] = [kSecValueData as String: Data(trimmed.utf8),
                                    kSecAttrLabel as String: "Puar AI 服务 · " + (endpoint.base.host ?? "")]
        let status = SecItemUpdate(fields as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            var new = fields.merging(value) { _, last in last }
            new[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(new as CFDictionary, nil) == errSecSuccess else { throw AIServiceError.keychain }
        } else if status != errSecSuccess { throw AIServiceError.keychain }
    }

    static func removeKeys(for provider: UUID) throws {
        let fields: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                     kSecAttrService as String: "com.shoubian.toolbox.ai." + provider.uuidString]
        let status = SecItemDelete(fields as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw AIServiceError.keychain }
    }

    static func apiKey(for endpoint: AIEndpoint) throws -> String {
        if let key = try savedKey(for: endpoint), !key.isEmpty { return key }
        let env = ProcessInfo.processInfo.environment
        let environmentEndpoint = try? AIEndpoint(baseURL: env["PUAR_AI_BASE_URL"] ?? AIEndpoint.preset,
                                                           model: endpoint.model)
        if environmentEndpoint?.base == endpoint.base, let raw = env["PUAR_AI_API_KEY"] {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { return value }
        }
        throw AIServiceError.missingKey
    }
}
