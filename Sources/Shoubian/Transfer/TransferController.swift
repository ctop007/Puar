import AppKit
import Foundation

/// 供后台 HTTP 服务线程安全读取与更新配对状态的同步桥接层，避免阻塞主线程。
private final class TransferAuthBridge: TransferServerDelegate {
    private let lock = NSLock()
    private var config: TransferConfiguration
    private var outbox: [OutgoingTransferItem] = []

    var onTrustedDevicesChanged: (([TransferTrustedDevice]) -> Void)?
    var onTransferStarted: ((ActiveTransfer) -> Void)?
    var onTransferProgress: ((UUID, Int64, Double) -> Void)?
    var onTransferFinished: ((UUID, TransferRecord) -> Void)?
    var onTransferFailed: ((UUID, String) -> Void)?
    var onPhoneHeartbeat: ((TransferTrustedDevice) -> Void)?
    var onOutgoingChanged: (([OutgoingTransferItem]) -> Void)?
    var onSharedTextReceived: ((String, TransferTrustedDevice) -> Void)?

    init(config: TransferConfiguration) {
        self.config = config
    }

    func updateConfiguration(_ updated: TransferConfiguration) {
        lock.lock()
        config = updated
        lock.unlock()
    }

    func updateOutbox(_ items: [OutgoingTransferItem]) {
        lock.lock()
        outbox = items
        lock.unlock()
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
        let rawName = request.clientName.trimmingCharacters(in: .whitespacesAndNewlines)
        let clientName = rawName.isEmpty ? "手机设备" : String(rawName.prefix(48))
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
            if !current.requirePasscode || current.passcode.isEmpty {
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
            if !current.requirePasscode || current.passcode.isEmpty {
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
            lock.unlock()
            onTrustedDevicesChanged?(devices)
            return .success(trusted)
        }
    }

    func validateToken(_ token: String) -> TransferTrustedDevice? {
        lock.lock()
        guard let index = config.trustedDevices.firstIndex(where: { $0.token == token }) else {
            lock.unlock()
            return nil
        }
        var device = config.trustedDevices[index]
        let shouldTouch = Date().timeIntervalSince(device.lastSeenAt) > 15
        if shouldTouch {
            device.lastSeenAt = Date()
            config.trustedDevices[index] = device
        }
        let updatedDevices = shouldTouch ? config.trustedDevices : nil
        lock.unlock()
        if let updatedDevices {
            onTrustedDevicesChanged?(updatedDevices)
        }
        onPhoneHeartbeat?(device)
        return device
    }

    func outboxItems(for device: TransferTrustedDevice) -> [OutgoingTransferItem] {
        onPhoneHeartbeat?(device)
        lock.lock()
        let pending = outbox.filter { $0.status == .waiting || $0.status == .sending }
        lock.unlock()
        return pending
    }

    func outboxDownloadTarget(id: UUID, for device: TransferTrustedDevice) -> OutgoingTransferItem? {
        onPhoneHeartbeat?(device)
        lock.lock()
        guard let index = outbox.firstIndex(where: { $0.id == id && ($0.status == .waiting || $0.status == .sending) }) else {
            lock.unlock()
            return nil
        }
        outbox[index].status = .sending
        let item = outbox[index]
        let snapshot = outbox
        lock.unlock()
        onOutgoingChanged?(snapshot)
        return item
    }

    func outgoingDidProgress(id: UUID, sentBytes: Int64) {
        lock.lock()
        guard let index = outbox.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return
        }
        outbox[index].sentBytes = sentBytes
        if outbox[index].status == .waiting {
            outbox[index].status = .sending
        }
        let snapshot = outbox
        lock.unlock()
        onOutgoingChanged?(snapshot)
    }

    func outgoingDidAck(id: UUID, by device: TransferTrustedDevice) -> Bool {
        onPhoneHeartbeat?(device)
        lock.lock()
        guard let index = outbox.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return false
        }
        outbox[index].status = .delivered
        outbox[index].sentBytes = outbox[index].size
        outbox[index].deliveredTo = device.name
        let snapshot = outbox
        lock.unlock()
        onOutgoingChanged?(snapshot)
        return true
    }

    func transferDidStart(_ transfer: ActiveTransfer) {
        onTransferStarted?(transfer)
    }

    func transferDidProgress(id: UUID, receivedBytes: Int64, bytesPerSecond: Double) {
        onTransferProgress?(id, receivedBytes, bytesPerSecond)
    }

    func transferDidFinish(id: UUID, record: TransferRecord) {
        onTransferFinished?(id, record)
    }

    func transferDidFail(id: UUID, reason: String) {
        onTransferFailed?(id, reason)
    }

    func didReceiveSharedText(_ text: String, from device: TransferTrustedDevice) {
        onPhoneHeartbeat?(device)
        onSharedTextReceived?(text, device)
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
    @Published private(set) var activePhoneName: String?
    @Published private(set) var qrImage: NSImage?
    @Published private(set) var qrPayloadString: String = ""
    @Published var statusMessage: String = ""
    @Published var errorMessage: String = ""

    var onRunningStateChange: ((Bool) -> Void)?

    /// 当前是否有手机处于活跃连接状态（12 秒内有通信心跳）。
    var hasActiveConnectedPhone: Bool {
        guard let lastPhoneHeartbeat else { return false }
        return Date().timeIntervalSince(lastPhoneHeartbeat) <= 12
    }

    private let store: TransferStore
    private let server: TransferHTTPServer
    private let discovery: TransferDiscoveryService
    private let bridge: TransferAuthBridge
    private let enableDiscovery: Bool
    private var config: TransferConfiguration
    private var lastPhoneHeartbeat: Date?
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
         enableDiscovery: Bool = true) {
        self.store = store
        self.enableDiscovery = enableDiscovery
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

        self.server = TransferHTTPServer()
        self.discovery = TransferDiscoveryService(udpPort: discoveryPort)
        self.bridge = TransferAuthBridge(config: loaded)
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
        starting = true
        errorMessage = ""
        statusMessage = ""
        refreshNetworkInterfaces(updateDiscovery: false)

        let preferred = config.preferredPort
        let bonjourName = enableDiscovery ? "Puar 快传 · \(deviceName)" : nil
        server.start(preferredPort: preferred, bonjourName: bonjourName) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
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
        lastPhoneHeartbeat = nil
        activePhoneName = nil
        discovery.stop()
        server.stop()
        activeTransfers.removeAll()
        if wasRunning {
            onRunningStateChange?(false)
            AppLog.info("Transfer", "局域网快传服务已停止")
        }
    }

    /// 将电脑端文件加入发往手机的队列，并自动确保服务已开启。
    @discardableResult
    func enqueueOutgoingFiles(_ urls: [URL]) -> Int {
        var added: [OutgoingTransferItem] = []
        var skippedFolders = 0
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey])
            if values?.isDirectory == true {
                skippedFolders += 1
                continue
            }
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let size = Int64(values?.fileSize ?? 0)
            added.append(OutgoingTransferItem(fileName: url.lastPathComponent, filePath: url.path, size: size))
        }
        guard !added.isEmpty else {
            if skippedFolders > 0 {
                errorMessage = "暂仅支持发送单个或多个文件，请选中文件后右键「快传到手机」。"
            }
            return 0
        }
        outgoingTransfers.insert(contentsOf: added, at: 0)
        bridge.updateOutbox(outgoingTransfers)
        if !running && !starting {
            start()
        }
        if hasActiveConnectedPhone, let phone = activePhoneName {
            statusMessage = "正在发送 \(added.count) 个文件到「\(phone)」…"
        } else {
            statusMessage = "已准备发送 \(added.count) 个文件，请在手机打开「Puar 快传」连接本机即可自动接收。"
        }
        errorMessage = ""
        return added.count
    }

    func chooseFilesToSendToPhone() {
        let panel = NSOpenPanel()
        panel.title = "选择要发送到手机的文件"
        panel.prompt = "发送"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        _ = enqueueOutgoingFiles(panel.urls)
    }

    func removeOutgoingItem(_ item: OutgoingTransferItem) {
        outgoingTransfers.removeAll { $0.id == item.id }
        bridge.updateOutbox(outgoingTransfers)
    }

    func clearDeliveredOutgoing() {
        outgoingTransfers.removeAll { $0.status == .delivered }
        bridge.updateOutbox(outgoingTransfers)
    }

    func toggle() {
        if running || starting { stop() } else { start() }
    }

    /// 刷新本机局域网网卡地址，并在服务运行中实时更新二维码与 UDP 广播。
    func refreshNetwork() {
        refreshNetworkInterfaces(updateDiscovery: running)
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

    func chooseSaveDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择快传文件保存目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = saveDirectoryURL
        guard panel.runModal() == .OK, let selected = panel.url else { return }
        saveDirectoryPath = selected.path
        config.saveDirectoryPath = selected.path
        persistAndSync(rebuildQR: false)
        statusMessage = "保存目录已更新为 \((selected.path as NSString).abbreviatingWithTildeInPath)"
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
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    func revealInFinder(_ record: TransferRecord) {
        if record.existsOnDisk {
            NSWorkspace.shared.activateFileViewerSelecting([record.fileURL])
        } else {
            openSaveDirectory()
            statusMessage = "原文件已移动或删除，已打开保存目录。"
        }
    }

    func openFile(_ record: TransferRecord) {
        if record.existsOnDisk {
            NSWorkspace.shared.open(record.fileURL)
        } else {
            statusMessage = "文件已不存在于当前保存目录。"
        }
    }

    func removeTrustedDevice(_ device: TransferTrustedDevice) {
        trustedDevices.removeAll { $0.id == device.id }
        config.trustedDevices = trustedDevices
        persistAndSync(rebuildQR: false)
        statusMessage = "已移除信任设备「\(device.name)」。"
    }

    func clearTrustedDevices() {
        guard !trustedDevices.isEmpty else { return }
        trustedDevices.removeAll()
        config.trustedDevices = []
        persistAndSync(rebuildQR: false)
        statusMessage = "已清空全部已信任设备。"
    }

    func clearRecords() {
        guard !records.isEmpty else { return }
        records.removeAll()
        config.records = []
        store.save(config)
    }

    func copyConnectionAddress() {
        let text = "\(primaryAddress):\(actualPort)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        statusMessage = "已复制连接地址 \(text)"
    }

    func copyWebAccessURL() {
        let text = webAccessURL
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        statusMessage = "已复制网页快传地址 \(text)"
    }

    func openWebPreview() {
        guard let url = URL(string: webAccessURL) else { return }
        NSWorkspace.shared.open(url)
    }

    func copyPasscode() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(passcode, forType: .string)
        statusMessage = "已复制连接密码。"
    }

    func shutdown() {
        stop()
    }

    private func wireBridgeCallbacks() {
        bridge.onTrustedDevicesChanged = { [weak self] devices in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.trustedDevices = devices
                self.config.trustedDevices = devices
                self.store.save(self.config)
            }
        }
        bridge.onTransferStarted = { [weak self] transfer in
            Task { @MainActor [weak self] in
                guard let self else { return }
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
                self.statusMessage = "已接收「\(record.fileName)」并保存到 \(self.saveDirectoryURL.lastPathComponent)"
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
                self.activeTransfers.removeAll { $0.id == id }
                self.errorMessage = "接收中断：\(reason)"
            }
        }
        bridge.onPhoneHeartbeat = { [weak self] device in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lastPhoneHeartbeat = Date()
                if self.activePhoneName != device.name {
                    self.activePhoneName = device.name
                }
                self.ensureHeartbeatWatchdog()
            }
        }
        bridge.onOutgoingChanged = { [weak self] snapshot in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let previousDelivered = Set(self.outgoingTransfers.filter { $0.status == .delivered }.map(\.id))
                self.outgoingTransfers = snapshot
                if let newlyDelivered = snapshot.first(where: { $0.status == .delivered && !previousDelivered.contains($0.id) }) {
                    let target = newlyDelivered.deliveredTo ?? "手机"
                    self.statusMessage = "「\(newlyDelivered.fileName)」已送达 \(target)"
                }
            }
        }
        bridge.onSharedTextReceived = { [weak self] text, device in
            Task { @MainActor [weak self] in
                guard let self else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                let preview = text.trimmingCharacters(in: .whitespacesAndNewlines)
                let short = preview.count > 24 ? String(preview.prefix(24)) + "…" : preview
                self.statusMessage = "已收到来自「\(device.name)」的文字并写入剪贴板：\(short)"
                AppLog.info("Transfer", "已接收手机快传文字", metadata: ["sender": device.name, "length": String(text.count)])
            }
        }
    }

    private func ensureHeartbeatWatchdog() {
        guard heartbeatWatchdog == nil else { return }
        heartbeatWatchdog = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !self.hasActiveConnectedPhone {
                    self.activePhoneName = nil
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
        let hosts = localAddresses.isEmpty ? ["127.0.0.1"] : localAddresses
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
            requiresPasscode: requirePasscode && !passcode.isEmpty
        )
        let broadcasts = interfaces.compactMap(\.broadcast)
        discovery.start(payload: payload, broadcastAddresses: broadcasts)
    }
}
