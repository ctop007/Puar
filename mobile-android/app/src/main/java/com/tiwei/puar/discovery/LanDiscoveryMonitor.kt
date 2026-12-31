package com.tiwei.puar.discovery

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import com.tiwei.puar.protocol.DiscoveredComputer
import com.tiwei.puar.protocol.PuarProtocol
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.SocketTimeoutException
import java.nio.charset.StandardCharsets
import java.util.concurrent.ConcurrentHashMap

/**
 * Android 原生局域网双通道发现器：
 * 1. UDP 52311 端口监听 `puar_drop_announce` 广播与主动发送 `puar_drop_probe` 嗅探包；
 * 2. Android NsdManager (`_http._tcp.`) Bonjour / mDNS 服务实时浏览与 TXT 记录解析；
 * 3. ConnectivityManager 监听 Wi-Fi 接入与网络切换，网络就绪瞬间主动触发嗅探。
 */
class LanDiscoveryMonitor(
    context: Context,
    private val scope: CoroutineScope,
    private val onComputerFound: suspend (List<DiscoveredComputer>) -> Unit = {},
) {
    private val appContext = context.applicationContext
    private val wifiManager = appContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
    private val nsdManager = appContext.getSystemService(Context.NSD_SERVICE) as? NsdManager
    private val connectivityManager = appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager

    private val discoveredMap = ConcurrentHashMap<String, DiscoveredComputer>()
    private val _computers = MutableStateFlow<List<DiscoveredComputer>>(emptyList())
    val computers: StateFlow<List<DiscoveredComputer>> = _computers.asStateFlow()

    private var udpListenJob: Job? = null
    private var probeLoopJob: Job? = null
    private var udpSocket: DatagramSocket? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private var discoveryListener: NsdManager.DiscoveryListener? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private var running = false
    @Volatile
    private var isConnected = false
    @Volatile
    private var lastNotifyMillis = 0L

    /** 同步当前连接状态：已稳定连接时降低主动广播探测频率并过滤重复发现通知。 */
    fun setConnected(connected: Boolean) {
        isConnected = connected
    }

    /** 启动双通道局域网监听与周期主动探测。 */
    @Synchronized
    fun start() {
        if (running) return
        running = true
        acquireMulticastLock()
        startUdpListener()
        startPeriodicProbe()
        startBonjourDiscovery()
        registerWifiCallback()
    }

    /** 停止发现并释放套接字、多播锁与系统回调。 */
    @Synchronized
    fun stop() {
        if (!running) return
        running = false
        unregisterWifiCallback()
        stopBonjourDiscovery()
        probeLoopJob?.cancel()
        probeLoopJob = null
        udpListenJob?.cancel()
        udpListenJob = null
        runCatching { udpSocket?.close() }
        udpSocket = null
        releaseMulticastLock()
    }

    /** 立即向当前局域网所有广播地址发送一次 `puar_drop_probe` 主动嗅探包。 */
    fun sendImmediateProbe() {
        scope.launch(Dispatchers.IO) {
            sendUdpProbeInternal()
        }
    }

    private fun startUdpListener() {
        udpListenJob = scope.launch(Dispatchers.IO) {
            val socket = runCatching {
                DatagramSocket(null).apply {
                    reuseAddress = true
                    broadcast = true
                    soTimeout = 2_000
                    bind(InetSocketAddress(PuarProtocol.DISCOVERY_UDP_PORT))
                }
            }.getOrElse {
                // 若 52311 被占用，回退为随机本地端口仅接收单播探测回复
                runCatching {
                    DatagramSocket().apply {
                        broadcast = true
                        soTimeout = 2_000
                    }
                }.getOrNull()
            } ?: return@launch

            udpSocket = socket
            val buffer = ByteArray(4096)

            while (isActive && running) {
                try {
                    val packet = DatagramPacket(buffer, buffer.size)
                    socket.receive(packet)
                    val jsonText = String(packet.data, packet.offset, packet.length, StandardCharsets.UTF_8)
                    val senderIp = packet.address?.hostAddress.orEmpty()
                    val parsed = DiscoveredComputer.fromUdpPacket(jsonText, senderIp)
                    if (parsed != null) {
                        recordDiscovered(parsed)
                    }
                } catch (_: SocketTimeoutException) {
                    pruneExpiredDevices()
                } catch (_: Exception) {
                    if (!running) break
                    delay(800L)
                }
            }
        }
    }

    private fun startPeriodicProbe() {
        probeLoopJob = scope.launch(Dispatchers.IO) {
            var ticks = 0
            while (isActive && running) {
                ticks += 1
                // 已稳定连接时将主动 UDP 广播探测降频至每 30 秒一次，离线搜索阶段保持每 6 秒一次快速发现。
                if (!isConnected || ticks % 5 == 1) {
                    sendUdpProbeInternal()
                }
                pruneExpiredDevices()
                delay(6_000L)
            }
        }
    }

    private fun sendUdpProbeInternal() {
        val payload = PuarProtocol.buildProbePacketJson().toByteArray(StandardCharsets.UTF_8)
        val targets = collectBroadcastAddresses()
        val socket = udpSocket
        val tempSocket = if (socket == null || socket.isClosed) {
            runCatching { DatagramSocket().apply { broadcast = true } }.getOrNull()
        } else {
            null
        }
        val activeSocket = socket?.takeUnless { it.isClosed } ?: tempSocket ?: return
        try {
            for (addr in targets) {
                runCatching {
                    val packet = DatagramPacket(payload, payload.size, addr, PuarProtocol.DISCOVERY_UDP_PORT)
                    activeSocket.send(packet)
                }
            }
        } finally {
            tempSocket?.close()
        }
    }

    private fun collectBroadcastAddresses(): List<InetAddress> {
        val addresses = linkedSetOf<InetAddress>()
        runCatching { InetAddress.getByName("255.255.255.255") }.getOrNull()?.let { addresses.add(it) }
        runCatching {
            val interfaces = NetworkInterface.getNetworkInterfaces()
            while (interfaces != null && interfaces.hasMoreElements()) {
                val nif = interfaces.nextElement()
                if (!nif.isUp || nif.isLoopback) continue
                for (ia in nif.interfaceAddresses) {
                    val bcast = ia.broadcast
                    if (bcast is Inet4Address) {
                        addresses.add(bcast)
                    }
                }
            }
        }
        return addresses.toList()
    }

    private fun startBonjourDiscovery() {
        val manager = nsdManager ?: return
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(regType: String) {}
            override fun onDiscoveryStopped(serviceType: String) {}
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {}
            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
            override fun onServiceLost(serviceInfo: NsdServiceInfo) {}

            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                val name = serviceInfo.serviceName.orEmpty()
                if (!name.contains("Puar", ignoreCase = true)) return
                resolveBonjourService(manager, serviceInfo)
            }
        }
        discoveryListener = listener
        runCatching {
            manager.discoverServices(PuarProtocol.BONJOUR_SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
        }
    }

    @Suppress("DEPRECATION")
    private fun resolveBonjourService(manager: NsdManager, serviceInfo: NsdServiceInfo) {
        runCatching {
            manager.resolveService(serviceInfo, object : NsdManager.ResolveListener {
                override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) {}

                override fun onServiceResolved(resolved: NsdServiceInfo) {
                    val rawAttrs = resolved.attributes
                    val txtMap = buildMap {
                        for ((k, v) in rawAttrs) {
                            if (k != null) {
                                put(k, v?.let { String(it, StandardCharsets.UTF_8) }.orEmpty())
                            }
                        }
                    }
                    val hostAddr = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                        resolved.hostAddresses.firstOrNull { it is Inet4Address }?.hostAddress
                            ?: resolved.hostAddresses.firstOrNull()?.hostAddress
                    } else {
                        resolved.host?.hostAddress
                    }
                    val computer = DiscoveredComputer.fromBonjourTxt(
                        txtAttributes = txtMap,
                        resolvedHost = hostAddr,
                        resolvedPort = resolved.port,
                        serviceName = resolved.serviceName,
                    )
                    if (computer != null) {
                        scope.launch { recordDiscovered(computer) }
                    }
                }
            })
        }
    }

    private fun stopBonjourDiscovery() {
        val listener = discoveryListener ?: return
        discoveryListener = null
        runCatching { nsdManager?.stopServiceDiscovery(listener) }
    }

    private fun registerWifiCallback() {
        val cm = connectivityManager ?: return
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET)
            .build()
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                sendImmediateProbe()
                scope.launch {
                    onComputerFound(_computers.value)
                }
            }
        }
        networkCallback = callback
        runCatching { cm.registerNetworkCallback(request, callback) }
    }

    private fun unregisterWifiCallback() {
        val cb = networkCallback ?: return
        networkCallback = null
        runCatching { connectivityManager?.unregisterNetworkCallback(cb) }
    }

    private fun acquireMulticastLock() {
        runCatching {
            val lock = wifiManager?.createMulticastLock("puar_lan_discovery")?.apply {
                setReferenceCounted(false)
                acquire()
            }
            multicastLock = lock
        }
    }

    private fun releaseMulticastLock() {
        runCatching {
            if (multicastLock?.isHeld == true) {
                multicastLock?.release()
            }
        }
        multicastLock = null
    }

    private suspend fun recordDiscovered(computer: DiscoveredComputer) {
        val existing = discoveredMap[computer.deviceId]
        val merged = if (existing == null) {
            computer
        } else {
            val combinedHosts = (listOf(computer.host) + computer.hosts + existing.hosts)
                .map { it.trim() }
                .filter { it.isNotEmpty() }
                .distinct()
            computer.copy(
                host = combinedHosts.first(),
                hosts = combinedHosts,
                capabilities = computer.capabilities.ifEmpty { existing.capabilities },
            )
        }
        val semanticallyChanged = existing == null ||
            existing.deviceName != merged.deviceName ||
            existing.host != merged.host ||
            existing.hosts != merged.hosts ||
            existing.port != merged.port ||
            existing.requiresPasscode != merged.requiresPasscode ||
            existing.syncVersion != merged.syncVersion ||
            existing.capabilities != merged.capabilities

        discoveredMap[merged.deviceId] = merged
        if (semanticallyChanged) {
            publishSnapshot()
        }
        // 已连接且设备信息未发生实质变化时不再重复触发状态机，防止每 5 秒周期广播引起界面刷新与状态跳动。
        val now = System.currentTimeMillis()
        if (semanticallyChanged || (!isConnected && now - lastNotifyMillis >= 3_000L)) {
            lastNotifyMillis = now
            onComputerFound(_computers.value)
        }
    }

    private fun pruneExpiredDevices() {
        val cutoff = System.currentTimeMillis() - 25_000L
        var removed = false
        val iterator = discoveredMap.entries.iterator()
        while (iterator.hasNext()) {
            val entry = iterator.next()
            if (entry.value.lastSeenAtMillis < cutoff) {
                iterator.remove()
                removed = true
            }
        }
        if (removed) {
            publishSnapshot()
        }
    }

    private fun publishSnapshot() {
        _computers.value = discoveredMap.values.sortedByDescending { it.lastSeenAtMillis }
    }
}
