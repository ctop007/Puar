package com.tiwei.puar

import com.tiwei.puar.discovery.AutoReconnectStateMachine
import com.tiwei.puar.discovery.ComputerProbeGateway
import com.tiwei.puar.discovery.PuarConnectionState
import com.tiwei.puar.protocol.ComputerAddress
import com.tiwei.puar.protocol.ComputerPublicInfo
import com.tiwei.puar.protocol.DiscoveredComputer
import com.tiwei.puar.protocol.PairedComputer
import com.tiwei.puar.protocol.PingResult
import com.tiwei.puar.protocol.PuarApiException
import com.tiwei.puar.protocol.QrPairPayload
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 局域网发现解析、一码通扫二维码解析与「一次授权、同网自动重连」状态机单元测试。
 */
class AutoReconnectStateMachineTest {

    @Test
    fun `解析 UDP 52311 广播数据包与 Bonjour TXT 记录`() {
        val rawJson = """
            {
              "type": "puar_drop_announce",
              "v": 1,
              "syncVersion": 2,
              "capabilities": ["transfer", "notes_sync", "clipboard_sync", "snippets_sync"],
              "deviceId": "4f8c2b10-1234",
              "deviceName": "ctop 的 Mac mini",
              "host": "192.168.1.10",
              "hosts": ["192.168.1.10", "192.168.31.88"],
              "port": 52310,
              "requiresPasscode": true
            }
        """.trimIndent()

        val fromUdp = DiscoveredComputer.fromUdpPacket(rawJson, senderIp = "192.168.1.10")
        assertNotNull(fromUdp)
        assertEquals("4f8c2b10-1234", fromUdp!!.deviceId)
        assertEquals("ctop 的 Mac mini", fromUdp.deviceName)
        assertEquals(52310, fromUdp.port)
        assertTrue(fromUdp.requiresPasscode)
        assertEquals(listOf("192.168.1.10", "192.168.31.88"), fromUdp.hosts)
        assertTrue("notes_sync" in fromUdp.capabilities)

        val fromBonjour = DiscoveredComputer.fromBonjourTxt(
            txtAttributes = mapOf(
                "type" to "puar_drop_announce",
                "v" to "1",
                "sync" to "2",
                "id" to "4f8c2b10-1234",
                "name" to "ctop 的 MacBook Pro",
                "port" to "52310",
                "hosts" to "10.0.0.8,10.0.0.9",
                "locked" to "0",
            ),
            resolvedHost = "10.0.0.8",
            resolvedPort = 52310,
            serviceName = "Puar 快传 · ctop 的 MacBook Pro",
        )
        assertNotNull(fromBonjour)
        assertEquals("4f8c2b10-1234", fromBonjour!!.deviceId)
        assertFalse(fromBonjour.requiresPasscode)
        assertEquals(listOf("10.0.0.8", "10.0.0.9"), fromBonjour.hosts)
    }

    @Test
    fun `兼容 puardrop 协议二维码与网页一码通扫二维码解析`() {
        val legacyUri = "puardrop://pair?v=1&id=dev-001&name=MacStudio&hosts=192.168.1.20,10.0.0.5&port=52310&code=abcdef123456"
        val legacy = QrPairPayload.tryParse(legacyUri)
        assertNotNull(legacy)
        assertEquals("dev-001", legacy!!.deviceId)
        assertEquals("MacStudio", legacy.deviceName)
        assertEquals(listOf("192.168.1.20", "10.0.0.5"), legacy.hosts)
        assertEquals(52310, legacy.port)
        assertEquals("abcdef123456", legacy.qrCode)

        val webUri = "http://192.168.1.66:52310/?v=1&id=dev-002&name=Mac%20mini&hosts=192.168.1.66&port=52310&code=998877"
        val web = QrPairPayload.tryParse(webUri)
        assertNotNull(web)
        assertEquals("dev-002", web!!.deviceId)
        assertEquals("Mac mini", web.deviceName)
        assertEquals(listOf("192.168.1.66"), web.hosts)
        assertEquals("998877", web.qrCode)

        assertNull(QrPairPayload.tryParse("https://example.com/no-params"))
        assertEquals(ComputerAddress("192.168.1.15", 52310), ComputerAddress.tryParse("192.168.1.15"))
        assertEquals(ComputerAddress("192.168.1.15", 53000), ComputerAddress.tryParse("http://192.168.1.15:53000"))
    }

    @Test
    fun `旧缓存 IP 失效后收到同网新 IP 广播自动免密重连并触发双向同步`() = runTest {
        val persistedRecords = mutableListOf<PairedComputer>()
        var autoConnectSyncTriggered = 0

        // 模拟路由器重分配 IP：旧地址 192.168.1.10 已变成另一台陌生电脑，新地址 192.168.1.88 才是目标电脑
        val fakeGateway = object : ComputerProbeGateway {
            override suspend fun fetchInfo(host: String, port: Int): ComputerPublicInfo {
                return when (host) {
                    "192.168.1.10" -> ComputerPublicInfo("other-mac-id", "别人的电脑", requiresPasscode = true)
                    "192.168.1.88" -> ComputerPublicInfo("my-mac-id", "ctop 的 Mac", requiresPasscode = true)
                    else -> throw PuarApiException("连接超时", connectionLost = true)
                }
            }

            override suspend fun ping(host: String, port: Int, token: String): PingResult {
                if (host == "192.168.1.88" && token == "valid-token-48hex") {
                    return PingResult(
                        deviceId = "my-mac-id",
                        deviceName = "ctop 的 Mac",
                        clientName = "Xiaomi 15",
                        saveDirName = "Downloads",
                        canRename = true,
                    )
                }
                throw PuarApiException("未授权", statusCode = 401)
            }
        }

        val stateMachine = AutoReconnectStateMachine(
            gateway = fakeGateway,
            onPersistPairedComputer = { persistedRecords.add(it) },
            onAutoConnected = { _, _, _ -> autoConnectSyncTriggered++ },
            clockMillis = { 1735440000000L },
        )

        val saved = PairedComputer(
            deviceId = "my-mac-id",
            deviceName = "ctop 的 Mac",
            token = "valid-token-48hex",
            lastHosts = listOf("192.168.1.10"),
            port = 52310,
        )
        stateMachine.bindPairedComputer(saved)

        // 仅凭旧缓存 IP 探测：192.168.1.10 的 deviceId 不匹配，应安全拒绝误连并保持 Searching
        val firstTry = stateMachine.attemptReconnect()
        assertFalse(firstTry)
        assertTrue(stateMachine.state.value is PuarConnectionState.Searching)
        assertEquals(0, autoConnectSyncTriggered)

        // 局域网收到目标电脑在新 IP 192.168.1.88 的广播，自动触发握手并成功进入 Connected
        val discovered = DiscoveredComputer(
            deviceId = "my-mac-id",
            deviceName = "ctop 的 Mac",
            host = "192.168.1.88",
            hosts = listOf("192.168.1.88"),
            port = 52310,
            requiresPasscode = true,
        )
        val reconnected = stateMachine.onDiscoveredComputers(listOf(discovered))
        assertTrue(reconnected)
        val connectedState = stateMachine.state.value as PuarConnectionState.Connected
        assertEquals("192.168.1.88", connectedState.activeHost)
        assertEquals(1, autoConnectSyncTriggered)
        assertEquals("192.168.1.88", persistedRecords.last().primaryHost)
    }

    @Test
    fun `电脑端移除信任返回 401 时准确进入 AuthRevoked 状态`() = runTest {
        val revokedGateway = object : ComputerProbeGateway {
            override suspend fun fetchInfo(host: String, port: Int): ComputerPublicInfo =
                ComputerPublicInfo("mac-001", "Mac Studio", requiresPasscode = true)

            override suspend fun ping(host: String, port: Int, token: String): PingResult =
                throw PuarApiException("凭证无效或已被电脑端移除", statusCode = 401)
        }

        val machine = AutoReconnectStateMachine(gateway = revokedGateway)
        machine.bindPairedComputer(
            PairedComputer(
                deviceId = "mac-001",
                deviceName = "Mac Studio",
                token = "revoked-token",
                lastHosts = listOf("192.168.1.50"),
                port = 52310,
            ),
        )
        val ok = machine.attemptReconnect()
        assertFalse(ok)
        assertTrue(machine.state.value is PuarConnectionState.AuthRevoked)
    }

    @Test
    fun `已连接状态下高频收到局域网广播与偶发单次网络抖动时绝不闪烁跳变状态栏`() = runTest {
        var nowMillis = 1_735_440_000_000L
        var pingCallCount = 0
        var shouldFailPing = false

        val gateway = object : ComputerProbeGateway {
            override suspend fun fetchInfo(host: String, port: Int): ComputerPublicInfo {
                if (shouldFailPing) throw PuarApiException("瞬时网络抖动", connectionLost = true)
                return ComputerPublicInfo("mac-stable", "ctop MacBook Pro", requiresPasscode = true)
            }

            override suspend fun ping(host: String, port: Int, token: String): PingResult {
                pingCallCount++
                if (shouldFailPing) throw PuarApiException("瞬时网络抖动", connectionLost = true)
                return PingResult(
                    deviceId = "mac-stable",
                    deviceName = "ctop MacBook Pro",
                    clientName = "Xiaomi 15",
                    saveDirName = "Downloads",
                    canRename = true,
                )
            }
        }

        val machine = AutoReconnectStateMachine(
            gateway = gateway,
            clockMillis = { nowMillis },
            keepAliveCooldownMs = 15_000L,
            disconnectFailureThreshold = 2,
        )
        val paired = PairedComputer(
            deviceId = "mac-stable",
            deviceName = "ctop MacBook Pro",
            token = "tok-123",
            lastHosts = listOf("192.168.3.5"),
            port = 52310,
        )
        machine.bindPairedComputer(paired, markConnectedHost = "192.168.3.5")
        assertTrue(machine.state.value is PuarConnectionState.Connected)

        val broadcast = DiscoveredComputer(
            deviceId = "mac-stable",
            deviceName = "ctop MacBook Pro",
            host = "192.168.3.5",
            hosts = listOf("192.168.3.5"),
            port = 52310,
            requiresPasscode = true,
        )

        // 1. 冷却窗口（15 秒）内连续收到 UDP 广播：零 HTTP 请求、零 Verifying 闪烁
        nowMillis += 3_000L
        assertTrue(machine.onDiscoveredComputers(listOf(broadcast)))
        assertTrue(machine.state.value is PuarConnectionState.Connected)
        assertEquals(0, pingCallCount)

        // 2. 超过冷却窗口后收到广播：后台静默执行 1 次 ping，但状态始终保持 Connected，绝不跳到 Verifying
        nowMillis += 16_000L
        assertTrue(machine.onDiscoveredComputers(listOf(broadcast)))
        assertTrue(machine.state.value is PuarConnectionState.Connected)
        assertEquals(1, pingCallCount)

        // 3. 模拟偶发单次网络抖动：第 1 次失败应容错保持 Connected，不立即掉线闪烁
        shouldFailPing = true
        machine.reportTransientNetworkError("单次请求超时")
        assertTrue(machine.state.value is PuarConnectionState.Connected)

        // 4. 连续第 2 次确认不可达后，才平滑切换到 Searching 同网待命状态
        machine.reportTransientNetworkError("再次核验超时")
        assertTrue(machine.state.value is PuarConnectionState.Searching)
    }
}
