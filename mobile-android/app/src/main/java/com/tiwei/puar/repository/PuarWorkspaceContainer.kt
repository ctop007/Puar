package com.tiwei.puar.repository

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.database.Cursor
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Environment
import android.provider.OpenableColumns
import android.util.Base64
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import com.tiwei.puar.clipboard.ClipboardPolicyEngine
import com.tiwei.puar.data.ClipEntryEntity
import com.tiwei.puar.data.DeskRecordEntity
import com.tiwei.puar.data.PairingPreferencesStore
import com.tiwei.puar.data.PuarDatabase
import com.tiwei.puar.data.SecurePairingStore
import com.tiwei.puar.data.SnippetEntity
import com.tiwei.puar.data.SnippetGroupEntity
import com.tiwei.puar.data.TransferHistoryEntity
import com.tiwei.puar.discovery.AutoReconnectStateMachine
import com.tiwei.puar.discovery.HttpComputerProbeGateway
import com.tiwei.puar.discovery.LanDiscoveryMonitor
import com.tiwei.puar.discovery.PuarConnectionState
import com.tiwei.puar.protocol.ClipboardSyncConfig
import com.tiwei.puar.protocol.ComputerAddress
import com.tiwei.puar.protocol.DiscoveredComputer
import com.tiwei.puar.protocol.NotesSyncRequest
import com.tiwei.puar.protocol.OutboxFileItem
import com.tiwei.puar.protocol.PairRequestPayload
import com.tiwei.puar.protocol.PairedComputer
import com.tiwei.puar.protocol.PuarApiClient
import com.tiwei.puar.protocol.PuarApiException
import com.tiwei.puar.protocol.PuarFormatters
import com.tiwei.puar.protocol.QrPairPayload
import com.tiwei.puar.protocol.SyncClipEntry
import com.tiwei.puar.protocol.SyncDeskRecord
import com.tiwei.puar.protocol.SyncSnippet
import com.tiwei.puar.protocol.SyncSnippetGroup
import com.tiwei.puar.protocol.TodoPriority
import com.tiwei.puar.protocol.TransferDirection
import com.tiwei.puar.protocol.TransferJobItem
import com.tiwei.puar.protocol.TransferJobStatus
import com.tiwei.puar.service.FloatingQuickPasteManager
import com.tiwei.puar.service.PuarQuickInputAccessibilityService
import com.tiwei.puar.service.PuarSyncForegroundService
import com.tiwei.puar.vault.MarkdownMediaParser
import com.tiwei.puar.vault.NotesMergeEngine
import com.tiwei.puar.vault.NotesVaultStorage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.util.Locale
import java.util.UUID

/**
 * 快捷粘贴执行结果（区分无障碍直接上屏填入与写入系统剪贴板提示）。
 */
enum class QuickPasteOutcome(val feedbackMessage: String) {
    DIRECT_INSERTED("已直接填入当前输入框"),
    COPIED_TO_CLIPBOARD("已复制到系统剪贴板，可直接粘贴"),
    IMAGE_COPIED("图片已写入剪贴板，可在目标输入框长按粘贴"),
    FAILED("粘贴失败，请重试"),
}

/**
 * 本地各模块真实存储占用统计快照（供设置中心「数据与本地存储」展示）。
 */
data class LocalStorageSummary(
    val noteCount: Int,
    val notesTextBytes: Long = 0L,
    val vaultMediaCount: Int,
    val vaultMediaBytes: Long,
    val receivedFileCount: Int,
    val receivedFileBytes: Long,
    val clipboardCacheBytes: Long,
) {
    /** NotesVault 总占用字节数（Markdown 文稿 + 本地图床媒体）。 */
    val notesVaultTotalBytes: Long
        get() = notesTextBytes + vaultMediaBytes

    val totalBytes: Long
        get() = notesTextBytes + vaultMediaBytes + receivedFileBytes + clipboardCacheBytes
}

/**
 * Puar Android 跨端互联与三大核心业务（双向快传、Todo & Markdown 本地图床笔记、跨端剪贴板速贴）总控工作区。
 */
class PuarWorkspaceContainer(context: Context) {
    val appContext: Context = context.applicationContext
    val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    val apiClient: PuarApiClient = PuarApiClient()
    val prefsStore: PairingPreferencesStore = SecurePairingStore(appContext)
    val database: PuarDatabase = PuarDatabase.getInstance(appContext)

    /** 严格符合规范的本地 `NotesVault/` 文件系统图床目录（含 `notes/` 与 `media/`）。 */
    val notesVault: NotesVaultStorage = NotesVaultStorage(File(appContext.filesDir, "NotesVault"))

    /** 剪贴板图片与视频原文件本地缓存目录。 */
    val clipboardMediaDir: File = File(appContext.filesDir, "ClipboardMedia").apply { mkdirs() }

    /** 接收自电脑端快传文件的保存目录。 */
    val receivedFilesDir: File
        get() = (appContext.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
            ?: File(appContext.filesDir, "ReceivedFiles")).apply { mkdirs() }

    /** 边缘吸附轻量悬浮速贴球控制器。 */
    val floatingOverlay: FloatingQuickPasteManager by lazy {
        FloatingQuickPasteManager(appContext, this)
    }

    private val notesSyncMutex = Mutex()
    private val clipboardSyncMutex = Mutex()
    private var lastPushedClipFingerprint: String = ""

    private val _toastEvents = MutableSharedFlow<String>(extraBufferCapacity = 16)
    val toastEvents: SharedFlow<String> = _toastEvents.asSharedFlow()

    private val _transferJobs = MutableStateFlow<List<TransferJobItem>>(emptyList())
    val transferJobs: StateFlow<List<TransferJobItem>> = _transferJobs.asStateFlow()

    private val _outboxItems = MutableStateFlow<List<OutboxFileItem>>(emptyList())
    val outboxItems: StateFlow<List<OutboxFileItem>> = _outboxItems.asStateFlow()

    private val _clipboardConfig = MutableStateFlow(prefsStore.loadClipboardConfig())
    val clipboardConfig: StateFlow<ClipboardSyncConfig> = _clipboardConfig.asStateFlow()

    private val _isSyncingNotes = MutableStateFlow(false)
    val isSyncingNotes: StateFlow<Boolean> = _isSyncingNotes.asStateFlow()

    private val _isSyncingClipboard = MutableStateFlow(false)
    val isSyncingClipboard: StateFlow<Boolean> = _isSyncingClipboard.asStateFlow()

    private val _lastSyncSummary = MutableStateFlow("本地就绪")
    val lastSyncSummary: StateFlow<String> = _lastSyncSummary.asStateFlow()

    private val _backgroundServiceEnabled = MutableStateFlow(prefsStore.isBackgroundServiceEnabled())
    val backgroundServiceEnabled: StateFlow<Boolean> = _backgroundServiceEnabled.asStateFlow()

    private val _floatingBubbleEnabled = MutableStateFlow(prefsStore.isFloatingBubbleEnabled())
    val floatingBubbleEnabled: StateFlow<Boolean> = _floatingBubbleEnabled.asStateFlow()

    private val _themeAccentRgb = MutableStateFlow(prefsStore.getThemeAccentRgb())
    val themeAccentRgb: StateFlow<Int> = _themeAccentRgb.asStateFlow()

    /** 待办与笔记活跃记录流（自动过滤软删除墓碑）。 */
    val activeDeskRecords: StateFlow<List<SyncDeskRecord>> = database.deskRecordDao()
        .observeActiveRecords()
        .map { list -> list.map { it.toProtocolModel() } }
        .stateIn(scope, SharingStarted.Eagerly, emptyList())

    /** 跨端剪贴板全部缓存流。 */
    val allClipEntries: StateFlow<List<SyncClipEntry>> = database.clipEntryDao()
        .observeAllClips()
        .map { list -> list.map { it.toProtocolModel() } }
        .stateIn(scope, SharingStarted.Eagerly, emptyList())

    /** 常用片段分组流。 */
    val snippetGroups: StateFlow<List<SyncSnippetGroup>> = database.snippetDao()
        .observeGroups()
        .map { list -> list.map { it.toProtocolModel() } }
        .stateIn(scope, SharingStarted.Eagerly, emptyList())

    /** 常用片段条目流。 */
    val snippets: StateFlow<List<SyncSnippet>> = database.snippetDao()
        .observeSnippets()
        .map { list -> list.map { it.toProtocolModel() } }
        .stateIn(scope, SharingStarted.Eagerly, emptyList())

    /** 快传收发历史记录流。 */
    val transferHistory: StateFlow<List<TransferHistoryEntity>> = database.transferHistoryDao()
        .observeRecentHistory()
        .stateIn(scope, SharingStarted.Lazily, emptyList())

    /** 一次授权同网无感自动重连状态机。 */
    val reconnectMachine: AutoReconnectStateMachine = AutoReconnectStateMachine(
        gateway = HttpComputerProbeGateway(apiClient),
        onPersistPairedComputer = { updated ->
            prefsStore.savePairedComputer(updated)
        },
        onAutoConnected = { _, _, _ ->
            // 一旦同网无感自动连上电脑，立即并发触发笔记图床双向增量同步与剪贴板/常用片段同步
            scope.launch {
                launch { syncNotesNow(silent = true) }
                launch { syncClipboardNow(silent = true) }
                launch { refreshOutbox(silent = true) }
            }
        },
    )

    val connectionState: StateFlow<PuarConnectionState> = reconnectMachine.state

    /** 局域网 UDP 52311 + Bonjour mDNS 双通道发现监听器。 */
    val discoveryMonitor: LanDiscoveryMonitor = LanDiscoveryMonitor(
        context = appContext,
        scope = scope,
        onComputerFound = { discovered ->
            reconnectMachine.onDiscoveredComputers(discovered)
        },
    )

    val discoveredComputers: StateFlow<List<DiscoveredComputer>> = discoveryMonitor.computers

    init {
        scope.launch {
            bootstrapNotesVault()
            val saved = prefsStore.loadPairedComputer()
            reconnectMachine.bindPairedComputer(saved)
            discoveryMonitor.start()
            if (saved != null) {
                reconnectMachine.attemptReconnect()
            }
            if (_floatingBubbleEnabled.value && FloatingQuickPasteManager.canDrawOverlays(appContext)) {
                floatingOverlay.showBubble()
            }
        }
    }

    fun postToast(message: String) {
        _toastEvents.tryEmit(message)
    }

    // ==================== 一、设备发现、首次授权配对与永久同网自动连接 ====================

    /** 主动发送局域网探测包并尝试无感重连已绑定电脑（默认静默核验，避免前台切换时顶栏闪烁）。 */
    fun triggerDiscoveryAndReconnect(userInitiated: Boolean = false) {
        discoveryMonitor.sendImmediateProbe()
        scope.launch {
            reconnectMachine.attemptReconnect(userInitiated = userInitiated)
        }
    }

    /** 扫码配对（兼容 `puardrop://pair?...` 与 `http://host:port/?...` 一码通扫二维码）。 */
    suspend fun pairWithQrText(rawQrText: String): Result<PairedComputer> {
        val payload = QrPairPayload.tryParse(rawQrText)
            ?: return Result.failure(PuarApiException("无法识别此二维码，请扫描电脑端 Puar 快传二维码"))
        return runCatching {
            val reachableHost = findFirstReachableHost(payload.hosts, payload.port, payload.deviceId)
            val paired = apiClient.pair(
                host = reachableHost,
                port = payload.port,
                allHosts = payload.hosts,
                payload = PairRequestPayload(
                    mode = "qr",
                    qrCode = payload.qrCode,
                    clientId = prefsStore.getOrCreateClientId(),
                    clientName = prefsStore.getClientName(),
                ),
            )
            prefsStore.savePairedComputer(paired)
            reconnectMachine.bindPairedComputer(paired, markConnectedHost = reachableHost)
            ensureForegroundServiceIfEnabled()
            postToast("已配对连接「${paired.deviceName}」，此后同网将自动无感连接")
            paired
        }
    }

    /** 通过局域网发现的电脑或手动输入的 IP + 6 位连接密码（或免密开放模式）完成配对绑定。 */
    suspend fun pairWithAddressAndPasscode(
        hosts: List<String>,
        port: Int,
        passcode: String?,
        expectedDeviceId: String? = null,
    ): Result<PairedComputer> {
        return runCatching {
            val reachableHost = findFirstReachableHost(hosts, port, expectedDeviceId)
            val cleanCode = passcode?.trim().orEmpty()
            val paired = apiClient.pair(
                host = reachableHost,
                port = port,
                allHosts = hosts,
                payload = PairRequestPayload(
                    mode = if (cleanCode.isNotEmpty()) "passcode" else "open",
                    passcode = cleanCode.ifEmpty { null },
                    clientId = prefsStore.getOrCreateClientId(),
                    clientName = prefsStore.getClientName(),
                ),
            )
            prefsStore.savePairedComputer(paired)
            reconnectMachine.bindPairedComputer(paired, markConnectedHost = reachableHost)
            ensureForegroundServiceIfEnabled()
            postToast("已成功绑定「${paired.deviceName}」")
            paired
        }
    }

    /** 解析用户手动输入的 IP/端口地址并配对连接。 */
    suspend fun pairWithManualInput(rawAddress: String, passcode: String?): Result<PairedComputer> {
        val parsed = ComputerAddress.tryParse(rawAddress)
            ?: return Result.failure(PuarApiException("请输入有效的电脑局域网 IP 地址（例如 192.168.1.10 或 192.168.1.10:52310）"))
        return pairWithAddressAndPasscode(
            hosts = listOf(parsed.host),
            port = parsed.port,
            passcode = passcode,
        )
    }

    /** 暂停或恢复自动连接。 */
    fun togglePauseConnection(paused: Boolean) {
        scope.launch {
            val current = connectionState.value
            if (paused && current is PuarConnectionState.Connected) {
                apiClient.disconnect(current.activeHost, current.activePort, current.computer.token)
            }
            reconnectMachine.setPaused(paused)
            postToast(if (paused) "已暂停跨端自动连接" else "已恢复同网自动连接")
        }
    }

    /** 解除本机保存的受信任电脑绑定记录。 */
    fun unbindPairedComputer() {
        scope.launch {
            val current = connectionState.value
            if (current is PuarConnectionState.Connected) {
                apiClient.disconnect(current.activeHost, current.activePort, current.computer.token)
            }
            prefsStore.savePairedComputer(null)
            prefsStore.setNotesSyncSince(0L)
            prefsStore.setClipboardSyncSince(0L)
            reconnectMachine.bindPairedComputer(null)
            _outboxItems.value = emptyList()
            postToast("已解除电脑绑定")
        }
    }

    /** 修改手机在电脑端显示的设备名称。 */
    fun updatePhoneDisplayName(newName: String) {
        val cleaned = newName.trim().take(48)
        if (cleaned.isEmpty()) return
        prefsStore.setClientName(cleaned)
        scope.launch {
            val active = activeEndpointOrNull() ?: return@launch
            runCatching {
                apiClient.updateClientName(
                    host = active.second,
                    port = active.third,
                    token = active.first.token,
                    deviceId = active.first.deviceId,
                    clientName = cleaned,
                )
            }
            postToast("本机名称已更新为「$cleaned」")
        }
    }

    private suspend fun findFirstReachableHost(
        hosts: List<String>,
        port: Int,
        expectedDeviceId: String?,
    ): String {
        val candidates = hosts.map { it.trim() }.filter { it.isNotEmpty() }.distinct()
        if (candidates.isEmpty()) throw PuarApiException("没有可用的电脑局域网地址")
        for (host in candidates) {
            val info = runCatching { apiClient.fetchInfo(host, port) }.getOrNull() ?: continue
            if (expectedDeviceId == null || info.deviceId == expectedDeviceId) {
                return host
            }
        }
        throw PuarApiException("无法连接到 ${candidates.first()}:$port，请确认手机与电脑处于同一 Wi-Fi 且电脑已开启快传")
    }

    private fun activeEndpointOrNull(): Triple<PairedComputer, String, Int>? {
        val st = connectionState.value
        return if (st is PuarConnectionState.Connected) {
            Triple(st.computer, st.activeHost, st.activePort)
        } else {
            null
        }
    }

    // ==================== 二、双向高速流式文件快传 ====================

    /** 将系统相册、文件选择器或「分享到 Puar」传入的多个 URI 加入流式上传队列。 */
    fun enqueueUploadUris(uris: List<Uri>) {
        if (uris.isEmpty()) return
        scope.launch {
            val active = ensureConnectedEndpoint() ?: run {
                postToast("尚未连接电脑，请确认与已配对电脑在同一 Wi-Fi")
                return@launch
            }
            for (uri in uris) {
                val meta = resolveUriMetadata(uri)
                val jobId = UUID.randomUUID().toString().lowercase()
                val job = TransferJobItem(
                    id = jobId,
                    direction = TransferDirection.UPLOAD,
                    fileName = meta.fileName,
                    localPath = uri.toString(),
                    mimeType = meta.mimeType,
                    totalBytes = meta.sizeBytes,
                    status = TransferJobStatus.QUEUED,
                )
                prependTransferJob(job)
                launch {
                    executeStreamingUriUpload(job, uri, meta, active)
                }
            }
        }
    }

    private suspend fun executeStreamingUriUpload(
        job: TransferJobItem,
        uri: Uri,
        meta: ResolvedUriMeta,
        endpoint: Triple<PairedComputer, String, Int>,
    ) {
        val (computer, host, port) = endpoint
        updateTransferJob(job.id) { it.copy(status = TransferJobStatus.RUNNING, errorMessage = null) }
        try {
            // 若无法直接获知流长度（罕见虚拟 Provider），先流式落入临时缓存文件测出精确字节长度，依然零内存膨胀
            val tempCopy: File?
            val exactSize: Long
            if (meta.sizeBytes >= 0L) {
                tempCopy = null
                exactSize = meta.sizeBytes
            } else {
                val staged = withContext(Dispatchers.IO) {
                    val tmp = File(appContext.cacheDir, "upload_stage_${job.id}.part")
                    appContext.contentResolver.openInputStream(uri)?.use { input ->
                        tmp.outputStream().buffered(128 * 1024).use { output -> input.copyTo(output, 128 * 1024) }
                    } ?: throw PuarApiException("无法读取所选文件")
                    tmp
                }
                tempCopy = staged
                exactSize = staged.length()
                updateTransferJob(job.id) { it.copy(totalBytes = exactSize) }
            }

            try {
                // 先请求 /api/upload/receipt 防重预检
                val receipt = apiClient.checkUploadReceipt(
                    host = host,
                    port = port,
                    token = computer.token,
                    requestId = job.id,
                    fileName = meta.fileName,
                    expectedBytes = exactSize,
                )
                val finalFileName = if (receipt.received && receipt.bytes == exactSize) {
                    receipt.savedName ?: meta.fileName
                } else {
                    val uploaded = apiClient.uploadFileStream(
                        host = host,
                        port = port,
                        token = computer.token,
                        requestId = job.id,
                        fileName = meta.fileName,
                        totalBytes = exactSize,
                        clientName = prefsStore.getClientName(),
                        openStream = {
                            if (tempCopy != null) {
                                FileInputStream(tempCopy)
                            } else {
                                appContext.contentResolver.openInputStream(uri)
                                    ?: throw PuarApiException("无法打开本地文件流")
                            }
                        },
                        onProgress = { sent, speed ->
                            updateTransferJob(job.id) {
                                it.copy(
                                    transferredBytes = sent,
                                    bytesPerSecond = speed,
                                    updatedAtMillis = System.currentTimeMillis(),
                                )
                            }
                        },
                    )
                    uploaded.fileName
                }

                updateTransferJob(job.id) {
                    it.copy(
                        fileName = finalFileName,
                        transferredBytes = exactSize,
                        status = TransferJobStatus.COMPLETED,
                    )
                }
                database.transferHistoryDao().insert(
                    TransferHistoryEntity(
                        id = job.id,
                        fileName = finalFileName,
                        savedPath = uri.toString(),
                        sizeBytes = exactSize,
                        direction = TransferDirection.UPLOAD.name,
                        peerDeviceName = computer.deviceName,
                        completedAt = System.currentTimeMillis(),
                    ),
                )
            } finally {
                tempCopy?.delete()
            }
        } catch (e: PuarApiException) {
            if (e.connectionLost) reconnectMachine.reportTransientNetworkError(e.message)
            updateTransferJob(job.id) {
                it.copy(status = TransferJobStatus.FAILED, errorMessage = e.message)
            }
            postToast("发送失败：${e.message}")
        } catch (e: Exception) {
            updateTransferJob(job.id) {
                it.copy(status = TransferJobStatus.FAILED, errorMessage = e.message ?: "发送异常")
            }
        }
    }

    /** 刷新电脑端待发往本手机的文件列表（`GET /api/outbox`）。 */
    suspend fun refreshOutbox(silent: Boolean = false) {
        val active = activeEndpointOrNull() ?: return
        try {
            val items = apiClient.fetchOutbox(active.second, active.third, active.first.token)
            _outboxItems.value = items
        } catch (e: PuarApiException) {
            if (e.connectionLost) reconnectMachine.reportTransientNetworkError(e.message)
            if (!silent) postToast(e.message)
        }
    }

    /** 流式下载单个电脑发来的文件并自动确认签收（`GET /api/outbox/download/<id>` + `POST /api/outbox/ack`）。 */
    fun downloadOutboxItem(item: OutboxFileItem) {
        scope.launch {
            val (computer, host, port) = ensureConnectedEndpoint() ?: run {
                postToast("电脑未连接，无法下载")
                return@launch
            }
            val safeName = PuarFormatters.sanitizeFileName(item.fileName)
            val destFile = resolveUniqueFile(receivedFilesDir, safeName)
            val jobId = UUID.randomUUID().toString().lowercase()
            val job = TransferJobItem(
                id = jobId,
                remoteId = item.id,
                direction = TransferDirection.DOWNLOAD,
                fileName = destFile.name,
                localPath = destFile.absolutePath,
                mimeType = item.mimeType,
                totalBytes = item.size,
                status = TransferJobStatus.RUNNING,
            )
            prependTransferJob(job)
            try {
                apiClient.downloadOutboxFileStream(
                    host = host,
                    port = port,
                    token = computer.token,
                    itemId = item.id,
                    destinationFile = destFile,
                    expectedBytes = item.size,
                    onProgress = { received, speed ->
                        updateTransferJob(jobId) {
                            it.copy(
                                transferredBytes = received,
                                bytesPerSecond = speed,
                                updatedAtMillis = System.currentTimeMillis(),
                            )
                        }
                    },
                )
                runCatching { apiClient.ackOutboxItem(host, port, computer.token, item.id) }
                updateTransferJob(jobId) {
                    it.copy(
                        transferredBytes = destFile.length(),
                        status = TransferJobStatus.COMPLETED,
                    )
                }
                database.transferHistoryDao().insert(
                    TransferHistoryEntity(
                        id = jobId,
                        fileName = destFile.name,
                        savedPath = destFile.absolutePath,
                        sizeBytes = destFile.length(),
                        direction = TransferDirection.DOWNLOAD.name,
                        peerDeviceName = computer.deviceName,
                        completedAt = System.currentTimeMillis(),
                    ),
                )
                refreshOutbox(silent = true)
                postToast("已接收「${destFile.name}」")
            } catch (e: PuarApiException) {
                if (e.connectionLost) reconnectMachine.reportTransientNetworkError(e.message)
                updateTransferJob(jobId) {
                    it.copy(status = TransferJobStatus.FAILED, errorMessage = e.message)
                }
                postToast(e.message)
            }
        }
    }

    /** 将多个电脑待发文件流式打包为单个 ZIP 归档下载并批量签收（`GET /api/outbox/archive`）。 */
    fun downloadAllOutboxAsArchive() {
        val currentItems = _outboxItems.value
        if (currentItems.isEmpty()) return
        scope.launch {
            val (computer, host, port) = ensureConnectedEndpoint() ?: run {
                postToast("电脑未连接，无法批量下载")
                return@launch
            }
            val zipFile = resolveUniqueFile(receivedFilesDir, "Puar快传_${currentItems.size}个文件.zip")
            val estimatedTotal = currentItems.sumOf { it.size }
            val jobId = UUID.randomUUID().toString().lowercase()
            prependTransferJob(
                TransferJobItem(
                    id = jobId,
                    direction = TransferDirection.DOWNLOAD,
                    fileName = zipFile.name,
                    localPath = zipFile.absolutePath,
                    mimeType = "application/zip",
                    totalBytes = estimatedTotal,
                    status = TransferJobStatus.RUNNING,
                ),
            )
            try {
                val ids = currentItems.map { it.id }
                apiClient.downloadOutboxArchiveStream(
                    host = host,
                    port = port,
                    token = computer.token,
                    itemIds = ids,
                    destinationFile = zipFile,
                    onProgress = { received, speed ->
                        updateTransferJob(jobId) {
                            it.copy(transferredBytes = received, bytesPerSecond = speed)
                        }
                    },
                )
                ids.forEach { id ->
                    runCatching { apiClient.ackOutboxItem(host, port, computer.token, id) }
                }
                updateTransferJob(jobId) {
                    it.copy(
                        totalBytes = zipFile.length(),
                        transferredBytes = zipFile.length(),
                        status = TransferJobStatus.COMPLETED,
                    )
                }
                database.transferHistoryDao().insert(
                    TransferHistoryEntity(
                        id = jobId,
                        fileName = zipFile.name,
                        savedPath = zipFile.absolutePath,
                        sizeBytes = zipFile.length(),
                        direction = TransferDirection.DOWNLOAD.name,
                        peerDeviceName = computer.deviceName,
                        completedAt = System.currentTimeMillis(),
                    ),
                )
                refreshOutbox(silent = true)
                postToast("已批量打包下载 ${ids.size} 个文件")
            } catch (e: PuarApiException) {
                updateTransferJob(jobId) {
                    it.copy(status = TransferJobStatus.FAILED, errorMessage = e.message)
                }
                postToast(e.message)
            }
        }
    }

    /** 快速发送一段文字到电脑（同时按同步策略推送到跨端剪贴板）。 */
    fun sendQuickTextToComputer(text: String) {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return
        scope.launch {
            val (computer, host, port) = ensureConnectedEndpoint() ?: run {
                postToast("尚未连接电脑")
                return@launch
            }
            try {
                apiClient.sendQuickText(host, port, computer.token, trimmed)
                pushTextToCrossClipboard(trimmed, silent = true)
                postToast("已发送到「${computer.deviceName}」")
            } catch (e: PuarApiException) {
                postToast(e.message)
            }
        }
    }

    /** 构造电脑待发文件缩略图或在线预览 URL。 */
    fun getOutboxThumbUrl(itemId: String): String? {
        val (comp, host, port) = activeEndpointOrNull() ?: return null
        return apiClient.buildOutboxThumbUrl(host, port, comp.token, itemId)
    }

    fun getOutboxPreviewUrl(itemId: String): String? {
        val (comp, host, port) = activeEndpointOrNull() ?: return null
        return apiClient.buildOutboxPreviewUrl(host, port, comp.token, itemId)
    }

    // ==================== 三、Todo 与 Markdown 本地图床笔记 + 双向自动同步 ====================

    private suspend fun bootstrapNotesVault() = withContext(Dispatchers.IO) {
        val existingInDb = database.deskRecordDao().getAllIncludingDeleted()
        val diskRecords = notesVault.scanAllMarkdownRecords()
        if (existingInDb.isEmpty() && diskRecords.isNotEmpty()) {
            database.deskRecordDao().upsertAll(
                diskRecords.map { DeskRecordEntity.fromProtocolModel(it, dirty = true) },
            )
            return@withContext
        }
        if (existingInDb.isEmpty() && diskRecords.isEmpty()) {
            val now = System.currentTimeMillis()
            val welcomeNoteId = UUID.randomUUID().toString().lowercase()
            val welcomeNote = SyncDeskRecord(
                id = welcomeNoteId,
                kind = SyncDeskRecord.KIND_NOTE,
                title = "欢迎使用 Puar 跨端 Markdown 笔记",
                body = buildString {
                    appendLine("# 温润原生的跨端知识库")
                    appendLine()
                    appendLine("所有笔记均以标准 `.md` 文件保存在本地 `NotesVault/notes/` 目录，插入的照片与视频按内容哈希存储在 `NotesVault/media/` 本地图床。")
                    appendLine()
                    appendLine("- 支持 **实时渲染预览** 与快捷格式工具栏")
                    appendLine("- 支持拍照、相册原图与视频内联播放")
                    appendLine("- 与 Mac 同处一局域网时自动无感增量同步，并发编辑零丢失")
                    appendLine()
                    appendLine("#Puar #跨端笔记")
                },
                created = now - 60_000L,
                updated = now - 60_000L,
                pinned = true,
                tags = listOf("Puar", "跨端笔记"),
            )
            val sampleTodo1 = SyncDeskRecord(
                id = UUID.randomUUID().toString().lowercase(),
                kind = SyncDeskRecord.KIND_TODO,
                title = "在电脑端开启 Puar 快传，扫码完成首次绑定",
                body = "首次授权后手机将记住信任令牌，此后同局域网无需扫码自动连接。",
                created = now - 30_000L,
                updated = now - 30_000L,
                priority = TodoPriority.HIGH.code,
                scheduled = now + 3_600_000L,
                noteIDs = listOf(welcomeNoteId),
            )
            val sampleTodo2 = SyncDeskRecord(
                id = UUID.randomUUID().toString().lowercase(),
                kind = SyncDeskRecord.KIND_TODO,
                title = "试试开启边缘吸附悬浮速贴球，一键填入电脑剪贴板与常用片段",
                body = "",
                created = now - 10_000L,
                updated = now - 10_000L,
                priority = TodoPriority.MEDIUM.code,
            )
            listOf(welcomeNote, sampleTodo1, sampleTodo2).forEach { rec ->
                notesVault.writeRecordMarkdown(rec)
                database.deskRecordDao().upsert(DeskRecordEntity.fromProtocolModel(rec, dirty = false))
            }
        }
    }

    /** 保存新建或编辑后的待办/Markdown 笔记（自动提取图床引用与 `#tag` 标签，落盘 `.md` 并触发增量同步）。 */
    fun saveDeskRecord(record: SyncDeskRecord) {
        scope.launch(Dispatchers.IO) {
            val now = System.currentTimeMillis()
            val mediaRefs = MarkdownMediaParser.extractMediaRefs(record.body, notesVault.mediaDir)
            val mergedTags = MarkdownMediaParser.extractInlineTags(record.body, record.tags)
            val normalized = record.copy(
                title = record.title.trim().ifEmpty {
                    if (record.kind == SyncDeskRecord.KIND_TODO) "新待办事项" else "未命名笔记"
                },
                updated = maxOf(now, record.updated),
                tags = mergedTags,
                mediaRefs = mediaRefs,
            )
            notesVault.writeRecordMarkdown(normalized)
            database.deskRecordDao().upsert(DeskRecordEntity.fromProtocolModel(normalized, dirty = true))
            syncNotesNow(silent = true)
        }
    }

    /** 切换待办事项完成状态。 */
    fun toggleTodoCompleted(record: SyncDeskRecord) {
        val now = System.currentTimeMillis()
        val nextCompleted = if (record.completed == null) now else null
        saveDeskRecord(record.copy(completed = nextCompleted, updated = now))
    }

    /** 调整待办排序权重（上移 / 下移）。 */
    fun adjustTodoOrder(record: SyncDeskRecord, delta: Double) {
        val currentOrder = record.sortOrder ?: 0.0
        saveDeskRecord(record.copy(sortOrder = currentOrder + delta, updated = System.currentTimeMillis()))
    }

    /** 软删除待办或笔记（写入 `deletedAt` 墓碑并移除本地 `.md` 文件，同步给电脑端防复活）。 */
    fun softDeleteDeskRecord(recordId: String) {
        scope.launch(Dispatchers.IO) {
            val existing = database.deskRecordDao().getById(recordId)?.toProtocolModel() ?: return@launch
            val now = System.currentTimeMillis()
            val tombstone = existing.copy(
                updated = now,
                deletedAt = now,
            )
            notesVault.writeRecordMarkdown(tombstone)
            database.deskRecordDao().upsert(DeskRecordEntity.fromProtocolModel(tombstone, dirty = true))
            postToast("已移至回收墓碑并同步删除")
            syncNotesNow(silent = true)
        }
    }

    /** 将拍照、录像或系统相册选择的图片/视频导入 `NotesVault/media/<sha256>.<ext>` 并返回 Markdown 文本片段。 */
    suspend fun importMediaUriIntoNotesVault(uri: Uri, forceVideo: Boolean = false): Result<String> =
        withContext(Dispatchers.IO) {
            runCatching {
                val meta = resolveUriMetadata(uri)
                val ext = meta.fileName.substringAfterLast('.', "").takeIf { it.isNotBlank() }
                    ?: MimeTypeMap.getSingleton().getExtensionFromMimeType(meta.mimeType)
                    ?: if (forceVideo || meta.mimeType.startsWith("video/")) "mp4" else "jpg"
                val isVideo = forceVideo || meta.mimeType.startsWith("video/")
                val alt = meta.fileName.substringBeforeLast('.').takeIf { it.isNotBlank() } ?: "媒体"
                val (markdownLine, _) = notesVault.importMediaStream(
                    extension = ext,
                    altLabel = alt,
                    isVideo = isVideo,
                    openStream = {
                        appContext.contentResolver.openInputStream(uri)
                            ?: throw PuarApiException("无法读取所选媒体文件")
                    },
                )
                markdownLine
            }
        }

    /**
     * 执行待办与 Markdown 笔记 + 本地目录图床双向增量同步：
     * 1. `POST /api/sync/notes` 交换增量元数据与软删除墓碑；
     * 2. 通过 `NotesMergeEngine` 执行 LWW 与并发修改冲突副本零丢失保护合并；
     * 3. `PUT /api/sync/media/<filename>` 流式上传电脑端缺失的图床图片/视频；
     * 4. `GET /api/sync/media/<filename>` 流式下载本机缺失的图床图片/视频。
     */
    suspend fun syncNotesNow(silent: Boolean = false) {
        val (computer, host, port) = activeEndpointOrNull() ?: run {
            if (!silent) postToast("请先连接电脑后再同步笔记")
            return
        }
        if (notesSyncMutex.isLocked && silent) return
        notesSyncMutex.withLock {
            _isSyncingNotes.value = true
            try {
                withContext(Dispatchers.IO) {
                    val since = prefsStore.getNotesSyncSince()
                    val dirtyEntities = database.deskRecordDao().getChangedRecordsSince(since)
                    val outgoingChanges = dirtyEntities.map { it.toProtocolModel() }
                    val req = NotesSyncRequest(
                        since = since,
                        clientTime = System.currentTimeMillis(),
                        changes = outgoingChanges,
                    )
                    val resp = apiClient.syncNotes(host, port, computer.token, req)

                    val allLocal = database.deskRecordDao().getAllIncludingDeleted().map { it.toProtocolModel() }
                    val outcome = NotesMergeEngine.merge(
                        localRecords = allLocal,
                        remoteChanges = resp.changes,
                        sinceMillis = since,
                    )

                    val conflictIdSet = outcome.generatedConflictCopies.map { it.id }.toSet()
                    if (outcome.recordsToPersist.isNotEmpty()) {
                        val entities = outcome.recordsToPersist.map { rec ->
                            notesVault.writeRecordMarkdown(rec)
                            DeskRecordEntity.fromProtocolModel(rec, dirty = rec.id in conflictIdSet)
                        }
                        database.deskRecordDao().upsertAll(entities)
                    }

                    // 清除本轮已成功推送记录的 dirty 标记（冲突副本除外，留待回传电脑）
                    val pushedCleanIds = dirtyEntities.map { it.id }.filterNot { it in conflictIdSet }
                    if (pushedCleanIds.isNotEmpty()) {
                        database.deskRecordDao().clearDirtyFlags(pushedCleanIds)
                    }

                    // 流式上传电脑端缺失的本地图床媒体
                    for (missingPath in resp.missingOnServerMedia) {
                        val fileName = missingPath.removePrefix("media/").trim()
                        val localFile = notesVault.resolveMediaFile(fileName)
                        if (localFile != null && localFile.exists() && localFile.isFile) {
                            val sha = fileName.substringBefore('.')
                            runCatching {
                                apiClient.uploadNotesMediaStream(
                                    host = host,
                                    port = port,
                                    token = computer.token,
                                    fileName = fileName,
                                    sha256 = sha,
                                    mediaFile = localFile,
                                )
                            }
                        }
                    }

                    // 流式下载手机端缺失的图床媒体
                    val serverAvailableNames = resp.availableOnServerMedia
                        .map { it.removePrefix("media/").trim() }
                        .filter { it.isNotEmpty() }
                    val candidatesToDownload = (outcome.requiredMediaFileNames + serverAvailableNames).distinct()
                    for (fileName in candidatesToDownload) {
                        if (!notesVault.hasMediaFile(fileName)) {
                            val dest = notesVault.resolveMediaFile(fileName) ?: continue
                            runCatching {
                                apiClient.downloadNotesMediaStream(
                                    host = host,
                                    port = port,
                                    token = computer.token,
                                    fileName = fileName,
                                    destinationFile = dest,
                                )
                            }
                        }
                    }

                    if (resp.serverTime > 0L) {
                        prefsStore.setNotesSyncSince(resp.serverTime)
                    }
                    // 若本轮派生了冲突副本，立即追加一轮轻量推送把冲突副本同步给电脑端
                    if (outcome.generatedConflictCopies.isNotEmpty()) {
                        runCatching {
                            val followUp = apiClient.syncNotes(
                                host = host,
                                port = port,
                                token = computer.token,
                                request = NotesSyncRequest(
                                    since = resp.serverTime,
                                    clientTime = System.currentTimeMillis(),
                                    changes = outcome.generatedConflictCopies,
                                ),
                            )
                            database.deskRecordDao().clearDirtyFlags(outcome.generatedConflictCopies.map { it.id })
                            if (followUp.serverTime > 0L) prefsStore.setNotesSyncSince(followUp.serverTime)
                        }
                    }
                }
                _lastSyncSummary.value = "笔记与待办已同步"
                if (!silent) postToast("笔记与图床媒体双向同步完成")
            } catch (e: PuarApiException) {
                if (e.connectionLost) reconnectMachine.reportTransientNetworkError(e.message)
                if (!silent && e.statusCode != 404) postToast("笔记同步失败：${e.message}")
            } finally {
                _isSyncingNotes.value = false
            }
        }
    }

    // ==================== 四、跨端剪贴板、常用片段与快捷输入面板 ====================

    /**
     * 从电脑端拉取主控剪贴板策略（`maxHistoryCount`, `syncText/Image/Video`, `syncSnippets`）、
     * 双端剪贴板列表及常用片段，并自动执行 FIFO 容量裁剪与孤立媒体回收。
     */
    suspend fun syncClipboardNow(silent: Boolean = false) {
        val (computer, host, port) = activeEndpointOrNull() ?: run {
            if (!silent) postToast("请先连接电脑后再同步剪贴板")
            return
        }
        if (clipboardSyncMutex.isLocked && silent) return
        clipboardSyncMutex.withLock {
            _isSyncingClipboard.value = true
            try {
                withContext(Dispatchers.IO) {
                    val since = prefsStore.getClipboardSyncSince()
                    val state = apiClient.fetchClipboardState(host, port, computer.token, sinceMillis = 0L)
                    val config = state.config
                    prefsStore.saveClipboardConfig(config)
                    _clipboardConfig.value = config

                    val existingDiskMedia = clipboardMediaDir.listFiles()
                        ?.filter { it.isFile }
                        ?.map { it.name }
                        ?.toSet()
                        .orEmpty()

                    // 1. 过滤并裁剪电脑端剪贴板条目
                    val filteredMac = ClipboardPolicyEngine.filterBySyncTypes(state.macItems, config)
                        .map { it.copy(origin = SyncClipEntry.ORIGIN_MAC) }
                    val localPhoneSnapshot = database.clipEntryDao()
                        .getClipsByOrigin(SyncClipEntry.ORIGIN_PHONE)
                        .map { it.toProtocolModel() }
                    val mergedPhoneCandidates = (state.phoneItems.map { it.copy(origin = SyncClipEntry.ORIGIN_PHONE) } + localPhoneSnapshot)
                    val filteredPhone = ClipboardPolicyEngine.filterBySyncTypes(mergedPhoneCandidates, config)

                    val macTrim = ClipboardPolicyEngine.trimHistoryAndFindOrphanMedia(
                        candidates = filteredMac,
                        maxHistoryCount = config.normalizedMaxCount,
                    )
                    val phoneTrim = ClipboardPolicyEngine.trimHistoryAndFindOrphanMedia(
                        candidates = filteredPhone,
                        maxHistoryCount = config.normalizedMaxCount,
                        otherRetainedEntries = macTrim.retainedEntries,
                        previousMediaIdsOnDisk = existingDiskMedia,
                    )

                    database.clipEntryDao().replaceOriginClips(
                        SyncClipEntry.ORIGIN_MAC,
                        macTrim.retainedEntries.map { ClipEntryEntity.fromProtocolModel(it) },
                    )
                    database.clipEntryDao().replaceOriginClips(
                        SyncClipEntry.ORIGIN_PHONE,
                        phoneTrim.retainedEntries.map { ClipEntryEntity.fromProtocolModel(it) },
                    )

                    // 清理超出 maxHistoryCount 淘汰的孤立媒体缓存文件
                    for (orphanId in phoneTrim.orphanMediaIds) {
                        if (PuarFormatters.isSafeMediaFileName(orphanId)) {
                            File(clipboardMediaDir, orphanId).takeIf { it.exists() }?.delete()
                        }
                    }

                    // 2. 按 syncSnippets 开关同步或清空电脑常用片段
                    val (resolvedGroups, resolvedSnippets) = ClipboardPolicyEngine.resolveSyncedSnippets(
                        config = config,
                        groups = state.snippetGroups,
                        snippets = state.snippets,
                    )
                    database.snippetDao().replaceAll(
                        groups = resolvedGroups.map { SnippetGroupEntity.fromProtocolModel(it) },
                        snippets = resolvedSnippets.map { SnippetEntity.fromProtocolModel(it) },
                    )

                    if (state.serverTime > 0L) {
                        prefsStore.setClipboardSyncSince(maxOf(since, state.serverTime))
                    }
                }
                _lastSyncSummary.value = "剪贴板与片段已同步"
                if (!silent) postToast("已同步电脑剪贴板与常用片段")
            } catch (e: PuarApiException) {
                if (e.connectionLost) reconnectMachine.reportTransientNetworkError(e.message)
                if (!silent && e.statusCode != 404) postToast("剪贴板同步失败：${e.message}")
            } finally {
                _isSyncingClipboard.value = false
            }
        }
    }

    /** 读取手机当前系统剪贴板（文本 / 图片 / 视频）并按电脑主控类型开关推送到电脑端。 */
    fun pushCurrentSystemClipboard(silent: Boolean = false) {
        scope.launch {
            val cm = appContext.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
            val clip = cm?.primaryClip
            if (clip == null || clip.itemCount == 0) {
                if (!silent) postToast("当前系统剪贴板为空（若在后台，Android 系统限制需点开速贴面板或通知按钮读取）")
                return@launch
            }
            val item = clip.getItemAt(0)
            val uri = item.uri
            if (uri != null) {
                val mime = appContext.contentResolver.getType(uri).orEmpty()
                if (mime.startsWith("image/") || mime.startsWith("video/")) {
                    pushMediaUriToCrossClipboard(uri, mime, silent = silent)
                    return@launch
                }
            }
            val text = item.coerceToText(appContext)?.toString()?.trim().orEmpty()
            if (text.isEmpty()) {
                if (!silent) postToast("剪贴板中没有可同步的文本或媒体")
                return@launch
            }
            pushTextToCrossClipboard(text, silent = silent)
        }
    }

    /** 将文本写入本机剪贴板历史，并在电脑开启 `syncText` 时推送到电脑端。 */
    suspend fun pushTextToCrossClipboard(text: String, silent: Boolean = false) {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return
        val fingerprint = "text:${trimmed.hashCode()}:${trimmed.length}"
        if (silent && fingerprint == lastPushedClipFingerprint) return
        lastPushedClipFingerprint = fingerprint

        val config = _clipboardConfig.value
        val entry = SyncClipEntry(
            id = UUID.randomUUID().toString().lowercase(),
            origin = SyncClipEntry.ORIGIN_PHONE,
            deviceName = prefsStore.getClientName(),
            kind = SyncClipEntry.KIND_TEXT,
            text = trimmed,
            mimeType = "text/plain",
            createdAt = System.currentTimeMillis(),
        )
        persistLocalPhoneClipWithTrim(entry)

        if (!config.allowsKind(SyncClipEntry.KIND_TEXT)) {
            if (!silent) postToast("已存入本机历史（电脑端当前未开启文本剪贴板同步）")
            return
        }
        val (computer, host, port) = activeEndpointOrNull() ?: run {
            if (!silent) postToast("已存入本机历史，连接电脑后可一键共享")
            return
        }
        try {
            apiClient.pushClipboardEntry(host, port, computer.token, entry)
            if (!silent) postToast("剪贴板文本已同步到「${computer.deviceName}」")
        } catch (e: PuarApiException) {
            if (!silent) postToast(e.message)
        }
    }

    /** 将图片或视频流式上传并推送到电脑端剪贴板（`PUT /api/sync/clipboard/media/<mediaId>` + `POST /api/sync/clipboard/push`）。 */
    fun pushMediaUriToCrossClipboard(uri: Uri, explicitMime: String? = null, silent: Boolean = false) {
        scope.launch(Dispatchers.IO) {
            val meta = resolveUriMetadata(uri)
            val mime = explicitMime?.takeIf { it.isNotBlank() } ?: meta.mimeType
            val isVideo = mime.startsWith("video/")
            val kind = if (isVideo) SyncClipEntry.KIND_VIDEO else SyncClipEntry.KIND_IMAGE
            val config = _clipboardConfig.value
            if (!config.allowsKind(kind)) {
                if (!silent) {
                    val label = if (isVideo) "视频" else "图片"
                    postToast("电脑端尚未开启「${label}剪贴板同步」，请在电脑 Puar 设置中开启")
                }
                return@launch
            }
            val ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)
                ?: meta.fileName.substringAfterLast('.', "").takeIf { it.isNotBlank() }
                ?: if (isVideo) "mp4" else "jpg"

            val staged = runCatching {
                val sha = appContext.contentResolver.openInputStream(uri)?.use {
                    MarkdownMediaParser.computeSha256Hex(it)
                } ?: throw PuarApiException("无法读取剪贴板媒体流")
                val mediaId = "$sha.${ext.lowercase(Locale.ROOT)}"
                val dest = File(clipboardMediaDir, mediaId)
                if (!dest.exists()) {
                    appContext.contentResolver.openInputStream(uri)?.use { input ->
                        dest.outputStream().buffered(128 * 1024).use { output -> input.copyTo(output, 128 * 1024) }
                    }
                }
                val thumbBase64 = generateThumbnailBase64Under24KB(dest, isVideo = isVideo)
                Triple(mediaId, dest, thumbBase64)
            }.getOrElse { e ->
                if (!silent) postToast("读取剪贴板媒体失败：${e.message}")
                return@launch
            }

            val (mediaId, localMediaFile, thumbBase64) = staged
            val entry = SyncClipEntry(
                id = UUID.randomUUID().toString().lowercase(),
                origin = SyncClipEntry.ORIGIN_PHONE,
                deviceName = prefsStore.getClientName(),
                kind = kind,
                text = meta.fileName,
                mediaId = mediaId,
                mediaFileName = meta.fileName,
                mediaSize = localMediaFile.length(),
                mimeType = mime,
                thumbnailBase64 = thumbBase64,
                createdAt = System.currentTimeMillis(),
            )
            persistLocalPhoneClipWithTrim(entry)

            val (computer, host, port) = activeEndpointOrNull() ?: run {
                if (!silent) postToast("媒体已缓存到本机剪贴板历史")
                return@launch
            }
            try {
                apiClient.uploadClipboardMediaStream(host, port, computer.token, mediaId, localMediaFile)
                apiClient.pushClipboardEntry(host, port, computer.token, entry)
                if (!silent) postToast("媒体剪贴板已同步到「${computer.deviceName}」")
            } catch (e: PuarApiException) {
                if (!silent) postToast(e.message)
            }
        }
    }

    private suspend fun persistLocalPhoneClipWithTrim(newEntry: SyncClipEntry) = withContext(Dispatchers.IO) {
        val currentPhone = database.clipEntryDao().getClipsByOrigin(SyncClipEntry.ORIGIN_PHONE).map { it.toProtocolModel() }
        val currentMac = database.clipEntryDao().getClipsByOrigin(SyncClipEntry.ORIGIN_MAC).map { it.toProtocolModel() }
        val trim = ClipboardPolicyEngine.trimHistoryAndFindOrphanMedia(
            candidates = listOf(newEntry) + currentPhone,
            maxHistoryCount = _clipboardConfig.value.normalizedMaxCount,
            otherRetainedEntries = currentMac,
        )
        database.clipEntryDao().replaceOriginClips(
            SyncClipEntry.ORIGIN_PHONE,
            trim.retainedEntries.map { ClipEntryEntity.fromProtocolModel(it) },
        )
    }

    /**
     * 在主界面或悬浮速贴面板中点击某条剪贴板条目时触发：
     * - 文本条目：若已开启无障碍快捷输入服务且在外部焦点输入框，直接上屏填入；否则复制到系统剪贴板并提示。
     * - 图片/视频条目：自动按需流式下载原文件并通过 `FileProvider` 写入系统剪贴板。
     */
    suspend fun quickUseClipEntry(entry: SyncClipEntry, preferDirectInsert: Boolean = true): QuickPasteOutcome {
        return when (entry.kind) {
            SyncClipEntry.KIND_TEXT -> quickUsePlainText(entry.text.orEmpty(), preferDirectInsert)
            SyncClipEntry.KIND_IMAGE, SyncClipEntry.KIND_VIDEO -> {
                val file = ensureClipboardMediaDownloaded(entry) ?: return QuickPasteOutcome.FAILED
                withContext(Dispatchers.Main) {
                    val cm = appContext.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                        ?: return@withContext QuickPasteOutcome.FAILED
                    val uri = FileProvider.getUriForFile(
                        appContext,
                        "${appContext.packageName}.fileprovider",
                        file,
                    )
                    cm.setPrimaryClip(ClipData.newUri(appContext.contentResolver, entry.mediaFileName ?: "Puar 媒体", uri))
                    QuickPasteOutcome.IMAGE_COPIED
                }
            }
            else -> QuickPasteOutcome.FAILED
        }
    }

    /** 在主界面或悬浮速贴面板中点击某条常用片段或纯文本时触发。 */
    fun quickUsePlainText(text: String, preferDirectInsert: Boolean = true): QuickPasteOutcome {
        if (text.isEmpty()) return QuickPasteOutcome.FAILED
        if (preferDirectInsert && PuarQuickInputAccessibilityService.tryDirectInsert(text)) {
            return QuickPasteOutcome.DIRECT_INSERTED
        }
        val cm = appContext.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
            ?: return QuickPasteOutcome.FAILED
        lastPushedClipFingerprint = "text:${text.trim().hashCode()}:${text.trim().length}"
        cm.setPrimaryClip(ClipData.newPlainText("Puar 速贴", text))
        return QuickPasteOutcome.COPIED_TO_CLIPBOARD
    }

    /** 按需从电脑端流式下载剪贴板原图/原视频。 */
    suspend fun ensureClipboardMediaDownloaded(entry: SyncClipEntry): File? = withContext(Dispatchers.IO) {
        val mediaId = entry.mediaId?.takeIf { PuarFormatters.isSafeMediaFileName(it) } ?: return@withContext null
        val local = File(clipboardMediaDir, mediaId)
        if (local.exists() && local.length() > 0L) return@withContext local
        val (computer, host, port) = activeEndpointOrNull() ?: return@withContext null
        runCatching {
            apiClient.downloadClipboardMediaStream(host, port, computer.token, mediaId, local)
        }.getOrNull()
    }

    /** 删除本地 Room 剪贴板记录及关联的孤立缓存媒体文件。 */
    fun deleteClipEntry(entryId: String) {
        if (entryId.isBlank()) return
        scope.launch(Dispatchers.IO) {
            val target = database.clipEntryDao().getById(entryId) ?: return@launch
            database.clipEntryDao().deleteById(entryId)
            val mediaId = target.mediaId?.takeIf { PuarFormatters.isSafeMediaFileName(it) }
            if (mediaId != null) {
                val stillReferenced = database.clipEntryDao()
                    .getAllClipsSnapshot()
                    .any { it.mediaId == mediaId }
                if (!stillReferenced) {
                    runCatching { File(clipboardMediaDir, mediaId).takeIf { it.exists() }?.delete() }
                }
            }
            postToast("已删除该条剪贴板记录")
        }
    }

    /** 统计本地笔记库、图床媒体、已接收快传文件与剪贴板媒体缓存的真实占用情况。 */
    suspend fun computeStorageSummary(): LocalStorageSummary = withContext(Dispatchers.IO) {
        val activeNotes = database.deskRecordDao()
            .getAllIncludingDeleted()
            .count { it.kind == SyncDeskRecord.KIND_NOTE && it.deletedAt == null }
        val noteFiles = notesVault.notesDir.listFiles()?.filter { it.isFile }.orEmpty()
        val notesTextBytes = noteFiles.sumOf { it.length().coerceAtLeast(0L) }
        val vaultMediaFiles = notesVault.mediaDir.listFiles()?.filter { it.isFile }.orEmpty()
        val vaultMediaBytes = vaultMediaFiles.sumOf { it.length().coerceAtLeast(0L) }
        val receivedFiles = receivedFilesDir.listFiles()?.filter { it.isFile }.orEmpty()
        val receivedBytes = receivedFiles.sumOf { it.length().coerceAtLeast(0L) }
        val clipCacheFiles = clipboardMediaDir.listFiles()?.filter { it.isFile }.orEmpty()
        val clipCacheBytes = clipCacheFiles.sumOf { it.length().coerceAtLeast(0L) }
        LocalStorageSummary(
            noteCount = activeNotes,
            notesTextBytes = notesTextBytes,
            vaultMediaCount = vaultMediaFiles.size,
            vaultMediaBytes = vaultMediaBytes,
            receivedFileCount = receivedFiles.size,
            receivedFileBytes = receivedBytes,
            clipboardCacheBytes = clipCacheBytes,
        )
    }

    // ==================== 五、后台保活前台服务与悬浮速贴球开关控制 ====================

    fun setBackgroundServiceEnabled(enabled: Boolean) {
        prefsStore.setBackgroundServiceEnabled(enabled)
        _backgroundServiceEnabled.value = enabled
        if (enabled) {
            PuarSyncForegroundService.start(appContext)
        } else {
            PuarSyncForegroundService.stop(appContext)
        }
    }

    fun ensureForegroundServiceIfEnabled() {
        if (_backgroundServiceEnabled.value) {
            PuarSyncForegroundService.start(appContext)
        }
    }

    fun setFloatingBubbleEnabled(enabled: Boolean) {
        if (enabled && !FloatingQuickPasteManager.canDrawOverlays(appContext)) {
            postToast("请先授予 Puar「显示在其他应用上层」悬浮窗权限")
            return
        }
        prefsStore.setFloatingBubbleEnabled(enabled)
        _floatingBubbleEnabled.value = enabled
        if (enabled) {
            floatingOverlay.showBubble()
        } else {
            floatingOverlay.hideAll()
        }
    }

    fun toggleFloatingBubbleFromService() {
        if (!FloatingQuickPasteManager.canDrawOverlays(appContext)) {
            postToast("请先在 Puar 应用内授予悬浮窗权限")
            return
        }
        setFloatingBubbleEnabled(!_floatingBubbleEnabled.value)
    }

    /** 切换并持久化全局 Handwork 主题色（对齐桌面端 6 套主题色预设）。 */
    fun selectThemeAccent(rgb: Int) {
        val normalized = rgb and 0xFFFFFF
        if (_themeAccentRgb.value == normalized) return
        prefsStore.setThemeAccentRgb(normalized)
        _themeAccentRgb.value = normalized
        if (_floatingBubbleEnabled.value && FloatingQuickPasteManager.canDrawOverlays(appContext)) {
            floatingOverlay.hideAll()
            floatingOverlay.showBubble()
        }
    }

    /** 一键并发同步全站（笔记与待办图床 + 跨端剪贴板与常用片段 + 电脑待收收件箱）。 */
    fun syncAllNow() {
        scope.launch {
            if (activeEndpointOrNull() == null) {
                val ok = reconnectMachine.attemptReconnect()
                if (!ok) {
                    postToast("尚未连接到电脑，请确认处于同一局域网")
                    return@launch
                }
            }
            launch { syncNotesNow(silent = true) }
            launch { syncClipboardNow(silent = true) }
            launch { refreshOutbox(silent = true) }
            postToast("正在同步全站待办、笔记、剪贴板与快传队列…")
        }
    }

    /** 删除单条快传收发记录。 */
    fun deleteTransferHistoryItem(id: String) {
        scope.launch(Dispatchers.IO) {
            database.transferHistoryDao().deleteById(id)
            _transferJobs.value = _transferJobs.value.filterNot { it.id == id && it.status != TransferJobStatus.RUNNING }
        }
    }

    /** 一键清空全部快传历史记录。 */
    fun clearAllTransferHistory() {
        scope.launch(Dispatchers.IO) {
            database.transferHistoryDao().clearAll()
            _transferJobs.value = _transferJobs.value.filter { it.status == TransferJobStatus.RUNNING || it.status == TransferJobStatus.QUEUED }
            postToast("已清空快传历史记录")
        }
    }

    /** 解析已接收或已发送记录对应的本地 File（仅当本地真实文件存在时返回）。 */
    fun resolveLocalTransferFile(savedPath: String?): File? {
        val path = savedPath?.trim().orEmpty()
        if (path.isEmpty() || path.startsWith("content://")) return null
        val file = if (path.startsWith("file://")) {
            runCatching { File(Uri.parse(path).path.orEmpty()) }.getOrNull()
        } else {
            File(path)
        }
        return file?.takeIf { it.exists() && it.isFile }
    }

    /** 将快传记录的保存路径包装为可供系统打开或分享的安全 Uri。 */
    fun resolveTransferShareableUri(savedPath: String?): Uri? {
        val raw = savedPath?.trim().orEmpty()
        if (raw.isEmpty()) return null
        if (raw.startsWith("content://")) {
            return runCatching { Uri.parse(raw) }.getOrNull()
        }
        val localFile = resolveLocalTransferFile(raw) ?: return null
        return runCatching {
            FileProvider.getUriForFile(
                appContext,
                "${appContext.packageName}.fileprovider",
                localFile,
            )
        }.getOrNull()
    }

    /** 通过系统关联应用直接打开已落盘的快传文件。 */
    fun openTransferredFile(context: Context, savedPath: String?, fileName: String) {
        val uri = resolveTransferShareableUri(savedPath)
        if (uri == null) {
            postToast("原文件已移动或无法直接访问")
            return
        }
        val mime = PuarFormatters.guessMimeType(fileName)
        val viewIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mime)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        runCatching {
            context.startActivity(Intent.createChooser(viewIntent, "打开「$fileName」").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }.onFailure {
            postToast("未找到可打开此类型文件的应用，请尝试分享导出")
        }
    }

    /** 调起系统分享菜单导出快传文件。 */
    fun shareTransferredFile(context: Context, savedPath: String?, fileName: String) {
        val uri = resolveTransferShareableUri(savedPath)
        if (uri == null) {
            postToast("原文件已移动或无法分享")
            return
        }
        val mime = PuarFormatters.guessMimeType(fileName)
        val shareIntent = Intent(Intent.ACTION_SEND).apply {
            type = mime
            putExtra(Intent.EXTRA_STREAM, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        runCatching {
            context.startActivity(Intent.createChooser(shareIntent, "分享导出「$fileName」").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }.onFailure {
            postToast("无法调起系统分享菜单")
        }
    }

    /** 为指定待办事项一键创建一篇关联的 Markdown 笔记，并立即落盘与同步。 */
    fun createLinkedNoteForTodo(todo: SyncDeskRecord): SyncDeskRecord {
        val now = System.currentTimeMillis()
        val cleanTodoTitle = todo.title.trim().ifEmpty { "待办事项" }
        val newNote = SyncDeskRecord(
            id = UUID.randomUUID().toString().lowercase(),
            kind = SyncDeskRecord.KIND_NOTE,
            title = "$cleanTodoTitle · 关联笔记",
            body = buildString {
                appendLine("# $cleanTodoTitle")
                appendLine()
                if (todo.body.isNotBlank()) {
                    appendLine("> ${todo.body.trim().replace("\n", "\n> ")}")
                    appendLine()
                }
                appendLine("- [ ] 记录执行进展与要点")
            },
            created = now,
            updated = now,
            tags = listOf("待办关联"),
        )
        saveDeskRecord(newNote)
        val updatedTodo = todo.copy(
            noteIDs = (todo.noteIDs + newNote.id).distinct(),
            updated = now + 1L,
        )
        saveDeskRecord(updatedTodo)
        postToast("已创建并关联笔记「${newNote.title}」")
        return newNote
    }

    /** 将剪贴板文本条目一键另存为 Markdown 笔记。 */
    fun saveClipTextAsNote(text: String, sourceDevice: String) {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return
        val now = System.currentTimeMillis()
        val firstLine = trimmed.lineSequence().firstOrNull { it.isNotBlank() }?.trim().orEmpty()
        val cleanTitle = firstLine
            .removePrefix("#")
            .trim()
            .take(30)
            .ifEmpty { "剪贴板摘录" }
        val note = SyncDeskRecord(
            id = UUID.randomUUID().toString().lowercase(),
            kind = SyncDeskRecord.KIND_NOTE,
            title = cleanTitle,
            body = buildString {
                appendLine(trimmed)
                appendLine()
                appendLine("---")
                appendLine("摘自：$sourceDevice · #剪贴板")
            },
            created = now,
            updated = now,
            tags = listOf("剪贴板"),
        )
        saveDeskRecord(note)
        postToast("已存为笔记「$cleanTitle」")
    }

    /** 通过系统分享导出单篇 `.md` Markdown 笔记文稿。 */
    fun shareMarkdownNote(context: Context, note: SyncDeskRecord) {
        scope.launch(Dispatchers.IO) {
            notesVault.writeRecordMarkdown(note)
            val safeId = PuarFormatters.sanitizeFileName(note.id, fallbackPrefix = "note")
            val mdFile = File(notesVault.notesDir, "$safeId.md")
            withContext(Dispatchers.Main) {
                if (mdFile.exists()) {
                    val uri = runCatching {
                        FileProvider.getUriForFile(
                            appContext,
                            "${appContext.packageName}.fileprovider",
                            mdFile,
                        )
                    }.getOrNull()
                    if (uri != null) {
                        val intent = Intent(Intent.ACTION_SEND).apply {
                            type = "text/markdown"
                            putExtra(Intent.EXTRA_SUBJECT, "${note.title}.md")
                            putExtra(Intent.EXTRA_STREAM, uri)
                            putExtra(Intent.EXTRA_TEXT, "# ${note.title}\n\n${note.body}")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        runCatching {
                            context.startActivity(Intent.createChooser(intent, "导出笔记「${note.title}.md」").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        }.onFailure {
                            postToast("调起导出菜单失败")
                        }
                        return@withContext
                    }
                }
                postToast("导出笔记文件失败")
            }
        }
    }

    // ==================== 辅助工具方法 ====================

    private suspend fun ensureConnectedEndpoint(): Triple<PairedComputer, String, Int>? {
        activeEndpointOrNull()?.let { return it }
        val ok = reconnectMachine.attemptReconnect()
        return if (ok) activeEndpointOrNull() else null
    }

    private fun prependTransferJob(job: TransferJobItem) {
        _transferJobs.value = listOf(job) + _transferJobs.value.take(99)
    }

    private fun updateTransferJob(jobId: String, transform: (TransferJobItem) -> TransferJobItem) {
        _transferJobs.value = _transferJobs.value.map { if (it.id == jobId) transform(it) else it }
    }

    private data class ResolvedUriMeta(
        val fileName: String,
        val sizeBytes: Long,
        val mimeType: String,
    )

    private fun resolveUriMetadata(uri: Uri): ResolvedUriMeta {
        var displayName = ""
        var size = -1L
        runCatching {
            val cursor: Cursor? = appContext.contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                null,
                null,
                null,
            )
            cursor?.use {
                if (it.moveToFirst()) {
                    val nameIdx = it.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    val sizeIdx = it.getColumnIndex(OpenableColumns.SIZE)
                    if (nameIdx >= 0 && !it.isNull(nameIdx)) displayName = it.getString(nameIdx).orEmpty()
                    if (sizeIdx >= 0 && !it.isNull(sizeIdx)) size = it.getLong(sizeIdx)
                }
            }
        }
        if (size < 0L) {
            runCatching {
                appContext.contentResolver.openAssetFileDescriptor(uri, "r")?.use { afd ->
                    if (afd.length >= 0L) size = afd.length
                }
            }
        }
        val mime = appContext.contentResolver.getType(uri)
            ?: PuarFormatters.guessMimeType(displayName)
        if (displayName.isBlank()) {
            val ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime) ?: "bin"
            displayName = "puar_${System.currentTimeMillis()}.$ext"
        }
        return ResolvedUriMeta(
            fileName = PuarFormatters.sanitizeFileName(displayName),
            sizeBytes = size,
            mimeType = mime,
        )
    }

    private fun resolveUniqueFile(dir: File, rawName: String): File {
        dir.mkdirs()
        val safe = PuarFormatters.sanitizeFileName(rawName)
        val initial = File(dir, safe)
        if (!initial.exists()) return initial
        val ext = safe.substringAfterLast('.', "")
        val stem = if (ext.isEmpty()) safe else safe.substringBeforeLast('.')
        for (i in 1..9999) {
            val candidateName = if (ext.isEmpty()) "$stem ($i)" else "$stem ($i).$ext"
            val f = File(dir, candidateName)
            if (!f.exists()) return f
        }
        return File(dir, "${stem}_${System.currentTimeMillis()}${if (ext.isEmpty()) "" else ".$ext"}")
    }

    /** 生成不大于 24 KB 的小尺寸 JPEG 预览缩略图 Base64（遵循协议第四章第 2 节规范）。 */
    private fun generateThumbnailBase64Under24KB(mediaFile: File, isVideo: Boolean): String? {
        return runCatching {
            val rawBitmap: Bitmap = if (isVideo) {
                val retriever = MediaMetadataRetriever()
                try {
                    retriever.setDataSource(mediaFile.absolutePath)
                    retriever.getFrameAtTime(0)
                } finally {
                    runCatching { retriever.release() }
                }
            } else {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(mediaFile.absolutePath, bounds)
                var sample = 1
                while (bounds.outWidth / sample > 320 || bounds.outHeight / sample > 320) {
                    sample *= 2
                }
                BitmapFactory.decodeFile(
                    mediaFile.absolutePath,
                    BitmapFactory.Options().apply { inSampleSize = sample },
                )
            } ?: return null

            val maxSide = 220f
            val ratio = minOf(1f, maxSide / maxOf(rawBitmap.width, rawBitmap.height).coerceAtLeast(1))
            val scaled = if (ratio < 1f) {
                Bitmap.createScaledBitmap(
                    rawBitmap,
                    (rawBitmap.width * ratio).toInt().coerceAtLeast(1),
                    (rawBitmap.height * ratio).toInt().coerceAtLeast(1),
                    true,
                )
            } else {
                rawBitmap
            }

            var quality = 76
            var jpegBytes: ByteArray
            do {
                val out = ByteArrayOutputStream()
                scaled.compress(Bitmap.CompressFormat.JPEG, quality, out)
                jpegBytes = out.toByteArray()
                quality -= 14
            } while (jpegBytes.size > 17_500 && quality >= 28)

            Base64.encodeToString(jpegBytes, Base64.NO_WRAP)
        }.getOrNull()
    }
}
