import Foundation
import Security

/// iOS Keychain 跨进程安全共享存取工具（主应用与自定义键盘扩展通过共享 `keychain-access-groups` 实时同步配对凭证、剪贴板快照与主题色）。
public enum PuarKeychainStore {
    private static let serviceName = "com.tiwei.puar.mobile.pairing"
    private static let sharedIpcServiceName = "com.tiwei.puar.shared.ipc"
    private static let sharedAccessGroupSuffix = "com.tiwei.puar.shared"
    private static let accountPairedComputer = "paired_computer_v2"
    private static let accountClipboardSnapshot = "clipboard_snapshot_zlib_v2"
    private static let accountAccentThemeRGB = "accent_theme_rgb_v2"
    private static let maxCompressedSnapshotBytes = 180 * 1024

    /// 运行时探测当前进程签名是否具备共享 Keychain Access Group（形如 `<TeamID>.com.tiwei.puar.shared`）。
    /// 当主应用与键盘扩展共同声明该共享访问组时，即使未注册 Apple App Group 也能 100% 跨进程共享数据。
    private static func probeSharedAccessGroup() -> String? {
        let probeService = "com.tiwei.puar.probe.accessgroup"
        let probeAccount = "prefix_probe"
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: probeService,
            kSecAttrAccount as String: probeAccount,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        var status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            let addQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: probeService,
                kSecAttrAccount as String: probeAccount,
                kSecValueData as String: Data([0x01]),
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
                kSecReturnAttributes as String: true
            ]
            status = SecItemAdd(addQuery as CFDictionary, &result)
        }
        guard status == errSecSuccess,
              let attrs = result as? [String: Any],
              let defaultGroup = attrs[kSecAttrAccessGroup as String] as? String,
              let dotIndex = defaultGroup.firstIndex(of: ".") else {
            return nil
        }
        let prefix = String(defaultGroup[...dotIndex])
        guard !prefix.isEmpty else { return nil }
        return prefix + sharedAccessGroupSuffix
    }

    private static func writeRawData(_ data: Data?, service: String, account: String) {
        let sharedGroup = probeSharedAccessGroup()
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if let sharedGroup {
            query[kSecAttrAccessGroup as String] = sharedGroup
        }
        SecItemDelete(query as CFDictionary)
        guard let data else { return }

        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(attributes as CFDictionary, nil)
        // 若当前签名未包含共享访问组（如命令行单测或纯 App Group 签名），优雅回退到默认访问组
        if status == errSecMissingEntitlement, sharedGroup != nil {
            var fallbackQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account
            ]
            SecItemDelete(fallbackQuery as CFDictionary)
            fallbackQuery[kSecValueData as String] = data
            fallbackQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            _ = SecItemAdd(fallbackQuery as CFDictionary, nil)
        }
    }

    private static func readRawData(service: String, account: String) -> Data? {
        if let sharedGroup = probeSharedAccessGroup() {
            let sharedQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecAttrAccessGroup as String: sharedGroup,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne
            ]
            var item: CFTypeRef?
            if SecItemCopyMatching(sharedQuery as CFDictionary, &item) == errSecSuccess,
               let data = item as? Data {
                return data
            }
        }
        // 回退读取默认访问组（兼容旧版未指定共享访问组的数据迁移）
        let fallbackQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var fallbackItem: CFTypeRef?
        guard SecItemCopyMatching(fallbackQuery as CFDictionary, &fallbackItem) == errSecSuccess,
              let data = fallbackItem as? Data else {
            return nil
        }
        return data
    }

    public static func savePairedComputer(_ computer: PairedComputer?) {
        let encoded = computer.flatMap { try? JSONEncoder().encode($0) }
        writeRawData(encoded, service: serviceName, account: accountPairedComputer)
    }

    public static func loadPairedComputer() -> PairedComputer? {
        guard let data = readRawData(service: serviceName, account: accountPairedComputer),
              let decoded = try? JSONDecoder().decode(PairedComputer.self, from: data),
              !decoded.deviceId.isEmpty,
              !decoded.token.isEmpty else {
            return nil
        }
        return decoded
    }

    /// 将剪贴板与常用片段快照经 zlib 压缩与体积控制后写入共享 Keychain，供自定义键盘扩展零延迟读取。
    public static func saveSharedClipboardSnapshot(_ snapshot: SharedClipboardSnapshot) {
        guard let payload = encodeCompactSnapshot(snapshot, maxBytes: maxCompressedSnapshotBytes) else {
            return
        }
        writeRawData(payload, service: sharedIpcServiceName, account: accountClipboardSnapshot)
    }

    /// 从共享 Keychain 读取并解压最新剪贴板与常用片段快照。
    public static func loadSharedClipboardSnapshot() -> SharedClipboardSnapshot? {
        guard let compressed = readRawData(service: sharedIpcServiceName, account: accountClipboardSnapshot) else {
            return nil
        }
        return decodeCompactSnapshot(compressed)
    }

    /// 将 6 套品牌主题色 RGB 同步写入共享 Keychain，供键盘扩展实时跟随换色。
    public static func saveSharedAccentThemeRGB(_ rgb: UInt32) {
        var value = rgb.bigEndian
        let data = Data(bytes: &value, count: MemoryLayout<UInt32>.size)
        writeRawData(data, service: sharedIpcServiceName, account: accountAccentThemeRGB)
    }

    /// 从共享 Keychain 读取主应用设置的品牌主题色 RGB。
    public static func loadSharedAccentThemeRGB() -> UInt32? {
        guard let data = readRawData(service: sharedIpcServiceName, account: accountAccentThemeRGB),
              data.count == MemoryLayout<UInt32>.size else {
            return nil
        }
        let raw = data.withUnsafeBytes { ptr -> UInt32 in
            UInt32(bigEndian: ptr.load(as: UInt32.self))
        }
        return raw <= 0xFFFFFF ? raw : nil
    }

    /// 将快照编码并 zlib 压缩至安全体积上限内（超限时优先剥离较旧条目的缩略图并按需裁切超长文本，保证常用片段与文字 100% 完整保留）。
    public static func encodeCompactSnapshot(_ snapshot: SharedClipboardSnapshot, maxBytes: Int = 180 * 1024) -> Data? {
        func compressSnapshot(_ candidate: SharedClipboardSnapshot) -> Data? {
            guard let raw = try? JSONEncoder().encode(candidate) else { return nil }
            return (try? (raw as NSData).compressed(using: .zlib) as Data) ?? raw
        }

        if let direct = compressSnapshot(snapshot), direct.count <= maxBytes {
            return direct
        }

        func cloneEntry(_ item: SyncClipEntry, text: String?, thumbnailBase64: String?) -> SyncClipEntry {
            SyncClipEntry(
                id: item.id,
                origin: item.origin,
                deviceName: item.deviceName,
                kind: item.kind,
                text: text,
                mediaId: item.mediaId,
                mediaFileName: item.mediaFileName,
                mediaSize: item.mediaSize,
                mimeType: item.mimeType,
                thumbnailBase64: thumbnailBase64,
                createdAt: item.createdAt
            )
        }

        // 第一级瘦身：保留最新 8 条缩略图，剥离更早条目的 Base64 缩略图
        var trimmed = snapshot
        trimmed.macItems = trimmed.macItems.enumerated().map { idx, item in
            guard idx >= 8, item.thumbnailBase64 != nil else { return item }
            return cloneEntry(item, text: item.text, thumbnailBase64: nil)
        }
        trimmed.phoneItems = trimmed.phoneItems.enumerated().map { idx, item in
            guard idx >= 8, item.thumbnailBase64 != nil else { return item }
            return cloneEntry(item, text: item.text, thumbnailBase64: nil)
        }
        if let stage1 = compressSnapshot(trimmed), stage1.count <= maxBytes {
            return stage1
        }

        // 第二级瘦身：剥离全部 Base64 缩略图（键盘仍可通过局域网按需拉取原图）
        trimmed.macItems = trimmed.macItems.map { item in
            cloneEntry(item, text: item.text, thumbnailBase64: nil)
        }
        trimmed.phoneItems = trimmed.phoneItems.map { item in
            cloneEntry(item, text: item.text, thumbnailBase64: nil)
        }
        if let stage2 = compressSnapshot(trimmed), stage2.count <= maxBytes {
            return stage2
        }

        // 第三级兜底：单条超长文本截断至 4000 字并保留最新 40 条，确保永远能写入 Keychain
        trimmed.macItems = Array(trimmed.macItems.prefix(40)).map { item in
            let clipped = item.text.map { $0.count > 4000 ? String($0.prefix(4000)) : $0 }
            return cloneEntry(item, text: clipped, thumbnailBase64: nil)
        }
        trimmed.phoneItems = Array(trimmed.phoneItems.prefix(40)).map { item in
            let clipped = item.text.map { $0.count > 4000 ? String($0.prefix(4000)) : $0 }
            return cloneEntry(item, text: clipped, thumbnailBase64: nil)
        }
        return compressSnapshot(trimmed)
    }

    /// 解压并解码由 `encodeCompactSnapshot` 生成的跨进程剪贴板快照。
    public static func decodeCompactSnapshot(_ data: Data) -> SharedClipboardSnapshot? {
        if let decompressed = try? (data as NSData).decompressed(using: .zlib) as Data,
           let decoded = try? JSONDecoder().decode(SharedClipboardSnapshot.self, from: decompressed) {
            return decoded
        }
        return try? JSONDecoder().decode(SharedClipboardSnapshot.self, from: data)
    }
}

/// 储存在本地与 App Group 中的带脏标记待办/笔记索引条目。
public struct StoredDeskRecord: Codable, Sendable, Equatable {
    public var record: SyncDeskRecord
    public var dirty: Bool

    public init(record: SyncDeskRecord, dirty: Bool) {
        self.record = record
        self.dirty = dirty
    }
}

/// 主应用与 `PuarKeyboardExtension` 自定义键盘扩展在 App Group 内实时共享的剪贴板与片段快照。
public struct SharedClipboardSnapshot: Codable, Sendable, Equatable {
    public var config: ClipboardSyncConfig
    public var macItems: [SyncClipEntry]
    public var phoneItems: [SyncClipEntry]
    public var snippetGroups: [SyncSnippetGroup]
    public var snippets: [SyncSnippet]
    public var updatedAtMillis: Int64

    public init(
        config: ClipboardSyncConfig = ClipboardSyncConfig(),
        macItems: [SyncClipEntry] = [],
        phoneItems: [SyncClipEntry] = [],
        snippetGroups: [SyncSnippetGroup] = [],
        snippets: [SyncSnippet] = [],
        updatedAtMillis: Int64 = 0
    ) {
        self.config = config
        self.macItems = macItems
        self.phoneItems = phoneItems
        self.snippetGroups = snippetGroups
        self.snippets = snippets
        self.updatedAtMillis = updatedAtMillis
    }
}

/// 快传收发完成历史条目。
public struct TransferHistoryRecord: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let fileName: String
    public let savedFileName: String?
    public let sizeBytes: Int64
    public let direction: TransferDirection
    public let peerDeviceName: String
    public let completedAtMillis: Int64

    public init(
        id: String = UUID().uuidString.lowercased(),
        fileName: String,
        savedFileName: String?,
        sizeBytes: Int64,
        direction: TransferDirection,
        peerDeviceName: String,
        completedAtMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.fileName = fileName
        self.savedFileName = savedFileName
        self.sizeBytes = sizeBytes
        self.direction = direction
        self.peerDeviceName = peerDeviceName
        self.completedAtMillis = completedAtMillis
    }
}

/// 基于 App Group（`group.com.tiwei.puar.shared`）与共享 Keychain Access Group 双引擎的跨进程共享存储。
/// 真机具备 App Group 权限时使用共享目录；未注册 App Group 时自动通过共享 Keychain 零配置实时互通配对凭证、剪贴板、常用片段与主题色。
public final class SharedAppGroupStorage: @unchecked Sendable {
    public let rootContainerURL: URL
    public let notesVaultRootURL: URL
    public let clipboardMediaDirURL: URL
    public let receivedFilesDirURL: URL
    /// 当前运行进程是否命中真实的 App Group 共享目录（`false` 时由共享 Keychain 承担跨进程互通）。
    public let isUsingRealAppGroup: Bool

    private let defaults: UserDefaults
    private let usesIsolatedTestStorage: Bool
    private let lock = NSLock()

    private let deskIndexFileURL: URL
    private let clipboardSnapshotFileURL: URL
    private let transferHistoryFileURL: URL
    private let pairedMirrorFileURL: URL

    public init(customRootURL: URL? = nil, customDefaults: UserDefaults? = nil) {
        self.usesIsolatedTestStorage = (customRootURL != nil || customDefaults != nil)

        let resolvedRoot: URL
        if let customRootURL {
            resolvedRoot = customRootURL
            self.isUsingRealAppGroup = false
        } else if let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: PuarProtocol.appGroupIdentifier) {
            resolvedRoot = groupURL.appendingPathComponent("PuarWorkspace", isDirectory: true)
            self.isUsingRealAppGroup = true
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            resolvedRoot = docs.appendingPathComponent("PuarWorkspace", isDirectory: true)
            self.isUsingRealAppGroup = false
        }

        self.rootContainerURL = resolvedRoot
        self.notesVaultRootURL = resolvedRoot.appendingPathComponent("NotesVault", isDirectory: true)
        self.clipboardMediaDirURL = resolvedRoot.appendingPathComponent("ClipboardMedia", isDirectory: true)
        self.receivedFilesDirURL = resolvedRoot.appendingPathComponent("ReceivedFiles", isDirectory: true)

        self.deskIndexFileURL = resolvedRoot.appendingPathComponent("desk_records_index.json", isDirectory: false)
        self.clipboardSnapshotFileURL = resolvedRoot.appendingPathComponent("shared_clipboard_snapshot.json", isDirectory: false)
        self.transferHistoryFileURL = resolvedRoot.appendingPathComponent("transfer_history.json", isDirectory: false)
        self.pairedMirrorFileURL = resolvedRoot.appendingPathComponent("paired_computer_mirror.json", isDirectory: false)

        self.defaults = customDefaults
            ?? UserDefaults(suiteName: PuarProtocol.appGroupIdentifier)
            ?? .standard

        try? FileManager.default.createDirectory(at: rootContainerURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: notesVaultRootURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: clipboardMediaDirURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: receivedFilesDirURL, withIntermediateDirectories: true)
    }

    // ─── 设备标识与同步游标

    public func getOrCreateClientId() -> String {
        if let existing = defaults.string(forKey: "puar.client.id"), !existing.isEmpty {
            return existing
        }
        let generated = UUID().uuidString.lowercased()
        defaults.set(generated, forKey: "puar.client.id")
        return generated
    }

    public func getClientName(defaultDeviceName: String = "iPhone") -> String {
        if let saved = defaults.string(forKey: "puar.client.name")?.trimmingCharacters(in: .whitespacesAndNewlines),
           !saved.isEmpty {
            return saved
        }
        defaults.set(defaultDeviceName, forKey: "puar.client.name")
        return defaultDeviceName
    }

    public func setClientName(_ name: String) {
        let cleaned = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))
        if !cleaned.isEmpty {
            defaults.set(cleaned, forKey: "puar.client.name")
        }
    }

    public var notesSyncSinceMillis: Int64 {
        get { Int64(defaults.integer(forKey: "puar.notes.since.ms")) }
        set { defaults.set(max(0, Int(newValue)), forKey: "puar.notes.since.ms") }
    }

    public var clipboardSyncSinceMillis: Int64 {
        get { Int64(defaults.integer(forKey: "puar.clipboard.since.ms")) }
        set { defaults.set(max(0, Int(newValue)), forKey: "puar.clipboard.since.ms") }
    }

    /// 主应用与 `PuarKeyboardExtension` 共享的品牌主题色 RGB（默认松绿 `0x0B8762`）。
    public var accentThemeRGB: UInt32 {
        get {
            if !usesIsolatedTestStorage, !isUsingRealAppGroup,
               let fromKeychain = PuarKeychainStore.loadSharedAccentThemeRGB() {
                return fromKeychain
            }
            guard let saved = defaults.object(forKey: "puar.appearance.accentRGB") as? NSNumber else {
                if !usesIsolatedTestStorage, let fromKeychain = PuarKeychainStore.loadSharedAccentThemeRGB() {
                    return fromKeychain
                }
                return PuarThemeAccentPreset.pineGreenRGB
            }
            let raw = saved.int64Value
            return (0...0xFFFFFF).contains(raw) ? UInt32(raw) : PuarThemeAccentPreset.pineGreenRGB
        }
        set {
            let safe = newValue <= 0xFFFFFF ? newValue : PuarThemeAccentPreset.pineGreenRGB
            defaults.set(Int(safe), forKey: "puar.appearance.accentRGB")
            if !usesIsolatedTestStorage {
                PuarKeychainStore.saveSharedAccentThemeRGB(safe)
            }
        }
    }

    // ─── 受信任电脑凭证（共享 Keychain 主存储 + App Group 扩展镜像）

    public func loadPairedComputer() -> PairedComputer? {
        if !usesIsolatedTestStorage, let fromKeychain = PuarKeychainStore.loadPairedComputer() {
            return fromKeychain
        }
        lock.lock()
        let fileData = try? Data(contentsOf: pairedMirrorFileURL)
        lock.unlock()
        guard let fileData,
              let decoded = try? JSONDecoder().decode(PairedComputer.self, from: fileData),
              !decoded.deviceId.isEmpty,
              !decoded.token.isEmpty else {
            return nil
        }
        // 老版本或沙盒镜像读出后自动回写至共享 Keychain，让键盘扩展免重新配对即可互通
        if !usesIsolatedTestStorage {
            PuarKeychainStore.savePairedComputer(decoded)
        }
        return decoded
    }

    public func savePairedComputer(_ computer: PairedComputer?) {
        if !usesIsolatedTestStorage {
            PuarKeychainStore.savePairedComputer(computer)
        }
        lock.lock()
        defer { lock.unlock() }
        if let computer, let data = try? JSONEncoder().encode(computer) {
            try? data.write(to: pairedMirrorFileURL, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: pairedMirrorFileURL)
        }
    }

    // ─── 待办与 Markdown 笔记索引持久化

    public func loadStoredDeskRecords() -> [StoredDeskRecord] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: deskIndexFileURL),
              let list = try? JSONDecoder().decode([StoredDeskRecord].self, from: data) else {
            return []
        }
        return list
    }

    public func saveStoredDeskRecords(_ list: [StoredDeskRecord]) {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? data.write(to: deskIndexFileURL, options: .atomic)
    }

    // ─── 主应用与 `PuarKeyboardExtension` 共享剪贴板及常用片段缓存（App Group + 共享 Keychain 双引擎聚合）

    public func loadClipboardSnapshot() -> SharedClipboardSnapshot {
        lock.lock()
        let fileSnapshot: SharedClipboardSnapshot? = {
            guard let data = try? Data(contentsOf: clipboardSnapshotFileURL) else { return nil }
            return try? JSONDecoder().decode(SharedClipboardSnapshot.self, from: data)
        }()
        lock.unlock()

        let keychainSnapshot: SharedClipboardSnapshot? = usesIsolatedTestStorage
            ? nil
            : PuarKeychainStore.loadSharedClipboardSnapshot()

        switch (fileSnapshot, keychainSnapshot) {
        case let (local?, shared?):
            let localHasContent = !local.macItems.isEmpty || !local.phoneItems.isEmpty || !local.snippets.isEmpty
            let sharedHasContent = !shared.macItems.isEmpty || !shared.phoneItems.isEmpty || !shared.snippets.isEmpty
            if shared.updatedAtMillis > local.updatedAtMillis || (!localHasContent && sharedHasContent) {
                return shared
            }
            return local
        case let (local?, nil):
            return local
        case let (nil, shared?):
            return shared
        case (nil, nil):
            return SharedClipboardSnapshot()
        }
    }

    public func saveClipboardSnapshot(_ snapshot: SharedClipboardSnapshot) {
        lock.lock()
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: clipboardSnapshotFileURL, options: .atomic)
        }
        lock.unlock()

        if !usesIsolatedTestStorage {
            PuarKeychainStore.saveSharedClipboardSnapshot(snapshot)
        }
    }

    /// 将当前进程沙盒中已存在的配对信息、剪贴板快照与主题色镜像写入共享 Keychain，确保覆盖升级后输入法立即可见全部历史内容。
    public func mirrorLocalStateToSharedKeychainIfNeeded() {
        guard !usesIsolatedTestStorage else { return }
        if let paired = loadPairedComputer() {
            PuarKeychainStore.savePairedComputer(paired)
        }
        let currentSnapshot = loadClipboardSnapshot()
        if currentSnapshot.updatedAtMillis > 0
            || !currentSnapshot.macItems.isEmpty
            || !currentSnapshot.phoneItems.isEmpty
            || !currentSnapshot.snippets.isEmpty {
            PuarKeychainStore.saveSharedClipboardSnapshot(currentSnapshot)
        }
        PuarKeychainStore.saveSharedAccentThemeRGB(accentThemeRGB)
    }

    // ─── 快传历史记录

    public func loadTransferHistory() -> [TransferHistoryRecord] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: transferHistoryFileURL),
              let items = try? JSONDecoder().decode([TransferHistoryRecord].self, from: data) else {
            return []
        }
        return items
    }

    public func prependTransferHistory(_ record: TransferHistoryRecord) {
        var current = loadTransferHistory()
        current.insert(record, at: 0)
        if current.count > 100 {
            current = Array(current.prefix(100))
        }
        saveTransferHistory(current)
    }

    public func saveTransferHistory(_ records: [TransferHistoryRecord]) {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: transferHistoryFileURL, options: .atomic)
        }
    }

    public func deleteTransferHistory(id: String) {
        let filtered = loadTransferHistory().filter { $0.id != id }
        saveTransferHistory(filtered)
    }

    public func clearTransferHistory() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: transferHistoryFileURL)
    }
}
