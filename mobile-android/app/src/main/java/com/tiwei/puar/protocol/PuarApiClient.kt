package com.tiwei.puar.protocol

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.nio.charset.StandardCharsets
import kotlin.coroutines.coroutineContext

/**
 * 跨端网络请求异常，携带 HTTP 状态码与连接中断标记供重连状态机判断。
 */
class PuarApiException(
    override val message: String,
    val statusCode: Int? = null,
    val connectionLost: Boolean = false,
) : Exception(message) {
    /** 是否因电脑端移除信任凭证导致的 401 未授权错误。 */
    val isUnauthorized: Boolean
        get() = statusCode == 401
}

/**
 * Puar 跨端互联与同步 HTTP/1.1 流式客户端。
 * 所有大文件与多媒体上传下载均采用固定长度分块流式传输，严禁整文件读入内存。
 */
class PuarApiClient(
    private val connectTimeoutMs: Int = 5_000,
    private val readTimeoutMs: Int = 30_000,
    private val streamChunkBytes: Int = 128 * 1024,
) {
    /** 获取电脑端公开信息（`GET /api/info`）。 */
    suspend fun fetchInfo(host: String, port: Int): ComputerPublicInfo = withContext(Dispatchers.IO) {
        val obj = requestJsonObject(
            method = "GET",
            url = buildUrl(host, port, "/api/info"),
            timeoutMs = 3_500,
        )
        parsePublicInfoJson(obj)
    }

    /** 携带受信任访问令牌执行心跳握手验证（`GET /api/ping`）。 */
    suspend fun ping(host: String, port: Int, token: String): PingResult = withContext(Dispatchers.IO) {
        val obj = requestJsonObject(
            method = "GET",
            url = buildUrl(host, port, "/api/ping"),
            token = token,
            timeoutMs = 3_500,
        )
        parsePingJson(obj)
    }

    /** 首次扫码、6位连接密码或开放模式配对绑定（`POST /api/pair`）。 */
    suspend fun pair(
        host: String,
        port: Int,
        allHosts: List<String>,
        payload: PairRequestPayload,
    ): PairedComputer = withContext(Dispatchers.IO) {
        val body = PuarProtocol.json.encodeToString(payload)
        val obj = requestJsonObject(
            method = "POST",
            url = buildUrl(host, port, "/api/pair"),
            jsonBody = body,
            timeoutMs = 6_000,
        )
        parsePairResponse(obj, activeHost = host, allHosts = allHosts, port = port)
    }

    /** 同步更新手机在电脑端显示的设备名称（`POST /api/device/name`）。 */
    suspend fun updateClientName(
        host: String,
        port: Int,
        token: String,
        deviceId: String,
        clientName: String,
    ) = withContext(Dispatchers.IO) {
        val body = """{"deviceId":${PuarProtocol.json.encodeToString(deviceId)},"clientName":${PuarProtocol.json.encodeToString(clientName)}}"""
        requestJsonObject(
            method = "POST",
            url = buildUrl(host, port, "/api/device/name"),
            token = token,
            jsonBody = body,
            timeoutMs = 4_000,
        )
    }

    /** 主动通知电脑端断开当前会话（`POST /api/disconnect`）。 */
    suspend fun disconnect(host: String, port: Int, token: String) = withContext(Dispatchers.IO) {
        runCatching {
            requestJsonObject(
                method = "POST",
                url = buildUrl(host, port, "/api/disconnect"),
                token = token,
                timeoutMs = 2_500,
            )
        }
    }

    /** 快速发送纯文本到电脑剪贴板（`POST /api/text`）。 */
    suspend fun sendQuickText(host: String, port: Int, token: String, text: String) = withContext(Dispatchers.IO) {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) throw PuarApiException("发送文字不能为空")
        val body = PuarProtocol.json.encodeToString(mapOf("text" to text))
        requestJsonObject(
            method = "POST",
            url = buildUrl(host, port, "/api/text"),
            token = token,
            jsonBody = body,
            timeoutMs = 5_000,
        )
    }

    /**
     * 上传前防重预检（`GET /api/upload/receipt`）。
     * 同时携带 v2 规范头（`X-Upload-Request-Id` / `X-Expected-Bytes`）与 v1 兼容头（`X-Upload-ID` / `X-File-Size`）。
     */
    suspend fun checkUploadReceipt(
        host: String,
        port: Int,
        token: String,
        requestId: String,
        fileName: String,
        expectedBytes: Long,
    ): UploadReceiptResult = withContext(Dispatchers.IO) {
        val encodedName = urlEncodeHeaderValue(fileName)
        val headers = mapOf(
            "X-Upload-Request-Id" to requestId,
            "X-Upload-ID" to requestId,
            "X-File-Name" to encodedName,
            "X-Expected-Bytes" to expectedBytes.toString(),
            "X-File-Size" to expectedBytes.toString(),
        )
        try {
            val obj = requestJsonObject(
                method = "GET",
                url = buildUrl(host, port, "/api/upload/receipt"),
                token = token,
                extraHeaders = headers,
                timeoutMs = 4_000,
            )
            parseUploadReceiptJson(obj)
        } catch (e: PuarApiException) {
            if (e.statusCode == 404) {
                UploadReceiptResult(received = false)
            } else {
                throw e
            }
        }
    }

    /**
     * 分块流式上传大文件/照片/视频到电脑（`POST /api/upload`）。
     * 使用 `setFixedLengthStreamingMode(totalBytes)` 直接将输入流逐块刷入底层 Socket，零整文件内存驻留。
     */
    suspend fun uploadFileStream(
        host: String,
        port: Int,
        token: String,
        requestId: String,
        fileName: String,
        totalBytes: Long,
        clientName: String,
        openStream: () -> InputStream,
        onProgress: (sentBytes: Long, bytesPerSecond: Double) -> Unit = { _, _ -> },
    ): UploadFileResult = withContext(Dispatchers.IO) {
        if (totalBytes < 0L) throw PuarApiException("无效的文件大小")
        val conn = (URL(buildUrl(host, port, "/api/upload")).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            instanceFollowRedirects = false
            connectTimeout = connectTimeoutMs
            readTimeout = 60_000
            doOutput = true
            useCaches = false
            setFixedLengthStreamingMode(totalBytes)
            setRequestProperty("Authorization", "Bearer $token")
            setRequestProperty("Content-Type", "application/octet-stream")
            setRequestProperty("Content-Length", totalBytes.toString())
            setRequestProperty("X-File-Name", urlEncodeHeaderValue(fileName))
            setRequestProperty("X-Upload-Request-Id", requestId)
            setRequestProperty("X-Upload-ID", requestId)
            setRequestProperty("X-Expected-Bytes", totalBytes.toString())
            setRequestProperty("X-File-Size", totalBytes.toString())
            setRequestProperty("X-Device-Name", urlEncodeHeaderValue(clientName))
        }

        try {
            val startNanos = System.nanoTime()
            var lastReportMs = 0L
            var sent = 0L
            val buffer = ByteArray(streamChunkBytes)

            openStream().use { rawIn ->
                BufferedInputStream(rawIn, streamChunkBytes).use { input ->
                    BufferedOutputStream(conn.outputStream, streamChunkBytes).use { output ->
                        while (sent < totalBytes) {
                            coroutineContext.ensureActive()
                            val toRead = minOf(buffer.size.toLong(), totalBytes - sent).toInt()
                            val count = input.read(buffer, 0, toRead)
                            if (count < 0) break
                            output.write(buffer, 0, count)
                            sent += count
                            val nowMs = System.currentTimeMillis()
                            if (nowMs - lastReportMs >= 100L || sent >= totalBytes) {
                                lastReportMs = nowMs
                                val elapsedSec = ((System.nanoTime() - startNanos) / 1_000_000_000.0).coerceAtLeast(0.05)
                                onProgress(sent, sent / elapsedSec)
                            }
                        }
                        output.flush()
                    }
                }
            }

            if (sent != totalBytes) {
                throw PuarApiException("读取本地文件流未达预期长度（$sent / $totalBytes）")
            }

            val code = conn.responseCode
            val responseBody = readResponseText(conn, code)
            val obj = parseJsonObjectOrThrow(responseBody, code)
            if (code == 200 && obj["ok"]?.let { (it as? JsonPrimitive)?.booleanOrNull } == true) {
                parseUploadResultJson(obj, fallbackId = requestId, fallbackName = fileName, fallbackSize = totalBytes)
            } else {
                val err = (obj["error"] as? JsonPrimitive)?.contentOrNull ?: "上传失败（状态码 $code）"
                throw PuarApiException(err, statusCode = code)
            }
        } catch (e: PuarApiException) {
            throw e
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            throw PuarApiException("文件发送中断：${e.message ?: "网络连接异常"}", connectionLost = true)
        } finally {
            conn.disconnect()
        }
    }

    /** 拉取电脑发往手机的待收文件队列（`GET /api/outbox`）。 */
    suspend fun fetchOutbox(host: String, port: Int, token: String): List<OutboxFileItem> = withContext(Dispatchers.IO) {
        val rawText = requestRawText(
            method = "GET",
            url = buildUrl(host, port, "/api/outbox"),
            token = token,
            timeoutMs = 4_500,
        )
        parseOutboxListJson(rawText)
    }

    /** 构造电脑待发图片缩略图地址（`/api/outbox/thumb/<id>`）。 */
    fun buildOutboxThumbUrl(host: String, port: Int, token: String, itemId: String): String =
        "${buildUrl(host, port, "/api/outbox/thumb/${urlEncodePathSegment(itemId)}")}?token=${urlEncodeHeaderValue(token)}"

    /** 构造电脑待发媒体在线预览地址（`/api/outbox/preview/<id>`）。 */
    fun buildOutboxPreviewUrl(host: String, port: Int, token: String, itemId: String): String =
        "${buildUrl(host, port, "/api/outbox/preview/${urlEncodePathSegment(itemId)}")}?token=${urlEncodeHeaderValue(token)}"

    /** 流式下载单个电脑待发文件（`GET /api/outbox/download/<id>`）。 */
    suspend fun downloadOutboxFileStream(
        host: String,
        port: Int,
        token: String,
        itemId: String,
        destinationFile: File,
        expectedBytes: Long = -1L,
        onProgress: (receivedBytes: Long, bytesPerSecond: Double) -> Unit = { _, _ -> },
    ): File = streamDownloadToFile(
        url = buildUrl(host, port, "/api/outbox/download/${urlEncodePathSegment(itemId)}"),
        token = token,
        destinationFile = destinationFile,
        expectedBytes = expectedBytes,
        onProgress = onProgress,
    )

    /** 流式下载多文件无压缩 ZIP 归档（`GET /api/outbox/archive?ids=<id1,id2>`）。 */
    suspend fun downloadOutboxArchiveStream(
        host: String,
        port: Int,
        token: String,
        itemIds: List<String>,
        destinationFile: File,
        onProgress: (receivedBytes: Long, bytesPerSecond: Double) -> Unit = { _, _ -> },
    ): File {
        val query = if (itemIds.isEmpty()) "" else "?ids=${urlEncodeHeaderValue(itemIds.joinToString(","))}"
        return streamDownloadToFile(
            url = "${buildUrl(host, port, "/api/outbox/archive")}$query",
            token = token,
            destinationFile = destinationFile,
            expectedBytes = -1L,
            onProgress = onProgress,
        )
    }

    /** 下载落盘后向电脑端提交签收确认（`POST /api/outbox/ack`）。 */
    suspend fun ackOutboxItem(host: String, port: Int, token: String, itemId: String) = withContext(Dispatchers.IO) {
        val body = PuarProtocol.json.encodeToString(mapOf("id" to itemId))
        requestJsonObject(
            method = "POST",
            url = buildUrl(host, port, "/api/outbox/ack"),
            token = token,
            jsonBody = body,
            timeoutMs = 4_000,
        )
    }

    /** 待办与 Markdown 笔记双向增量同步（`POST /api/sync/notes`）。 */
    suspend fun syncNotes(
        host: String,
        port: Int,
        token: String,
        request: NotesSyncRequest,
    ): NotesSyncResponse = withContext(Dispatchers.IO) {
        val body = PuarProtocol.json.encodeToString(request)
        val raw = requestRawText(
            method = "POST",
            url = buildUrl(host, port, "/api/sync/notes"),
            token = token,
            jsonBody = body,
            timeoutMs = 15_000,
        )
        PuarProtocol.json.decodeFromString<NotesSyncResponse>(raw)
    }

    /** 流式上传缺失的笔记本地图床媒体到电脑（`PUT /api/sync/media/<filename>`）。 */
    suspend fun uploadNotesMediaStream(
        host: String,
        port: Int,
        token: String,
        fileName: String,
        sha256: String,
        mediaFile: File,
    ) = withContext(Dispatchers.IO) {
        if (!PuarFormatters.isSafeMediaFileName(fileName)) {
            throw PuarApiException("不安全的媒体文件名：$fileName")
        }
        streamPutMediaFile(
            url = buildUrl(host, port, "/api/sync/media/${urlEncodePathSegment(fileName)}"),
            token = token,
            sourceFile = mediaFile,
            sha256Header = sha256,
        )
    }

    /** 从电脑流式下载手机缺失的笔记图床媒体（`GET /api/sync/media/<filename>`）。 */
    suspend fun downloadNotesMediaStream(
        host: String,
        port: Int,
        token: String,
        fileName: String,
        destinationFile: File,
    ): File {
        if (!PuarFormatters.isSafeMediaFileName(fileName)) {
            throw PuarApiException("不安全的媒体文件名：$fileName")
        }
        return streamDownloadToFile(
            url = buildUrl(host, port, "/api/sync/media/${urlEncodePathSegment(fileName)}"),
            token = token,
            destinationFile = destinationFile,
        )
    }

    /** 拉取电脑端主控剪贴板配置、双端剪贴板历史与常用片段（`GET /api/sync/clipboard/state?since=<ms>`）。 */
    suspend fun fetchClipboardState(
        host: String,
        port: Int,
        token: String,
        sinceMillis: Long = 0L,
    ): ClipboardStateResponse = withContext(Dispatchers.IO) {
        val raw = requestRawText(
            method = "GET",
            url = "${buildUrl(host, port, "/api/sync/clipboard/state")}?since=$sinceMillis",
            token = token,
            timeoutMs = 8_000,
        )
        PuarProtocol.json.decodeFromString<ClipboardStateResponse>(raw)
    }

    /** 手机推送新剪贴板条目到电脑（`POST /api/sync/clipboard/push`）。 */
    suspend fun pushClipboardEntry(
        host: String,
        port: Int,
        token: String,
        entry: SyncClipEntry,
    ) = withContext(Dispatchers.IO) {
        val body = PuarProtocol.json.encodeToString(entry)
        requestJsonObject(
            method = "POST",
            url = buildUrl(host, port, "/api/sync/clipboard/push"),
            token = token,
            jsonBody = body,
            timeoutMs = 8_000,
        )
    }

    /** 流式上传剪贴板图片或视频原文件（`PUT /api/sync/clipboard/media/<mediaId>`）。 */
    suspend fun uploadClipboardMediaStream(
        host: String,
        port: Int,
        token: String,
        mediaId: String,
        sourceFile: File,
    ) = withContext(Dispatchers.IO) {
        if (!PuarFormatters.isSafeMediaFileName(mediaId)) {
            throw PuarApiException("不安全的剪贴板媒体标识：$mediaId")
        }
        streamPutMediaFile(
            url = buildUrl(host, port, "/api/sync/clipboard/media/${urlEncodePathSegment(mediaId)}"),
            token = token,
            sourceFile = sourceFile,
            sha256Header = mediaId.substringBefore('.'),
        )
    }

    /** 流式下载电脑剪贴板中的图片或视频原文件（`GET /api/sync/clipboard/media/<mediaId>`）。 */
    suspend fun downloadClipboardMediaStream(
        host: String,
        port: Int,
        token: String,
        mediaId: String,
        destinationFile: File,
    ): File {
        if (!PuarFormatters.isSafeMediaFileName(mediaId)) {
            throw PuarApiException("不安全的剪贴板媒体标识：$mediaId")
        }
        return streamDownloadToFile(
            url = buildUrl(host, port, "/api/sync/clipboard/media/${urlEncodePathSegment(mediaId)}"),
            token = token,
            destinationFile = destinationFile,
        )
    }

    private suspend fun streamPutMediaFile(
        url: String,
        token: String,
        sourceFile: File,
        sha256Header: String?,
    ) {
        if (!sourceFile.exists() || !sourceFile.isFile) {
            throw PuarApiException("待上传媒体文件不存在：${sourceFile.name}")
        }
        val length = sourceFile.length()
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = "PUT"
            instanceFollowRedirects = false
            connectTimeout = connectTimeoutMs
            readTimeout = 60_000
            doOutput = true
            useCaches = false
            setFixedLengthStreamingMode(length)
            setRequestProperty("Authorization", "Bearer $token")
            setRequestProperty("Content-Type", "application/octet-stream")
            setRequestProperty("Content-Length", length.toString())
            if (!sha256Header.isNullOrBlank()) {
                setRequestProperty("X-Content-SHA256", sha256Header)
            }
        }
        try {
            val buffer = ByteArray(streamChunkBytes)
            sourceFile.inputStream().buffered(streamChunkBytes).use { input ->
                conn.outputStream.buffered(streamChunkBytes).use { output ->
                    while (true) {
                        coroutineContext.ensureActive()
                        val read = input.read(buffer)
                        if (read < 0) break
                        output.write(buffer, 0, read)
                    }
                    output.flush()
                }
            }
            val code = conn.responseCode
            val text = readResponseText(conn, code)
            if (code !in 200..299) {
                val obj = runCatching { PuarProtocol.json.parseToJsonElement(text).jsonObject }.getOrNull()
                val err = (obj?.get("error") as? JsonPrimitive)?.contentOrNull ?: "媒体上传失败（状态码 $code）"
                throw PuarApiException(err, statusCode = code)
            }
        } catch (e: PuarApiException) {
            throw e
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            throw PuarApiException("媒体流上传异常：${e.message ?: "网络中断"}", connectionLost = true)
        } finally {
            conn.disconnect()
        }
    }

    private suspend fun streamDownloadToFile(
        url: String,
        token: String,
        destinationFile: File,
        expectedBytes: Long = -1L,
        onProgress: (receivedBytes: Long, bytesPerSecond: Double) -> Unit = { _, _ -> },
    ): File = withContext(Dispatchers.IO) {
        destinationFile.parentFile?.mkdirs()
        val tempFile = File(destinationFile.parentFile, ".${destinationFile.name}.${System.nanoTime()}.part")
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            instanceFollowRedirects = false
            connectTimeout = connectTimeoutMs
            readTimeout = 60_000
            useCaches = false
            setRequestProperty("Authorization", "Bearer $token")
        }
        var completed = false
        try {
            val code = conn.responseCode
            if (code != 200) {
                val errText = readResponseText(conn, code)
                val obj = runCatching { PuarProtocol.json.parseToJsonElement(errText).jsonObject }.getOrNull()
                val msg = (obj?.get("error") as? JsonPrimitive)?.contentOrNull ?: "下载失败（状态码 $code）"
                throw PuarApiException(msg, statusCode = code)
            }
            val contentLength = conn.contentLengthLong
            if (expectedBytes >= 0L && contentLength >= 0L && contentLength != expectedBytes) {
                throw PuarApiException("远端文件大小已变更，请重试")
            }
            val targetTotal = if (expectedBytes >= 0L) expectedBytes else contentLength
            val startNanos = System.nanoTime()
            var lastReportMs = 0L
            var received = 0L
            val buffer = ByteArray(streamChunkBytes)

            conn.inputStream.buffered(streamChunkBytes).use { input ->
                FileOutputStream(tempFile).buffered(streamChunkBytes).use { output ->
                    while (true) {
                        coroutineContext.ensureActive()
                        val count = input.read(buffer)
                        if (count < 0) break
                        if (targetTotal >= 0L && received + count > targetTotal) {
                            throw PuarApiException("接收字节超出声明文件长度")
                        }
                        output.write(buffer, 0, count)
                        received += count
                        val nowMs = System.currentTimeMillis()
                        if (nowMs - lastReportMs >= 100L) {
                            lastReportMs = nowMs
                            val elapsedSec = ((System.nanoTime() - startNanos) / 1_000_000_000.0).coerceAtLeast(0.05)
                            onProgress(received, received / elapsedSec)
                        }
                    }
                    output.flush()
                }
            }
            if (targetTotal >= 0L && received != targetTotal) {
                throw PuarApiException("文件下载不完整（$received / $targetTotal）")
            }
            val elapsedSec = ((System.nanoTime() - startNanos) / 1_000_000_000.0).coerceAtLeast(0.05)
            onProgress(received, received / elapsedSec)

            if (destinationFile.exists()) {
                destinationFile.delete()
            }
            if (!tempFile.renameTo(destinationFile)) {
                tempFile.copyTo(destinationFile, overwrite = true)
                tempFile.delete()
            }
            completed = true
            destinationFile
        } catch (e: PuarApiException) {
            throw e
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            throw PuarApiException("流式下载中断：${e.message ?: "连接异常"}", connectionLost = true)
        } finally {
            conn.disconnect()
            if (!completed && tempFile.exists()) {
                tempFile.delete()
            }
        }
    }

    private fun requestJsonObject(
        method: String,
        url: String,
        token: String? = null,
        jsonBody: String? = null,
        extraHeaders: Map<String, String> = emptyMap(),
        timeoutMs: Int = readTimeoutMs,
    ): JsonObject {
        val raw = requestRawText(method, url, token, jsonBody, extraHeaders, timeoutMs)
        return parseJsonObjectOrThrow(raw, 200)
    }

    private fun requestRawText(
        method: String,
        url: String,
        token: String? = null,
        jsonBody: String? = null,
        extraHeaders: Map<String, String> = emptyMap(),
        timeoutMs: Int = readTimeoutMs,
    ): String {
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = method
            instanceFollowRedirects = false
            connectTimeout = minOf(connectTimeoutMs, timeoutMs)
            readTimeout = timeoutMs
            useCaches = false
            if (!token.isNullOrBlank()) {
                setRequestProperty("Authorization", "Bearer $token")
            }
            extraHeaders.forEach { (k, v) -> setRequestProperty(k, v) }
        }
        try {
            if (jsonBody != null) {
                val bytes = jsonBody.toByteArray(StandardCharsets.UTF_8)
                conn.doOutput = true
                conn.setFixedLengthStreamingMode(bytes.size)
                conn.setRequestProperty("Content-Type", "application/json; charset=utf-8")
                conn.outputStream.use { it.write(bytes) }
            }
            val code = conn.responseCode
            val text = readResponseText(conn, code)
            if (code in 200..299) {
                val maybeObj = runCatching { PuarProtocol.json.parseToJsonElement(text).jsonObject }.getOrNull()
                if (maybeObj != null && (maybeObj["ok"] as? JsonPrimitive)?.booleanOrNull == false) {
                    val err = (maybeObj["error"] as? JsonPrimitive)?.contentOrNull ?: "请求被电脑端拒绝"
                    throw PuarApiException(err, statusCode = code)
                }
                return text
            }
            val maybeObj = runCatching { PuarProtocol.json.parseToJsonElement(text).jsonObject }.getOrNull()
            val err = (maybeObj?.get("error") as? JsonPrimitive)?.contentOrNull ?: "请求失败（状态码 $code）"
            throw PuarApiException(err, statusCode = code)
        } catch (e: PuarApiException) {
            throw e
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            throw PuarApiException("无法连接电脑：${e.message ?: "请检查同网状态"}", connectionLost = true)
        } finally {
            conn.disconnect()
        }
    }

    private fun readResponseText(conn: HttpURLConnection, statusCode: Int): String {
        val stream = if (statusCode in 200..299) conn.inputStream else (conn.errorStream ?: conn.inputStream)
        return stream?.bufferedReader(StandardCharsets.UTF_8)?.use { it.readText() }.orEmpty()
    }

    private fun parseJsonObjectOrThrow(raw: String, statusCode: Int): JsonObject {
        return runCatching { PuarProtocol.json.parseToJsonElement(raw).jsonObject }.getOrElse {
            throw PuarApiException("电脑端响应格式无效（状态码 $statusCode）", statusCode = statusCode)
        }
    }

    companion object {
        /** 构造基础 HTTP 接口 URL（兼容 IPv4 与域名）。 */
        fun buildUrl(host: String, port: Int, path: String): String {
            val cleanHost = host.trim()
            val cleanPath = if (path.startsWith("/")) path else "/$path"
            return "http://$cleanHost:$port$cleanPath"
        }

        /** 对放入 HTTP 请求头或查询参数的文件名执行标准 UTF-8 百分号编码（空格编码为 `%20`）。 */
        fun urlEncodeHeaderValue(raw: String): String =
            URLEncoder.encode(raw, StandardCharsets.UTF_8.name()).replace("+", "%20")

        /** 对单个 URL 路径段执行安全编码。 */
        fun urlEncodePathSegment(raw: String): String = urlEncodeHeaderValue(raw)

        /** 解析 `/api/info` 响应 JSON 对象。 */
        fun parsePublicInfoJson(obj: JsonObject): ComputerPublicInfo {
            val deviceId = (obj["deviceId"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
            if (deviceId.isEmpty()) throw PuarApiException("目标地址不是有效的 Puar 服务")
            val deviceName = (obj["deviceName"] as? JsonPrimitive)?.contentOrNull?.trim().takeUnless { it.isNullOrEmpty() } ?: "Mac 电脑"
            val requiresPasscode = (obj["requiresPasscode"] as? JsonPrimitive)?.booleanOrNull ?: true
            return ComputerPublicInfo(deviceId = deviceId, deviceName = deviceName, requiresPasscode = requiresPasscode)
        }

        /** 解析 `/api/ping` 响应 JSON 对象。 */
        fun parsePingJson(obj: JsonObject): PingResult {
            val deviceId = (obj["deviceId"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
            val deviceName = (obj["deviceName"] as? JsonPrimitive)?.contentOrNull?.trim().takeUnless { it.isNullOrEmpty() } ?: "Mac 电脑"
            val clientName = (obj["clientName"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
            val saveDirName = (obj["saveDirName"] as? JsonPrimitive)?.contentOrNull?.trim().takeUnless { it.isNullOrEmpty() } ?: "Downloads"
            val canRename = (obj["canRename"] as? JsonPrimitive)?.booleanOrNull ?: false
            return PingResult(
                deviceId = deviceId,
                deviceName = deviceName,
                clientName = clientName,
                saveDirName = saveDirName,
                canRename = canRename,
            )
        }

        /** 解析 `/api/pair` 配对响应并生成持久化绑定记录。 */
        fun parsePairResponse(
            obj: JsonObject,
            activeHost: String,
            allHosts: List<String>,
            port: Int,
        ): PairedComputer {
            val token = (obj["token"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
            val deviceId = (obj["deviceId"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
            if (token.isEmpty() || deviceId.isEmpty()) {
                throw PuarApiException("电脑端未返回有效的授权令牌")
            }
            val deviceName = (obj["deviceName"] as? JsonPrimitive)?.contentOrNull?.trim().takeUnless { it.isNullOrEmpty() } ?: "Mac 电脑"
            val saveDirName = (obj["saveDirName"] as? JsonPrimitive)?.contentOrNull?.trim().takeUnless { it.isNullOrEmpty() } ?: "Downloads"
            val syncVersion = (obj["syncVersion"] as? JsonPrimitive)?.longOrNull?.toInt() ?: 2
            val mergedHosts = linkedSetOf<String>().apply {
                if (activeHost.isNotBlank()) add(activeHost.trim())
                allHosts.forEach { if (it.isNotBlank()) add(it.trim()) }
            }.toList()
            return PairedComputer(
                deviceId = deviceId,
                deviceName = deviceName,
                token = token,
                lastHosts = mergedHosts,
                port = port,
                saveDirName = saveDirName,
                syncVersion = syncVersion,
            )
        }

        /** 解析 `/api/upload/receipt` 防重回执 JSON。 */
        fun parseUploadReceiptJson(obj: JsonObject): UploadReceiptResult {
            val received = (obj["received"] as? JsonPrimitive)?.booleanOrNull ?: false
            val savedName = (obj["savedName"] as? JsonPrimitive)?.contentOrNull
                ?: (obj["fileName"] as? JsonPrimitive)?.contentOrNull
            val bytes = (obj["bytes"] as? JsonPrimitive)?.longOrNull
                ?: (obj["size"] as? JsonPrimitive)?.longOrNull
            return UploadReceiptResult(received = received, savedName = savedName, bytes = bytes)
        }

        /** 解析 `/api/upload` 上传响应 JSON（同时兼容 v1 `savedName/bytes` 与 v2 `id/fileName/size`）。 */
        fun parseUploadResultJson(
            obj: JsonObject,
            fallbackId: String,
            fallbackName: String,
            fallbackSize: Long,
        ): UploadFileResult {
            val id = (obj["id"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() } ?: fallbackId
            val name = (obj["fileName"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }
                ?: (obj["savedName"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }
                ?: fallbackName
            val size = (obj["size"] as? JsonPrimitive)?.longOrNull
                ?: (obj["bytes"] as? JsonPrimitive)?.longOrNull
                ?: fallbackSize
            return UploadFileResult(id = id, fileName = name, size = size)
        }

        /** 解析 `/api/outbox` 待收文件列表 JSON。 */
        fun parseOutboxListJson(rawJson: String): List<OutboxFileItem> {
            val obj = runCatching { PuarProtocol.json.parseToJsonElement(rawJson).jsonObject }.getOrNull()
                ?: return emptyList()
            val arr = obj["items"] as? JsonArray ?: return emptyList()
            return arr.mapNotNull { elem ->
                runCatching {
                    PuarProtocol.json.decodeFromJsonElement(OutboxFileItem.serializer(), elem)
                }.getOrNull()
            }.filter { it.id.isNotBlank() && it.fileName.isNotBlank() && it.size >= 0L }
        }
    }
}
