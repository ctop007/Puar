import XCTest
@testable import Shoubian

final class ProxyRoutingTests: XCTestCase {
    func testPreviousLibraryMigratesIntoAGroupAndPrunesAllGroupsOnRefresh() throws {
        let id = UUID()
        func source(_ names: [String]) throws -> RelaySource {
            let proxies = names.map { ["name": $0, "type": "http", "server": "127.0.0.1", "port": 18001] as [String: Any] }
            return try RelayImport.parse(JSONSerialization.data(withJSONObject: ["proxies": proxies]), source: id, address: nil, name: "测试")
        }
        let original = try source(["A", "B"])
        let reversed = original.nodes.reversed().map(\.id)
        let oldSources = try JSONSerialization.jsonObject(with: JSONEncoder().encode([original]))
        let legacy = try JSONSerialization.data(withJSONObject: ["queue": reversed, "sources": oldSources])
        var library = try JSONDecoder().decode(RelayLibrary.self, from: legacy)
        XCTAssertEqual(library.groups.count, 1)
        XCTAssertNil(library.selectedGroup?.matchPattern)
        XCTAssertEqual(library.queue, reversed)
        let second = RelayNodeGroup(id: UUID(), name: "备用组", nodeIDs: original.nodes.map(\.id))
        library.groups.append(second)
        library.selectedGroupID = second.id
        library.replace(try source(["B", "C"]))
        let saved = try JSONDecoder().decode(RelayLibrary.self, from: JSONEncoder().encode(library))
        XCTAssertEqual(saved.selectedGroupID, second.id)
        XCTAssertEqual(saved.groups.map(\.nodeIDs), [[reversed[0]], [reversed[0]]])
    }

    @MainActor func testDynamicGroupsReconcileEverySourceAndKeepEditedPriority() async throws {
        let domain = "relay-groups-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var savedJSON = Data()
        let model = ProxyController(defaults: defaults, systemSettings: .init(pending: { false }),
                                    saveLibrary: { savedJSON = try JSONEncoder().encode($0) })
        model.corePath = ""
        func source(_ id: UUID, _ names: [(String, String)]) -> RelaySource {
            let nodes = names.map { RelayNode(id: $0.0, name: $0.1, kind: "http", config: Data()) }
            return RelaySource(id: id, name: "测试订阅", nodes: nodes, rules: [], updated: .now)
        }
        let first = UUID()
        await model.accept(source(first, [("a", "🇯🇵 JP"), ("b", "sg"), ("x", "香港")]))
        await model.accept(source(UUID(), [("c", "东京 jp"), ("d", "美国")]))
        var group = RelayNodeGroup(id: UUID(), name: "日新", nodeIDs: ["c", "b", "x"], matchPattern: "JP|SG")
        XCTAssertTrue(model.saveGroup(group))
        let hongKong = RelayNodeGroup(id: UUID(), name: "香港", nodeIDs: [], matchPattern: "香港")
        XCTAssertTrue(model.saveGroup(hongKong))
        model.selectGroup(group.id)
        XCTAssertEqual(model.library.queue, ["c", "b", "a"])
        group.matchPattern = "["
        XCTAssertFalse(model.saveGroup(group))
        XCTAssertTrue(model.status.contains("正则表达式无效"))
        model.draftQueue = ["a", "b", "c"]
        await model.accept(source(first, [("new2", "SG-2"), ("b", "香港"), ("a", "JP"), ("new1", "jp-1")]))
        XCTAssertEqual(model.draftQueue, ["a", "c", "new2", "new1"])
        let reopened = try JSONDecoder().decode(RelayLibrary.self, from: savedJSON)
        XCTAssertEqual(reopened.selectedGroup?.matchPattern, "JP|SG")
        XCTAssertEqual(reopened.queue, ["c", "a", "new2", "new1"])
        XCTAssertEqual(reopened.groups.first { $0.id == hongKong.id }?.nodeIDs, ["b"])
    }

    func testMovingDisjointSelectionsPreservesBlocksAndStopsAtEdges() {
        let ids = ["a", "b", "c", "d", "e", "f", "g", "h"]
        let selected: Set<String> = ["a", "d", "e", "g"]
        XCTAssertEqual(RelayPriorityMove.up.apply(to: ids, selected: selected), ["a", "b", "d", "e", "c", "g", "f", "h"])
        XCTAssertEqual(RelayPriorityMove.down.apply(to: ids, selected: selected), ["b", "a", "c", "f", "d", "e", "h", "g"])
        XCTAssertEqual(RelayPriorityMove.down.apply(to: ids, selected: Set(ids)), ids)
        XCTAssertEqual(RelayPriorityMove.up.apply(to: [], selected: []), [])
    }

    func testQuickRulesPrecedePresetsSubscriptionAndFinalFallback() throws {
        var library = RelayLibrary()
        library.sources = [RelaySource(id: UUID(), name: "测试", nodes: [], rules: ["DOMAIN,a.invalid,REJECT", "MATCH,REJECT"], updated: .now)]
        library.rules = [try RelayRule.forConnection("A.invalid.", action: .direct)]
        library.presetActions["npmjs"] = .proxy
        library.fallback = .direct
        XCTAssertEqual(library.effectiveRules, ["DOMAIN,a.invalid,DIRECT", "DOMAIN-SUFFIX,npm.community,SHOUBIAN",
                                                "DOMAIN-SUFFIX,npmjs.com,SHOUBIAN", "DOMAIN-SUFFIX,npmjs.org,SHOUBIAN",
                                                "DOMAIN,a.invalid,REJECT", "MATCH,DIRECT"])
        XCTAssertEqual(try RelayRule.forConnection("127.0.0.1", action: .direct).wire, "IP-CIDR,127.0.0.1/32,DIRECT,no-resolve")
        XCTAssertEqual(try RelayRule.forConnection("::1", action: .proxy).wire, "IP-CIDR6,::1/128,SHOUBIAN,no-resolve")
        XCTAssertThrowsError(try RelayRule(kind: .ipv4, value: "10.0.0.0/34", action: .proxy))
        XCTAssertThrowsError(try RelayRule(kind: .domain, value: "site.com,DIRECT", action: .proxy))
        for preset in RelayRulePreset.all {
            let lines = preset.wire(action: .direct)
            XCTAssertFalse(lines.isEmpty)
            XCTAssertTrue(lines.allSatisfy { !$0.contains("MATCH") })
        }
    }

    func testChinaCommonPresetIncludesUserRulesAndValidatesFormat() throws {
        let preset = try XCTUnwrap(RelayRulePreset.all.first { $0.id == "cn-common" })
        XCTAssertEqual(preset.title, "国内通用")
        XCTAssertEqual(preset.defaultAction, .direct)
        XCTAssertNil(preset.source)
        XCTAssertEqual(preset.entries.count, 1261)
        let wired = preset.wire(action: .direct)
        XCTAssertEqual(wired.count, preset.entries.count)
        XCTAssertTrue(wired.contains("DOMAIN,erp.yuduhulian.com,DIRECT"))
        XCTAssertTrue(wired.contains("DOMAIN-KEYWORD,weixin,DIRECT"))
        XCTAssertTrue(wired.contains("IP-CIDR,10.0.0.0/8,DIRECT,no-resolve"))
        XCTAssertTrue(wired.contains(#"DOMAIN-REGEX,(^|\.)douban\..+$,DIRECT"#))
        XCTAssertTrue(wired.contains("DOMAIN-SUFFIX,bigmodel.cn,DIRECT"))
        XCTAssertTrue(wired.contains("DOMAIN-SUFFIX,volces.com,DIRECT"))
        XCTAssertTrue(wired.contains("DOMAIN-SUFFIX,minimaxi.com,DIRECT"))
        XCTAssertTrue(wired.contains("DOMAIN-SUFFIX,minimax.chat,DIRECT"))
        XCTAssertTrue(wired.contains("DOMAIN-SUFFIX,siliconflow.cn,DIRECT"))
        XCTAssertTrue(wired.contains("DOMAIN-SUFFIX,moonshot.cn,DIRECT"))
        XCTAssertTrue(wired.contains("DOMAIN-SUFFIX,doubao.com,DIRECT"))
        XCTAssertTrue(wired.contains("DOMAIN-SUFFIX,bdurl.net,DIRECT"))
        XCTAssertTrue(wired.contains("DOMAIN,cn.bing.com,DIRECT"))
        for line in wired {
            XCTAssertNoThrow(try RelayRuleText(line), "预设规则格式无效：\(line)")
        }
    }

    func testLatencySortingOrdersReachableAscendingAndSinksFailures() {
        let ids = ["timeout", "slow", "untested", "fast", "failed", "tieA", "tieB", "unavailable"]
        let latencies: [String: RelayProbeOutcome] = [
            "timeout": .timedOut,
            "slow": .measured(260),
            "fast": .measured(45),
            "failed": .unreachable,
            "tieA": .measured(120),
            "tieB": .measured(120),
            "unavailable": .controllerUnavailable
        ]
        let sorted = ProxyController.sortByLatency(ids, latencies: latencies)
        XCTAssertEqual(sorted, ["fast", "tieA", "tieB", "slow", "untested", "unavailable", "timeout", "failed"])
    }

    func testProbeOnlyCoreConfigDisablesMixedPortAndTun() throws {
        var library = RelayLibrary()
        let node = RelayNode(id: "abc", name: "测试节点", kind: "http",
                             config: Data(#"{"port":18080,"server":"127.0.0.1","type":"http"}"#.utf8))
        library.replace(RelaySource(id: UUID(), name: "测试", nodes: [node], rules: [], updated: .now))
        library.presetActions["cn-common"] = .direct
        let cfg = RelayCoreConfig(library: library, route: .rule, port: 17893, controller: 19843, token: "t", tun: true, logLevel: .debug, probeOnly: true)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: cfg.data()) as? [String: Any])
        XCTAssertEqual(obj["mixed-port"] as? Int, 0)
        XCTAssertEqual(obj["log-level"] as? String, "error")
        XCTAssertEqual(obj["rules"] as? [String], ["MATCH,SHOUBIAN"])
        XCTAssertNil(obj["tun"])
        XCTAssertNil(obj["sniffer"])
        let probeDNS = try XCTUnwrap(obj["dns"] as? [String: Any])
        XCTAssertEqual(probeDNS["enhanced-mode"] as? String, "normal")
        XCTAssertNil(probeDNS["fake-ip-range"])
        XCTAssertEqual(obj["tcp-concurrent"] as? Bool, true)

        // 业务核心配置在 MATCH,SHOUBIAN 后应追加 MATCH,REJECT，防止不支持 UDP 的节点将海外 QUIC 流量裸奔回退至 DIRECT 黑洞。
        let liveCfg = RelayCoreConfig(library: library, route: .rule, port: 17893, controller: 19843, token: "t", tun: false)
        let liveObj = try XCTUnwrap(JSONSerialization.jsonObject(with: liveCfg.data()) as? [String: Any])
        let liveRules = try XCTUnwrap(liveObj["rules"] as? [String])
        XCTAssertEqual(Array(liveRules.suffix(2)), ["MATCH,SHOUBIAN", "MATCH,REJECT"])
    }

    @MainActor func testLatencySortUpdatesSlowPreferredNodeToFastestCandidate() async throws {
        let domain = "relay-sort-preferred-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let model = ProxyController(defaults: defaults, systemSettings: .init(pending: { false }), saveLibrary: { _ in })
        model.corePath = ""
        let fixture = #"""
        {"proxies":[
            {"name":"慢节点","type":"http","server":"127.0.0.1","port":18001},
            {"name":"快节点","type":"http","server":"127.0.0.1","port":18002}
        ]}
        """#
        let source = try RelayImport.parse(Data(fixture.utf8), source: UUID(), address: nil, name: "延迟排序首选更新")
        await model.accept(source)
        let slowID = source.nodes[0].id
        let fastID = source.nodes[1].id
        model.selectNode(slowID)
        XCTAssertEqual(model.preferredNodeID, slowID)

        // 使用内部排序规则：当慢节点只是延迟偏高而未超时，按延迟排序后也应自动将首选出口更新为最快节点。
        let sorted = ProxyController.sortByLatency([slowID, fastID], latencies: [slowID: .measured(1800), fastID: .measured(195)])
        XCTAssertEqual(sorted, [fastID, slowID])
    }

    @MainActor func testSelectNodeWorksWhileDisconnectedAndPrioritizesPreferredInProbeOrder() async throws {
        let domain = "relay-select-node-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var saved: RelayLibrary?
        let model = ProxyController(defaults: defaults, systemSettings: .init(pending: { false }), saveLibrary: { saved = $0 })
        model.corePath = ""
        let fixture = #"""
        {"proxies":[
            {"name":"节点一","type":"http","server":"127.0.0.1","port":18001},
            {"name":"节点二","type":"http","server":"127.0.0.1","port":18002},
            {"name":"节点三","type":"http","server":"127.0.0.1","port":18003}
        ]}
        """#
        let source = try RelayImport.parse(Data(fixture.utf8), source: UUID(), address: nil, name: "切换测试")
        await model.accept(source)
        let n1 = source.nodes[0].id
        let n2 = source.nodes[1].id
        let n3 = source.nodes[2].id

        XCTAssertFalse(model.active)
        XCTAssertEqual(model.displayedNodeID, n1)

        // 未连接状态下单击第 3 个节点，应立即保存为首选节点，不改变原排序。
        model.selectNode(n3)
        XCTAssertEqual(model.preferredNodeID, n3)
        XCTAssertEqual(model.displayedNodeID, n3)
        XCTAssertEqual(model.library.queue, [n1, n2, n3])
        XCTAssertEqual(saved?.preferredNodeID, n3)

        // 探测顺序应将用户手选的 preferred 排在首位，其余节点按队列顺序兜底。
        let health = RelayHealth()
        XCTAssertEqual(health.probeOrder(queue: [n1, n2, n3], preferred: n3, current: nil, returnToPreferred: true, now: .now),
                       [n3, n1, n2])
    }

    @MainActor func testSaveGroupActivateAndDuplicateGroupGenerateUniqueNames() async throws {
        let domain = "relay-group-manage-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var saved: RelayLibrary?
        let model = ProxyController(defaults: defaults, systemSettings: .init(pending: { false }), saveLibrary: { saved = $0 })
        model.corePath = ""
        let fixture = #"""
        {"proxies":[
            {"name":"新加坡 01","type":"http","server":"127.0.0.1","port":18001},
            {"name":"日本 01","type":"http","server":"127.0.0.1","port":18002}
        ]}
        """#
        let source = try RelayImport.parse(Data(fixture.utf8), source: UUID(), address: nil, name: "地区测试")
        await model.accept(source)

        // 保存并立即启用新节点组，应一次性切换 selectedGroupID。
        let jpGroup = RelayNodeGroup(id: UUID(), name: "日本组", nodeIDs: [], matchPattern: "日本|JP")
        XCTAssertTrue(model.saveGroup(jpGroup, activate: true))
        XCTAssertEqual(model.library.selectedGroupID, jpGroup.id)
        XCTAssertEqual(saved?.selectedGroupID, jpGroup.id)
        XCTAssertEqual(model.library.queue, [source.nodes[1].id])

        // 连续复制同名节点组应自动递增副本编号且保留匹配规则。
        let copy1 = try XCTUnwrap(model.duplicateGroup(jpGroup.id))
        let copy2 = try XCTUnwrap(model.duplicateGroup(jpGroup.id))
        XCTAssertEqual(copy1.name, "日本组 副本")
        XCTAssertEqual(copy2.name, "日本组 副本 2")
        XCTAssertEqual(copy1.matchPattern, "日本|JP")
        XCTAssertEqual(model.library.groups.first { $0.id == copy1.id }?.nodeIDs, [source.nodes[1].id])
    }

    func testTrafficRateUsesElapsedTimeAndInvalidSamplesDoNotCreateAPeak() {
        var stats = RelayTraffic()
        stats.record(upload: 100, download: 1000, time: 1)
        XCTAssertEqual(stats.downloadRate, 0)
        stats.record(upload: 400, download: 4000, time: 3.5)
        XCTAssertEqual(stats.uploadRate, 120)
        XCTAssertEqual(stats.downloadRate, 1200)
        stats.unavailable()
        XCTAssertFalse(stats.available)
        stats.record(upload: 1200, download: 4300, time: 4)
        XCTAssertEqual(stats.downloadRate, 0)
        XCTAssertEqual(stats.uploadTotal, 1200)
    }

    func testImportedRulesResolveDirectAndRejectProxyGroupsAccurately() throws {
        let payload: [String: Any] = [
            "proxies": [
                ["name": "节点 A", "type": "http", "server": "127.0.0.1", "port": 18001]
            ],
            "proxy-groups": [
                ["name": "🎯 全球直连", "type": "select", "proxies": ["DIRECT", "节点 A"]],
                ["name": "🛑 全球拦截", "type": "select", "proxies": ["REJECT", "DIRECT"]],
                ["name": "🚀 节点选择", "type": "select", "proxies": ["节点 A"]]
            ],
            "rules": [
                "DOMAIN-SUFFIX,aliyun.com,🎯 全球直连",
                "DOMAIN-SUFFIX,ads.invalid,🛑 全球拦截",
                "DOMAIN-SUFFIX,openai.com,🚀 节点选择",
                "DOMAIN-SUFFIX,qq.com,Domestic",
                "MATCH,🚀 节点选择"
            ]
        ]
        let source = try RelayImport.parse(JSONSerialization.data(withJSONObject: payload), source: UUID(), address: nil, name: "分组测试")
        XCTAssertEqual(source.rules, [
            "DOMAIN-SUFFIX,aliyun.com,DIRECT",
            "DOMAIN-SUFFIX,ads.invalid,REJECT",
            "DOMAIN-SUFFIX,openai.com,SHOUBIAN",
            "DOMAIN-SUFFIX,qq.com,DIRECT",
            "MATCH,SHOUBIAN"
        ])
    }

    @MainActor func testMisconfiguredDirectPresetDetectionAndOneClickFix() async throws {
        let domain = "relay-preset-fix-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var saved: RelayLibrary?
        let model = ProxyController(defaults: defaults, systemSettings: .init(pending: { false }), saveLibrary: { saved = $0 })
        model.corePath = ""
        let cnPreset = try XCTUnwrap(RelayRulePreset.all.first { $0.id == "cn-common" })
        await model.setPreset(cnPreset, action: .proxy)
        XCTAssertEqual(model.library.misconfiguredDirectPresets.map(\.id), ["cn-common"])
        XCTAssertFalse(model.library.hasConfiguredDirectRouting)

        await model.fixMisconfiguredDirectPresets()
        XCTAssertTrue(model.library.misconfiguredDirectPresets.isEmpty)
        XCTAssertEqual(model.library.presetActions["cn-common"], .direct)
        XCTAssertEqual(saved?.presetActions["cn-common"], .direct)
        XCTAssertTrue(model.library.hasConfiguredDirectRouting)
    }

    func testRequestRecordExtractsOutboundActionAndRulePayload() throws {
        let directRaw: [String: Any] = [
            "id": "1",
            "start": "2026-12-10T09:40:00Z",
            "rule": "DomainSuffix",
            "rulePayload": "aliyun.com",
            "chains": ["DIRECT"],
            "metadata": ["host": "codeup.aliyun.com", "destinationIP": "1.2.3.4"]
        ]
        let proxyRaw: [String: Any] = [
            "id": "2",
            "start": "2026-12-10T09:40:01Z",
            "rule": "Match",
            "rulePayload": "",
            "chains": ["n-abc", "SHOUBIAN"],
            "metadata": ["host": "chatgpt.com", "destinationIP": "5.6.7.8"]
        ]
        let direct = try XCTUnwrap(RelayRequestRecord(directRaw))
        let proxy = try XCTUnwrap(RelayRequestRecord(proxyRaw))
        XCTAssertEqual(direct.outbound, .direct)
        XCTAssertEqual(direct.ruleSummary, "DomainSuffix(aliyun.com)")
        XCTAssertEqual(proxy.outbound, .proxy)
        XCTAssertEqual(proxy.ruleSummary, "Match")
    }
}
