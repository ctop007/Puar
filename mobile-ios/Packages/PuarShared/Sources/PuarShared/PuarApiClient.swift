import Foundation

/// 跨端网络请求错误类型，包含 HTTP 状态码与断连标记供自动重连状态机判断。
public struct PuarApiError: LocalizedError, Sendable, Equatable {
    public let message: String
    public let statusCode: Int?
    public let connectionLost: Bool

    public init(_ message: String, statusCode: Int? = nil, connectionLost: Bool = false) {
        self.message = message
        self.statusCode = statusCode
        self.connectionLost = connectionLost
    }

    public var errorDescription: String? { message }

    public var isUnauthorized: Bool { statusCode == 401 }
}

/// Puar 跨端互联与双向流式传输 HTTP/1.1 客户端（Swift 6 `Sendable` 安全）。
/// 大文件与多媒体上传下载均使用 `URLSession` 文件流任务，零整文件内存占用。
public final class PuarApiClient: Sendable {
    private let session: URLSession
    private let configuration: URLSessionConfiguration

    public init(configuration: URLSessionConfiguration = .ephemeral) {
        let copy = (configuration.copy() as? URLSessionConfiguration) ?? .ephemeral
        copy.timeoutIntervalForRequest = 30
        copy.timeoutIntervalForResource = 3600
        copy.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.configuration = copy
        self.session = URLSession(configuration: copy)
    }

    /// 获取电脑端公开基础信息（`GET /api/info`）。
    public func fetchInfo(host: String, port: UInt16) async throws -> ComputerPublicInfo {
        let obj = try await requestJSONDictionary(
            method: "GET",
            url: Self.makeURL(host: host, port: port, path: "/api/info"),
            timeout: 3.5
        )
        let deviceId = (obj["deviceId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !deviceId.isEmpty else {
            throw PuarApiError("目标设备不是有效的 Puar 服务")
        }
        let name = (obj["deviceName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let requiresPasscode = (obj["requiresPasscode"] as? Bool) ?? true
        return ComputerPublicInfo(
            deviceId: deviceId,
            deviceName: name.isEmpty ? "Mac 电脑" : name,
            requiresPasscode: requiresPasscode
        )
    }

    /// 携带信任访问令牌执行握手验证（`GET /api/ping`）。
    public func ping(host: String, port: UInt16, token: String) async throws -> PingResult {
        let obj = try await requestJSONDictionary(
            method: "GET",
            url: Self.makeURL(host: host, port: port, path: "/api/ping"),
            token: token,
            timeout: 3.5
        )
        let deviceId = (obj["deviceId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let deviceName = (obj["deviceName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Mac 电脑"
        let clientName = (obj["clientName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let saveDirName = (obj["saveDirName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Downloads"
        let canRename = (obj["canRename"] as? Bool) ?? false
        return PingResult(
            deviceId: deviceId,
            deviceName: deviceName.isEmpty ? "Mac 电脑" : deviceName,
            clientName: clientName,
            saveDirName: saveDirName.isEmpty ? "Downloads" : saveDirName,
            canRename: canRename
        )
    }

    /// 首次扫码、6 位密码或开放模式配对绑定（`POST /api/pair`）。
    public func pair(
        host: String,
        port: UInt16,
        allHosts: [String],
        payload: PairRequestPayload
    ) async throws -> PairedComputer {
        let body = try JSONEncoder().encode(payload)
        let obj = try await requestJSONDictionary(
            method: "POST",
            url: Self.makeURL(host: host, port: port, path: "/api/pair"),
            body: body,
            timeout: 6.0
        )
        let token = (obj["token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let deviceId = (obj["deviceId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !token.isEmpty, !deviceId.isEmpty else {
            throw PuarApiError("电脑端未返回有效的配对凭证")
        }
        let deviceName = (obj["deviceName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Mac 电脑"
        let saveDirName = (obj["saveDirName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Downloads"
        let syncVersion = (obj["syncVersion"] as? NSNumber)?.intValue ?? 2

        var mergedHosts: [String] = [host]
        for h in allHosts {
            let clean = h.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty && !mergedHosts.contains(clean) {
                mergedHosts.append(clean)
            }
        }
        return PairedComputer(
            deviceId: deviceId,
            deviceName: deviceName.isEmpty ? "Mac 电脑" : deviceName,
            token: token,
            lastHosts: mergedHosts,
            port: port,
            saveDirName: saveDirName.isEmpty ? "Downloads" : saveDirName,
            syncVersion: syncVersion
        )
    }

    /// 更新手机在电脑端显示的设备名称（`POST /api/device/name`）。
    public func updateClientName(
        host: String,
        port: UInt16,
        token: String,
        deviceId: String,
        clientName: String
    ) async throws {
        let body = try JSONEncoder().encode(["deviceId": deviceId, "clientName": clientName])
        _ = try await requestJSONDictionary(
            method: "POST",
            url: Self.makeURL(host: host, port: port, path: "/api/device/name"),
            token: token,
            body: body,
            timeout: 4.0
        )
    }

    /// 主动通知电脑端断开当前会话（`POST /api/disconnect`）。
    public func disconnect(host: String, port: UInt16, token: String) async {
        _ = try? await requestJSONDictionary(
            method: "POST",
            url: Self.makeURL(host: host, port: port, path: "/api/disconnect"),
            token: token,
            timeout: 2.5
        )
    }

    /// 快速发送纯文本到电脑剪贴板（`POST /api/text`）。
    public func sendQuickText(host: String, port: UInt16, token: String, text: String) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw PuarApiError("发送文字不能为空")
        }
        let body = try JSONEncoder().encode(["text": text])
        _ = try await requestJSONDictionary(
            method: "POST",
            url: Self.makeURL(host: host, port: port, path: "/api/text"),
            token: token,
            body: body,
            timeout: 5.0
        )
    }

    /// 上传前防重预检（`GET /api/upload/receipt`）。
    public func checkUploadReceipt(
        host: String,
        port: UInt16,
        token: String,
        requestId: String,
        fileName: String,
        expectedBytes: Int64
    ) async throws -> UploadReceiptResult {
        let encodedName = Self.percentEncodeHeaderValue(fileName)
        let headers = [
            "X-Upload-Request-Id": requestId,
            "X-Upload-ID": requestId,
            "X-File-Name": encodedName,
            "X-Expected-Bytes": String(expectedBytes),
            "X-File-Size": String(expectedBytes)
        ]
        do {
            let obj = try await requestJSONDictionary(
                method: "GET",
                url: Self.makeURL(host: host, port: port, path: "/api/upload/receipt"),
                token: token,
                extraHeaders: headers,
                timeout: 4.0
            )
            let received = (obj["received"] as? Bool) ?? false
            let savedName = (obj["savedName"] as? String) ?? (obj["fileName"] as? String)
            let bytes = (obj["bytes"] as? NSNumber)?.int64Value ?? (obj["size"] as? NSNumber)?.int64Value
            return UploadReceiptResult(received: received, savedName: savedName, bytes: bytes)
        } catch let err as PuarApiError where err.statusCode == 404 {
            return UploadReceiptResult(received: false)
        }
    }

    /// 从磁盘文件直接分块流式上传大文件/照片/视频到电脑（`POST /api/upload`）。
    public func uploadFileStream(
        host: String,
        port: UInt16,
        token: String,
        requestId: String,
        fileURL: URL,
        fileName: String,
        clientName: String,
        onProgress: (@Sendable (_ sentBytes: Int64, _ bytesPerSecond: Double) -> Void)? = nil
    ) async throws -> UploadFileResult {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let totalSizeNumber = attrs[.size] as? NSNumber else {
            throw PuarApiError("无法读取本地文件大小：\(fileName)")
        }
        let totalBytes = totalSizeNumber.int64Value
        var request = URLRequest(url: Self.makeURL(host: host, port: port, path: "/api/upload"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue(String(totalBytes), forHTTPHeaderField: "Content-Length")
        request.setValue(Self.percentEncodeHeaderValue(fileName), forHTTPHeaderField: "X-File-Name")
        request.setValue(requestId, forHTTPHeaderField: "X-Upload-Request-Id")
        request.setValue(requestId, forHTTPHeaderField: "X-Upload-ID")
        request.setValue(String(totalBytes), forHTTPHeaderField: "X-Expected-Bytes")
        request.setValue(String(totalBytes), forHTTPHeaderField: "X-File-Size")
        request.setValue(Self.percentEncodeHeaderValue(clientName), forHTTPHeaderField: "X-Device-Name")

        let delegate = StreamingUploadProgressDelegate(totalBytes: totalBytes, onProgress: onProgress)
        let taskConfig = (configuration.copy() as? URLSessionConfiguration) ?? .ephemeral
        let uploadSession = URLSession(configuration: taskConfig, delegate: delegate, delegateQueue: nil)
        defer { uploadSession.finishTasksAndInvalidate() }

        do {
            let (data, response) = try await uploadSession.upload(for: request, fromFile: fileURL)
            guard let httpResp = response as? HTTPURLResponse else {
                throw PuarApiError("电脑端返回了无效响应", connectionLost: true)
            }
            let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if httpResp.statusCode == 200, (obj["ok"] as? Bool) == true {
                let id = (obj["id"] as? String) ?? requestId
                let resolvedName = (obj["fileName"] as? String)
                    ?? (obj["savedName"] as? String)
                    ?? fileName
                let resolvedSize = (obj["size"] as? NSNumber)?.int64Value
                    ?? (obj["bytes"] as? NSNumber)?.int64Value
                    ?? totalBytes
                onProgress?(totalBytes, delegate.latestSpeed)
                return UploadFileResult(id: id, fileName: resolvedName, size: resolvedSize)
            }
            let errMsg = (obj["error"] as? String) ?? "上传失败（状态码 \(httpResp.statusCode)）"
            throw PuarApiError(errMsg, statusCode: httpResp.statusCode)
        } catch let err as PuarApiError {
            throw err
        } catch {
            if Self.isCancellationError(error) {
                throw CancellationError()
            }
            throw PuarApiError("文件发送中断：\(error.localizedDescription)", connectionLost: true)
        }
    }

    /// 拉取电脑发往手机的待收文件队列（`GET /api/outbox`）。
    public func fetchOutbox(host: String, port: UInt16, token: String) async throws -> [OutboxFileItem] {
        let data = try await requestRawData(
            method: "GET",
            url: Self.makeURL(host: host, port: port, path: "/api/outbox"),
            token: token,
            timeout: 4.5
        )
        struct OutboxEnvelope: Decodable {
            let ok: Bool
            let items: [OutboxFileItem]?
        }
        let decoded = try JSONDecoder().decode(OutboxEnvelope.self, from: data)
        return (decoded.items ?? []).filter { !$0.id.isEmpty && !$0.fileName.isEmpty && $0.size >= 0 }
    }

    /// 构造电脑待发图片缩略图 URL（`/api/outbox/thumb/<id>`）。
    public func makeOutboxThumbURL(host: String, port: UInt16, token: String, itemId: String) -> URL {
        let encodedId = Self.percentEncodeHeaderValue(itemId)
        let encodedToken = Self.percentEncodeHeaderValue(token)
        return URL(string: "http://\(host):\(port)/api/outbox/thumb/\(encodedId)?token=\(encodedToken)")!
    }

    /// 构造电脑待发媒体在线预览 URL（`/api/outbox/preview/<id>`）。
    public func makeOutboxPreviewURL(host: String, port: UInt16, token: String, itemId: String) -> URL {
        let encodedId = Self.percentEncodeHeaderValue(itemId)
        let encodedToken = Self.percentEncodeHeaderValue(token)
        return URL(string: "http://\(host):\(port)/api/outbox/preview/\(encodedId)?token=\(encodedToken)")!
    }

    /// 流式下载单个电脑待发文件到本地路径（`GET /api/outbox/download/<id>`）。
    public func downloadOutboxFileStream(
        host: String,
        port: UInt16,
        token: String,
        itemId: String,
        destinationURL: URL,
        onProgress: (@Sendable (_ receivedBytes: Int64, _ bytesPerSecond: Double) -> Void)? = nil
    ) async throws -> URL {
        let encodedId = Self.percentEncodeHeaderValue(itemId)
        let url = Self.makeURL(host: host, port: port, path: "/api/outbox/download/\(encodedId)")
        return try await streamDownloadToFile(url: url, token: token, destinationURL: destinationURL, onProgress: onProgress)
    }

    /// 流式下载多文件无压缩 ZIP 归档（`GET /api/outbox/archive?ids=<id1,id2>`）。
    public func downloadOutboxArchiveStream(
        host: String,
        port: UInt16,
        token: String,
        itemIds: [String],
        destinationURL: URL,
        onProgress: (@Sendable (_ receivedBytes: Int64, _ bytesPerSecond: Double) -> Void)? = nil
    ) async throws -> URL {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = Int(port)
        components.path = "/api/outbox/archive"
        if !itemIds.isEmpty {
            components.queryItems = [URLQueryItem(name: "ids", value: itemIds.joined(separator: ","))]
        }
        guard let url = components.url else {
            throw PuarApiError("无效的归档下载地址")
        }
        return try await streamDownloadToFile(url: url, token: token, destinationURL: destinationURL, onProgress: onProgress)
    }

    /// 下载完成后向电脑端确认签收（`POST /api/outbox/ack`）。
    public func ackOutboxItem(host: String, port: UInt16, token: String, itemId: String) async throws {
        let body = try JSONEncoder().encode(["id": itemId])
        _ = try await requestJSONDictionary(
            method: "POST",
            url: Self.makeURL(host: host, port: port, path: "/api/outbox/ack"),
            token: token,
            body: body,
            timeout: 4.0
        )
    }

    /// 待办与 Markdown 笔记双向增量同步（`POST /api/sync/notes`）。
    public func syncNotes(
        host: String,
        port: UInt16,
        token: String,
        requestPayload: NotesSyncRequest
    ) async throws -> NotesSyncResponse {
        let body = try JSONEncoder().encode(requestPayload)
        let data = try await requestRawData(
            method: "POST",
            url: Self.makeURL(host: host, port: port, path: "/api/sync/notes"),
            token: token,
            body: body,
            timeout: 15.0
        )
        return try JSONDecoder().decode(NotesSyncResponse.self, from: data)
    }

    /// 流式上传电脑端缺失的笔记图床媒体文件（`PUT /api/sync/media/<filename>`）。
    public func uploadNotesMediaStream(
        host: String,
        port: UInt16,
        token: String,
        fileName: String,
        sha256: String,
        mediaFileURL: URL
    ) async throws {
        guard PuarFormatters.isSafeMediaFileName(fileName) else {
            throw PuarApiError("不安全的图床媒体文件名：\(fileName)")
        }
        let url = Self.makeURL(host: host, port: port, path: "/api/sync/media/\(Self.percentEncodeHeaderValue(fileName))")
        try await streamPutMediaFile(url: url, token: token, fileURL: mediaFileURL, sha256Header: sha256)
    }

    /// 从电脑端流式下载手机缺失的笔记图床媒体文件（`GET /api/sync/media/<filename>`）。
    public func downloadNotesMediaStream(
        host: String,
        port: UInt16,
        token: String,
        fileName: String,
        destinationURL: URL
    ) async throws -> URL {
        guard PuarFormatters.isSafeMediaFileName(fileName) else {
            throw PuarApiError("不安全的图床媒体文件名：\(fileName)")
        }
        let url = Self.makeURL(host: host, port: port, path: "/api/sync/media/\(Self.percentEncodeHeaderValue(fileName))")
        return try await streamDownloadToFile(url: url, token: token, destinationURL: destinationURL, onProgress: nil)
    }

    /// 拉取电脑端主控剪贴板配置、双端剪贴板历史与常用片段（`GET /api/sync/clipboard/state?since=<ms>`）。
    public func fetchClipboardState(
        host: String,
        port: UInt16,
        token: String,
        sinceMillis: Int64 = 0
    ) async throws -> ClipboardStateResponse {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = Int(port)
        components.path = "/api/sync/clipboard/state"
        components.queryItems = [URLQueryItem(name: "since", value: String(sinceMillis))]
        guard let url = components.url else {
            throw PuarApiError("无效的剪贴板状态地址")
        }
        let data = try await requestRawData(method: "GET", url: url, token: token, timeout: 8.0)
        return try JSONDecoder().decode(ClipboardStateResponse.self, from: data)
    }

    /// 推送新剪贴板条目到电脑（`POST /api/sync/clipboard/push`）。
    public func pushClipboardEntry(
        host: String,
        port: UInt16,
        token: String,
        entry: SyncClipEntry
    ) async throws {
        let body = try JSONEncoder().encode(entry)
        _ = try await requestJSONDictionary(
            method: "POST",
            url: Self.makeURL(host: host, port: port, path: "/api/sync/clipboard/push"),
            token: token,
            body: body,
            timeout: 8.0
        )
    }

    /// 流式上传手机剪贴板中的图片或视频原文件（`PUT /api/sync/clipboard/media/<mediaId>`）。
    public func uploadClipboardMediaStream(
        host: String,
        port: UInt16,
        token: String,
        mediaId: String,
        fileURL: URL
    ) async throws {
        guard PuarFormatters.isSafeMediaFileName(mediaId) else {
            throw PuarApiError("不安全的剪贴板媒体标识：\(mediaId)")
        }
        let sha = mediaId.components(separatedBy: ".").first ?? ""
        let url = Self.makeURL(host: host, port: port, path: "/api/sync/clipboard/media/\(Self.percentEncodeHeaderValue(mediaId))")
        try await streamPutMediaFile(url: url, token: token, fileURL: fileURL, sha256Header: sha)
    }

    /// 流式下载电脑剪贴板中的图片或视频原文件（`GET /api/sync/clipboard/media/<mediaId>`）。
    public func downloadClipboardMediaStream(
        host: String,
        port: UInt16,
        token: String,
        mediaId: String,
        destinationURL: URL
    ) async throws -> URL {
        guard PuarFormatters.isSafeMediaFileName(mediaId) else {
            throw PuarApiError("不安全的剪贴板媒体标识：\(mediaId)")
        }
        let url = Self.makeURL(host: host, port: port, path: "/api/sync/clipboard/media/\(Self.percentEncodeHeaderValue(mediaId))")
        return try await streamDownloadToFile(url: url, token: token, destinationURL: destinationURL, onProgress: nil)
    }

    // ─── 底层流式文件传输与 JSON 请求辅助

    private func streamPutMediaFile(
        url: URL,
        token: String,
        fileURL: URL,
        sha256Header: String
    ) async throws {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let totalBytes = (attrs[.size] as? NSNumber)?.int64Value else {
            throw PuarApiError("待上传媒体文件不存在")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue(String(totalBytes), forHTTPHeaderField: "Content-Length")
        if !sha256Header.isEmpty {
            request.setValue(sha256Header, forHTTPHeaderField: "X-Content-SHA256")
        }
        do {
            let (data, response) = try await session.upload(for: request, fromFile: fileURL)
            guard let httpResp = response as? HTTPURLResponse else {
                throw PuarApiError("媒体上传未收到有效响应", connectionLost: true)
            }
            guard (200...299).contains(httpResp.statusCode) else {
                let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
                let msg = (obj["error"] as? String) ?? "媒体上传失败（状态码 \(httpResp.statusCode)）"
                throw PuarApiError(msg, statusCode: httpResp.statusCode)
            }
        } catch let err as PuarApiError {
            throw err
        } catch {
            if Self.isCancellationError(error) {
                throw CancellationError()
            }
            throw PuarApiError("媒体流上传失败：\(error.localizedDescription)", connectionLost: true)
        }
    }

    private func streamDownloadToFile(
        url: URL,
        token: String,
        destinationURL: URL,
        onProgress: (@Sendable (_ receivedBytes: Int64, _ bytesPerSecond: Double) -> Void)?
    ) async throws -> URL {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let delegate = StreamingDownloadRunner(destinationURL: destinationURL, onProgress: onProgress)
        let taskConfig = (configuration.copy() as? URLSessionConfiguration) ?? .ephemeral
        let dlSession = URLSession(configuration: taskConfig, delegate: delegate, delegateQueue: nil)
        defer { dlSession.finishTasksAndInvalidate() }

        return try await delegate.runDownload(with: dlSession, request: request)
    }

    private func requestJSONDictionary(
        method: String,
        url: URL,
        token: String? = nil,
        body: Data? = nil,
        extraHeaders: [String: String] = [:],
        timeout: TimeInterval = 5.0
    ) async throws -> [String: Any] {
        let data = try await requestRawData(
            method: method,
            url: url,
            token: token,
            body: body,
            extraHeaders: extraHeaders,
            timeout: timeout
        )
        guard let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PuarApiError("电脑端返回的数据格式无效")
        }
        return dict
    }

    private func requestRawData(
        method: String,
        url: URL,
        token: String? = nil,
        body: Data? = nil,
        extraHeaders: [String: String] = [:],
        timeout: TimeInterval = 5.0
    ) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        for (k, v) in extraHeaders {
            request.setValue(v, forHTTPHeaderField: k)
        }
        if let body {
            request.httpBody = body
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if Self.isCancellationError(error) {
                throw CancellationError()
            }
            throw PuarApiError("无法连接电脑：\(error.localizedDescription)", connectionLost: true)
        }

        guard let httpResp = response as? HTTPURLResponse else {
            throw PuarApiError("电脑端未返回有效 HTTP 响应", connectionLost: true)
        }
        let maybeDict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if (200...299).contains(httpResp.statusCode) {
            if let ok = maybeDict?["ok"] as? Bool, !ok {
                let err = (maybeDict?["error"] as? String) ?? "请求被电脑端拒绝"
                throw PuarApiError(err, statusCode: httpResp.statusCode)
            }
            return data
        }
        let err = (maybeDict?["error"] as? String) ?? "请求失败（状态码 \(httpResp.statusCode)）"
        throw PuarApiError(err, statusCode: httpResp.statusCode)
    }

    public static func makeURL(host: String, port: UInt16, path: String) -> URL {
        let cleanPath = path.hasPrefix("/") ? path : "/\(path)"
        return URL(string: "http://\(host.trimmingCharacters(in: .whitespaces)):\(port)\(cleanPath)")!
    }

    public static func percentEncodeHeaderValue(_ raw: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }

    fileprivate static func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }
}

/// 流式上传进度回调代理。
private final class StreamingUploadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let totalBytes: Int64
    private let onProgress: (@Sendable (Int64, Double) -> Void)?
    private let startedAt = Date()
    private var lastReportAt: Date = .distantPast
    private let lock = NSLock()
    private var _latestSpeed: Double = 0

    var latestSpeed: Double {
        lock.lock()
        defer { lock.unlock() }
        return _latestSpeed
    }

    init(totalBytes: Int64, onProgress: (@Sendable (Int64, Double) -> Void)?) {
        self.totalBytes = totalBytes
        self.onProgress = onProgress
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        let now = Date()
        lock.lock()
        let shouldReport = now.timeIntervalSince(lastReportAt) >= 0.10 || totalBytesSent >= totalBytes
        if shouldReport {
            lastReportAt = now
            let elapsed = max(0.05, now.timeIntervalSince(startedAt))
            _latestSpeed = Double(totalBytesSent) / elapsed
        }
        let speed = _latestSpeed
        lock.unlock()
        if shouldReport {
            onProgress?(totalBytesSent, speed)
        }
    }
}

/// 流式下载直接落盘代理（在 `didFinishDownloadingTo` 同步瞬移系统临时文件到目标路径）。
private final class StreamingDownloadRunner: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destinationURL: URL
    private let onProgress: (@Sendable (Int64, Double) -> Void)?
    private let startedAt = Date()
    private var lastReportAt: Date = .distantPast
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var moveError: Error?
    private var resolved = false

    init(destinationURL: URL, onProgress: (@Sendable (Int64, Double) -> Void)?) {
        self.destinationURL = destinationURL
        self.onProgress = onProgress
    }

    func runDownload(with session: URLSession, request: URLRequest) async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            lock.lock()
            self.continuation = cont
            lock.unlock()
            let task = session.downloadTask(with: request)
            task.resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let now = Date()
        lock.lock()
        let shouldReport = now.timeIntervalSince(lastReportAt) >= 0.10
        if shouldReport { lastReportAt = now }
        lock.unlock()
        if shouldReport {
            let elapsed = max(0.05, now.timeIntervalSince(startedAt))
            onProgress?(totalBytesWritten, Double(totalBytesWritten) / elapsed)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            let data = (try? Data(contentsOf: location)) ?? Data()
            let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            let errMsg = (obj["error"] as? String) ?? "下载失败（状态码 \(http.statusCode)）"
            lock.lock()
            moveError = PuarApiError(errMsg, statusCode: http.statusCode)
            lock.unlock()
            return
        }
        do {
            let folder = destinationURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.moveItem(at: location, to: destinationURL)
            if let size = (try? FileManager.default.attributesOfItem(atPath: destinationURL.path)[.size] as? NSNumber)?.int64Value {
                let elapsed = max(0.05, Date().timeIntervalSince(startedAt))
                onProgress?(size, Double(size) / elapsed)
            }
        } catch {
            lock.lock()
            moveError = PuarApiError("写入本地文件失败：\(error.localizedDescription)")
            lock.unlock()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        guard !resolved, let cont = continuation else {
            lock.unlock()
            return
        }
        resolved = true
        continuation = nil
        let capturedMoveError = moveError
        lock.unlock()

        if let capturedMoveError {
            cont.resume(throwing: capturedMoveError)
        } else if let error {
            if PuarApiClient.isCancellationError(error) {
                cont.resume(throwing: CancellationError())
            } else {
                cont.resume(throwing: PuarApiError("流式下载中断：\(error.localizedDescription)", connectionLost: true))
            }
        } else {
            cont.resume(returning: destinationURL)
        }
    }
}
