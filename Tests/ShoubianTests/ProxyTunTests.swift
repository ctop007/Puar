import Darwin
import XCTest
@testable import Shoubian

final class ProxyTunTests: XCTestCase {
    private var watcher: URL {
        if let path = ProcessInfo.processInfo.environment["SHOUBIAN_TEST_APP"] { return URL(fileURLWithPath: path) }
        return Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("Puar")
    }

    private func installedCore() throws -> String {
        let path = ProxyController.availableCore(saved: ProcessInfo.processInfo.environment["SHOUBIAN_TEST_MIHOMO"])
        if path.isEmpty { throw XCTSkip("需要已安装的本机 Mihomo 核心。") }
        return path
    }

    func testTunConfigUsesFakeIPAndPassesInstalledMihomoValidation() throws {
        var config = RelayCoreConfig(library: RelayLibrary(), route: .direct, port: 17893, controller: 19843, token: "test")
        let plain = try XCTUnwrap(JSONSerialization.jsonObject(with: config.data()) as? [String: Any])
        XCTAssertNil(plain["tun"]); XCTAssertNil(plain["sniffer"])
        let plainDNS = try XCTUnwrap(plain["dns"] as? [String: Any])
        XCTAssertEqual(plainDNS["enable"] as? Bool, true)
        XCTAssertEqual(plainDNS["enhanced-mode"] as? String, "normal")
        config.tun = true
        let data = try config.data(), object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let tun = try XCTUnwrap(object["tun"] as? [String: Any]), dns = try XCTUnwrap(object["dns"] as? [String: Any])
        for key in ["enable", "auto-route", "auto-detect-interface"] { XCTAssertEqual(tun[key] as? Bool, true, key) }
        XCTAssertEqual(tun["strict-route"] as? Bool, false)
        XCTAssertEqual(tun["mtu"] as? Int, 1500)
        XCTAssertEqual(tun["stack"] as? String, "mixed")
        XCTAssertNil(tun["dns-mode"])
        XCTAssertEqual(tun["dns-hijack"] as? [String], ["any:53", "tcp://any:53"])
        XCTAssertEqual(dns["enable"] as? Bool, true); XCTAssertEqual(dns["enhanced-mode"] as? String, "fake-ip")
        XCTAssertEqual(dns["fake-ip-range"] as? String, "198.19.0.1/16")
        XCTAssertNil(dns["fallback"], "Fake-IP 模式下不应并发查询海外 fallback 拖慢国内直连解析")
        let expectedNameservers = ["223.5.5.5", "119.29.29.29", "https://dns.alidns.com/dns-query"]
        XCTAssertEqual(dns["nameserver"] as? [String], expectedNameservers)
        XCTAssertEqual(dns["proxy-server-nameserver"] as? [String], expectedNameservers)
        XCTAssertTrue((dns["fake-ip-filter"] as? [String])?.contains("*.local") == true)
        XCTAssertTrue((dns["fake-ip-filter"] as? [String])?.contains("time.*.com") == true)
        let sniffer = try XCTUnwrap(object["sniffer"] as? [String: Any])
        XCTAssertEqual(sniffer["enable"] as? Bool, true)
        XCTAssertEqual(sniffer["parse-pure-ip"] as? Bool, true)
        XCTAssertEqual(sniffer["force-dns-mapping"] as? Bool, true)
        let skipped = try XCTUnwrap(sniffer["skip-dst-address"] as? [String])
        XCTAssertFalse(skipped.contains("0.0.0.0/1"), "不能跳过公网 IPv4，否则 HTTPDNS 等纯 IP 请求无法嗅探域名走直连")
        XCTAssertFalse(skipped.contains("::/0"), "不能跳过全部 IPv6 嗅探")
        XCTAssertTrue(skipped.contains("192.168.0.0/16"))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try RelayFiles.store(data, at: dir.appendingPathComponent("config.json"))
        // 执行真实核心的版本检查和配置校验，不启动监听、不改变宿主路由。
        try ProxyController.validateCore(installedCore(), directory: dir)
    }

    func testOnlyExactNoResolveTargetsOptOutOfHostReplacement() throws {
        var library = RelayLibrary()
        let pinned = try RelayRule(kind: .ipv4, value: "203.0.113.7", action: .proxy)
        library.rules = [
            pinned,
            try RelayRule(kind: .ipv4, value: "203.0.113.0/24", action: .direct),
            try RelayRule(kind: .ipv4, value: "203.0.113.8", action: .proxy, noResolve: false),
            try RelayRule(kind: .ipv4, value: "198.18.1.2", action: .direct),
            try RelayRule(kind: .ipv4, value: "198.19.1.2", action: .direct)
        ]
        library.appendedRules = [pinned, try RelayRule(kind: .ipv6, value: "2001:db8::9", action: .reject)]
        let config = RelayCoreConfig(library: library, route: .rule, port: 17893, controller: 19843, token: "test", tun: true)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: config.data()) as? [String: Any])
        let sniffer = try XCTUnwrap(payload["sniffer"] as? [String: Any])
        let skipped = try XCTUnwrap(sniffer["skip-dst-address"] as? [String])
        XCTAssertEqual(skipped.filter { $0 == "203.0.113.7/32" }.count, 1)
        XCTAssertTrue(skipped.contains("2001:db8::9/128"))
        XCTAssertFalse(skipped.contains("203.0.113.0/24"))
        XCTAssertFalse(skipped.contains("203.0.113.8/32"))
        XCTAssertFalse(skipped.contains { $0.hasPrefix("198.18.") || $0.hasPrefix("198.19.") })
    }

    func testChinaCommonPresetPassesInstalledMihomoValidation() throws {
        var library = RelayLibrary()
        library.presetActions["cn-common"] = .direct
        let config = RelayCoreConfig(library: library, route: .rule, port: 17893, controller: 19843, token: "test", tun: true)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cn-common-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try RelayFiles.store(config.data(), at: dir.appendingPathComponent("config.json"))
        try ProxyController.validateCore(installedCore(), directory: dir)
    }

    @MainActor func testDisconnectedProbeMeasuresLatenciesAndAutoSortsWithRealCore() async throws {
        let core = try installedCore()
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("relay-probe-offline-" + UUID().uuidString)
        try RelayFiles.privateDirectory(root)
        defer { try? fm.removeItem(at: root) }

        // 启动三个本地回环 HTTP 代理：slow（约 220ms）、fast（约 15ms）、dead（未监听端口）。
        let fixture = #"""
        import json, os, pathlib, signal, socketserver, sys, threading, time
        folder = pathlib.Path(sys.argv[1])
        class Server(socketserver.ThreadingTCPServer):
            allow_reuse_address = True
            daemon_threads = True
        class Handler(socketserver.StreamRequestHandler):
            def handle(self):
                self.connection.settimeout(4)
                delay = self.server.delay
                if delay > 0: time.sleep(delay)
                line = self.rfile.readline(2048).decode('ascii', 'replace').strip()
                if not line: return
                for _ in range(30):
                    if self.rfile.readline(2048) in (b'\r\n', b'\n', b''): break
                if line.startswith('CONNECT '):
                    self.wfile.write(b'HTTP/1.1 200 Connection established\r\n\r\n')
                    line = self.rfile.readline(2048).decode('ascii', 'replace').strip()
                    for _ in range(30):
                        if self.rfile.readline(2048) in (b'\r\n', b'\n', b''): break
                self.wfile.write(b'HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n')
        servers = {}
        for name, delay in [('origin', 0.0), ('slow', 0.22), ('fast', 0.015)]:
            s = Server(('127.0.0.1', 0), Handler)
            s.delay = delay
            servers[name] = s
            threading.Thread(target=s.serve_forever, daemon=True).start()
        tmp = folder / 'ports.tmp'
        tmp.write_text(json.dumps({k: v.server_address[1] for k, v in servers.items()}))
        os.replace(tmp, folder / 'ports.json')
        signal.pause()
        """#
        let py = Process()
        py.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        py.arguments = ["-I", "-u", "-c", fixture, root.path]
        py.standardOutput = FileHandle.nullDevice
        py.standardError = FileHandle.nullDevice
        try py.run()
        defer {
            if py.isRunning { py.terminate(); py.waitUntilExit() }
        }
        let portsFile = root.appendingPathComponent("ports.json")
        for _ in 0..<80 where !fm.fileExists(atPath: portsFile.path) && py.isRunning {
            try await Task.sleep(for: .milliseconds(50))
        }
        let ports = try JSONDecoder().decode([String: Int].self, from: Data(contentsOf: portsFile))
        let deadPort = try relayLoopbackPort()
        let rows: [[String: Any]] = [
            ["name": "离线节点", "type": "http", "server": "127.0.0.1", "port": deadPort],
            ["name": "较慢节点", "type": "http", "server": "127.0.0.1", "port": try XCTUnwrap(ports["slow"])],
            ["name": "最快节点", "type": "http", "server": "127.0.0.1", "port": try XCTUnwrap(ports["fast"])]
        ]
        let source = try RelayImport.parse(JSONSerialization.data(withJSONObject: ["proxies": rows]),
                                           source: UUID(), address: nil, name: "离线测速")
        let domain = "relay-offline-probe-" + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain) }
        prefs.set(core, forKey: "relay.core")
        prefs.set(2, forKey: "relay.probeTimeout")
        prefs.set("http://127.0.0.1:\(try XCTUnwrap(ports["origin"]))/health", forKey: "relay.probeURL")

        let sessionsDir = root.appendingPathComponent("sessions")
        let model = ProxyController(defaults: prefs, sessionsRoot: sessionsDir, watchExecutable: watcher,
                                    saveLibrary: { _ in })
        defer { model.shutdown() }
        await model.accept(source)
        let deadID = source.nodes[0].id
        let slowID = source.nodes[1].id
        let fastID = source.nodes[2].id
        XCTAssertFalse(model.active)
        XCTAssertEqual(model.library.queue, [deadID, slowID, fastID])

        // 模拟用户曾手选较慢节点为首选；批量测速并自动排序后，首选节点也应自动切换至最快节点而非锁死在慢节点上。
        model.selectNode(slowID)
        XCTAssertEqual(model.preferredNodeID, slowID)

        await model.probeAllQueueNodes()
        XCTAssertFalse(model.active)
        XCTAssertFalse(model.probingAll)
        let fastMs = try XCTUnwrap(model.nodeLatencies[fastID]?.milliseconds, "最快节点应测得延迟")
        let slowMs = try XCTUnwrap(model.nodeLatencies[slowID]?.milliseconds, "较慢节点应测得延迟")
        XCTAssertLessThan(fastMs, slowMs)
        XCTAssertNil(model.nodeLatencies[deadID]?.milliseconds)
        XCTAssertEqual(model.library.queue, [fastID, slowID, deadID], "测速后应自动按延迟升序排列，失效节点沉底")
        XCTAssertEqual(model.preferredNodeID, fastID, "测速自动排序后应同步将首选节点更新为延迟最低的节点")

        // 验证临时测速核心目录已干净回收。
        for _ in 0..<40 {
            let entries = (try? fm.contentsOfDirectory(atPath: sessionsDir.path)) ?? []
            if entries.isEmpty { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual((try? fm.contentsOfDirectory(atPath: sessionsDir.path)) ?? [], [])
    }

    @MainActor func testWatcherReapsOnStopParentExitAndSignals() async throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try RelayFiles.privateDirectory(root)
        defer { try? fm.removeItem(at: root) }
        let core = root.appendingPathComponent("test-core")
        try Data("""
        #!/bin/sh
        if [ -f "$2/ignore-term" ]; then trap '' TERM; fi
        printf '%s' "$$" > "$2/pid.tmp" && /bin/mv "$2/pid.tmp" "$2/pid"
        exec /bin/sleep 20
        """.utf8).write(to: core)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: core.path)
        for trigger in ["stop", "parent", "term", "int"] {
            let dir = root.appendingPathComponent("session-" + UUID().uuidString)
            try RelayFiles.store(Data(), at: dir.appendingPathComponent("config.json"))
            if trigger == "int" { try Data().write(to: dir.appendingPathComponent("ignore-term")) }
            let parent = Process(), watch = Process()
            parent.executableURL = URL(fileURLWithPath: "/bin/sleep"); parent.arguments = ["20"]
            try parent.run()
            defer { if parent.isRunning { parent.terminate() } }
            watch.executableURL = watcher; watch.arguments = ["--watch-core", core.path, dir.path, String(parent.processIdentifier)]
            try watch.run()
            defer { if watch.isRunning { watch.terminate() } }
            let pidFile = dir.appendingPathComponent("pid")
            for _ in 0..<100 where !fm.fileExists(atPath: pidFile.path) { try await Task.sleep(for: .milliseconds(30)) }
            let pid = try XCTUnwrap(pid_t(String(contentsOf: pidFile, encoding: .utf8)))
            switch trigger {
            case "stop": try Data().write(to: dir.appendingPathComponent("stop"))
            case "parent": parent.terminate()
            case "term": watch.terminate()
            default: XCTAssertEqual(kill(watch.processIdentifier, SIGINT), 0)
            }
            for _ in 0..<120 where watch.isRunning { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertFalse(watch.isRunning, trigger)
            if !watch.isRunning { XCTAssertEqual(watch.terminationStatus, trigger == "int" ? SIGKILL : SIGTERM, trigger) }
            XCTAssertTrue(CoreWatch.exited(pid), trigger); XCTAssertFalse(fm.fileExists(atPath: dir.path), trigger)
        }
    }

    @MainActor func testCancelledTunSwitchRestoresSystemAndAllowsReconnect() async throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let domain = "relay-tun-test." + UUID().uuidString, prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain); try? fm.removeItem(at: root) }
        let port = try relayLoopbackPort()
        prefs.set(try installedCore(), forKey: "relay.core"); prefs.set(port, forKey: "relay.port")
        prefs.set(RelayRoute.direct.rawValue, forKey: "relay.route")
        var systemPort: Int?, prompts = 0
        var settings = RelaySystemSettings(pending: { systemPort != nil }, enable: { systemPort = $0 }, restore: { _ in systemPort = nil }, checkOwnership: {})
        settings.authorizeTun = { _, args in
            prompts += 1; XCTAssertNil(systemPort); XCTAssertEqual(args.last, String(getpid()))
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/printf"); p.arguments = ["cancelled"]; return p
        }
        let model = ProxyController(defaults: prefs, sessionsRoot: root, watchExecutable: watcher, systemSettings: settings)
        defer { model.shutdown() }
        func settle() async throws {
            for _ in 0..<200 where model.starting || model.applying { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertFalse(model.starting); XCTAssertFalse(model.applying)
        }
        model.changeAccess(.tun); XCTAssertEqual(prefs.string(forKey: "relay.access"), RelayAccess.tun.rawValue)
        model.changeAccess(.system); model.start(); try await settle()
        XCTAssertTrue(model.active, model.status); XCTAssertEqual(systemPort, port)
        model.changeAccess(.tun); try await settle()
        XCTAssertEqual(prompts, 1); XCTAssertFalse(model.active); XCTAssertNil(systemPort)
        XCTAssertEqual(model.access, .system); XCTAssertTrue(model.accessError?.contains("已取消管理员授权") == true)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: root.path).isEmpty); XCTAssertEqual(try relayLoopbackPort(port), port)
        model.changeAccess(.local); model.start(); try await settle()
        XCTAssertTrue(model.active, model.status); XCTAssertNil(model.accessError)
    }

    @MainActor func testSystemProxyAutomaticallyFallsBackWhenConfiguredPortIsTemporarilyOccupied() async throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let domain = "relay-port-fallback." + UUID().uuidString, prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain); try? fm.removeItem(at: root) }

        // 模拟前一次 root TUN 核心连接在默认端口上仍占用或处于跨 UID TIME_WAIT 保护期。
        let occupiedFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(occupiedFD, 0)
        defer { Darwin.close(occupiedFD) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let occupiedPort: Int = withUnsafeMutablePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                var size = socklen_t(MemoryLayout<sockaddr_in>.size)
                guard Darwin.bind(occupiedFD, $0, size) == 0,
                      Darwin.listen(occupiedFD, 1) == 0,
                      Darwin.getsockname(occupiedFD, $0, &size) == 0 else { return -1 }
                return Int(UInt16(bigEndian: ptr.pointee.sin_port))
            }
        }
        XCTAssertGreaterThan(occupiedPort, 0)

        prefs.set(try installedCore(), forKey: "relay.core")
        prefs.set(occupiedPort, forKey: "relay.port")
        prefs.set(RelayRoute.direct.rawValue, forKey: "relay.route")
        prefs.set(RelayAccess.system.rawValue, forKey: "relay.access")
        var appliedSystemPort: Int?
        let settings = RelaySystemSettings(
            pending: { appliedSystemPort != nil },
            enable: { appliedSystemPort = $0 },
            restore: { _ in appliedSystemPort = nil },
            checkOwnership: {}
        )
        let model = ProxyController(defaults: prefs, sessionsRoot: root, watchExecutable: watcher, systemSettings: settings)
        defer { model.shutdown() }

        model.start()
        for _ in 0..<240 where model.starting || model.applying {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(model.active, model.status)
        XCTAssertEqual(model.port, occupiedPort, "不应篡改用户保存的默认端口偏好")
        XCTAssertNotEqual(model.activePort, occupiedPort, "原端口被占用时系统代理应自动顺延至相邻空闲端口")
        XCTAssertEqual(appliedSystemPort, model.activePort, "写入系统网络设置的代理端口必须与实际运行端口一致")
    }
}
