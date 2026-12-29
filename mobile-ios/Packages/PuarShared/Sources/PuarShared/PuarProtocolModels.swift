import Foundation

/// Puar 跨端互联与同步协议全局常量（严格遵循 v2 规范）。
public enum PuarProtocol {
    public static let version: Int = 1
    public static let syncVersion: Int = 2
    public static let defaultHTTPPort: UInt16 = 52310
    public static let discoveryUDPPort: UInt16 = 52311
    public static let announceType: String = "puar_drop_announce"
    public static let probeType: String = "puar_drop_probe"
    public static let qrScheme: String = "puardrop"
    public static let bonjourServiceType: String = "_http._tcp"
    public static let appGroupIdentifier: String = "group.com.tiwei.puar.shared"

    /// 构造 UDP 52311 主动嗅探请求数据报。
    public static func makeProbePacketData() -> Data {
        Data(#"{"type":"\#(probeType)","v":\#(version)}"#.utf8)
    }
}

/// 手动输入的电脑局域网地址解析器（兼容纯 IP、IP:端口、http://IP:端口）。
public struct ComputerAddress: Sendable, Equatable {
    public let host: String
    public let port: UInt16

    public init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }

    public static func tryParse(_ raw: String) -> ComputerAddress? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(where: \.isWhitespace),
              !trimmed.contains("\\") else {
            return nil
        }
        let normalized = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        guard let components = URLComponents(string: normalized),
              components.scheme?.lowercased() == "http",
              components.user == nil,
              components.password == nil,
              let host = components.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty,
              !host.contains("%") else {
            return nil
        }
        let authority = normalized.components(separatedBy: "://").last?
            .components(separatedBy: CharacterSet(charactersIn: "/?#")).first ?? ""
        if authority.hasSuffix(":") { return nil }
        let rawPort = components.port ?? Int(PuarProtocol.defaultHTTPPort)
        guard (1...65535).contains(rawPort) else { return nil }
        return ComputerAddress(host: host, port: UInt16(rawPort))
    }
}

/// 局域网双通道（UDP 52311 + Bonjour `_http._tcp`）发现的在线 Mac 电脑设备。
public struct DiscoveredComputer: Sendable, Equatable, Identifiable {
    public var id: String { deviceId }
    public let deviceId: String
    public let deviceName: String
    public let host: String
    public let hosts: [String]
    public let port: UInt16
    public let requiresPasscode: Bool
    public let syncVersion: Int
    public let capabilities: [String]
    public let lastSeenAt: Date

    public init(
        deviceId: String,
        deviceName: String,
        host: String,
        hosts: [String],
        port: UInt16,
        requiresPasscode: Bool,
        syncVersion: Int = 2,
        capabilities: [String] = [],
        lastSeenAt: Date = Date()
    ) {
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.host = host
        self.hosts = hosts
        self.port = port
        self.requiresPasscode = requiresPasscode
        self.syncVersion = syncVersion
        self.capabilities = capabilities
        self.lastSeenAt = lastSeenAt
    }

    /// 从 UDP 52311 广播或单播回复 JSON 数据包解析设备信息。
    public static func fromUDPPacket(data: Data, senderIP: String, now: Date = Date()) -> DiscoveredComputer? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String,
              type == PuarProtocol.announceType else {
            return nil
        }
        let deviceId = (json["deviceId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawPort: Int = (json["port"] as? NSNumber)?.intValue ?? 0
        guard !deviceId.isEmpty, (1...65535).contains(rawPort) else { return nil }

        var candidates: [String] = []
        func appendHost(_ raw: String?) {
            guard let clean = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !clean.isEmpty,
                  clean != "0.0.0.0",
                  !candidates.contains(clean) else { return }
            candidates.append(clean)
        }

        appendHost(senderIP)
        appendHost(json["host"] as? String)
        if let list = json["hosts"] as? [Any] {
            for item in list {
                appendHost(String(describing: item))
            }
        }
        guard let primary = candidates.first else { return nil }

        let rawName = (json["deviceName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let requiresPasscode = (json["requiresPasscode"] as? Bool) ?? true
        let syncVersion = (json["syncVersion"] as? NSNumber)?.intValue ?? 1
        let capabilities = (json["capabilities"] as? [String]) ?? []

        return DiscoveredComputer(
            deviceId: deviceId,
            deviceName: rawName.isEmpty ? "Mac 电脑" : rawName,
            host: primary,
            hosts: candidates,
            port: UInt16(rawPort),
            requiresPasscode: requiresPasscode,
            syncVersion: syncVersion,
            capabilities: capabilities,
            lastSeenAt: now
        )
    }

    /// 从 Bonjour `_http._tcp` 服务 TXT 记录字典解析在线设备信息。
    public static func fromBonjourTXT(
        txtDictionary: [String: String],
        resolvedHost: String?,
        resolvedPort: UInt16?,
        serviceName: String?,
        now: Date = Date()
    ) -> DiscoveredComputer? {
        if let type = txtDictionary["type"], type != PuarProtocol.announceType {
            return nil
        }
        let deviceId = txtDictionary["id"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let parsedPort = txtDictionary["port"].flatMap { UInt16($0.trimmingCharacters(in: .whitespaces)) } ?? resolvedPort ?? 0
        guard !deviceId.isEmpty, parsedPort > 0 else { return nil }

        var candidates: [String] = []
        func appendHost(_ raw: String?) {
            guard let clean = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !clean.isEmpty,
                  clean != "0.0.0.0",
                  !clean.contains(":"),
                  !candidates.contains(clean) else { return }
            candidates.append(clean)
        }

        appendHost(resolvedHost)
        if let hostsText = txtDictionary["hosts"] {
            for part in hostsText.split(separator: ",") {
                appendHost(String(part))
            }
        }
        guard let primary = candidates.first else { return nil }

        let fallbackTitle = serviceName?.replacingOccurrences(of: "Puar 快传 · ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let txtName = txtDictionary["name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let deviceName = (txtName?.isEmpty == false ? txtName! : nil)
            ?? (fallbackTitle?.isEmpty == false ? fallbackTitle! : nil)
            ?? "Mac 电脑"

        let lockedValue = txtDictionary["locked"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let requiresPasscode = lockedValue == nil || lockedValue == "1" || lockedValue?.lowercased() == "true"
        let syncVersion = txtDictionary["sync"].flatMap { Int($0) } ?? 2

        return DiscoveredComputer(
            deviceId: deviceId,
            deviceName: deviceName,
            host: primary,
            hosts: candidates,
            port: parsedPort,
            requiresPasscode: requiresPasscode,
            syncVersion: syncVersion,
            lastSeenAt: now
        )
    }
}

/// 一码通扫二维码配对载荷（同时兼容 `puardrop://pair?...` 与 `http(s)://host:port/?...`）。
public struct QrPairPayload: Sendable, Equatable {
    public let deviceId: String
    public let deviceName: String
    public let hosts: [String]
    public let port: UInt16
    public let qrCode: String

    public init(deviceId: String, deviceName: String, hosts: [String], port: UInt16, qrCode: String) {
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.hosts = hosts
        self.port = port
        self.qrCode = qrCode
    }

    public static func tryParse(_ raw: String) -> QrPairPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed) else { return nil }
        let scheme = components.scheme?.lowercased() ?? ""
        let uriHost = components.host?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isLegacy = scheme == PuarProtocol.qrScheme && uriHost.lowercased() == "pair"
        let isWeb = (scheme == "http" || scheme == "https") && !uriHost.isEmpty
        guard isLegacy || isWeb else { return nil }

        var queryMap: [String: String] = [:]
        for item in components.queryItems ?? [] {
            queryMap[item.name] = item.value ?? ""
        }
        let id = queryMap["id"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawName = queryMap["name"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let code = queryMap["code"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let parsedPort = queryMap["port"].flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            ?? (isWeb ? (components.port ?? 0) : 0)

        var hosts: [String] = []
        if isWeb, !uriHost.isEmpty {
            hosts.append(uriHost)
        }
        if let hostsRaw = queryMap["hosts"] {
            for segment in hostsRaw.split(separator: ",") {
                let ip = segment.trimmingCharacters(in: .whitespacesAndNewlines)
                if !ip.isEmpty && !hosts.contains(ip) {
                    hosts.append(ip)
                }
            }
        }

        guard !id.isEmpty, !code.isEmpty, !hosts.isEmpty, (1...65535).contains(parsedPort) else {
            return nil
        }
        return QrPairPayload(
            deviceId: id,
            deviceName: rawName.isEmpty ? "Mac 电脑" : rawName,
            hosts: hosts,
            port: UInt16(parsedPort),
            qrCode: code
        )
    }
}

/// 首次授权后在 iOS Keychain 与 App Group 中持久化保存的受信任电脑绑定记录。
public struct PairedComputer: Codable, Sendable, Equatable {
    public let deviceId: String
    public var deviceName: String
    public let token: String
    public var lastHosts: [String]
    public var port: UInt16
    public var saveDirName: String
    public var syncVersion: Int
    public var lastConnectedAtMillis: Int64

    public init(
        deviceId: String,
        deviceName: String,
        token: String,
        lastHosts: [String],
        port: UInt16,
        saveDirName: String = "Downloads",
        syncVersion: Int = 2,
        lastConnectedAtMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.token = token
        self.lastHosts = lastHosts
        self.port = port
        self.saveDirName = saveDirName
        self.syncVersion = syncVersion
        self.lastConnectedAtMillis = lastConnectedAtMillis
    }

    public var primaryHost: String {
        lastHosts.first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? ""
    }

    public func withActiveEndpoint(
        activeHost: String,
        activePort: UInt16? = nil,
        extraHosts: [String] = [],
        updatedName: String? = nil,
        updatedSaveDir: String? = nil,
        nowMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> PairedComputer {
        var merged: [String] = []
        func add(_ h: String) {
            let clean = h.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty && !merged.contains(clean) {
                merged.append(clean)
            }
        }
        add(activeHost)
        extraHosts.forEach(add)
        lastHosts.forEach(add)

        return PairedComputer(
            deviceId: deviceId,
            deviceName: (updatedName?.isEmpty == false) ? updatedName! : deviceName,
            token: token,
            lastHosts: Array(merged.prefix(8)),
            port: activePort ?? port,
            saveDirName: (updatedSaveDir?.isEmpty == false) ? updatedSaveDir! : saveDirName,
            syncVersion: syncVersion,
            lastConnectedAtMillis: nowMillis
        )
    }
}

/// `/api/info` 公开设备信息。
public struct ComputerPublicInfo: Sendable, Equatable {
    public let deviceId: String
    public let deviceName: String
    public let requiresPasscode: Bool

    public init(deviceId: String, deviceName: String, requiresPasscode: Bool) {
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.requiresPasscode = requiresPasscode
    }
}

/// `/api/ping` 鉴权握手响应。
public struct PingResult: Sendable, Equatable {
    public let deviceId: String
    public let deviceName: String
    public let clientName: String
    public let saveDirName: String
    public let canRename: Bool

    public init(deviceId: String, deviceName: String, clientName: String, saveDirName: String, canRename: Bool) {
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.clientName = clientName
        self.saveDirName = saveDirName
        self.canRename = canRename
    }
}

/// `POST /api/pair` 配对请求体。
public struct PairRequestPayload: Codable, Sendable, Equatable {
    public let mode: String
    public let qrCode: String?
    public let passcode: String?
    public let clientId: String
    public let clientName: String

    public init(mode: String, qrCode: String? = nil, passcode: String? = nil, clientId: String, clientName: String) {
        self.mode = mode
        self.qrCode = qrCode
        self.passcode = passcode
        self.clientId = clientId
        self.clientName = clientName
    }
}

/// 电脑发往手机的待收文件条目（`GET /api/outbox`）。
public struct OutboxFileItem: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let fileName: String
    public let size: Int64
    public let status: String
    public let sentBytes: Int64
    public let createdAt: Int64
    public let mimeType: String

    public init(
        id: String,
        fileName: String,
        size: Int64,
        status: String = "waiting",
        sentBytes: Int64 = 0,
        createdAt: Int64 = 0,
        mimeType: String = "application/octet-stream"
    ) {
        self.id = id
        self.fileName = fileName
        self.size = size
        self.status = status
        self.sentBytes = sentBytes
        self.createdAt = createdAt
        self.mimeType = mimeType
    }

    public var isImage: Bool {
        if mimeType.lowercased().hasPrefix("image/") { return true }
        let ext = (fileName as NSString).pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "webp", "gif", "heic", "bmp"].contains(ext)
    }

    public var isMediaPreviewable: Bool {
        if isImage || mimeType.lowercased().hasPrefix("video/") || mimeType.lowercased().hasPrefix("audio/") {
            return true
        }
        let ext = (fileName as NSString).pathExtension.lowercased()
        return ["mp4", "mov", "m4v", "mp3", "m4a", "wav", "aac"].contains(ext)
    }
}

/// 上传预检防重回执（`GET /api/upload/receipt`）。
public struct UploadReceiptResult: Sendable, Equatable {
    public let received: Bool
    public let savedName: String?
    public let bytes: Int64?

    public init(received: Bool, savedName: String? = nil, bytes: Int64? = nil) {
        self.received = received
        self.savedName = savedName
        self.bytes = bytes
    }
}

/// 流式上传完成结果。
public struct UploadFileResult: Sendable, Equatable {
    public let id: String
    public let fileName: String
    public let size: Int64

    public init(id: String, fileName: String, size: Int64) {
        self.id = id
        self.fileName = fileName
        self.size = size
    }
}

/// 双向传输任务状态。
public enum TransferDirection: String, Codable, Sendable {
    case upload
    case download
}

public enum TransferJobStatus: String, Codable, Sendable {
    case queued
    case running
    case completed
    case failed
}

public struct TransferJobItem: Sendable, Equatable, Identifiable {
    public let id: String
    public var remoteId: String?
    public let direction: TransferDirection
    public var fileName: String
    public var localFileURL: URL?
    public var totalBytes: Int64
    public var transferredBytes: Int64
    public var bytesPerSecond: Double
    public var status: TransferJobStatus
    public var errorMessage: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        remoteId: String? = nil,
        direction: TransferDirection,
        fileName: String,
        localFileURL: URL? = nil,
        totalBytes: Int64,
        transferredBytes: Int64 = 0,
        bytesPerSecond: Double = 0,
        status: TransferJobStatus = .queued,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.remoteId = remoteId
        self.direction = direction
        self.fileName = fileName
        self.localFileURL = localFileURL
        self.totalBytes = totalBytes
        self.transferredBytes = transferredBytes
        self.bytesPerSecond = bytesPerSecond
        self.status = status
        self.errorMessage = errorMessage
    }

    public var progress: Double {
        if status == .completed { return 1.0 }
        guard totalBytes > 0 else { return 0.0 }
        return min(1.0, max(0.0, Double(transferredBytes) / Double(totalBytes)))
    }
}

/// 待办 1-3 档优先级枚举（对齐桌面端 `TodoPriority`）。
public enum TodoPriority: Int, Codable, CaseIterable, Sendable, Identifiable {
    case none = 0
    case high = 1
    case medium = 2
    case low = 3

    public var id: Int { rawValue }

    public var sortRank: Int {
        switch self {
        case .high: 1
        case .medium: 2
        case .low: 3
        case .none: 4
        }
    }

    public var title: String {
        switch self {
        case .high: "1档 · 高优先级"
        case .medium: "2档 · 中优先级"
        case .low: "3档 · 低优先级"
        case .none: "无优先级"
        }
    }

    public var shortLabel: String {
        switch self {
        case .high: "1档"
        case .medium: "2档"
        case .low: "3档"
        case .none: "无"
        }
    }
}

/// 笔记本地图床引用的媒体元数据。
public struct SyncMediaRef: Codable, Sendable, Equatable, Hashable {
    public let path: String
    public let sha256: String
    public let size: Int64
    public let mimeType: String

    public init(path: String, sha256: String, size: Int64, mimeType: String) {
        self.path = path
        self.sha256 = sha256
        self.size = size
        self.mimeType = mimeType
    }

    public var fileName: String {
        let stripped = path.hasPrefix("media/") ? String(path.dropFirst("media/".count)) : path
        return (stripped as NSString).lastPathComponent
    }
}

/// 待办与 Markdown 笔记统一跨端同步数据模型 `SyncDeskRecord`。
public struct SyncDeskRecord: Codable, Sendable, Equatable, Identifiable, Hashable {
    public static let kindTodo = "todo"
    public static let kindNote = "note"

    public var id: String
    public var kind: String
    public var title: String
    public var body: String
    public var created: Int64
    public var updated: Int64
    public var deletedAt: Int64?
    public var completed: Int64?
    public var pinned: Bool
    public var scheduled: Int64?
    public var tags: [String]
    public var noteIDs: [String]
    public var priority: Int
    public var sortOrder: Double?
    public var mediaRefs: [SyncMediaRef]

    public init(
        id: String = UUID().uuidString.lowercased(),
        kind: String,
        title: String,
        body: String = "",
        created: Int64,
        updated: Int64,
        deletedAt: Int64? = nil,
        completed: Int64? = nil,
        pinned: Bool = false,
        scheduled: Int64? = nil,
        tags: [String] = [],
        noteIDs: [String] = [],
        priority: Int = 0,
        sortOrder: Double? = nil,
        mediaRefs: [SyncMediaRef] = []
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.created = created
        self.updated = updated
        self.deletedAt = deletedAt
        self.completed = completed
        self.pinned = pinned
        self.scheduled = scheduled
        self.tags = tags
        self.noteIDs = noteIDs
        self.priority = priority
        self.sortOrder = sortOrder
        self.mediaRefs = mediaRefs
    }

    /// 有效变更时间戳 `max(updated, deletedAt ?? 0)`。
    public var effectiveTimestamp: Int64 {
        max(updated, deletedAt ?? 0)
    }

    /// 待办排序比较规则：未完成优先 -> 1-3档优先级 -> 手动排序权重 -> 计划时间 -> 更新时间。
    public static func compareTodos(_ a: SyncDeskRecord, _ b: SyncDeskRecord) -> Bool {
        let aDone = a.completed != nil
        let bDone = b.completed != nil
        if aDone != bDone { return !aDone }

        let rankA = (TodoPriority(rawValue: a.priority) ?? .none).sortRank
        let rankB = (TodoPriority(rawValue: b.priority) ?? .none).sortRank
        if rankA != rankB { return rankA < rankB }

        switch (a.sortOrder, b.sortOrder) {
        case let (lhs?, rhs?) where lhs != rhs:
            return lhs < rhs
        case (nil, _?):
            return true
        case (_?, nil):
            return false
        default:
            break
        }

        switch (a.scheduled, b.scheduled) {
        case let (lhs?, rhs?) where lhs != rhs:
            return lhs < rhs
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        default:
            break
        }

        if a.updated != b.updated { return a.updated > b.updated }
        return a.id > b.id
    }
}

/// `POST /api/sync/notes` 请求体。
public struct NotesSyncRequest: Codable, Sendable, Equatable {
    public let since: Int64
    public let clientTime: Int64
    public let changes: [SyncDeskRecord]

    public init(since: Int64, clientTime: Int64, changes: [SyncDeskRecord]) {
        self.since = since
        self.clientTime = clientTime
        self.changes = changes
    }
}

/// `POST /api/sync/notes` 响应体。
public struct NotesSyncResponse: Codable, Sendable, Equatable {
    public let ok: Bool
    public let serverTime: Int64
    public let changes: [SyncDeskRecord]
    public let missingOnServerMedia: [String]
    public let availableOnServerMedia: [String]

    public init(
        ok: Bool = true,
        serverTime: Int64 = 0,
        changes: [SyncDeskRecord] = [],
        missingOnServerMedia: [String] = [],
        availableOnServerMedia: [String] = []
    ) {
        self.ok = ok
        self.serverTime = serverTime
        self.changes = changes
        self.missingOnServerMedia = missingOnServerMedia
        self.availableOnServerMedia = availableOnServerMedia
    }
}

/// 电脑端主控的跨端剪贴板与常用片段同步策略 `ClipboardSyncConfig`。
public struct ClipboardSyncConfig: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var maxHistoryCount: Int
    public var syncText: Bool
    public var syncImage: Bool
    public var syncVideo: Bool
    public var syncSnippets: Bool

    public init(
        enabled: Bool = true,
        maxHistoryCount: Int = 50,
        syncText: Bool = true,
        syncImage: Bool = true,
        syncVideo: Bool = false,
        syncSnippets: Bool = true
    ) {
        self.enabled = enabled
        self.maxHistoryCount = maxHistoryCount
        self.syncText = syncText
        self.syncImage = syncImage
        self.syncVideo = syncVideo
        self.syncSnippets = syncSnippets
    }

    public var normalizedMaxCount: Int {
        min(500, max(1, maxHistoryCount))
    }

    public func allowsKind(_ kind: String) -> Bool {
        guard enabled else { return false }
        switch kind.lowercased() {
        case SyncClipEntry.kindText: return syncText
        case SyncClipEntry.kindImage: return syncImage
        case SyncClipEntry.kindVideo: return syncVideo
        default: return false
        }
    }
}

/// 跨端剪贴板单条记录模型 `SyncClipEntry`。
public struct SyncClipEntry: Codable, Sendable, Equatable, Identifiable {
    public static let originPhone = "phone"
    public static let originMac = "mac"
    public static let kindText = "text"
    public static let kindImage = "image"
    public static let kindVideo = "video"

    public let id: String
    public var origin: String
    public let deviceName: String
    public let kind: String
    public let text: String?
    public let mediaId: String?
    public let mediaFileName: String?
    public let mediaSize: Int64?
    public let mimeType: String
    public let thumbnailBase64: String?
    public let createdAt: Int64

    public init(
        id: String = UUID().uuidString.lowercased(),
        origin: String,
        deviceName: String,
        kind: String,
        text: String? = nil,
        mediaId: String? = nil,
        mediaFileName: String? = nil,
        mediaSize: Int64? = nil,
        mimeType: String = "text/plain",
        thumbnailBase64: String? = nil,
        createdAt: Int64
    ) {
        self.id = id
        self.origin = origin
        self.deviceName = deviceName
        self.kind = kind
        self.text = text
        self.mediaId = mediaId
        self.mediaFileName = mediaFileName
        self.mediaSize = mediaSize
        self.mimeType = mimeType
        self.thumbnailBase64 = thumbnailBase64
        self.createdAt = createdAt
    }
}

/// 电脑端同步到手机的常用片段分组。
public struct SyncSnippetGroup: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let position: Int

    public init(id: String, name: String, position: Int = 0) {
        self.id = id
        self.name = name
        self.position = position
    }
}

/// 电脑端同步到手机的常用片段条目。
public struct SyncSnippet: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let groupId: String
    public let groupName: String
    public let name: String
    public let text: String

    public init(id: String, groupId: String, groupName: String, name: String, text: String) {
        self.id = id
        self.groupId = groupId
        self.groupName = groupName
        self.name = name
        self.text = text
    }
}

/// `GET /api/sync/clipboard/state` 响应体。
public struct ClipboardStateResponse: Codable, Sendable, Equatable {
    public let ok: Bool
    public let serverTime: Int64
    public let config: ClipboardSyncConfig
    public let macItems: [SyncClipEntry]
    public let phoneItems: [SyncClipEntry]
    public let snippetGroups: [SyncSnippetGroup]
    public let snippets: [SyncSnippet]

    public init(
        ok: Bool = true,
        serverTime: Int64 = 0,
        config: ClipboardSyncConfig = ClipboardSyncConfig(),
        macItems: [SyncClipEntry] = [],
        phoneItems: [SyncClipEntry] = [],
        snippetGroups: [SyncSnippetGroup] = [],
        snippets: [SyncSnippet] = []
    ) {
        self.ok = ok
        self.serverTime = serverTime
        self.config = config
        self.macItems = macItems
        self.phoneItems = phoneItems
        self.snippetGroups = snippetGroups
        self.snippets = snippets
    }
}

/// 跨端字节容量、速率与文件名安全净化工具。
public enum PuarFormatters {
    public static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    public static func formatSpeed(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond > 1 else { return "准备中…" }
        return ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .file) + "/s"
    }

    /// 净化远端传入的文件名，防止路径穿越和非法字符。
    public static func sanitizeFileName(_ rawName: String, fallbackPrefix: String = "file") -> String {
        let decoded = rawName.removingPercentEncoding ?? rawName
        let base = (decoded as NSString).lastPathComponent
        let scalars = base.unicodeScalars.map { scalar -> Character in
            if CharacterSet.controlCharacters.contains(scalar) || scalar == "/" || scalar == "\\" || scalar == ":" || scalar == "\0" {
                return "_"
            }
            return Character(scalar)
        }
        var cleaned = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix(".") {
            cleaned.removeFirst()
        }
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
            return "\(fallbackPrefix)-\(Int64(Date().timeIntervalSince1970))"
        }
        return cleaned.count <= 180 ? cleaned : String(cleaned.prefix(180))
    }

    /// 校验图床或剪贴板媒体文件名是否安全（仅允许字母数字、点、横线与下划线，拒绝路径穿越）。
    public static func isSafeMediaFileName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(".."),
              !trimmed.contains("/"),
              !trimmed.contains("\\") else {
            return false
        }
        return trimmed.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "." || scalar == "_" || scalar == "-"
        }
    }

    /// 根据文件扩展名推断标准 MIME 类型。
    public static func guessMimeType(for fileName: String) -> String {
        switch (fileName as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "heic", "heif": return "image/heic"
        case "mp4", "m4v": return "video/mp4"
        case "mov": return "video/quicktime"
        case "mp3": return "audio/mpeg"
        case "m4a": return "audio/mp4"
        case "wav": return "audio/wav"
        case "md": return "text/markdown"
        case "txt": return "text/plain"
        case "pdf": return "application/pdf"
        case "zip": return "application/zip"
        default: return "application/octet-stream"
        }
    }
}
