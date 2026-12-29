import Foundation
import Security

/// iOS Keychain 安全凭证存取工具（主应用与共享访问组安全读写受信任电脑访问令牌）。
public enum PuarKeychainStore {
    private static let serviceName = "com.tiwei.puar.mobile.pairing"
    private static let accountPairedComputer = "paired_computer_v2"

    public static func savePairedComputer(_ computer: PairedComputer?) {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: accountPairedComputer
        ]
        SecItemDelete(baseQuery as CFDictionary)
        guard let computer, let encoded = try? JSONEncoder().encode(computer) else {
            return
        }
        var attributes = baseQuery
        attributes[kSecValueData as String] = encoded
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        _ = SecItemAdd(attributes as CFDictionary, nil)
    }

    public static func loadPairedComputer() -> PairedComputer? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: accountPairedComputer,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let decoded = try? JSONDecoder().decode(PairedComputer.self, from: data),
              !decoded.deviceId.isEmpty,
              !decoded.token.isEmpty else {
            return nil
        }
        return decoded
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

/// 基于 App Group（`group.com.tiwei.puar.shared`，在未配置签名的模拟器或单元测试环境下自动优雅回退到沙盒目录）的跨进程共享存储。
public final class SharedAppGroupStorage: @unchecked Sendable {
    public let rootContainerURL: URL
    public let notesVaultRootURL: URL
    public let clipboardMediaDirURL: URL
    public let receivedFilesDirURL: URL

    private let defaults: UserDefaults
    private let lock = NSLock()

    private let deskIndexFileURL: URL
    private let clipboardSnapshotFileURL: URL
    private let transferHistoryFileURL: URL
    private let pairedMirrorFileURL: URL

    public init(customRootURL: URL? = nil, customDefaults: UserDefaults? = nil) {
        let resolvedRoot: URL
        if let customRootURL {
            resolvedRoot = customRootURL
        } else if let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: PuarProtocol.appGroupIdentifier) {
            resolvedRoot = groupURL.appendingPathComponent("PuarWorkspace", isDirectory: true)
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            resolvedRoot = docs.appendingPathComponent("PuarWorkspace", isDirectory: true)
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
            guard let saved = defaults.object(forKey: "puar.appearance.accentRGB") as? NSNumber else {
                return PuarThemeAccentPreset.pineGreenRGB
            }
            let raw = saved.int64Value
            return (0...0xFFFFFF).contains(raw) ? UInt32(raw) : PuarThemeAccentPreset.pineGreenRGB
        }
        set {
            let safe = newValue <= 0xFFFFFF ? newValue : PuarThemeAccentPreset.pineGreenRGB
            defaults.set(Int(safe), forKey: "puar.appearance.accentRGB")
        }
    }

    // ─── 受信任电脑凭证（Keychain 主存储 + App Group 扩展镜像）

    public func loadPairedComputer() -> PairedComputer? {
        if let fromKeychain = PuarKeychainStore.loadPairedComputer() {
            return fromKeychain
        }
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: pairedMirrorFileURL) else { return nil }
        return try? JSONDecoder().decode(PairedComputer.self, from: data)
    }

    public func savePairedComputer(_ computer: PairedComputer?) {
        PuarKeychainStore.savePairedComputer(computer)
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

    // ─── 主应用与 `PuarKeyboardExtension` 共享剪贴板及常用片段缓存

    public func loadClipboardSnapshot() -> SharedClipboardSnapshot {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: clipboardSnapshotFileURL),
              let snapshot = try? JSONDecoder().decode(SharedClipboardSnapshot.self, from: data) else {
            return SharedClipboardSnapshot()
        }
        return snapshot
    }

    public func saveClipboardSnapshot(_ snapshot: SharedClipboardSnapshot) {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: clipboardSnapshotFileURL, options: .atomic)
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
