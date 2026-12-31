package com.tiwei.puar.discovery

import com.tiwei.puar.protocol.ComputerPublicInfo
import com.tiwei.puar.protocol.DiscoveredComputer
import com.tiwei.puar.protocol.PairedComputer
import com.tiwei.puar.protocol.PingResult
import com.tiwei.puar.protocol.PuarApiClient
import com.tiwei.puar.protocol.PuarApiException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * 局域网主机探测与鉴权网关抽象（便于注入真实 HTTP 客户端或确定性单元测试桩）。
 */
interface ComputerProbeGateway {
    suspend fun fetchInfo(host: String, port: Int): ComputerPublicInfo
    suspend fun ping(host: String, port: Int, token: String): PingResult
}

/** 默认基于 `PuarApiClient` 的真实局域网探测网关。 */
class HttpComputerProbeGateway(
    private val apiClient: PuarApiClient,
) : ComputerProbeGateway {
    override suspend fun fetchInfo(host: String, port: Int): ComputerPublicInfo =
        apiClient.fetchInfo(host, port)

    override suspend fun ping(host: String, port: Int, token: String): PingResult =
        apiClient.ping(host, port, token)
}

/**
 * 跨端连接生命周期状态。
 */
sealed interface PuarConnectionState {
    /** 尚未配对绑定任何电脑。 */
    data object Unpaired : PuarConnectionState

    /** 已保存授权电脑，正在局域网静默守候发现或等待电脑上线。 */
    data class Searching(val paired: PairedComputer, val message: String = "同网待命中 · 等待电脑上线") : PuarConnectionState

    /** 发现目标电脑地址，正在携带 Bearer 令牌执行 `/api/ping` 握手验证。 */
    data class Verifying(val paired: PairedComputer, val candidateHost: String) : PuarConnectionState

    /** 已无感自动连接电脑且信任凭证有效。 */
    data class Connected(
        val computer: PairedComputer,
        val activeHost: String,
        val activePort: Int,
    ) : PuarConnectionState

    /** 电脑端返回 401（用户在电脑端手动移除了信任设备），需重新扫码或输入密码。 */
    data class AuthRevoked(val previous: PairedComputer, val reason: String) : PuarConnectionState

    /** 用户手动暂停了后台自动连接。 */
    data class Paused(val paired: PairedComputer?) : PuarConnectionState
}

/**
 * 「一次授权、永久同网无感自动重连」核心状态机。
 *
 * 工作流程：
 * 1. 首次配对后加载 `PairedComputer(deviceId, deviceName, token, lastHosts, port)`；
 * 2. 当收到 UDP 52311 广播、Bonjour/mDNS 发现、Wi-Fi 接入事件或前台唤醒时，汇总候选 `(host, port)`；
 * 3. 并发探测 `/api/info` 核对 `deviceId`，防止路由器 DHCP 漂移误连其他设备；
 * 4. 核对一致后携带 `Authorization: Bearer <token>` 请求 `GET /api/ping`：
 *    - 200 OK：立即进入 `Connected`，持久化更新 `lastHosts`，自动触发笔记双向增量同步与剪贴板同步；
 *    - 401 Unauthorized：转入 `AuthRevoked` 提示重新配对；
 *    - 网络不可达：回退 `Searching` 静默等待下一次广播或网络恢复。
 */
class AutoReconnectStateMachine(
    private val gateway: ComputerProbeGateway,
    private val onPersistPairedComputer: suspend (PairedComputer) -> Unit = {},
    private val onAutoConnected: suspend (PairedComputer, String, Int) -> Unit = { _, _, _ -> },
    private val clockMillis: () -> Long = { System.currentTimeMillis() },
) {
    private val mutex = Mutex()
    private var pairedComputer: PairedComputer? = null
    private var paused: Boolean = false
    private var consecutiveFailures: Int = 0

    private val _state = MutableStateFlow<PuarConnectionState>(PuarConnectionState.Unpaired)
    val state: StateFlow<PuarConnectionState> = _state.asStateFlow()

    /** 初始化或更新当前绑定的受信任电脑记录。 */
    suspend fun bindPairedComputer(computer: PairedComputer?, markConnectedHost: String? = null) {
        var triggerSync: Triple<PairedComputer, String, Int>? = null
        mutex.withLock {
            pairedComputer = computer
            if (computer == null) {
                _state.value = if (paused) PuarConnectionState.Paused(null) else PuarConnectionState.Unpaired
                return@withLock
            }
            if (paused) {
                _state.value = PuarConnectionState.Paused(computer)
                return@withLock
            }
            if (!markConnectedHost.isNullOrBlank()) {
                val updated = computer.withActiveEndpoint(
                    activeHost = markConnectedHost,
                    activePort = computer.port,
                    nowMillis = clockMillis(),
                )
                pairedComputer = updated
                onPersistPairedComputer(updated)
                _state.value = PuarConnectionState.Connected(updated, markConnectedHost, updated.port)
                triggerSync = Triple(updated, markConnectedHost, updated.port)
            } else {
                _state.value = PuarConnectionState.Searching(computer)
            }
        }
        triggerSync?.let { (comp, host, port) ->
            onAutoConnected(comp, host, port)
        }
    }

    /** 暂停或恢复同网自动重连。 */
    suspend fun setPaused(shouldPause: Boolean) {
        val shouldAttemptNow = mutex.withLock {
            paused = shouldPause
            val current = pairedComputer
            if (shouldPause) {
                _state.value = PuarConnectionState.Paused(current)
                false
            } else if (current != null) {
                _state.value = PuarConnectionState.Searching(current)
                true
            } else {
                _state.value = PuarConnectionState.Unpaired
                false
            }
        }
        if (shouldAttemptNow) {
            attemptReconnect()
        }
    }

    /** 当局域网嗅探到附近设备列表时调用，若匹配已绑定电脑 `deviceId` 则立即无感重连。 */
    suspend fun onDiscoveredComputers(discoveredList: List<DiscoveredComputer>): Boolean {
        val targetId = pairedComputer?.deviceId ?: return false
        val matched = discoveredList.firstOrNull { it.deviceId == targetId } ?: return false
        // 已稳定连接到同一台电脑的当前地址时，直接忽略周期广播重入，严禁退回 Verifying 导致状态栏与通知栏跳动。
        val handledSilently = mutex.withLock {
            val current = _state.value
            if (current is PuarConnectionState.Connected &&
                current.computer.deviceId == matched.deviceId &&
                current.activePort == matched.port
            ) {
                val discoveredHosts = (listOf(matched.host) + matched.hosts)
                    .map { it.trim() }
                    .filter { it.isNotEmpty() }
                if (current.activeHost in discoveredHosts) {
                    val merged = current.computer.withActiveEndpoint(
                        activeHost = current.activeHost,
                        activePort = current.activePort,
                        extraHosts = discoveredHosts,
                        updatedName = matched.deviceName,
                        nowMillis = current.computer.lastConnectedAtMillis,
                    )
                    if (merged.lastHosts != current.computer.lastHosts || merged.deviceName != current.computer.deviceName) {
                        pairedComputer = merged
                        onPersistPairedComputer(merged)
                        _state.value = PuarConnectionState.Connected(merged, current.activeHost, current.activePort)
                    }
                    true
                } else {
                    false
                }
            } else {
                false
            }
        }
        if (handledSilently) return true
        return attemptReconnect(discovered = matched)
    }

    /**
     * 对已绑定电脑执行一次并发候选地址探测与 `/api/ping` 握手验证。
     * 若当前已处于 `Connected` 状态，则优先对当前活跃连接执行静默心跳保活检查，不闪烁 `Verifying` 中间态。
     */
    suspend fun attemptReconnect(discovered: DiscoveredComputer? = null): Boolean {
        var newlyConnected: Triple<PairedComputer, String, Int>? = null
        val ok = mutex.withLock {
            val saved = pairedComputer ?: run {
                _state.value = PuarConnectionState.Unpaired
                return@withLock false
            }
            if (paused) {
                _state.value = PuarConnectionState.Paused(saved)
                return@withLock false
            }
            // 若此前已被 401 吊销信任，不再反复携带失效令牌轰炸电脑端，等待用户重新授权
            if (_state.value is PuarConnectionState.AuthRevoked) {
                return@withLock false
            }

            val currentState = _state.value
            val wasConnected = currentState is PuarConnectionState.Connected &&
                currentState.computer.deviceId == saved.deviceId
            if (wasConnected) {
                val connected = currentState as PuarConnectionState.Connected
                // 已连接状态下始终优先静默校验当前端点，即使传入 discovered 也不直接闪回 Verifying
                try {
                    val reply = gateway.ping(connected.activeHost, connected.activePort, saved.token)
                    if (reply.deviceId == saved.deviceId) {
                        consecutiveFailures = 0
                        val merged = saved.withActiveEndpoint(
                            activeHost = connected.activeHost,
                            activePort = connected.activePort,
                            extraHosts = discovered?.hosts.orEmpty(),
                            updatedName = reply.deviceName,
                            updatedSaveDir = reply.saveDirName,
                            nowMillis = saved.lastConnectedAtMillis,
                        )
                        if (merged.lastHosts != saved.lastHosts ||
                            merged.deviceName != saved.deviceName ||
                            merged.saveDirName != saved.saveDirName
                        ) {
                            pairedComputer = merged
                            onPersistPairedComputer(merged)
                            _state.value = PuarConnectionState.Connected(merged, connected.activeHost, connected.activePort)
                        }
                        return@withLock true
                    }
                } catch (e: PuarApiException) {
                    if (e.isUnauthorized) {
                        _state.value = PuarConnectionState.AuthRevoked(saved, e.message)
                        return@withLock false
                    }
                }
            }

            val candidates = buildCandidateEndpoints(saved, discovered)
            if (candidates.isEmpty()) {
                _state.value = PuarConnectionState.Searching(saved)
                return@withLock false
            }

            // 仅在尚未连接时展示 Verifying，已连接状态下的静默故障切换不闪烁中间态
            if (!wasConnected) {
                _state.value = PuarConnectionState.Verifying(saved, candidates.first().first)
            }

            // 并发探测所有候选 IP 的 /api/info，筛选出 deviceId 匹配的在线地址
            val matchedEndpoints = coroutineScope {
                candidates.map { (host, port) ->
                    async {
                        val info = runCatching { gateway.fetchInfo(host, port) }.getOrNull()
                        if (info != null && info.deviceId == saved.deviceId) Triple(host, port, info) else null
                    }
                }.awaitAll().filterNotNull()
            }

            for ((host, port, _) in matchedEndpoints) {
                try {
                    val ping = gateway.ping(host, port, saved.token)
                    if (ping.deviceId != saved.deviceId) continue
                    consecutiveFailures = 0
                    val updated = saved.withActiveEndpoint(
                        activeHost = host,
                        activePort = port,
                        extraHosts = discovered?.hosts.orEmpty(),
                        updatedName = ping.deviceName,
                        updatedSaveDir = ping.saveDirName,
                        nowMillis = clockMillis(),
                    )
                    pairedComputer = updated
                    onPersistPairedComputer(updated)
                    val wasAlreadySameEndpoint = currentState is PuarConnectionState.Connected &&
                        currentState.activeHost == host &&
                        currentState.activePort == port
                    _state.value = PuarConnectionState.Connected(updated, host, port)
                    if (!wasAlreadySameEndpoint) {
                        newlyConnected = Triple(updated, host, port)
                    }
                    return@withLock true
                } catch (e: PuarApiException) {
                    if (e.isUnauthorized) {
                        _state.value = PuarConnectionState.AuthRevoked(saved, e.message)
                        return@withLock false
                    }
                }
            }

            _state.value = PuarConnectionState.Searching(saved, "未在当前局域网发现「${saved.deviceName}」")
            false
        }

        newlyConnected?.let { (comp, host, port) ->
            onAutoConnected(comp, host, port)
        }
        return ok
    }

    /** 处理单次网络抖动：先静默复核 `/api/ping`，连续失败才切回搜索状态，避免偶发丢包引起界面闪断。 */
    suspend fun reportTransientFailure(reason: String = "连接已断开，正在等待同网自动重连") {
        mutex.withLock {
            val current = _state.value
            if (paused || current !is PuarConnectionState.Connected) return@withLock
            consecutiveFailures += 1
            try {
                val reply = gateway.ping(current.activeHost, current.activePort, current.computer.token)
                if (reply.deviceId == current.computer.deviceId) {
                    consecutiveFailures = 0
                    return@withLock
                }
            } catch (e: PuarApiException) {
                if (e.isUnauthorized) {
                    consecutiveFailures = 0
                    _state.value = PuarConnectionState.AuthRevoked(current.computer, e.message)
                    return@withLock
                }
            }
            if (consecutiveFailures >= 2) {
                consecutiveFailures = 0
                _state.value = PuarConnectionState.Searching(current.computer, reason)
            }
        }
    }

    /** 标记当前连接因传输超时或网络断开丢失，转回后台静默搜索状态。 */
    suspend fun markConnectionLost(reason: String = "连接已断开，正在等待同网自动重连") {
        mutex.withLock {
            val saved = pairedComputer ?: return@withLock
            if (!paused && _state.value !is PuarConnectionState.AuthRevoked) {
                consecutiveFailures = 0
                _state.value = PuarConnectionState.Searching(saved, reason)
            }
        }
    }

    private fun buildCandidateEndpoints(
        saved: PairedComputer,
        discovered: DiscoveredComputer?,
    ): List<Pair<String, Int>> {
        val result = linkedSetOf<Pair<String, Int>>()
        if (discovered != null && discovered.deviceId == saved.deviceId) {
            if (discovered.host.isNotBlank()) result.add(discovered.host.trim() to discovered.port)
            discovered.hosts.forEach { h ->
                if (h.isNotBlank()) result.add(h.trim() to discovered.port)
            }
        }
        saved.lastHosts.forEach { h ->
            if (h.isNotBlank()) result.add(h.trim() to saved.port)
        }
        return result.toList()
    }
}
