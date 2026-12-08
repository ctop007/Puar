import XCTest
import SystemConfiguration
import CFNetwork
@testable import Shoubian

final class ProxyPreferencesTests: XCTestCase {
    func testPrivateSystemConfigurationServiceRestoresAcrossReopenAndDetectsExternalChange() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let path = dir.appendingPathComponent("controlled.plist").path as CFString
        func openFile() throws -> SCPreferences { try XCTUnwrap(SCPreferencesCreate(nil,"Puar 私有测试" as CFString,path)) }
        let id = UUID().uuidString
        let existing: [String:Any] = ["HTTPEnable":1,"HTTPProxy":"fixture-old.local","HTTPPort":9002,"ExceptionsList":["localhost"]]
        let service: [String:Any] = ["UserDefinedName":"合成网卡","Interface":["DeviceName":"fixture0","Hardware":"Ethernet","Type":"Ethernet"],"Proxies":existing]
        let url = URL(fileURLWithPath:path as String)
        func writeFixture(_ networkServices: Any) throws {
            let bytes = try PropertyListSerialization.data(fromPropertyList:["NetworkServices":networkServices],format:.xml,options:0)
            try bytes.write(to:url,options:.atomic)
        }
        try writeFixture([id:service])
        func stageAndReopen(_ change: ([String:Any]) throws -> [String:Any]) throws {
            let prefs = try openFile()
            if try SystemRelay.stage(prefs,service:id,change) {
                try writeFixture(XCTUnwrap(SCPreferencesGetValue(prefs,"NetworkServices" as CFString)))
            }
        }
        // 即使使用私有偏好文件，系统也可能要求授权。单独验证拒绝路径，再通过测试文件保存已暂存的修改。
        let preflight = try openFile()
        if SCPreferencesLock(preflight,false) { SCPreferencesUnlock(preflight) }
        else {
            XCTAssertThrowsError(try SystemRelay.changePreferences(preflight,service:id,apply:false) { _ in XCTFail("拒绝授权后不应写入"); return [:] })
        }
        let journal = RelayJournal(service:id,current:existing,port:17777)
        // 只写入隔离的配置文件，保留宿主机的活动网络服务。
        try stageAndReopen {
            XCTAssertEqual($0["HTTPPort"] as? Int,9002)
            return $0.merging(journal.owned) { _, value in value }
        }
        let recovered = try RelayJournal(data:journal.data())
        try stageAndReopen {
            XCTAssertEqual($0["HTTPPort"] as? Int,17777)
            XCTAssertEqual($0["ExceptionsList"] as? [String], ["localhost"])
            let google = try XCTUnwrap(URL(string: "https://www.google.com"))
            let routes = CFNetworkCopyProxiesForURL(google as CFURL, $0 as CFDictionary).takeRetainedValue() as? [[String: Any]]
            XCTAssertEqual(routes?.first?[kCFProxyHostNameKey as String] as? String, "127.0.0.1")
            XCTAssertEqual(routes?.first?[kCFProxyPortNumberKey as String] as? Int, 17777)
            return try recovered.restored($0)
        }
        try stageAndReopen {
            XCTAssertTrue(NSDictionary(dictionary:$0).isEqual(to:existing))
            var other = $0; other["HTTPPort"] = 9999; return other
        }
        XCTAssertThrowsError(try stageAndReopen { try recovered.restored($0) })
        try stageAndReopen { XCTAssertEqual($0["HTTPPort"] as? Int,9999); return $0 }

        let snapshots: [[String: Any]] = [[:], ["ExceptionsList": [String]()]]
        for original in snapshots {
            let defaults = try RelayJournal(data: RelayJournal(service: id, current: original, port: 17777).data())
            var applied = original.merging(defaults.owned) { _, value in value }
            XCTAssertEqual(applied["ExceptionsList"] as? [String], ["127.0.0.1", "localhost", "*.local"])
            XCTAssertTrue(NSDictionary(dictionary: try defaults.restored(applied)).isEqual(to: original))
            applied["ExceptionsList"] = ["office.local"]
            XCTAssertEqual(try defaults.restored(applied)["ExceptionsList"] as? [String], ["office.local"])
        }
    }

    @MainActor func testLiveAccessSwitchKeepsCoreAndCommitsOnlySuccessfulChanges() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let core = env["SHOUBIAN_TEST_MIHOMO"], let app = env["SHOUBIAN_TEST_APP"] else {
            throw XCTSkip("需要本机核心和测试看护。")
        }
        let domain = "relay-access-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: domain); try? FileManager.default.removeItem(at: root) }
        var systemPort: Int?, allowed = false
        let settings = RelaySystemSettings(pending: { systemPort != nil }, enable: { port in
            guard allowed else { throw RelayError("需要管理员授权") }
            systemPort = port
        }, restore: { _ in
            guard allowed else { throw RelayError("需要管理员授权") }
            systemPort = nil
        }, checkOwnership: {}, keepExternal: {})
        defaults.set(core, forKey: "relay.core")
        defaults.set(RelayRoute.direct.rawValue, forKey: "relay.route")
        let port = try relayLoopbackPort()
        defaults.set(port, forKey: "relay.port")
        let model = ProxyController(defaults: defaults, sessionsRoot: root, watchExecutable: URL(fileURLWithPath: app), systemSettings: settings)
        defer { model.shutdown() }
        func change(_ target: RelayAccess) async throws {
            model.changeAccess(target)
            for _ in 0..<100 where model.applying { try await Task.sleep(for: .milliseconds(30)) }
            XCTAssertFalse(model.applying)
        }
        XCTAssertEqual(model.access, .local)
        try await change(.system)
        XCTAssertEqual(model.access, .system)
        XCTAssertNil(systemPort)
        try await change(.local)
        model.start()
        for _ in 0..<240 where model.starting { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(model.active, model.status)
        let sessions = try FileManager.default.contentsOfDirectory(atPath: root.path)
        try await change(.system)
        XCTAssertTrue(model.accessError?.contains("管理员授权") == true)
        XCTAssertEqual(model.access, .local)
        allowed = true
        try await change(.system)
        XCTAssertEqual(systemPort, port)
        XCTAssertEqual(defaults.string(forKey: "relay.access"), RelayAccess.system.rawValue)
        allowed = false
        try await change(.local)
        XCTAssertEqual(model.access, .system)
        XCTAssertEqual(systemPort, port)
        allowed = true
        try await change(.local)
        XCTAssertNil(systemPort)
        XCTAssertNil(model.accessError)
        XCTAssertEqual(model.access, .local)
        XCTAssertTrue(model.active)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), sessions)
        XCTAssertThrowsError(try relayLoopbackPort(port))
    }
}
