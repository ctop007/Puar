import SwiftUI
import XCTest
@testable import Shoubian

final class ProxyInteractionTests: XCTestCase {
    private func source(_ ids: [String], id: UUID = UUID()) -> RelaySource {
        let nodes = ids.map { RelayNode(id: $0, name: "节点 \($0)", kind: "http", region: "东区", config: Data()) }
        return RelaySource(id: id, name: "本机示例", nodes: nodes, rules: [], updated: .now)
    }

    @MainActor
    private func controller(configuration: URLSessionConfiguration? = nil, save: @escaping (RelayLibrary) throws -> Void = { _ in }) throws -> ProxyController {
        let suite = "proxy-interactions-" + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try RelayFiles.privateDirectory(directory)
        addTeardownBlock {
            prefs.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let model = ProxyController(defaults: prefs, sessionsRoot: directory, watchExecutable: nil,
                                    subscriptionConfiguration: configuration, systemSettings: .init(pending: { false }),
                                    readLibrary: { RelayLibrary() }, saveLibrary: save)
        model.corePath = ""
        model.load()
        return model
    }

    func testSearchCombinesVisibleFieldsAndIgnoresConfig() throws {
        let node = RelayNode(id: "privateID", name: "海岸 01", kind: "socks5", region: "东区", config: Data("secret".utf8))
        XCTAssertTrue(RelaySearch("  东区  01  SoCks\n").matches(node))
        XCTAssertTrue(RelaySearch("  ").matches(node))
        XCTAssertTrue(RelaySearch("专线 东区").matches(node, source: "工作室专线"))
        XCTAssertFalse(RelaySearch("东区 02").matches(node))
        XCTAssertFalse(RelaySearch("secret").matches(node))
        XCTAssertFalse(RelaySearch("privateID").matches(node))
        let rule = try RelayRule(kind: .suffix, value: "service.invalid", action: .direct)
        XCTAssertTrue(RelaySearch("后缀 直连 SERVICE").matches(rule))
        XCTAssertFalse(RelaySearch("拦截").matches(rule))
        let item = try XCTUnwrap(RelayRequestRecord(["id": "test", "metadata": ["host": "service.invalid"],
                                                    "rule": "Match", "chains": ["DIRECT"]]))
        XCTAssertTrue(RelaySearch("Service 直连 进行中").matches(item))
        XCTAssertFalse(RelaySearch("已结束").matches(item))
    }

    func testFilteredMovesAndRemovalLeaveHiddenNodesAlone() {
        let order = RelayQueueOrder(queue: ["A", "x", "B", "y", "C", "z"], visible: ["A", "B", "C"])
        let moved = RelayPriorityMove.up.apply(to: order.visible, selected: ["B", "C"])
        XCTAssertEqual(order.replacingVisible(with: moved), ["B", "x", "C", "y", "A", "z"])
        let sorted = ProxyController.sortByLatency(order.visible, latencies: ["C": .measured(10), "B": .measured(90)])
        XCTAssertEqual(order.replacingVisible(with: sorted), ["C", "x", "B", "y", "A", "z"])
        XCTAssertEqual(order.replacingVisible(with: ["A", "C"]), ["A", "x", "y", "C", "z"])
        XCTAssertEqual(order.replacingVisible(with: []), ["x", "y", "z"])
        XCTAssertEqual(order.replacingVisible(with: ["B", "B"]), order.queue)
        XCTAssertEqual(order.replacingVisible(with: ["z"]), order.queue)
        let stale = RelayQueueOrder(queue: ["B", "A"], visible: ["A", "B"])
        XCTAssertEqual(stale.replacingVisible(with: ["B"]), stale.queue)
    }

    func testPickerKeepsSelectionAcrossQueriesAndAddsInSourceOrder() {
        var selection = RelayNodeSelection()
        selection.toggle("c")
        selection.toggleAll(["b", "a"])
        XCTAssertEqual(selection.ordered(in: source(["a", "b", "c"]).nodes), ["a", "b", "c"])
        selection.toggleAll(["a", "b"])
        XCTAssertEqual(selection.selected, ["c"])
        selection.toggle("a")
        XCTAssertEqual(selection.ordered(in: source(["b", "c"]).nodes), ["c"])
        selection.toggle("c")
        XCTAssertEqual(selection.selected, ["a"])
    }

    @MainActor func testGroupChangesAndNodeSelectionDoNotCommitOrLoseDraft() async throws {
        var writes = [RelayLibrary]()
        var fail = false
        let model = try controller { library in
            if fail { throw RelayError("模拟写入失败") }
            writes.append(library)
        }
        let initial = source(["a", "b", "c"])
        await model.accept(initial)
        let originalID = model.library.selectedGroupID
        model.organizingQueue = true
        model.draftQueue = ["c", "b", "a"]
        model.selectNode("b")
        XCTAssertEqual(writes.last?.queue, ["a", "b", "c"])
        XCTAssertEqual(writes.last?.preferredNodeID, "b")
        XCTAssertEqual(model.draftQueue, ["c", "b", "a"])
        let other = RelayNodeGroup(id: UUID(), name: "备用组", nodeIDs: ["a", "b"])
        XCTAssertTrue(model.saveGroup(other, activate: true))
        XCTAssertFalse(model.organizingQueue)
        XCTAssertNil(model.draftQueue)
        model.draftQueue = ["b", "a"]
        model.selectGroup(originalID)
        XCTAssertEqual(model.draftQueue, ["c", "b", "a"])
        XCTAssertTrue(model.organizingQueue)
        fail = true
        XCTAssertFalse(model.saveQueueDraft())
        XCTAssertTrue(model.organizingQueue)
        XCTAssertEqual(model.draftQueue, ["c", "b", "a"])
        XCTAssertEqual(model.library.queue, ["a", "b", "c"])
        fail = false
        XCTAssertTrue(model.saveQueueDraft())
        XCTAssertFalse(model.organizingQueue)
        XCTAssertNil(model.draftQueue)
        XCTAssertEqual(writes.last?.queue, ["c", "b", "a"])
        model.selectGroup(other.id)
        XCTAssertEqual(model.draftQueue, ["b", "a"])
        model.deleteGroup(other.id)
        XCTAssertNil(model.queueDraft(for: other))
    }

    @MainActor func testSubscriptionRefreshReconcilesInactiveDraftAndExplicitlyRemovedMembers() async throws {
        let model = try controller()
        let original = source(["a", "b", "c", "d"])
        await model.accept(original)
        let first = model.library.selectedGroupID
        model.draftQueue = ["c", "a", "b"]
        let other = RelayNodeGroup(id: UUID(), name: "备用组", nodeIDs: ["b", "d"], preferredNodeID: "c")
        XCTAssertTrue(model.saveGroup(other, activate: true))
        XCTAssertNil(model.library.selectedGroup?.preferredNodeID)
        await model.accept(source(["a", "c", "d", "e"], id: original.id))
        XCTAssertEqual(Set(model.nodesByID.keys), ["a", "c", "d", "e"])
        model.selectGroup(first)
        XCTAssertEqual(model.draftQueue, ["c", "a", "e"])
        XCTAssertEqual(model.library.queue, ["a", "c", "d", "e"])
        model.draftQueue = []
        XCTAssertTrue(model.saveQueueDraft())
        XCTAssertTrue(model.library.queue.isEmpty)
        XCTAssertNil(model.draftQueue)
    }

    @MainActor func testChangeOneRuleInPlaceAndIgnoreActionsFromStaleRows() async throws {
        var writes = [RelayLibrary]()
        let model = try controller { writes.append($0) }
        let domain = try RelayRule(kind: .suffix, value: "example.invalid", action: .direct)
        let address = try RelayRule(kind: .ipv4, value: "127.0.0.1", action: .proxy, noResolve: false)
        await model.updateRules([domain, address])
        await model.updateRules([address], appended: true)
        await model.editRule(address.id, edit: .changeAction(.reject))
        XCTAssertEqual(model.library.rules.map(\.id), [domain.id, address.id])
        XCTAssertEqual(model.library.rules.last?.wire, "IP-CIDR,127.0.0.1/32,REJECT")
        XCTAssertEqual(model.library.appendedRules, [address])
        await model.editRule(address.id, edit: .move(-1))
        XCTAssertEqual(model.library.rules.map(\.id), [address.id, domain.id])
        await model.editRule(address.id, edit: .remove)
        let count = writes.count
        await model.editRule(address.id, edit: .remove)
        await model.editRule(domain.id, edit: .move(-1))
        XCTAssertEqual(writes.count, count)
        XCTAssertEqual(model.library.rules, [domain])
    }

    func testEffectiveSearchKeepsOriginalPositionsAndSupportsLocalizedTerms() {
        let lines = ["DOMAIN,example.invalid,DIRECT", "IP-CIDR,127.0.0.1/32,REJECT,no-resolve",
                     #"DOMAIN-REGEX,^a{1,3}b$,SHOUBIAN"#, "MATCH,DIRECT"]
        let rows = lines.enumerated().map { RelayEffectiveRule(index: $0.offset, wire: $0.element) }
        XCTAssertEqual(rows.filter { RelaySearch("网段 拦截").matches($0.searchable) }.map(\.id), [2])
        XCTAssertEqual(rows.filter { RelaySearch("正则 代理").matches($0.searchable) }.map(\.wire), [lines[2]])
        XCTAssertEqual(rows.filter { RelaySearch("直连").matches($0.searchable) }.map(\.id), [1, 4])
    }

    func testSubscriptionPreviewComparesContentWithoutExposingCredentials() {
        let original = source(["a", "b", "c"])
        var update = source(["c", "b", "d"])
        update.nodes[1] = RelayNode(id: "b", name: "节点 b", kind: "http", config: Data("新参数".utf8))
        let changes = RelaySubscriptionChanges(previous: original.nodes, next: update.nodes)
        XCTAssertEqual(changes.added, ["d"])
        XCTAssertEqual(changes.changed, ["b"])
        XCTAssertEqual(changes.removed.map(\.id), ["a"])
        XCTAssertEqual(changes.removedIDs, ["a"])
        XCTAssertTrue(RelaySubscriptionChanges(previous: original.nodes, next: original.nodes.reversed()).isEmpty)
    }

    func testIssueFilterIncludesSubscriptionAndControlFailures() {
        let logs = ["12:00  已连接", "12:01  订阅服务返回 HTTP 403", "12:02  订阅已更新", "12:03  控制器未响应"]
        XCTAssertEqual(RelayLogFilter.filter(logs, search: RelaySearch(""), issuesOnly: true), [logs[1], logs[3]])
        XCTAssertEqual(RelayLogFilter.filter(logs, search: RelaySearch("订阅 http"), issuesOnly: true), [logs[1]])
        XCTAssertEqual(RelayLogFilter.filter(logs, search: RelaySearch("订阅"), issuesOnly: false), [logs[1], logs[2]])
    }

    @MainActor func testCancelSubscriptionAndRetryUsesOnlyTheNewPreview() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ProxyPreviewFixture.self]
        let model = try controller(configuration: configuration) { _ in XCTFail("预览不能写入订阅库") }
        defer { model.shutdown() }
        let started = expectation(forNotification: ProxyPreviewFixture.began, object: nil)
        let stopped = expectation(forNotification: ProxyPreviewFixture.ended, object: nil)
        model.address = "https://local.invalid/hold?token=sample"
        model.fetch()
        await fulfillment(of: [started], timeout: 3)
        XCTAssertTrue(model.syncing)
        model.cancelSubscription()
        XCTAssertFalse(model.syncing)
        await fulfillment(of: [stopped], timeout: 3)
        XCTAssertTrue(model.logs.isEmpty)
        model.address = "https://local.invalid/retry"
        model.fetch()
        for _ in 0..<100 where model.syncing { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(model.preview?.nodes.map(\.name), ["新预览"])
        XCTAssertTrue(model.library.sources.isEmpty)
    }

    @MainActor func testReadFailureKeepsSubscriptionAndHidesAddressInStatusAndLogs() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ProxyPreviewFixture.self]
        var writes = 0
        let model = try controller(configuration: configuration) { _ in writes += 1 }
        defer { model.shutdown() }
        let current = source(["a", "b"])
        await model.accept(current)
        model.address = "https://local.invalid/error?token=private-example"
        model.fetch()
        for _ in 0..<100 where model.syncing { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(model.syncing)
        XCTAssertTrue(model.status.contains("同步失败"))
        XCTAssertFalse(model.status.contains("private-example"))
        XCTAssertFalse(model.logs.joined().contains("private-example"))
        XCTAssertNil(model.preview)
        XCTAssertEqual(model.library.sources.map(\.id), [current.id])
        XCTAssertEqual(writes, 1)
    }

    @MainActor func testOversizedFileFailsWithoutWritingAndRetainsDraft() async throws {
        var writes = 0
        let model = try controller { _ in writes += 1 }
        defer { model.shutdown() }
        let current = source(["a", "b"])
        await model.accept(current)
        model.draftQueue = ["b", "a"]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(repeating: 0, count: RelayImport.limit + 1).write(to: file, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: file) }
        model.fetch(file: file, source: current, previewChanges: true)
        for _ in 0..<100 where model.syncing { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(model.syncing)
        XCTAssertTrue(model.status.contains("超过 2 MiB"))
        XCTAssertNil(model.preview)
        XCTAssertEqual(model.draftQueue, ["b", "a"])
        XCTAssertEqual(model.library.queue, ["a", "b"])
        XCTAssertEqual(writes, 1)
    }

    @MainActor func testCompactPagesAndDraftOnReopen() async throws {
        _ = NSApplication.shared
        let model = try controller()
        let original = source((1...12).map(String.init))
        await model.accept(original)
        await model.accept(source(["东岸", "南山"]))
        let draft = Array(model.library.queue.reversed())
        model.draftQueue = draft
        model.page = "节点队列"
        model.status = "未连接"
        try await render(model, name: "edit")
        model.closeWindow()
        model.page = "连接"
        model.page = "节点队列"
        try await render(model, name: "reopen", dark: true)
        XCTAssertEqual(model.draftQueue, draft)
        XCTAssertEqual(model.library.queue, original.nodes.map(\.id))
        model.draftQueue = nil
        try await render(model, name: "queue")
        let originalGroup = try XCTUnwrap(model.library.selectedGroup)
        try await render(RelayGroupEditor(model: model, draft: originalGroup), name: "group", size: NSSize(width: 720, height: 540))
        let group = RelayNodeGroup(id: UUID(), name: String(repeating: "临时分组", count: 8), nodeIDs: [],
                                   matchPattern: "节点|海岸|东区|西区|北区|南区|东岸|南山")
        XCTAssertTrue(model.saveGroup(group, activate: true))
        try await render(model, name: "long-group", dark: true)
        model.selectGroup(originalGroup.id)
        model.page = "订阅"
        try await render(model, name: "sources")
        model.preview = source(["1", "2", "3", "新节点"], id: original.id)
        try await render(model, name: "preview", dark: true)
        model.cancelPreview()
        model.page = "规则"
        await model.updateRules([try RelayRule(kind: .suffix, value: "studio.invalid", action: .direct)])
        try await render(model, name: "rules")
        try await render(RelayRulesPage(model: model, section: .effective), name: "effective", dark: true)
        model.page = "日志"
        model.logs = ["12:00  校验节点配置", "12:01  已连接", "12:03  控制器未响应"]
        try await render(model, name: "logs", dark: true)
    }

    @MainActor private func render(_ model: ProxyController, name: String, dark: Bool = false) async throws {
        try await render(RelayView(model: model, embedded: true), name: name, dark: dark)
    }

    /// 使用测试进程内未显示的窗口，只读取合成视图本身的像素。
    @MainActor private func render<Content: View>(_ content: Content, name: String, dark: Bool = false,
                                                  size: NSSize = NSSize(width: 510, height: 390)) async throws {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: content
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.locale, Locale(identifier: "zh_CN")))
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        window.setContentSize(size)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(30))
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(host.bounds.size, size, name)
        if let path = ProcessInfo.processInfo.environment["PUAR_PROXY_AUDIT_DIR"] {
            let file = URL(fileURLWithPath: path).appendingPathComponent(name + ".png")
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: file, options: .atomic)
        }
    }
}

private final class ProxyPreviewFixture: URLProtocol {
    static let began = Notification.Name("ProxyPreviewFixture.began")
    static let ended = Notification.Name("ProxyPreviewFixture.ended")
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if let url = request.url, url.path == "/error" {
            let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut,
                                userInfo: [NSLocalizedDescriptionKey: url.absoluteString])
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        guard let url = request.url, url.path == "/retry" else {
            NotificationCenter.default.post(name: Self.began, object: nil)
            return
        }
        let json = #"{"proxies":[{"name":"新预览","type":"http","server":"127.0.0.1","port":18001}]}"#
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        if request.url?.path == "/hold" { NotificationCenter.default.post(name: Self.ended, object: nil) }
    }
}
