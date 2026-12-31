import AppKit
import CryptoKit
import Foundation

// MARK: - 跨端剪贴板同步策略与数据模型

/// 电脑端主控的手机剪贴板互通配置。手机连接后自动拉取并遵循此配置。
struct ClipboardSyncConfig: Codable, Equatable, Sendable {
    static let maxHistoryOptions = [20, 50, 100, 200]

    var enabled: Bool
    var maxHistoryCount: Int
    var syncText: Bool
    var syncImage: Bool
    var syncVideo: Bool
    var syncSnippets: Bool

    static let `default` = ClipboardSyncConfig(
        enabled: true,
        maxHistoryCount: 50,
        syncText: true,
        syncImage: true,
        syncVideo: false,
        syncSnippets: false
    )

    func clamped() -> ClipboardSyncConfig {
        var copy = self
        copy.maxHistoryCount = min(max(copy.maxHistoryCount, 5), 500)
        return copy
    }

    func allows(kind: SyncClipKind) -> Bool {
        guard enabled else { return false }
        switch kind {
        case .text: return syncText
        case .image: return syncImage
        case .video: return syncVideo
        }
    }
}

/// 跨端剪贴板内容种类。
enum SyncClipKind: String, Codable, Equatable, Sendable {
    case text
    case image
    case video

    var title: String {
        switch self {
        case .text: "文本"
        case .image: "图片"
        case .video: "视频"
        }
    }

    var symbol: String {
        switch self {
        case .text: "file-text"
        case .image: "image"
        case .video: "file-video"
        }
    }
}

/// 跨端剪贴板推送被拒绝的原因错误。
struct ClipboardSyncRejectionError: LocalizedError, Equatable, Sendable {
    let message: String
    var errorDescription: String? { message }
}
/// 跨端剪贴板来源端标识。
enum SyncClipOrigin: String, Codable, Equatable, Sendable {
    case phone
    case mac
}

/// 跨端剪贴板同步单条记录。
struct SyncClipEntry: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var origin: SyncClipOrigin
    var deviceName: String
    var kind: SyncClipKind
    var text: String
    var mediaId: String?
    var mediaFileName: String?
    var mediaSize: Int64?
    var mimeType: String
    var thumbnailBase64: String?
    /// Unix 毫秒时间戳。
    var createdAt: Int64

    var date: Date {
        Date(timeIntervalSince1970: TimeInterval(createdAt) / 1000.0)
    }

    var thumbnailData: Data? {
        guard let thumbnailBase64, !thumbnailBase64.isEmpty else { return nil }
        return Data(base64Encoded: thumbnailBase64)
    }

    /// 转换为桌面端剪贴板浮窗可直接渲染与搜索的 `ClipItem`。
    func asClipItem() -> ClipItem {
        let displayText: String
        switch kind {
        case .text:
            displayText = text
        case .image:
            let name = mediaFileName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            displayText = !text.isEmpty ? text : (name.isEmpty ? "[手机图片]" : name)
        case .video:
            let name = mediaFileName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let sizeText = mediaSize.map { " · " + TransferFormatter.byteCount($0) } ?? ""
            displayText = (!text.isEmpty ? text : (name.isEmpty ? "手机视频" : name)) + sizeText
        }
        let sourceLabel = deviceName.isEmpty ? "手机剪贴板" : "📱 " + deviceName
        return ClipItem(
            id: id,
            text: displayText,
            source: sourceLabel,
            date: date,
            name: kind == .video ? ("视频 · " + (mediaFileName ?? "片段")) : "",
            group: "手机剪贴板",
            thumbnail: thumbnailData
        )
    }
}

/// 同步给手机端快捷输入面板使用的常用片段分组。
struct SyncSnippetGroupPayload: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let position: Int
}

/// 同步给手机端快捷输入面板使用的常用片段条目。
struct SyncSnippetPayload: Codable, Equatable, Sendable {
    let id: String
    let groupId: String
    let groupName: String
    let name: String
    let text: String
}

/// `GET /api/sync/clipboard/state` 完整响应载荷。
struct SyncClipboardStateResponse: Codable, Equatable, Sendable {
    var ok = true
    var serverTime: Int64
    var config: ClipboardSyncConfig
    var macItems: [SyncClipEntry]
    var phoneItems: [SyncClipEntry]
    var snippetGroups: [SyncSnippetGroupPayload]
    var snippets: [SyncSnippetPayload]
}

// MARK: - 待办与 Markdown 本地目录图床双向同步数据模型

/// 笔记或待办引用的本地目录图床媒体元数据。
struct SyncMediaMeta: Codable, Equatable, Hashable, Sendable {
    var path: String
    var sha256: String
    var size: Int64
    var mimeType: String
}

/// 待办与 Markdown 笔记跨端双向增量同步记录。
struct SyncDeskRecord: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var kind: String
    var title: String
    var body: String
    var created: Int64
    var updated: Int64
    var deletedAt: Int64?
    var completed: Int64?
    var pinned: Bool
    var scheduled: Int64?
    var tags: [String]
    var noteIDs: [String]
    var priority: Int
    var sortOrder: Double?
    var mediaRefs: [SyncMediaMeta]

    var effectiveRevision: Int64 {
        max(updated, deletedAt ?? 0)
    }
}

struct SyncNotesRequest: Codable, Sendable {
    var since: Int64
    var clientTime: Int64?
    var changes: [SyncDeskRecord]
}

struct SyncNotesResponse: Codable, Equatable, Sendable {
    var ok = true
    var serverTime: Int64
    var changes: [SyncDeskRecord]
    var missingOnServerMedia: [String]
    var availableOnServerMedia: [String]
}

// MARK: - 跨端同步媒体文件名安全校验

enum SyncMediaPathValidator {
    /// 净化并校验图床或剪贴板媒体文件名，仅允许常规单层安全文件名（如 `<sha256>.png` / `<uuid>.mp4`），杜绝目录穿越。
    static func safeFileName(_ raw: String) -> String? {
        let decoded = (raw.removingPercentEncoding ?? raw).trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = decoded.hasPrefix("media/") ? String(decoded.dropFirst("media/".count)) : decoded
        guard !stripped.isEmpty,
              !stripped.contains("/"),
              !stripped.contains("\\"),
              !stripped.contains(".."),
              !stripped.hasPrefix("."),
              stripped.utf8.count <= 180 else {
            return nil
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        guard stripped.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }
        return stripped
    }

    static func mimeType(for fileName: String) -> String {
        TransferMediaSupport.mimeType(for: fileName)
    }

    static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(ofFile url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            guard let chunk = try? handle.read(upToCount: 256 * 1024), !chunk.isEmpty else { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - 手机剪贴板与跨端剪贴板同步存储中心

/// 线程安全的跨端剪贴板与媒体缓存中心，供后台 HTTP 服务与主线程剪贴板面板共享访问。
final class CrossDeviceClipboardHub: @unchecked Sendable {
    static let shared = CrossDeviceClipboardHub()

    enum PrefKey {
        static let enabled = "clipboard.sync.enabled"
        static let maxHistory = "clipboard.sync.maxHistory"
        static let syncText = "clipboard.sync.text"
        static let syncImage = "clipboard.sync.image"
        static let syncVideo = "clipboard.sync.video"
        static let syncSnippets = "clipboard.sync.snippets"
    }

    private let lock = NSLock()
    private let defaults: UserDefaults
    private let rootDirectory: URL
    private let mediaDirectory: URL
    private let phoneHistoryFileURL: URL
    private var config: ClipboardSyncConfig
    private var phoneEntries: [SyncClipEntry] = []
    private var macEntries: [SyncClipEntry] = []
    private var snippetGroupsSnapshot: [SyncSnippetGroupPayload] = []
    private var snippetsSnapshot: [SyncSnippetPayload] = []

    /// 当手机推送了新的剪贴板内容或配置变更时，通知主线程 UI 刷新。
    var onPhoneItemsChanged: (@Sendable () -> Void)?

    init(defaults: UserDefaults = .standard, rootDirectory: URL? = nil) {
        self.defaults = defaults
        let base = rootDirectory ?? Self.defaultRootDirectory
        self.rootDirectory = base
        self.mediaDirectory = base.appendingPathComponent("media", isDirectory: true)
        self.phoneHistoryFileURL = base.appendingPathComponent("phone_clipboard.json")

        defaults.register(defaults: [
            PrefKey.enabled: ClipboardSyncConfig.default.enabled,
            PrefKey.maxHistory: ClipboardSyncConfig.default.maxHistoryCount,
            PrefKey.syncText: ClipboardSyncConfig.default.syncText,
            PrefKey.syncImage: ClipboardSyncConfig.default.syncImage,
            PrefKey.syncVideo: ClipboardSyncConfig.default.syncVideo,
            PrefKey.syncSnippets: ClipboardSyncConfig.default.syncSnippets
        ])

        let storedMax = defaults.integer(forKey: PrefKey.maxHistory)
        self.config = ClipboardSyncConfig(
            enabled: defaults.bool(forKey: PrefKey.enabled),
            maxHistoryCount: storedMax > 0 ? storedMax : ClipboardSyncConfig.default.maxHistoryCount,
            syncText: defaults.bool(forKey: PrefKey.syncText),
            syncImage: defaults.bool(forKey: PrefKey.syncImage),
            syncVideo: defaults.bool(forKey: PrefKey.syncVideo),
            syncSnippets: defaults.bool(forKey: PrefKey.syncSnippets)
        ).clamped()

        try? FileManager.default.createDirectory(at: mediaDirectory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        if let data = try? Data(contentsOf: phoneHistoryFileURL),
           let decoded = try? JSONDecoder().decode([SyncClipEntry].self, from: data) {
            self.phoneEntries = Array(decoded.prefix(self.config.maxHistoryCount))
        }
    }

    static var defaultRootDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return support.appendingPathComponent("Puar", isDirectory: true)
            .appendingPathComponent("ClipboardSync", isDirectory: true)
    }

    var currentConfig: ClipboardSyncConfig {
        lock.lock()
        defer { lock.unlock() }
        return config
    }

    func updateConfig(_ transform: (inout ClipboardSyncConfig) -> Void) {
        var notify = false
        lock.lock()
        var next = config
        transform(&next)
        next = next.clamped()
        if next != config {
            config = next
            defaults.set(next.enabled, forKey: PrefKey.enabled)
            defaults.set(next.maxHistoryCount, forKey: PrefKey.maxHistory)
            defaults.set(next.syncText, forKey: PrefKey.syncText)
            defaults.set(next.syncImage, forKey: PrefKey.syncImage)
            defaults.set(next.syncVideo, forKey: PrefKey.syncVideo)
            defaults.set(next.syncSnippets, forKey: PrefKey.syncSnippets)
            trimAndPersistLocked()
            notify = true
        }
        lock.unlock()
        if notify { onPhoneItemsChanged?() }
    }

    var phoneHistory: [SyncClipEntry] {
        lock.lock()
        defer { lock.unlock() }
        return phoneEntries
    }

    func phoneEntry(id: UUID) -> SyncClipEntry? {
        lock.lock()
        defer { lock.unlock() }
        return phoneEntries.first { $0.id == id }
    }

    func mediaFileURL(for rawMediaId: String) -> URL? {
        guard let safe = SyncMediaPathValidator.safeFileName(rawMediaId) else { return nil }
        return mediaDirectory.appendingPathComponent(safe, isDirectory: false)
    }

    func ensureMediaDirectory() -> URL {
        try? FileManager.default.createDirectory(at: mediaDirectory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return mediaDirectory
    }

    /// 接收手机推送的剪贴板条目；根据电脑端配置开关校验类型并执行容量裁剪。
    @discardableResult
    func receivePhoneEntry(_ incoming: SyncClipEntry, trustedDeviceName: String) -> Result<SyncClipEntry, ClipboardSyncRejectionError> {
        lock.lock()
        guard config.enabled else {
            lock.unlock()
            return .failure(ClipboardSyncRejectionError(message: "电脑端已关闭手机剪贴板同步"))
        }
        guard config.allows(kind: incoming.kind) else {
            lock.unlock()
            return .failure(ClipboardSyncRejectionError(message: "电脑端未开启「\(incoming.kind.title)」类型的剪贴板同步"))
        }
        var entry = incoming
        entry.origin = .phone
        if entry.deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            entry.deviceName = trustedDeviceName
        }
        if entry.createdAt <= 0 {
            entry.createdAt = Int64((Date().timeIntervalSince1970 * 1000).rounded())
        }
        if entry.kind == .text {
            let trimmed = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                lock.unlock()
                return .failure(ClipboardSyncRejectionError(message: "剪贴板文本内容为空"))
            }
            if entry.text.utf8.count > 256 * 1024 {
                entry.text = String(entry.text.prefix(65536))
            }
            // 合并连续相同的手机文本复制。
            phoneEntries.removeAll { $0.id == entry.id || ($0.kind == .text && $0.text == entry.text) }
        } else {
            guard let rawMediaId = entry.mediaId, let safeId = SyncMediaPathValidator.safeFileName(rawMediaId) else {
                lock.unlock()
                return .failure(ClipboardSyncRejectionError(message: "缺少有效的剪贴板媒体标识"))
            }
            entry.mediaId = safeId
            let url = mediaDirectory.appendingPathComponent(safeId)
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init), size > 0 {
                entry.mediaSize = size
            }
            phoneEntries.removeAll { $0.id == entry.id || $0.mediaId == safeId }
        }

        phoneEntries.insert(entry, at: 0)
        trimAndPersistLocked()
        lock.unlock()
        onPhoneItemsChanged?()
        return .success(entry)
    }

    func removePhoneEntry(id: UUID) {
        lock.lock()
        let before = phoneEntries.count
        phoneEntries.removeAll { $0.id == id }
        let changed = phoneEntries.count != before
        if changed { trimAndPersistLocked() }
        lock.unlock()
        if changed { onPhoneItemsChanged?() }
    }

    func clearPhoneHistory() {
        lock.lock()
        let hadItems = !phoneEntries.isEmpty
        phoneEntries.removeAll()
        trimAndPersistLocked()
        lock.unlock()
        if hadItems { onPhoneItemsChanged?() }
    }

    /// 同步电脑端本地剪贴板历史与常用片段快照，供手机通过 `/api/sync/clipboard/state` 增量获取。
    func updateMacSnapshot(history: [ClipItem], imageLoader: ((UUID) -> Data?)?, snippetLibrary: SnippetLibrary) {
        lock.lock()
        let cfg = config
        lock.unlock()

        var builtMacEntries: [SyncClipEntry] = []
        builtMacEntries.reserveCapacity(min(history.count, cfg.maxHistoryCount))
        let hostName = Host.current().localizedName ?? PuarBrand.name

        for item in history {
            if builtMacEntries.count >= cfg.maxHistoryCount { break }
            if item.isImage {
                guard cfg.syncImage else { continue }
                let mediaId = "\(item.id.uuidString.lowercased()).png"
                let targetURL = mediaDirectory.appendingPathComponent(mediaId)
                if !FileManager.default.fileExists(atPath: targetURL.path),
                   let rawPNG = imageLoader?(item.id) {
                    try? FileManager.default.createDirectory(at: mediaDirectory, withIntermediateDirectories: true,
                                                             attributes: [.posixPermissions: 0o700])
                    try? rawPNG.write(to: targetURL, options: .atomic)
                }
                let size = (try? targetURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
                builtMacEntries.append(SyncClipEntry(
                    id: item.id,
                    origin: .mac,
                    deviceName: hostName,
                    kind: .image,
                    text: item.title,
                    mediaId: mediaId,
                    mediaFileName: mediaId,
                    mediaSize: size,
                    mimeType: "image/png",
                    thumbnailBase64: item.thumbnail?.base64EncodedString(),
                    createdAt: Int64((item.date.timeIntervalSince1970 * 1000).rounded())
                ))
            } else {
                guard cfg.syncText, !item.text.isEmpty else { continue }
                builtMacEntries.append(SyncClipEntry(
                    id: item.id,
                    origin: .mac,
                    deviceName: hostName,
                    kind: .text,
                    text: item.text,
                    mediaId: nil,
                    mediaFileName: nil,
                    mediaSize: nil,
                    mimeType: "text/plain",
                    thumbnailBase64: nil,
                    createdAt: Int64((item.date.timeIntervalSince1970 * 1000).rounded())
                ))
            }
        }

        let groups = snippetLibrary.groups.enumerated().map { idx, g in
            SyncSnippetGroupPayload(id: g.id.uuidString.lowercased(), name: g.name, position: idx)
        }
        let snippets = snippetLibrary.items.filter(\.snippetEnabled).map { item in
            SyncSnippetPayload(
                id: item.id.uuidString.lowercased(),
                groupId: (item.snippetGroupID ?? UUID()).uuidString.lowercased(),
                groupName: item.group,
                name: item.name.isEmpty ? item.title : item.name,
                text: item.text
            )
        }

        lock.lock()
        macEntries = builtMacEntries
        snippetGroupsSnapshot = groups
        snippetsSnapshot = snippets
        cleanOrphanMediaLocked()
        lock.unlock()
    }

    /// 构造手机端拉取的跨端剪贴板与常用片段同步响应。
    func stateResponse(since: Int64 = 0) -> SyncClipboardStateResponse {
        lock.lock()
        let cfg = config
        let macFiltered = cfg.enabled
            ? macEntries.filter { cfg.allows(kind: $0.kind) && $0.createdAt >= since }
            : []
        let phoneFiltered = cfg.enabled
            ? phoneEntries.filter { cfg.allows(kind: $0.kind) && $0.createdAt >= since }
            : []
        let groups = (cfg.enabled && cfg.syncSnippets) ? snippetGroupsSnapshot : []
        let snippets = (cfg.enabled && cfg.syncSnippets) ? snippetsSnapshot : []
        lock.unlock()

        return SyncClipboardStateResponse(
            serverTime: Int64((Date().timeIntervalSince1970 * 1000).rounded()),
            config: cfg,
            macItems: Array(macFiltered.prefix(cfg.maxHistoryCount)),
            phoneItems: Array(phoneFiltered.prefix(cfg.maxHistoryCount)),
            snippetGroups: groups,
            snippets: snippets
        )
    }

    /// 将选中的手机剪贴板条目写入 macOS 系统剪贴板（支持文本、图片原图及视频文件引用）。
    @MainActor
    func copyPhoneEntryToSystemPasteboard(_ entry: SyncClipEntry, pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        switch entry.kind {
        case .text:
            return pasteboard.setString(entry.text, forType: .string)
        case .image:
            if let mediaId = entry.mediaId,
               let url = mediaFileURL(for: mediaId),
               let data = try? Data(contentsOf: url),
               let image = NSImage(data: data) {
                return pasteboard.writeObjects([image])
            }
            if let thumb = entry.thumbnailData, let image = NSImage(data: thumb) {
                return pasteboard.writeObjects([image])
            }
            return false
        case .video:
            if let mediaId = entry.mediaId,
               let url = mediaFileURL(for: mediaId),
               FileManager.default.fileExists(atPath: url.path) {
                return pasteboard.writeObjects([url as NSURL])
            }
            return !entry.text.isEmpty && pasteboard.setString(entry.text, forType: .string)
        }
    }

    private func trimAndPersistLocked() {
        if phoneEntries.count > config.maxHistoryCount {
            phoneEntries = Array(phoneEntries.prefix(config.maxHistoryCount))
        }
        try? FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        if let data = try? JSONEncoder().encode(phoneEntries) {
            try? data.write(to: phoneHistoryFileURL, options: .atomic)
        }
        cleanOrphanMediaLocked()
    }

    private func cleanOrphanMediaLocked() {
        let referenced = Set(phoneEntries.compactMap(\.mediaId) + macEntries.compactMap(\.mediaId))
        guard let files = try? FileManager.default.contentsOfDirectory(at: mediaDirectory, includingPropertiesForKeys: [.contentModificationDateKey]) else {
            return
        }
        let recentCutoff = Date().addingTimeInterval(-120)
        for file in files {
            let name = file.lastPathComponent
            guard !referenced.contains(name) else { continue }
            // 刚上传但尚未推送元数据的临时媒体文件保留 2 分钟宽限期。
            if let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               modified > recentCutoff {
                continue
            }
            try? FileManager.default.removeItem(at: file)
        }
    }
}

// MARK: - 待办与 Markdown 本地目录图床（NotesVault）双向增量同步引擎

/// 负责维护本地文件系统图床目录 `NotesVault/`（`notes/*.md` + `media/*`），并与手机端执行 LWW + 软删除墓碑 + 冲突副本零丢失合并。
final class NotesVaultSyncEngine: @unchecked Sendable {
    static let shared = NotesVaultSyncEngine()

    private let lock = NSLock()
    let vaultDirectory: URL
    let notesDirectory: URL
    let mediaDirectory: URL
    private let tombstonesFileURL: URL
    /// 记录已删除条目的墓碑时间戳 `[lowercasedUUID: deletedAtMillis]`。
    private var tombstones: [String: Int64] = [:]

    /// 提供与主线程 `OrganizerController` 交互的桥接闭包，保证同步结果实时呈现在桌面端笔记列表。
    var readLocalItems: (@Sendable () -> [DeskItem])?
    var applySyncedChanges: (@Sendable (_ upserts: [DeskItem], _ deletions: [UUID]) -> Void)?

    init(vaultDirectory: URL? = nil) {
        let root = vaultDirectory ?? Self.defaultVaultDirectory
        self.vaultDirectory = root
        self.notesDirectory = root.appendingPathComponent("notes", isDirectory: true)
        self.mediaDirectory = root.appendingPathComponent("media", isDirectory: true)
        self.tombstonesFileURL = root.appendingPathComponent("tombstones.json")

        try? FileManager.default.createDirectory(at: notesDirectory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? FileManager.default.createDirectory(at: mediaDirectory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        if let data = try? Data(contentsOf: tombstonesFileURL),
           let decoded = try? JSONDecoder().decode([String: Int64].self, from: data) {
            self.tombstones = decoded
        }
    }

    static var defaultVaultDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return support.appendingPathComponent("Puar", isDirectory: true)
            .appendingPathComponent("NotesVault", isDirectory: true)
    }

    func ensureDirectories() {
        try? FileManager.default.createDirectory(at: notesDirectory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? FileManager.default.createDirectory(at: mediaDirectory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
    }

    func mediaFileURL(for rawName: String) -> URL? {
        guard let safe = SyncMediaPathValidator.safeFileName(rawName) else { return nil }
        return mediaDirectory.appendingPathComponent(safe, isDirectory: false)
    }

    /// 记录本地删除墓碑，同时移除 `NotesVault/notes/<id>.md` 镜像文件。
    func recordLocalDeletion(id: UUID, at date: Date = Date()) {
        let key = id.uuidString.lowercased()
        let millis = Int64((date.timeIntervalSince1970 * 1000).rounded())
        lock.lock()
        tombstones[key] = max(tombstones[key] ?? 0, millis)
        persistTombstonesLocked()
        let mdFile = notesDirectory.appendingPathComponent("\(key).md")
        try? FileManager.default.removeItem(at: mdFile)
        lock.unlock()
    }

    /// 将桌面端 `DeskItem` 及其内嵌图片镜像落盘至本地目录图床 `NotesVault/notes/<id>.md` 与 `NotesVault/media/<sha256>.<ext>`。
    func mirrorLocalItemsToVault(_ items: [DeskItem]) {
        ensureDirectories()
        lock.lock()
        defer { lock.unlock() }
        for item in items {
            _ = exportItemToVaultLocked(item)
        }
    }

    /// 处理手机端发起的 `POST /api/sync/notes` 双向增量同步请求。
    func handleSyncRequest(_ request: SyncNotesRequest) -> SyncNotesResponse {
        ensureDirectories()
        let currentLocal = readLocalItems?() ?? []

        lock.lock()
        let nowMs = Int64((Date().timeIntervalSince1970 * 1000).rounded())
        var localRecordsById: [String: SyncDeskRecord] = [:]
        var localItemsById: [String: DeskItem] = [:]

        for item in currentLocal {
            let key = item.id.uuidString.lowercased()
            localItemsById[key] = item
            localRecordsById[key] = exportItemToVaultLocked(item)
        }

        var upsertsToOrganizer: [DeskItem] = []
        var deletionsToOrganizer: [UUID] = []
        var generatedConflicts: [SyncDeskRecord] = []

        for incoming in request.changes {
            guard let itemUUID = UUID(uuidString: incoming.id) else { continue }
            let key = itemUUID.uuidString.lowercased()
            let existingTombstone = tombstones[key]

            // 1. 手机端上报了删除墓碑。
            if let remoteDeleted = incoming.deletedAt, remoteDeleted > 0 {
                let localRev = max(localRecordsById[key]?.effectiveRevision ?? 0, existingTombstone ?? 0)
                if remoteDeleted >= localRev {
                    tombstones[key] = remoteDeleted
                    if localRecordsById.removeValue(forKey: key) != nil {
                        deletionsToOrganizer.append(itemUUID)
                    }
                    try? FileManager.default.removeItem(at: notesDirectory.appendingPathComponent("\(key).md"))
                }
                continue
            }

            // 2. 若本机墓碑比远端修改更新，则忽略旧的未删除版本。
            if let tomb = existingTombstone, tomb >= incoming.updated {
                continue
            }

            // 3. 对比本地已有记录，执行 LWW + 并发编辑冲突副本零丢失保护。
            if let localRec = localRecordsById[key] {
                let bothEditedSinceLastSync = request.since > 0
                    && localRec.updated > request.since
                    && incoming.updated > request.since
                    && (localRec.body != incoming.body || localRec.title != incoming.title)

                if bothEditedSinceLastSync {
                    // 保留较新一方为主记录，将另一方自动生成冲突副本，确保一字不丢。
                    let winner = incoming.updated >= localRec.updated ? incoming : localRec
                    let loser = incoming.updated >= localRec.updated ? localRec : incoming
                    var conflictCopy = loser
                    let conflictUUID = UUID()
                    conflictCopy.id = conflictUUID.uuidString.lowercased()
                    conflictCopy.title = loser.title + "（同步冲突副本）"
                    conflictCopy.updated = nowMs
                    localRecordsById[conflictCopy.id] = conflictCopy
                    generatedConflicts.append(conflictCopy)
                    writeMarkdownMirrorLocked(record: conflictCopy)
                    if let conflictDeskItem = makeDeskItemLocked(from: conflictCopy) {
                        upsertsToOrganizer.append(conflictDeskItem)
                    }

                    var normalizedWinner = winner
                    normalizedWinner.id = key
                    localRecordsById[key] = normalizedWinner
                    tombstones.removeValue(forKey: key)
                    writeMarkdownMirrorLocked(record: normalizedWinner)
                    if normalizedWinner != localRec, let updatedDesk = makeDeskItemLocked(from: normalizedWinner) {
                        upsertsToOrganizer.append(updatedDesk)
                    }
                } else if incoming.updated > localRec.updated {
                    var accepted = incoming
                    accepted.id = key
                    localRecordsById[key] = accepted
                    tombstones.removeValue(forKey: key)
                    writeMarkdownMirrorLocked(record: accepted)
                    if let updatedDesk = makeDeskItemLocked(from: accepted) {
                        upsertsToOrganizer.append(updatedDesk)
                    }
                }
            } else {
                var created = incoming
                created.id = key
                localRecordsById[key] = created
                tombstones.removeValue(forKey: key)
                writeMarkdownMirrorLocked(record: created)
                if let createdDesk = makeDeskItemLocked(from: created) {
                    upsertsToOrganizer.append(createdDesk)
                }
            }
        }

        persistTombstonesLocked()

        // 4. 收集自 request.since 以来需要回传给手机的所有变更（包含存活记录与软删除墓碑）。
        var outgoingChanges: [SyncDeskRecord] = []
        for (_, rec) in localRecordsById where rec.updated >= request.since {
            outgoingChanges.append(rec)
        }
        for conflict in generatedConflicts where !outgoingChanges.contains(where: { $0.id == conflict.id }) {
            outgoingChanges.append(conflict)
        }
        for (deletedId, deletedMs) in tombstones where deletedMs >= request.since && localRecordsById[deletedId] == nil {
            outgoingChanges.append(SyncDeskRecord(
                id: deletedId,
                kind: "note",
                title: "已删除",
                body: "",
                created: deletedMs,
                updated: deletedMs,
                deletedAt: deletedMs,
                completed: nil,
                pinned: false,
                scheduled: nil,
                tags: [],
                noteIDs: [],
                priority: 0,
                sortOrder: nil,
                mediaRefs: []
            ))
        }
        outgoingChanges.sort { $0.effectiveRevision > $1.effectiveRevision }

        // 5. 核对所有记录引用的图床媒体文件哪些在服务端缺失、哪些在服务端已就绪可供手机下载。
        var missingMedia = Set<String>()
        var availableMedia = Set<String>()
        for rec in localRecordsById.values {
            for ref in rec.mediaRefs {
                guard let safe = SyncMediaPathValidator.safeFileName(ref.path) else { continue }
                let relPath = "media/" + safe
                let fileURL = mediaDirectory.appendingPathComponent(safe)
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    availableMedia.insert(relPath)
                } else {
                    missingMedia.insert(relPath)
                }
            }
            for scanned in Self.extractMarkdownMediaPaths(in: rec.body) {
                guard let safe = SyncMediaPathValidator.safeFileName(scanned) else { continue }
                let relPath = "media/" + safe
                let fileURL = mediaDirectory.appendingPathComponent(safe)
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    availableMedia.insert(relPath)
                } else {
                    missingMedia.insert(relPath)
                }
            }
        }
        lock.unlock()

        if !upsertsToOrganizer.isEmpty || !deletionsToOrganizer.isEmpty {
            applySyncedChanges?(upsertsToOrganizer, deletionsToOrganizer)
        }

        return SyncNotesResponse(
            serverTime: nowMs,
            changes: outgoingChanges,
            missingOnServerMedia: missingMedia.sorted(),
            availableOnServerMedia: availableMedia.sorted()
        )
    }

    /// 当手机上传完缺失的图床图片后，若某篇笔记引用了该图片，自动回填到桌面端 `OrganizerStore` 以便离线即时渲染。
    func notifyMediaUploaded(fileName: String) {
        guard let safe = SyncMediaPathValidator.safeFileName(fileName) else { return }
        let fileURL = mediaDirectory.appendingPathComponent(safe)
        let ext = (safe as NSString).pathExtension.lowercased()
        let isImage = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tiff"].contains(ext)
        guard isImage, let data = try? Data(contentsOf: fileURL), data.count <= 32_000_000 else { return }
        let rel = "media/" + safe
        guard let current = readLocalItems?() else { return }
        var patched: [DeskItem] = []
        for var item in current where item.body.contains(rel) {
            if item.images?[rel] == nil {
                var imgs = item.images ?? [:]
                imgs[rel] = data
                item.images = imgs
                patched.append(item)
            }
        }
        if !patched.isEmpty {
            applySyncedChanges?(patched, [])
        }
    }

    // MARK: - 内部转换与图床镜像辅助

    private func exportItemToVaultLocked(_ item: DeskItem) -> SyncDeskRecord {
        var mediaRefs: [SyncMediaMeta] = []
        var rewrittenBody = item.body

        if let images = item.images, !images.isEmpty {
            for (oldKey, data) in images {
                let sha = SyncMediaPathValidator.sha256Hex(of: data)
                let ext = ((oldKey as NSString).pathExtension.isEmpty ? "png" : (oldKey as NSString).pathExtension).lowercased()
                let fileName = "\(sha).\(ext)"
                let relPath = "media/\(fileName)"
                let targetURL = mediaDirectory.appendingPathComponent(fileName)
                if !FileManager.default.fileExists(atPath: targetURL.path) {
                    try? data.write(to: targetURL, options: .atomic)
                }
                if oldKey != relPath && rewrittenBody.contains(oldKey) {
                    rewrittenBody = rewrittenBody.replacingOccurrences(of: oldKey, with: relPath)
                }
                mediaRefs.append(SyncMediaMeta(
                    path: relPath,
                    sha256: sha,
                    size: Int64(data.count),
                    mimeType: SyncMediaPathValidator.mimeType(for: fileName)
                ))
            }
        }

        // 同时扫描正文中引用的本地图床视频或外部图片（如 `media/xxxx.mp4`）。
        for path in Self.extractMarkdownMediaPaths(in: rewrittenBody) {
            guard let safe = SyncMediaPathValidator.safeFileName(path) else { continue }
            let rel = "media/" + safe
            guard !mediaRefs.contains(where: { $0.path == rel }) else { continue }
            let targetURL = mediaDirectory.appendingPathComponent(safe)
            let size = (try? targetURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            let stem = (safe as NSString).deletingPathExtension
            let sha = stem.count == 64 ? stem : (SyncMediaPathValidator.sha256Hex(ofFile: targetURL) ?? stem)
            mediaRefs.append(SyncMediaMeta(
                path: rel,
                sha256: sha,
                size: size,
                mimeType: SyncMediaPathValidator.mimeType(for: safe)
            ))
        }

        let record = SyncDeskRecord(
            id: item.id.uuidString.lowercased(),
            kind: item.kind.rawValue,
            title: item.title,
            body: rewrittenBody,
            created: Int64((item.created.timeIntervalSince1970 * 1000).rounded()),
            updated: Int64((item.updated.timeIntervalSince1970 * 1000).rounded()),
            deletedAt: nil,
            completed: item.completed.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) },
            pinned: item.pinned,
            scheduled: item.scheduled.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) },
            tags: item.tags,
            noteIDs: item.noteIDs.map { $0.uuidString.lowercased() },
            priority: item.priority.rawValue,
            sortOrder: item.sortOrder,
            mediaRefs: mediaRefs
        )
        writeMarkdownMirrorLocked(record: record)
        return record
    }

    private func writeMarkdownMirrorLocked(record: SyncDeskRecord) {
        guard record.deletedAt == nil else { return }
        let mdURL = notesDirectory.appendingPathComponent("\(record.id).md")
        let header = record.kind == "todo"
            ? "- [\(record.completed != nil ? "x" : " ")] \(record.title)"
            : "# \(record.title)"
        let tagsLine = record.tags.isEmpty ? "" : "\n标签：" + record.tags.map { "#\($0)" }.joined(separator: " ") + "\n"
        let content = header + tagsLine + "\n" + record.body + "\n"
        try? Data(content.utf8).write(to: mdURL, options: .atomic)
    }

    private func makeDeskItemLocked(from record: SyncDeskRecord) -> DeskItem? {
        guard let uuid = UUID(uuidString: record.id) else { return nil }
        let kind = DeskItem.Kind(rawValue: record.kind) ?? .note
        let cleanTitle = record.title.trimmingCharacters(in: .whitespacesAndNewlines)
        var attachedImages: [String: Data] = [:]
        for path in Self.extractMarkdownMediaPaths(in: record.body) {
            guard let safe = SyncMediaPathValidator.safeFileName(path) else { continue }
            let ext = (safe as NSString).pathExtension.lowercased()
            guard ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tiff"].contains(ext) else { continue }
            let url = mediaDirectory.appendingPathComponent(safe)
            if let data = try? Data(contentsOf: url), data.count <= 32_000_000 {
                attachedImages["media/" + safe] = data
            }
        }
        return DeskItem(
            id: uuid,
            kind: kind,
            title: cleanTitle.isEmpty ? "未命名记录" : cleanTitle,
            body: record.body,
            created: Date(timeIntervalSince1970: TimeInterval(record.created) / 1000.0),
            updated: Date(timeIntervalSince1970: TimeInterval(record.updated) / 1000.0),
            completed: kind == .todo ? record.completed.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000.0) } : nil,
            pinned: record.pinned,
            scheduled: record.scheduled.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000.0) },
            tags: record.tags,
            noteIDs: kind == .todo ? record.noteIDs.compactMap(UUID.init(uuidString:)) : [],
            priority: TodoPriority(rawValue: record.priority) ?? .none,
            sortOrder: record.sortOrder,
            images: attachedImages.isEmpty ? nil : attachedImages
        )
    }

    static func extractMarkdownMediaPaths(in markdown: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"media/[A-Za-z0-9._-]+"#) else { return [] }
        let ns = markdown as NSString
        let matches = regex.matches(in: markdown, range: NSRange(location: 0, length: ns.length))
        var seen = Set<String>()
        var result: [String] = []
        for match in matches {
            let path = ns.substring(with: match.range)
            if seen.insert(path).inserted {
                result.append(path)
            }
        }
        return result
    }

    private func persistTombstonesLocked() {
        try? FileManager.default.createDirectory(at: vaultDirectory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        if let data = try? JSONEncoder().encode(tombstones) {
            try? data.write(to: tombstonesFileURL, options: .atomic)
        }
    }
}
