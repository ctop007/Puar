import AppKit
import XCTest
@testable import Shoubian

final class ProxyLaunchTests: XCTestCase {
    @MainActor func testPreparingToQuitRestoresOnceAndPreservesPreferenceIfUpdaterCannotLaunch() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let core = env["SHOUBIAN_TEST_MIHOMO"], let app = env["SHOUBIAN_TEST_APP"] else {
            throw XCTSkip("需要独立测试包的核心和看护可执行文件。")
        }
        let domain = "puar.tests.restore." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(domain)
        defer { prefs.removePersistentDomain(forName: domain); try? FileManager.default.removeItem(at: root) }
        prefs.set(core, forKey: "relay.core")
        prefs.set(RelayRoute.direct.rawValue, forKey: "relay.route")
        prefs.set(RelayAccess.system.rawValue, forKey: "relay.access")
        prefs.set(try relayLoopbackPort(), forKey: "relay.port")
        var pending = false, restores = 0
        let fake = RelaySystemSettings(pending: { pending }, enable: { _ in pending = true },
            restore: { _ in restores += 1; pending = false }, checkOwnership: { XCTAssertTrue(pending) },
            keepExternal: { XCTFail("测试不应修改真实系统设置") })
        let model = ProxyController(defaults: prefs, sessionsRoot: root, watchExecutable: URL(fileURLWithPath: app),
                                    systemSettings: fake, readLibrary: { RelayLibrary() }, saveLibrary: { _ in })
        defer { model.shutdown() }
        model.start()
        for _ in 0..<160 where model.starting { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(model.active, model.status)
        XCTAssertTrue(pending)
        XCTAssertTrue(model.prepareForExit())
        XCTAssertFalse(model.active)
        XCTAssertFalse(pending)
        XCTAssertFalse(model.needsRecovery)
        XCTAssertTrue(model.status.contains("系统代理已恢复"))
        XCTAssertEqual(model.access, .system)
        XCTAssertTrue(ProxyController.savedResumeOnLaunch(defaults: prefs))
        XCTAssertTrue(model.prepareForExit())
        XCTAssertEqual(restores, 1)
    }

    @MainActor func testControllerStartsAndStopsIsolatedLocalCore() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let app = env["SHOUBIAN_TEST_APP"] else {
            throw XCTSkip("需指定已打包的 Puar 可执行文件。")
        }
        let executable = URL(fileURLWithPath: app)
        let contents = executable.deletingLastPathComponent().deletingLastPathComponent()
        let bundle = try XCTUnwrap(Bundle(url: contents.deletingLastPathComponent()))
        let domain = "com.shoubian.tests." + UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = try XCTUnwrap(UserDefaults(suiteName:domain))
        defer { defaults.removePersistentDomain(forName:domain); try? FileManager.default.removeItem(at:root) }
        defaults.set(RelayRoute.direct.rawValue,forKey:"relay.route")
        let port = try relayLoopbackPort()
        defaults.set(port,forKey:"relay.port")
        let model = ProxyController(defaults: defaults, sessionsRoot: root, watchExecutable: executable, bundle: bundle)
        defer { model.shutdown() }
        XCTAssertEqual(model.access,.local)
        XCTAssertEqual(model.corePath, contents.appendingPathComponent("Helpers/mihomo").path)
        XCTAssertNil(defaults.string(forKey: "relay.core"))
        // 已选的外部核心在本次运行中被卸载，连接时应切回随包核心。
        model.corePath = root.appendingPathComponent("removed-core").path
        model.start()
        let deadline = Date().addingTimeInterval(12)
        while model.starting, Date() < deadline { try await Task.sleep(for:.milliseconds(30)) }
        XCTAssertTrue(model.active,model.status)
        XCTAssertEqual(model.corePath, model.bundledCore.path)
        XCTAssertNil(defaults.string(forKey: "relay.core"))
        XCTAssertThrowsError(try relayLoopbackPort(port))
        let session = try XCTUnwrap(try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil).first)
        XCTAssertFalse(FileManager.default.fileExists(atPath:session.appendingPathComponent("config.json").path))
        model.stop()
        for _ in 0..<80 where FileManager.default.fileExists(atPath:session.path) { try await Task.sleep(for:.milliseconds(50)) }
        XCTAssertFalse(model.active)
        XCTAssertFalse(FileManager.default.fileExists(atPath:session.path))
        XCTAssertEqual(try relayLoopbackPort(port),port)
    }
    @MainActor func testImmediateCancelLeavesNoSessionAndReconnectHandlesWake() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let core = env["SHOUBIAN_TEST_MIHOMO"], let app = env["SHOUBIAN_TEST_APP"] else {
            throw XCTSkip("需要本机核心和看护可执行文件。")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let domain = "cancel-relay-test." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain); try? FileManager.default.removeItem(at: root) }
        prefs.set(core, forKey: "relay.core")
        prefs.set(RelayRoute.direct.rawValue, forKey: "relay.route")
        let port = try relayLoopbackPort()
        prefs.set(port, forKey: "relay.port")
        let model = ProxyController(defaults: prefs, sessionsRoot: root, watchExecutable: URL(fileURLWithPath: app))
        defer { model.shutdown() }
        model.start()
        XCTAssertTrue(model.starting)
        model.stop()
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertFalse(model.active)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [], "取消后仍残留会话配置")
        XCTAssertEqual(try relayLoopbackPort(port), port)
        model.start()
        for _ in 0..<120 where model.starting { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(model.active, model.status)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        for _ in 0..<30 where !model.logs.contains(where: { $0.contains("唤醒后重新检查") }) {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(model.logs.contains { $0.contains("唤醒后重新检查") })
        XCTAssertTrue(model.active)
        model.stop()
    }

    @MainActor func testWatcherExitsBeforeCoreStartupLeavesNoPrivateConfig() async throws {
        guard let core = ProcessInfo.processInfo.environment["SHOUBIAN_TEST_MIHOMO"] else { throw XCTSkip("需要已安装的本机核心。") }
        let domain = "watcher-exit-test." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { prefs.removePersistentDomain(forName: domain); try? FileManager.default.removeItem(at: root) }
        prefs.set(core, forKey: "relay.core")
        prefs.set(RelayRoute.direct.rawValue, forKey: "relay.route")
        prefs.set(try relayLoopbackPort(), forKey: "relay.port")
        let model = ProxyController(defaults: prefs, sessionsRoot: root, watchExecutable: URL(fileURLWithPath: "/usr/bin/false"))
        model.start()
        for _ in 0..<120 where model.starting { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(model.active)
        XCTAssertFalse(model.starting)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [], "看护进程提前退出后仍残留会话配置")
    }

    @MainActor func testCoreExitDuringLocalSessionReclaimsPortAndReconnects() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let core = env["SHOUBIAN_TEST_MIHOMO"], let app = env["SHOUBIAN_TEST_APP"] else { throw XCTSkip("需要本机测试核心和已打包看护。") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let domain = "core-exit-test." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain); try? FileManager.default.removeItem(at: root) }
        let port = try relayLoopbackPort()
        prefs.set(core, forKey: "relay.core"); prefs.set(RelayRoute.direct.rawValue, forKey: "relay.route")
        prefs.set(port, forKey: "relay.port")
        let model = ProxyController(defaults: prefs, sessionsRoot: root, watchExecutable: URL(fileURLWithPath: app))
        defer { model.shutdown() }
        func connect() async throws {
            model.start()
            for _ in 0..<120 where model.starting { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertTrue(model.active, model.status)
        }
        try await connect()
        let session = try XCTUnwrap(try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first)
        func output(_ path: String, _ args: [String]) throws -> String {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: path); p.arguments = args
            p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
            try p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func children(of parent: pid_t) throws -> [pid_t] {
            try output("/usr/bin/pgrep", ["-P", String(parent)]).split(whereSeparator: \.isWhitespace).compactMap { pid_t($0) }
        }
        func owns(_ pid: pid_t, binary: String) throws -> Bool {
            var buffer = [CChar](repeating: 0, count: 4096)
            guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return false }
            let actual = URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath().path
            let command = try output("/bin/ps", ["-ww", "-p", String(pid), "-o", "args="])
            return actual == URL(fileURLWithPath: binary).resolvingSymlinksInPath().path &&
                   command.contains(session.lastPathComponent)
        }
        print("受控连接已启动，核对看护和核心归属。")
        let watchers = try children(of: getpid()).filter { try owns($0, binary: app) }
        guard watchers.count == 1, let watcher = watchers.first else { XCTFail("未确认测试看护归属，未发信号。"); return }
        let cores = try children(of: watcher).filter { try owns($0, binary: core) }
        guard cores.count == 1, let child = cores.first else { XCTFail("未确认测试核心归属，未发信号。"); return }
        print("已核对路径、父进程及唯一会话目录，即将终止测试核心。")
        XCTAssertEqual(kill(child, SIGKILL), 0)
        for _ in 0..<120 where model.active { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(model.active)
        XCTAssertTrue(model.logs.contains { $0.contains("核心已退出") })
        XCTAssertFalse(FileManager.default.fileExists(atPath: session.path))
        XCTAssertEqual(try relayLoopbackPort(port), port)
        try await connect()
    }

    func testScriptCannotBeExecutedAsAProxyCore() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let file = root.appendingPathComponent("wrong-file")
        try Data("#!/bin/sh\necho mihomo\n".utf8).write(to:file)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:file.path)
        XCTAssertThrowsError(try ProxyController.validateCore(file.path,directory:root))
    }
}
