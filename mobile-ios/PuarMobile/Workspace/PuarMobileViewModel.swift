import AVFoundation
import Foundation
import Observation
import PuarShared
import SwiftUI
import UIKit

/// Puar iOS 主应用核心状态与跨端同步总控模型（`@MainActor @Observable`）。
@MainActor
@Observable
final class PuarMobileViewModel {
    let apiClient = PuarApiClient()
    let sharedStorage = SharedAppGroupStorage()
    let notesVault: NotesVaultStorage

    var connectionState: PuarConnectionState = .unpaired
    var discoveredComputers: [DiscoveredComputer] = []
    var outboxItems: [OutboxFileItem] = []
    var transferJobs: [TransferJobItem] = []
    var transferHistory: [TransferHistoryRecord] = []

    var activeDeskRecords: [SyncDeskRecord] = []
    var clipboardSnapshot: SharedClipboardSnapshot = SharedClipboardSnapshot()

    var isSyncingNotes: Bool = false
    var isSyncingClipboard: Bool = false
    var toastMessage: String?

    /// 当前选中的主标签页（2 = 笔记默认首屏、1 = 待办、3 = 剪贴板）。
    var selectedMainTab: Int = 2
    /// 是否弹出按需唤起的无感局域网快传工作台。
    var showTransferSheet: Bool = false
    var jumpToNoteId: String?

    private var storedDeskRecords: [StoredDeskRecord] = []
    private var reconnectActor: AutoReconnectActor!
    private var discoveryService: LanDiscoveryService!
    private var heartbeatTask: Task<Void, Never>?
    private var lastPushedClipboardFingerprint: String = ""

    init() {
        self.notesVault = NotesVaultStorage(vaultRootURL: sharedStorage.notesVaultRootURL)
        self.clipboardSnapshot = sharedStorage.loadClipboardSnapshot()
        self.transferHistory = sharedStorage.loadTransferHistory()
        // 启动时将本地已有配对凭证、剪贴板快照与主题色镜像到共享 Keychain，确保覆盖升级后输入法即刻可见
        sharedStorage.mirrorLocalStateToSharedKeychainIfNeeded()

        configureActorsAndMonitors()
        bootstrapNotesVault()
        startServices()
    }

    private func configureActorsAndMonitors() {
        let client = self.apiClient
        let storage = self.sharedStorage
        // 仅当设备视图状态发生实质变化时才触发主线程观察更新，避免重复相同状态刷新界面
        self.reconnectActor = AutoReconnectActor(
            gateway: HttpComputerProbeGateway(apiClient: client),
            onStateChange: { [weak self] newState in
                await MainActor.run {
                    guard let self, self.connectionState != newState else { return }
                    self.connectionState = newState
                }
            },
            onPersistPaired: { updated in
                storage.savePairedComputer(updated)
            },
            onAutoConnected: { [weak self] _, _, _ in
                await MainActor.run {
                    self?.triggerFullAutoSync()
                }
            }
        )

        self.discoveryService = LanDiscoveryService { [weak self] list in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.discoveredComputers = list
                let actor = self.reconnectActor!
                _ = await actor.onDiscoveredComputers(list)
            }
        }
    }

    private func startServices() {
        let saved = sharedStorage.loadPairedComputer()
        discoveryService.start()
        Task {
            await reconnectActor.bindPairedComputer(saved)
            if saved != nil {
                _ = await reconnectActor.attemptReconnect()
            }
        }

        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(12))
                guard let self else { break }
                if case .connected = self.connectionState {
                    await self.refreshOutbox(silent: true)
                    await self.syncClipboardNow(silent: true)
                } else if case .searching = self.connectionState {
                    _ = await self.reconnectActor.attemptReconnect()
                }
            }
        }
    }

    func onAppBecameActive() {
        discoveryService.sendImmediateProbe()
        // 同步最新主题色与可能在自定义快捷键盘扩展中变更的共享剪贴板快照，并刷新共享 Keychain 镜像
        HandworkThemeManager.shared.reloadFromStorage()
        clipboardSnapshot = sharedStorage.loadClipboardSnapshot()
        sharedStorage.mirrorLocalStateToSharedKeychainIfNeeded()
        Task {
            _ = await reconnectActor.attemptReconnect(userInitiated: false)
        }
    }

    func showToast(_ message: String) {
        toastMessage = message
        Task {
            try? await Task.sleep(for: .seconds(2.8))
            if self.toastMessage == message {
                self.toastMessage = nil
            }
        }
    }

    /// 手动触发跨端全量双向同步（待办与笔记图床 + 剪贴板与常用片段 + 电脑待收收件箱）。
    func triggerManualFullSync() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task {
            guard case .connected = connectionState else {
                showToast("尚未连接 Mac，正在尝试自动发现重连…")
                _ = await reconnectActor.attemptReconnect()
                return
            }
            async let n: Void = syncNotesNow(silent: true)
            async let c: Void = syncClipboardNow(silent: true)
            async let o: Void = refreshOutbox(silent: true)
            _ = await (n, c, o)
            showToast("已完成全量跨端同步")
        }
    }

    private func triggerFullAutoSync() {
        Task {
            async let n: Void = syncNotesNow(silent: true)
            async let c: Void = syncClipboardNow(silent: true)
            async let o: Void = refreshOutbox(silent: true)
            _ = await (n, c, o)
        }
    }

    // ─── 一、配对授权与一次授权永久同网自动连接

    func triggerImmediateReconnect(userInitiated: Bool = true) {
        discoveryService.sendImmediateProbe()
        Task {
            _ = await reconnectActor.attemptReconnect(userInitiated: userInitiated)
        }
    }

    func pairWithQRText(_ rawQR: String) async -> Result<PairedComputer, Error> {
        guard let payload = QrPairPayload.tryParse(rawQR) else {
            return .failure(PuarApiError("无法识别此二维码，请扫描电脑端 Puar 快传二维码"))
        }
        do {
            let reachableHost = try await findFirstReachableHost(
                hosts: payload.hosts,
                port: payload.port,
                expectedDeviceId: payload.deviceId
            )
            let paired = try await apiClient.pair(
                host: reachableHost,
                port: payload.port,
                allHosts: payload.hosts,
                payload: PairRequestPayload(
                    mode: "qr",
                    qrCode: payload.qrCode,
                    clientId: sharedStorage.getOrCreateClientId(),
                    clientName: currentPhoneName
                )
            )
            sharedStorage.savePairedComputer(paired)
            await reconnectActor.bindPairedComputer(paired, markConnectedHost: reachableHost)
            showToast("已配对「\(paired.deviceName)」，此后同网自动无感连接")
            return .success(paired)
        } catch {
            return .failure(error)
        }
    }

    func pairWithPasscode(
        hosts: [String],
        port: UInt16,
        passcode: String?,
        expectedDeviceId: String? = nil
    ) async -> Result<PairedComputer, Error> {
        do {
            let reachableHost = try await findFirstReachableHost(
                hosts: hosts,
                port: port,
                expectedDeviceId: expectedDeviceId
            )
            let trimmedCode = passcode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let paired = try await apiClient.pair(
                host: reachableHost,
                port: port,
                allHosts: hosts,
                payload: PairRequestPayload(
                    mode: trimmedCode.isEmpty ? "open" : "passcode",
                    passcode: trimmedCode.isEmpty ? nil : trimmedCode,
                    clientId: sharedStorage.getOrCreateClientId(),
                    clientName: currentPhoneName
                )
            )
            sharedStorage.savePairedComputer(paired)
            await reconnectActor.bindPairedComputer(paired, markConnectedHost: reachableHost)
            showToast("已绑定「\(paired.deviceName)」")
            return .success(paired)
        } catch {
            return .failure(error)
        }
    }

    func pairWithManualInput(addressText: String, passcode: String?) async -> Result<PairedComputer, Error> {
        guard let parsed = ComputerAddress.tryParse(addressText) else {
            return .failure(PuarApiError("请输入有效的电脑局域网 IP 地址（例如 192.168.1.10 或 192.168.1.10:52310）"))
        }
        return await pairWithPasscode(hosts: [parsed.host], port: parsed.port, passcode: passcode)
    }

    func setConnectionPaused(_ paused: Bool) {
        Task {
            if paused, case let .connected(comp, host, port) = connectionState {
                await apiClient.disconnect(host: host, port: port, token: comp.token)
            }
            await reconnectActor.setPaused(paused)
            showToast(paused ? "已暂停自动连接" : "已恢复同网自动连接")
        }
    }

    func unbindPairedComputer() {
        Task {
            if case let .connected(comp, host, port) = connectionState {
                await apiClient.disconnect(host: host, port: port, token: comp.token)
            }
            sharedStorage.savePairedComputer(nil)
            sharedStorage.notesSyncSinceMillis = 0
            sharedStorage.clipboardSyncSinceMillis = 0
            await reconnectActor.bindPairedComputer(nil)
            outboxItems = []
            showToast("已解除电脑绑定")
        }
    }

    var currentPhoneName: String {
        sharedStorage.getClientName(defaultDeviceName: UIDevice.current.name)
    }

    func updatePhoneDisplayName(_ name: String) {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        sharedStorage.setClientName(cleaned)
        Task {
            if case let .connected(comp, host, port) = connectionState {
                try? await apiClient.updateClientName(
                    host: host,
                    port: port,
                    token: comp.token,
                    deviceId: comp.deviceId,
                    clientName: cleaned
                )
            }
            showToast("本机名称已更新为「\(cleaned)」")
        }
    }

    /// 处理外部 URL（扫码配对 `puardrop://pair?...` 或从其他应用「分享到 Puar」传入的本地文件）。
    func handleIncomingURL(_ url: URL) {
        if url.isFileURL {
            showTransferSheet = true
            let accessed = url.startAccessingSecurityScopedResource()
            let stagedDir = FileManager.default.temporaryDirectory.appendingPathComponent("PuarIncomingShare", isDirectory: true)
            try? FileManager.default.createDirectory(at: stagedDir, withIntermediateDirectories: true)
            let safeName = PuarFormatters.sanitizeFileName(url.lastPathComponent)
            let localCopy = stagedDir.appendingPathComponent("\(UUID().uuidString.prefix(8))_\(safeName)")
            do {
                try FileManager.default.copyItem(at: url, to: localCopy)
                if accessed { url.stopAccessingSecurityScopedResource() }
                enqueueUploadFiles([(fileURL: localCopy, displayName: safeName, deleteAfterUpload: true)])
            } catch {
                if accessed { url.stopAccessingSecurityScopedResource() }
                showToast("读取分享文件失败：\(error.localizedDescription)")
            }
        } else {
            Task {
                let res = await pairWithQRText(url.absoluteString)
                if case let .failure(err) = res {
                    showToast(err.localizedDescription)
                }
            }
        }
    }

    private func findFirstReachableHost(
        hosts: [String],
        port: UInt16,
        expectedDeviceId: String?
    ) async throws -> String {
        let candidates = Array(NSOrderedSet(array: hosts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })) as? [String] ?? []
        guard let first = candidates.first else {
            throw PuarApiError("没有可用的电脑局域网地址")
        }
        for host in candidates {
            if let info = try? await apiClient.fetchInfo(host: host, port: port) {
                if expectedDeviceId == nil || info.deviceId == expectedDeviceId {
                    return host
                }
            }
        }
        throw PuarApiError("无法连接到 \(first):\(port)，请确认与电脑处于同一 Wi-Fi 且电脑已开启快传")
    }

    private func ensureConnectedEndpoint() async -> (PairedComputer, String, UInt16)? {
        if case let .connected(comp, host, port) = connectionState {
            return (comp, host, port)
        }
        let ok = await reconnectActor.attemptReconnect()
        if ok, case let .connected(comp, host, port) = connectionState {
            return (comp, host, port)
        }
        return nil
    }

    // ─── 二、双向高速流式文件快传

    func enqueueUploadFiles(_ files: [(fileURL: URL, displayName: String, deleteAfterUpload: Bool)]) {
        guard !files.isEmpty else { return }
        Task {
            guard let (computer, host, port) = await ensureConnectedEndpoint() else {
                showToast("尚未连接电脑，请确认与已配对电脑在同一 Wi-Fi")
                return
            }
            for entry in files {
                let size = ((try? FileManager.default.attributesOfItem(atPath: entry.fileURL.path)[.size]) as? NSNumber)?.int64Value ?? 0
                let jobId = UUID().uuidString.lowercased()
                let job = TransferJobItem(
                    id: jobId,
                    direction: .upload,
                    fileName: entry.displayName,
                    localFileURL: entry.fileURL,
                    totalBytes: size,
                    status: .running
                )
                transferJobs.insert(job, at: 0)

                Task {
                    await executeStreamingUpload(
                        jobId: jobId,
                        fileURL: entry.fileURL,
                        fileName: entry.displayName,
                        totalBytes: size,
                        deleteAfter: entry.deleteAfterUpload,
                        computer: computer,
                        host: host,
                        port: port
                    )
                }
            }
        }
    }

    private func executeStreamingUpload(
        jobId: String,
        fileURL: URL,
        fileName: String,
        totalBytes: Int64,
        deleteAfter: Bool,
        computer: PairedComputer,
        host: String,
        port: UInt16
    ) async {
        defer {
            if deleteAfter {
                try? FileManager.default.removeItem(at: fileURL)
            }
        }
        do {
            let receipt = try await apiClient.checkUploadReceipt(
                host: host,
                port: port,
                token: computer.token,
                requestId: jobId,
                fileName: fileName,
                expectedBytes: totalBytes
            )
            let finalName: String
            if receipt.received, receipt.bytes == totalBytes {
                finalName = receipt.savedName ?? fileName
            } else {
                let res = try await apiClient.uploadFileStream(
                    host: host,
                    port: port,
                    token: computer.token,
                    requestId: jobId,
                    fileURL: fileURL,
                    fileName: fileName,
                    clientName: currentPhoneName,
                    onProgress: { [weak self] sent, speed in
                        Task { @MainActor in
                            self?.updateJob(id: jobId) {
                                $0.transferredBytes = sent
                                $0.bytesPerSecond = speed
                            }
                        }
                    }
                )
                finalName = res.fileName
            }
            updateJob(id: jobId) {
                $0.fileName = finalName
                $0.transferredBytes = totalBytes
                $0.status = .completed
            }
            let hist = TransferHistoryRecord(
                id: jobId,
                fileName: finalName,
                savedFileName: nil,
                sizeBytes: totalBytes,
                direction: .upload,
                peerDeviceName: computer.deviceName
            )
            sharedStorage.prependTransferHistory(hist)
            transferHistory = sharedStorage.loadTransferHistory()
        } catch let err as PuarApiError {
            if err.connectionLost { await reconnectActor.reportTransientNetworkError(reason: err.message) }
            updateJob(id: jobId) {
                $0.status = .failed
                $0.errorMessage = err.message
            }
            showToast(err.message)
        } catch {
            updateJob(id: jobId) {
                $0.status = .failed
                $0.errorMessage = error.localizedDescription
            }
        }
    }

    func refreshOutbox(silent: Bool = false) async {
        guard case let .connected(comp, host, port) = connectionState else { return }
        do {
            outboxItems = try await apiClient.fetchOutbox(host: host, port: port, token: comp.token)
        } catch let err as PuarApiError {
            if err.connectionLost { await reconnectActor.reportTransientNetworkError(reason: err.message) }
            if !silent { showToast(err.message) }
        } catch {
            if !(error is CancellationError) && !silent { showToast(error.localizedDescription) }
        }
    }

    func outboxThumbURL(for item: OutboxFileItem) -> URL? {
        guard item.isImage, case let .connected(comp, host, port) = connectionState else { return nil }
        return apiClient.makeOutboxThumbURL(host: host, port: port, token: comp.token, itemId: item.id)
    }

    func outboxPreviewURL(for item: OutboxFileItem) -> URL? {
        guard case let .connected(comp, host, port) = connectionState else { return nil }
        return apiClient.makeOutboxPreviewURL(host: host, port: port, token: comp.token, itemId: item.id)
    }

    func downloadOutboxItem(_ item: OutboxFileItem) {
        Task {
            guard let (computer, host, port) = await ensureConnectedEndpoint() else {
                showToast("电脑未连接，无法下载")
                return
            }
            let destURL = uniqueDestinationURL(in: sharedStorage.receivedFilesDirURL, rawName: item.fileName)
            let jobId = UUID().uuidString.lowercased()
            let job = TransferJobItem(
                id: jobId,
                remoteId: item.id,
                direction: .download,
                fileName: destURL.lastPathComponent,
                localFileURL: destURL,
                totalBytes: item.size,
                status: .running
            )
            transferJobs.insert(job, at: 0)

            do {
                _ = try await apiClient.downloadOutboxFileStream(
                    host: host,
                    port: port,
                    token: computer.token,
                    itemId: item.id,
                    destinationURL: destURL,
                    onProgress: { received, speed in
                        Task { @MainActor in
                            self.updateJob(id: jobId) {
                                $0.transferredBytes = received
                                $0.bytesPerSecond = speed
                            }
                        }
                    }
                )
                try? await apiClient.ackOutboxItem(host: host, port: port, token: computer.token, itemId: item.id)
                let finalSize = ((try? FileManager.default.attributesOfItem(atPath: destURL.path)[.size]) as? NSNumber)?.int64Value ?? item.size
                updateJob(id: jobId) {
                    $0.transferredBytes = finalSize
                    $0.status = .completed
                }
                sharedStorage.prependTransferHistory(
                    TransferHistoryRecord(
                        id: jobId,
                        fileName: destURL.lastPathComponent,
                        savedFileName: destURL.lastPathComponent,
                        sizeBytes: finalSize,
                        direction: .download,
                        peerDeviceName: computer.deviceName
                    )
                )
                transferHistory = sharedStorage.loadTransferHistory()
                await refreshOutbox(silent: true)
                showToast("已接收「\(destURL.lastPathComponent)」")
            } catch let err as PuarApiError {
                updateJob(id: jobId) {
                    $0.status = .failed
                    $0.errorMessage = err.message
                }
                showToast(err.message)
            } catch {
                updateJob(id: jobId) {
                    $0.status = .failed
                    $0.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func downloadAllOutboxAsArchive() {
        let items = outboxItems
        guard !items.isEmpty else { return }
        Task {
            guard let (computer, host, port) = await ensureConnectedEndpoint() else {
                showToast("电脑未连接")
                return
            }
            let destURL = uniqueDestinationURL(in: sharedStorage.receivedFilesDirURL, rawName: "Puar快传_\(items.count)个文件.zip")
            let estTotal = items.reduce(Int64(0)) { $0 + $1.size }
            let jobId = UUID().uuidString.lowercased()
            transferJobs.insert(
                TransferJobItem(id: jobId, direction: .download, fileName: destURL.lastPathComponent, localFileURL: destURL, totalBytes: estTotal, status: .running),
                at: 0
            )
            do {
                let ids = items.map(\.id)
                _ = try await apiClient.downloadOutboxArchiveStream(
                    host: host,
                    port: port,
                    token: computer.token,
                    itemIds: ids,
                    destinationURL: destURL,
                    onProgress: { received, speed in
                        Task { @MainActor in
                            self.updateJob(id: jobId) {
                                $0.transferredBytes = received
                                $0.bytesPerSecond = speed
                            }
                        }
                    }
                )
                for id in ids {
                    try? await apiClient.ackOutboxItem(host: host, port: port, token: computer.token, itemId: id)
                }
                let finalSize = ((try? FileManager.default.attributesOfItem(atPath: destURL.path)[.size]) as? NSNumber)?.int64Value ?? estTotal
                updateJob(id: jobId) {
                    $0.totalBytes = finalSize
                    $0.transferredBytes = finalSize
                    $0.status = .completed
                }
                await refreshOutbox(silent: true)
                showToast("已打包接收 \(ids.count) 个文件")
            } catch {
                updateJob(id: jobId) {
                    $0.status = .failed
                    $0.errorMessage = error.localizedDescription
                }
                showToast(error.localizedDescription)
            }
        }
    }

    func sendQuickText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Task {
            guard let (comp, host, port) = await ensureConnectedEndpoint() else {
                showToast("尚未连接电脑")
                return
            }
            do {
                try await apiClient.sendQuickText(host: host, port: port, token: comp.token, text: trimmed)
                await pushTextToClipboard(trimmed, silent: true)
                showToast("已发送到「\(comp.deviceName)」")
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    private func updateJob(id: String, mutate: (inout TransferJobItem) -> Void) {
        guard let idx = transferJobs.firstIndex(where: { $0.id == id }) else { return }
        var copy = transferJobs[idx]
        mutate(&copy)
        transferJobs[idx] = copy
    }

    // ─── 三、Todo 与 Markdown 笔记 + 本地目录图床双向同步

    private func bootstrapNotesVault() {
        var existing = sharedStorage.loadStoredDeskRecords()
        let diskRecords = notesVault.scanAllMarkdownRecords()
        if existing.isEmpty && !diskRecords.isEmpty {
            existing = diskRecords.map { StoredDeskRecord(record: $0, dirty: true) }
            sharedStorage.saveStoredDeskRecords(existing)
        } else if existing.isEmpty && diskRecords.isEmpty {
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            let welcomeId = UUID().uuidString.lowercased()
            let welcomeNote = SyncDeskRecord(
                id: welcomeId,
                kind: SyncDeskRecord.kindNote,
                title: "欢迎使用 Puar iOS 跨端 Markdown 笔记",
                body: """
                # 温润原生的跨端知识库
                
                所有笔记均以标准 `.md` 格式保存在本地 `NotesVault/notes/` 目录，拍摄或选取的照片与视频均以 `SHA-256` 命名存于 `NotesVault/media/` 本地图床。
                
                - 支持 **实时渲染预览**、原图双指缩放与原生内联视频播放
                - 与 Mac 同处同一局域网时自动增量双向同步，并发修改零丢失
                - 开启 **Puar 快捷键盘扩展**，可在微信、浏览器等任意输入框一键上屏电脑剪贴板与常用片段
                
                #Puar #跨端同步
                """,
                created: now - 60_000,
                updated: now - 60_000,
                pinned: true,
                tags: ["Puar", "跨端同步"]
            )
            let todo1 = SyncDeskRecord(
                kind: SyncDeskRecord.kindTodo,
                title: "扫描电脑端二维码完成首次永久信任绑定",
                body: "此后同局域网自动免密静默连接。",
                created: now - 30_000,
                updated: now - 30_000,
                scheduled: now + 3_600_000,
                noteIDs: [welcomeId],
                priority: TodoPriority.high.rawValue
            )
            let todo2 = SyncDeskRecord(
                kind: SyncDeskRecord.kindTodo,
                title: "在系统设置中启用「Puar 速贴键盘」，任意输入框一键填入片段",
                body: "",
                created: now - 10_000,
                updated: now - 10_000,
                priority: TodoPriority.medium.rawValue
            )
            let seeds = [welcomeNote, todo1, todo2]
            seeds.forEach { notesVault.writeRecordMarkdown($0) }
            existing = seeds.map { StoredDeskRecord(record: $0, dirty: false) }
            sharedStorage.saveStoredDeskRecords(existing)
        }
        storedDeskRecords = existing
        refreshActiveDeskList()
    }

    private func refreshActiveDeskList() {
        activeDeskRecords = storedDeskRecords
            .map(\.record)
            .filter { $0.deletedAt == nil }
    }

    func saveDeskRecord(_ record: SyncDeskRecord) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        var updated = record
        updated.title = updated.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if updated.title.isEmpty {
            updated.title = updated.kind == SyncDeskRecord.kindTodo ? "新待办事项" : "未命名笔记"
        }
        updated.updated = max(now, updated.updated)
        updated.tags = MarkdownMediaParser.extractInlineTags(from: updated.body, existingTags: updated.tags)
        updated.mediaRefs = MarkdownMediaParser.extractMediaRefs(from: updated.body, mediaDirURL: notesVault.mediaDirURL)

        notesVault.writeRecordMarkdown(updated)
        if let idx = storedDeskRecords.firstIndex(where: { $0.record.id == updated.id }) {
            storedDeskRecords[idx] = StoredDeskRecord(record: updated, dirty: true)
        } else {
            storedDeskRecords.insert(StoredDeskRecord(record: updated, dirty: true), at: 0)
        }
        sharedStorage.saveStoredDeskRecords(storedDeskRecords)
        refreshActiveDeskList()

        Task {
            await syncNotesNow(silent: true)
        }
    }

    func toggleTodoCompleted(_ todo: SyncDeskRecord) {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        var copy = todo
        copy.completed = (todo.completed == nil) ? now : nil
        copy.updated = now
        saveDeskRecord(copy)
    }

    func adjustTodoOrder(_ todo: SyncDeskRecord, delta: Double) {
        var copy = todo
        copy.sortOrder = (todo.sortOrder ?? 0.0) + delta
        copy.updated = Int64(Date().timeIntervalSince1970 * 1000)
        saveDeskRecord(copy)
    }

    func softDeleteDeskRecord(id: String) {
        guard let idx = storedDeskRecords.firstIndex(where: { $0.record.id == id }) else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        var tombstone = storedDeskRecords[idx].record
        tombstone.updated = now
        tombstone.deletedAt = now
        notesVault.writeRecordMarkdown(tombstone)
        storedDeskRecords[idx] = StoredDeskRecord(record: tombstone, dirty: true)
        sharedStorage.saveStoredDeskRecords(storedDeskRecords)
        refreshActiveDeskList()
        showToast("已删除并同步软删除墓碑")

        Task {
            await syncNotesNow(silent: true)
        }
    }

    func syncNotesNow(silent: Bool = false) async {
        guard case let .connected(computer, host, port) = connectionState else {
            if !silent { showToast("请先连接电脑后再执行同步") }
            return
        }
        guard !isSyncingNotes else { return }
        isSyncingNotes = true
        defer { isSyncingNotes = false }

        do {
            let since = sharedStorage.notesSyncSinceMillis
            let dirtyChanges = storedDeskRecords
                .filter { $0.dirty || $0.record.updated > since || ($0.record.deletedAt ?? 0) > since }
                .map(\.record)

            let req = NotesSyncRequest(
                since: since,
                clientTime: Int64(Date().timeIntervalSince1970 * 1000),
                changes: dirtyChanges
            )
            let resp = try await apiClient.syncNotes(host: host, port: port, token: computer.token, requestPayload: req)

            let outcome = NotesMergeEngine.merge(
                localRecords: storedDeskRecords.map(\.record),
                remoteChanges: resp.changes,
                sinceMillis: since
            )

            let conflictIdSet = Set(outcome.generatedConflictCopies.map(\.id))
            for updated in outcome.updatedRecords {
                notesVault.writeRecordMarkdown(updated)
            }
            storedDeskRecords = outcome.mergedAllRecords.map { rec in
                StoredDeskRecord(record: rec, dirty: conflictIdSet.contains(rec.id))
            }
            sharedStorage.saveStoredDeskRecords(storedDeskRecords)
            refreshActiveDeskList()

            // 流式上传电脑缺失的图床媒体
            for missing in resp.missingOnServerMedia {
                let fileName = missing.hasPrefix("media/") ? String(missing.dropFirst("media/".count)) : missing
                if let fileURL = notesVault.resolveMediaFileURL(fileName),
                   FileManager.default.fileExists(atPath: fileURL.path) {
                    let sha = fileName.components(separatedBy: ".").first ?? ""
                    try? await apiClient.uploadNotesMediaStream(
                        host: host,
                        port: port,
                        token: computer.token,
                        fileName: fileName,
                        sha256: sha,
                        mediaFileURL: fileURL
                    )
                }
            }

            // 流式下载手机缺失的图床媒体
            let serverNames = resp.availableOnServerMedia.map {
                $0.hasPrefix("media/") ? String($0.dropFirst("media/".count)) : $0
            }
            let allNeeded = outcome.requiredMediaFileNames.union(serverNames)
            for fileName in allNeeded where !fileName.isEmpty && !notesVault.hasMediaFile(fileName) {
                if let dest = notesVault.resolveMediaFileURL(fileName) {
                    _ = try? await apiClient.downloadNotesMediaStream(
                        host: host,
                        port: port,
                        token: computer.token,
                        fileName: fileName,
                        destinationURL: dest
                    )
                }
            }

            if resp.serverTime > 0 {
                sharedStorage.notesSyncSinceMillis = resp.serverTime
            }

            if !outcome.generatedConflictCopies.isEmpty {
                let follow = try? await apiClient.syncNotes(
                    host: host,
                    port: port,
                    token: computer.token,
                    requestPayload: NotesSyncRequest(
                        since: resp.serverTime,
                        clientTime: Int64(Date().timeIntervalSince1970 * 1000),
                        changes: outcome.generatedConflictCopies
                    )
                )
                storedDeskRecords = storedDeskRecords.map { StoredDeskRecord(record: $0.record, dirty: false) }
                sharedStorage.saveStoredDeskRecords(storedDeskRecords)
                if let st = follow?.serverTime, st > 0 {
                    sharedStorage.notesSyncSinceMillis = st
                }
            }
            if !silent { showToast("笔记与本地图床双向同步完成") }
        } catch let err as PuarApiError {
            if err.connectionLost { await reconnectActor.reportTransientNetworkError(reason: err.message) }
            if !silent && err.statusCode != 404 { showToast("笔记同步失败：\(err.message)") }
        } catch {
            if !(error is CancellationError) && !silent { showToast("笔记同步异常：\(error.localizedDescription)") }
        }
    }

    // ─── 四、跨端剪贴板、常用片段与 App Group 自定义快捷键盘共享

    func syncClipboardNow(silent: Bool = false) async {
        guard case let .connected(computer, host, port) = connectionState else {
            if !silent { showToast("请先连接电脑后再同步剪贴板") }
            return
        }
        guard !isSyncingClipboard else { return }
        isSyncingClipboard = true
        defer { isSyncingClipboard = false }

        do {
            let state = try await apiClient.fetchClipboardState(host: host, port: port, token: computer.token, sinceMillis: 0)
            let config = state.config

            let diskMediaFiles = (try? FileManager.default.contentsOfDirectory(atPath: sharedStorage.clipboardMediaDirURL.path)) ?? []
            let diskSet = Set(diskMediaFiles)

            let filteredMac = ClipboardPolicyEngine.filterBySyncTypes(entries: state.macItems, config: config)
                .map { item -> SyncClipEntry in
                    var copy = item
                    copy.origin = SyncClipEntry.originMac
                    return copy
                }

            let mergedPhoneRaw = state.phoneItems.map { item -> SyncClipEntry in
                var copy = item
                copy.origin = SyncClipEntry.originPhone
                return copy
            } + clipboardSnapshot.phoneItems
            let filteredPhone = ClipboardPolicyEngine.filterBySyncTypes(entries: mergedPhoneRaw, config: config)

            let macTrim = ClipboardPolicyEngine.trimHistoryAndFindOrphanMedia(
                candidates: filteredMac,
                maxHistoryCount: config.normalizedMaxCount
            )
            let phoneTrim = ClipboardPolicyEngine.trimHistoryAndFindOrphanMedia(
                candidates: filteredPhone,
                maxHistoryCount: config.normalizedMaxCount,
                otherRetainedEntries: macTrim.retainedEntries,
                previousMediaIdsOnDisk: diskSet
            )

            // 回收被 FIFO 淘汰的孤立剪贴板媒体缓存
            for orphan in phoneTrim.orphanMediaIds where PuarFormatters.isSafeMediaFileName(orphan) {
                let url = sharedStorage.clipboardMediaDirURL.appendingPathComponent(orphan, isDirectory: false)
                try? FileManager.default.removeItem(at: url)
            }

            let resolvedSnippets = ClipboardPolicyEngine.resolveSyncedSnippets(
                config: config,
                groups: state.snippetGroups,
                snippets: state.snippets
            )

            let nextSnapshot = SharedClipboardSnapshot(
                config: config,
                macItems: macTrim.retainedEntries,
                phoneItems: phoneTrim.retainedEntries,
                snippetGroups: resolvedSnippets.groups,
                snippets: resolvedSnippets.snippets,
                updatedAtMillis: max(state.serverTime, Int64(Date().timeIntervalSince1970 * 1000))
            )
            clipboardSnapshot = nextSnapshot
            sharedStorage.saveClipboardSnapshot(nextSnapshot)
            if state.serverTime > 0 {
                sharedStorage.clipboardSyncSinceMillis = state.serverTime
            }
            if !silent { showToast("剪贴板与常用片段已同步至快捷键盘") }
        } catch let err as PuarApiError {
            if err.connectionLost { await reconnectActor.reportTransientNetworkError(reason: err.message) }
            if !silent && err.statusCode != 404 { showToast(err.message) }
        } catch {
            if !(error is CancellationError) && !silent { showToast(error.localizedDescription) }
        }
    }

    /// 读取 iOS 当前系统剪贴板（文字或图片）并按电脑主控策略推送到电脑端。
    func pushCurrentSystemPasteboard() {
        Task {
            if let image = UIPasteboard.general.image {
                await pushUIImageToClipboard(image)
                return
            }
            if let str = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
                await pushTextToClipboard(str, silent: false)
                return
            }
            showToast("当前系统剪贴板没有可同步的文字或图片")
        }
    }

    func pushTextToClipboard(_ text: String, silent: Bool) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let fp = "text:\(trimmed.hashValue):\(trimmed.count)"
        if silent && fp == lastPushedClipboardFingerprint { return }
        lastPushedClipboardFingerprint = fp

        let entry = SyncClipEntry(
            origin: SyncClipEntry.originPhone,
            deviceName: currentPhoneName,
            kind: SyncClipEntry.kindText,
            text: trimmed,
            mimeType: "text/plain",
            createdAt: Int64(Date().timeIntervalSince1970 * 1000)
        )
        prependLocalPhoneClip(entry)

        guard clipboardSnapshot.config.allowsKind(SyncClipEntry.kindText) else {
            if !silent { showToast("已存入本机历史（电脑未开启文本剪贴板同步）") }
            return
        }
        guard case let .connected(comp, host, port) = connectionState else {
            if !silent { showToast("已存入本机历史，连接电脑后自动互通") }
            return
        }
        do {
            try await apiClient.pushClipboardEntry(host: host, port: port, token: comp.token, entry: entry)
            if !silent { showToast("剪贴板文本已同步到「\(comp.deviceName)」") }
        } catch {
            if !silent { showToast(error.localizedDescription) }
        }
    }

    func pushUIImageToClipboard(_ image: UIImage) async {
        guard clipboardSnapshot.config.allowsKind(SyncClipEntry.kindImage) else {
            showToast("电脑端当前未开启「图片剪贴板同步」")
            return
        }
        guard let jpegData = image.jpegData(compressionQuality: 0.88) else {
            showToast("无法编码剪贴板图片")
            return
        }
        let sha = MarkdownMediaParser.computeSHA256Hex(of: jpegData)
        let mediaId = "\(sha).jpg"
        let mediaURL = sharedStorage.clipboardMediaDirURL.appendingPathComponent(mediaId, isDirectory: false)
        try? jpegData.write(to: mediaURL, options: .atomic)

        let thumbBase64 = Self.makeJPEGThumbnailBase64Under24KB(from: image)
        let entry = SyncClipEntry(
            origin: SyncClipEntry.originPhone,
            deviceName: currentPhoneName,
            kind: SyncClipEntry.kindImage,
            text: "手机剪贴板图片",
            mediaId: mediaId,
            mediaFileName: "clipboard_\(sha.prefix(8)).jpg",
            mediaSize: Int64(jpegData.count),
            mimeType: "image/jpeg",
            thumbnailBase64: thumbBase64,
            createdAt: Int64(Date().timeIntervalSince1970 * 1000)
        )
        prependLocalPhoneClip(entry)

        guard case let .connected(comp, host, port) = connectionState else {
            showToast("图片已加入本机剪贴板历史")
            return
        }
        do {
            try await apiClient.uploadClipboardMediaStream(host: host, port: port, token: comp.token, mediaId: mediaId, fileURL: mediaURL)
            try await apiClient.pushClipboardEntry(host: host, port: port, token: comp.token, entry: entry)
            showToast("剪贴板图片已同步到「\(comp.deviceName)」")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    func copyClipEntryToSystemPasteboard(_ entry: SyncClipEntry) {
        Task {
            switch entry.kind {
            case SyncClipEntry.kindText:
                let text = entry.text ?? ""
                lastPushedClipboardFingerprint = "text:\(text.hashValue):\(text.count)"
                UIPasteboard.general.string = text
                showToast("已复制到系统剪贴板")
            case SyncClipEntry.kindImage:
                if let mediaId = entry.mediaId, PuarFormatters.isSafeMediaFileName(mediaId) {
                    let localURL = sharedStorage.clipboardMediaDirURL.appendingPathComponent(mediaId, isDirectory: false)
                    if !FileManager.default.fileExists(atPath: localURL.path),
                       case let .connected(comp, host, port) = connectionState {
                        _ = try? await apiClient.downloadClipboardMediaStream(
                            host: host,
                            port: port,
                            token: comp.token,
                            mediaId: mediaId,
                            destinationURL: localURL
                        )
                    }
                    if let data = try? Data(contentsOf: localURL), let img = UIImage(data: data) {
                        UIPasteboard.general.image = img
                        showToast("原图已写入系统剪贴板，可直接粘贴")
                        return
                    }
                }
                if let b64 = entry.thumbnailBase64,
                   let data = Data(base64Encoded: b64),
                   let img = UIImage(data: data) {
                    UIPasteboard.general.image = img
                    showToast("预览图已复制到系统剪贴板")
                }
            default:
                UIPasteboard.general.string = entry.text ?? entry.mediaFileName ?? ""
                showToast("已复制到剪贴板")
            }
        }
    }

    // ─── 五、工作台高阶交互增强（快传预览管理、1秒待办速记、关联笔记与剪贴板联动）

    /// 解析已接收历史条目在本地 `ReceivedFiles/` 下的真实文件路径（文件存在时返回 URL）。
    func resolvedReceivedFileURL(for record: TransferHistoryRecord) -> URL? {
        guard record.direction == .download,
              let saved = record.savedFileName,
              !saved.isEmpty else {
            return nil
        }
        let cleanName = (saved as NSString).lastPathComponent
        let fileURL = sharedStorage.receivedFilesDirURL.appendingPathComponent(cleanName, isDirectory: false)
        return FileManager.default.fileExists(atPath: fileURL.path) ? fileURL : nil
    }

    /// 删除单条快传收发记录。
    func deleteTransferHistoryRecord(_ record: TransferHistoryRecord) {
        sharedStorage.deleteTransferHistory(id: record.id)
        transferHistory = sharedStorage.loadTransferHistory()
    }

    /// 清空全部快传收发动态历史。
    func clearAllTransferHistory() {
        sharedStorage.clearTransferHistory()
        transferHistory = []
        showToast("已清空快传收发动态")
    }

    /// 清理已完成或失败的实时传输队列条目。
    func clearFinishedTransferJobs() {
        transferJobs.removeAll { $0.status == .completed || $0.status == .failed }
    }

    /// 1 秒速记创建待办并立即触发跨端增量同步。
    @discardableResult
    func quickCreateTodo(
        title: String,
        priority: TodoPriority,
        scheduledMillis: Int64? = nil
    ) -> SyncDeskRecord? {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let record = SyncDeskRecord(
            kind: SyncDeskRecord.kindTodo,
            title: cleaned,
            body: "",
            created: now,
            updated: now,
            scheduled: scheduledMillis,
            priority: priority.rawValue
        )
        saveDeskRecord(record)
        showToast("已添加待办「\(cleaned)」")
        return record
    }

    /// 快捷更新待办事项优先级档位。
    func setTodoPriority(_ todo: SyncDeskRecord, priority: TodoPriority) {
        UISelectionFeedbackGenerator().selectionChanged()
        var copy = todo
        copy.priority = priority.rawValue
        copy.updated = Int64(Date().timeIntervalSince1970 * 1000)
        saveDeskRecord(copy)
    }

    /// 为指定待办一键新建关联的 Markdown 笔记，并支持自动跳转到笔记创作页。
    @discardableResult
    func createLinkedNote(for todo: SyncDeskRecord, navigateToNote: Bool = true) -> SyncDeskRecord {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let cleanTitle = todo.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let noteTitle = cleanTitle.isEmpty ? "待办关联笔记" : cleanTitle
        let newNote = SyncDeskRecord(
            kind: SyncDeskRecord.kindNote,
            title: noteTitle,
            body: todo.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? ""
                : "> 关联待办备注：\(todo.body)\n\n",
            created: now,
            updated: now,
            tags: ["待办关联"]
        )
        saveDeskRecord(newNote)

        var updatedTodo = todo
        if !updatedTodo.noteIDs.contains(newNote.id) {
            updatedTodo.noteIDs.append(newNote.id)
        }
        updatedTodo.updated = now + 1
        saveDeskRecord(updatedTodo)

        if navigateToNote {
            jumpToNoteId = newNote.id
            selectedMainTab = 2
        }
        showToast("已新建并关联笔记「\(noteTitle)」")
        return newNote
    }

    /// 新建独立 Markdown 笔记并返回（供编辑抽屉内联新建并勾选关联使用）。
    @discardableResult
    func createStandaloneNote(title: String, body: String = "", tags: [String] = []) -> SyncDeskRecord {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = SyncDeskRecord(
            kind: SyncDeskRecord.kindNote,
            title: cleanTitle.isEmpty ? "未命名笔记" : cleanTitle,
            body: body,
            created: now,
            updated: now,
            tags: tags
        )
        saveDeskRecord(note)
        return note
    }

    /// 将剪贴板文本一键保存为本地 Markdown 笔记并触发双向同步。
    @discardableResult
    func saveClipTextAsNote(_ rawText: String) -> SyncDeskRecord? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let firstLine = trimmed
            .components(separatedBy: .newlines)
            .first?
            .replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let autoTitle = firstLine.isEmpty
            ? "剪贴板摘录"
            : (firstLine.count > 28 ? String(firstLine.prefix(28)) + "…" : firstLine)
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let note = SyncDeskRecord(
            kind: SyncDeskRecord.kindNote,
            title: autoTitle,
            body: trimmed,
            created: now,
            updated: now,
            tags: ["剪贴板摘录"]
        )
        saveDeskRecord(note)
        showToast("已存入 Markdown 笔记「\(autoTitle)」")
        return note
    }

    /// 获取或从已连接电脑按需流式下载剪贴板原图/原视频本地 URL（供全屏灯箱与播放器预览）。
    func resolveOrDownloadClipMediaURL(for entry: SyncClipEntry) async -> URL? {
        guard let mediaId = entry.mediaId, PuarFormatters.isSafeMediaFileName(mediaId) else {
            return nil
        }
        let localURL = sharedStorage.clipboardMediaDirURL.appendingPathComponent(mediaId, isDirectory: false)
        if FileManager.default.fileExists(atPath: localURL.path) {
            return localURL
        }
        guard case let .connected(comp, host, port) = connectionState else {
            return nil
        }
        return try? await apiClient.downloadClipboardMediaStream(
            host: host,
            port: port,
            token: comp.token,
            mediaId: mediaId,
            destinationURL: localURL
        )
    }

    /// 从本地剪贴板快照中移除指定条目。
    func deleteClipEntry(_ entry: SyncClipEntry) {
        clipboardSnapshot.macItems.removeAll { $0.id == entry.id }
        clipboardSnapshot.phoneItems.removeAll { $0.id == entry.id }
        clipboardSnapshot.updatedAtMillis = Int64(Date().timeIntervalSince1970 * 1000)
        sharedStorage.saveClipboardSnapshot(clipboardSnapshot)
    }

    private func prependLocalPhoneClip(_ entry: SyncClipEntry) {
        let trim = ClipboardPolicyEngine.trimHistoryAndFindOrphanMedia(
            candidates: [entry] + clipboardSnapshot.phoneItems,
            maxHistoryCount: clipboardSnapshot.config.normalizedMaxCount,
            otherRetainedEntries: clipboardSnapshot.macItems
        )
        clipboardSnapshot.phoneItems = trim.retainedEntries
        clipboardSnapshot.updatedAtMillis = Int64(Date().timeIntervalSince1970 * 1000)
        sharedStorage.saveClipboardSnapshot(clipboardSnapshot)
    }

    private func uniqueDestinationURL(in dir: URL, rawName: String) -> URL {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = PuarFormatters.sanitizeFileName(rawName)
        let first = dir.appendingPathComponent(safe, isDirectory: false)
        if !FileManager.default.fileExists(atPath: first.path) { return first }
        let ext = (safe as NSString).pathExtension
        let stem = (safe as NSString).deletingPathExtension
        for idx in 1...9999 {
            let candidateName = ext.isEmpty ? "\(stem) (\(idx))" : "\(stem) (\(idx)).\(ext)"
            let url = dir.appendingPathComponent(candidateName, isDirectory: false)
            if !FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return dir.appendingPathComponent("\(UUID().uuidString.prefix(6))_\(safe)", isDirectory: false)
    }

    /// 本地目录真实存储占用统计摘要（供设置中心展示）。
    func computeLocalStorageSummary() -> PuarLocalStorageSummary {
        let notesStats = Self.directoryFileStats(at: notesVault.notesDirURL)
        let mediaStats = Self.directoryFileStats(at: notesVault.mediaDirURL)
        let receivedStats = Self.directoryFileStats(at: sharedStorage.receivedFilesDirURL)
        let clipboardStats = Self.directoryFileStats(at: sharedStorage.clipboardMediaDirURL)
        let activeNoteCount = activeDeskRecords.filter { $0.kind == SyncDeskRecord.kindNote }.count

        return PuarLocalStorageSummary(
            noteCount: max(activeNoteCount, notesStats.count),
            notesBytes: notesStats.bytes,
            noteMediaCount: mediaStats.count,
            noteMediaBytes: mediaStats.bytes,
            receivedFileCount: receivedStats.count,
            receivedFileBytes: receivedStats.bytes,
            clipboardMediaCount: clipboardStats.count,
            clipboardMediaBytes: clipboardStats.bytes
        )
    }

    private static func directoryFileStats(at dirURL: URL) -> (count: Int, bytes: Int64) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dirURL.path),
              let enumerator = fm.enumerator(
                at: dirURL,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
              ) else {
            return (0, 0)
        }
        var fileCount = 0
        var totalBytes: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else {
                continue
            }
            fileCount += 1
            totalBytes += Int64(values.fileSize ?? 0)
        }
        return (fileCount, totalBytes)
    }

    private static func makeJPEGThumbnailBase64Under24KB(from image: UIImage) -> String? {
        let maxSide: CGFloat = 220
        let scaleRatio = min(1.0, maxSide / max(image.size.width, image.size.height, 1))
        let targetSize = CGSize(
            width: max(1, floor(image.size.width * scaleRatio)),
            height: max(1, floor(image.size.height * scaleRatio))
        )
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        var quality: CGFloat = 0.76
        while quality >= 0.25 {
            if let data = resized.jpegData(compressionQuality: quality), data.count <= 17_500 {
                return data.base64EncodedString()
            }
            quality -= 0.14
        }
        return resized.jpegData(compressionQuality: 0.2)?.base64EncodedString()
    }
}

/// 本地目录（笔记库、本地图床媒体、已接收文件与剪贴板媒体缓存）的真实磁盘占用摘要。
struct PuarLocalStorageSummary: Sendable, Equatable {
    var noteCount: Int = 0
    var notesBytes: Int64 = 0
    var noteMediaCount: Int = 0
    var noteMediaBytes: Int64 = 0
    var receivedFileCount: Int = 0
    var receivedFileBytes: Int64 = 0
    var clipboardMediaCount: Int = 0
    var clipboardMediaBytes: Int64 = 0

    /// 笔记文稿与本地图床媒体合计占用字节数。
    var notesVaultTotalBytes: Int64 {
        notesBytes + noteMediaBytes
    }

    /// 全部本地持久化目录合计占用字节数。
    var totalBytes: Int64 {
        notesBytes + noteMediaBytes + receivedFileBytes + clipboardMediaBytes
    }
}
