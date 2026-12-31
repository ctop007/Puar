import AppKit
import Foundation

/// 供后台 HTTP 服务线程安全读取与更新配对状态的同步桥接层，避免阻塞主线程。
final class TransferAuthBridge: TransferServerDelegate {
    /// 兼容网页端（1.5 秒轮询）与原生 iOS/Android 客户端（10 秒心跳）的在线判定宽限窗口，允许连续丢失 2 次心跳而不闪断。
    static let defaultOnlineTimeout: TimeInterval = 30

    private let lock = NSLock()
    private let onlineTimeout: TimeInterval
    private var config: TransferConfiguration
    private var outbox: [OutgoingTransferItem] = []
    private var attempts: [UUID: UUID] = [:]
    private var onlineSince: [UUID: Date] = [:]
    private var lastPersistedLastSeen: [UUID: Date] = [:]
    private var uploads: [UUID: (deviceID: UUID, key: TransferUploadKey?, cancel: () -> Void)] = [:]
    private var receipts: [TransferRecord]

    var onTrustedDevicesChanged: (() -> Void)?
    var onTransferStarted: ((ActiveTransfer) -> Void)?
    var onTransferProgress: ((UUID, Int64, Double) -> Void)?
    var onTransferFinished: ((UUID, TransferRecord) -> Void)?
    var onTransferFailed: ((UUID, String) -> Void)?
    var onPhoneHeartbeat: ((TransferTrustedDevice) -> Void)?
    var onOutgoingChanged: (() -> Void)?
    var onSharedTextReceived: ((String, TransferTrustedDevice, @escaping (Bool) -> Void) -> Void)?

    init(config: TransferConfiguration, onlineTimeout: TimeInterval = TransferAuthBridge.defaultOnlineTimeout) {
        self.config = config
        self.onlineTimeout = max(0.5, onlineTimeout)
        receipts = config.records.filter { $0.uploadKey != nil }
    }

    // 配对、撤销和队列操作始终读取锁内最新值，避免迟到的进度回调恢复已删除条目。
    func updateConfiguration(_ updated: TransferConfiguration) {
        lock.lock()
        let devices = config.trustedDevices
        config = updated
        config.trustedDevices = devices
        lock.unlock()
    }

    var devices: [TransferTrustedDevice] {
        lock.lock()
        defer { lock.unlock() }
        return config.trustedDevices
    }

    func revoke(_ ids: Set<UUID>) {
        lock.lock()
        let interrupted = uploads.filter { ids.contains($0.value.deviceID) }
        for id in interrupted.keys { uploads.removeValue(forKey: id) }
        config.trustedDevices.removeAll { ids.contains($0.id) }
        for id in ids {
            onlineSince.removeValue(forKey: id)
            lastPersistedLastSeen.removeValue(forKey: id)
        }
        for i in outbox.indices where outbox[i].status != .delivered {
            guard let recipient = outbox[i].recipientID, ids.contains(recipient) else { continue }
            attempts.removeValue(forKey: outbox[i].id)
            outbox[i].assign(to: nil)
        }
        lock.unlock()
        // 空闲连接也需主动关闭，不能等下一块内容抵达后才释放临时文件。
        for entry in interrupted.values { entry.cancel() }
    }

    func resetConnections() {
        lock.lock()
        defer { lock.unlock() }
        onlineSince.removeAll()
        lastPersistedLastSeen.removeAll()
        attempts.removeAll()
        uploads.removeAll()
        for i in outbox.indices where outbox[i].status == .sending {
            outbox[i].status = .waiting
            outbox[i].sentBytes = 0
        }
    }

    var onlineDevices: [TransferTrustedDevice] {
        lock.lock()
        defer { lock.unlock() }
        return onlineDevicesLocked()
    }

    private func onlineDevicesLocked(now: Date = Date()) -> [TransferTrustedDevice] {
        let cutoff = now.addingTimeInterval(-onlineTimeout)
        return config.trustedDevices.filter { (onlineSince[$0.id] ?? .distantPast) >= cutoff }
    }

    private func isDeviceOnlineLocked(_ id: UUID, now: Date = Date()) -> Bool {
        (onlineSince[id] ?? .distantPast) >= now.addingTimeInterval(-onlineTimeout)
    }

    /// 刷新受信任设备的在线租约：
    /// - `allowPromotion == true`：活跃业务请求（发件箱、同步、传输）可将离线设备标记为在线并续期；
    /// - `allowPromotion == false`：轻量探测（如 `/api/ping`）仅对已在线设备续期，避免离线探测误触发自动分配发件。
    func markDeviceActive(_ device: TransferTrustedDevice, allowPromotion: Bool) {
        let now = Date()
        lock.lock()
        guard config.trustedDevices.contains(where: { $0.id == device.id }) else {
            lock.unlock()
            return
        }
        let wasOnline = isDeviceOnlineLocked(device.id, now: now)
        guard allowPromotion || wasOnline else {
            lock.unlock()
            return
        }
        onlineSince[device.id] = now
        lock.unlock()
        if !wasOnline {
            onPhoneHeartbeat?(device)
        }
    }

    func disconnect(token: String) -> Bool {
        let now = Date()
        lock.lock()
        guard let index = config.trustedDevices.firstIndex(where: { $0.token == token }) else {
            lock.unlock()
            return false
        }
        config.trustedDevices[index].lastSeenAt = now
        let device = config.trustedDevices[index]
        lastPersistedLastSeen[device.id] = now
        onlineSince.removeValue(forKey: device.id)
        lock.unlock()
        onTrustedDevicesChanged?()
        onPhoneHeartbeat?(device)
        return true
    }

    // 在同一把锁内确定接收者并入队。每台手机独立下载、签收和重试。
    func enqueue(_ files: [OutgoingTransferItem]) -> (queue: [OutgoingTransferItem], assigned: Bool) {
        lock.lock()
        defer { lock.unlock() }
        let recipients = onlineDevicesLocked()
        let items = recipients.isEmpty ? files : files.flatMap { file in
            recipients.map { device in
                OutgoingTransferItem(fileName: file.fileName, filePath: file.filePath, size: file.size,
                                     recipientID: device.id, deliveredTo: device.name)
            }
        }
        outbox.insert(contentsOf: items, at: 0)
        return (outbox, !recipients.isEmpty)
    }

    var isTransferring: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !attempts.isEmpty || !uploads.isEmpty
    }

    var hasPendingTransfers: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !uploads.isEmpty || outbox.contains { $0.status != .delivered }
    }

    var outboxSnapshot: [OutgoingTransferItem] {
        lock.lock()
        defer { lock.unlock() }
        return outbox
    }

    @discardableResult
    func editOutbox(_ mutation: (inout [OutgoingTransferItem]) -> Void) -> [OutgoingTransferItem] {
        lock.lock()
        defer { lock.unlock() }
        mutation(&outbox)
        attempts = attempts.filter { id, _ in outbox.contains { $0.id == id && $0.status == .sending } }
        return outbox
    }

    // 菜单展开后，手机可能已开始下载或被移除。只更改用户点选时看到的那一批文件。
    func changeRecipient(to deviceID: UUID?, for items: [OutgoingTransferItem]) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let recipient = config.trustedDevices.first { $0.id == deviceID }
        guard !items.isEmpty, deviceID == nil || recipient != nil else { return false }
        let expected = Set(items.map(\.id))
        let indices = outbox.indices.filter { expected.contains(outbox[$0].id) }
        guard indices.count == items.count, indices.allSatisfy({ index in
            let entry = outbox[index]
            return (entry.status == .choosingRecipient || entry.status == .waiting) && attempts[entry.id] == nil
        }) else { return false }
        let current = Dictionary(uniqueKeysWithValues: indices.map { (outbox[$0].id, outbox[$0]) })
        guard items.allSatisfy({ current[$0.id] == $0 }) else { return false }
        for i in indices { outbox[i].assign(to: recipient) }
        return true
    }

    func serverSnapshot() -> TransferServerSnapshot {
        lock.lock()
        let current = config
        lock.unlock()
        let path = (current.saveDirectoryPath as NSString).expandingTildeInPath
        let directory = path.isEmpty ? TransferStore.defaultDownloadsURL : URL(fileURLWithPath: path, isDirectory: true)
        return TransferServerSnapshot(
            deviceId: current.deviceId,
            deviceName: current.deviceName,
            requirePasscode: current.requirePasscode,
            saveDirectory: directory
        )
    }

    func handlePairRequest(_ request: TransferPairRequest) -> Result<TransferTrustedDevice, TransferServerAuthError> {
        let clientId = request.clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawName = TransferTrustedDevice.cleanName(request.clientName)
        let clientName = rawName.isEmpty ? "手机设备" : rawName
        guard !clientId.isEmpty else {
            return .failure(.badRequest("缺少设备标识 clientId"))
        }

        lock.lock()
        let current = config
        let mode = request.mode.lowercased()
        let authorized: Result<Void, TransferServerAuthError>
        switch mode {
        case "qr":
            let code = request.qrCode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !code.isEmpty && code == current.qrPairCode {
                authorized = .success(())
            } else {
                authorized = .failure(.invalidQRCode)
            }
        case "passcode":
            if !current.requirePasscode {
                authorized = .success(())
            } else {
                let input = request.passcode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if input.isEmpty {
                    authorized = .failure(.passcodeRequired)
                } else if input == current.passcode {
                    authorized = .success(())
                } else {
                    authorized = .failure(.invalidPasscode)
                }
            }
        case "open":
            if !current.requirePasscode {
                authorized = .success(())
            } else {
                authorized = .failure(.passcodeRequired)
            }
        default:
            authorized = .failure(.badRequest("不支持的配对方式"))
        }

        switch authorized {
        case .failure(let error):
            lock.unlock()
            return .failure(error)
        case .success:
            let now = Date()
            var devices = config.trustedDevices
            let trusted: TransferTrustedDevice
            if let existingIndex = devices.firstIndex(where: { $0.clientId == clientId }) {
                var existing = devices[existingIndex]
                existing.name = clientName
                existing.lastSeenAt = now
                devices[existingIndex] = existing
                trusted = existing
            } else {
                let created = TransferTrustedDevice(
                    clientId: clientId,
                    name: clientName,
                    token: TransferTokenGenerator.randomHex(byteCount: 24),
                    pairedAt: now,
                    lastSeenAt: now
                )
                devices.insert(created, at: 0)
                trusted = created
            }
            config.trustedDevices = devices
            onlineSince[trusted.id] = now
            let refreshed = updateRecipientNameLocked(trusted)
            lock.unlock()
            onTrustedDevicesChanged?()
            onPhoneHeartbeat?(trusted)
            if refreshed { onOutgoingChanged?() }
            return .success(trusted)
        }
    }

    /// 名称仅随当前凭证更新。撤销配对后，晚到的请求不能给新配对的同名手机改名。
    func renameDevice(token: String, name: String) -> TransferTrustedDevice? {
        let cleaned = TransferTrustedDevice.cleanName(name)
        guard !cleaned.isEmpty else { return nil }
        lock.lock()
        guard let index = config.trustedDevices.firstIndex(where: { $0.token == token }) else {
            lock.unlock()
            return nil
        }
        let now = Date()
        config.trustedDevices[index].name = cleaned
        config.trustedDevices[index].lastSeenAt = now
        let device = config.trustedDevices[index]
        let refreshed = updateRecipientNameLocked(device)
        lock.unlock()
        onTrustedDevicesChanged?()
        onPhoneHeartbeat?(device)
        if refreshed { onOutgoingChanged?() }
        return device
    }

    /// 已收件的记录保留发送时的名称，未完成任务只更新展示名称，传输和进度不变。
    private func updateRecipientNameLocked(_ device: TransferTrustedDevice) -> Bool {
        var changed = false
        for index in outbox.indices where outbox[index].recipientID == device.id &&
            outbox[index].status != .delivered && outbox[index].deliveredTo != device.name {
            outbox[index].deliveredTo = device.name
            changed = true
        }
        return changed
    }

    func validateToken(_ token: String) -> TransferTrustedDevice? {
        let now = Date()
        lock.lock()
        guard let index = config.trustedDevices.firstIndex(where: { $0.token == token }) else {
            lock.unlock()
            return nil
        }
        var device = config.trustedDevices[index]
        let isOnline = isDeviceOnlineLocked(device.id, now: now)
        if now.timeIntervalSince(device.lastSeenAt) > 15 {
            device.lastSeenAt = now
            config.trustedDevices[index] = device
        }
        // 在线设备界面固定显示「已连接」，将磁盘持久化与列表通知节流至 60 秒一次，避免高频刷新列表与写盘。
        let persistInterval: TimeInterval = isOnline ? 60 : 15
        let shouldNotify = now.timeIntervalSince(lastPersistedLastSeen[device.id] ?? .distantPast) >= persistInterval
        if shouldNotify {
            lastPersistedLastSeen[device.id] = now
        }
        lock.unlock()
        if shouldNotify { onTrustedDevicesChanged?() }
        return device
    }

    func outboxItems(for device: TransferTrustedDevice) -> [OutgoingTransferItem] {
        let now = Date()
        lock.lock()
        guard config.trustedDevices.contains(where: { $0.id == device.id }) else { lock.unlock(); return [] }
        let wasOnline = isDeviceOnlineLocked(device.id, now: now)
        onlineSince[device.id] = now
        let items = outbox.filter { $0.isVisible(to: device) }
        lock.unlock()
        if !wasOnline {
            onPhoneHeartbeat?(device)
        }
        return items
    }

    func outboxDownloadTarget(id: UUID, for device: TransferTrustedDevice, attempt: UUID) -> OutgoingTransferItem? {
        lock.lock()
        guard config.trustedDevices.contains(where: { $0.id == device.id }),
              let index = outbox.firstIndex(where: { $0.id == id && $0.isVisible(to: device) }),
              attempts[id] == nil else {
            lock.unlock()
            return nil
        }
        // 一个文件同一时间只有一个下载者。中断重试时旧连接的回调不能改写新进度。
        attempts[id] = attempt
        outbox[index].assign(to: device)
        outbox[index].status = .sending
        let item = outbox[index]
        lock.unlock()
        onOutgoingChanged?()
        return item
    }

    /// 供图片缩略图与音画预览只读访问，不改动发件箱状态与下载归属。
    func outboxPreviewTarget(id: UUID, for device: TransferTrustedDevice) -> OutgoingTransferItem? {
        lock.lock()
        defer { lock.unlock() }
        guard config.trustedDevices.contains(where: { $0.id == device.id }) else { return nil }
        return outbox.first(where: { $0.id == id && $0.isVisible(to: device) })
    }

    /// 原子锁定同一设备的一批待发文件用于流式归档打包下载，避免多文件并发下载产生名称错配。
    func outboxArchiveTargets(ids: [UUID]?, for device: TransferTrustedDevice, attempt: UUID) -> [OutgoingTransferItem] {
        lock.lock()
        guard config.trustedDevices.contains(where: { $0.id == device.id }) else {
            lock.unlock()
            return []
        }

        var selectedIndices: [Int] = []
        if let ids, !ids.isEmpty {
            var seen = Set<UUID>()
            for id in ids where seen.insert(id).inserted {
                guard let index = outbox.firstIndex(where: { $0.id == id && $0.isVisible(to: device) }),
                      outbox[index].status != .sending,
                      attempts[id] == nil else { continue }
                selectedIndices.append(index)
            }
        } else {
            // 未指定具体编号时优先打包尚未下载的等待项，若均已下载过则允许重新打包全部可见项。
            let waitingIndices = outbox.indices.filter {
                outbox[$0].isVisible(to: device) && outbox[$0].status == .waiting && attempts[outbox[$0].id] == nil
            }
            if !waitingIndices.isEmpty {
                selectedIndices = waitingIndices
            } else {
                selectedIndices = outbox.indices.filter {
                    outbox[$0].isVisible(to: device) && outbox[$0].status != .sending && attempts[outbox[$0].id] == nil
                }
            }
        }

        guard !selectedIndices.isEmpty else {
            lock.unlock()
            return []
        }

        var lockedItems: [OutgoingTransferItem] = []
        lockedItems.reserveCapacity(selectedIndices.count)
        for index in selectedIndices {
            let itemID = outbox[index].id
            attempts[itemID] = attempt
            outbox[index].assign(to: device)
            outbox[index].status = .sending
            lockedItems.append(outbox[index])
        }
        lock.unlock()
        onOutgoingChanged?()
        return lockedItems
    }

    func isSending(id: UUID, attempt: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return attempts[id] == attempt
    }

    func outgoingDidProgress(id: UUID, attempt: UUID, sentBytes: Int64) {
        lock.lock()
        guard attempts[id] == attempt, let index = outbox.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return
        }
        let complete = sentBytes == outbox[index].size
        outbox[index].sentBytes = sentBytes
        if let recipientID = outbox[index].recipientID {
            onlineSince[recipientID] = Date()
        }
        if complete {
            attempts.removeValue(forKey: id)
            outbox[index].status = .awaitingReceipt
        }
        lock.unlock()
        onOutgoingChanged?()
    }

    /// 打包下载流式传输期间更新单文件已发字节，不提前标记为待签收，确保整包完整送出后统一流转。
    func outgoingBatchDidProgress(id: UUID, attempt: UUID, sentBytes: Int64) {
        lock.lock()
        guard attempts[id] == attempt, let index = outbox.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return
        }
        let ceiling = max(0, outbox[index].size - 1)
        outbox[index].sentBytes = min(max(0, sentBytes), ceiling)
        if let recipientID = outbox[index].recipientID {
            onlineSince[recipientID] = Date()
        }
        lock.unlock()
        onOutgoingChanged?()
    }

    /// 归档压缩包末尾索引完整送出后，将整批文件统一推进为等待用户确认收件。
    func outgoingBatchDidFinish(ids: [UUID], attempt: UUID) {
        lock.lock()
        var changed = false
        for id in ids {
            guard attempts[id] == attempt, let index = outbox.firstIndex(where: { $0.id == id }) else { continue }
            attempts.removeValue(forKey: id)
            outbox[index].sentBytes = outbox[index].size
            outbox[index].status = .awaitingReceipt
            changed = true
        }
        lock.unlock()
        if changed { onOutgoingChanged?() }
    }

    /// 打包下载中途中断时，将整批仍由当前连接持有的文件统一回退为等待重下状态。
    func outgoingBatchInterrupted(ids: [UUID], attempt: UUID, fileError: String?) {
        lock.lock()
        var changed = false
        for id in ids {
            guard attempts[id] == attempt, let index = outbox.firstIndex(where: { $0.id == id }) else { continue }
            attempts.removeValue(forKey: id)
            outbox[index].sentBytes = 0
            outbox[index].status = fileError == nil ? .waiting : .failed
            outbox[index].failureMessage = fileError ?? "连接中断，可在手机上重试"
            changed = true
        }
        lock.unlock()
        if changed { onOutgoingChanged?() }
    }

    func outgoingInterrupted(id: UUID, attempt: UUID, fileError: String?) {
        lock.lock()
        guard attempts[id] == attempt, let index = outbox.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return
        }
        attempts.removeValue(forKey: id)
        outbox[index].sentBytes = 0
        outbox[index].status = fileError == nil ? .waiting : .failed
        outbox[index].failureMessage = fileError ?? "连接中断，可在手机上重试"
        lock.unlock()
        onOutgoingChanged?()
    }

    func outgoingDidAck(id: UUID, by device: TransferTrustedDevice) -> Bool {
        lock.lock()
        guard let index = outbox.firstIndex(where: { $0.id == id }),
              outbox[index].recipientID == device.id,
              outbox[index].status == .awaitingReceipt || outbox[index].status == .delivered else {
            lock.unlock()
            return false
        }
        if outbox[index].status == .delivered {
            lock.unlock()
            return true
        }
        outbox[index].status = .delivered
        outbox[index].deliveredTo = config.trustedDevices.first(where: { $0.id == device.id })?.name ?? device.name
        lock.unlock()
        onOutgoingChanged?()
        return true
    }

    func clearReceipts() {
        lock.lock()
        receipts.removeAll()
        lock.unlock()
    }

    // 查询回执和开始传输走相同的检查。相同请求同时到达时，只能有一个任务获得写入权。
    func uploadDecision(for device: TransferTrustedDevice, key: TransferUploadKey?, bytes: Int64,
                        start transfer: ActiveTransfer?, cancel: @escaping () -> Void) -> TransferUploadDecision {
        lock.lock()
        guard config.trustedDevices.contains(where: { $0.id == device.id }), key == nil || key?.deviceID == device.id else {
            lock.unlock()
            return .revoked
        }
        if let key {
            if let record = receipts.first(where: { $0.uploadKey?.matchesRequest(key) == true }) {
                lock.unlock()
                return record.uploadKey == key && record.size == bytes ? .saved(record) : .changed
            }
            if uploads.values.contains(where: { $0.key?.matchesRequest(key) == true }) {
                lock.unlock()
                return .inProgress
            }
        }
        if let transfer { uploads[transfer.id] = (device.id, key, cancel) }
        lock.unlock()
        if let transfer { onTransferStarted?(transfer) }
        return .available
    }

    func isReceiving(_ id: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return uploads[id] != nil
    }

    func transferDidProgress(id: UUID, receivedBytes: Int64, bytesPerSecond: Double) {
        lock.lock()
        if let deviceID = uploads[id]?.deviceID {
            onlineSince[deviceID] = Date()
        }
        lock.unlock()
        onTransferProgress?(id, receivedBytes, bytesPerSecond)
    }

    func transferDidFinish(id: UUID, record: TransferRecord) {
        lock.lock()
        uploads.removeValue(forKey: id)
        if record.uploadKey != nil {
            receipts.insert(record, at: 0)
            if receipts.count > 100 { receipts.removeLast() }
        }
        lock.unlock()
        onTransferFinished?(id, record)
    }

    func transferDidFail(id: UUID, reason: String) {
        lock.lock()
        uploads.removeValue(forKey: id)
        lock.unlock()
        onTransferFailed?(id, reason)
    }

    func didReceiveSharedText(_ text: String, from device: TransferTrustedDevice, completion: @escaping (Bool) -> Void) {
        guard let onSharedTextReceived else { completion(false); return }
        onSharedTextReceived(text, device, completion)
    }
}

/// 局域网快传主控制器，协调服务启停、二维码生成、设备信任管理与接收历史。
@MainActor
final class TransferController: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var starting = false
    @Published private(set) var actualPort: UInt16 = TransferProtocol.defaultHTTPPort
    @Published private(set) var interfaces: [LocalNetworkInterface] = []
    @Published private(set) var deviceId: String
    @Published var deviceName: String
    @Published var passcode: String
    @Published var requirePasscode: Bool
    @Published var saveDirectoryPath: String
    @Published var autoStart: Bool
    @Published private(set) var qrPairCode: String
    @Published private(set) var trustedDevices: [TransferTrustedDevice]
    @Published private(set) var records: [TransferRecord]
    @Published private(set) var activeTransfers: [ActiveTransfer] = []
    @Published private(set) var outgoingTransfers: [OutgoingTransferItem] = []
    @Published private(set) var activePhones: [TransferTrustedDevice] = []
    var connectedNames: String { activePhones.map { $0.displayName(among: trustedDevices) }.joined(separator: "、") }
    var activePhoneName: String? { activePhones.count == 1 ? activePhones[0].displayName(among: trustedDevices) : nil }
    @Published private(set) var qrImage: NSImage?
    @Published private(set) var qrPayloadString: String = ""
    @Published var statusMessage: String = "" {
        didSet { if !statusMessage.isEmpty && !errorMessage.isEmpty { errorMessage = "" } }
    }
    @Published var errorMessage: String = "" {
        didSet { if !errorMessage.isEmpty && !statusMessage.isEmpty { statusMessage = "" } }
    }

    var onRunningStateChange: ((Bool) -> Void)?

    private(set) var lastBatchAssigned = false
    var hasActiveConnectedPhone: Bool { !bridge.onlineDevices.isEmpty }
    var hasTransfersInProgress: Bool { bridge.isTransferring }
    var hasPendingTransfers: Bool { bridge.hasPendingTransfers }
    var needsRecipientSelection: Bool { outgoingTransfers.contains { $0.status == .choosingRecipient } }

    private let store: TransferStore
    private let server: TransferHTTPServer
    private let discovery: TransferDiscoveryService
    private let bridge: TransferAuthBridge
    private let enableDiscovery: Bool
    private let onlineTimeout: TimeInterval
    private var config: TransferConfiguration
    private let pasteboard: NSPasteboard
    private var serviceID = UUID()
    private var heartbeatWatchdog: Timer?

    var primaryAddress: String {
        interfaces.first?.address ?? "127.0.0.1"
    }

    var localAddresses: [String] {
        interfaces.map(\.address)
    }

    /// 供手机浏览器或桌面浏览器直接访问的局域网 H5 网页版快传地址。
    var webAccessURL: String {
        "http://\(primaryAddress):\(actualPort)"
    }

    /// 基于系统 Bonjour / mDNS 的 .local 局域网易记地址（iOS 与 macOS Safari 可零配置直达）。
    var bonjourAccessURL: String? {
        let host = ProcessInfo.processInfo.hostName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, host != "localhost" else { return nil }
        let normalized = host.hasSuffix(".local") ? host : host + ".local"
        return "http://\(normalized):\(actualPort)"
    }

    var saveDirectoryDisplay: String {
        (saveDirectoryPath as NSString).abbreviatingWithTildeInPath
    }

    var saveDirectoryURL: URL {
        let expanded = (saveDirectoryPath as NSString).expandingTildeInPath
        return expanded.isEmpty ? TransferStore.defaultDownloadsURL : URL(fileURLWithPath: expanded, isDirectory: true)
    }

    init(store: TransferStore = TransferStore(),
         discoveryPort: UInt16 = TransferProtocol.discoveryUDPPort,
         enableDiscovery: Bool = true,
         loopbackOnly: Bool = false,
         onlineTimeout: TimeInterval = TransferAuthBridge.defaultOnlineTimeout,
         pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        self.store = store
        self.enableDiscovery = enableDiscovery && !loopbackOnly
        self.onlineTimeout = max(0.5, onlineTimeout)
        let loaded = store.load()
        self.config = loaded
        self.deviceId = loaded.deviceId
        self.deviceName = loaded.deviceName
        self.passcode = loaded.passcode
        self.requirePasscode = loaded.requirePasscode
        self.saveDirectoryPath = loaded.saveDirectoryPath
        self.autoStart = loaded.autoStart
        self.qrPairCode = loaded.qrPairCode
        self.trustedDevices = loaded.trustedDevices
        self.records = loaded.records
        self.actualPort = loaded.preferredPort

        self.server = TransferHTTPServer(loopbackOnly: loopbackOnly)
        self.discovery = TransferDiscoveryService(udpPort: discoveryPort)
        self.bridge = TransferAuthBridge(config: loaded, onlineTimeout: self.onlineTimeout)
        self.server.delegate = bridge

        wireBridgeCallbacks()
        refreshNetworkInterfaces(updateDiscovery: false)
    }

    /// 供应用启动时检查是否需要自动启动快传服务。
    static func savedAutoStartEnabled(store: TransferStore = TransferStore()) -> Bool {
        store.load().autoStart
    }

    /// 启动局域网接收与自动发现服务。
    func start() {
        guard !running && !starting else { return }
        let requestedID = UUID()
        serviceID = requestedID
        starting = true
        errorMessage = ""
        statusMessage = ""
        refreshNetworkInterfaces(updateDiscovery: false)

        let preferred = config.preferredPort
        server.start(preferredPort: preferred) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.serviceID == requestedID else { return }
                self.starting = false
                switch result {
                case .success(let port):
                    self.actualPort = port
                    self.running = true
                    self.onRunningStateChange?(true)
                    self.rebuildQRCode()
                    self.startOrUpdateDiscovery()
                    AppLog.info("Transfer", "局域网快传服务已启动",
                                metadata: ["port": String(port), "hosts": self.localAddresses.joined(separator: ",")])
                case .failure(let error):
                    self.running = false
                    self.onRunningStateChange?(false)
                    self.errorMessage = "启动接收服务失败：\(error.localizedDescription)"
                    AppLog.warn("Transfer", "启动局域网快传失败", metadata: ["error": error.localizedDescription])
                }
            }
        }
    }

    /// 停止服务并释放端口与广播套接字。
    func stop() {
        let wasRunning = running || starting
        starting = false
        running = false
        heartbeatWatchdog?.invalidate()
        heartbeatWatchdog = nil
        serviceID = UUID()
        activePhones = []
        qrImage = nil
        qrPayloadString = ""
        discovery.stop()
        server.stop()
        bridge.resetConnections()
        outgoingTransfers = bridge.outboxSnapshot
        activeTransfers.removeAll()
        statusMessage = ""
        if wasRunning {
            onRunningStateChange?(false)
            AppLog.info("Transfer", "局域网快传服务已停止")
        }
    }

    /// 将电脑端文件加入发往手机的队列，并自动确保服务已开启。
    @discardableResult
    func enqueueOutgoingFiles(_ urls: [URL]) -> Int {
        lastBatchAssigned = false
        var added: [OutgoingTransferItem] = []
        var paths = Set<String>()
        for url in urls where url.isFileURL && paths.insert(url.standardizedFileURL.path).inserted {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true, let size = values.fileSize,
                  FileManager.default.isReadableFile(atPath: url.path) else { continue }
            added.append(OutgoingTransferItem(fileName: url.lastPathComponent, filePath: url.path, size: Int64(size)))
        }
        guard !added.isEmpty else {
            errorMessage = "没有可发送的文件，请选择可读取的普通文件。"
            return 0
        }
        // 同一批次多选或拖入的文件按自然文件名排序，避免系统枚举顺序杂乱导致手机端列表混乱。
        if added.count > 1 {
            added.sort { lhs, rhs in
                let compare = lhs.fileName.localizedStandardCompare(rhs.fileName)
                if compare != .orderedSame { return compare == .orderedAscending }
                return lhs.filePath.localizedStandardCompare(rhs.filePath) == .orderedAscending
            }
        }
        let batch = bridge.enqueue(added)
        lastBatchAssigned = batch.assigned
        outgoingTransfers = batch.queue
        refreshActivePhones()
        if !running && !starting { start() }
        if added.count < urls.count {
            errorMessage = "已加入 \(added.count) 个文件，跳过 \(urls.count - added.count) 项重复、文件夹或不可读取的项目。"
        } else {
            errorMessage = ""
            statusMessage = ""
        }
        return added.count
    }

    func chooseRecipient(_ device: TransferTrustedDevice?, for items: [OutgoingTransferItem]? = nil) {
        let selected = items ?? outgoingTransfers.filter { $0.status == .choosingRecipient }
        let changed = bridge.changeRecipient(to: device?.id, for: selected)
        outgoingTransfers = bridge.outboxSnapshot
        guard changed else {
            errorMessage = "设备或文件状态已变化，请重新选择。"
            return
        }
        errorMessage = ""
        if device != nil && !running && !starting { start() }
    }

    func retryOutgoingItem(_ item: OutgoingTransferItem) {
        guard item.status == .failed else { return }
        let file = item.fileURL
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize,
              FileManager.default.isReadableFile(atPath: file.path) else {
            errorMessage = "无法读取「\(item.fileName)」，请重新选择文件。"
            return
        }
        // 为重选的文件生成新的编号，手机端不会沿用之前失败的下载任务。
        outgoingTransfers = bridge.editOutbox { entries in
            guard let i = entries.firstIndex(where: { $0.id == item.id && $0.status == .failed }) else { return }
            entries[i] = OutgoingTransferItem(fileName: item.fileName, filePath: item.filePath, size: Int64(size),
                                              recipientID: item.recipientID, deliveredTo: item.deliveredTo)
        }
        errorMessage = ""
        if !running && !starting { start() }
    }

    func makeSendFilesOpenPanel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.title = "选择要发送到手机的文件"
        panel.prompt = "发送"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        return panel
    }

    func chooseFilesToSendToPhone() {
        let panel = makeSendFilesOpenPanel()
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        _ = enqueueOutgoingFiles(panel.urls)
    }

    /// 将当前系统剪贴板中的文件、截图图片或文字一键投递到手机发件队列。
    @discardableResult
    func sendPasteboardToPhone() -> Int {
        if let fileURLs = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !fileURLs.isEmpty {
            let count = enqueueOutgoingFiles(fileURLs)
            if count > 0 {
                statusMessage = "已将剪贴板中的 \(count) 个文件加入快传队列。"
            }
            return count
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PuarTransferPasteboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        if let image = NSImage(pasteboard: pasteboard),
           let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let pngData = rep.representation(using: .png, properties: [:]) {
            let target = TransferFilenameResolver.uniqueURL(in: stagingDir, rawFileName: "剪贴板图片-\(stamp).png")
            do {
                try pngData.write(to: target, options: .atomic)
                let count = enqueueOutgoingFiles([target])
                if count > 0 {
                    statusMessage = "已将剪贴板图片加入发往手机队列。"
                }
                return count
            } catch {
                errorMessage = "无法暂存剪贴板图片，请重试。"
                return 0
            }
        }

        if let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            let target = TransferFilenameResolver.uniqueURL(in: stagingDir, rawFileName: "剪贴板文本-\(stamp).txt")
            do {
                try Data(text.utf8).write(to: target, options: .atomic)
                let count = enqueueOutgoingFiles([target])
                if count > 0 {
                    statusMessage = "已将剪贴板文字打包发往手机。"
                }
                return count
            } catch {
                errorMessage = "无法暂存剪贴板文字，请重试。"
                return 0
            }
        }

        errorMessage = "当前剪贴板中没有可发送的文件、图片或文字。"
        return 0
    }

    func removeOutgoingItem(_ item: OutgoingTransferItem) {
        outgoingTransfers = bridge.editOutbox { $0.removeAll { $0.id == item.id } }
    }

    func clearDeliveredOutgoing() {
        outgoingTransfers = bridge.editOutbox { $0.removeAll { $0.status == .delivered } }
    }

    func toggle() {
        if running || starting { stop() } else { start() }
    }

    /// 刷新本机局域网网卡地址，并在服务运行中实时更新二维码与 UDP 广播。
    func refreshNetwork() {
        refreshNetworkInterfaces(updateDiscovery: running)
    }

    func networkPathChanged() {
        guard enableDiscovery, running else { return }
        let current = LocalNetworkInterface.currentLANInterfaces()
        guard current != interfaces else { return }
        interfaces = current
        rebuildQRCode()
        startOrUpdateDiscovery()
    }

    func updateDeviceName(_ rawName: String) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let limited = String(trimmed.prefix(40))
        guard limited != deviceName else { return }
        deviceName = limited
        config.deviceName = limited
        persistAndSync()
    }

    func updatePasscode(_ rawPasscode: String) {
        let trimmed = rawPasscode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4 && trimmed.count <= 16 else {
            errorMessage = "连接密码长度需在 4 至 16 位之间。"
            return
        }
        errorMessage = ""
        passcode = trimmed
        config.passcode = trimmed
        persistAndSync()
        statusMessage = "已更新连接密码。"
    }

    func regeneratePasscode() {
        errorMessage = ""
        let next = TransferTokenGenerator.numericPasscode(length: 6)
        passcode = next
        config.passcode = next
        persistAndSync()
        statusMessage = "已生成新的 6 位连接密码。"
    }

    func updateRequirePasscode(_ required: Bool) {
        guard requirePasscode != required else { return }
        requirePasscode = required
        config.requirePasscode = required
        if required && passcode.trimmingCharacters(in: .whitespacesAndNewlines).count < 4 {
            let next = TransferTokenGenerator.numericPasscode(length: 6)
            passcode = next
            config.passcode = next
        }
        persistAndSync()
    }

    func regenerateQRCode() {
        let next = TransferTokenGenerator.randomHex(byteCount: 16)
        qrPairCode = next
        config.qrPairCode = next
        persistAndSync()
        statusMessage = "已刷新配对二维码，旧二维码立即失效。"
    }

    func updateAutoStart(_ enabled: Bool) {
        guard autoStart != enabled else { return }
        autoStart = enabled
        config.autoStart = enabled
        persistAndSync(rebuildQR: false)
    }

    func makeSaveDirectoryOpenPanel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.title = "选择快传文件保存目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = saveDirectoryURL
        return panel
    }

    func applySaveDirectory(_ selected: URL) {
        saveDirectoryPath = selected.path
        config.saveDirectoryPath = selected.path
        persistAndSync(rebuildQR: false)
        statusMessage = "保存目录已更新为 \((selected.path as NSString).abbreviatingWithTildeInPath)"
    }

    func chooseSaveDirectory() {
        let panel = makeSaveDirectoryOpenPanel()
        guard panel.runModal() == .OK, let selected = panel.url else { return }
        applySaveDirectory(selected)
    }

    func resetSaveDirectory() {
        let downloads = TransferStore.defaultDownloadsURL.path
        saveDirectoryPath = downloads
        config.saveDirectoryPath = downloads
        persistAndSync(rebuildQR: false)
        statusMessage = "已恢复默认下载目录。"
    }

    func openSaveDirectory() {
        let url = saveDirectoryURL
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            if !NSWorkspace.shared.open(url) { errorMessage = "无法打开保存位置，请更改目录。" }
        } catch {
            errorMessage = "无法访问保存位置，请更改目录。"
        }
    }

    func revealInFinder(_ record: TransferRecord) {
        if record.existsOnDisk {
            NSWorkspace.shared.activateFileViewerSelecting([record.fileURL])
        } else {
            errorMessage = "原文件已移动或删除。"
        }
    }

    func openFile(_ record: TransferRecord) {
        if record.existsOnDisk {
            if !NSWorkspace.shared.open(record.fileURL) { errorMessage = "无法打开文件，请在访达中选择打开方式。" }
        } else {
            errorMessage = "原文件已移动或删除。"
        }
    }

    func removeTrustedDevice(_ device: TransferTrustedDevice) {
        revokeDevices([device.id])
        statusMessage = "已移除信任设备「\(device.name)」。"
    }

    func clearTrustedDevices() {
        guard !trustedDevices.isEmpty else { return }
        revokeDevices(Set(bridge.devices.map(\.id)))
        statusMessage = "已清空全部已信任设备。"
    }

    private func revokeDevices(_ ids: Set<UUID>) {
        bridge.revoke(ids)
        syncTrustedDevices()
        refreshActivePhones()
        outgoingTransfers = bridge.outboxSnapshot
    }

    func clearRecords() {
        guard !records.isEmpty else { return }
        records.removeAll()
        bridge.clearReceipts()
        config.records = []
        store.save(config)
    }

    func copyConnectionAddress() {
        let text = "\(primaryAddress):\(actualPort)"
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        statusMessage = "已复制连接地址 \(text)"
    }

    func copyWebAccessURL() {
        let text = webAccessURL
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        statusMessage = "已复制网页快传地址 \(text)"
    }

    func openWebPreview() {
        guard let url = URL(string: webAccessURL) else { return }
        NSWorkspace.shared.open(url)
    }

    func copyPasscode() {
        pasteboard.clearContents()
        pasteboard.setString(passcode, forType: .string)
        statusMessage = "已复制连接密码。"
    }

    func shutdown() {
        stop()
    }

    private func wireBridgeCallbacks() {
        bridge.onTrustedDevicesChanged = { [weak self] in
            Task { @MainActor [weak self] in self?.syncTrustedDevices() }
        }
        bridge.onTransferStarted = { [weak self] transfer in
            Task { @MainActor [weak self] in
                guard let self, self.running, self.bridge.isReceiving(transfer.id) else { return }
                self.activeTransfers.insert(transfer, at: 0)
            }
        }
        bridge.onTransferProgress = { [weak self] id, receivedBytes, speed in
            Task { @MainActor [weak self] in
                guard let self, let index = self.activeTransfers.firstIndex(where: { $0.id == id }) else { return }
                self.activeTransfers[index].receivedBytes = receivedBytes
                self.activeTransfers[index].bytesPerSecond = speed
            }
        }
        bridge.onTransferFinished = { [weak self] id, record in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.activeTransfers.removeAll { $0.id == id }
                self.records.insert(record, at: 0)
                if self.records.count > 100 {
                    self.records = Array(self.records.prefix(100))
                }
                self.config.records = self.records
                self.store.save(self.config)
                self.errorMessage = ""
                self.statusMessage = ""
                AppLog.info("Transfer", "文件接收完成", metadata: [
                    "file": record.fileName,
                    "size": String(record.size),
                    "sender": record.senderName
                ])
            }
        }
        bridge.onTransferFailed = { [weak self] id, reason in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let index = self.activeTransfers.firstIndex(where: { $0.id == id }) else { return }
                self.activeTransfers.remove(at: index)
                if self.running && reason != "已移除设备信任" { self.errorMessage = "接收中断：\(reason)" }
            }
        }
        bridge.onPhoneHeartbeat = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.running else { return }
                self.refreshActivePhones()
                self.ensureHeartbeatWatchdog()
            }
        }
        bridge.onOutgoingChanged = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let latest = self.bridge.outboxSnapshot
                if latest != self.outgoingTransfers { self.outgoingTransfers = latest }
            }
        }
        bridge.onSharedTextReceived = { [weak self] text, device, completion in
            Task { @MainActor [weak self] in
                guard let self, self.running, self.bridge.devices.contains(where: { $0.id == device.id }) else {
                    completion(false)
                    return
                }
                self.pasteboard.clearContents()
                let copied = self.pasteboard.setString(text, forType: .string)
                completion(copied)
                guard copied else { self.errorMessage = "无法写入剪贴板，请重试。"; return }
                self.statusMessage = "已将「\(device.name)」发来的文字复制到剪贴板。"
                AppLog.info("Transfer", "已接收手机快传文字", metadata: ["sender": device.name, "length": String(text.count)])
            }
        }
    }

    private func syncTrustedDevices() {
        let latest = bridge.devices
        guard latest != trustedDevices else { return }
        trustedDevices = latest
        config.trustedDevices = latest
        refreshActivePhones()
        store.save(config)
    }

    private func refreshActivePhones() {
        let previousIDs = Set(activePhones.map(\.id))
        let latest = bridge.onlineDevices
        if latest != activePhones {
            activePhones = latest
            let currentIDs = Set(latest.map(\.id))
            // 若有设备刚离线，同步刷新最近连接时间以便界面展示准确。
            if !previousIDs.subtracting(currentIDs).isEmpty {
                syncTrustedDevices()
            }
        }
    }

    private func ensureHeartbeatWatchdog() {
        guard heartbeatWatchdog == nil else { return }
        let checkInterval = min(2.0, max(0.25, onlineTimeout / 4.0))
        heartbeatWatchdog = Timer.scheduledTimer(withTimeInterval: checkInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshActivePhones()
                if self.activePhones.isEmpty {
                    self.heartbeatWatchdog?.invalidate()
                    self.heartbeatWatchdog = nil
                }
            }
        }
    }

    private func refreshNetworkInterfaces(updateDiscovery: Bool) {
        let found = LocalNetworkInterface.currentLANInterfaces()
        interfaces = found
        rebuildQRCode()
        if updateDiscovery && running {
            startOrUpdateDiscovery()
        }
    }

    private func persistAndSync(rebuildQR: Bool = true) {
        store.save(config)
        bridge.updateConfiguration(config)
        if rebuildQR { rebuildQRCode() }
        if running { startOrUpdateDiscovery() }
    }

    private func rebuildQRCode() {
        let hosts = localAddresses
        guard running, !hosts.isEmpty else {
            qrPayloadString = ""
            qrImage = nil
            return
        }
        let uri = TransferQRCode.webPairingURL(
            deviceId: deviceId,
            deviceName: deviceName,
            hosts: hosts,
            port: actualPort,
            qrPairCode: qrPairCode
        )
        if uri != qrPayloadString || qrImage == nil {
            qrPayloadString = uri
            qrImage = TransferQRCode.makeImage(from: uri, size: 220)
        }
    }

    /// 在系统或显示器休眠时暂停周期性 UDP 发现广播，减少后台无意义网络发包。
    func setDiscoveryPaused(_ paused: Bool) {
        discovery.setPaused(paused)
    }

    private func startOrUpdateDiscovery() {
        guard enableDiscovery else { return }
        let hosts = localAddresses
        let primary = hosts.first ?? "127.0.0.1"
        let payload = TransferAnnouncePayload(
            type: TransferProtocol.announceType,
            v: TransferProtocol.version,
            deviceId: deviceId,
            deviceName: deviceName,
            host: primary,
            hosts: hosts.isEmpty ? [primary] : hosts,
            port: actualPort,
            requiresPasscode: requirePasscode
        )
        server.updateBonjour(hosts.isEmpty ? nil : payload)
        let broadcasts = interfaces.compactMap(\.broadcast) + ["255.255.255.255"]
        discovery.start(payload: payload, broadcastAddresses: broadcasts)
    }
}
