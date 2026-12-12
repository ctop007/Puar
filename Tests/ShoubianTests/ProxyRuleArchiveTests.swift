import XCTest
@testable import Shoubian

final class ProxyRuleArchiveTests: XCTestCase {
    func testClashOverridesPreservePriorityAndMatchExcludedRulesByTheirOriginalTarget() throws {
        let yaml = #"""
        prepend:
          - 'DOMAIN-REGEX,(^|\.)Example[0-9]{1,2}\.invalid$,DIRECT'
          - 'IP-CIDR,100.64.0.0/16,DIRECT,no-resolve'
        append:
          - 'IP-CIDR,100.64.0.0/16,DIRECT,no-resolve'
          - 'IP-CIDR6,2001:db8::/32,REJECT'
        delete:
          - 'DOMAIN,old.invalid,Old Group'
          - 'MATCH,Old Group'
        """#
        let sourceInput: [String: Any] = [
            "proxies": [["name": "Local", "type": "http", "server": "127.0.0.1", "port": 18001]],
            "rules": ["DOMAIN,old.invalid,Old Group", "DOMAIN,old.invalid,New Group", "MATCH,Old Group",
                      "DOMAIN,kept.invalid,DIRECT", "MATCH,REJECT", "DOMAIN,unreachable.invalid,DIRECT"]
        ]
        var library = RelayLibrary()
        library.replace(try RelayImport.parse(JSONSerialization.data(withJSONObject: sourceInput), source: UUID(), address: nil, name: "Fixture"))
        library.rules = [try RelayRule(kind: .domain, value: "manual.invalid", action: .proxy)]

        let archive = try RelayRuleArchive.parse(Data(yaml.utf8))
        let result = archive.merge(into: &library)
        XCTAssertEqual(result.added, 3)
        XCTAssertEqual(result.excluded, 2)
        XCTAssertEqual(result.duplicates, 1)
        XCTAssertEqual(library.effectiveRules, ["DOMAIN,manual.invalid,SHOUBIAN",
                                                #"DOMAIN-REGEX,(^|\.)Example[0-9]{1,2}\.invalid$,DIRECT"#,
                                                "IP-CIDR,100.64.0.0/16,DIRECT,no-resolve",
                                                "DOMAIN,old.invalid,SHOUBIAN", "DOMAIN,kept.invalid,DIRECT",
                                                "IP-CIDR6,2001:db8::/32,REJECT", "MATCH,REJECT"])
        let second = archive.merge(into: &library)
        XCTAssertFalse(second.changed)
        XCTAssertEqual(second.duplicates, 6)
    }

    func testBackupRoundTripSharesRuleSettingsWithoutSubscriptionSecrets() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }

        var original = RelayLibrary()
        original.sources = [RelaySource(id: UUID(), address: URL(string: "https://example.invalid/?token=fixture-secret"),
                                        name: "Private source", nodes: [], rules: [], updated: .now)]
        original.rules = [try RelayRule(kind: .ipv4, value: "203.0.113.0/24", action: .direct, noResolve: false)]
        original.appendedRules = [try RelayRule(kind: .regex, value: #"(^|\.)EXAMPLE\.invalid$"#, action: .reject)]
        original.excludedRules = ["DOMAIN,a.invalid,DIRECT"]
        original.presetActions = ["lan": .direct, "npmjs": .proxy]
        original.fallback = .reject

        try RelayRuleArchive.export(original, to: file)
        let exported = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(exported.contains("fixture-secret"))
        XCTAssertFalse(exported.contains("Private source"))
        let archive = try RelayRuleArchive.read(file)
        var target = RelayLibrary()
        XCTAssertTrue(archive.merge(into: &target).changed)
        XCTAssertEqual(original.effectiveRules, target.effectiveRules)
        XCTAssertEqual(target.excludedRules, original.excludedRules)
        XCTAssertEqual(target.presetActions, original.presetActions)
        XCTAssertFalse(archive.merge(into: &target).changed)
    }

    func testPreviouslySavedIPRulesKeepNoResolveAndPlainTextReportsTheLine() throws {
        let legacy = #"{"id":"1401227E-405F-46C5-9830-E085DA6F1218","kind":"IP-CIDR","value":"10.0.0.0/8","action":"直连"}"#
        let saved = try JSONDecoder().decode(RelayRule.self, from: Data(legacy.utf8))
        XCTAssertEqual(saved.wire, "IP-CIDR,10.0.0.0/8,DIRECT,no-resolve")
        let invalid = "# comment\r\nDOMAIN,old.invalid,DIRECT\r\nDOMAIN-REGEX,[,DIRECT\r\n"
        XCTAssertThrowsError(try RelayRuleArchive.parse(Data(invalid.utf8))) {
            XCTAssertTrue($0.localizedDescription.contains("第 3 行"))
        }
    }

    @MainActor func testControllerImportLeavesCurrentRulesInPlaceWhenSavingFails() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("rules.txt")
        try Data("DOMAIN,new.invalid,DIRECT\nMATCH,REJECT\n".utf8).write(to: file)

        var initial = RelayLibrary()
        initial.rules = [try RelayRule(kind: .domain, value: "existing.invalid", action: .proxy)]
        var saved: RelayLibrary?
        var shouldFail = true
        let domain = "proxy-rule-import-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let model = ProxyController(defaults: defaults, sessionsRoot: folder, systemSettings: .init(pending: { false }), saveLibrary: {
            if shouldFail { throw RelayError("模拟写入失败。") }
            saved = $0
        })
        model.corePath = ""
        model.load { initial }
        let failed = await model.importRules(from: file)
        XCTAssertFalse(failed)
        XCTAssertNil(saved)
        XCTAssertEqual(model.library.rules, initial.rules)
        XCTAssertNil(model.library.fallback)

        shouldFail = false
        let imported = await model.importRules(from: file)
        XCTAssertTrue(imported, model.status)
        XCTAssertEqual(saved?.rules.map(\.wire), ["DOMAIN,existing.invalid,SHOUBIAN", "DOMAIN,new.invalid,DIRECT"])
        XCTAssertEqual(saved?.fallback, .reject)
    }
}
