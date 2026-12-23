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

    private static func parseBool(_ raw: String, errorMessage: String = "布尔参数无效。") throws -> Bool {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true": return true
        case "0", "false": return false
        default: throw RelayError(errorMessage)
        }
    }

    private static func consumeBool(_ query: inout [String: String], keys: [String], conflictMessage: String, invalidMessage: String) throws -> Bool? {
        var resolved: Bool?
        for key in keys {
            guard let raw = query.removeValue(forKey: key) else { continue }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let value = try parseBool(trimmed, errorMessage: invalidMessage)
            if let existing = resolved, existing != value {
                throw RelayError(conflictMessage)
            }
            resolved = value
        }
        return resolved
    }

    private static func consumeUniqueString(_ query: inout [String: String], keys: [String], conflictMessage: String) throws -> String? {
        var resolved: String?
        for key in keys {
            guard let raw = query.removeValue(forKey: key) else { continue }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let existing = resolved, existing != trimmed {
                throw RelayError(conflictMessage)
            }
            resolved = trimmed
        }
        return resolved
    }

    /// 兼容主机段直接携带端口跳跃范围的 Hysteria2 链接，并保留 IPv6 地址格式。
    static func splitHysteria2AuthorityPorts(_ link: String) -> (link: String, ports: String?) {
        guard let separator = link.range(of: "://") else { return (link, nil) }
        let head = link[..<separator.upperBound]
        let rest = link[separator.upperBound...]
        let tailStart = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? rest.endIndex
        let authority = rest[..<tailStart]
        let tail = rest[tailStart...]
        let userPrefix: Substring
        let hostPort: Substring
        if let at = authority.lastIndex(of: "@") {
            userPrefix = authority[...at]
            hostPort = authority[authority.index(after: at)...]
        } else {
            userPrefix = ""
            hostPort = authority
        }
        let hostPart: Substring
        let portSpec: Substring
        if hostPort.hasPrefix("[") {
            guard let closingBracket = hostPort.firstIndex(of: "]") else { return (link, nil) }
            let afterBracket = hostPort.index(after: closingBracket)
            guard afterBracket < hostPort.endIndex, hostPort[afterBracket] == ":" else { return (link, nil) }
            hostPart = hostPort[...closingBracket]
            portSpec = hostPort[hostPort.index(after: afterBracket)...]
        } else {
            guard let colon = hostPort.lastIndex(of: ":") else { return (link, nil) }
            hostPart = hostPort[..<colon]
            portSpec = hostPort[hostPort.index(after: colon)...]
        }
        let ports = String(portSpec)
        guard ports.contains(",") || ports.contains("-") else { return (link, nil) }
        let allowed = CharacterSet(charactersIn: "0123456789,-")
        guard !ports.isEmpty, ports.unicodeScalars.allSatisfy(allowed.contains) else { return (link, nil) }
        let firstToken = ports.split(whereSeparator: { $0 == "," || $0 == "-" }).first.map(String.init) ?? ""
        guard let firstPort = Int(firstToken), (1...65535).contains(firstPort) else { return (link, nil) }
        return (String(head) + String(userPrefix) + String(hostPart) + ":" + String(firstPort) + String(tail), ports)
    }

    private static func verifySupportedQuery(_ query: [String: String], kindLabel: String) throws {
        let unsupported = query.filter { !$0.value.isEmpty }.keys.sorted()
        guard unsupported.isEmpty else {
            throw RelayError("包含暂不支持的 \(kindLabel) 连接参数（\(unsupported.joined(separator: "、"))）。")
        }
    }

    private static func node(_ link: String, clientOptions: inout Set<String>) throws -> [String: Any] {
        guard let separator = link.range(of: "://") else { throw RelayError("缺少协议。") }
        let scheme = link[..<separator.lowerBound].lowercased()
        let kind = scheme == "hy2" ? "hysteria2" : scheme
        guard ["ss", "vmess", "vless", "trojan", "hysteria2", "tuic", "anytls"].contains(kind) else {
            throw RelayError("目前支持 SS、VMess、VLESS、Trojan、Hysteria2、TUIC 和 AnyTLS 节点链接。")
        }
        if kind == "vmess" { return try vmess(String(link[separator.upperBound...])) }
        var value = link
        var authorityPorts: String?
        if kind == "hysteria2" {
            let split = splitHysteria2AuthorityPorts(link)
            value = split.link
            authorityPorts = split.ports
        } else if kind == "ss" {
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
        let defaultPort = ["trojan", "hysteria2", "tuic", "anytls"].contains(kind) ? 443 : 0
        let port = uri.port ?? defaultPort
        guard (1...65535).contains(port) else { throw RelayError("端口无效。") }
        let name = uri.fragment.flatMap { $0.isEmpty ? nil : $0 } ?? "\(host):\(port)"
        var row: [String: Any] = ["name": name, "type": kind, "server": host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), "port": port]
        var query = [String: String]()
        for item in uri.queryItems ?? [] {
            let itemValue = item.value ?? ""
            if let existing = query[item.name] {
                guard existing == itemValue else { throw RelayError("包含冲突的重复参数（\(item.name)）。") }
                continue
            }
            query[item.name] = itemValue
        }
        if kind == "ss" {
            if let password = uri.password { row["cipher"] = user; row["password"] = password }
            else {
                let credentials = decode64(user)?.split(separator: ":", maxSplits: 1)
                guard let credentials, credentials.count == 2 else { throw RelayError("SS 凭据无效。") }
                row["cipher"] = String(credentials[0]); row["password"] = String(credentials[1])
            }
            try shadowsocks(&query, row: &row)
            return row
        }
        if kind == "hysteria2" {
            row["password"] = uri.password.map { user + ":" + $0 } ?? user
            try hysteria2(&query, authorityPorts: authorityPorts, row: &row, clientOptions: &clientOptions)
            return row
        }
        if kind == "tuic" {
            if let password = uri.password {
                row["uuid"] = user
                row["password"] = password
            } else {
                row["token"] = user
            }
            try tuic(&query, row: &row, clientOptions: &clientOptions)
            return row
        }
        if kind == "anytls" {
            if let password = uri.password {
                row["username"] = user
                row["password"] = password
            } else {
                row["password"] = user
            }
            try anytls(&query, row: &row)
            return row
        }
        guard uri.password == nil else { throw RelayError("凭据必须按链接格式编码。") }
        row[kind == "vless" ? "uuid" : "password"] = user
        let displayKind = kind.uppercased()
        let rawMode = (query.removeValue(forKey: "type") ?? "tcp").lowercased()
        let hostHeader = query.removeValue(forKey: "host"), path = query.removeValue(forKey: "path")
        let service = query.removeValue(forKey: "serviceName")
        let earlyData = query.removeValue(forKey: "ed")
        let earlyDataHeader = query.removeValue(forKey: "eh")
        let headerType = query.removeValue(forKey: "headerType")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let xhttpMode = query.removeValue(forKey: "mode")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let extra = query.removeValue(forKey: "extra")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let authority = query.removeValue(forKey: "authority")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let quicSecurity = query.removeValue(forKey: "quicSecurity")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let quicKey = query.removeValue(forKey: "key")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let seed = query.removeValue(forKey: "seed")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let normalizedMode: String
        if ["tcp", "raw"].contains(rawMode), headerType.lowercased() == "http" {
            normalizedMode = "http"
        } else {
            if !headerType.isEmpty, headerType.lowercased() != "none" {
                throw RelayError("暂不支持指定的连接头类型。")
            }
            normalizedMode = rawMode == "raw" ? "tcp" : (rawMode == "splithttp" ? "xhttp" : rawMode)
        }
        try transport(normalizedMode, host: hostHeader, path: path, service: service,
                      earlyData: earlyData, earlyDataHeader: earlyDataHeader,
                      xhttpMode: xhttpMode, extra: extra, row: &row, clientOptions: &clientOptions)

        if normalizedMode == "grpc" {
            if !xhttpMode.isEmpty, xhttpMode.lowercased() != "gun" { clientOptions.insert("mode") }
            if !authority.isEmpty { clientOptions.insert("authority") }
        } else if normalizedMode != "xhttp" {
            if !xhttpMode.isEmpty, !["gun", "none", "auto"].contains(xhttpMode.lowercased()) {
                clientOptions.insert("mode")
            }
            if !authority.isEmpty { clientOptions.insert("authority") }
        }
        if !quicSecurity.isEmpty, quicSecurity.lowercased() != "none" {
            clientOptions.insert("quicSecurity")
        }
        if !quicKey.isEmpty { clientOptions.insert("key") }
        if !seed.isEmpty { clientOptions.insert("seed") }

        let security = (query.removeValue(forKey: "security") ?? (kind == "trojan" ? "tls" : "none")).lowercased()
        guard ["none", "tls", "reality"].contains(security), kind != "trojan" || security == "tls" else {
            throw RelayError("暂不支持指定的传输安全类型。")
        }
        if kind == "vless" { row["tls"] = security != "none" }
        if security == "reality" {
            guard let key = query.removeValue(forKey: "pbk"), !key.isEmpty else { throw RelayError("缺少 Reality 公钥。") }
            var options: [String: Any] = ["public-key": key]
            if let sid = query.removeValue(forKey: "sid") { options["short-id"] = sid }
            if let supportPQ = try consumeBool(&query, keys: ["support-x25519mlkem768"],
                                               conflictMessage: "Reality 加密参数冲突。",
                                               invalidMessage: "Reality 加密参数无效。") {
                options["support-x25519mlkem768"] = supportPQ
            }
            row["reality-opts"] = options
            // Mihomo 使用自己的 Reality 客户端，爬虫路径与量子验证等为 Xray 客户端扩展参数。
            if query.removeValue(forKey: "spx") != nil { clientOptions.insert("spx") }
            if let pqv = query.removeValue(forKey: "pqv"), !pqv.isEmpty { clientOptions.insert("pqv") }
        } else {
            if let spx = query.removeValue(forKey: "spx"), !spx.isEmpty { clientOptions.insert("spx") }
            if let pqv = query.removeValue(forKey: "pqv"), !pqv.isEmpty { clientOptions.insert("pqv") }
        }
        if let encryption = query.removeValue(forKey: "encryption"), !encryption.isEmpty, encryption.lowercased() != "none" {
            if kind == "vless" {
                row["encryption"] = encryption
            } else {
                throw RelayError("暂不支持指定的加密方式。")
            }
        }
        if kind == "vless", let encoding = query.removeValue(forKey: "packetEncoding")?.trimmingCharacters(in: .whitespacesAndNewlines),
           !encoding.isEmpty, encoding.lowercased() != "none" {
            switch encoding.lowercased() {
            case "packet": row["packet-addr"] = true
            case "xudp": row["xudp"] = true
            default: throw RelayError("暂不支持指定的数据包编码方式。")
            }
        }
        if let sni = query.removeValue(forKey: "sni"), !sni.isEmpty {
            row[kind == "trojan" ? "sni" : "servername"] = sni
        }
        if let flow = query.removeValue(forKey: "flow"), !flow.isEmpty { row["flow"] = flow }
        if let fp = query.removeValue(forKey: "fp"), !fp.isEmpty { row["client-fingerprint"] = fp }
        if let alpn = query.removeValue(forKey: "alpn"), !alpn.isEmpty {
            row["alpn"] = alpn.split(separator: ",").map(String.init)
        }
        if let fingerprint = try consumeUniqueString(&query, keys: ["pcs", "pinSHA256"],
                                                     conflictMessage: "证书指纹参数冲突。") {
            row["fingerprint"] = fingerprint
        }
        if let vcn = query.removeValue(forKey: "vcn"), !vcn.isEmpty { row["name-cert-verify"] = vcn }
        if let insecure = try consumeBool(&query, keys: ["allowInsecure", "insecure", "allow_insecure"],
                                          conflictMessage: "TLS 校验参数冲突。",
                                          invalidMessage: "TLS 校验参数无效。") {
            row["skip-cert-verify"] = insecure
        }
        if let tfo = try consumeBool(&query, keys: ["tfo", "fastopen", "fast-open"],
                                     conflictMessage: "TCP Fast Open 参数冲突。",
                                     invalidMessage: "TCP Fast Open 参数无效。") {
            row["tfo"] = tfo
        }
        if let udp = try consumeBool(&query, keys: ["udp"],
                                     conflictMessage: "UDP 参数冲突。",
                                     invalidMessage: "UDP 参数无效。") {
            row["udp"] = udp
        }
        if kind == "vless", query.removeValue(forKey: "fm") != nil { clientOptions.insert("fm") }
        try verifySupportedQuery(query, kindLabel: displayKind)
        return row
    }

    private static func shadowsocks(_ query: inout [String: String], row: inout [String: Any]) throws {
        if let uot = try consumeBool(&query, keys: ["uot", "udp-over-tcp"],
                                     conflictMessage: "SS UDP 转发参数冲突。",
                                     invalidMessage: "SS UDP 转发参数无效。") {
            row["udp-over-tcp"] = uot
        }
        if let tfo = try consumeBool(&query, keys: ["tfo", "fastopen", "fast-open"],
                                     conflictMessage: "TCP Fast Open 参数冲突。",
                                     invalidMessage: "TCP Fast Open 参数无效。") {
            row["tfo"] = tfo
        }
        if let udp = try consumeBool(&query, keys: ["udp"],
                                     conflictMessage: "UDP 参数冲突。",
                                     invalidMessage: "UDP 参数无效。") {
            row["udp"] = udp
        }
        if let rawPlugin = query.removeValue(forKey: "plugin")?.trimmingCharacters(in: .whitespacesAndNewlines), !rawPlugin.isEmpty {
            let parts = rawPlugin.split(separator: ";").map(String.init)
            let pluginName = parts[0].lowercased()
            var options = [String: String]()
            var flags = Set<String>()
            for segment in parts.dropFirst() {
                if let equal = segment.firstIndex(of: "=") {
                    let key = String(segment[..<equal])
                    let value = String(segment[segment.index(after: equal)...])
                    options[key] = value
                } else {
                    flags.insert(segment.lowercased())
                }
            }
            if pluginName.contains("obfs") {
                row["plugin"] = "obfs"
                var pluginOpts = [String: Any]()
                if let mode = options["obfs"], !mode.isEmpty { pluginOpts["mode"] = mode }
                if let host = options["obfs-host"], !host.isEmpty { pluginOpts["host"] = host }
                row["plugin-opts"] = pluginOpts
            } else if pluginName.contains("v2ray-plugin") {
                row["plugin"] = "v2ray-plugin"
                var pluginOpts = [String: Any]()
                let mode = options["mode"] ?? options["obfs"] ?? ""
                let host = options["host"] ?? options["obfs-host"] ?? ""
                if !mode.isEmpty { pluginOpts["mode"] = mode }
                if !host.isEmpty { pluginOpts["host"] = host }
                if let path = options["path"], !path.isEmpty { pluginOpts["path"] = path }
                pluginOpts["tls"] = flags.contains("tls") || options["tls"]?.lowercased() == "true" || options["tls"] == "1"
                row["plugin-opts"] = pluginOpts
            } else {
                throw RelayError("暂不支持指定的 SS 插件（\(parts[0])）。")
            }
        }
        try verifySupportedQuery(query, kindLabel: "SS")
    }

    private static func hysteria2(_ query: inout [String: String], authorityPorts: String?,
                                  row: inout [String: Any], clientOptions: inout Set<String>) throws {
        if let security = query.removeValue(forKey: "security"), !security.isEmpty, security.lowercased() != "tls" {
            throw RelayError("Hysteria2 需要 TLS。")
        }
        if let sni = query.removeValue(forKey: "sni"), !sni.isEmpty { row["sni"] = sni }
        let queryPorts = try consumeUniqueString(&query, keys: ["ports", "mport"],
                                                 conflictMessage: "Hysteria2 的端口跳跃参数不一致。")
        if let queryPorts, let authorityPorts, queryPorts != authorityPorts {
            throw RelayError("Hysteria2 的端口跳跃参数不一致。")
        }
        if let resolvedPorts = queryPorts ?? authorityPorts { row["ports"] = resolvedPorts }
        if let mode = query.removeValue(forKey: "obfs"), mode.lowercased() != "none", !mode.isEmpty {
            guard mode.lowercased() == "salamander", let password = query.removeValue(forKey: "obfs-password"), !password.isEmpty else {
                throw RelayError("Hysteria2 混淆配置无效。")
            }
            row["obfs"] = mode.lowercased()
            row["obfs-password"] = password
        }
        if let alpn = query.removeValue(forKey: "alpn"), !alpn.isEmpty {
            row["alpn"] = alpn.split(separator: ",").map(String.init)
        }
        if let fingerprint = try consumeUniqueString(&query, keys: ["pinSHA256", "pcs"],
                                                     conflictMessage: "Hysteria2 证书指纹参数冲突。") {
            row["fingerprint"] = fingerprint
        }
        if let up = try consumeUniqueString(&query, keys: ["up", "upmbps"], conflictMessage: "Hysteria2 上行速率参数冲突。") {
            row["up"] = up
        }
        if let down = try consumeUniqueString(&query, keys: ["down", "downmbps"], conflictMessage: "Hysteria2 下行速率参数冲突。") {
            row["down"] = down
        }
        if let hop = try consumeUniqueString(&query, keys: ["hop-interval", "mportHopInt"], conflictMessage: "Hysteria2 端口跳跃间隔参数冲突。") {
            row["hop-interval"] = hop
        }
        if let insecure = try consumeBool(&query, keys: ["insecure", "allowInsecure", "allow_insecure"],
                                          conflictMessage: "TLS 校验参数冲突。",
                                          invalidMessage: "TLS 校验参数无效。") {
            row["skip-cert-verify"] = insecure
        }
        if let tfo = try consumeBool(&query, keys: ["tfo", "fastopen", "fast-open"],
                                     conflictMessage: "TCP Fast Open 参数冲突。",
                                     invalidMessage: "TCP Fast Open 参数无效。") {
            row["tfo"] = tfo
        }
        if let udp = try consumeBool(&query, keys: ["udp"],
                                     conflictMessage: "UDP 参数冲突。",
                                     invalidMessage: "UDP 参数无效。") {
            row["udp"] = udp
        }
        // 浏览器握手指纹用于提示客户端特征，证书固定使用独立的参数。
        if let fp = query.removeValue(forKey: "fp"), !fp.isEmpty { clientOptions.insert("fp") }
        try verifySupportedQuery(query, kindLabel: "Hysteria2")
    }

    private static func tuic(_ query: inout [String: String], row: inout [String: Any], clientOptions: inout Set<String>) throws {
        if let sni = query.removeValue(forKey: "sni"), !sni.isEmpty { row["sni"] = sni }
        if let alpn = query.removeValue(forKey: "alpn"), !alpn.isEmpty {
            row["alpn"] = alpn.split(separator: ",").map(String.init)
        }
        if let cc = query.removeValue(forKey: "congestion_control"), !cc.isEmpty { row["congestion-controller"] = cc }
        if let udpMode = query.removeValue(forKey: "udp_relay_mode"), !udpMode.isEmpty { row["udp-relay-mode"] = udpMode }
        if let disableSNI = try consumeBool(&query, keys: ["disable_sni", "disable-sni"],
                                            conflictMessage: "TUIC SNI 参数冲突。",
                                            invalidMessage: "TUIC SNI 参数无效。") {
            row["disable-sni"] = disableSNI
        }
        if let insecure = try consumeBool(&query, keys: ["allow_insecure", "allowInsecure", "insecure"],
                                          conflictMessage: "TLS 校验参数冲突。",
                                          invalidMessage: "TLS 校验参数无效。") {
            row["skip-cert-verify"] = insecure
        }
        if let fastOpen = try consumeBool(&query, keys: ["fast_open", "fast-open", "fastopen"],
                                          conflictMessage: "TUIC 快速打开参数冲突。",
                                          invalidMessage: "TUIC 快速打开参数无效。") {
            row["fast-open"] = fastOpen
        }
        if let udp = try consumeBool(&query, keys: ["udp"],
                                     conflictMessage: "UDP 参数冲突。",
                                     invalidMessage: "UDP 参数无效。") {
            row["udp"] = udp
        }
        if let fp = query.removeValue(forKey: "fp"), !fp.isEmpty { clientOptions.insert("fp") }
        try verifySupportedQuery(query, kindLabel: "TUIC")
    }

    private static func anytls(_ query: inout [String: String], row: inout [String: Any]) throws {
        if let sni = query.removeValue(forKey: "sni"), !sni.isEmpty { row["sni"] = sni }
        if let alpn = query.removeValue(forKey: "alpn"), !alpn.isEmpty {
            row["alpn"] = alpn.split(separator: ",").map(String.init)
        }
        if let insecure = try consumeBool(&query, keys: ["insecure", "allowInsecure", "allow_insecure"],
                                          conflictMessage: "TLS 校验参数冲突。",
                                          invalidMessage: "TLS 校验参数无效。") {
            row["skip-cert-verify"] = insecure
        }
        if let fingerprint = try consumeUniqueString(&query, keys: ["hpkp", "pinSHA256", "pcs"],
                                                     conflictMessage: "AnyTLS 证书指纹参数冲突。") {
            row["fingerprint"] = fingerprint
        }
        if let fp = query.removeValue(forKey: "fp"), !fp.isEmpty { row["client-fingerprint"] = fp }
        if let udp = try consumeBool(&query, keys: ["udp"],
                                     conflictMessage: "UDP 参数冲突。",
                                     invalidMessage: "UDP 参数无效。") {
            row["udp"] = udp
        }
        try verifySupportedQuery(query, kindLabel: "AnyTLS")
    }

    private static func vmess(_ body: String) throws -> [String: Any] {
        guard let decoded = decode64(body), let data = decoded.data(using: .utf8),
              let v = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let host = v["add"] as? String, let uuid = v["id"] as? String,
              let port = (v["port"] as? Int) ?? Int(v["port"] as? String ?? "") else { throw RelayError("VMess 节点格式无效。") }
        let name = (v["ps"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "\(host):\(port)"
        let cipherRaw = (v["scy"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var row: [String: Any] = ["name": name, "type": "vmess", "server": host, "port": port, "uuid": uuid, "cipher": cipherRaw.isEmpty ? "auto" : cipherRaw]
        let aid = v["aid"] as? Int ?? Int(v["aid"] as? String ?? "0")
        guard let aid, aid >= 0 else { throw RelayError("VMess 认证参数无效。") }
        row["alterId"] = aid
        let rawNet = ((v["net"] as? String) ?? "tcp").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let fakeType = ((v["type"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let tls = ((v["tls"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard ["", "none", "0", "false", "tls"].contains(tls),
              ["", "none"].contains(fakeType) || (rawNet == "tcp" && fakeType == "http") else {
            throw RelayError("暂不支持指定的 VMess 传输配置。")
        }
        row["tls"] = tls == "tls"
        if let sni = v["sni"] as? String, !sni.isEmpty { row["servername"] = sni }
        if let fp = v["fp"] as? String, !fp.isEmpty { row["client-fingerprint"] = fp }
        if let pcs = v["pcs"] as? String, !pcs.isEmpty { row["fingerprint"] = pcs }
        if let alpn = v["alpn"] as? String, !alpn.isEmpty { row["alpn"] = alpn.split(separator: ",").map(String.init) }
        for key in ["allowInsecure", "insecure", "verify_cert"] {
            guard let raw = v[key] else { continue }
            if let bool = raw as? Bool {
                row["skip-cert-verify"] = key == "verify_cert" ? !bool : bool
                break
            }
            if let number = raw as? Int, number == 0 || number == 1 {
                let flag = number == 1
                row["skip-cert-verify"] = key == "verify_cert" ? !flag : flag
                break
            }
            if let text = raw as? String, !text.isEmpty {
                let flag = try parseBool(text, errorMessage: "TLS 校验参数无效。")
                row["skip-cert-verify"] = key == "verify_cert" ? !flag : flag
                break
            }
        }
        let net = (rawNet == "tcp" && fakeType == "http") ? "http" : (rawNet.isEmpty ? "tcp" : rawNet)
        var clientOptions = Set<String>()
        try transport(net, host: v["host"] as? String, path: v["path"] as? String,
                      service: net == "grpc" ? v["path"] as? String : nil,
                      earlyData: nil, earlyDataHeader: nil, xhttpMode: "", extra: "",
                      row: &row, clientOptions: &clientOptions)
        return row
    }

    private static func transport(_ mode: String, host: String?, path: String?, service: String?,
                                  earlyData: String?, earlyDataHeader: String?, xhttpMode: String, extra: String,
                                  row: inout [String: Any], clientOptions: inout Set<String>) throws {
        switch mode {
        case "tcp":
            row["network"] = "tcp"
        case "ws", "httpupgrade":
            var options: [String: Any] = ["path": path ?? "/"]
            if let host, !host.isEmpty { options["headers"] = ["Host": host] }
            if mode == "httpupgrade" { options["v2ray-http-upgrade"] = true }
            if let earlyData, !earlyData.isEmpty {
                guard let size = Int(earlyData), size >= 0 else { throw RelayError("早发数据参数无效。") }
                if mode == "ws" {
                    options["max-early-data"] = size
                    options["early-data-header-name"] = earlyDataHeader?.isEmpty == false ? earlyDataHeader! : "Sec-WebSocket-Protocol"
                } else {
                    options["v2ray-http-upgrade-fast-open"] = true
                    if let earlyDataHeader, !earlyDataHeader.isEmpty {
                        options["early-data-header-name"] = earlyDataHeader
                    }
                }
            } else if let earlyDataHeader, !earlyDataHeader.isEmpty {
                options["early-data-header-name"] = earlyDataHeader
            }
            row["ws-opts"] = options
            row["network"] = "ws"
        case "grpc":
            row["grpc-opts"] = ["grpc-service-name": service ?? ""]
            row["network"] = "grpc"
        case "h2":
            var options: [String: Any] = ["path": (path?.isEmpty == false ? path! : "/")]
            if let host, !host.isEmpty { options["host"] = [host] }
            row["h2-opts"] = options
            row["network"] = "h2"
        case "http":
            var options: [String: Any] = ["path": [path?.isEmpty == false ? path! : "/"]]
            if let host, !host.isEmpty { options["headers"] = ["Host": [host]] }
            row["http-opts"] = options
            row["network"] = "http"
        case "xhttp":
            var options: [String: Any] = [:]
            if let path, !path.isEmpty { options["path"] = path }
            if let host, !host.isEmpty { options["host"] = host }
            if !xhttpMode.isEmpty { options["mode"] = xhttpMode }
            if !extra.isEmpty {
                if let data = extra.data(using: .utf8),
                   let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    // 常见字段按 Mihomo 命名透传，未识别字段提示由核心忽略。
                    let keyMap = [
                        "noGRPCHeader": "no-grpc-header",
                        "xPaddingBytes": "x-padding-bytes",
                        "scMaxEachPostBytes": "sc-max-each-post-bytes",
                        "scMinPostsIntervalMs": "sc-min-posts-interval-ms",
                        "uplinkHTTPMethod": "uplink-http-method"
                    ]
                    var mapped = false
                    for (sourceKey, targetKey) in keyMap {
                        if let val = parsed[sourceKey] {
                            options[targetKey] = val
                            mapped = true
                        }
                    }
                    if !mapped || parsed.keys.contains(where: { keyMap[$0] == nil }) {
                        clientOptions.insert("extra")
                    }
                } else {
                    clientOptions.insert("extra")
                }
            }
            row["xhttp-opts"] = options
            row["network"] = "xhttp"
        default:
            throw RelayError("暂不支持指定的传输方式（\(mode)）。")
        }
    }
}
