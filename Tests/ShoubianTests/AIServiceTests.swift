import XCTest
@testable import Shoubian

final class AIServiceTests: XCTestCase {
    private func provider(_ name: String, _ format: AIProtocol = .chat) -> AIProvider {
        AIProvider(name: name, format: format, baseURL: "https://example.invalid/v1", model: "fixture")
    }

    func testAllProtocolsSendTheirOwnPayloadAndReadTextOnly() async throws {
        for format in AIProtocol.allCases {
            let profile = provider("Test", format)
            let service = AIServiceClient(endpoint: try profile.endpoint, format: format, key: "fixture") { request in
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
                if format == .gemini {
                    XCTAssertEqual(request.url?.path, "/v1/models/fixture:generateContent")
                } else {
                    XCTAssertEqual(request.url?.path, "/v1/" + format.resource)
                    XCTAssertEqual(body["model"] as? String, "fixture")
                }
                let response: [String: Any]
                switch format {
                case .chat:
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
                    XCTAssertEqual((body["messages"] as? [[String: String]])?.last?["content"], "source")
                    response = ["choices": [["message": ["content": "OK"]]]]
                case .responses:
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
                    XCTAssertEqual(body["instructions"] as? String, "system")
                    XCTAssertEqual(body["input"] as? String, "source")
                    XCTAssertEqual(body["store"] as? Bool, false)
                    response = ["status": "completed", "output": [["type": "reasoning", "text": "private"],
                        ["type": "message", "content": [["type": "output_text", "text": "OK"]]]]]
                case .anthropic:
                    XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                    XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "fixture")
                    XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
                    XCTAssertEqual((body["messages"] as? [[String: String]])?.first?["role"], "user")
                    XCTAssertEqual(body["system"] as? String, "system")
                    response = ["content": [["type": "thinking", "thinking": "private"], ["type": "text", "text": "OK"]]]
                case .gemini:
                    XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                    XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "fixture")
                    let parts = ((body["contents"] as? [[String: Any]])?.first?["parts"] as? [[String: String]])
                    XCTAssertEqual(parts?.first?["text"], "source")
                    response = ["candidates": [["content": ["parts": [["text": "OK"]]]]]]
                }
                return try Self.response(request, response)
            }
            let output = try await service.complete(system: "system", input: "source")
            XCTAssertEqual(output, "OK")
        }
    }

    func testLocalKeylessFullEndpointAndCredentialBoundaries() async throws {
        let endpoint = try AIEndpoint(baseURL: "http://127.0.0.1:1234/v1/chat/completions/", model: "local")
        var local = provider("Local")
        local.requiresKey = false
        XCTAssertEqual(try local.key(for: endpoint, lookup: { _,_ in XCTFail(); return nil }), "")
        let service = AIServiceClient(endpoint: endpoint, format: .chat, key: "") { request in
            XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:1234/v1/chat/completions")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return try Self.response(request, ["choices": [["message": ["content": "ok"]]]])
        }
        _ = try await service.complete(system: "", input: "hello")
        XCTAssertThrowsError(try AIEndpoint(baseURL: "http://127.0.0.1.example.invalid", model: "local"))
        let legacy = AIProvider.legacy()
        XCTAssertEqual(try legacy.key(for: legacy.endpoint, lookup: { _,_ in nil }, legacyLookup: { _ in "old" }), "old")
        let other = try AIEndpoint(baseURL: "https://different.example.invalid/v1", model: "model")
        XCTAssertThrowsError(try legacy.key(for: other, lookup: { addr,id in
            XCTAssertEqual(addr.base, other.base)
            XCTAssertEqual(id, AIProvider.legacyID)
            return nil
        }, legacyLookup: { _ in XCTFail("Changed endpoint reached legacy credentials"); return "old" }))
    }

    @MainActor func testConfigurationReadsOldEndpointAndRoundTripsQueueAndSelection() throws {
        let domain = "test.ai." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set("https://old.example.invalid/custom", forKey: "translation.baseURL")
        defaults.set("old-model", forKey: "translation.model")
        let store = AIServiceStore(defaults: defaults)
        let old = try XCTUnwrap(store.configuration.translationQueue.first)
        XCTAssertEqual(old.baseURL, "https://old.example.invalid/custom")
        XCTAssertEqual(old.model, "old-model")
        let second = provider("Second", .anthropic)
        store.save(second)
        store.configuration.translationServices.insert(second.id)
        store.move(second, by: -1)
        store.configuration.translationRouting = .compare
        let loaded = AIServiceStore(defaults: defaults).configuration
        XCTAssertEqual(loaded.translationQueue.map(\.id), [second.id, old.id])
        XCTAssertEqual(loaded.translationRouting, .compare)
        XCTAssertEqual(CaptureLanguage.targets.count, 100)
        XCTAssertEqual(Set(CaptureLanguage.targets.map(\.rawValue)).count, 100)
    }

    func testRouterFallbackAndCancellation() async throws {
        let nodes = [provider("A"), provider("B", .responses), provider("C", .anthropic)]
        var attempts = [String]()
        let reply = try await AIServiceRouter.firstAvailable(in: nodes) { node in
            attempts.append(node.name)
            if node.id == nodes[0].id { throw AIServiceError.http(503) }
            return "ok"
        }
        XCTAssertEqual(reply.provider.id, nodes[1].id)
        XCTAssertEqual(attempts, ["A", "B"])
        attempts.removeAll()
        do {
            _ = try await AIServiceRouter.firstAvailable(in: nodes) { node -> String in
                attempts.append(node.name)
                throw CancellationError()
            }
            XCTFail("The cancelled operation completed")
        } catch is CancellationError { XCTAssertEqual(attempts, ["A"]) }
    }

    @MainActor func testComparisonKeepsOrderAndPartialFailures() async throws {
        let nodes = [provider("1"), provider("2"), provider("3")]
        let config = AIConfiguration(providers: nodes, translationServices: Set(nodes.map(\.id)), translationRouting: .compare)
        let model = TranslationModel(configuration: { config }, makeService: { provider in
            AIServiceClient(endpoint: try provider.endpoint, format: .chat, key: "") { request in
                if provider.id == nodes[0].id { throw AIServiceError.http(503) }
                if provider.id == nodes[1].id { try await Task.sleep(for: .milliseconds(30)) }
                let text = #"{"segments":[{"id":0,"text":"\#(provider.name)"}]}"#
                return try Self.response(request, ["choices": [["message": ["content": text]]]])
            }
        })
        let rect = CGRect(x: 0, y: 0.25, width: 1, height: 0.1)
        model.run([OCRBlock(text: "hello", rect: rect)], source: .english, target: .chinese)
        let deadline = ContinuousClock.now + .seconds(3)
        while model.phase == .working && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.results.map(\.id), nodes.map(\.id))
        XCTAssertNotNil(model.results[0].error)
        XCTAssertEqual(model.results[1].text, "2")
        XCTAssertEqual(model.results[2].text, "3")
        XCTAssertEqual(model.output.first?.rect, rect)
        XCTAssertEqual(model.translatedText, "2")
    }

    @MainActor func testRealLoopbackHTTPFailsOverBetweenProtocols() async throws {
        let server = Process()
        let pipe = Pipe()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = ["-u", "-c", #"""
        from http.server import BaseHTTPRequestHandler, HTTPServer
        import json
        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *args): pass
            def do_POST(self):
                body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
                if self.path == '/v1/responses':
                    self.send_error(503)
                    return
                if (self.path != '/v1/messages' or not self.headers.get('anthropic-version')
                        or self.headers.get('authorization') or self.headers.get('x-api-key')):
                    self.send_error(400)
                    return
                segments = json.loads(body['messages'][0]['content'])
                for segment in segments['segments']:
                    segment['text'] = '本机回环'
                payload = json.dumps(dict(content=[dict(type='text', text=json.dumps(segments))])).encode()
                self.send_response(200)
                self.send_header('Content-Type','application/json')
                self.send_header('Content-Length',str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)
        server = HTTPServer(('127.0.0.1', 0), Handler)
        print(server.server_port, flush=True)
        server.serve_forever()
        """#]
        server.standardOutput = pipe
        try server.run()
        defer { if server.isRunning { server.terminate(); server.waitUntilExit() } }
        let port = try XCTUnwrap(Int(String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)))
        let queue = [AIProtocol.responses, .anthropic].map { format in
            AIProvider(name: format.rawValue, format: format, baseURL: "http://127.0.0.1:\(port)/v1",
                       model: "fixture", requiresKey: false)
        }
        let config = AIConfiguration(providers: queue, translationServices: Set(queue.map(\.id)))
        let model = TranslationModel(configuration: { config })
        model.run([OCRBlock(text: "Loopback", rect: .zero)], source: .english, target: .chinese)
        let deadline = ContinuousClock.now + .seconds(8)
        while model.phase == .working && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.translatedText, "本机回环")
        XCTAssertEqual(model.results.first?.id, queue.last?.id)
    }

    func testOfficialCatalogMatchingAndPrimarySelection() throws {
        let openai = try XCTUnwrap(AIProviderCatalog.preset(id: "openai")).makeProvider()
        XCTAssertEqual(openai.matchedPreset?.id, "openai")
        XCTAssertTrue(openai.usesOfficialEndpoint)
        var relayOpenAI = openai
        relayOpenAI.baseURL = "https://relay.example.invalid/v1"
        XCTAssertFalse(relayOpenAI.usesOfficialEndpoint)
        // 无 presetID 的历史 DeepSeek 配置仍能按地址自动识别为官方预设。
        let legacyDeepSeek = AIProvider(name: "DeepSeek", format: .chat, baseURL: "https://api.deepseek.com/v1", model: "deepseek-chat")
        XCTAssertEqual(legacyDeepSeek.matchedPreset?.id, "deepseek")
        XCTAssertTrue(legacyDeepSeek.usesOfficialEndpoint)
    }

    private static func response(_ request: URLRequest, _ body: [String: Any]) throws -> (Data, URLResponse) {
        (try JSONSerialization.data(withJSONObject: body),
         try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)))
    }
}
