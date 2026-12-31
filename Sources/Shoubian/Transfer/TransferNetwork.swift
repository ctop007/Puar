import Darwin
import Foundation
import Network

/// 本机活跃的局域网 IPv4 接口信息。
struct LocalNetworkInterface: Equatable {
    let name: String
    let address: String
    let broadcast: String?

    /// 获取本机物理局域网 IPv4 地址列表，优先返回 en0/en1，过滤虚拟隧道与回环网卡。
    static func currentLANInterfaces() -> [LocalNetworkInterface] {
        var rawPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&rawPointer) == 0, let first = rawPointer else { return [] }
        defer { freeifaddrs(rawPointer) }

        var results: [LocalNetworkInterface] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_RUNNING) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else { continue }

            let name = String(cString: current.pointee.ifa_name)
            // 过滤代理 TUN、点对点、热点桥接等非局域网接口。
            let ignoredPrefixes = ["lo", "utun", "awdl", "llw", "bridge", "anpi", "ap", "pdp_ip", "gif", "stf", "ipsec", "feth"]
            if ignoredPrefixes.contains(where: { name.hasPrefix($0) }) { continue }

            var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                              &hostBuffer, socklen_t(hostBuffer.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: hostBuffer)
            // 跳过链路本地 169.254.x.x 及虚拟保留地址 198.18.x.x（常见于代理 Fake-IP）。
            if ip.hasPrefix("169.254.") || ip.hasPrefix("198.18.") || ip.hasPrefix("198.19.") || ip.hasPrefix("127.") {
                continue
            }

            var broadcastAddress: String?
            if (flags & IFF_BROADCAST) != 0, let dst = current.pointee.ifa_dstaddr, dst.pointee.sa_family == UInt8(AF_INET) {
                var dstBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(dst, socklen_t(dst.pointee.sa_len),
                               &dstBuffer, socklen_t(dstBuffer.count),
                               nil, 0, NI_NUMERICHOST) == 0 {
                    broadcastAddress = String(cString: dstBuffer)
                }
            }

            if !results.contains(where: { $0.address == ip }) {
                results.append(LocalNetworkInterface(name: name, address: ip, broadcast: broadcastAddress))
            }
        }

        // 将 en0/en1（Wi-Fi 与有线网口）排在最前，提升扫码与广播首选成功率。
        return results.sorted { lhs, rhs in
            priority(of: lhs.name) < priority(of: rhs.name)
        }
    }

    private static func priority(of name: String) -> Int {
        if name == "en0" { return 0 }
        if name == "en1" { return 1 }
        if name.hasPrefix("en") { return 2 }
        return 10
    }
}

/// UDP 局域网广播载荷。
struct TransferAnnouncePayload: Codable, Equatable {
    let type: String
    let v: Int
    var syncVersion: Int = 2
    var capabilities: [String] = ["transfer", "notes_sync", "clipboard_sync", "snippets_sync"]
    let deviceId: String
    let deviceName: String
    let host: String
    let hosts: [String]
    let port: UInt16
    let requiresPasscode: Bool

    // 保持既有网页服务类型。只广播配对前可见的信息，不含密码、二维码或设备凭证。
    var bonjourService: NWListener.Service {
        func clipped(_ value: String, limit: Int) -> String {
            var result = ""
            for symbol in value {
                guard result.utf8.count + String(symbol).utf8.count <= limit else { break }
                result.append(symbol)
            }
            return result
        }
        let title = clipped("Puar 快传 · " + deviceName, limit: 63)
        let record = NWTXTRecord([
            "type": type, "v": String(v), "id": clipped(deviceId, limit: 96),
            "name": clipped(deviceName, limit: 240), "port": String(port),
            "hosts": hosts.prefix(8).joined(separator: ","), "locked": requiresPasscode ? "1" : "0"
        ])
        return NWListener.Service(name: title, type: TransferProtocol.bonjourServiceType, txtRecord: record)
    }
}

/// 局域网 UDP 广播与主动嗅探响应服务。
final class TransferDiscoveryService {
    private let queue = DispatchQueue(label: "com.tiwei.puar.transfer.discovery", qos: .utility)
    private let udpPort: UInt16
    private let loopbackOnly: Bool
    private var socketFD: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var beaconTimer: DispatchSourceTimer?
    private var currentPayload: TransferAnnouncePayload?
    private var cachedPayloadData: Data?
    private var broadcastTargets: [String] = []
    private var paused = false

    init(udpPort: UInt16 = TransferProtocol.discoveryUDPPort, loopbackOnly: Bool = false) {
        self.udpPort = udpPort
        self.loopbackOnly = loopbackOnly
    }

    deinit {
        // 最后一个引用也可能在发现队列本身释放，此时不能再对同一队列同步派发。
        stopLocked()
    }

    /// 启动 UDP 广播与嗅探监听。
    func start(payload: TransferAnnouncePayload, broadcastAddresses: [String]) {
        queue.async { [weak self] in
            self?.startLocked(payload: payload, broadcastAddresses: broadcastAddresses)
        }
    }

    /// 动态更新广播载荷（例如修改电脑名称、端口或密码状态后）。
    func update(payload: TransferAnnouncePayload, broadcastAddresses: [String]) {
        queue.async { [weak self] in
            guard let self else { return }
            self.currentPayload = payload
            self.cachedPayloadData = try? JSONEncoder().encode(payload)
            self.broadcastTargets = Self.normalizeBroadcasts(broadcastAddresses)
            if !self.paused {
                self.sendBeaconLocked()
            }
        }
    }

    /// 系统或显示器休眠时暂停周期性 UDP 广播，亮屏唤醒后恢复；主动探测响应不受影响。
    func setPaused(_ isPaused: Bool) {
        queue.async { [weak self] in
            guard let self, self.paused != isPaused else { return }
            self.paused = isPaused
            if !isPaused, self.socketFD >= 0 {
                self.sendBeaconLocked()
            }
        }
    }

    /// 停止广播并释放 UDP 端口。
    func stop() {
        queue.sync {
            stopLocked()
        }
    }

    private func startLocked(payload: TransferAnnouncePayload, broadcastAddresses: [String]) {
        stopLocked()
        currentPayload = payload
        cachedPayloadData = try? JSONEncoder().encode(payload)
        broadcastTargets = Self.normalizeBroadcasts(broadcastAddresses)

        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else {
            AppLog.warn("Transfer", "创建 UDP 发现套接字失败", metadata: ["errno": String(errno)])
            return
        }

        var yes: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
        var noSigPipe: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var bindAddr = sockaddr_in()
        bindAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        bindAddr.sin_family = sa_family_t(AF_INET)
        bindAddr.sin_port = udpPort.bigEndian
        bindAddr.sin_addr = in_addr(s_addr: loopbackOnly ? INADDR_LOOPBACK.bigEndian : INADDR_ANY)

        let bindResult = withUnsafePointer(to: &bindAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if bindResult != 0 {
            AppLog.warn("Transfer", "UDP 发现端口绑定失败，仍尝试仅发送广播", metadata: ["port": String(udpPort), "errno": String(errno)])
        }

        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
        socketFD = fd

        // 监听手机端发来的主动嗅探包，收到后立即单播回复。
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.handleReadableLocked()
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        source.resume()
        readSource = source

        // 周期性广播设备在线状态（每 5 秒一次），主动探测包仍保持即时单播响应。
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .seconds(5), leeway: .milliseconds(500))
        timer.setEventHandler { [weak self] in
            guard let self, !self.paused else { return }
            self.sendBeaconLocked()
        }
        timer.resume()
        beaconTimer = timer
    }

    private func stopLocked() {
        beaconTimer?.cancel()
        beaconTimer = nil
        if let source = readSource {
            readSource = nil
            socketFD = -1
            source.cancel()
        } else if socketFD >= 0 {
            Darwin.close(socketFD)
            socketFD = -1
        }
        currentPayload = nil
        cachedPayloadData = nil
    }

    private func handleReadableLocked() {
        guard socketFD >= 0 else { return }
        var buffer = [UInt8](repeating: 0, count: 2048)
        var sender = sockaddr_in()
        var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)

        while true {
            senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &sender) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.recvfrom(socketFD, &buffer, buffer.count, 0, sockPtr, &senderLen)
                }
            }
            guard count > 0 else { break }
            let packet = Data(buffer[0..<count])
            guard let json = try? JSONSerialization.jsonObject(with: packet) as? [String: Any],
                  let type = json["type"] as? String,
                  type == TransferProtocol.probeType else { continue }

            // 收到手机主动探测，立即单播回复最新设备信息。
            guard let responseData = encodedPayloadLocked() else { continue }
            sendDatagramLocked(responseData, to: sender)
        }
    }

    private func sendBeaconLocked() {
        guard socketFD >= 0, let data = encodedPayloadLocked() else { return }
        for target in broadcastTargets {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = udpPort.bigEndian
            guard inet_pton(AF_INET, target, &addr.sin_addr) == 1 else { continue }
            sendDatagramLocked(data, to: addr)
        }
    }

    private func sendDatagramLocked(_ data: Data, to address: sockaddr_in) {
        var mutableAddr = address
        data.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            withUnsafePointer(to: &mutableAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    _ = Darwin.sendto(socketFD, baseAddress, data.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    private func encodedPayloadLocked() -> Data? {
        if let cachedPayloadData { return cachedPayloadData }
        guard let payload = currentPayload else { return nil }
        let encoded = try? JSONEncoder().encode(payload)
        cachedPayloadData = encoded
        return encoded
    }

    private static func normalizeBroadcasts(_ input: [String]) -> [String] {
        var targets: [String] = []
        for item in input where !item.isEmpty && !targets.contains(item) {
            targets.append(item)
        }
        return targets
    }
}

/// 配对请求数据模型。
struct TransferPairRequest: Codable {
    let mode: String
    let qrCode: String?
    let passcode: String?
    let clientId: String
    let clientName: String
}

/// HTTP 服务运行时所需快照与业务委托。
struct TransferServerSnapshot {
    let deviceId: String
    let deviceName: String
    let requirePasscode: Bool
    let saveDirectory: URL
}

enum TransferUploadDecision {
    case available, saved(TransferRecord), inProgress, changed, revoked
}

protocol TransferServerDelegate: AnyObject {
    func serverSnapshot() -> TransferServerSnapshot
    func handlePairRequest(_ request: TransferPairRequest) -> Result<TransferTrustedDevice, TransferServerAuthError>
    func disconnect(token: String) -> Bool
    func validateToken(_ token: String) -> TransferTrustedDevice?
    func markDeviceActive(_ device: TransferTrustedDevice, allowPromotion: Bool)
    func renameDevice(token: String, name: String) -> TransferTrustedDevice?
    func uploadDecision(for device: TransferTrustedDevice, key: TransferUploadKey?, bytes: Int64,
                        start transfer: ActiveTransfer?, cancel: @escaping () -> Void) -> TransferUploadDecision
    func isReceiving(_ id: UUID) -> Bool
    func transferDidProgress(id: UUID, receivedBytes: Int64, bytesPerSecond: Double)
    func transferDidFinish(id: UUID, record: TransferRecord)
    func transferDidFail(id: UUID, reason: String)
    func outboxItems(for device: TransferTrustedDevice) -> [OutgoingTransferItem]
    func outboxDownloadTarget(id: UUID, for device: TransferTrustedDevice, attempt: UUID) -> OutgoingTransferItem?
    func outboxPreviewTarget(id: UUID, for device: TransferTrustedDevice) -> OutgoingTransferItem?
    func outboxArchiveTargets(ids: [UUID]?, for device: TransferTrustedDevice, attempt: UUID) -> [OutgoingTransferItem]
    func isSending(id: UUID, attempt: UUID) -> Bool
    func outgoingDidProgress(id: UUID, attempt: UUID, sentBytes: Int64)
    func outgoingBatchDidProgress(id: UUID, attempt: UUID, sentBytes: Int64)
    func outgoingBatchDidFinish(ids: [UUID], attempt: UUID)
    func outgoingInterrupted(id: UUID, attempt: UUID, fileError: String?)
    func outgoingBatchInterrupted(ids: [UUID], attempt: UUID, fileError: String?)
    func outgoingDidAck(id: UUID, by device: TransferTrustedDevice) -> Bool
    func didReceiveSharedText(_ text: String, from device: TransferTrustedDevice, completion: @escaping (Bool) -> Void)
}

enum TransferServerAuthError: Error {
    case invalidQRCode
    case invalidPasscode
    case passcodeRequired
    case badRequest(String)

    var statusCode: Int {
        switch self {
        case .badRequest: return 400
        case .invalidQRCode, .invalidPasscode, .passcodeRequired: return 401
        }
    }

    var message: String {
        switch self {
        case .invalidQRCode: return "二维码已失效，请重新扫描电脑端二维码"
        case .invalidPasscode: return "连接密码不正确"
        case .passcodeRequired: return "请输入电脑端显示的连接密码"
        case .badRequest(let detail): return detail
        }
    }
}

/// 基于 Apple 原生 Network.framework 的流式 HTTP/1.1 文件接收服务端。
final class TransferHTTPServer {
    private let queue = DispatchQueue(label: "com.tiwei.puar.transfer.http", qos: .userInitiated, attributes: .concurrent)
    private let stateQueue = DispatchQueue(label: "com.tiwei.puar.transfer.http.state")
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: HTTPConnectionSession] = [:]
    private let loopbackOnly: Bool
    weak var delegate: TransferServerDelegate?

    init(loopbackOnly: Bool = false) {
        self.loopbackOnly = loopbackOnly
    }

    /// 启动监听并按需发布 Bonjour 局域网网页服务；若指定端口被占用会自动回退为系统分配可用端口。
    func start(preferredPort: UInt16, completion: @escaping (Result<UInt16, Error>) -> Void) {
        stateQueue.async { [weak self] in
            self?.stopLocked()
            self?.startListenerLocked(port: preferredPort, allowFallback: true, completion: completion)
        }
    }

    /// 监听就绪后才知道实际端口。地址变化时仅刷新服务记录，不打断传输。
    func updateBonjour(_ payload: TransferAnnouncePayload?) {
        stateQueue.async { [weak self] in
            guard let self, !self.loopbackOnly, let listener = self.listener else { return }
            let next = payload?.bonjourService
            if listener.service != next { listener.service = next }
        }
    }

    /// 停止监听并优雅关闭所有活动连接。
    func stop() {
        stateQueue.sync {
            stopLocked()
        }
    }

    private func startListenerLocked(port: UInt16?, allowFallback: Bool, completion: @escaping (Result<UInt16, Error>) -> Void) {
        do {
            let parameters = NWParameters.tcp
            if loopbackOnly { parameters.requiredInterfaceType = .loopback }
            parameters.allowLocalEndpointReuse = true
            let nwListener: NWListener
            if let port, port > 0, let nwPort = NWEndpoint.Port(rawValue: port) {
                nwListener = try NWListener(using: parameters, on: nwPort)
            } else {
                nwListener = try NWListener(using: parameters)
            }
            var resolved = false
            nwListener.stateUpdateHandler = { [weak self, weak nwListener] state in
                guard let self, let nwListener, self.listener === nwListener else { return }
                switch state {
                case .ready:
                    guard !resolved else { return }
                    resolved = true
                    let actual = nwListener.port?.rawValue ?? 0
                    completion(.success(actual))
                case .failed(let error):
                    guard !resolved else { return }
                    resolved = true
                    nwListener.cancel()
                    if allowFallback, port != nil {
                        self.startListenerLocked(port: nil, allowFallback: false, completion: completion)
                    } else {
                        completion(.failure(error))
                    }
                case .cancelled:
                    if !resolved {
                        resolved = true
                    }
                default:
                    break
                }
            }

            nwListener.newConnectionHandler = { [weak self, weak nwListener] connection in
                guard let self, let nwListener, self.listener === nwListener else {
                    connection.cancel()
                    return
                }
                self.accept(connection)
            }

            listener = nwListener
            nwListener.start(queue: stateQueue)
        } catch {
            if allowFallback, port != nil {
                startListenerLocked(port: nil, allowFallback: false, completion: completion)
            } else {
                completion(.failure(error))
            }
        }
    }

    private func stopLocked() {
        listener?.cancel()
        listener = nil
        let active = Array(connections.values)
        connections.removeAll()
        for session in active {
            session.cancel()
        }
    }

    private func accept(_ connection: NWConnection) {
        // 不同连接并发工作，同一连接的文件读写、网络回调与清理严格串行。
        let streamQueue = DispatchQueue(label: "com.tiwei.puar.transfer.stream", target: queue)
        let session = HTTPConnectionSession(connection: connection, queue: streamQueue, delegate: delegate) { [weak self] id in
            self?.stateQueue.async { [weak self] in
                self?.connections.removeValue(forKey: id)
            }
        }
        connections[session.identifier] = session
        streamQueue.async { session.start() }
    }
}

/// 单个 HTTP 连接的流式状态机，大文件上传时直接逐块落盘，避免占用内存。
private final class HTTPConnectionSession {
    private static let maxHeaderBytes = 64 * 1024
    private static let maxJSONBodyBytes = 64 * 1024
    private static let maxSyncJSONBodyBytes = 8 * 1024 * 1024
    private static let readChunkSize = 256 * 1024

    private let connection: NWConnection
    private let queue: DispatchQueue
    private weak var delegate: TransferServerDelegate?
    private let onClose: (ObjectIdentifier) -> Void

    private var headerBuffer = Data()
    private var closed = false
    private var idleTimer: DispatchSourceTimer?

    // 流式上传状态字段。
    private var activeTransferId: UUID?
    private var uploadKey: TransferUploadKey?
    private var uploadTempURL: URL?
    private var uploadFileHandle: FileHandle?
    private var uploadFinalDirectory: URL?
    private var uploadRawFileName: String = ""
    private var uploadSenderName: String = ""
    private var uploadExpectedBytes: Int64 = 0
    private var uploadReceivedBytes: Int64 = 0
    private var uploadStartTime: Date = Date()
    private var uploadLastProgressReport: Date = .distantPast

    // 流式下载（电脑发往手机）状态字段。
    private let downloadAttempt = UUID()
    private var downloadItemId: UUID?
    private var downloadFileHandle: FileHandle?
    private var downloadSentBytes: Int64 = 0
    private var downloadTotalBytes: Int64 = 0
    private var downloadLastReport: Date = .distantPast

    // 流式归档打包下载状态字段。
    private var archivePlan: TransferZipArchivePlan?
    private var archiveEntryIndex = 0
    private var archiveEntryHandle: FileHandle?
    private var archiveEntrySentBytes: UInt64 = 0
    private var archiveTrackedItemIDs: [UUID] = []

    // 只读媒体预览流式读取状态字段。
    private var previewFileHandle: FileHandle?
    private var previewRemainingBytes: Int64 = 0

    // 跨端图床与剪贴板媒体流式上传状态字段。
    private var syncMediaTempURL: URL?
    private var syncMediaTargetURL: URL?
    private var syncMediaFileHandle: FileHandle?
    private var syncMediaExpectedBytes: Int64 = 0
    private var syncMediaReceivedBytes: Int64 = 0
    private var syncMediaExpectedSHA256: String?
    private var syncMediaIsNotesVault = false
    private var syncMediaFileName = ""

    var identifier: ObjectIdentifier { ObjectIdentifier(self) }

    init(connection: NWConnection, queue: DispatchQueue, delegate: TransferServerDelegate?, onClose: @escaping (ObjectIdentifier) -> Void) {
        self.connection = connection
        self.queue = queue
        self.delegate = delegate
        self.onClose = onClose
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.setEventHandler { [weak self] in self?.cleanupAndClose(errorReason: "连接超时，请重新发送") }
        idleTimer = timer
        resetIdleTimer()
        timer.resume()
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.cleanupAndClose(errorReason: "连接中断")
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveHeaderChunk()
    }

    private func resetIdleTimer() {
        // 限制没有任何进展的连接，不限制大文件总传输时长。
        idleTimer?.schedule(deadline: .now() + .seconds(60))
    }

    func cancel() {
        // 关闭监听时连接字典会先清空，清理完成前必须持有本会话。
        queue.async { self.cleanupAndClose(errorReason: "服务已停止") }
    }

    private func receiveHeaderChunk() {
        guard !closed else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.maxHeaderBytes) { [weak self] data, _, isComplete, error in
            guard let self, !self.closed else { return }
            if let error {
                AppLog.debug("Transfer", "读取请求头失败", metadata: ["error": error.localizedDescription])
                self.cleanupAndClose(errorReason: error.localizedDescription)
                return
            }
            if let data, !data.isEmpty {
                self.headerBuffer.append(data)
            }
            let separator = Data([13, 10, 13, 10])
            if let range = self.headerBuffer.range(of: separator) {
                let headerData = self.headerBuffer.subdata(in: 0..<range.lowerBound)
                let remainder = self.headerBuffer.subdata(in: range.upperBound..<self.headerBuffer.count)
                self.headerBuffer.removeAll(keepingCapacity: false)
                self.handleParsedHeader(headerData: headerData, initialBody: remainder)
                return
            }
            if self.headerBuffer.count > Self.maxHeaderBytes {
                self.sendJSON(status: 431, body: ["ok": false, "error": "请求头过大"])
                return
            }
            if isComplete {
                self.cleanupAndClose(errorReason: nil)
                return
            }
            self.receiveHeaderChunk()
        }
    }

    private func handleParsedHeader(headerData: Data, initialBody: Data) {
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            sendJSON(status: 400, body: ["ok": false, "error": "无法解析请求头"])
            return
        }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendJSON(status: 400, body: ["ok": false, "error": "缺少请求行"])
            return
        }
        let parts = requestLine.split(separator: " ", maxSplits: 2)
        guard parts.count >= 2 else {
            sendJSON(status: 400, body: ["ok": false, "error": "请求行格式无效"])
            return
        }
        let method = String(parts[0]).uppercased()
        let fullTarget = String(parts[1])
        let targetParts = fullTarget.split(separator: "?", maxSplits: 1)
        let path = targetParts.first.map(String.init) ?? fullTarget
        let queryString = targetParts.count > 1 ? String(targetParts[1]) : ""

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        switch (method, path) {
        case ("GET", "/"), ("GET", "/index.html"), ("GET", "/web"):
            sendStatic(status: 200, contentType: "text/html; charset=utf-8", body: Data(TransferWebApp.indexHTML.utf8))
        case ("GET", "/favicon.svg"), ("GET", "/favicon.ico"):
            sendStatic(status: 200, contentType: "image/svg+xml; charset=utf-8", body: Data(TransferWebApp.iconSVG.utf8))
        case ("GET", "/api/info"):
            handleInfo()
        case ("GET", "/api/ping"):
            handlePing(headers: headers)
        case ("POST", "/api/device/name"):
            let length = Int(headers["content-length"] ?? "") ?? initialBody.count
            guard (0...4096).contains(length) else {
                sendJSON(status: 413, body: ["ok": false, "error": "设备名称过长"])
                return
            }
            readFixedBody(initial: initialBody, expectedLength: length) { [weak self] bodyData in
                self?.handleDeviceName(headers: headers, bodyData: bodyData)
            }
        case ("POST", "/api/disconnect"):
            guard let token = bearerToken(from: headers), delegate?.disconnect(token: token) == true else {
                sendJSON(status: 401, body: ["ok": false, "error": "未授权设备"])
                return
            }
            sendJSON(status: 200, body: ["ok": true])
        case ("GET", "/api/outbox"):
            handleOutboxList(headers: headers)
        case ("GET", "/api/outbox/download"):
            handleOutboxDownload(headers: headers, queryString: queryString, pathItemID: nil)
        case ("GET", let p) where p.hasPrefix("/api/outbox/download/"):
            handleOutboxDownload(headers: headers, queryString: queryString, pathItemID: extractPathUUID(after: "/api/outbox/download/", in: p))
        case ("GET", "/api/outbox/archive"):
            handleOutboxArchive(headers: headers, queryString: queryString, requestedArchiveName: nil)
        case ("GET", let p) where p.hasPrefix("/api/outbox/archive/"):
            let rawSegment = String(p.dropFirst("/api/outbox/archive/".count))
            let decodedName = rawSegment.removingPercentEncoding ?? rawSegment
            handleOutboxArchive(headers: headers, queryString: queryString, requestedArchiveName: decodedName)
        case ("GET", let p) where p.hasPrefix("/api/outbox/thumb/"):
            handleOutboxThumb(headers: headers, queryString: queryString, pathItemID: extractPathUUID(after: "/api/outbox/thumb/", in: p))
        case ("GET", let p) where p.hasPrefix("/api/outbox/preview/"):
            handleOutboxPreview(headers: headers, queryString: queryString, pathItemID: extractPathUUID(after: "/api/outbox/preview/", in: p), headOnly: false)
        case ("HEAD", let p) where p.hasPrefix("/api/outbox/preview/"):
            handleOutboxPreview(headers: headers, queryString: queryString, pathItemID: extractPathUUID(after: "/api/outbox/preview/", in: p), headOnly: true)
        case ("POST", "/api/outbox/ack"):
            let length = Int(headers["content-length"] ?? "") ?? initialBody.count
            if length < 0 || length > Self.maxJSONBodyBytes {
                sendJSON(status: 413, body: ["ok": false, "error": "请求体过大"])
                return
            }
            readFixedBody(initial: initialBody, expectedLength: length) { [weak self] bodyData in
                self?.handleOutboxAck(headers: headers, bodyData: bodyData)
            }
        case ("POST", "/api/text"):
            let length = Int(headers["content-length"] ?? "") ?? initialBody.count
            if length < 0 || length > Self.maxJSONBodyBytes {
                sendJSON(status: 413, body: ["ok": false, "error": "文字内容过大"])
                return
            }
            readFixedBody(initial: initialBody, expectedLength: length) { [weak self] bodyData in
                self?.handleSharedText(headers: headers, bodyData: bodyData)
            }
        case ("POST", "/api/pair"):
            let length = Int(headers["content-length"] ?? "") ?? initialBody.count
            if length < 0 || length > Self.maxJSONBodyBytes {
                sendJSON(status: 413, body: ["ok": false, "error": "配对请求体过大"])
                return
            }
            readFixedBody(initial: initialBody, expectedLength: length) { [weak self] bodyData in
                self?.handlePair(bodyData: bodyData)
            }
        case ("GET", "/api/upload/receipt"):
            beginStreamingUpload(headers: headers, initialBody: Data(), receiptOnly: true)
        case ("POST", "/api/upload"):
            beginStreamingUpload(headers: headers, initialBody: initialBody)
        case ("POST", "/api/sync/notes"):
            let length = Int(headers["content-length"] ?? "") ?? initialBody.count
            if length < 0 || length > Self.maxSyncJSONBodyBytes {
                sendJSON(status: 413, body: ["ok": false, "error": "同步请求体过大"])
                return
            }
            readFixedBody(initial: initialBody, expectedLength: length, maxChunk: Self.readChunkSize) { [weak self] bodyData in
                self?.handleSyncNotes(headers: headers, bodyData: bodyData)
            }
        case ("PUT", let p) where p.hasPrefix("/api/sync/media/"):
            let rawName = String(p.dropFirst("/api/sync/media/".count))
            beginSyncMediaUpload(headers: headers, initialBody: initialBody, rawFileName: rawName, isNotesVault: true)
        case ("GET", let p) where p.hasPrefix("/api/sync/media/"):
            let rawName = String(p.dropFirst("/api/sync/media/".count))
            handleSyncMediaDownload(headers: headers, queryString: queryString, rawFileName: rawName, isNotesVault: true, headOnly: false)
        case ("HEAD", let p) where p.hasPrefix("/api/sync/media/"):
            let rawName = String(p.dropFirst("/api/sync/media/".count))
            handleSyncMediaDownload(headers: headers, queryString: queryString, rawFileName: rawName, isNotesVault: true, headOnly: true)
        case ("GET", "/api/sync/clipboard/state"):
            handleSyncClipboardState(headers: headers, queryString: queryString)
        case ("POST", "/api/sync/clipboard/push"):
            let length = Int(headers["content-length"] ?? "") ?? initialBody.count
            if length < 0 || length > Self.maxSyncJSONBodyBytes {
                sendJSON(status: 413, body: ["ok": false, "error": "剪贴板同步载荷过大"])
                return
            }
            readFixedBody(initial: initialBody, expectedLength: length, maxChunk: Self.readChunkSize) { [weak self] bodyData in
                self?.handleSyncClipboardPush(headers: headers, bodyData: bodyData)
            }
        case ("PUT", let p) where p.hasPrefix("/api/sync/clipboard/media/"):
            let rawName = String(p.dropFirst("/api/sync/clipboard/media/".count))
            beginSyncMediaUpload(headers: headers, initialBody: initialBody, rawFileName: rawName, isNotesVault: false)
        case ("GET", let p) where p.hasPrefix("/api/sync/clipboard/media/"):
            let rawName = String(p.dropFirst("/api/sync/clipboard/media/".count))
            handleSyncMediaDownload(headers: headers, queryString: queryString, rawFileName: rawName, isNotesVault: false, headOnly: false)
        case ("HEAD", let p) where p.hasPrefix("/api/sync/clipboard/media/"):
            let rawName = String(p.dropFirst("/api/sync/clipboard/media/".count))
            handleSyncMediaDownload(headers: headers, queryString: queryString, rawFileName: rawName, isNotesVault: false, headOnly: true)
        default:
            sendJSON(status: 404, body: ["ok": false, "error": "接口不存在"])
        }
    }

    private func handleInfo() {
        guard let delegate else {
            sendJSON(status: 503, body: ["ok": false, "error": "服务未就绪"])
            return
        }
        let snap = delegate.serverSnapshot()
        sendJSON(status: 200, body: [
            "ok": true,
            "v": TransferProtocol.version,
            "syncVersion": 2,
            "capabilities": ["transfer", "notes_sync", "clipboard_sync", "snippets_sync"],
            "deviceId": snap.deviceId,
            "deviceName": snap.deviceName,
            "requiresPasscode": snap.requirePasscode
        ])
    }

    private func handlePing(headers: [String: String]) {
        guard let delegate else {
            sendJSON(status: 503, body: ["ok": false, "error": "服务未就绪"])
            return
        }
        guard let token = bearerToken(from: headers),
              let device = delegate.validateToken(token) else {
            sendJSON(status: 401, body: ["ok": false, "error": "凭证无效或已被电脑端移除"])
            return
        }
        // 已在线设备通过 /api/ping 保活时续期在线租约，避免跨端心跳期间闪断。
        delegate.markDeviceActive(device, allowPromotion: false)
        let snap = delegate.serverSnapshot()
        sendJSON(status: 200, body: [
            "ok": true,
            "syncVersion": 2,
            "capabilities": ["transfer", "notes_sync", "clipboard_sync", "snippets_sync"],
            "deviceId": snap.deviceId,
            "deviceName": snap.deviceName,
            "clientName": device.name,
            "canRename": true,
            "saveDirName": snap.saveDirectory.lastPathComponent
        ])
    }

    /// 已配对的网页或手机可以在保留原配对身份的同时同步本机名称。
    private func handleDeviceName(headers: [String: String], bodyData: Data) {
        guard let delegate else {
            sendJSON(status: 503, body: ["ok": false, "error": "服务未就绪"])
            return
        }
        guard let payload = try? JSONDecoder().decode([String: String].self, from: bodyData),
              let name = payload["clientName"], !TransferTrustedDevice.cleanName(name).isEmpty else {
            sendJSON(status: 400, body: ["ok": false, "error": "请输入本机名称"])
            return
        }
        let snap = delegate.serverSnapshot()
        guard payload["deviceId"] == snap.deviceId else {
            sendJSON(status: 409, body: ["ok": false, "error": "电脑地址已变化，请重新连接"])
            return
        }
        guard let token = bearerToken(from: headers), let device = delegate.renameDevice(token: token, name: name) else {
            sendJSON(status: 401, body: ["ok": false, "error": "配对已失效，请重新连接"])
            return
        }
        sendJSON(status: 200, body: ["ok": true, "deviceId": snap.deviceId, "clientName": device.name])
    }

    private func handleOutboxList(headers: [String: String]) {
        guard let delegate else {
            sendJSON(status: 503, body: ["ok": false, "error": "服务未就绪"])
            return
        }
        guard let token = bearerToken(from: headers),
              let device = delegate.validateToken(token) else {
            sendJSON(status: 401, body: ["ok": false, "error": "未授权设备"])
            return
        }
        let pending = delegate.outboxItems(for: device).map { item -> [String: Any] in
            [
                "id": item.id.uuidString.lowercased(),
                "fileName": item.fileName,
                "size": item.size,
                "status": item.status.rawValue,
                "sentBytes": item.sentBytes,
                "createdAt": Int64((item.createdAt.timeIntervalSince1970 * 1000).rounded()),
                "mimeType": TransferMediaSupport.mimeType(for: item.fileName)
            ]
        }
        sendJSON(status: 200, body: [
            "ok": true,
            "deviceId": delegate.serverSnapshot().deviceId,
            "items": pending
        ])
    }

    private func extractPathUUID(after prefix: String, in path: String) -> String? {
        guard path.hasPrefix(prefix) else { return nil }
        let remainder = path.dropFirst(prefix.count)
        let firstSegment = remainder.split(separator: "/", maxSplits: 1).first
        return firstSegment.map(String.init)
    }

    private func handleOutboxDownload(headers: [String: String], queryString: String, pathItemID: String?) {
        guard let delegate else {
            sendJSON(status: 503, body: ["ok": false, "error": "服务未就绪"])
            return
        }
        let params = parseQueryParams(queryString)
        let resolvedToken = bearerToken(from: headers) ?? params["token"]
        guard let token = resolvedToken,
              let device = delegate.validateToken(token) else {
            sendJSON(status: 401, body: ["ok": false, "error": "未授权设备"])
            return
        }
        delegate.markDeviceActive(device, allowPromotion: true)
        guard let idString = pathItemID ?? params["id"], let itemID = UUID(uuidString: idString),
              let target = delegate.outboxDownloadTarget(id: itemID, for: device, attempt: downloadAttempt) else {
            sendJSON(status: 404, body: ["ok": false, "error": "待发送文件不存在或已取消"])
            return
        }
        guard let values = try? target.fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, Int64(size) == target.size,
              let handle = try? FileHandle(forReadingFrom: target.fileURL) else {
            let message = "原文件已更改或无法读取，请在电脑上重试。"
            delegate.outgoingInterrupted(id: target.id, attempt: downloadAttempt, fileError: message)
            sendJSON(status: 404, body: ["ok": false, "error": message])
            return
        }

        downloadItemId = target.id
        downloadFileHandle = handle
        downloadSentBytes = 0
        downloadTotalBytes = target.size
        downloadLastReport = .distantPast

        let mimeType = TransferMediaSupport.mimeType(for: target.fileName)
        let disposition = TransferMediaSupport.attachmentDisposition(fileName: target.fileName, fallbackTag: target.id.uuidString)
        let encodedName = TransferMediaSupport.percentEncodeFileName(target.fileName)
        let responseHeader =
            "HTTP/1.1 200 OK\r\n" +
            "Content-Type: \(mimeType)\r\n" +
            "Content-Length: \(downloadTotalBytes)\r\n" +
            "Content-Disposition: \(disposition)\r\n" +
            "X-Content-Type-Options: nosniff\r\n" +
            "X-File-Name: \(encodedName)\r\n" +
            "Cache-Control: no-store\r\n" +
            "Connection: close\r\n\r\n"

        connection.send(content: Data(responseHeader.utf8), completion: .contentProcessed { [weak self] error in
            guard let self, !self.closed else { return }
            if error != nil {
                self.cleanupAndClose(errorReason: nil)
                return
            }
            self.streamNextDownloadChunk()
        })
    }

    /// 将多个待发文件流式打包为单个无压缩归档下载，避免移动浏览器多链接并发导致文件名与内容错配。
    private func handleOutboxArchive(headers: [String: String], queryString: String, requestedArchiveName: String?) {
        guard let delegate else {
            sendJSON(status: 503, body: ["ok": false, "error": "服务未就绪"])
            return
        }
        let params = parseQueryParams(queryString)
        let resolvedToken = bearerToken(from: headers) ?? params["token"]
        guard let token = resolvedToken,
              let device = delegate.validateToken(token) else {
            sendJSON(status: 401, body: ["ok": false, "error": "未授权设备"])
            return
        }
        delegate.markDeviceActive(device, allowPromotion: true)

        let requestedIDs: [UUID]?
        if let rawIDs = params["ids"], !rawIDs.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let parsed = rawIDs.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
            guard !parsed.isEmpty else {
                sendJSON(status: 400, body: ["ok": false, "error": "无效的文件列表参数"])
                return
            }
            requestedIDs = parsed
        } else {
            requestedIDs = nil
        }

        let lockedItems = delegate.outboxArchiveTargets(ids: requestedIDs, for: device, attempt: downloadAttempt)
        guard !lockedItems.isEmpty else {
            sendJSON(status: 404, body: ["ok": false, "error": "没有可打包下载的文件"])
            return
        }
        archiveTrackedItemIDs = lockedItems.map(\.id)

        // 流式预计算校验值并构造精确长度的归档计划，期间刷新空闲计时器防止超时。
        let plan = TransferZipArchivePlan.build(
            items: lockedItems,
            onHeartbeat: { [weak self] in
                self?.resetIdleTimer()
            },
            onInvalidItem: { [weak self] item, message in
                guard let self else { return }
                self.archiveTrackedItemIDs.removeAll { $0 == item.id }
                delegate.outgoingInterrupted(id: item.id, attempt: self.downloadAttempt, fileError: message)
            }
        )

        guard !closed else { return }
        guard let plan else {
            archiveTrackedItemIDs.removeAll()
            sendJSON(status: 404, body: ["ok": false, "error": "原文件已更改或无法读取，请在电脑上重试。"])
            return
        }

        archivePlan = plan
        archiveEntryIndex = 0
        archiveEntrySentBytes = 0
        downloadLastReport = .distantPast
        resetIdleTimer()

        let rawZipName: String
        if let requested = requestedArchiveName?.trimmingCharacters(in: .whitespacesAndNewlines), !requested.isEmpty {
            let safeRequested = TransferFilenameResolver.sanitize(requested)
            rawZipName = safeRequested.lowercased().hasSuffix(".zip") ? safeRequested : "\(safeRequested).zip"
        } else {
            rawZipName = "Puar快传_\(plan.entries.count)个文件.zip"
        }

        let disposition = TransferMediaSupport.attachmentDisposition(fileName: rawZipName, fallbackTag: downloadAttempt.uuidString)
        let encodedName = TransferMediaSupport.percentEncodeFileName(rawZipName)
        let responseHeader =
            "HTTP/1.1 200 OK\r\n" +
            "Content-Type: application/zip\r\n" +
            "Content-Length: \(plan.totalByteCount)\r\n" +
            "Content-Disposition: \(disposition)\r\n" +
            "X-Content-Type-Options: nosniff\r\n" +
            "X-File-Name: \(encodedName)\r\n" +
            "Cache-Control: no-store\r\n" +
            "Connection: close\r\n\r\n"

        connection.send(content: Data(responseHeader.utf8), completion: .contentProcessed { [weak self] error in
            guard let self, !self.closed else { return }
            if error != nil {
                self.cleanupAndClose(errorReason: nil)
                return
            }
            self.streamNextArchiveEntry()
        })
    }

    private func streamNextArchiveEntry() {
        guard !closed, let plan = archivePlan else { return }
        if archiveEntryIndex >= plan.entries.count {
            let tail = plan.centralDirectoryAndEOCD
            connection.send(content: tail, completion: .contentProcessed { [weak self] error in
                guard let self, !self.closed else { return }
                if error != nil {
                    self.cleanupAndClose(errorReason: nil)
                    return
                }
                let finishedIDs = self.archiveTrackedItemIDs
                self.archiveTrackedItemIDs.removeAll()
                self.archivePlan = nil
                self.delegate?.outgoingBatchDidFinish(ids: finishedIDs, attempt: self.downloadAttempt)
                self.cleanupAndClose(errorReason: nil)
            })
            return
        }

        let entry = plan.entries[archiveEntryIndex]
        guard delegate?.isSending(id: entry.itemID, attempt: downloadAttempt) == true else {
            cleanupAndClose(errorReason: nil)
            return
        }

        archiveEntrySentBytes = 0
        try? archiveEntryHandle?.close()
        archiveEntryHandle = nil

        if entry.fileSize > 0 {
            guard let handle = try? FileHandle(forReadingFrom: entry.fileURL) else {
                cleanupAndClose(errorReason: nil)
                return
            }
            archiveEntryHandle = handle
        }

        connection.send(content: entry.localHeaderData, completion: .contentProcessed { [weak self] error in
            guard let self, !self.closed else { return }
            if error != nil {
                self.cleanupAndClose(errorReason: nil)
                return
            }
            if entry.fileSize == 0 {
                self.archiveEntryIndex += 1
                self.streamNextArchiveEntry()
            } else {
                self.streamCurrentArchiveChunk()
            }
        })
    }

    private func streamCurrentArchiveChunk() {
        guard !closed, let plan = archivePlan, archiveEntryIndex < plan.entries.count,
              let handle = archiveEntryHandle else { return }
        let entry = plan.entries[archiveEntryIndex]
        guard delegate?.isSending(id: entry.itemID, attempt: downloadAttempt) == true else {
            cleanupAndClose(errorReason: nil)
            return
        }
        let remaining = entry.fileSize - archiveEntrySentBytes
        if remaining == 0 {
            try? handle.close()
            archiveEntryHandle = nil
            delegate?.outgoingBatchDidProgress(id: entry.itemID, attempt: downloadAttempt, sentBytes: Int64(entry.fileSize))
            archiveEntryIndex += 1
            streamNextArchiveEntry()
            return
        }

        do {
            let count = Int(min(UInt64(Self.readChunkSize), remaining))
            guard let chunk = try handle.read(upToCount: count), !chunk.isEmpty else {
                cleanupAndClose(errorReason: nil)
                return
            }
            let chunkLength = UInt64(chunk.count)
            connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
                guard let self, !self.closed else { return }
                if error != nil {
                    self.cleanupAndClose(errorReason: nil)
                    return
                }
                self.archiveEntrySentBytes += chunkLength
                let now = Date()
                if now.timeIntervalSince(self.downloadLastReport) >= 0.12 || self.archiveEntrySentBytes == entry.fileSize {
                    self.downloadLastReport = now
                    self.resetIdleTimer()
                    self.delegate?.outgoingBatchDidProgress(
                        id: entry.itemID,
                        attempt: self.downloadAttempt,
                        sentBytes: Int64(self.archiveEntrySentBytes)
                    )
                }
                self.streamCurrentArchiveChunk()
            })
        } catch {
            cleanupAndClose(errorReason: nil)
        }
    }

    /// 返回图片轻量缩略图（只读，不改变发件箱传输状态）。
    private func handleOutboxThumb(headers: [String: String], queryString: String, pathItemID: String?) {
        guard let delegate else {
            sendJSON(status: 503, body: ["ok": false, "error": "服务未就绪"])
            return
        }
        let params = parseQueryParams(queryString)
        let resolvedToken = bearerToken(from: headers) ?? params["token"]
        guard let token = resolvedToken,
              let device = delegate.validateToken(token) else {
            sendJSON(status: 401, body: ["ok": false, "error": "未授权设备"])
            return
        }
        guard let idString = pathItemID ?? params["id"], let itemID = UUID(uuidString: idString),
              let target = delegate.outboxPreviewTarget(id: itemID, for: device),
              TransferMediaSupport.isPreviewableImage(target.fileName) else {
            sendJSON(status: 404, body: ["ok": false, "error": "无法预览此文件"])
            return
        }
        guard let jpegData = TransferMediaSupport.makeJPEGImage(for: target.fileURL, maxPixelSize: 200, quality: 0.76) else {
            sendJSON(status: 404, body: ["ok": false, "error": "缩略图生成失败"])
            return
        }
        sendBinary(status: 200, reason: "OK", contentType: "image/jpeg", extraHeaders: [
            "X-Content-Type-Options: nosniff"
        ], cacheControl: "private, max-age=300", body: jpegData)
    }

    /// 提供图片灯箱预览与音频就地试听（支持字节分段读取，兼容移动浏览器音频播放）。
    private func handleOutboxPreview(headers: [String: String], queryString: String, pathItemID: String?, headOnly: Bool) {
        guard let delegate else {
            sendJSON(status: 503, body: ["ok": false, "error": "服务未就绪"])
            return
        }
        let params = parseQueryParams(queryString)
        let resolvedToken = bearerToken(from: headers) ?? params["token"]
        guard let token = resolvedToken,
              let device = delegate.validateToken(token) else {
            sendJSON(status: 401, body: ["ok": false, "error": "未授权设备"])
            return
        }
        guard let idString = pathItemID ?? params["id"], let itemID = UUID(uuidString: idString),
              let target = delegate.outboxPreviewTarget(id: itemID, for: device) else {
            sendJSON(status: 404, body: ["ok": false, "error": "预览文件不存在"])
            return
        }

        let isImage = TransferMediaSupport.isPreviewableImage(target.fileName)
        let isAudio = TransferMediaSupport.isPreviewableAudio(target.fileName)
        guard isImage || isAudio else {
            sendJSON(status: 415, body: ["ok": false, "error": "此文件类型不支持在线预览"])
            return
        }

        if isImage && TransferMediaSupport.needsTranscodeForWebPreview(target.fileName) {
            guard let jpegData = TransferMediaSupport.makeJPEGImage(for: target.fileURL, maxPixelSize: 2048, quality: 0.86) else {
                sendJSON(status: 404, body: ["ok": false, "error": "图片预览生成失败"])
                return
            }
            sendBinary(
                status: 200,
                reason: "OK",
                contentType: "image/jpeg",
                extraHeaders: ["X-Content-Type-Options: nosniff", "Accept-Ranges: bytes"],
                body: headOnly ? Data() : jpegData,
                explicitLength: jpegData.count
            )
            return
        }

        guard let values = try? target.fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let rawSize = values.fileSize, rawSize >= 0 else {
            sendJSON(status: 404, body: ["ok": false, "error": "无法读取预览文件"])
            return
        }
        let totalSize = Int64(rawSize)
        let mimeType = TransferMediaSupport.mimeType(for: target.fileName)

        var start: Int64 = 0
        var end: Int64 = max(0, totalSize - 1)
        var isPartial = false
        if let rangeHeader = headers["range"], !rangeHeader.isEmpty {
            guard totalSize > 0, let parsed = parseSingleByteRange(rangeHeader, totalSize: totalSize) else {
                let response = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\((totalSize))\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { [weak self] _ in
                    self?.cleanupAndClose(errorReason: nil)
                })
                return
            }
            start = parsed.lowerBound
            end = parsed.upperBound
            isPartial = true
        }

        let contentLength = totalSize == 0 ? 0 : (end - start + 1)
        var headerText = isPartial ? "HTTP/1.1 206 Partial Content\r\n" : "HTTP/1.1 200 OK\r\n"
        headerText += "Content-Type: \(mimeType)\r\n"
        headerText += "Accept-Ranges: bytes\r\n"
        if isPartial {
            headerText += "Content-Range: bytes \(start)-\(end)/\(totalSize)\r\n"
        }
        headerText += "Content-Length: \(contentLength)\r\n"
        headerText += "X-Content-Type-Options: nosniff\r\n"
        headerText += "Cache-Control: no-store\r\n"
        headerText += "Connection: close\r\n\r\n"

        if headOnly || contentLength == 0 {
            connection.send(content: Data(headerText.utf8), completion: .contentProcessed { [weak self] _ in
                self?.cleanupAndClose(errorReason: nil)
            })
            return
        }

        guard let handle = try? FileHandle(forReadingFrom: target.fileURL) else {
            sendJSON(status: 404, body: ["ok": false, "error": "无法打开预览文件"])
            return
        }
        do {
            if start > 0 { try handle.seek(toOffset: UInt64(start)) }
        } catch {
            try? handle.close()
            sendJSON(status: 500, body: ["ok": false, "error": "定位预览文件失败"])
            return
        }

        previewFileHandle = handle
        previewRemainingBytes = contentLength
        connection.send(content: Data(headerText.utf8), completion: .contentProcessed { [weak self] error in
            guard let self, !self.closed else { return }
            if error != nil {
                self.cleanupAndClose(errorReason: nil)
                return
            }
            self.streamNextPreviewChunk()
        })
    }

    private func streamNextPreviewChunk() {
        guard !closed, let handle = previewFileHandle else { return }
        if previewRemainingBytes <= 0 {
            cleanupAndClose(errorReason: nil)
            return
        }
        do {
            let count = Int(min(Int64(Self.readChunkSize), previewRemainingBytes))
            guard let chunk = try handle.read(upToCount: count), !chunk.isEmpty else {
                cleanupAndClose(errorReason: nil)
                return
            }
            previewRemainingBytes -= Int64(chunk.count)
            resetIdleTimer()
            connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
                guard let self, !self.closed else { return }
                if error != nil {
                    self.cleanupAndClose(errorReason: nil)
                    return
                }
                self.streamNextPreviewChunk()
            })
        } catch {
            cleanupAndClose(errorReason: nil)
        }
    }

    /// 解析单个字节范围请求头，支持闭区间、开放结尾与尾部字节范围。
    private func parseSingleByteRange(_ header: String, totalSize: Int64) -> ClosedRange<Int64>? {
        let trimmed = header.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("bytes="), totalSize > 0 else { return nil }
        let spec = trimmed.dropFirst(6).split(separator: ",", maxSplits: 1).first.map(String.init) ?? ""
        let parts = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let startPart = parts[0].trimmingCharacters(in: .whitespaces)
        let endPart = parts[1].trimmingCharacters(in: .whitespaces)

        if startPart.isEmpty {
            guard let suffixLength = Int64(endPart), suffixLength > 0 else { return nil }
            let start = max(0, totalSize - suffixLength)
            return start...(totalSize - 1)
        }
        guard let start = Int64(startPart), start >= 0, start < totalSize else { return nil }
        if endPart.isEmpty {
            return start...(totalSize - 1)
        }
        guard let requestedEnd = Int64(endPart), requestedEnd >= start else { return nil }
        return start...min(requestedEnd, totalSize - 1)
    }

    private func streamNextDownloadChunk() {
        guard !closed, let handle = downloadFileHandle, let id = downloadItemId else { return }
        guard delegate?.isSending(id: id, attempt: downloadAttempt) == true else {
            cleanupAndClose(errorReason: nil)
            return
        }
        let remaining = downloadTotalBytes - downloadSentBytes
        if remaining == 0 {
            finishDownload(id)
            return
        }
        do {
            let count = Int(min(Int64(Self.readChunkSize), remaining))
            guard let chunk = try handle.read(upToCount: count), !chunk.isEmpty else {
                delegate?.outgoingInterrupted(id: id, attempt: downloadAttempt, fileError: "原文件已更改，请重试。")
                cleanupAndClose(errorReason: nil)
                return
            }
            let chunkLength = Int64(chunk.count)
            connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
                guard let self, !self.closed else { return }
                if error != nil {
                    self.cleanupAndClose(errorReason: nil)
                    return
                }
                self.downloadSentBytes += chunkLength
                if self.downloadSentBytes == self.downloadTotalBytes {
                    self.finishDownload(id)
                    return
                }
                let now = Date()
                if now.timeIntervalSince(self.downloadLastReport) >= 0.12 {
                    self.downloadLastReport = now
                    self.resetIdleTimer()
                    self.delegate?.outgoingDidProgress(id: id, attempt: self.downloadAttempt, sentBytes: self.downloadSentBytes)
                }
                self.streamNextDownloadChunk()
            })
        } catch {
            delegate?.outgoingInterrupted(id: id, attempt: downloadAttempt, fileError: "无法读取原文件，请重试。")
            cleanupAndClose(errorReason: nil)
        }
    }

    private func finishDownload(_ id: UUID) {
        delegate?.outgoingDidProgress(id: id, attempt: downloadAttempt, sentBytes: downloadSentBytes)
        downloadItemId = nil
        cleanupAndClose(errorReason: nil)
    }

    private func handleOutboxAck(headers: [String: String], bodyData: Data) {
        guard let delegate else {
            sendJSON(status: 503, body: ["ok": false, "error": "服务未就绪"])
            return
        }
        guard let token = bearerToken(from: headers),
              let device = delegate.validateToken(token) else {
            sendJSON(status: 401, body: ["ok": false, "error": "未授权设备"])
            return
        }
        delegate.markDeviceActive(device, allowPromotion: true)
        guard let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
              let idString = json["id"] as? String,
              let itemID = UUID(uuidString: idString) else {
            sendJSON(status: 400, body: ["ok": false, "error": "缺少有效的文件编号"])
            return
        }
        let ok = delegate.outgoingDidAck(id: itemID, by: device)
        sendJSON(status: ok ? 200 : 404, body: ["ok": ok])
    }

    private func handleSharedText(headers: [String: String], bodyData: Data) {
        guard let delegate else {
            sendJSON(status: 503, body: ["ok": false, "error": "服务未就绪"])
            return
        }
        guard let token = bearerToken(from: headers),
              let device = delegate.validateToken(token) else {
            sendJSON(status: 401, body: ["ok": false, "error": "未授权设备"])
            return
        }
        delegate.markDeviceActive(device, allowPromotion: true)
        guard let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
              let text = json["text"] as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            sendJSON(status: 400, body: ["ok": false, "error": "发送文字不能为空"])
            return
        }
        delegate.didReceiveSharedText(text, from: device) { [weak self] copied in
            self?.queue.async { [weak self] in
                if copied {
                    self?.sendJSON(status: 200, body: ["ok": true])
                } else {
                    self?.sendJSON(status: 500, body: ["ok": false, "error": "无法写入电脑剪贴板，请重试"])
                }
            }
        }
    }

    private func parseQueryParams(_ query: String) -> [String: String] {
        var result: [String: String] = [:]
        for pair in query.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            guard let rawKey = kv.first else { continue }
            let key = String(rawKey).removingPercentEncoding ?? String(rawKey)
            let val = kv.count > 1 ? (String(kv[1]).removingPercentEncoding ?? String(kv[1])) : ""
            result[key] = val
        }
        return result
    }

    private func handlePair(bodyData: Data) {
        guard let delegate else {
            sendJSON(status: 503, body: ["ok": false, "error": "服务未就绪"])
            return
        }
        guard let request = try? JSONDecoder().decode(TransferPairRequest.self, from: bodyData) else {
            sendJSON(status: 400, body: ["ok": false, "error": "配对参数格式错误"])
            return
        }
        switch delegate.handlePairRequest(request) {
        case .success(let trusted):
            let snap = delegate.serverSnapshot()
            sendJSON(status: 200, body: [
                "ok": true,
                "syncVersion": 2,
                "capabilities": ["transfer", "notes_sync", "clipboard_sync", "snippets_sync"],
                "token": trusted.token,
                "clientName": trusted.name,
                "deviceId": snap.deviceId,
                "deviceName": snap.deviceName,
                "saveDirName": snap.saveDirectory.lastPathComponent
            ])
        case .failure(let authError):
            sendJSON(status: authError.statusCode, body: [
                "ok": false,
                "error": authError.message
            ])
        }
    }

    private func readFixedBody(initial: Data, expectedLength: Int, maxChunk: Int = HTTPConnectionSession.maxJSONBodyBytes, completion: @escaping (Data) -> Void) {
        if initial.count >= expectedLength {
            completion(initial.prefix(expectedLength))
            return
        }
        var accumulated = initial
        func readNext() {
            guard !closed else { return }
            let remaining = expectedLength - accumulated.count
            connection.receive(minimumIncompleteLength: 1, maximumLength: min(remaining, maxChunk)) { [weak self] data, _, isComplete, error in
                guard let self, !self.closed else { return }
                if error != nil {
                    self.cleanupAndClose(errorReason: nil)
                    return
                }
                if let data {
                    accumulated.append(data)
                    self.resetIdleTimer()
                }
                if accumulated.count >= expectedLength || isComplete {
                    completion(accumulated.prefix(expectedLength))
                } else {
                    readNext()
                }
            }
        }
        readNext()
    }

    // MARK: - 跨端待办与 Markdown 图床笔记同步、跨端剪贴板与常用片段同步处理器

    private func sendCodableJSON<T: Encodable>(status: Int = 200, payload: T) {
        guard !closed else { return }
        guard let data = try? JSONEncoder().encode(payload) else {
            sendJSON(status: 500, body: ["ok": false, "error": "序列化同步响应失败"])
            return
        }
        let header = "HTTP/1.1 \(status) OK\r\nContent-Type: application/json; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n"
        var raw = Data(header.utf8)
        raw.append(data)
        connection.send(content: raw, completion: .contentProcessed { [weak self] _ in
            self?.cleanupAndClose(errorReason: nil)
        })
    }

    private func handleSyncNotes(headers: [String: String], bodyData: Data) {
        guard let delegate else {
            sendJSON(status: 503, body: ["ok": false, "error": "服务未就绪"])
            return
        }
        guard let token = bearerToken(from: headers),
              let device = delegate.validateToken(token) else {
            sendJSON(status: 401, body: ["ok": false, "error": "未授权设备"])
            return
        }
        delegate.markDeviceActive(device, allowPromotion: true)
        guard let request = try? JSONDecoder().decode(SyncNotesRequest.self, from: bodyData) else {
            sendJSON(status: 400, body: ["ok": false, "error": "笔记同步载荷格式无效"])
            return
        }
        let response = NotesVaultSyncEngine.shared.handleSyncRequest(request)
        sendCodableJSON(status: 200, payload: response)
    }

    private func handleSyncClipboardState(headers: [String: String], queryString: String) {
        guard let delegate else {
            sendJSON(status: 503, body: ["ok": false, "error": "服务未就绪"])
            return
        }
        let params = parseQueryParams(queryString)
        let resolvedToken = bearerToken(from: headers) ?? params["token"]
        guard let token = resolvedToken,
              let device = delegate.validateToken(token) else {
            sendJSON(status: 401, body: ["ok": false, "error": "未授权设备"])
            return
        }
        delegate.markDeviceActive(device, allowPromotion: true)
        let since = Int64(params["since"] ?? "0") ?? 0
        let response = CrossDeviceClipboardHub.shared.stateResponse(since: since)
        sendCodableJSON(status: 200, payload: response)
    }

    private func handleSyncClipboardPush(headers: [String: String], bodyData: Data) {
        guard let delegate else {
            sendJSON(status: 503, body: ["ok": false, "error": "服务未就绪"])
            return
        }
        guard let token = bearerToken(from: headers),
              let device = delegate.validateToken(token) else {
            sendJSON(status: 401, body: ["ok": false, "error": "未授权设备"])
            return
        }
        delegate.markDeviceActive(device, allowPromotion: true)
        guard let incoming = try? JSONDecoder().decode(SyncClipEntry.self, from: bodyData) else {
            sendJSON(status: 400, body: ["ok": false, "error": "剪贴板条目格式无效"])
            return
        }
        switch CrossDeviceClipboardHub.shared.receivePhoneEntry(incoming, trustedDeviceName: device.name) {
        case .success(let saved):
            sendJSON(status: 200, body: [
                "ok": true,
                "id": saved.id.uuidString.lowercased(),
                "createdAt": saved.createdAt
            ])
        case .failure(let rejection):
            sendJSON(status: 403, body: ["ok": false, "error": rejection.message])
        }
    }

    private func beginSyncMediaUpload(headers: [String: String], initialBody: Data, rawFileName: String, isNotesVault: Bool) {
        guard let delegate else {
            sendJSON(status: 503, body: ["ok": false, "error": "服务未就绪"])
            return
        }
        guard let token = bearerToken(from: headers),
              let device = delegate.validateToken(token) else {
            sendJSON(status: 401, body: ["ok": false, "error": "未授权设备"])
            return
        }
        delegate.markDeviceActive(device, allowPromotion: true)
        guard let safeName = SyncMediaPathValidator.safeFileName(rawFileName) else {
            sendJSON(status: 400, body: ["ok": false, "error": "媒体文件名不合法"])
            return
        }
        guard let lenStr = headers["content-length"], let expected = Int64(lenStr), expected >= 0 else {
            sendJSON(status: 411, body: ["ok": false, "error": "缺少 Content-Length"])
            return
        }
        let targetDir: URL
        if isNotesVault {
            NotesVaultSyncEngine.shared.ensureDirectories()
            targetDir = NotesVaultSyncEngine.shared.mediaDirectory
        } else {
            targetDir = CrossDeviceClipboardHub.shared.ensureMediaDirectory()
        }
        let targetURL = targetDir.appendingPathComponent(safeName, isDirectory: false)
        let tempURL = targetDir.appendingPathComponent(".sync.\(UUID().uuidString).part", isDirectory: false)
        guard FileManager.default.createFile(atPath: tempURL.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: tempURL) else {
            try? FileManager.default.removeItem(at: tempURL)
            sendJSON(status: 500, body: ["ok": false, "error": "无法创建本地图床媒体文件"])
            return
        }

        syncMediaTempURL = tempURL
        syncMediaTargetURL = targetURL
        syncMediaFileHandle = handle
        syncMediaExpectedBytes = expected
        syncMediaReceivedBytes = 0
        syncMediaExpectedSHA256 = headers["x-content-sha256"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        syncMediaIsNotesVault = isNotesVault
        syncMediaFileName = safeName

        if headers["expect"]?.lowercased().contains("100-continue") == true {
            let cont = Data("HTTP/1.1 100 Continue\r\n\r\n".utf8)
            connection.send(content: cont, completion: .contentProcessed { _ in })
        }

        if !initialBody.isEmpty {
            guard appendSyncMediaBytes(initialBody) else { return }
        }
        if syncMediaReceivedBytes >= syncMediaExpectedBytes {
            finishSyncMediaUpload()
        } else {
            receiveNextSyncMediaChunk()
        }
    }

    private func receiveNextSyncMediaChunk() {
        guard !closed else { return }
        let remaining = max(0, syncMediaExpectedBytes - syncMediaReceivedBytes)
        if remaining == 0 {
            finishSyncMediaUpload()
            return
        }
        let maxRead = Int(min(Int64(Self.readChunkSize), remaining))
        connection.receive(minimumIncompleteLength: 1, maximumLength: maxRead) { [weak self] data, _, isComplete, error in
            guard let self, !self.closed else { return }
            if let error {
                self.cleanupAndClose(errorReason: error.localizedDescription)
                return
            }
            if let data, !data.isEmpty {
                guard self.appendSyncMediaBytes(data) else { return }
            }
            if self.syncMediaReceivedBytes >= self.syncMediaExpectedBytes {
                self.finishSyncMediaUpload()
            } else if isComplete {
                self.sendJSON(status: 400, body: ["ok": false, "error": "媒体流提前中断"])
            } else {
                self.receiveNextSyncMediaChunk()
            }
        }
    }

    private func appendSyncMediaBytes(_ chunk: Data) -> Bool {
        guard let handle = syncMediaFileHandle else { return false }
        let remaining = syncMediaExpectedBytes - syncMediaReceivedBytes
        let slice = Int64(chunk.count) > remaining ? chunk.prefix(Int(remaining)) : chunk
        do {
            try handle.write(contentsOf: slice)
            syncMediaReceivedBytes += Int64(slice.count)
            resetIdleTimer()
            return true
        } catch {
            sendJSON(status: 500, body: ["ok": false, "error": "写入媒体数据失败"])
            return false
        }
    }

    private func finishSyncMediaUpload() {
        guard let tempURL = syncMediaTempURL, let targetURL = syncMediaTargetURL else {
            cleanupAndClose(errorReason: nil)
            return
        }
        do {
            try syncMediaFileHandle?.synchronize()
            try syncMediaFileHandle?.close()
            syncMediaFileHandle = nil

            if let expectedHash = syncMediaExpectedSHA256, !expectedHash.isEmpty {
                let actualHash = SyncMediaPathValidator.sha256Hex(ofFile: tempURL) ?? ""
                if actualHash != expectedHash {
                    try? FileManager.default.removeItem(at: tempURL)
                    syncMediaTempURL = nil
                    sendJSON(status: 422, body: ["ok": false, "error": "媒体文件 SHA256 校验不一致"])
                    return
                }
            }

            if FileManager.default.fileExists(atPath: targetURL.path) {
                try? FileManager.default.removeItem(at: targetURL)
            }
            try FileManager.default.moveItem(at: tempURL, to: targetURL)
            syncMediaTempURL = nil

            if syncMediaIsNotesVault {
                NotesVaultSyncEngine.shared.notifyMediaUploaded(fileName: syncMediaFileName)
            }
            sendJSON(status: 200, body: [
                "ok": true,
                "fileName": syncMediaFileName,
                "bytes": syncMediaReceivedBytes
            ])
        } catch {
            sendJSON(status: 500, body: ["ok": false, "error": "落盘媒体文件失败：\(error.localizedDescription)"])
        }
    }

    private func handleSyncMediaDownload(headers: [String: String], queryString: String, rawFileName: String, isNotesVault: Bool, headOnly: Bool) {
        guard let delegate else {
            sendJSON(status: 503, body: ["ok": false, "error": "服务未就绪"])
            return
        }
        let params = parseQueryParams(queryString)
        let resolvedToken = bearerToken(from: headers) ?? params["token"]
        guard let token = resolvedToken,
              let device = delegate.validateToken(token) else {
            sendJSON(status: 401, body: ["ok": false, "error": "未授权设备"])
            return
        }
        delegate.markDeviceActive(device, allowPromotion: true)
        let fileURL: URL? = isNotesVault
            ? NotesVaultSyncEngine.shared.mediaFileURL(for: rawFileName)
            : CrossDeviceClipboardHub.shared.mediaFileURL(for: rawFileName)
        guard let targetURL = fileURL,
              let values = try? targetURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let rawSize = values.fileSize, rawSize >= 0 else {
            sendJSON(status: 404, body: ["ok": false, "error": "请求的同步媒体文件不存在"])
            return
        }
        let totalSize = Int64(rawSize)
        let mimeType = SyncMediaPathValidator.mimeType(for: targetURL.lastPathComponent)

        var start: Int64 = 0
        var end: Int64 = max(0, totalSize - 1)
        var isPartial = false
        if let rangeHeader = headers["range"], !rangeHeader.isEmpty {
            guard totalSize > 0, let parsed = parseSingleByteRange(rangeHeader, totalSize: totalSize) else {
                let response = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(totalSize)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { [weak self] _ in
                    self?.cleanupAndClose(errorReason: nil)
                })
                return
            }
            start = parsed.lowerBound
            end = parsed.upperBound
            isPartial = true
        }

        let contentLength = totalSize == 0 ? 0 : (end - start + 1)
        var headerText = isPartial ? "HTTP/1.1 206 Partial Content\r\n" : "HTTP/1.1 200 OK\r\n"
        headerText += "Content-Type: \(mimeType)\r\n"
        headerText += "Accept-Ranges: bytes\r\n"
        if isPartial {
            headerText += "Content-Range: bytes \(start)-\(end)/\(totalSize)\r\n"
        }
        headerText += "Content-Length: \(contentLength)\r\n"
        headerText += "X-Content-Type-Options: nosniff\r\n"
        headerText += "Cache-Control: private, max-age=86400\r\n"
        headerText += "Connection: close\r\n\r\n"

        if headOnly || contentLength == 0 {
            connection.send(content: Data(headerText.utf8), completion: .contentProcessed { [weak self] _ in
                self?.cleanupAndClose(errorReason: nil)
            })
            return
        }

        guard let handle = try? FileHandle(forReadingFrom: targetURL) else {
            sendJSON(status: 404, body: ["ok": false, "error": "无法读取同步媒体文件"])
            return
        }
        if start > 0 {
            do { try handle.seek(toOffset: UInt64(start)) }
            catch {
                try? handle.close()
                sendJSON(status: 500, body: ["ok": false, "error": "定位媒体流失败"])
                return
            }
        }
        previewFileHandle = handle
        previewRemainingBytes = contentLength
        connection.send(content: Data(headerText.utf8), completion: .contentProcessed { [weak self] error in
            guard let self, !self.closed else { return }
            if error != nil {
                self.cleanupAndClose(errorReason: nil)
                return
            }
            self.streamNextPreviewChunk()
        })
    }

    private func beginStreamingUpload(headers: [String: String], initialBody: Data, receiptOnly: Bool = false) {
        guard let delegate else {
            sendJSON(status: 503, body: ["ok": false, "error": "服务未就绪"])
            return
        }
        guard let token = bearerToken(from: headers),
              let trustedDevice = delegate.validateToken(token) else {
            sendJSON(status: 401, body: ["ok": false, "error": "未授权设备，请先配对"])
            return
        }
        delegate.markDeviceActive(trustedDevice, allowPromotion: true)
        guard let length = headers[receiptOnly ? "x-file-size" : "content-length"],
              let expectedBytes = Int64(length), expectedBytes >= 0 else {
            sendJSON(status: 411, body: ["ok": false, "error": "缺少有效的文件长度"])
            return
        }
        let rawFileName = headers["x-file-name"] ?? "file"
        let safeDisplayName = TransferFilenameResolver.sanitize(rawFileName)
        if let value = headers["x-upload-id"], let requestID = UUID(uuidString: value) {
            uploadKey = TransferUploadKey(deviceID: trustedDevice.id, requestID: requestID, fileName: safeDisplayName)
        } else if receiptOnly || headers["x-upload-id"] != nil {
            sendJSON(status: 400, body: ["ok": false, "error": "上传编号无效，请重新选择文件"])
            return
        }
        let senderHeader = headers["x-device-name"]?.removingPercentEncoding?.trimmingCharacters(in: .whitespacesAndNewlines)
        let senderName = senderHeader.flatMap { $0.isEmpty ? nil : String($0.prefix(48)) } ?? trustedDevice.name
        let transferId = UUID()
        uploadStartTime = Date()
        let active = ActiveTransfer(id: transferId, fileName: safeDisplayName, senderName: senderName,
                                    totalBytes: expectedBytes, receivedBytes: 0, startedAt: uploadStartTime, bytesPerSecond: 0)
        let decision = delegate.uploadDecision(for: trustedDevice, key: uploadKey, bytes: expectedBytes,
                                               start: receiptOnly ? nil : active) { [weak self] in
            self?.queue.async { [weak self] in self?.cleanupAndClose(errorReason: "已移除设备信任") }
        }
        switch decision {
        case .revoked:
            sendJSON(status: 401, body: ["ok": false, "error": "已移除设备信任"])
            return
        case .inProgress:
            sendJSON(status: 409, body: ["ok": false, "error": "电脑仍在接收此文件，请稍后重试"])
            return
        case .changed:
            sendJSON(status: 409, body: ["ok": false, "error": "文件已变化，请重新选择"])
            return
        case .saved(let record):
            sendUploadReceipt(record)
            return
        case .available:
            if receiptOnly {
                sendJSON(status: 200, body: ["ok": true, "received": false])
                return
            }
        }

        activeTransferId = transferId
        let directory = delegate.serverSnapshot().saveDirectory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            let reason = "无法创建保存目录：\(error.localizedDescription)"
            sendJSON(status: 500, body: ["ok": false, "error": reason], failureReason: reason)
            return
        }

        let tempURL = directory.appendingPathComponent(".puardrop.\(transferId.uuidString).part", isDirectory: false)
        guard FileManager.default.createFile(atPath: tempURL.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: tempURL) else {
            try? FileManager.default.removeItem(at: tempURL)
            let reason = "无法写入目标下载目录，请检查文件夹权限"
            sendJSON(status: 500, body: ["ok": false, "error": reason], failureReason: reason)
            return
        }
        uploadTempURL = tempURL
        uploadFileHandle = handle
        uploadFinalDirectory = directory
        uploadRawFileName = rawFileName
        uploadSenderName = senderName
        uploadExpectedBytes = expectedBytes

        // 若客户端声明了 Expect: 100-continue，先响应 100 Continue 让客户端继续发送文件体。
        if headers["expect"]?.lowercased().contains("100-continue") == true {
            let cont = Data("HTTP/1.1 100 Continue\r\n\r\n".utf8)
            connection.send(content: cont, completion: .contentProcessed { _ in })
        }

        if !initialBody.isEmpty {
            guard appendUploadBytes(initialBody) else { return }
        }
        if uploadReceivedBytes >= uploadExpectedBytes {
            finishUpload()
        } else {
            receiveUploadChunk()
        }
    }

    private func receiveUploadChunk() {
        guard !closed else { return }
        let remaining = max(0, uploadExpectedBytes - uploadReceivedBytes)
        if remaining == 0 {
            finishUpload()
            return
        }
        let maxRead = Int(min(Int64(Self.readChunkSize), remaining))
        connection.receive(minimumIncompleteLength: 1, maximumLength: maxRead) { [weak self] data, _, isComplete, error in
            guard let self, !self.closed else { return }
            if let error {
                self.cleanupAndClose(errorReason: error.localizedDescription)
                return
            }
            if let data, !data.isEmpty {
                guard self.appendUploadBytes(data) else { return }
            }
            if self.uploadReceivedBytes >= self.uploadExpectedBytes {
                self.finishUpload()
            } else if isComplete {
                self.cleanupAndClose(errorReason: "连接提前关闭，文件未完整传输")
            } else {
                self.receiveUploadChunk()
            }
        }
    }

    private func appendUploadBytes(_ chunk: Data) -> Bool {
        guard let handle = uploadFileHandle, let id = activeTransferId,
              delegate?.isReceiving(id) == true else {
            cleanupAndClose(errorReason: "已移除设备信任")
            return false
        }
        let remaining = uploadExpectedBytes - uploadReceivedBytes
        let slice = Int64(chunk.count) > remaining ? chunk.prefix(Int(remaining)) : chunk
        do {
            try handle.write(contentsOf: slice)
            uploadReceivedBytes += Int64(slice.count)
            let now = Date()
            if now.timeIntervalSince(uploadLastProgressReport) >= 0.12 || uploadReceivedBytes >= uploadExpectedBytes {
                uploadLastProgressReport = now
                resetIdleTimer()
                let elapsed = max(0.05, now.timeIntervalSince(uploadStartTime))
                let speed = Double(uploadReceivedBytes) / elapsed
                delegate?.transferDidProgress(id: id, receivedBytes: uploadReceivedBytes, bytesPerSecond: speed)
            }
            return true
        } catch {
            let reason = "写入磁盘失败：\(error.localizedDescription)"
            sendJSON(status: 500, body: ["ok": false, "error": reason], failureReason: reason)
            return false
        }
    }

    private func finishUpload() {
        guard let transferId = activeTransferId,
              let tempURL = uploadTempURL,
              let directory = uploadFinalDirectory else {
            cleanupAndClose(errorReason: "内部状态异常")
            return
        }
        do {
            try uploadFileHandle?.synchronize()
            try uploadFileHandle?.close()
            uploadFileHandle = nil

            guard delegate?.isReceiving(transferId) == true else {
                cleanupAndClose(errorReason: "已移除设备信任")
                return
            }
            let finalURL = try TransferFilenameResolver.commit(tempURL, in: directory, rawFileName: uploadRawFileName)
            uploadTempURL = nil
            activeTransferId = nil

            let record = TransferRecord(
                fileName: finalURL.lastPathComponent,
                savedPath: finalURL.path,
                size: uploadReceivedBytes,
                senderName: uploadSenderName,
                uploadKey: uploadKey
            )
            delegate?.transferDidFinish(id: transferId, record: record)
            sendUploadReceipt(record)
        } catch {
            let reason = "保存文件失败：\(error.localizedDescription)"
            sendJSON(status: 500, body: ["ok": false, "error": reason], failureReason: reason)
        }
    }

    private func sendUploadReceipt(_ record: TransferRecord) {
        sendJSON(status: 200, body: [
            "ok": true, "received": true, "savedName": record.fileName, "bytes": record.size
        ])
    }

    private func bearerToken(from headers: [String: String]) -> String? {
        guard let auth = headers["authorization"] else { return nil }
        let prefix = "Bearer "
        guard auth.lowercased().hasPrefix(prefix.lowercased()) else { return nil }
        let token = String(auth.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        return token.isEmpty ? nil : token
    }

    private func sendJSON(status: Int, body: [String: Any], failureReason: String? = nil) {
        guard !closed else { return }
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 400: reason = "Bad Request"
        case 401: reason = "Unauthorized"
        case 403: reason = "Forbidden"
        case 404: reason = "Not Found"
        case 409: reason = "Conflict"
        case 411: reason = "Length Required"
        case 413: reason = "Payload Too Large"
        case 415: reason = "Unsupported Media Type"
        case 422: reason = "Unprocessable Entity"
        case 431: reason = "Request Header Fields Too Large"
        case 503: reason = "Service Unavailable"
        default: reason = "Internal Server Error"
        }
        let header = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: application/json; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(data)
        connection.send(content: payload, completion: .contentProcessed { [weak self] _ in
            self?.cleanupAndClose(errorReason: failureReason)
        })
    }

    private func sendStatic(status: Int, contentType: String, body: Data) {
        guard !closed else { return }
        let header = "HTTP/1.1 \(status) OK\r\nContent-Type: \(contentType)\r\nCache-Control: no-store\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { [weak self] _ in
            self?.cleanupAndClose(errorReason: nil)
        })
    }

    private func sendBinary(status: Int, reason: String, contentType: String, extraHeaders: [String] = [], cacheControl: String = "no-store", body: Data, explicitLength: Int? = nil) {
        guard !closed else { return }
        let length = explicitLength ?? body.count
        var header = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(contentType)\r\nCache-Control: \(cacheControl)\r\n"
        for line in extraHeaders { header += line + "\r\n" }
        header += "Content-Length: \(length)\r\nConnection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { [weak self] _ in
            self?.cleanupAndClose(errorReason: nil)
        })
    }

    private func cleanupAndClose(errorReason: String?) {
        guard !closed else { return }
        closed = true
        idleTimer?.cancel()
        idleTimer = nil
        try? uploadFileHandle?.close()
        uploadFileHandle = nil
        try? downloadFileHandle?.close()
        downloadFileHandle = nil
        try? archiveEntryHandle?.close()
        archiveEntryHandle = nil
        try? previewFileHandle?.close()
        previewFileHandle = nil
        try? syncMediaFileHandle?.close()
        syncMediaFileHandle = nil
        if let temp = syncMediaTempURL {
            try? FileManager.default.removeItem(at: temp)
            syncMediaTempURL = nil
        }
        if let id = downloadItemId {
            delegate?.outgoingInterrupted(id: id, attempt: downloadAttempt, fileError: nil)
            downloadItemId = nil
        }
        if !archiveTrackedItemIDs.isEmpty {
            let pendingIDs = archiveTrackedItemIDs
            archiveTrackedItemIDs.removeAll()
            archivePlan = nil
            delegate?.outgoingBatchInterrupted(ids: pendingIDs, attempt: downloadAttempt, fileError: nil)
        }
        if let tempURL = uploadTempURL {
            try? FileManager.default.removeItem(at: tempURL)
            uploadTempURL = nil
        }
        if let transferId = activeTransferId {
            activeTransferId = nil
            delegate?.transferDidFail(id: transferId, reason: errorReason ?? "传输未完成")
        }
        connection.stateUpdateHandler = nil
        connection.cancel()
        onClose(identifier)
    }
}
