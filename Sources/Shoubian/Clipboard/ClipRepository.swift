import Foundation
import SQLite3

struct ClipItem: Identifiable, Equatable {
    let id: UUID
    let text: String
    let source: String
    let date: Date
    let name: String
    let group: String
    var thumbnail: Data? = nil
    var snippetEnabled = true
    var snippetGroupID: UUID? = nil
    var isImage: Bool { thumbnail != nil }
    var title: String {
        if !name.isEmpty { return name }
        return String(text.split(whereSeparator: \.isNewline).first ?? text[...]).prefix(160).description
    }
    var preview: String {
        let lines = text.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: \.isNewline)
        guard let first = lines.first else { return "" }
        let body = name.isEmpty || first == name ? lines.dropFirst().first : text[...]
        guard let body else { return "" }
        return body.drop(while: \.isNewline).prefix(130).split(whereSeparator: \.isNewline).joined(separator: " ")
    }
    func matches(_ q: String) -> Bool {
        ClipSearchQuery(q).match(self) != nil
    }
}

struct ClipSearchQuery {
    enum Match { case phrase, acrossFields }
    private let phrase: String
    private let words: [Substring]

    init(_ query: String) {
        phrase = query.trimmingCharacters(in: .whitespacesAndNewlines)
        words = phrase.split(whereSeparator: \.isWhitespace)
    }

    func match(_ item: ClipItem) -> Match? {
        let fields = [item.text, item.name, item.group, item.source]
        if phrase.isEmpty || fields.contains(where: { $0.localizedStandardContains(phrase) }) { return .phrase }
        guard words.count > 1, spansFields(words[...], in: fields) else { return nil }
        return .acrossFields
    }

    // 同一字段内保留原文的空格；来源、分组、名称和正文可以按任意顺序组合。
    private func spansFields(_ words: ArraySlice<Substring>, in fields: [String]) -> Bool {
        guard let first = words.first else { return true }
        for (index, field) in fields.enumerated() {
            var remaining = words
            while let next = remaining.first,
                  field.localizedStandardContains(phrase[first.startIndex..<next.endIndex]) {
                remaining = remaining.dropFirst()
            }
            if remaining.isEmpty { return true }
            guard remaining.startIndex != words.startIndex else { continue }
            var unused = fields
            unused.remove(at: index)
            if spansFields(remaining, in: unused) { return true }
        }
        return false
    }

    func results(in items: [ClipItem]) -> [ClipItem] {
        guard !phrase.isEmpty else { return items }
        var phrases = [ClipItem](), combined = [ClipItem]()
        for item in items {
            switch match(item) {
            case .phrase: phrases.append(item)
            case .acrossFields: combined.append(item)
            case nil: break
            }
        }
        return phrases + combined
    }
}

enum ClipStoreError: LocalizedError {
    case database, tooLarge, empty
    var errorDescription: String? {
        switch self {
        case .database: return "未能读写本机剪贴记录，请检查磁盘空间与文件权限。"
        case .tooLarge: return "文字超过 64 KiB，请缩短后保存。"
        case .empty: return "请输入片段内容。"
        }
    }
}

/// 数据库的读写和事务都在这条串行队列执行；测试可为临时文件建立独立的同步仓库。
final class ClipStorageQueue: @unchecked Sendable {
    private let queue = DispatchQueue(label: "shoubian.clipboard.storage")
    private let repository: ClipRepository

    init(url: URL) { repository = ClipRepository(url: url) }
    func perform(_ job: @escaping @Sendable (ClipRepository) -> Void) {
        queue.async { job(self.repository) }
    }
    func imageData(for id: UUID) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            perform { store in continuation.resume(with: Result { try store.imageData(for: id) }) }
        }
    }
    func drain() { queue.sync {} }
}

/// 同步仓库只在所属队列使用，首次写入内容时才创建数据库。
final class ClipRepository {
    static let defaultURL = URL.applicationSupportDirectory.appending(path: "Shoubian/clipboard.sqlite")
    private let url: URL
    private var db: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    init(url: URL) { self.url = url }
    deinit { if let db { sqlite3_close(db) } }

    func open(create: Bool) throws -> Bool {
        if db != nil { return true }
        let fm = FileManager.default
        if !create && !fm.fileExists(atPath: url.path) { return false }
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            throw ClipStoreError.database
        }
        db = handle
        do {
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            sqlite3_busy_timeout(handle, 1000)
            try? execute("PRAGMA cache_size = -1024")
            try execute("PRAGMA foreign_keys = ON")
            try withStatement("PRAGMA secure_delete = ON") { stmt in
                guard sqlite3_step(stmt) == SQLITE_ROW, sqlite3_column_int(stmt, 0) == 1,
                      sqlite3_step(stmt) == SQLITE_DONE else { throw ClipStoreError.database }
            }
            var shouldVacuumAfterOpen = false
            try transaction {
                var version = 0
                try withStatement("PRAGMA user_version") { stmt in
                    guard sqlite3_step(stmt) == SQLITE_ROW else { throw ClipStoreError.database }
                    version = Int(sqlite3_column_int(stmt, 0))
                }
                guard version <= 4 else { throw ClipStoreError.database }
                if version < 2 {
                    try execute("CREATE TABLE IF NOT EXISTS clips(id TEXT PRIMARY KEY, kind TEXT NOT NULL, text TEXT NOT NULL, source TEXT NOT NULL, date REAL NOT NULL, name TEXT NOT NULL, category TEXT NOT NULL)")
                    try execute("CREATE INDEX IF NOT EXISTS clips_kind_date ON clips(kind, date DESC)")
                    try execute("ALTER TABLE clips ADD COLUMN png BLOB")
                    try execute("ALTER TABLE clips ADD COLUMN thumbnail BLOB")
                    try execute("ALTER TABLE clips ADD COLUMN imageHash TEXT")
                    try execute("PRAGMA user_version = 2")
                }
                if version < 3 { try migrateSnippetGroups() }
                if version < 4 {
                    try execute("CREATE TABLE IF NOT EXISTS clip_images(id TEXT PRIMARY KEY REFERENCES clips(id) ON DELETE CASCADE, png BLOB NOT NULL)")
                    try execute("INSERT OR REPLACE INTO clip_images(id, png) SELECT id, png FROM clips WHERE png IS NOT NULL")
                    let migratedRows = Int(sqlite3_changes(db))
                    try execute("UPDATE clips SET png = NULL WHERE png IS NOT NULL")
                    try execute("PRAGMA user_version = 4")
                    shouldVacuumAfterOpen = migratedRows > 0
                }
            }
            if shouldVacuumAfterOpen || shouldCompactDatabase(minFreelistPages: 1024, requireRatio: false) {
                try? execute("VACUUM")
            }
        } catch {
            sqlite3_close(handle)
            db = nil
            throw error
        }
        return true
    }

    func withStatement(_ sql: String, values: [String] = [], _ body: (OpaquePointer) throws -> Void) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw ClipStoreError.database }
        defer { sqlite3_finalize(stmt) }
        for (index, text) in values.enumerated() {
            let code = text.withCString { sqlite3_bind_text(stmt, Int32(index + 1), $0, Int32(text.utf8.count), Self.transient) }
            guard code == SQLITE_OK else { throw ClipStoreError.database }
        }
        try body(stmt)
    }

    private func blob(_ statement: OpaquePointer, column: Int32) -> Data? {
        guard let bytes = sqlite3_column_blob(statement, column) else { return nil }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
    }

    func imageData(for id: UUID) throws -> Data {
        guard try open(create: false) else { throw ClipStoreError.database }
        var data: Data?
        try withStatement("SELECT i.png FROM clip_images i JOIN clips c ON c.id=i.id WHERE c.id=? AND c.kind='history'", values: [id.uuidString]) { stmt in
            if sqlite3_step(stmt) == SQLITE_ROW { data = blob(stmt, column: 0) }
        }
        if data == nil {
            try withStatement("SELECT png FROM clips WHERE id=? AND kind='history'", values: [id.uuidString]) { stmt in
                if sqlite3_step(stmt) == SQLITE_ROW { data = blob(stmt, column: 0) }
            }
        }
        guard let data else { throw ClipStoreError.database }
        return data
    }

    private func shouldCompactDatabase(minFreelistPages: Int, requireRatio: Bool) -> Bool {
        var freelist = 0
        var pages = 0
        try? withStatement("PRAGMA freelist_count") { stmt in
            if sqlite3_step(stmt) == SQLITE_ROW { freelist = Int(sqlite3_column_int(stmt, 0)) }
        }
        guard freelist > minFreelistPages else { return false }
        guard requireRatio else { return true }
        try? withStatement("PRAGMA page_count") { stmt in
            if sqlite3_step(stmt) == SQLITE_ROW { pages = Int(sqlite3_column_int(stmt, 0)) }
        }
        return freelist * 3 > pages
    }

    private func removeOrphanImages() throws {
        try execute("DELETE FROM clip_images WHERE id NOT IN (SELECT id FROM clips)")
    }

    func execute(_ sql: String, _ values: [String] = []) throws {
        try withStatement(sql, values: values) { stmt in
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw ClipStoreError.database }
        }
    }
    func transaction<T>(writing: Bool = true, _ body: () throws -> T) throws -> T {
        try execute(writing ? "BEGIN IMMEDIATE" : "BEGIN")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch { try? execute("ROLLBACK"); throw error }
    }

    @discardableResult
    func prune(days: Int, limit: Int, now: Date) throws -> Int {
        guard try open(create: false) else { return 0 }
        try execute("DELETE FROM clips WHERE kind='history' AND date < ?", [String(now.addingTimeInterval(-86400 * Double(max(1, days))).timeIntervalSince1970)])
        let expiredCount = Int(sqlite3_changes(db))
        try execute("DELETE FROM clips WHERE id IN (SELECT id FROM clips WHERE kind='history' ORDER BY date DESC, rowid DESC LIMIT -1 OFFSET ?)", [String(max(1, limit))])
        let overflowCount = Int(sqlite3_changes(db))
        try removeOrphanImages()
        if sqlite3_get_autocommit(db) != 0, shouldCompactDatabase(minFreelistPages: 4096, requireRatio: true) {
            try? execute("VACUUM")
        }
        return expiredCount + overflowCount
    }

    func items(snippets: Bool) throws -> [ClipItem] {
        guard try open(create: false) else { return [] }
        var result: [ClipItem] = []
        let sql = snippets ? """
            SELECT c.id,c.text,c.source,c.date,c.name,g.name,NULL,c.snippetEnabled,g.id
            FROM clips c JOIN snippet_groups g ON g.id=c.snippetGroup
            WHERE c.kind='snippet' ORDER BY g.position,g.rowid,c.snippetPosition,c.rowid
            """ : """
            SELECT id,text,source,date,name,category,thumbnail,1,NULL FROM clips
            WHERE kind='history' ORDER BY date DESC,rowid DESC
            """
        try withStatement(sql) { stmt in
            func text(_ i: Int32) -> String { clipString(stmt, i) }
            var status = sqlite3_step(stmt)
            while status == SQLITE_ROW {
                guard let id = UUID(uuidString: text(0)) else { throw ClipStoreError.database }
                result.append(ClipItem(id: id, text: text(1), source: text(2),
                                       date: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3)), name: text(4), group: text(5),
                                       thumbnail: blob(stmt, column: 6), snippetEnabled: sqlite3_column_int(stmt, 7) != 0,
                                       snippetGroupID: UUID(uuidString: text(8))))
                status = sqlite3_step(stmt)
            }
            guard status == SQLITE_DONE else { throw ClipStoreError.database }
        }
        return result
    }

    func record(_ text: String, source: String, now: Date, days: Int, limit: Int) throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf8.count <= 65536 else { return }
        try record(text: text, image: nil, source: source, now: now, days: days, limit: limit)
    }

    func record(_ image: ClipImage, source: String, now: Date, days: Int, limit: Int) throws {
        try record(text: "", image: image, source: source, now: now, days: days, limit: limit)
    }

    private func record(text: String, image: ClipImage?, source: String, now: Date, days: Int, limit: Int) throws {
        _ = try open(create: true)
        try transaction {
            // 只合并连续复制的相同内容，重启后也遵循相同规则。
            let match = image == nil ? "imageHash IS NULL AND text=?" : "imageHash=?"
            var duplicate: String?
            try withStatement("SELECT id FROM (SELECT id,text,imageHash FROM clips WHERE kind='history' ORDER BY date DESC,rowid DESC LIMIT 1) WHERE " + match,
                              values: [image?.digest ?? text]) { stmt in
                let status = sqlite3_step(stmt)
                if status == SQLITE_ROW { duplicate = String(cString: sqlite3_column_text(stmt, 0)) }
                else if status != SQLITE_DONE { throw ClipStoreError.database }
            }
            let date = String(now.timeIntervalSince1970)
            if let duplicate {
                try execute("UPDATE clips SET date=?, source=? WHERE id=?", [date, source, duplicate])
            } else {
                let recordID = UUID().uuidString
                let sql = "INSERT INTO clips(id,kind,text,source,date,name,category,imageHash,png,thumbnail) VALUES(?,'history',?,?,?,?,'',?,NULL,?)"
                try withStatement(sql, values: [recordID, text, source, date, image?.title ?? ""]) { stmt in
                    if let image {
                        guard sqlite3_bind_text(stmt, 6, image.digest, -1, Self.transient) == SQLITE_OK else { throw ClipStoreError.database }
                        let status = image.thumbnail.withUnsafeBytes {
                            sqlite3_bind_blob(stmt, 7, $0.baseAddress, Int32(image.thumbnail.count), Self.transient)
                        }
                        guard status == SQLITE_OK else { throw ClipStoreError.database }
                    }
                    guard sqlite3_step(stmt) == SQLITE_DONE else { throw ClipStoreError.database }
                }
                if let image {
                    try withStatement("INSERT OR REPLACE INTO clip_images(id, png) VALUES(?, ?)", values: [recordID]) { stmt in
                        let status = image.png.withUnsafeBytes {
                            sqlite3_bind_blob(stmt, 2, $0.baseAddress, Int32(image.png.count), Self.transient)
                        }
                        guard status == SQLITE_OK else { throw ClipStoreError.database }
                        guard sqlite3_step(stmt) == SQLITE_DONE else { throw ClipStoreError.database }
                    }
                }
            }
            try prune(days: days, limit: limit, now: now)
            if image != nil {
                try execute("""
                    DELETE FROM clips WHERE id IN (
                        SELECT id FROM (
                            SELECT c.id, SUM(COALESCE(length(i.png), length(c.png), 0)) OVER (ORDER BY c.date DESC, c.rowid DESC) AS bytes
                            FROM clips c LEFT JOIN clip_images i ON i.id = c.id
                            WHERE c.kind='history' AND c.imageHash IS NOT NULL
                        ) WHERE bytes > CAST(? AS INTEGER)
                    )
                    """, [String(ClipImage.historyBytes)])
                try removeOrphanImages()
            }
        }
    }

    func removeSnippet(_ id: UUID) throws {
        if try open(create: false) { try execute("DELETE FROM clips WHERE id=? AND kind='snippet'", [id.uuidString]) }
    }
    /// 将指定历史记录的更新时间刷新为最新，使其排在剪贴板历史列表最前面。
    func promoteHistory(_ id: UUID, now: Date = Date()) throws {
        guard try open(create: false) else { return }
        try transaction {
            var latest = now.timeIntervalSince1970
            try withStatement("SELECT MAX(date) FROM clips WHERE kind='history'") { stmt in
                if sqlite3_step(stmt) == SQLITE_ROW, sqlite3_column_type(stmt, 0) != SQLITE_NULL {
                    let maxDate = sqlite3_column_double(stmt, 0)
                    if maxDate >= latest { latest = maxDate + 0.001 }
                }
            }
            try execute("UPDATE clips SET date=? WHERE id=? AND kind='history'", [String(latest), id.uuidString])
        }
    }
    func deleteHistory(_ id: UUID) throws {
        try clearHistory(recordIDs: [id])
    }
    func clearHistory(recordIDs: [UUID]) throws {
        guard !recordIDs.isEmpty, try open(create: false) else { return }
        let placeholders = Array(repeating: "?", count: recordIDs.count).joined(separator: ",")
        try execute("DELETE FROM clips WHERE kind='history' AND id IN (\(placeholders))", recordIDs.map(\.uuidString))
        try removeOrphanImages()
    }
    func clearHistory() throws {
        if try open(create: false) {
            try execute("DELETE FROM clips WHERE kind='history'")
            try removeOrphanImages()
        }
    }
}

enum ClipCapturePolicy {
    static let sensitiveTypes: Set<String> = ["org.nspasteboard.transienttype", "org.nspasteboard.concealedtype",
        "org.nspasteboard.autogeneratedtype", "com.agilebits.onepassword", "de.petermaurer.transientpasteboardtype",
        "com.typeit4me.clipping", "pasteboard generator type", "com.apple.is-remote-clipboard"]
    static let passwordManagers: Set<String> = ["com.apple.passwords", "com.1password.1password", "com.agilebits.onepassword7",
                                                "com.bitwarden.desktop", "org.keepassxc.keepassxc"]
    static func customExclusions(in value: String) -> [String] {
        var seen = passwordManagers
        return value.split(whereSeparator: { $0.isWhitespace || $0 == "," })
            .map(String.init).filter { seen.insert($0.lowercased()).inserted }
    }
    static func permits(types: [String], reportedSource: String?, frontApp: String?, exclusions: Set<String>, secureInput: Bool) -> Bool {
        guard !secureInput, !types.contains(where: { sensitiveTypes.contains($0.lowercased()) }) else { return false }
        return ![reportedSource, frontApp].compactMap { $0?.lowercased() }.contains {
            passwordManagers.contains($0) || exclusions.contains($0)
        }
    }
}
