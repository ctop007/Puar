package com.tiwei.puar

import com.tiwei.puar.protocol.PuarApiClient
import com.tiwei.puar.protocol.PuarFormatters
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.nio.charset.StandardCharsets
import java.nio.file.Files
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicReference

/**
 * 双向高速流式文件上传下载协议与 HTTP/1.1 真实套接字交互单元测试。
 */
class StreamingTransferProtocolTest {
    private lateinit var serverSocket: ServerSocket
    private val executor = Executors.newCachedThreadPool()
    private var port: Int = 0
    private val client = PuarApiClient(streamChunkBytes = 16 * 1024)

    @Volatile
    private var routeHandler: ((MiniHttpRequest) -> MiniHttpResponse)? = null

    @Before
    fun setUp() {
        serverSocket = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
        port = serverSocket.localPort
        executor.submit {
            while (!serverSocket.isClosed) {
                val socket = runCatching { serverSocket.accept() }.getOrNull() ?: break
                executor.submit {
                    socket.use { sock ->
                        val req = readHttpRequest(sock.getInputStream()) ?: return@use
                        val resp = routeHandler?.invoke(req)
                            ?: MiniHttpResponse(404, "application/json", """{"ok":false,"error":"未找到"}""".toByteArray())
                        val statusText = if (resp.status == 200) "OK" else "Error"
                        val header = buildString {
                            append("HTTP/1.1 ${resp.status} $statusText\r\n")
                            append("Content-Type: ${resp.contentType}\r\n")
                            append("Content-Length: ${resp.body.size}\r\n")
                            append("Connection: close\r\n\r\n")
                        }.toByteArray(StandardCharsets.UTF_8)
                        val out = sock.getOutputStream()
                        out.write(header)
                        out.write(resp.body)
                        out.flush()
                    }
                }
            }
        }
    }

    @After
    fun tearDown() {
        runCatching { serverSocket.close() }
        executor.shutdownNow()
    }

    @Test
    fun `流式分块上传预检回执与大字节流完整性验证`() = runTest {
        val capturedAuth = AtomicReference<String>()
        val capturedUploadId = AtomicReference<String>()
        val capturedFileName = AtomicReference<String>()
        val capturedPayload = AtomicReference<ByteArray>()

        // 构造 320 KB 跨多块测试二进制载荷
        val payloadBytes = ByteArray(320 * 1024) { idx -> (idx % 251).toByte() }

        routeHandler = { req ->
            when (req.path) {
                "/api/upload/receipt" -> MiniHttpResponse(
                    200,
                    "application/json",
                    """{"ok":true,"received":false}""".toByteArray(StandardCharsets.UTF_8),
                )
                "/api/upload" -> {
                    capturedAuth.set(req.headers["authorization"])
                    capturedUploadId.set(req.headers["x-upload-request-id"])
                    capturedFileName.set(req.headers["x-file-name"])
                    capturedPayload.set(req.body)
                    MiniHttpResponse(
                        200,
                        "application/json",
                        """{"ok":true,"id":"srv-99","fileName":"测试视频 4K.mp4","size":${req.body.size}}"""
                            .toByteArray(StandardCharsets.UTF_8),
                    )
                }
                else -> MiniHttpResponse(404, "application/json", """{"ok":false}""".toByteArray())
            }
        }

        val receipt = client.checkUploadReceipt(
            host = "127.0.0.1",
            port = port,
            token = "secret-token",
            requestId = "req-uuid-123",
            fileName = "测试视频 4K.mp4",
            expectedBytes = payloadBytes.size.toLong(),
        )
        assertFalse(receipt.received)

        var lastProgressBytes = 0L
        val uploadResult = client.uploadFileStream(
            host = "127.0.0.1",
            port = port,
            token = "secret-token",
            requestId = "req-uuid-123",
            fileName = "测试视频 4K.mp4",
            totalBytes = payloadBytes.size.toLong(),
            clientName = "Xiaomi 15",
            openStream = { ByteArrayInputStream(payloadBytes) },
            onProgress = { sent, _ -> lastProgressBytes = sent },
        )

        assertEquals("Bearer secret-token", capturedAuth.get())
        assertEquals("req-uuid-123", capturedUploadId.get())
        assertTrue(capturedFileName.get().contains("%20"))
        assertArrayEquals(payloadBytes, capturedPayload.get())
        assertEquals(payloadBytes.size.toLong(), lastProgressBytes)
        assertEquals("srv-99", uploadResult.id)
        assertEquals(payloadBytes.size.toLong(), uploadResult.size)
    }

    @Test
    fun `电脑发手机 Outbox 列表解析与单文件流式下载及 Ack 签收`() = runTest {
        val tempDir = Files.createTempDirectory("puar_download_test").toFile()
        val ackedBody = AtomicReference<String>()
        val remoteFileBytes = ByteArray(180 * 1024) { idx -> ((idx * 7) % 253).toByte() }

        try {
            routeHandler = { req ->
                when (req.path) {
                    "/api/outbox" -> {
                        val json = """
                            {
                              "ok": true,
                              "deviceId": "mac-1",
                              "items": [
                                {
                                  "id": "item-abc",
                                  "fileName": "设计稿海报.png",
                                  "size": ${remoteFileBytes.size},
                                  "status": "waiting",
                                  "sentBytes": 0,
                                  "createdAt": 1735440000000,
                                  "mimeType": "image/png"
                                }
                              ]
                            }
                        """.trimIndent().toByteArray(StandardCharsets.UTF_8)
                        MiniHttpResponse(200, "application/json", json)
                    }
                    "/api/outbox/download/item-abc" -> MiniHttpResponse(200, "image/png", remoteFileBytes)
                    "/api/outbox/ack" -> {
                        ackedBody.set(req.body.toString(StandardCharsets.UTF_8))
                        MiniHttpResponse(200, "application/json", """{"ok":true}""".toByteArray(StandardCharsets.UTF_8))
                    }
                    else -> MiniHttpResponse(404, "application/json", """{"ok":false}""".toByteArray())
                }
            }

            val items = client.fetchOutbox("127.0.0.1", port, "tok-1")
            assertEquals(1, items.size)
            assertTrue(items.first().isImage)

            val dest = java.io.File(tempDir, items.first().fileName)
            client.downloadOutboxFileStream(
                host = "127.0.0.1",
                port = port,
                token = "tok-1",
                itemId = "item-abc",
                destinationFile = dest,
                expectedBytes = remoteFileBytes.size.toLong(),
            )
            client.ackOutboxItem("127.0.0.1", port, "tok-1", "item-abc")

            assertTrue(dest.exists())
            assertArrayEquals(remoteFileBytes, dest.readBytes())
            assertTrue(ackedBody.get().contains("item-abc"))
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    fun `文件名安全净化与媒体文件名路径穿越拦截`() {
        assertEquals("report.pdf", PuarFormatters.sanitizeFileName("../../etc/report.pdf"))
        assertEquals("photo_01.jpg", PuarFormatters.sanitizeFileName("..\\photo:01.jpg"))
        assertFalse(PuarFormatters.isSafeMediaFileName("../a1b2.png"))
        assertFalse(PuarFormatters.isSafeMediaFileName("media/a1b2.png"))
        assertTrue(PuarFormatters.isSafeMediaFileName("a1b2c3d4e5f6.mp4"))
    }

    private data class MiniHttpRequest(
        val method: String,
        val path: String,
        val headers: Map<String, String>,
        val body: ByteArray,
    )

    private data class MiniHttpResponse(
        val status: Int,
        val contentType: String,
        val body: ByteArray,
    )

    private fun readHttpRequest(input: InputStream): MiniHttpRequest? {
        val headerOut = ByteArrayOutputStream()
        var matched = 0
        val delimiter = byteArrayOf(13, 10, 13, 10)
        while (true) {
            val b = input.read()
            if (b < 0) return null
            headerOut.write(b)
            if (b.toByte() == delimiter[matched]) {
                matched++
                if (matched == 4) break
            } else {
                matched = if (b.toByte() == delimiter[0]) 1 else 0
            }
        }
        val headerText = headerOut.toByteArray().toString(StandardCharsets.UTF_8).trimEnd()
        val lines = headerText.split("\r\n")
        val reqParts = lines.firstOrNull()?.split(" ") ?: return null
        if (reqParts.size < 2) return null
        val method = reqParts[0]
        val path = reqParts[1].substringBefore('?')
        val headers = linkedMapOf<String, String>()
        lines.drop(1).forEach { line ->
            val idx = line.indexOf(':')
            if (idx > 0) {
                headers[line.substring(0, idx).trim().lowercase()] = line.substring(idx + 1).trim()
            }
        }
        val contentLength = headers["content-length"]?.toIntOrNull() ?: 0
        val body = ByteArray(contentLength)
        var offset = 0
        while (offset < contentLength) {
            val r = input.read(body, offset, contentLength - offset)
            if (r < 0) break
            offset += r
        }
        return MiniHttpRequest(method = method, path = path, headers = headers, body = body)
    }
}
