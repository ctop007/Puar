import Foundation
import SQLite3

/// 待办优先级档位：1档最高，2档居中，3档较低，0 为未设置。
enum TodoPriority: Int, Codable, CaseIterable, Hashable, Identifiable {
    case none = 0
    case high = 1
    case medium = 2
    case low = 3

    var id: Int { rawValue }

    /// 具备颜色梯度的 1-3 档优先级（按优先级从高到低排列）。
    static let levels: [TodoPriority] = [.high, .medium, .low]

    /// 排序权重：1档优先，未设置排在最后。
    var sortRank: Int {
        switch self {
        case .high: 1
        case .medium: 2
        case .low: 3
        case .none: 4
        }
    }

    var title: String {
        switch self {
        case .high: "1档 · 高优先级"
        case .medium: "2档 · 中优先级"
        case .low: "3档 · 低优先级"
        case .none: "无优先级"
        }
    }

    var shortLabel: String {
        switch self {
        case .high: "1档"
        case .medium: "2档"
        case .low: "3档"
        case .none: "无"
        }
    }

    var levelName: String {
        switch self {
        case .high: "高"
        case .medium: "中"
        case .low: "低"
        case .none: "普通"
        }
    }
}

/// 批量重排待办时写入数据库的单项变更。
struct TodoReorderPatch {
    let id: UUID
    let expectedRevision: Date
    let priority: TodoPriority
    let sortOrder: Double
    /// 非空时同步更新计划时间；外层为 nil 表示保持原计划时间不变。
    let scheduledUpdate: Date??
}

struct DeskItem: Identifiable, Codable, Hashable {
    enum Kind: String, Codable { case todo, note }
    var id = UUID()
    var kind: Kind
    var title: String
    var body = ""
    var created = Date()
    var updated = Date()
    var completed: Date?
    var pinned = false
    var scheduled: Date?
    var tags: [String] = []
    var noteIDs: [UUID] = []
    /// 待办优先级（1-3 档或无优先级）。
    var priority: TodoPriority = .none
    /// 手动拖动排序权重（同优先级内升序排列，未设置时按时间排序并位于已手动排序项之前）。
    var sortOrder: Double?
    // 阅读或编辑时按需载入图片，列表不持有图片数据。
    var images: [String: Data]?

    /// 统一待办排序规则：优先按优先级（1档 -> 2档 -> 3档 -> 无），同档内按手动排序权重，再按计划时间与更新时间。
    static func compareTodos(_ a: DeskItem, _ b: DeskItem) -> Bool {
        if a.priority.sortRank != b.priority.sortRank {
            return a.priority.sortRank < b.priority.sortRank
        }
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
        // 同档位的未安排项统一排在有计划的任务之后，避免三条任务互相排在对方前面。
        switch (a.scheduled, b.scheduled) {
        case let (lhs?, rhs?) where lhs != rhs: return lhs < rhs
        case (_?, nil): return true
        case (nil, _?): return false
        default: break
        }
        return (a.updated, a.id.uuidString) > (b.updated, b.id.uuidString)
    }
}

extension DeskItem {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        kind = try values.decode(Kind.self, forKey: .kind)
        title = try values.decode(String.self, forKey: .title)
        body = try values.decode(String.self, forKey: .body)
        created = try values.decode(Date.self, forKey: .created)
        updated = try values.decode(Date.self, forKey: .updated)
        completed = try values.decodeIfPresent(Date.self, forKey: .completed)
        pinned = try values.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        scheduled = try values.decodeIfPresent(Date.self, forKey: .scheduled)
        tags = try values.decodeIfPresent([String].self, forKey: .tags) ?? []
        noteIDs = try values.decodeIfPresent([UUID].self, forKey: .noteIDs) ?? []
        priority = try values.decodeIfPresent(TodoPriority.self, forKey: .priority) ?? .none
        sortOrder = try values.decodeIfPresent(Double.self, forKey: .sortOrder)
        images = try values.decodeIfPresent([String: Data].self, forKey: .images)
    }
}

struct DeskArchive: Codable {
    var version = 1
    var items: [DeskItem]
    func checked() throws -> [DeskItem] {
        guard (1...2).contains(version), Set(items.map(\.id)).count == items.count,
              items.allSatisfy({ !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && ($0.kind == .todo || $0.completed == nil) })
        else { throw DeskError("文件版本或记录格式不受支持。") }
        return items
    }
}

struct DeskError: LocalizedError {
    var errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

struct DeskRevisionConflict: LocalizedError {
    var errorDescription: String? { "这条记录已在别处更改或删除。" }
}

enum DeskConflict: String, CaseIterable, Identifiable {
    case skip = "保留本机记录", merge = "采用较新记录", copy = "保留两份"
    var id: Self { self }
}

struct DeskImportEntry: Identifiable, Equatable {
    let item: DeskItem
    let local: [DeskItem]
    let mergeTarget: DeskItem?
    var id: UUID { item.id }

    fileprivate struct Name: Hashable {
        let kind: DeskItem.Kind
        let title: String
        init(_ item: DeskItem) {
            kind = item.kind
            title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                .precomposedStringWithCanonicalMapping.lowercased()
        }
    }
}

final class OrganizerStore {
    private var db: OpaquePointer?
    private let databaseURL: URL
    init(url: URL) throws {
        databaseURL = url.standardizedFileURL.resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(db)
            db = nil
            throw DeskError("无法打开本地资料，请检查目录权限。")
        }
        sqlite3_busy_timeout(db, 2000)
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &s, nil) == SQLITE_OK else { throw failure }
        let supported = sqlite3_step(s) == SQLITE_ROW && sqlite3_column_int(s, 0) <= 2
        sqlite3_finalize(s)
        guard supported else { throw DeskError("资料版本较新，请使用新版 Puar 打开。") }
        try execute("CREATE TABLE IF NOT EXISTS records (id TEXT PRIMARY KEY, payload BLOB NOT NULL); CREATE TABLE IF NOT EXISTS pictures (id TEXT PRIMARY KEY, payload BLOB NOT NULL); PRAGMA user_version=2;")
    }
    deinit { sqlite3_close(db) }
    private var failure: DeskError { DeskError("本地资料读写失败，请检查剩余空间和访问权限。") }
    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure }
    }
    func items(includeImages: Bool = true, id: UUID? = nil) throws -> [DeskItem] {
        var statement: OpaquePointer?
        let sql = id == nil ? "SELECT payload FROM records" : "SELECT payload FROM records WHERE id=?"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw failure }
        defer { sqlite3_finalize(statement) }
        if let id {
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_bind_text(statement, 1, id.uuidString, -1, transient) == SQLITE_OK else { throw failure }
        }
        var result = [DeskItem]()
        var seen = Set<UUID>()
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 0) else { throw failure }
            let payload = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
            var item = try JSONDecoder().decode(DeskItem.self, from: payload)
            guard seen.insert(item.id).inserted else { throw failure }
            if includeImages { item.images = try pictures(for: item.id) }
            result.append(item)
        }
        return result.sorted { ($0.updated, $0.id.uuidString) > ($1.updated, $1.id.uuidString) }
    }
    private func write(_ sql: String, _ id: UUID, data: Data? = nil) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw failure }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(statement, 1, id.uuidString, -1, transient) == SQLITE_OK else { throw failure }
        if let data {
            let status = data.withUnsafeBytes { sqlite3_bind_blob64(statement, 2, $0.baseAddress, UInt64($0.count), transient) }
            guard status == SQLITE_OK else { throw failure }
        }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw failure }
    }
    func pictures(for id: UUID) throws -> [String: Data]? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT payload FROM pictures WHERE id=?", -1, &statement, nil) == SQLITE_OK else { throw failure }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(statement, 1, id.uuidString, -1, transient) == SQLITE_OK else { throw failure }
        switch sqlite3_step(statement) {
        case SQLITE_DONE: return nil
        case SQLITE_ROW:
            guard let bytes = sqlite3_column_blob(statement, 0) else { throw failure }
            return try JSONDecoder().decode([String: Data].self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0))))
        default: throw failure
        }
    }

    private func transaction<T>(_ action: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try action()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func writeItem(_ item: DeskItem) throws {
        guard !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DeskError("请先填写标题。") }
        if !item.noteIDs.isEmpty {
            let valid = try item.noteIDs.allSatisfy { try items(includeImages: false, id: $0).first?.kind == .note }
            guard item.kind == .todo, valid else {
                throw DeskError("关联的笔记已变化，请重新选择。")
            }
        }
        var metadata = item
        metadata.images = nil
        try write("INSERT OR REPLACE INTO records(id, payload) VALUES (?, ?)", item.id, data: JSONEncoder().encode(metadata))
        if let images = item.images, !images.isEmpty {
            try write("INSERT OR REPLACE INTO pictures(id, payload) VALUES (?, ?)", item.id, data: JSONEncoder().encode(images))
        } else {
            try write("DELETE FROM pictures WHERE id=?", item.id)
        }
    }

    func save(_ item: DeskItem) throws { try transaction { try writeItem(item) } }

    /// 在单个事务内批量更新待办的优先级与排序权重，仅改写 records 表，避免误删图片附件。
    func reorderTodos(_ patches: [TodoReorderPatch]) throws {
        guard !patches.isEmpty else { return }
        try transaction {
            let now = Date()
            let encoder = JSONEncoder()
            for patch in patches {
                guard var record = try items(includeImages: false, id: patch.id).first,
                      record.kind == .todo, record.completed == nil, record.updated == patch.expectedRevision
                else { throw DeskRevisionConflict() }
                var changed = false
                if record.priority != patch.priority {
                    record.priority = patch.priority
                    changed = true
                }
                if record.sortOrder != patch.sortOrder {
                    record.sortOrder = patch.sortOrder
                    changed = true
                }
                if let scheduledUpdate = patch.scheduledUpdate, record.scheduled != scheduledUpdate {
                    record.scheduled = scheduledUpdate
                    changed = true
                }
                guard changed else { continue }
                record.updated = now
                record.images = nil
                try write("INSERT OR REPLACE INTO records(id, payload) VALUES (?, ?)", record.id, data: encoder.encode(record))
            }
        }
    }

    private func deleteItem(_ id: UUID) throws {
        try write("DELETE FROM records WHERE id=?", id)
        try write("DELETE FROM pictures WHERE id=?", id)
        for var task in try items(includeImages: false) where task.noteIDs.contains(id) {
            task.noteIDs.removeAll { $0 == id }
            task.updated = Date()
            task.images = try pictures(for: task.id)
            try writeItem(task)
        }
    }

    func remove(_ id: UUID) throws { try transaction { try deleteItem(id) } }
    // 在同一把锁内核对磁盘版本并写入，避免导入操作
    // 或其他应用实例在检查与保存之间改写记录。
    private func withRevision(of id: UUID, expected: Date?, change: () throws -> Void) throws {
        try transaction {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT payload FROM records WHERE id=?", -1, &statement, nil) == SQLITE_OK else { throw failure }
            let current: Date?
            do {
                defer { sqlite3_finalize(statement) }
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                guard sqlite3_bind_text(statement, 1, id.uuidString, -1, transient) == SQLITE_OK else { throw failure }
                switch sqlite3_step(statement) {
                case SQLITE_DONE: current = nil
                case SQLITE_ROW:
                    guard let bytes = sqlite3_column_blob(statement, 0) else { throw failure }
                    let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
                    current = try JSONDecoder().decode(DeskItem.self, from: data).updated
                default: throw failure
                }
            }
            guard current == expected else { throw DeskRevisionConflict() }
            try change()
        }
    }
    func createLinkedNote(_ note: DeskItem, for task: DeskItem) throws {
        try withRevision(of: task.id, expected: task.updated) {
            var linked = task
            linked.noteIDs.append(note.id)
            linked.updated = Date()
            try writeItem(note)
            try writeItem(linked)
        }
    }
    func save(_ item: DeskItem, replacing revision: Date?) throws {
        try withRevision(of: item.id, expected: revision) { try writeItem(item) }
    }
    func remove(_ item: DeskItem) throws {
        try withRevision(of: item.id, expected: item.updated) { try deleteItem(item.id) }
    }
    func export(to url: URL, markdown: Bool, noteID: UUID? = nil) throws {
        let destination = url.standardizedFileURL.resolvingSymlinksInPath().path
        guard !["", "-wal", "-shm", "-journal"].contains(where: { databaseURL.path + $0 == destination }) else {
            throw DeskError("请选择本地资料库之外的导出文件。")
        }
        let records = try items(id: noteID)
        if noteID != nil && records.isEmpty { throw DeskError("笔记已删除。") }
        if markdown, noteID != nil, let note = records.first { return try DeskMarkdown.exportNote(note, to: url) }
        let bytes: Data
        if markdown {
            let content = records.map { item in
                let prefix = item.kind == .note ? "## " : (item.completed == nil ? "- [ ] " : "- [x] ")
                return prefix + item.title + "\n" + (item.kind == .note ? "\n" : "") + DeskMarkdown.portableBody(item)
            }.joined(separator: "\n\n")
            bytes = Data(content.utf8)
        } else {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            bytes = try encoder.encode(DeskArchive(version: 2, items: records))
        }
        try bytes.write(to: url, options: .atomic)
    }
    func preview(_ archive: DeskArchive) throws -> [DeskImportEntry] {
        let incoming = try archive.checked()
        let current = try items()
        let byID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        let byName = Dictionary(grouping: current, by: DeskImportEntry.Name.init)
        let fileNames = Dictionary(grouping: incoming, by: DeskImportEntry.Name.init)
        let fileIDs = Set(incoming.map(\.id))
        return incoming.map { item in
            let key = DeskImportEntry.Name(item)
            let sameName = byName[key] ?? []
            let exact = byID[item.id]
            let candidates = exact.map { current in [current] + sameName.filter { $0.id != current.id } } ?? sameName
            // 更名后仍优先按标识精确匹配。仅按名称合并时，本地和导入文件中各须有唯一候选，
            // 且本地候选的标识不能被另一条待导入记录占用。
            let unique = sameName.count == 1 && fileNames[key]?.count == 1 && !fileIDs.contains(sameName[0].id)
            let target = exact ?? (unique ? sameName[0] : nil)
            return DeskImportEntry(item: item, local: candidates, mergeTarget: target?.kind == item.kind ? target : nil)
        }
    }
    @discardableResult func apply(_ archive: DeskArchive, conflict: DeskConflict,
                                  reviewed: [DeskImportEntry]? = nil) throws -> Int {
        try transaction {
            let entries = try preview(archive)
            if let reviewed, entries != reviewed { throw DeskError("待办或笔记已变化，请重新核对后导入。") }
            var mapped = [UUID: UUID]()
            var writes = [DeskItem]()
            // 复制待办前先确定它所引用的笔记标识。
            let ordered = entries.filter { $0.item.kind == .note } + entries.filter { $0.item.kind == .todo }
            for entry in ordered {
                var item = entry.item
                item.noteIDs = item.noteIDs.map { mapped[$0] ?? $0 }
                if !entry.local.isEmpty {
                    switch conflict {
                    case .skip:
                        if let target = entry.mergeTarget { mapped[item.id] = target.id }
                        continue
                    case .merge:
                        guard let old = entry.mergeTarget else { continue }
                        mapped[item.id] = old.id
                        guard old.updated < item.updated else { continue }
                        item.id = old.id
                    case .copy:
                        if let kept = entry.local.first(where: { candidate in
                            guard candidate.id != item.id else { return false }
                            var copy = candidate
                            copy.id = item.id
                            return copy == item
                        }) {
                            mapped[item.id] = kept.id
                            continue
                        }
                        if entry.local.count > 1 && entry.local.contains(item) {
                            mapped[item.id] = item.id
                            continue
                        }
                        if entry.local.contains(where: { $0.id == item.id }) { item.id = UUID() }
                    }
                }
                mapped[entry.id] = item.id
                writes.append(item)
            }
            let notes = Set(try items(includeImages: false).filter { $0.kind == .note }.map(\.id))
                .union(writes.filter { $0.kind == .note }.map(\.id))
            for var item in writes {
                var seen = Set<UUID>()
                item.noteIDs = item.noteIDs.filter { notes.contains($0) && seen.insert($0).inserted }
                try writeItem(item)
            }
            return writes.count
        }
    }
}

func splitTodoDraft(_ text: String) -> DeskItem {
    let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
    let parts = normalized.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
    return DeskItem(kind: .todo, title: parts.first.map(String.init) ?? "", body: parts.dropFirst().first.map(String.init) ?? "")
}
