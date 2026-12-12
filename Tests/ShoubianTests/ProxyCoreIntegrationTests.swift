import Darwin
import Foundation
import XCTest
@testable import Shoubian

/// Opt in by setting SHOUBIAN_TEST_MIHOMO to an existing Mihomo executable.
/// The core uses a new temporary configuration, with every listener and destination on loopback.
final class ProxyCoreIntegrationTests: XCTestCase {
    func testOrderedFailoverThroughRealMixedPort() async throws {
        guard let path = ProcessInfo.processInfo.environment["SHOUBIAN_TEST_MIHOMO"], !path.isEmpty else {
            throw XCTSkip("设置 SHOUBIAN_TEST_MIHOMO 为本机兼容核心的可执行文件路径后运行。")
        }
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: path))
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("shoubian-loopback-" + UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let fixtures = Process()
        fixtures.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        fixtures.arguments = ["-I", "-u", "-c", Self.fixtureProgram, dir.path, "--tls"]
        fixtures.standardOutput = FileHandle.nullDevice
        fixtures.standardError = FileHandle.standardError
        try fixtures.run()
        defer { Self.terminate(fixtures) }
        let inventory = dir.appendingPathComponent("ports.json")
        for _ in 0..<80 where !fm.fileExists(atPath: inventory.path) && fixtures.isRunning {
            try await Task.sleep(for: .milliseconds(50))
        }
        let ports = try JSONDecoder().decode([String: Int].self, from: Data(contentsOf: inventory))
        let primaryPort = try XCTUnwrap(ports["A"])
        let backupPort = try XCTUnwrap(ports["B"])
        let destination = try XCTUnwrap(ports["origin"])
        let subscription = """
        proxies:
          - {name: A, type: http, server: 127.0.0.1, port: \(primaryPort)}
          - {name: B, type: http, server: 127.0.0.1, port: \(backupPort)}
        rules:
          - DOMAIN,localhost,DIRECT
          - DOMAIN,cached-web.fixture.test,QUEUE
          - IP-CIDR,203.0.113.7/32,QUEUE,no-resolve
          - IP-CIDR,127.0.0.1/32,QUEUE,no-resolve
          - MATCH,REJECT
        """
        let source = try RelayImport.parse(Data(subscription.utf8), source: UUID(), address: nil, name: "本地集成测试")
        var library = RelayLibrary()
        library.replace(source)
        XCTAssertEqual(library.nodes.map(\.name), ["A", "B"])
        let a = try XCTUnwrap(library.nodes.first), b = try XCTUnwrap(library.nodes.last)
        // 使用与产品默认端口相同的非临时端口范围，避免 URLSession 的临时客户端端口抢占监听位。
        let mixedPort = try XCTUnwrap((0..<32).lazy.compactMap { _ in try? relayLoopbackPort(Int.random(in: 20000..<40000)) }.first)
        var controllerPort = try relayLoopbackPort()
        while controllerPort == mixedPort { controllerPort = try relayLoopbackPort() }
        let api = RelayAPI(port: controllerPort, token: UUID().uuidString)
        defer { api.session.invalidateAndCancel() }
        var config = RelayCoreConfig(library: library, route: .global, port: mixedPort, controller: controllerPort, token: api.token)
        let configFile = dir.appendingPathComponent("config.json")
        try config.data().write(to: configFile)
        let core = Process()
        core.executableURL = URL(fileURLWithPath: path)
        core.arguments = ["-d", dir.path, "-f", configFile.path]
        core.environment = ["PATH": "/usr/bin:/bin", "XDG_CONFIG_HOME": dir.path]
        core.currentDirectoryURL = dir
        let diagnostic = Pipe()
        core.standardOutput = diagnostic
        core.standardError = diagnostic
        try core.run()
        defer { Self.terminate(core) }
        var started = false
        for _ in 0..<50 where core.isRunning {
            if (try? await api.request("/version")["meta"] as? Bool) == true { started = true; break }
            try await Task.sleep(for: .milliseconds(80))
        }
        guard started else {
            Self.terminate(core)
            let log = diagnostic.fileHandleForReading.readDataToEndOfFile()
            XCTFail("独立测试核心未通过本地就绪检查。" + String(decoding: log.suffix(2048), as: UTF8.self))
            return
        }
        try await api.activateGroups(nodes: library.nodes.map(\.coreName), selected: "REJECT")
        try await api.requireMixedPort(mixedPort)
        var health = RelayHealth()
        var now = Date()
        func probe() async throws -> String? {
            let order = health.probeOrder(queue: library.queue, current: nil, returnToPreferred: true, now: now)
            var delays: [String: Int] = [:]
            for id in order {
                let result = await api.measure(id: id, url: "http://127.0.0.1:\(destination)/health", timeout: 5)
                delays[id] = result.milliseconds ?? -1
            }
            health.record(delays, now: now, freezeSeconds: 120)
            let chosen = order.first { (delays[$0] ?? -1) >= 0 }
            try await api.setSelection("SHOUBIAN", name: chosen.map { "n-" + $0 } ?? "REJECT")
            return chosen
        }
        func availability(_ label: String, up: Bool) throws {
            let file = dir.appendingPathComponent(label + ".down")
            if up { try fm.removeItem(at: file) } else { try Data().write(to: file, options: .atomic) }
        }
        func request(_ host: String = "127.0.0.1") throws -> String {
            let client = try FixtureTunnel(proxyPort: mixedPort, target: host + ":" + String(destination))
            return try client.identity()
        }

        let initial = try await probe()
        XCTAssertEqual(initial, a.id)
        XCTAssertEqual(try request(), "A")
        try availability("A", up: false)
        let failover = try await probe()
        XCTAssertEqual(failover, b.id)
        let ongoing = try FixtureTunnel(proxyPort: mixedPort, target: "127.0.0.1:\(destination)")
        XCTAssertEqual(try ongoing.identity(), "B")
        XCTAssertEqual(try request(), "B")
        try availability("B", up: false)
        let exhausted = try await probe()
        XCTAssertNil(exhausted)
        XCTAssertThrowsError(try request())

        // A previously accepted tunnel is kept open while both nodes reject new sockets.
        XCTAssertEqual(try ongoing.identity(), "B")
        try availability("A", up: true)
        let firstPass = try await probe()
        XCTAssertNil(firstPass)
        XCTAssertThrowsError(try request())
        now = now.addingTimeInterval(120)
        let secondPass = try await probe()
        XCTAssertEqual(secondPass, a.id)
        XCTAssertEqual(try request(), "A")
        XCTAssertEqual(try ongoing.identity(), "B")

        func reconfigure(_ route: RelayRoute, useTunDNS: Bool = false) async throws {
            config.route = route
            config.tun = useTunDNS
            var settings = try XCTUnwrap(JSONSerialization.jsonObject(with: config.data()) as? [String: Any])
            // 回环入口与 TUN 共用核心的连接处理。只载入 TUN 的 DNS 和域名识别配置，避免接管宿主路由。
            settings.removeValue(forKey: "tun")
            let payload = try JSONSerialization.data(withJSONObject: settings, options: .withoutEscapingSlashes)
            _ = try await api.request("/configs", method: "PUT", body: ["payload": String(decoding: payload, as: UTF8.self)],
                                      query: [.init(name: "force", value: "true")])
            try await api.activateGroups(nodes: library.nodes.map(\.coreName), selected: "REJECT")
        }
        try await reconfigure(.rule)
        XCTAssertThrowsError(try request())
        XCTAssertEqual(try request("localhost"), "origin")
        try await reconfigure(.direct)
        XCTAssertEqual(try request(), "origin")

        try await reconfigure(.rule, useTunDNS: true)
        try await api.setSelection("SHOUBIAN", name: a.coreName)
        // 旧、新临时地址池和未被单地址规则固定的公网缓存都应恢复域名。
        for address in ["198.18.250.234", "198.19.250.234", "203.0.113.8"] {
            let cached = try FixtureTunnel(proxyPort: mixedPort, target: address + ":80")
            XCTAssertEqual(try cached.identity(host: "cached-web.fixture.test"), "A", address)
        }
        let https = Process(), output = Pipe()
        https.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        https.arguments = ["-q", "--silent", "--show-error", "--max-time", "5", "--noproxy", "",
                           "--proxy", "http://127.0.0.1:\(mixedPort)", "--cacert", dir.appendingPathComponent("fixture.pem").path,
                           "--connect-to", "cached-web.fixture.test:443:198.18.250.234:443", "https://cached-web.fixture.test/identity"]
        https.standardOutput = output; https.standardError = output
        try https.run()
        let response = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        https.waitUntilExit()
        XCTAssertEqual(https.terminationStatus, 0, response)
        XCTAssertEqual(response, "A")

        let numeric = try FixtureTunnel(proxyPort: mixedPort, target: "203.0.113.7:80")
        XCTAssertEqual(try numeric.identity(host: "unmatched.fixture.test"), "A")

        // 测试上游已持有该端口。控制器仍可鉴权和选组，但不能把宿主的代理流量交给这个监听器。
        config.port = primaryPort
        try await reconfigure(.global)
        do {
            try await api.requireMixedPort(primaryPort)
            XCTFail("已被其他进程持有的端口不应通过核心归属验证")
        } catch let error as RelayError {
            XCTAssertTrue(error.message.contains("监听端口"))
        }
    }

    /// 使用可配置的真实探测时钟和两个回环节点，保持现有隧道以核对切换后的新连接。
    @MainActor func testRealTimeControllerFailoverOnLoopback() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["SHOUBIAN_TEST_REALTIME_RELAY"] == "1",
              let core = env["SHOUBIAN_TEST_MIHOMO"], let app = env["SHOUBIAN_TEST_APP"] else {
            throw XCTSkip("此场景需要本机看护、核心和约 40 秒的真实探测时钟。")
        }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("relay-clock-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let servers = Process()
        servers.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        servers.arguments = ["-I", "-u", "-c", Self.fixtureProgram, root.path]
        servers.standardOutput = FileHandle.nullDevice
        servers.standardError = FileHandle.nullDevice
        try servers.run()
        defer { Self.terminate(servers) }
        let inventory = root.appendingPathComponent("ports.json")
        for _ in 0..<80 where !fm.fileExists(atPath: inventory.path) && servers.isRunning {
            try await Task.sleep(for: .milliseconds(50))
        }
        let ports = try JSONDecoder().decode([String:Int].self, from: Data(contentsOf: inventory))
        let target = "127.0.0.1:" + String(try XCTUnwrap(ports["origin"]))
        let names = ["A", "B"]
        let rows: [[String:Any]] = try names.map { name in
            ["name":name, "server":"127.0.0.1", "type":"http", "port":try XCTUnwrap(ports[name])]
        }
        let source = try RelayImport.parse(JSONSerialization.data(withJSONObject: ["proxies":rows]),
                                           source: UUID(), address: nil, name: "本机定时探测")
        let domain = "com.shoubian.clock-test." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain) }
        let port = try relayLoopbackPort()
        prefs.set(port, forKey: "relay.port")
        prefs.set(core, forKey: "relay.core")
        prefs.set(2, forKey: "relay.probeInterval")
        prefs.set(8, forKey: "relay.freezeSeconds")
        prefs.set(RelayRoute.global.rawValue, forKey: "relay.route")
        prefs.set("https://" + target + "/health", forKey: "relay.probeURL")
        var writable = true
        let model = ProxyController(defaults: prefs, sessionsRoot: root.appendingPathComponent("sessions"),
                                    watchExecutable: URL(fileURLWithPath: app), saveLibrary: { _ in
            if !writable { throw CocoaError(.fileWriteNoPermission) }
        })
        defer { model.shutdown() }
        await model.accept(source)
        XCTAssertEqual(model.library.queue.count, 2)
        XCTAssertEqual(model.access, .local)
        model.start()
        // Use the fixture's cleartext loopback endpoint, without installing a trusted CA.
        model.probeURL = "http://" + target + "/health"
        var ongoing: FixtureTunnel?
        let started = Date()
        func awaitRoute(_ id: String?, maximum: Int) async throws {
            for _ in 0..<maximum {
                if model.active && model.selectedNode == id { return }
                if let ongoing { XCTAssertEqual(try ongoing.identity(), "B") }
                try await Task.sleep(for: .milliseconds(500))
            }
            throw NSError(domain: "RelayClockTest", code: 1, userInfo: [NSLocalizedDescriptionKey:model.status])
        }
        func elapsed(_ event: String) {
            print(String(format: "真实探测时钟 %.2f 秒 %@", Date().timeIntervalSince(started), event))
        }
        func request() throws -> String { try FixtureTunnel(proxyPort: port, target: target).identity() }
        let a = source.nodes[0].id, b = source.nodes[1].id
        try await awaitRoute(a, maximum: 35)
        XCTAssertEqual(try request(), "A")
        elapsed("首次连接经 A")
        let aDown = root.appendingPathComponent("A.down")
        try Data().write(to: aDown)
        try await awaitRoute(b, maximum: 40)
        XCTAssertEqual(try request(), "B")
        ongoing = try FixtureTunnel(proxyPort: port, target: target)
        XCTAssertEqual(try ongoing?.identity(), "B")
        elapsed("首选关闭后新连接经 B")
        try Data().write(to: root.appendingPathComponent("B.down"))
        try await awaitRoute(nil, maximum: 40)
        XCTAssertThrowsError(try request())
        elapsed("两项均关闭，拒绝新连接")
        try fm.removeItem(at: aDown)
        try await awaitRoute(a, maximum: 70)
        XCTAssertEqual(try request(), "A")
        XCTAssertEqual(try ongoing?.identity(), "B")
        elapsed("A 恢复，新连接经 A，原连接仍经 B")
        XCTAssertTrue(model.traffic.available)
        XCTAssertGreaterThan(model.traffic.uploadTotal + model.traffic.downloadTotal, 0)
        XCTAssertGreaterThan(model.trafficHistory.count, 1)
        let observed = try XCTUnwrap(model.connections.first { $0.target == "127.0.0.1" })
        ongoing = nil
        await model.addConnectionRule(observed.target, action: .direct)
        XCTAssertEqual(model.library.rules.first?.kind, .ipv4)
        model.changeRoute(.rule)
        for _ in 0..<80 where model.applying { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(model.route, .rule)
        XCTAssertEqual(try request(), "origin")
        await model.addConnectionRule(observed.target, action: .proxy)
        XCTAssertEqual(try request(), "A")
        elapsed("从连接列表添加直连和代理规则，真实请求均经指定出口")

        writable = false
        await model.addConnectionRule(observed.target, action: .direct)
        XCTAssertEqual(model.library.rules.first?.action, .proxy)
        XCTAssertTrue(model.active)
        XCTAssertEqual(try request(), "A")
        writable = true

        let backupGroup = RelayNodeGroup(id: UUID(), name: "备用测试组", nodeIDs: [b])
        XCTAssertTrue(model.saveGroup(backupGroup))
        try fm.removeItem(at: root.appendingPathComponent("B.down"))
        let delayed = root.appendingPathComponent("A.slow")
        try Data().write(to: delayed)
        let manual = Task { await model.probeAllQueueNodes() }
        for _ in 0..<40 where !model.probingAll { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(model.probingAll)
        model.selectGroup(backupGroup.id)
        await manual.value
        try fm.removeItem(at: delayed)
        try await awaitRoute(b, maximum: 30)
        XCTAssertNil(model.nodeLatencies[a])
        XCTAssertEqual(try request(), "B")
        elapsed("切换节点组，新连接经 B")
        let mainGroup = try XCTUnwrap(model.library.groups.first { $0.id != backupGroup.id })
        model.returnToPreferred = false
        model.selectGroup(mainGroup.id)
        for _ in 0..<12 { try await Task.sleep(for: .milliseconds(250)) }
        XCTAssertEqual(model.selectedNode, b)
        XCTAssertEqual(try request(), "B")
        model.returnToPreferred = true
        try await awaitRoute(a, maximum: 15)
        XCTAssertEqual(try request(), "A")
        // 首选冻结期满后会实际探测。关闭自动切回时，即使它恢复，本次仍使用后备。
        model.returnToPreferred = false
        try Data().write(to: aDown)
        try await awaitRoute(b, maximum: 15)
        XCTAssertNotNil(model.frozenUntil[a])
        try fm.removeItem(at: aDown)
        for _ in 0..<60 where model.frozenUntil[a] != nil {
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTAssertNil(model.frozenUntil[a])
        XCTAssertGreaterThanOrEqual(model.nodeLatencies[a]?.milliseconds ?? -1, 0)
        XCTAssertEqual(model.selectedNode, b)
        XCTAssertEqual(try request(), "B")
        model.returnToPreferred = true
        try await awaitRoute(a, maximum: 15)
        model.stop()
        XCTAssertTrue(model.trafficHistory.isEmpty)
        XCTAssertTrue(model.connections.isEmpty)
        model.probeURL = "https://" + target + "/health"
        model.start()
        model.probeURL = "http://" + target + "/health"
        try await awaitRoute(a, maximum: 20)
        XCTAssertEqual(try request(), "A")

        let separateSource = try RelayImport.parse(JSONSerialization.data(withJSONObject: [
            "ipv6": false, "unified-delay": false, "proxies": [rows[1]]
        ]), source: UUID(), address: nil, name: "独立测速选项")
        await model.accept(separateSource)
        let alternate = RelayNodeGroup(id: UUID(), name: "另一订阅", nodeIDs: [separateSource.nodes[0].id])
        XCTAssertTrue(model.saveGroup(alternate))
        model.selectGroup(alternate.id)
        try await awaitRoute(separateSource.nodes[0].id, maximum: 25)
        XCTAssertEqual(try request(), "B")
        model.selectGroup(mainGroup.id)
        try await awaitRoute(a, maximum: 25)
        XCTAssertEqual(try request(), "A")
    }

    private static func terminate(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        for _ in 0..<40 where process.isRunning { Thread.sleep(forTimeInterval: 0.025) }
        if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
    }

    // The two fake upstreams accept CONNECT only to the fixture origin. Each
    // returns its own identity so the response itself proves which path was used.
    private static let fixtureProgram = #"""
    import json, os, pathlib, signal, socketserver, ssl, subprocess, sys, threading, time
    folder = pathlib.Path(sys.argv[1])
    tls = None
    if '--tls' in sys.argv:
        cert, key = folder / 'fixture.pem', folder / 'fixture-key.pem'
        host = 'cached-web.fixture.test'
        subprocess.run(['/usr/bin/openssl', 'req', '-x509', '-newkey', 'rsa:2048',
                        '-nodes', '-keyout', key, '-out', cert, '-days', '1', '-subj', '/CN=' + host,
                        '-addext', 'subjectAltName=DNS:' + host], check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.load_cert_chain(cert, key)
    class Server(socketserver.ThreadingTCPServer):
        allow_reuse_address = True
        daemon_threads = True
    class Handler(socketserver.StreamRequestHandler):
        def handle(self):
            self.connection.settimeout(8)
            marker = self.server.marker
            if (folder / (marker + '.slow')).exists(): time.sleep(0.35)
            if (folder / (marker + '.down')).exists():
                return
            def header(reader):
                line = reader.readline(2048).decode('ascii', 'replace').strip()
                if not line: return ''
                for _ in range(30):
                    if reader.readline(2048) in (b'\r\n', b'\n', b''): return line
                return ''
            request = header(self.rfile)
            if request.startswith('CONNECT '):
                target = request.split(' ')[1]
                if target == 'cached-web.fixture.test:443' and tls is not None:
                    self.wfile.write(b'HTTP/1.1 200 Connection established\r\n\r\n')
                    with tls.wrap_socket(self.connection, server_side=True) as channel, channel.makefile('rb') as reader:
                        if '/identity ' in header(reader):
                            channel.sendall(b'HTTP/1.1 200 OK\r\nContent-Length: 1\r\nConnection: close\r\n\r\n' + marker.encode('ascii'))
                    return
                if target not in ('127.0.0.1:' + str(origin.server_address[1]), 'localhost:' + str(origin.server_address[1]),
                                  'cached-web.fixture.test:80', '203.0.113.7:80'):
                    return
                self.wfile.write(b'HTTP/1.1 200 Connection established\r\n\r\n')
                request = header(self.rfile)
            while request:
                if '/health ' in request:
                    time.sleep(.025)
                    self.wfile.write(b'HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n')
                    return
                if '/identity ' not in request:
                    return
                body = marker.encode('ascii')
                self.wfile.write(b'HTTP/1.1 200 OK\r\nContent-Length: ' + str(len(body)).encode('ascii') + b'\r\nConnection: keep-alive\r\n\r\n' + body)
                request = header(self.rfile)
    servers = {}
    for name in ['origin','A','B']:
        server = Server(('127.0.0.1', 0), Handler)
        server.marker = name
        servers[name] = server
    origin = servers['origin']
    for server in servers.values():
        threading.Thread(target=server.serve_forever, daemon=True).start()
    tmp = folder / 'ports.tmp'
    tmp.write_text(json.dumps({name:s.server_address[1] for name,s in servers.items()}))
    os.replace(tmp, folder / 'ports.json')
    signal.pause()
    """#
}

private final class FixtureTunnel {
    private var fd: Int32 = -1
    private var pending = Data()
    private let target: String
    init(proxyPort: Int, target: String) throws {
        self.target = target
        fd = socket(AF_INET, SOCK_STREAM, 0)
        do {
            guard fd >= 0 else { throw failure("无法建立本地测试套接字") }
            var timeout = timeval(tv_sec: 2, tv_usec: 0)
            var yes: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = UInt16(proxyPort).bigEndian
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            let status = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard status == 0 else { throw failure("本地代理端口没有响应") }
            try write("CONNECT \(target) HTTP/1.1\r\nHost: \(target)\r\n\r\n")
            guard try headers().contains(" 200 ") else { throw failure("代理拒绝新连接") }
        } catch {
            if fd >= 0 { close(fd); fd = -1 }
            throw error
        }
    }
    deinit { if fd >= 0 { close(fd) } }
    func identity(host: String? = nil) throws -> String {
        try write("GET /identity HTTP/1.1\r\nHost: \(host ?? target)\r\nConnection: keep-alive\r\n\r\n")
        let head = try headers()
        let line = head.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
        guard head.contains(" 200 "), let length = line.flatMap({ Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) }), (1...16).contains(length)
        else { throw failure("测试节点未返回身份") }
        while pending.count < length { try receive() }
        let body = String(decoding: pending.prefix(length), as: UTF8.self)
        pending.removeFirst(length)
        return body
    }
    private func write(_ string: String) throws {
        try Data(string.utf8).withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let size = Darwin.send(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
                guard size > 0 else { throw failure("本地测试连接已断开") }
                offset += size
            }
        }
    }
    private func receive() throws {
        var buffer = [UInt8](repeating: 0, count: 2048)
        let size = Darwin.recv(fd, &buffer, buffer.count, 0)
        guard size > 0, pending.count < 8192 else { throw failure("没有收到完整测试响应") }
        pending.append(contentsOf: buffer.prefix(size))
    }
    private func headers() throws -> String {
        let end = Data("\r\n\r\n".utf8)
        while pending.range(of: end) == nil { try receive() }
        let split = pending.range(of: end)!
        let header = String(decoding: pending[..<split.lowerBound], as: UTF8.self)
        pending.removeSubrange(..<split.upperBound)
        return header
    }
    private func failure(_ message: String) -> Error { NSError(domain: "ShoubianProxyFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
}
