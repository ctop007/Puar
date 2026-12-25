import XCTest
@testable import Shoubian

final class ProxySubscriptionTests: XCTestCase {
    func testSelectionWaitsForPublishedMembersAndStopsAtDeadline() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SelectorPublicationFixture.self]
        let api = RelayAPI(port: 19000, token: "fixture", configuration: config)
        defer { api.session.invalidateAndCancel() }
        SelectorPublicationFixture.reset()
        let version = try await api.request("/version")
        XCTAssertEqual(version["meta"] as? Bool, true)
        try await api.activateGroups(nodes: ["new"], selected: "new")
        let (reads, writes) = SelectorPublicationFixture.snapshot()
        XCTAssertEqual(reads, 4)
        XCTAssertEqual(writes, ["/proxies/GLOBAL", "/proxies/GLOBAL", "/proxies/SHOUBIAN"])

        let started = ContinuousClock.now
        do {
            try await api.activateGroups(nodes: ["never-published"], selected: "REJECT", timeout: 0.15)
            XCTFail("核心没有发布新成员时不应选组成功")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("节点组"))
        }
        XCTAssertLessThan(started.duration(to: .now), .seconds(1))
        XCTAssertEqual(SelectorPublicationFixture.snapshot().1, writes)
    }

    func testNodeDeadlineAndControllerFailuresRemainDistinct() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ProbeResponseFixture.self]
        let api = RelayAPI(port: 19000, token: "fixture", configuration: configuration)
        defer { api.session.invalidateAndCancel() }
        let cases: [(String, RelayProbeOutcome)] = [
            ("ok", .measured(81)), ("slow", .timedOut), ("failed", .unreachable),
            ("absent", .controllerUnavailable), ("local", .controllerUnavailable)
        ]
        for (id, expected) in cases {
            let outcome = await api.measure(id: id, url: RelayAPI.defaultProbeURL, timeout: 10)
            XCTAssertEqual(outcome, expected)
        }
        XCTAssertTrue(RelayAPI.validProbeURL(RelayAPI.defaultProbeURL))
        XCTAssertTrue(RelayAPI.defaultProbeURL.hasPrefix("https://"))
        XCTAssertFalse(RelayAPI.validProbeURL("https://user:password@example.invalid"))
        XCTAssertThrowsError(try RelayImport.remote(RelayAPI.legacyHTTPProbeURL))
    }
    @MainActor func testReplacingRemoteSnapshotPreviewsCredentialChangesAndKeepsSavedGroups() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try RelayFiles.privateDirectory(directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let domain = "relay-snapshot-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let model = ProxyController(defaults: defaults, sessionsRoot: directory,
                                    systemSettings: .init(pending: { false }), saveLibrary: { _ in })
        model.corePath = ""
        let remote = try RelayImport.remote("https://demo.invalid/subscription")
        func bytes(_ names: [String], suffix: String) throws -> Data {
            let rows = names.map { ["name": $0, "type": "trojan", "server": "node" + suffix + ".invalid", "port": 443,
                                     "password": "test-" + suffix] as [String: Any] }
            return try JSONSerialization.data(withJSONObject: ["proxies": rows, "ipv6": true, "unified-delay": true])
        }
        let first = try RelayImport.parse(bytes(["A", "B"], suffix: "1"), source: UUID(), address: remote, name: "测试")
        await model.accept(first)
        let a = first.nodes[0].id, b = first.nodes[1].id
        let custom = RelayNodeGroup(id: UUID(), name: "自定义", nodeIDs: [b, a])
        XCTAssertTrue(model.saveGroup(custom))
        let file = directory.appendingPathComponent("update.json")
        try bytes(["B", "C", "A"], suffix: "2").write(to: file)
        model.fetch(file: file, source: first, previewChanges: true)
        for _ in 0..<100 where model.syncing { try await Task.sleep(for: .milliseconds(20)) }
        let preview = try XCTUnwrap(model.preview)
        XCTAssertEqual(model.library.sources[0].nodes, first.nodes)
        XCTAssertEqual(preview.id, first.id)
        XCTAssertEqual(preview.address, remote)
        XCTAssertEqual(preview.nodes[0].id, b)
        XCTAssertNotEqual(preview.nodes[0].config, first.nodes[1].config)
        await model.accept(preview)
        XCTAssertEqual(model.library.groups.map(\.nodeIDs), [[a, b, preview.nodes[1].id], [b, a]])
        var saved = model.library
        saved.queue.reverse()
        saved.queue = preview.nodes.map(\.id)
        let reopened = try JSONDecoder().decode(RelayLibrary.self, from: JSONEncoder().encode(saved))
        XCTAssertNil(reopened.groups[0].followedSource, "手动调整后，即使回到订阅顺序也应保留独立队列")
    }

    func testCoreUsesPreferredSourceNetworkOptionsAndMigratesOldDefaults() throws {
        func source(_ ipv6: Bool, _ unified: Bool) throws -> RelaySource {
            let row: [String: Any] = ["name": "A", "type": "http", "server": "127.0.0.1", "port": 18080]
            let data = try JSONSerialization.data(withJSONObject: ["ipv6": ipv6, "unified-delay": unified, "proxies": [row]])
            return try RelayImport.parse(data, source: UUID(), address: nil, name: "测试")
        }
        var library = RelayLibrary()
        var first = try source(false, false)
        let second = try source(true, true)
        library.replace(first)
        library.replace(second)
        func check(ipv6 expectedIPv6: Bool, unified expectedUnified: Bool) throws {
            let data = try RelayCoreConfig(library: library, route: .rule, port: 17000, controller: 17001, token: "test").data()
            let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(config["ipv6"] as? Bool, expectedIPv6)
            XCTAssertEqual(config["unified-delay"] as? Bool, expectedUnified)
            XCTAssertEqual(config["tcp-concurrent"] as? Bool, true)
        }
        try check(ipv6: false, unified: false)
        library.queue = [second.nodes[0].id]
        try check(ipv6: true, unified: true)
        first.ipv6 = nil
        first.unifiedDelay = nil
        library.replace(first)
        library.queue = [first.nodes[0].id]
        try check(ipv6: false, unified: true)
    }
    private func b64(_ text: String) -> String {
        Data(text.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    func testPlainAndWrappedShareLinksPreserveNodeCredentialsAndTransport() throws {
        let uuid = "8e558945-fba1-44cf-89d3-487d244e23b3"
        let vmess = #"{"v":"2","ps":"Third","add":"127.0.0.1","port":"18003","id":"UUID","aid":"0","net":"ws","type":"none","host":"demo.invalid","path":"/test","tls":"tls","sni":"demo.invalid"}"#.replacingOccurrences(of: "UUID", with: uuid)
        let links = [
            "ss://" + b64("aes-128-gcm:test:password") + "@127.0.0.1:18001#First",
            "trojan://p%40ss%3Aword@127.0.0.1:18002?security=tls&sni=demo.invalid#Second",
            "vmess://" + b64(vmess),
            "vless://" + uuid + "@127.0.0.1:18004?encryption=none&security=tls&type=grpc&serviceName=test&sni=demo.invalid#Fourth",
            "ss://" + b64("aes-256-gcm:legacy@pass#/word@127.0.0.1:18005") + "#Fifth"
        ].joined(separator: "\r\n")
        let id = UUID()
        func parse(_ text: String) throws -> RelaySource {
            try RelayImport.parse(Data(text.utf8), source: id, address: nil, name: "测试")
        }
        let source = try parse(links)
        let wrapped = try parse(b64(links))
        XCTAssertEqual(source.nodes.map(\.name), ["First","Second","Third","Fourth","Fifth"])
        XCTAssertEqual(source.nodes, wrapped.nodes)
        func config(_ i: Int) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: source.nodes[i].config) as? [String: Any])
        }
        XCTAssertEqual(try config(0)["password"] as? String, "test:password")
        XCTAssertEqual(try config(1)["password"] as? String, "p@ss:word")
        let ws = try XCTUnwrap(try config(2)["ws-opts"] as? [String: Any])
        XCTAssertEqual(ws["headers"] as? [String: String], ["Host":"demo.invalid"])
        XCTAssertEqual(ws["path"] as? String, "/test")
        XCTAssertEqual(try config(3)["grpc-opts"] as? [String: String], ["grpc-service-name":"test"])
        XCTAssertEqual(try config(4)["password"] as? String, "legacy@pass#/word")

        var library = RelayLibrary()
        library.replace(source)
        library.queue.reverse()
        library.replace(wrapped)
        XCTAssertEqual(library.queue, Array(source.nodes.reversed()).map(\.id))
        XCTAssertThrowsError(try parse(links + "\nunknown://password@never.invalid#Broken")) { error in
            XCTAssertTrue(error.localizedDescription.contains("第 6 条"))
            XCTAssertFalse(error.localizedDescription.contains("password"))
        }
        if let executable = ProcessInfo.processInfo.environment["SHOUBIAN_TEST_MIHOMO"] {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            let actual = RelayCoreConfig(library: library, route: .rule, port: 17893, controller: 19843, token: "test")
            try RelayFiles.store(actual.data(), at: dir.appendingPathComponent("config.json"))
            try ProxyController.validateCore(executable, directory: dir)
        }
    }

    func testMixedVLESSAndHysteria2SubscriptionPreservesTLSAndPortHopping() throws {
        let id = "8e558945-fba1-44cf-89d3-487d244e23b3"
        let links = [
            "vless://" + id + "@demo.invalid:443?security=tls&type=ws&fm=%7B%7D&alpn=http%2F1.1#WS",
            "vless://" + id + "@demo.invalid:444?security=reality&pbk=key&sid=ab&spx=%2F&fp=chrome#Reality",
            "hy2://p%40ss@demo.invalid?security=tls&sni=demo.invalid&obfs=salamander&obfs-password=test&mport=20000-20100&alpn=h3&fp=firefox&insecure=0#UDP"
        ]
        let source = try RelayImport.parse(Data(b64(links.joined(separator: "\n")).utf8), source: UUID(), address: nil, name: "测试")
        XCTAssertEqual(source.nodes.map(\.kind), ["vless", "vless", "hysteria2"])
        XCTAssertEqual(source.clientOptions, ["fm", "fp", "spx"])
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: source.nodes[2].config) as? [String: Any])
        XCTAssertEqual(config["password"] as? String, "p@ss")
        XCTAssertEqual(config["port"] as? Int, 443)
        XCTAssertEqual(config["ports"] as? String, "20000-20100")
        XCTAssertEqual(config["obfs-password"] as? String, "test")
        XCTAssertEqual(config["alpn"] as? [String], ["h3"])
        XCTAssertEqual(config["skip-cert-verify"] as? Bool, false)
        XCTAssertNil(config["fingerprint"])
        let invalid = links[2].replacingOccurrences(of: "insecure=0", with: "insecure=invalid")
        XCTAssertThrowsError(try RelayImport.parse(Data(invalid.utf8), source: UUID(), address: nil, name: "测试"))
    }

    func testIssue1Hysteria2MportNormalizationAndConflictDetection() throws {
        // 同时携带 mport 与 ports 且值一致时，输出仅保留规范字段 ports，不含 mport。
        let consistentYAML = """
        proxies:
          - name: Hy2-Both
            type: hysteria2
            server: demo.invalid
            port: 35000
            password: secret-password
            mport: "35000-39000"
            ports: "35000-39000"
            fingerprint: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
            sni: www.apple.com
            skip-cert-verify: false
            udp: true
          - name: Hy2-OnlyMport
            type: hysteria2
            server: demo.invalid
            password: secret-password
            mport: 20000-20100
            up: 100
            down: 500
            hop-interval: 30
        """
        let source = try RelayImport.parse(Data(consistentYAML.utf8), source: UUID(), address: nil, name: "Hy2兼容")
        XCTAssertEqual(source.nodes.count, 2)
        let first = try XCTUnwrap(JSONSerialization.jsonObject(with: source.nodes[0].config) as? [String: Any])
        XCTAssertEqual(first["ports"] as? String, "35000-39000")
        XCTAssertNil(first["mport"])
        let second = try XCTUnwrap(JSONSerialization.jsonObject(with: source.nodes[1].config) as? [String: Any])
        XCTAssertEqual(second["port"] as? Int, 20000)
        XCTAssertEqual(second["ports"] as? String, "20000-20100")
        XCTAssertEqual(second["up"] as? String, "100")
        XCTAssertEqual(second["down"] as? String, "500")
        XCTAssertEqual(second["hop-interval"] as? String, "30")
        XCTAssertNil(second["mport"])

        // 两者同时存在且值不同时必须报错，避免生成有歧义的节点配置。
        let conflictYAML = """
        proxies:
          - name: Hy2-Conflict
            type: hysteria2
            server: demo.invalid
            port: 35000
            password: secret-password
            mport: "35000-39000"
            ports: "40000-41000"
        """
        XCTAssertThrowsError(try RelayImport.parse(Data(conflictYAML.utf8), source: UUID(), address: nil, name: "冲突")) { error in
            XCTAssertTrue(error.localizedDescription.contains("第 1 个节点"))
            XCTAssertTrue(error.localizedDescription.contains("hysteria2"))
            XCTAssertTrue(error.localizedDescription.contains("不一致"))
            XCTAssertFalse(error.localizedDescription.contains("secret-password"))
            XCTAssertFalse(error.localizedDescription.contains("demo.invalid"))
        }
    }

    func testIssue1ShareLinksCompatibilityAndExtendedProtocols() throws {
        let uuid = "8e558945-fba1-44cf-89d3-487d244e23b3"
        let pin = String(repeating: "a", count: 64)
        let links = [
            // 直接使用 Issue #1 的脱敏复现链接（含 insecure=0、pcs=、quicSecurity=none、headerType=none、serviceName=）。
            "vless://\(uuid)@example.invalid:443?type=ws&encryption=none&host=example.invalid&path=%2Fws&headerType=none&quicSecurity=none&serviceName=&security=tls&fp=ios&insecure=0&pcs=&sni=example.invalid#VLESS-Issue1",
            "vless://\(uuid)@example.invalid:443?type=ws&security=tls&pcs=\(pin)&sni=example.invalid#VLESS-Pin",
            "vless://\(uuid)@example.invalid:443?type=httpupgrade&security=tls&ed=2048&eh=Sec-WebSocket-Protocol&sni=example.invalid#VLESS-Upgrade",
            "hysteria2://\(uuid)@example.invalid:35000-39000/?insecure=false&sni=www.apple.com&pinSHA256=\(pin)&mport=35000-39000#Hy2-Authority",
            "ss://" + b64("aes-128-gcm:pass") + "@example.invalid:8388?plugin=obfs-local%3Bobfs%3Dhttp%3Bobfs-host%3Ddemo.invalid#SS-Obfs",
            "tuic://\(uuid):tuic-pass@example.invalid:443?congestion_control=bbr&udp_relay_mode=native&alpn=h3&allow_insecure=0&sni=demo.invalid#TUIC-v5",
            "anytls://anytls-pass@example.invalid:443?sni=demo.invalid&insecure=0&hpkp=\(pin)#AnyTLS-Node"
        ].joined(separator: "\n")

        let source = try RelayImport.parse(Data(links.utf8), source: UUID(), address: nil, name: "扩展链接测试")
        XCTAssertEqual(source.nodes.map(\.kind), ["vless", "vless", "vless", "hysteria2", "ss", "tuic", "anytls"])

        func config(_ index: Int) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: source.nodes[index].config) as? [String: Any])
        }
        let vlessIssue = try config(0)
        XCTAssertEqual(vlessIssue["skip-cert-verify"] as? Bool, false)
        XCTAssertEqual(vlessIssue["client-fingerprint"] as? String, "ios")
        XCTAssertNil(vlessIssue["fingerprint"])
        XCTAssertEqual((try config(1))["fingerprint"] as? String, pin)
        let upgradeWS = try XCTUnwrap((try config(2))["ws-opts"] as? [String: Any])
        XCTAssertEqual(upgradeWS["v2ray-http-upgrade"] as? Bool, true)
        XCTAssertEqual(upgradeWS["v2ray-http-upgrade-fast-open"] as? Bool, true)
        let hy2 = try config(3)
        XCTAssertEqual(hy2["port"] as? Int, 35000)
        XCTAssertEqual(hy2["ports"] as? String, "35000-39000")
        XCTAssertEqual(hy2["fingerprint"] as? String, pin)
        XCTAssertNil(hy2["mport"])
        let ss = try config(4)
        XCTAssertEqual(ss["plugin"] as? String, "obfs")
        let tuic = try config(5)
        XCTAssertEqual(tuic["congestion-controller"] as? String, "bbr")
        XCTAssertEqual(tuic["udp-relay-mode"] as? String, "native")
        let anytls = try config(6)
        XCTAssertEqual(anytls["password"] as? String, "anytls-pass")
        XCTAssertEqual(anytls["fingerprint"] as? String, pin)

        // 遇到未知参数时必须包含序号、协议与键名，且不泄露密码或主机。
        let badLink = "vless://\(uuid)@secret-host.invalid:443?security=tls&customUnsupportedFlag=secret-val#Bad"
        XCTAssertThrowsError(try RelayImport.parse(Data(badLink.utf8), source: UUID(), address: nil, name: "错误提示")) { error in
            XCTAssertTrue(error.localizedDescription.contains("第 1 条"))
            XCTAssertTrue(error.localizedDescription.contains("VLESS"))
            XCTAssertTrue(error.localizedDescription.contains("customUnsupportedFlag"))
            XCTAssertFalse(error.localizedDescription.contains("secret-host.invalid"))
            XCTAssertFalse(error.localizedDescription.contains("secret-val"))
        }
    }

    func testMihomoMetaYAMLFieldsAndCoreValidation() throws {
        let uuid = "8e558945-fba1-44cf-89d3-487d244e23b3"
        let yaml = """
        proxies:
          - name: VLESS-Meta
            type: vless
            server: 127.0.0.1
            port: 18443
            uuid: \(uuid)
            tls: true
            network: grpc
            encryption: none
            fingerprint: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
            reality-opts:
              public-key: "k7gNU3sdo-OL0wNhqoVWhr3g6s1xYv72ol_pe_Unols"
              short-id: 123456
            grpc-opts:
              grpc-service-name: demo
              ping-interval: 15
            smux:
              enabled: false
            ignored-null: null
          - name: Hy2-Meta
            type: hysteria2
            server: 127.0.0.1
            port: 35000
            password: demo-password
            mport: "35000-35010"
            ports: "35000-35010"
            up: 100
            down: 500
            hop-interval: 30
            sni: www.apple.com
            skip-cert-verify: false
          - name: TUIC-Meta
            type: tuic
            server: 127.0.0.1
            port: 18444
            uuid: \(uuid)
            password: demo-password
            congestion-controller: bbr
            udp-relay-mode: native
            alpn: h3
          - name: AnyTLS-Meta
            type: anytls
            server: 127.0.0.1
            port: 18445
            password: demo-password
            sni: demo.invalid
          - name: SS-Meta
            type: ss
            server: 127.0.0.1
            port: 18446
            cipher: aes-128-gcm
            password: demo-password
            plugin: obfs
            plugin-opts:
              mode: http
              host: demo.invalid
        """
        let source = try RelayImport.parse(Data(yaml.utf8), source: UUID(), address: nil, name: "Meta配置")
        XCTAssertEqual(source.nodes.count, 5)
        let vless = try XCTUnwrap(JSONSerialization.jsonObject(with: source.nodes[0].config) as? [String: Any])
        XCTAssertEqual((vless["reality-opts"] as? [String: Any])?["short-id"] as? String, "123456")
        XCTAssertEqual((vless["grpc-opts"] as? [String: Any])?["ping-interval"] as? Int, 15)
        XCTAssertEqual((vless["smux"] as? [String: Any])?["enabled"] as? Bool, false)
        let tuic = try XCTUnwrap(JSONSerialization.jsonObject(with: source.nodes[2].config) as? [String: Any])
        XCTAssertEqual(tuic["alpn"] as? [String], ["h3"])

        // 未知字段报错应包含序号、协议和字段名，且不泄露凭据。
        let badYAML = """
        proxies:
          - name: Bad-Node
            type: vless
            server: secret.invalid
            port: 443
            uuid: \(uuid)
            customUnsupportedFlag: true
        """
        XCTAssertThrowsError(try RelayImport.parse(Data(badYAML.utf8), source: UUID(), address: nil, name: "未知字段")) { error in
            XCTAssertTrue(error.localizedDescription.contains("第 1 个节点"))
            XCTAssertTrue(error.localizedDescription.contains("vless"))
            XCTAssertTrue(error.localizedDescription.contains("customUnsupportedFlag"))
            XCTAssertFalse(error.localizedDescription.contains("secret.invalid"))
            XCTAssertFalse(error.localizedDescription.contains(uuid))
        }

        // 若本机存在 Mihomo 可执行文件，使用真实核心执行 -t 校验。
        let bundled = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("dist/Puar.app/Contents/Helpers/mihomo").path
        let executable = ProcessInfo.processInfo.environment["SHOUBIAN_TEST_MIHOMO"]
            ?? (FileManager.default.isExecutableFile(atPath: bundled) ? bundled : nil)
        if let executable {
            var library = RelayLibrary()
            library.replace(source)
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            let actual = RelayCoreConfig(library: library, route: .rule, port: 17893, controller: 19843, token: "test")
            try RelayFiles.store(actual.data(), at: dir.appendingPathComponent("config.json"))
            try ProxyController.validateCore(executable, directory: dir)
        }
    }

    func testDuplicateNodeNamesAreAutomaticallyDeduplicated() throws {
        let id = "8e558945-fba1-44cf-89d3-487d244e23b3"
        let links = [
            "vless://" + id + "@node1.invalid:443?security=tls&type=ws#EU-France-VLESS-07",
            "vless://" + id + "@node2.invalid:443?security=tls&type=ws#EU-France-VLESS-07",
            "vless://" + id + "@node3.invalid:443?security=tls&type=ws#EU-France-VLESS-07"
        ].joined(separator: "\n")
        let source = try RelayImport.parse(Data(b64(links).utf8), source: UUID(), address: nil, name: "重名测试")
        XCTAssertEqual(source.nodes.map(\.name), ["EU-France-VLESS-07", "EU-France-VLESS-07 (2)", "EU-France-VLESS-07 (3)"])
        XCTAssertEqual(Set(source.nodes.map(\.id)).count, 3)
    }

    @MainActor func testRelayFilesLocalKeyPersistenceAndReadErrorRecoveryFlow() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("relay-store-" + UUID().uuidString)
        try RelayFiles.privateDirectory(dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. 本地密钥文件正常加解密，且写入后可反复打开。
        var lib = RelayLibrary()
        let fixture = #"{"proxies":[{"name":"节点甲","type":"http","server":"127.0.0.1","port":18001}]}"#
        let source = try RelayImport.parse(Data(fixture.utf8), source: UUID(), address: nil, name: "测试订阅")
        lib.replace(source)
        try RelayFiles.save(lib, to: dir)
        let reopened = try RelayFiles.read(from: dir)
        XCTAssertEqual(reopened.nodes.map(\.name), ["节点甲"])

        // 2. 模拟重装后密钥丢失导致 library.sealed 无法解密。
        try FileManager.default.removeItem(at: dir.appendingPathComponent(".library-key"))
        XCTAssertThrowsError(try RelayFiles.read(from: dir))

        // 3. 控制器进入 readError 后，可通过备份并重建恢复，并立即成功导入新订阅。
        let domain = "relay-recovery-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let model = ProxyController(
            defaults: defaults,
            sessionsRoot: dir,
            systemSettings: .init(pending: { false }),
            readLibrary: { try RelayFiles.read(from: dir) },
            resetLibraryStore: { try RelayFiles.backupAndReset(in: dir) },
            saveLibrary: { try RelayFiles.save($0, to: dir) }
        )
        model.corePath = ""
        model.load()
        XCTAssertTrue(model.readError)
        XCTAssertNotNil(model.readErrorMessage)

        await model.resetAndAccept(source)
        XCTAssertFalse(model.readError)
        XCTAssertEqual(model.library.nodes.map(\.name), ["节点甲"])
        let items = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(items.contains(where: { $0.hasPrefix("library.sealed.backup-") }))
        XCTAssertEqual(try RelayFiles.read(from: dir).nodes.map(\.name), ["节点甲"])
    }

    func testCoreDiscoveryPrefersUsableSavedPath() {
        let bundled = URL(fileURLWithPath: "/usr/bin/true")
        let missing = URL(fileURLWithPath: "/missing-core")
        XCTAssertEqual(ProxyController.availableCore(saved: "/bin/cat", bundled: bundled, candidates: []), "/bin/cat")
        for saved in [nil, missing.path, "/usr/bin"] {
            XCTAssertEqual(ProxyController.availableCore(saved: saved, bundled: bundled, candidates: ["/bin/cat"]), bundled.path)
        }
        XCTAssertEqual(ProxyController.availableCore(saved: nil, bundled: missing, candidates: ["/bin/cat"]), "/bin/cat")
        XCTAssertEqual(ProxyController.availableCore(saved: nil, bundled: missing, candidates: []), "")
    }

    /// Opt-in. The file contains a user-authorized subscription address. No node names, addresses,
    /// credentials or response bodies are emitted. Only the isolated loopback proxy receives traffic.
    @MainActor func testLiveSubscriptionForwardsHTTPSOnAnIsolatedPort() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["SHOUBIAN_TEST_SUBSCRIPTION_FILE"], let watcher = env["SHOUBIAN_TEST_APP"] else {
            throw XCTSkip("此测试需要显式提供订阅文件及测试看护。")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try RelayFiles.privateDirectory(directory)
        let domain = "relay-live-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        let port = try relayLoopbackPort()
        defaults.set(port, forKey: "relay.port")
        defaults.set(RelayRoute.global.rawValue, forKey: "relay.route")
        defaults.set(env["SHOUBIAN_TEST_MIHOMO"], forKey: "relay.core")
        let model = ProxyController(defaults: defaults, sessionsRoot: directory,
                                    watchExecutable: URL(fileURLWithPath: watcher), saveLibrary: { _ in })
        defer { model.shutdown() }
        XCTAssertEqual(model.access, .local)
        model.address = try String(contentsOfFile: path, encoding: .utf8)
        model.fetch()
        for _ in 0..<400 where model.syncing { try await Task.sleep(for: .milliseconds(100)) }
        let source = try XCTUnwrap(model.preview, model.status)
        await model.accept(source)
        guard !model.library.queue.isEmpty else { XCTFail(model.status); return }
        model.start()
        for _ in 0..<1200 where model.starting || (model.active && model.selectedNode == nil) {
            try await Task.sleep(for: .milliseconds(100))
        }
        guard model.active, model.selectedNode != nil else { XCTFail(model.status); return }
        let curl = Process(), output = Pipe()
        curl.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        curl.arguments = ["--silent", "--noproxy", "", "--proxy", "http://127.0.0.1:\(port)", "--max-time", "12",
                          "--output", "/dev/null", "--write-out", "%{http_code}", "https://www.gstatic.com/generate_204"]
        curl.standardOutput = output
        curl.standardError = FileHandle.nullDevice
        try curl.run()
        curl.waitUntilExit()
        XCTAssertEqual(curl.terminationStatus, 0)
        let status = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertEqual(status, "204")
        print("真实订阅导入 \(source.nodes.count) 个节点，独立本地端口 HTTPS 状态码 \(status)。")
    }

    @MainActor func testRejectedAddressKeepsUnconfirmedLocalPreview() async throws {
        let domain = "relay-preview-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let model = ProxyController(defaults: defaults, systemSettings: .init(pending: { false }))
        let sourceID = UUID()
        let fixture = #"{"proxies":[{"name":"合成甲","type":"http","server":"127.0.0.1","port":18001}]}"#
        model.preview = try RelayImport.parse(Data(fixture.utf8), source: sourceID, address: nil, name: "临时配置")
        model.address = "无效地址"
        model.fetch()
        XCTAssertEqual(model.preview?.id, sourceID, "地址未通过校验时不应丢掉尚未确认的预览")
        XCTAssertTrue(model.status.contains("HTTPS"))
        XCTAssertTrue(model.library.sources.isEmpty)
    }

    @MainActor func testFilePreviewCancelImportReorderAndRecoverFromWriteAndSyncFailures() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let domain = "relay-fixture-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = directory.appendingPathComponent("controlled-library.json")
        var writable = true
        let model = ProxyController(defaults: defaults, sessionsRoot: directory, systemSettings: .init(pending: { false }), saveLibrary: { value in
            guard writable else { throw CocoaError(.fileWriteNoPermission) }
            try JSONEncoder().encode(value).write(to: store, options: .atomic)
        })
        model.corePath = ""
        let file = directory.appendingPathComponent("节点.json")
        let names = ["首选", "备用", "第三项"]
        func writeSource(_ names: [String]) throws {
            let rows: [[String: Any]] = names.enumerated().map {
                ["name": $0.element, "type": "http", "server": "127.0.0.1", "port": 18001 + $0.offset]
            }
            try JSONSerialization.data(withJSONObject: ["proxies":rows]).write(to: file)
        }
        func waitForSync() async throws {
            for _ in 0..<200 where model.syncing { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertFalse(model.syncing)
        }
        try writeSource(names)
        model.fetch(file: file)
        try await waitForSync()
        XCTAssertEqual(model.preview?.nodes.map(\.name), names)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.path))
        model.cancelPreview()
        XCTAssertNil(model.preview)
        XCTAssertFalse(model.status.contains("确认"))
        model.fetch(file: file)
        try await waitForSync()
        let original = try XCTUnwrap(model.preview)
        writable = false
        await model.accept(original)
        XCTAssertEqual(model.preview?.id, original.id)
        XCTAssertTrue(model.library.sources.isEmpty)
        writable = true
        await model.accept(original)
        XCTAssertNil(model.preview)
        let order = Array(model.library.queue.reversed())
        let firstBytes = try Data(contentsOf: store)
        writable = false
        model.changeQueue(order)
        XCTAssertNotEqual(model.library.queue, order)
        XCTAssertEqual(try Data(contentsOf: store), firstBytes)
        writable = true
        model.changeQueue(order)
        XCTAssertEqual(model.library.queue, order)
        try writeSource(["第三项","备用","新增"])
        model.fetch(file: file, source: original)
        try await waitForSync()
        XCTAssertEqual(model.library.queue, Array(order.prefix(2)))
        XCTAssertEqual(model.library.nodes.map(\.name), ["第三项","备用","新增"])
        let good = try Data(contentsOf: store)
        try Data("无效订阅".utf8).write(to: file)
        model.fetch(file: file, source: original)
        try await waitForSync()
        XCTAssertEqual(try Data(contentsOf: store), good)
        XCTAssertEqual(model.library.nodes.map(\.name), ["第三项","备用","新增"])
    }

    func testExplicitFallbackSurvivesMergingSourcesAndRulesBelowMatchStayUnreachable() throws {
        func source(_ name: String, _ rules: [String]) throws -> RelaySource {
            let node: [String: Any] = ["name":name, "type":"http", "server":"127.0.0.1", "port":18001]
            let data = try JSONSerialization.data(withJSONObject: ["proxies":[node], "rules":rules])
            return try RelayImport.parse(data, source: UUID(), address: nil, name: name)
        }
        for fallback in ["REJECT","DIRECT","My Group"] {
            var library = RelayLibrary()
            library.replace(try source("First", ["DOMAIN,one.invalid,DIRECT","MATCH," + fallback,"DOMAIN,shadow.invalid,REJECT"]))
            library.replace(try source("Second", ["DOMAIN,two.invalid,REJECT","MATCH,DIRECT"]))
            let wire = RelayCoreConfig(library: library, route: .rule, port: 17893, controller: 19843, token: "test")
            let config = try XCTUnwrap(JSONSerialization.jsonObject(with: wire.data()) as? [String:Any])
            let final = fallback == "My Group" ? "SHOUBIAN" : fallback
            var expectedRules = ["DOMAIN,one.invalid,DIRECT", "DOMAIN,two.invalid,REJECT", "MATCH," + final]
            if final == "SHOUBIAN" { expectedRules.append("MATCH,REJECT") }
            XCTAssertEqual(config["rules"] as? [String], expectedRules)
        }
    }
}

private final class ProbeResponseFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "timeout" }?.value, "10000")
        XCTAssertEqual(request.timeoutInterval, 13)
        let status: Int
        let body: String
        switch url.pathComponents.dropLast().last {
        case "n-ok": status = 200; body = #"{"delay":81}"#
        case "n-slow": status = 504; body = #"{"message":"Timeout"}"#
        case "n-failed": status = 503; body = #"{"message":"An error occurred in the delay test"}"#
        case "n-absent": status = 404; body = "{}"
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class SelectorPublicationFixture: URLProtocol {
    private static let lock = NSLock()
    private static var reads = 0
    private static var writes = [String]()
    static func reset() { lock.withLock { reads = 0; writes = [] } }
    static func snapshot() -> (Int, [String]) { lock.withLock { (reads, writes) } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let (status, body): (Int, String) = Self.lock.withLock {
            if url.path == "/version" { return (200, #"{"meta":true}"#) }
            if url.path == "/proxies" {
                Self.reads += 1
                switch Self.reads {
                case 1: return (200, #"{"proxies":{}}"#)
                case 2: return (200, #"{"proxies":{"GLOBAL":{"all":["SHOUBIAN"]},"SHOUBIAN":{"all":["REJECT","previous"]}}}"#)
                default: return (200, #"{"proxies":{"GLOBAL":{"all":["SHOUBIAN"]},"SHOUBIAN":{"all":["REJECT","new"]}}}"#)
                }
            }
            Self.writes.append(url.path)
            return (Self.writes.count == 1 ? 404 : 204, "")
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
