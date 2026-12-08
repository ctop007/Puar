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
        let model = ProxyController(defaults: defaults) { savedJSON = try JSONEncoder().encode($0) }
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
}
