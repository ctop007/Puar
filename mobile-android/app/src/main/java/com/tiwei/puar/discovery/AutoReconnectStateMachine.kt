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
    private val keepAliveCooldownMs: Long = 15_000L,
    private val disconnectFailureThreshold: Int = 2,
) {
    private val mutex = Mutex()
    private var pairedComputer: PairedComputer? = null
    private var paused: Boolean = false
    private var lastVerifiedAtMillis: Long = 0L
    private var consecutivePingFailures: Int = 0

    private val _state = MutableStateFlow<PuarConnectionState>(PuarConnectionState.Unpaired)
    val state: StateFlow<PuarConnectionState> = _state.asStateFlow()

    /** 初始化或更新当前绑定的受信任电脑记录。 */
    suspend fun bindPairedComputer(computer: PairedComputer?, markConnectedHost: String? = null) {
        var triggerSync: Triple<PairedComputer, String, Int>? = null
        mutex.withLock {
            pairedComputer = computer
            consecutivePingFailures = 0
            if (computer == null) {
                lastVerifiedAtMillis = 0L
                _state.value = if (paused) PuarConnectionState.Paused(null) else PuarConnectionState.Unpaired
                return@withLock
            }
            if (paused) {
                _state.value = PuarConnectionState.Paused(computer)
                return@withLock
            }
            if (!markConnectedHost.isNullOrBlank()) {
                val now = clockMillis()
                val updated = computer.withActiveEndpoint(
                    activeHost = markConnectedHost,
                    activePort = computer.port,
                    nowMillis = now,
                )
                pairedComputer = updated
                lastVerifiedAtMillis = now
                onPersistPairedComputer(updated)
                _state.value = PuarConnectionState.Connected(updated, markConnectedHost, updated.port)
                triggerSync = Triple(updated, markConnectedHost, updated.port)
            } else {
                lastVerifiedAtMillis = 0L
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
            consecutivePingFailures = 0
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
            attemptReconnect(userInitiated = true)
        }
    }

    /** 当局域网嗅探到附近设备列表时调用，若匹配已绑定电脑 `deviceId` 则无感静默保持或重连。 */
    suspend fun onDiscoveredComputers(discoveredList: List<DiscoveredComputer>): Boolean {
        val targetId = pairedComputer?.deviceId ?: return false
        val matched = discoveredList.firstOrNull { it.deviceId == targetId } ?: return false
        return attemptReconnect(discovered = matched, userInitiated = false)
    }

    /**
     * 对已绑定电脑执行静默保活或并发候选地址探测与 `/api/ping` 握手验证：
     * 1. 已处于 `Connected` 时绝不降级闪烁到 `Verifying`（握手中），并在冷却窗口内直接忽略高频广播；
     * 2. 已连接心跳优先验证当前活跃 `activeHost`，偶发单次网络抖动不立即掉线，连续失败达阈值才平滑退回 `Searching`；
     * 3. 离线 `Searching` 后台自动探测期间保持静默状态，仅在手动触发或真实探测到目标电脑在线时才展示握手过渡。
     */
    suspend fun attemptReconnect(
        discovered: DiscoveredComputer? = null,
        userInitiated: Boolean = false,
    ): Boolean {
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
            // 若此前已被 401 吊销信任，仅在用户主动重试时允许重新探测，避免后台反复请求
            if (_state.value is PuarConnectionState.AuthRevoked && !userInitiated) {
                return@withLock false
            }

            val now = clockMillis()
            val currentState = _state.value

            // 分支一：当前已处于已连接状态 —— 全程静默核验，绝不闪烁到 Verifying
            if (currentState is PuarConnectionState.Connected &&
                currentState.computer.deviceId == saved.deviceId
            ) {
                // 静默吸收局域网广播附带的新增备选地址（保持当前活跃地址在首位）
                if (discovered != null && discovered.deviceId == saved.deviceId) {
                    val extra = (listOf(discovered.host) + discovered.hosts)
                        .map { it.trim() }
                        .filter { it.isNotEmpty() && it !in saved.lastHosts }
                    if (extra.isNotEmpty()) {
                        val mergedSaved = saved.copy(lastHosts = (saved.lastHosts + extra).distinct())
                        pairedComputer = mergedSaved
                        onPersistPairedComputer(mergedSaved)
                    }
                }

                // 冷却期内已验证过活跃连接，直接静默返回，彻底杜绝广播风暴与状态抖动
                if (!userInitiated &&
                    consecutivePingFailures == 0 &&
                    lastVerifiedAtMillis > 0L &&
                    now - lastVerifiedAtMillis < keepAliveCooldownMs
                ) {
                    return@withLock true
                }

                val latestSaved = pairedComputer ?: saved
                // 优先直接对当前活跃地址执行轻量 /api/ping 核验
                try {
                    val reply = gateway.ping(currentState.activeHost, currentState.activePort, latestSaved.token)
                    if (reply.deviceId == latestSaved.deviceId) {
                        consecutivePingFailures = 0
                        lastVerifiedAtMillis = clockMillis()
                        val metadataChanged = reply.deviceName != currentState.computer.deviceName ||
                            reply.saveDirName != currentState.computer.saveDirName
                        if (metadataChanged) {
                            val refreshed = latestSaved.withActiveEndpoint(
                                activeHost = currentState.activeHost,
                                activePort = currentState.activePort,
                                updatedName = reply.deviceName,
                                updatedSaveDir = reply.saveDirName,
                                nowMillis = lastVerifiedAtMillis,
                            )
                            pairedComputer = refreshed
                            onPersistPairedComputer(refreshed)
                            _state.value = PuarConnectionState.Connected(
                                refreshed,
                                currentState.activeHost,
                                currentState.activePort,
                            )
                        }
                        return@withLock true
                    }
                } catch (e: PuarApiException) {
                    if (e.isUnauthorized) {
                        consecutivePingFailures = 0
                        _state.value = PuarConnectionState.AuthRevoked(latestSaved, e.message)
                        return@withLock false
                    }
                }

                // 当前活跃地址未响应，后台静默探测其余候选 IP（例如电脑从 Wi-Fi 切换到了有线网卡）
                val fallbackCandidates = buildCandidateEndpoints(latestSaved, discovered)
                    .filterNot { (h, p) -> h == currentState.activeHost && p == currentState.activePort }
                val fallbackMatched = probeMatchingEndpoints(fallbackCandidates, latestSaved.deviceId)
                for ((host, port) in fallbackMatched) {
                    try {
                        val ping = gateway.ping(host, port, latestSaved.token)
                        if (ping.deviceId != latestSaved.deviceId) continue
                        val verifiedAt = clockMillis()
                        val updated = latestSaved.withActiveEndpoint(
                            activeHost = host,
                            activePort = port,
                            extraHosts = discovered?.hosts.orEmpty(),
                            updatedName = ping.deviceName,
                            updatedSaveDir = ping.saveDirName,
                            nowMillis = verifiedAt,
                        )
                        pairedComputer = updated
                        consecutivePingFailures = 0
                        lastVerifiedAtMillis = verifiedAt
                        onPersistPairedComputer(updated)
                        _state.value = PuarConnectionState.Connected(updated, host, port)
                        return@withLock true
                    } catch (e: PuarApiException) {
                        if (e.isUnauthorized) {
                            consecutivePingFailures = 0
                            _state.value = PuarConnectionState.AuthRevoked(latestSaved, e.message)
                            return@withLock false
                        }
                    }
                }

                // 所有地址均不可达：累计连续失败次数，容忍偶发单次局域网抖动，达到阈值再平滑退回 Searching
                consecutivePingFailures += 1
                if (!userInitiated && consecutivePingFailures < disconnectFailureThreshold) {
                    return@withLock false
                }
                consecutivePingFailures = 0
                lastVerifiedAtMillis = 0L
                _state.value = PuarConnectionState.Searching(latestSaved, "连接已断开，等待同网自动重连")
                return@withLock false
            }

            // 分支二：当前处于未连接（Searching / Paused 恢复）状态
            val candidates = buildCandidateEndpoints(saved, discovered)
            if (candidates.isEmpty()) {
                if (currentState !is PuarConnectionState.Searching) {
                    _state.value = PuarConnectionState.Searching(saved)
                }
                return@withLock false
            }

            // 仅在用户主动点击重连时才提前显示「握手中」，后台周期静默嗅探绝不来回跳变状态栏
            if (userInitiated) {
                _state.value = PuarConnectionState.Verifying(saved, candidates.first().first)
            }

            val matchedEndpoints = probeMatchingEndpoints(candidates, saved.deviceId)

            for ((host, port) in matchedEndpoints) {
                try {
                    val ping = gateway.ping(host, port, saved.token)
                    if (ping.deviceId != saved.deviceId) continue
                    val verifiedAt = clockMillis()
                    val updated = saved.withActiveEndpoint(
                        activeHost = host,
                        activePort = port,
                        extraHosts = discovered?.hosts.orEmpty(),
                        updatedName = ping.deviceName,
                        updatedSaveDir = ping.saveDirName,
                        nowMillis = verifiedAt,
                    )
                    pairedComputer = updated
                    consecutivePingFailures = 0
                    lastVerifiedAtMillis = verifiedAt
                    onPersistPairedComputer(updated)
                    _state.value = PuarConnectionState.Connected(updated, host, port)
                    newlyConnected = Triple(updated, host, port)
                    return@withLock true
                } catch (e: PuarApiException) {
                    if (e.isUnauthorized) {
                        consecutivePingFailures = 0
                        _state.value = PuarConnectionState.AuthRevoked(saved, e.message)
                        return@withLock false
                    }
                }
            }

            if (currentState !is PuarConnectionState.Searching || userInitiated) {
                _state.value = PuarConnectionState.Searching(saved, "同网待命中 · 等待「${saved.deviceName}」上线")
            }
            false
        }

        newlyConnected?.let { (comp, host, port) ->
            onAutoConnected(comp, host, port)
        }
        return ok
    }

    /**
     * 业务接口发生偶发网络异常时调用：不盲目直接断开 UI，而是静默发起一次后台连接核验（含双次防抖容错）。
     */
    suspend fun reportTransientNetworkError(reason: String = "网络波动，正在核验连接") {
        mutex.withLock {
            // 强制跳过冷却窗口以便立即对活跃地址做真实存活核验
            lastVerifiedAtMillis = 0L
        }
        attemptReconnect(discovered = null, userInitiated = false)
    }

    /** 显式标记当前连接已断开，转回后台静默守候状态。 */
    suspend fun markConnectionLost(reason: String = "连接已断开，正在等待同网自动重连") {
        mutex.withLock {
            val saved = pairedComputer ?: return@withLock
            consecutivePingFailures = 0
            lastVerifiedAtMillis = 0L
            if (!paused && _state.value !is PuarConnectionState.AuthRevoked) {
                _state.value = PuarConnectionState.Searching(saved, reason)
            }
        }
    }

    private suspend fun probeMatchingEndpoints(
        candidates: List<Pair<String, Int>>,
        expectedDeviceId: String,
    ): List<Pair<String, Int>> = coroutineScope {
        candidates.map { (host, port) ->
            async {
                val info = runCatching { gateway.fetchInfo(host, port) }.getOrNull()
                if (info != null && info.deviceId == expectedDeviceId) host to port else null
            }
        }.awaitAll().filterNotNull()
    }

    private fun buildCandidateEndpoints(
        saved: PairedComputer,
        discovered: DiscoveredComputer?,
    ): List<Pair<String, Int>> {
        val result = linkedSetOf<Pair<String, Int>>()
        // 优先保留上次成功通信的首选地址，其次尝试局域网新广播地址与历史地址
        saved.lastHosts.firstOrNull()?.takeIf { it.isNotBlank() }?.let { primary ->
            result.add(primary.trim() to saved.port)
        }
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
