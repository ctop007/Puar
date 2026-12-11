import Foundation

/// 将订阅响应解码成节点字典，与 Mihomo 配置共用同一套校验。
enum RelayShareLinks {
    static func nodes(in data: Data) throws -> (rows: [[String: Any]], clientOptions: Set<String>)? {
        guard var text = String(data: data, encoding: .utf8) else { return nil }
        text = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        if !startsWithScheme(text) {
            guard let decoded = decode64(text), startsWithScheme(decoded) else { return nil }
            text = decoded
        }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard lines.count <= 512 else { throw RelayError("订阅超过 512 个节点。") }
        var clientOptions = Set<String>()
        let rows = try lines.enumerated().map { index, link in
            do { return try node(link, clientOptions: &clientOptions) }
            catch { throw RelayError("第 \(index + 1) 条节点链接：" + ((error as? RelayError)?.message ?? "格式有误。")) }
        }
        return (rows, clientOptions)
    }

    private static func startsWithScheme(_ text: String) -> Bool {
        text.range(of: #"^[a-zA-Z][a-zA-Z0-9+.-]*://"#, options: .regularExpression) != nil
    }

    private static func decode64(_ text: String) -> String? {
        var base = text.filter { !$0.isWhitespace }.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base += String(repeating: "=", count: (4 - base.utf8.count % 4) % 4)
        return Data(base64Encoded: base).flatMap { String(data: $0, encoding: .utf8) }
    }

    private static func node(_ link: String, clientOptions: inout Set<String>) throws -> [String: Any] {
        guard let separator = link.range(of: "://") else { throw RelayError("缺少协议。") }
        let scheme = link[..<separator.lowerBound].lowercased()
        let kind = scheme == "hy2" ? "hysteria2" : scheme
        guard ["ss", "vmess", "vless", "trojan", "hysteria2"].contains(kind) else { throw RelayError("目前支持 SS、VMess、VLESS、Trojan 和 Hysteria2 节点链接。") }
        if kind == "vmess" { return try vmess(String(link[separator.upperBound...])) }
        var value = link
        if kind == "ss" {
            let pieces = link[separator.upperBound...].split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            if let first = pieces.first, !first.contains("@"), let decoded = decode64(String(first)) {
                // 旧版 SS 链接将加密方法、密码、主机和端口整体编码。
                // 凭据分别转义，避免密码中的标点被解析为网址分隔符。
                guard let at = decoded.lastIndex(of: "@"), let colon = decoded[..<at].firstIndex(of: ":") else { throw RelayError("SS 凭据无效。") }
                let user = String(decoded[..<colon]).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
                let password = String(decoded[decoded.index(after: colon)..<at]).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
                value = "ss://" + user + ":" + password + "@" + decoded[decoded.index(after: at)...]
                if pieces.count == 2 { value += "#" + pieces[1] }
            }
        }
        guard let uri = URLComponents(string: value), let host = uri.host, !host.isEmpty,
              let user = uri.user, !user.isEmpty else { throw RelayError("地址或凭据不完整。") }
        let port = uri.port ?? (["trojan", "hysteria2"].contains(kind) ? 443 : 0)
        guard (1...65535).contains(port) else { throw RelayError("端口无效。") }
        let name = uri.fragment.flatMap { $0.isEmpty ? nil : $0 } ?? "\(host):\(port)"
        var row: [String: Any] = ["name": name, "type": kind, "server": host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), "port": port]
        var query = [String: String]()
        for item in uri.queryItems ?? [] {
            guard query[item.name] == nil else { throw RelayError("包含重复参数。") }
            query[item.name] = item.value ?? ""
        }
        if kind == "ss" {
            guard query.isEmpty else { throw RelayError("暂不支持此 SS 插件或扩展参数。") }
            if let password = uri.password { row["cipher"] = user; row["password"] = password }
            else {
                let credentials = decode64(user)?.split(separator: ":", maxSplits: 1)
                guard let credentials, credentials.count == 2 else { throw RelayError("SS 凭据无效。") }
                row["cipher"] = String(credentials[0]); row["password"] = String(credentials[1])
            }
            return row
        }
        if kind == "hysteria2" {
            row["password"] = uri.password.map { user + ":" + $0 } ?? user
            try hysteria2(&query, row: &row, clientOptions: &clientOptions)
            return row
        }
        guard uri.password == nil else { throw RelayError("凭据必须按链接格式编码。") }
        row[kind == "vless" ? "uuid" : "password"] = user
        let mode = query.removeValue(forKey: "type") ?? "tcp"
        let hostHeader = query.removeValue(forKey: "host"), path = query.removeValue(forKey: "path")
        let service = query.removeValue(forKey: "serviceName")
        try transport(mode, host: hostHeader, path: path, service: service, row: &row)
        let security = query.removeValue(forKey: "security") ?? (kind == "trojan" ? "tls" : "none")
        guard ["none","tls","reality"].contains(security), kind != "trojan" || security == "tls" else { throw RelayError("暂不支持指定的传输安全类型。") }
        if kind == "vless" { row["tls"] = security != "none" }
        if security == "reality" {
            guard let key = query.removeValue(forKey: "pbk"), !key.isEmpty else { throw RelayError("缺少 Reality 公钥。") }
            var options = ["public-key": key]
            options["short-id"] = query.removeValue(forKey: "sid")
            row["reality-opts"] = options
            // Mihomo 使用自己的 Reality 客户端，爬虫路径是 Xray 客户端专用参数。
            if query.removeValue(forKey: "spx") != nil { clientOptions.insert("spx") }
        }
        if let encryption = query.removeValue(forKey: "encryption"), encryption != "none" { throw RelayError("暂不支持指定的加密方式。") }
        if let header = query.removeValue(forKey: "headerType"), header != "none" { throw RelayError("暂不支持指定的连接头类型。") }
        row[kind == "trojan" ? "sni" : "servername"] = query.removeValue(forKey: "sni")
        row["flow"] = query.removeValue(forKey: "flow")
        row["client-fingerprint"] = query.removeValue(forKey: "fp")
        row["alpn"] = query.removeValue(forKey: "alpn")?.split(separator: ",").map(String.init)
        if let unchecked = query.removeValue(forKey: "allowInsecure") {
            guard ["0","1","true","false"].contains(unchecked) else { throw RelayError("TLS 校验参数无效。") }
            row["skip-cert-verify"] = unchecked == "1" || unchecked == "true"
        }
        if kind == "vless", query.removeValue(forKey: "fm") != nil { clientOptions.insert("fm") }
        guard query.values.allSatisfy(\.isEmpty) else { throw RelayError("包含暂不支持的连接参数。") }
        return row
    }

    private static func hysteria2(_ query: inout [String: String], row: inout [String: Any],
                                  clientOptions: inout Set<String>) throws {
        if let security = query.removeValue(forKey: "security"), security != "tls" {
            throw RelayError("Hysteria2 需要 TLS。")
        }
        row["sni"] = query.removeValue(forKey: "sni")
        if let ports = query.removeValue(forKey: "mport"), !ports.isEmpty { row["ports"] = ports }
        if let mode = query.removeValue(forKey: "obfs"), mode != "none" && !mode.isEmpty {
            guard mode == "salamander", let password = query.removeValue(forKey: "obfs-password"), !password.isEmpty else {
                throw RelayError("Hysteria2 混淆配置无效。")
            }
            row["obfs"] = mode
            row["obfs-password"] = password
        }
        row["alpn"] = query.removeValue(forKey: "alpn")?.split(separator: ",").map(String.init)
        row["fingerprint"] = query.removeValue(forKey: "pinSHA256")
        if let insecure = query.removeValue(forKey: "insecure") {
            guard ["0", "1", "false", "true"].contains(insecure) else { throw RelayError("TLS 校验参数无效。") }
            row["skip-cert-verify"] = insecure == "1" || insecure == "true"
        }
        // 浏览器握手指纹用于提示客户端特征，证书固定使用独立的参数。
        if let fp = query.removeValue(forKey: "fp"), !fp.isEmpty { clientOptions.insert("fp") }
        guard query.values.allSatisfy(\.isEmpty) else { throw RelayError("包含暂不支持的 Hysteria2 连接参数。") }
    }

    private static func vmess(_ body: String) throws -> [String: Any] {
        guard let decoded = decode64(body), let data = decoded.data(using: .utf8),
              let v = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let host = v["add"] as? String, let uuid = v["id"] as? String,
              let port = (v["port"] as? Int) ?? Int(v["port"] as? String ?? "") else { throw RelayError("VMess 节点格式无效。") }
        let name = (v["ps"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "\(host):\(port)"
        var row: [String: Any] = ["name": name, "type": "vmess", "server": host, "port": port, "uuid": uuid, "cipher": (v["scy"] as? String) ?? "auto"]
        let aid = v["aid"] as? Int ?? Int(v["aid"] as? String ?? "0")
        guard let aid, aid >= 0 else { throw RelayError("VMess 认证参数无效。") }
        row["alterId"] = aid
        let net = (v["net"] as? String) ?? "tcp"
        let tls = (v["tls"] as? String) ?? ""
        guard ["","none","tls"].contains(tls), ["","none"].contains((v["type"] as? String) ?? "") else { throw RelayError("暂不支持指定的 VMess 传输配置。") }
        row["tls"] = tls == "tls"; row["servername"] = v["sni"] as? String
        row["client-fingerprint"] = v["fp"] as? String
        if let alpn = v["alpn"] as? String, !alpn.isEmpty { row["alpn"] = alpn.split(separator: ",").map(String.init) }
        try transport(net, host: v["host"] as? String, path: v["path"] as? String, service: net == "grpc" ? v["path"] as? String : nil, row: &row)
        return row
    }

    private static func transport(_ mode: String, host: String?, path: String?, service: String?, row: inout [String: Any]) throws {
        switch mode {
        case "tcp": break
        case "ws":
            var options: [String: Any] = ["path": path ?? "/"]
            if let host, !host.isEmpty { options["headers"] = ["Host": host] }
            row["ws-opts"] = options
        case "grpc": row["grpc-opts"] = ["grpc-service-name": service ?? ""]
        default: throw RelayError("暂不支持指定的传输方式。")
        }
        row["network"] = mode
    }
}
