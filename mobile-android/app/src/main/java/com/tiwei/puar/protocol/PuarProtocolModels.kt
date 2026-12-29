package com.tiwei.puar.protocol

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import java.net.URI
import java.net.URLDecoder
import java.nio.charset.StandardCharsets
import java.util.Locale
import java.util.UUID

/**
 * Puar 跨端互联与同步协议全局常量（严格对齐 v2 协议规范）。
 */
object PuarProtocol {
    const val VERSION: Int = 1
    const val SYNC_VERSION: Int = 2
    const val DEFAULT_HTTP_PORT: Int = 52310
    const val DISCOVERY_UDP_PORT: Int = 52311
    const val ANNOUNCE_TYPE: String = "puar_drop_announce"
    const val PROBE_TYPE: String = "puar_drop_probe"
    const val QR_SCHEME: String = "puardrop"
    const val BONJOUR_SERVICE_TYPE: String = "_http._tcp."

    /** 构造主动嗅探 UDP 数据报 JSON 文本。 */
    fun buildProbePacketJson(): String = """{"type":"$PROBE_TYPE","v":$VERSION}"""

    /** 宽松且向前兼容的全局 JSON 编解码器。 */
    val json: Json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
        explicitNulls = true
        isLenient = true
    }
}

/**
 * 手动输入的电脑局域网地址（兼容纯 IP、IP:端口、http://IP:端口）。
 */
data class ComputerAddress(
    val host: String,
    val port: Int,
) {
    companion object {
        /** 解析用户输入的局域网地址，非法格式返回空。 */
        fun tryParse(raw: String): ComputerAddress? {
            val trimmed = raw.trim()
            if (trimmed.isEmpty() || trimmed.any { it.isWhitespace() } || trimmed.contains('\\')) {
                return null
            }
            val normalized = if (trimmed.contains("://")) trimmed else "http://$trimmed"
            val uri = runCatching { URI(normalized) }.getOrNull() ?: return null
            if (uri.scheme?.lowercase(Locale.ROOT) != "http") return null
            val host = uri.host?.trim().orEmpty()
            if (host.isEmpty() || uri.rawUserInfo != null || host.contains('%')) return null
            val authority = normalized.substringAfter("://").substringBefore('/').substringBefore('?').substringBefore('#')
            if (authority.endsWith(':')) return null
            val port = if (uri.port != -1) uri.port else PuarProtocol.DEFAULT_HTTP_PORT
            if (port !in 1..65535) return null
            return ComputerAddress(host = host, port = port)
        }
    }
}

/**
 * 局域网双通道（UDP 52311 / Bonjour mDNS）发现的在线电脑设备。
 */
data class DiscoveredComputer(
    val deviceId: String,
    val deviceName: String,
    val host: String,
    val hosts: List<String>,
    val port: Int,
    val requiresPasscode: Boolean,
    val syncVersion: Int = 2,
    val capabilities: List<String> = emptyList(),
    val lastSeenAtMillis: Long = System.currentTimeMillis(),
) {
    companion object {
        /** 从 UDP 52311 广播或单播回复数据包解析电脑信息。 */
        fun fromUdpPacket(rawJson: String, senderIp: String, nowMillis: Long = System.currentTimeMillis()): DiscoveredComputer? {
            val obj = runCatching { PuarProtocol.json.parseToJsonElement(rawJson).jsonObject }.getOrNull() ?: return null
            val type = obj.stringOrNull("type") ?: return null
            if (type != PuarProtocol.ANNOUNCE_TYPE) return null
            val deviceId = obj.stringOrNull("deviceId")?.trim().orEmpty()
            val port = obj.intOrNull("port") ?: 0
            if (deviceId.isEmpty() || port !in 1..65535) return null

            val hostCandidates = linkedSetOf<String>()
            val cleanSender = senderIp.trim().removePrefix("/")
            if (cleanSender.isNotEmpty() && cleanSender != "0.0.0.0") {
                hostCandidates.add(cleanSender)
            }
            val declaredHost = obj.stringOrNull("host")?.trim().orEmpty()
            if (declaredHost.isNotEmpty()) {
                hostCandidates.add(declaredHost)
            }
            (obj["hosts"] as? JsonArray)?.forEach { item ->
                val ip = (item as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
                if (ip.isNotEmpty()) hostCandidates.add(ip)
            }
            if (hostCandidates.isEmpty()) return null

            val capabilities = (obj["capabilities"] as? JsonArray)
                ?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull?.trim() }
                ?.filter { it.isNotEmpty() }
                .orEmpty()

            val deviceName = obj.stringOrNull("deviceName")?.trim().takeUnless { it.isNullOrEmpty() } ?: "Mac 电脑"
            val requiresPasscode = obj.boolOrNull("requiresPasscode") ?: true
            val syncVersion = obj.intOrNull("syncVersion") ?: 1

            return DiscoveredComputer(
                deviceId = deviceId,
                deviceName = deviceName,
                host = hostCandidates.first(),
                hosts = hostCandidates.toList(),
                port = port,
                requiresPasscode = requiresPasscode,
                syncVersion = syncVersion,
                capabilities = capabilities,
                lastSeenAtMillis = nowMillis,
            )
        }

        /** 从 Bonjour / mDNS (_http._tcp) 服务 TXT 属性与解析地址构造发现记录。 */
        fun fromBonjourTxt(
            txtAttributes: Map<String, String>,
            resolvedHost: String?,
            resolvedPort: Int,
            serviceName: String?,
            nowMillis: Long = System.currentTimeMillis(),
        ): DiscoveredComputer? {
            val type = txtAttributes["type"]?.trim()
            if (type != null && type != PuarProtocol.ANNOUNCE_TYPE) return null
            val deviceId = txtAttributes["id"]?.trim().orEmpty()
            val port = txtAttributes["port"]?.trim()?.toIntOrNull() ?: resolvedPort
            if (deviceId.isEmpty() || port !in 1..65535) return null

            val hostCandidates = linkedSetOf<String>()
            val cleanResolved = resolvedHost?.trim()?.removePrefix("/").orEmpty()
            if (cleanResolved.isNotEmpty() && cleanResolved != "0.0.0.0" && !cleanResolved.contains(':')) {
                hostCandidates.add(cleanResolved)
            }
            txtAttributes["hosts"]?.split(',')?.forEach { segment ->
                val ip = segment.trim()
                if (ip.isNotEmpty()) hostCandidates.add(ip)
            }
            if (hostCandidates.isEmpty()) return null

            val fallbackName = serviceName?.removePrefix("Puar 快传 · ")?.trim()
            val deviceName = txtAttributes["name"]?.trim().takeUnless { it.isNullOrEmpty() }
                ?: fallbackName.takeUnless { it.isNullOrEmpty() }
                ?: "Mac 电脑"
            val locked = txtAttributes["locked"]?.trim()
            val requiresPasscode = locked == null || locked == "1" || locked.equals("true", ignoreCase = true)
            val syncVersion = txtAttributes["sync"]?.trim()?.toIntOrNull() ?: 2

            return DiscoveredComputer(
                deviceId = deviceId,
                deviceName = deviceName,
                host = hostCandidates.first(),
                hosts = hostCandidates.toList(),
                port = port,
                requiresPasscode = requiresPasscode,
                syncVersion = syncVersion,
                lastSeenAtMillis = nowMillis,
            )
        }
    }
}

/**
 * 一码通扫二维码配对载荷（同时兼容 `puardrop://pair?...` 与 `http(s)://host:port/?...`）。
 */
data class QrPairPayload(
    val deviceId: String,
    val deviceName: String,
    val hosts: List<String>,
    val port: Int,
    val qrCode: String,
) {
    companion object {
        /** 解析扫描或粘贴得到的二维码内容。 */
        fun tryParse(raw: String): QrPairPayload? {
            val trimmed = raw.trim()
            if (trimmed.isEmpty()) return null
            val uri = runCatching { URI(trimmed) }.getOrNull() ?: return null
            val scheme = uri.scheme?.lowercase(Locale.ROOT).orEmpty()
            val uriHost = uri.host?.trim().orEmpty()
            val isLegacyScheme = scheme == PuarProtocol.QR_SCHEME && uriHost.equals("pair", ignoreCase = true)
            val isWebScheme = (scheme == "http" || scheme == "https") && uriHost.isNotEmpty()
            if (!isLegacyScheme && !isWebScheme) return null

            val params = parseQueryMap(uri.rawQuery)
            val id = params["id"]?.trim().orEmpty()
            val name = params["name"]?.trim().takeUnless { it.isNullOrEmpty() } ?: "Mac 电脑"
            val code = params["code"]?.trim().orEmpty()
            val port = params["port"]?.trim()?.toIntOrNull() ?: if (isWebScheme && uri.port > 0) uri.port else 0

            val hostSet = linkedSetOf<String>()
            if (isWebScheme && uriHost.isNotEmpty()) {
                hostSet.add(uriHost)
            }
            params["hosts"]?.split(',')?.forEach { item ->
                val ip = item.trim()
                if (ip.isNotEmpty()) hostSet.add(ip)
            }

            if (id.isEmpty() || code.isEmpty() || hostSet.isEmpty() || port !in 1..65535) {
                return null
            }
            return QrPairPayload(
                deviceId = id,
                deviceName = name,
                hosts = hostSet.toList(),
                port = port,
                qrCode = code,
            )
        }

        private fun parseQueryMap(rawQuery: String?): Map<String, String> {
            if (rawQuery.isNullOrBlank()) return emptyMap()
            val result = linkedMapOf<String, String>()
            rawQuery.split('&').forEach { segment ->
                if (segment.isBlank()) return@forEach
                val idx = segment.indexOf('=')
                val rawKey = if (idx >= 0) segment.substring(0, idx) else segment
                val rawVal = if (idx >= 0) segment.substring(idx + 1) else ""
                val key = runCatching { URLDecoder.decode(rawKey, StandardCharsets.UTF_8.name()) }.getOrDefault(rawKey)
                val value = runCatching { URLDecoder.decode(rawVal, StandardCharsets.UTF_8.name()) }.getOrDefault(rawVal)
                result[key] = value
            }
            return result
        }
    }
}

/**
 * 首次授权后在手机本地安全存储的受信任电脑绑定记录。
 */
@Serializable
data class PairedComputer(
    val deviceId: String,
    val deviceName: String,
    val token: String,
    val lastHosts: List<String>,
    val port: Int,
    val saveDirName: String = "Downloads",
    val syncVersion: Int = 2,
    val lastConnectedAtMillis: Long = System.currentTimeMillis(),
) {
    /** 当前首选连接主机地址。 */
    val primaryHost: String
        get() = lastHosts.firstOrNull { it.isNotBlank() } ?: ""

    /** 将最新验证成功的主机置顶并去重保留历史候选地址。 */
    fun withActiveEndpoint(
        activeHost: String,
        activePort: Int = port,
        extraHosts: List<String> = emptyList(),
        updatedName: String = deviceName,
        updatedSaveDir: String = saveDirName,
        nowMillis: Long = System.currentTimeMillis(),
    ): PairedComputer {
        val merged = linkedSetOf<String>()
        if (activeHost.isNotBlank()) merged.add(activeHost.trim())
        extraHosts.forEach { if (it.isNotBlank()) merged.add(it.trim()) }
        lastHosts.forEach { if (it.isNotBlank()) merged.add(it.trim()) }
        return copy(
            deviceName = updatedName.ifBlank { deviceName },
            lastHosts = merged.take(8),
            port = activePort,
            saveDirName = updatedSaveDir.ifBlank { saveDirName },
            lastConnectedAtMillis = nowMillis,
        )
    }
}

/** 电脑端 `/api/info` 公开基础信息。 */
data class ComputerPublicInfo(
    val deviceId: String,
    val deviceName: String,
    val requiresPasscode: Boolean,
)

/** 电脑端 `/api/ping` 鉴权握手响应。 */
data class PingResult(
    val deviceId: String,
    val deviceName: String,
    val clientName: String,
    val saveDirName: String,
    val canRename: Boolean,
)

/** 配对请求体模型（`POST /api/pair`）。 */
@Serializable
data class PairRequestPayload(
    val mode: String,
    val qrCode: String? = null,
    val passcode: String? = null,
    val clientId: String,
    val clientName: String,
)

/** 电脑发往手机的待接收文件条目（`GET /api/outbox`）。 */
@Serializable
data class OutboxFileItem(
    val id: String,
    val fileName: String,
    val size: Long,
    val status: String = "waiting",
    val sentBytes: Long = 0L,
    val createdAt: Long = 0L,
    val mimeType: String = "application/octet-stream",
) {
    /** 判断是否为支持缩略图与灯箱预览的图片。 */
    val isImage: Boolean
        get() = mimeType.startsWith("image/", ignoreCase = true) ||
            fileName.substringAfterLast('.', "").lowercase(Locale.ROOT) in setOf("jpg", "jpeg", "png", "webp", "gif", "heic", "bmp")

    /** 判断是否为音视频媒体。 */
    val isMediaPreviewable: Boolean
        get() = isImage ||
            mimeType.startsWith("video/", ignoreCase = true) ||
            mimeType.startsWith("audio/", ignoreCase = true) ||
            fileName.substringAfterLast('.', "").lowercase(Locale.ROOT) in setOf("mp4", "mov", "m4v", "mp3", "m4a", "wav", "aac")
}

/** 上传防重预检回执（`GET /api/upload/receipt`）。 */
data class UploadReceiptResult(
    val received: Boolean,
    val savedName: String? = null,
    val bytes: Long? = null,
)

/** 流式上传完成响应（兼容 v1 与 v2 字段）。 */
data class UploadFileResult(
    val id: String,
    val fileName: String,
    val size: Long,
)

/** 双向传输队列单条状态模型。 */
enum class TransferDirection { UPLOAD, DOWNLOAD }

enum class TransferJobStatus { QUEUED, RUNNING, COMPLETED, FAILED }

data class TransferJobItem(
    val id: String = UUID.randomUUID().toString(),
    val remoteId: String? = null,
    val direction: TransferDirection,
    val fileName: String,
    val localPath: String? = null,
    val mimeType: String = "application/octet-stream",
    val totalBytes: Long,
    val transferredBytes: Long = 0L,
    val bytesPerSecond: Double = 0.0,
    val status: TransferJobStatus = TransferJobStatus.QUEUED,
    val errorMessage: String? = null,
    val updatedAtMillis: Long = System.currentTimeMillis(),
) {
    val progress: Float
        get() = when {
            status == TransferJobStatus.COMPLETED -> 1f
            totalBytes <= 0L -> 0f
            else -> (transferredBytes.toDouble() / totalBytes.toDouble()).toFloat().coerceIn(0f, 1f)
        }
}

/**
 * 待办 1-3 档优先级枚举（对齐桌面端 TodoPriority 规范）。
 */
enum class TodoPriority(
    val code: Int,
    val sortRank: Int,
    val title: String,
    val shortLabel: String,
) {
    NONE(code = 0, sortRank = 4, title = "无优先级", shortLabel = "无"),
    HIGH(code = 1, sortRank = 1, title = "1档 · 高优先级", shortLabel = "1档"),
    MEDIUM(code = 2, sortRank = 2, title = "2档 · 中优先级", shortLabel = "2档"),
    LOW(code = 3, sortRank = 3, title = "3档 · 低优先级", shortLabel = "3档");

    companion object {
        fun fromCode(code: Int): TodoPriority = entries.firstOrNull { it.code == code } ?: NONE
    }
}

/**
 * 笔记或待办引用的本地图床媒体元数据。
 */
@Serializable
data class SyncMediaRef(
    val path: String,
    val sha256: String,
    val size: Long,
    val mimeType: String,
) {
    /** 位于 `NotesVault/media/` 下的纯文件名（例如 `<sha256>.png`）。 */
    val fileName: String
        get() = path.removePrefix("media/").substringAfterLast('/')
}

/**
 * 待办（Todo）与 Markdown 笔记统一跨端同步记录模型 `SyncDeskRecord`。
 */
@Serializable
data class SyncDeskRecord(
    val id: String,
    val kind: String,
    val title: String,
    val body: String = "",
    val created: Long,
    val updated: Long,
    val deletedAt: Long? = null,
    val completed: Long? = null,
    val pinned: Boolean = false,
    val scheduled: Long? = null,
    val tags: List<String> = emptyList(),
    val noteIDs: List<String> = emptyList(),
    val priority: Int = 0,
    val sortOrder: Double? = null,
    val mediaRefs: List<SyncMediaRef> = emptyList(),
) {
    companion object {
        const val KIND_TODO = "todo"
        const val KIND_NOTE = "note"

        /** 待办列表排序比较器：1档 -> 2档 -> 3档 -> 无，同档按手动排序权重、计划时间、更新时间排列。 */
        val todoComparator: Comparator<SyncDeskRecord> = Comparator { a, b ->
            val aDone = a.completed != null
            val bDone = b.completed != null
            if (aDone != bDone) return@Comparator if (aDone) 1 else -1

            val rankA = TodoPriority.fromCode(a.priority).sortRank
            val rankB = TodoPriority.fromCode(b.priority).sortRank
            if (rankA != rankB) return@Comparator rankA.compareTo(rankB)

            val orderCompare = when {
                a.sortOrder != null && b.sortOrder != null && a.sortOrder != b.sortOrder ->
                    a.sortOrder.compareTo(b.sortOrder)
                a.sortOrder == null && b.sortOrder != null -> -1
                a.sortOrder != null && b.sortOrder == null -> 1
                else -> 0
            }
            if (orderCompare != 0) return@Comparator orderCompare

            val scheduleCompare = when {
                a.scheduled != null && b.scheduled != null && a.scheduled != b.scheduled ->
                    a.scheduled.compareTo(b.scheduled)
                a.scheduled != null && b.scheduled == null -> -1
                a.scheduled == null && b.scheduled != null -> 1
                else -> 0
            }
            if (scheduleCompare != 0) return@Comparator scheduleCompare

            val updatedCompare = b.updated.compareTo(a.updated)
            if (updatedCompare != 0) updatedCompare else b.id.compareTo(a.id)
        }
    }

    /** 合并比较时使用的有效变更时间戳：`max(updated, deletedAt ?: 0)`。 */
    val effectiveTimestamp: Long
        get() = maxOf(updated, deletedAt ?: 0L)
}

/** `POST /api/sync/notes` 请求体。 */
@Serializable
data class NotesSyncRequest(
    val since: Long,
    val clientTime: Long,
    val changes: List<SyncDeskRecord>,
)

/** `POST /api/sync/notes` 响应体。 */
@Serializable
data class NotesSyncResponse(
    val ok: Boolean = true,
    val serverTime: Long = 0L,
    val changes: List<SyncDeskRecord> = emptyList(),
    val missingOnServerMedia: List<String> = emptyList(),
    val availableOnServerMedia: List<String> = emptyList(),
)

/**
 * 电脑端主控的跨端剪贴板与常用片段同步配置 `ClipboardSyncConfig`。
 */
@Serializable
data class ClipboardSyncConfig(
    val enabled: Boolean = true,
    val maxHistoryCount: Int = 50,
    val syncText: Boolean = true,
    val syncImage: Boolean = true,
    val syncVideo: Boolean = false,
    val syncSnippets: Boolean = true,
) {
    /** 规范化历史条数上限，防止异常值。 */
    val normalizedMaxCount: Int
        get() = maxHistoryCount.coerceIn(1, 500)

    /** 判断指定剪贴板内容类型是否允许跨端同步。 */
    fun allowsKind(kind: String): Boolean {
        if (!enabled) return false
        return when (kind.lowercase(Locale.ROOT)) {
            SyncClipEntry.KIND_TEXT -> syncText
            SyncClipEntry.KIND_IMAGE -> syncImage
            SyncClipEntry.KIND_VIDEO -> syncVideo
            else -> false
        }
    }
}

/**
 * 跨端剪贴板单条记录模型 `SyncClipEntry`。
 */
@Serializable
data class SyncClipEntry(
    val id: String,
    val origin: String,
    val deviceName: String,
    val kind: String,
    val text: String? = null,
    val mediaId: String? = null,
    val mediaFileName: String? = null,
    val mediaSize: Long? = null,
    val mimeType: String = "text/plain",
    val thumbnailBase64: String? = null,
    val createdAt: Long,
) {
    companion object {
        const val ORIGIN_PHONE = "phone"
        const val ORIGIN_MAC = "mac"
        const val KIND_TEXT = "text"
        const val KIND_IMAGE = "image"
        const val KIND_VIDEO = "video"
    }
}

/** 电脑端同步到手机的常用片段分组模型。 */
@Serializable
data class SyncSnippetGroup(
    val id: String,
    val name: String,
    val position: Int = 0,
)

/** 电脑端同步到手机的常用片段条目模型。 */
@Serializable
data class SyncSnippet(
    val id: String,
    val groupId: String = "",
    val groupName: String = "",
    val name: String,
    val text: String,
)

/** `GET /api/sync/clipboard/state` 响应体。 */
@Serializable
data class ClipboardStateResponse(
    val ok: Boolean = true,
    val serverTime: Long = 0L,
    val config: ClipboardSyncConfig = ClipboardSyncConfig(),
    val macItems: List<SyncClipEntry> = emptyList(),
    val phoneItems: List<SyncClipEntry> = emptyList(),
    val snippetGroups: List<SyncSnippetGroup> = emptyList(),
    val snippets: List<SyncSnippet> = emptyList(),
)

/**
 * 字节容量、传输速率与文件名的统一格式化与安全净化工具。
 */
object PuarFormatters {
    /** 格式化字节数为易读容量字符串。 */
    fun formatBytes(bytes: Long): String {
        val safe = bytes.coerceAtLeast(0L)
        if (safe < 1024L) return "$safe B"
        val units = arrayOf("KB", "MB", "GB", "TB")
        var value = safe / 1024.0
        var unitIdx = 0
        while (value >= 1024.0 && unitIdx < units.lastIndex) {
            value /= 1024.0
            unitIdx++
        }
        val pattern = if (value >= 100.0) "%.0f %s" else "%.1f %s"
        return String.format(Locale.US, pattern, value, units[unitIdx])
    }

    /** 格式化传输速率。 */
    fun formatSpeed(bytesPerSecond: Double): String {
        if (bytesPerSecond <= 1.0) return "准备中…"
        return "${formatBytes(bytesPerSecond.toLong())}/s"
    }

    /** 净化远端传入的文件名，防止路径穿越和非法字符。 */
    fun sanitizeFileName(rawName: String, fallbackPrefix: String = "file"): String {
        val decoded = runCatching { URLDecoder.decode(rawName, StandardCharsets.UTF_8.name()) }.getOrDefault(rawName)
        val base = decoded.substringAfterLast('/').substringAfterLast('\\')
        val cleaned = buildString {
            for (ch in base) {
                if (ch.code < 32 || ch == '/' || ch == '\\' || ch == ':' || ch == '\u0000') {
                    append('_')
                } else {
                    append(ch)
                }
            }
        }.trim().trimStart('.')
        if (cleaned.isEmpty() || cleaned == "." || cleaned == "..") {
            return "$fallbackPrefix-${System.currentTimeMillis()}"
        }
        return if (cleaned.length <= 180) cleaned else {
            val ext = cleaned.substringAfterLast('.', "")
            val stem = cleaned.substringBeforeLast('.', cleaned)
            if (ext.isEmpty() || ext.length > 24) cleaned.take(180) else "${stem.take(150)}.$ext"
        }
    }

    /** 校验图床或剪贴板媒体文件名是否安全（仅允许字母数字、点、横线与下划线，拒绝路径穿越）。 */
    fun isSafeMediaFileName(name: String): Boolean {
        val trimmed = name.trim()
        if (trimmed.isEmpty() || trimmed.contains("..") || trimmed.contains('/') || trimmed.contains('\\')) {
            return false
        }
        return trimmed.all { it.isLetterOrDigit() || it == '.' || it == '_' || it == '-' }
    }

    /** 根据扩展名推断标准 MIME 类型。 */
    fun guessMimeType(fileName: String): String {
        return when (fileName.substringAfterLast('.', "").lowercase(Locale.ROOT)) {
            "jpg", "jpeg" -> "image/jpeg"
            "png" -> "image/png"
            "gif" -> "image/gif"
            "webp" -> "image/webp"
            "heic", "heif" -> "image/heic"
            "mp4", "m4v" -> "video/mp4"
            "mov" -> "video/quicktime"
            "mp3" -> "audio/mpeg"
            "m4a" -> "audio/mp4"
            "wav" -> "audio/wav"
            "md" -> "text/markdown"
            "txt" -> "text/plain"
            "pdf" -> "application/pdf"
            "zip" -> "application/zip"
            else -> "application/octet-stream"
        }
    }
}

private fun JsonObject.stringOrNull(key: String): String? =
    (this[key] as? JsonPrimitive)?.contentOrNull

private fun JsonObject.intOrNull(key: String): Int? =
    (this[key] as? JsonPrimitive)?.intOrNull

private fun JsonObject.boolOrNull(key: String): Boolean? =
    (this[key] as? JsonPrimitive)?.booleanOrNull
