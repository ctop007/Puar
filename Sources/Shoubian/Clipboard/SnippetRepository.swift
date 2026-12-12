import Foundation
import SQLite3

enum SnippetOrder {
    case groups
    case snippets(in: UUID)
}

struct SnippetImportResult: Equatable {
    var addedGroups = 0
    var addedSnippets = 0
    var existingSnippets = 0

    var message: String {
        var text = "新增 \(addedGroups) 个分组、\(addedSnippets) 条片段"
        if existingSnippets > 0 { text += "，已跳过 \(existingSnippets) 条已有片段" }
        return text + "。"
    }
}

extension ClipRepository {
    private func readRows<T>(_ sql: String, _ values: [String] = [],
                             map: (OpaquePointer) throws -> T) throws -> [T] {
        var rows: [T] = []
        try withStatement(sql, values: values) { stmt in
            var status = sqlite3_step(stmt)
            while status == SQLITE_ROW {
                rows.append(try map(stmt))
                status = sqlite3_step(stmt)
            }
            guard status == SQLITE_DONE else { throw ClipStoreError.database }
        }
        return rows
    }

    private func firstString(_ sql: String, _ values: [String]) throws -> String? {
        try readRows(sql, values) { clipString($0, 0) }.first
    }

    func migrateSnippetGroups() throws {
        try execute("CREATE TABLE snippet_groups(id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL UNIQUE, position INTEGER NOT NULL, enabled INTEGER NOT NULL)")
        try execute("CREATE TABLE snippet_group_aliases(id TEXT PRIMARY KEY NOT NULL, groupID TEXT NOT NULL REFERENCES snippet_groups(id) ON DELETE CASCADE)")
        try execute("ALTER TABLE clips ADD COLUMN snippetGroup TEXT REFERENCES snippet_groups(id)")
        try execute("ALTER TABLE clips ADD COLUMN snippetPosition INTEGER NOT NULL DEFAULT 0")
        try execute("ALTER TABLE clips ADD COLUMN snippetEnabled INTEGER NOT NULL DEFAULT 1")
        try execute("UPDATE clips SET category='常用' WHERE kind='snippet' AND category=''")
        let names = try readRows("SELECT DISTINCT category FROM clips WHERE kind='snippet' ORDER BY category") { clipString($0, 0) }
        for name in names.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            try insertGroup(id: UUID(), name: name, enabled: true)
        }
        // 保留各分组内原有的“最新优先”排序，包括时间相同的条目。
        try execute("""
            WITH ranked AS MATERIALIZED (
                SELECT rowid AS rid, row_number() OVER (PARTITION BY category ORDER BY date DESC,rowid DESC)-1 AS pos
                FROM clips WHERE kind='snippet'
            )
            UPDATE clips SET snippetPosition=(SELECT pos FROM ranked WHERE rid=clips.rowid),
                snippetGroup=(SELECT id FROM snippet_groups WHERE name=clips.category),category=''
            WHERE kind='snippet'
            """)
        try execute("CREATE INDEX clips_snippet_order ON clips(snippetGroup,snippetPosition) WHERE kind='snippet'")
        try execute("PRAGMA user_version = 3")
    }

    func snippetLibrary() throws -> SnippetLibrary {
        guard try open(create: false) else { return SnippetLibrary() }
        return try transaction(writing: false) { try readSnippetLibrary() }
    }

    private func readSnippetLibrary() throws -> SnippetLibrary {
        let groups = try readRows("SELECT id,name,enabled FROM snippet_groups ORDER BY position,rowid") { stmt in
            guard let id = UUID(uuidString: clipString(stmt, 0)) else { throw ClipStoreError.database }
            return SnippetGroup(id: id, name: clipString(stmt, 1), enabled: sqlite3_column_int(stmt, 2) != 0)
        }
        return SnippetLibrary(groups: groups, items: try items(snippets: true))
    }

    func snippetArchive() throws -> SnippetArchive {
        guard try open(create: false) else { return SnippetArchive(groups: []) }
        return try transaction(writing: false) {
            let library = try readSnippetLibrary()
            let members = Dictionary(grouping: library.items, by: \.snippetGroupID)
            let aliasRows = try readRows("SELECT groupID,id FROM snippet_group_aliases ORDER BY id") { stmt in
                (group: clipString(stmt, 0), alias: clipString(stmt, 1))
            }
            let aliases = Dictionary(grouping: aliasRows, by: \.group)
            return SnippetArchive(groups: library.groups.map { group in
                let entries = members[group.id, default: []].map {
                    SnippetArchive.Entry(id: $0.id, name: $0.name, text: $0.text, enabled: $0.snippetEnabled,
                                         createdAt: $0.date.timeIntervalSince1970)
                }
                return .init(id: group.id, name: group.name, enabled: group.enabled, snippets: entries,
                             aliases: aliases[group.id.uuidString]?.compactMap { UUID(uuidString: $0.alias) })
            })
        }
    }

    private func insertGroup(id: UUID, name: String, enabled: Bool) throws {
        try execute("""
            INSERT INTO snippet_groups(id,name,position,enabled)
            SELECT ?,?,COALESCE(MAX(position),-1)+1,? FROM snippet_groups
            """, [id.uuidString, name, enabled ? "1" : "0"])
    }

    private func namedGroup(_ name: String) throws -> UUID? {
        try firstString("SELECT id FROM snippet_groups WHERE name=?", [name]).flatMap(UUID.init(uuidString:))
    }

    private func ensureGroup(named name: String) throws -> UUID {
        if let id = try namedGroup(name) { return id }
        let id = UUID()
        try insertGroup(id: id, name: name, enabled: true)
        return id
    }

    @discardableResult
    func createSnippetGroup(_ name: String) throws -> UUID {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw SnippetError.emptyGroup }
        _ = try open(create: true)
        return try transaction {
            guard try namedGroup(name) == nil else { throw SnippetError.duplicateGroup }
            return try ensureGroup(named: name)
        }
    }

    func renameSnippetGroup(_ id: UUID, to name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw SnippetError.emptyGroup }
        guard try open(create: false) else { throw SnippetError.missingItem }
        try transaction {
            try requireGroup(id)
            if let existing = try namedGroup(name), existing != id { throw SnippetError.duplicateGroup }
            try execute("UPDATE snippet_groups SET name=? WHERE id=?", [name, id.uuidString])
        }
    }

    private func requireGroup(_ id: UUID) throws {
        guard try firstString("SELECT id FROM snippet_groups WHERE id=?", [id.uuidString]) != nil
        else { throw SnippetError.missingItem }
    }

    private func insertSnippet(_ item: SnippetArchive.Entry, into group: UUID) throws {
        try execute("""
            INSERT INTO clips(id,kind,text,source,date,name,category,snippetGroup,snippetPosition,snippetEnabled)
            SELECT ?,'snippet',?,'',?,?,'',?,COALESCE(MAX(snippetPosition),-1)+1,?
            FROM clips WHERE kind='snippet' AND snippetGroup=?
            """, [item.id.uuidString, item.text, String(item.createdAt ?? Date().timeIntervalSince1970),
                  item.name, group.uuidString, item.enabled ? "1" : "0", group.uuidString])
    }

    @discardableResult
    func saveSnippet(id: UUID? = nil, text: String, name: String, group: String, replacing original: ClipItem? = nil) throws -> UUID {
        try SnippetArchive.validate(text: text)
        _ = try open(create: true)
        return try transaction {
            if let original {
                guard id == original.id else { throw SnippetError.changed }
                try checkSnippet(original)
            }
            let trimmed = group.trimmingCharacters(in: .whitespacesAndNewlines)
            let target = try ensureGroup(named: trimmed.isEmpty ? "常用" : trimmed)
            let id = id ?? UUID()
            if let kind = try firstString("SELECT kind FROM clips WHERE id=?", [id.uuidString]) {
                guard kind == "snippet" else { throw SnippetError.invalidFile }
                try moveSnippetRow(id, to: target)
                try execute("UPDATE clips SET text=?,name=? WHERE id=? AND kind='snippet'", [text, name, id.uuidString])
            } else {
                try insertSnippet(.init(id: id, name: name, text: text, enabled: true), into: target)
            }
            return id
        }
    }

    // 在写事务中核对编辑器打开时的正文和分组，允许并发排序与调整显示状态。
    private func checkSnippet(_ original: ClipItem) throws {
        guard let group = original.snippetGroupID,
              try firstString("""
                SELECT c.id FROM clips c JOIN snippet_groups g ON c.snippetGroup=g.id
                WHERE c.kind='snippet' AND c.id=? AND c.text=? AND c.name=? AND g.id=? AND g.name=?
                """, [original.id.uuidString, original.text, original.name, group.uuidString, original.group]) != nil
        else { throw SnippetError.changed }
    }

    func removeSnippet(_ original: ClipItem) throws {
        guard try open(create: false) else { throw SnippetError.changed }
        try transaction {
            try checkSnippet(original)
            try removeSnippet(original.id)
        }
    }

    private func moveSnippetRow(_ id: UUID, to group: UUID) throws {
        try execute("""
            UPDATE clips SET snippetPosition=(SELECT COALESCE(MAX(snippetPosition),-1)+1
                FROM clips WHERE kind='snippet' AND snippetGroup=?),snippetGroup=?
            WHERE id=? AND kind='snippet' AND snippetGroup<>?
            """, [group.uuidString, group.uuidString, id.uuidString, group.uuidString])
    }

    func moveSnippet(_ id: UUID, to group: UUID) throws {
        guard try open(create: false) else { throw SnippetError.missingItem }
        try transaction {
            try requireGroup(group)
            try moveSnippetRow(id, to: group)
        }
    }

    func deleteSnippetGroup(_ group: SnippetGroup) throws {
        guard try open(create: false) else { return }
        try transaction {
            // 应用已确认的迁移目标前，先核对当前显示的分组名称。
            guard try firstString("SELECT name FROM snippet_groups WHERE id=?", [group.id.uuidString]) == group.name
            else { throw SnippetError.missingItem }
            let members = try orderedEntries(in: .snippets(in: group.id))
            if !members.isEmpty {
                let target = try ensureGroup(named: group.removalDestination)
                for member in members { try moveSnippetRow(member.id, to: target) }
            }
            try execute("DELETE FROM snippet_groups WHERE id=?", [group.id.uuidString])
        }
    }

    func setSnippetEnabled(_ enabled: Bool, id: UUID, group: Bool) throws {
        guard try open(create: false) else { throw SnippetError.missingItem }
        let sql = group ? "UPDATE snippet_groups SET enabled=? WHERE id=?" :
            "UPDATE clips SET snippetEnabled=? WHERE id=? AND kind='snippet'"
        try execute(sql, [enabled ? "1" : "0", id.uuidString])
    }

    private typealias OrderedEntry = (id: UUID, title: String, position: Int)

    private func orderedEntries(in list: SnippetOrder) throws -> [OrderedEntry] {
        let sql: String, values: [String]
        switch list {
        case .groups:
            sql = "SELECT id,name,position FROM snippet_groups ORDER BY position,rowid"
            values = []
        case .snippets(let group):
            sql = """
                SELECT id,CASE WHEN name='' THEN substr(text,1,160) ELSE name END,snippetPosition FROM clips
                WHERE kind='snippet' AND snippetGroup=? ORDER BY snippetPosition,rowid
                """
            values = [group.uuidString]
        }
        return try readRows(sql, values) { stmt in
            guard let id = UUID(uuidString: clipString(stmt, 0)) else { throw ClipStoreError.database }
            return (id, clipString(stmt, 1), Int(sqlite3_column_int64(stmt, 2)))
        }
    }

    private func setPosition(_ position: Int, of id: UUID, in list: SnippetOrder) throws {
        switch list {
        case .groups:
            try execute("UPDATE snippet_groups SET position=? WHERE id=?", [String(position), id.uuidString])
        case .snippets(let group):
            try execute("UPDATE clips SET snippetPosition=? WHERE id=? AND snippetGroup=? AND kind='snippet'",
                        [String(position), id.uuidString, group.uuidString])
        }
    }

    func move(_ id: UUID, in list: SnippetOrder, by step: Int) throws {
        guard [-1, 1].contains(step), try open(create: false) else { return }
        try transaction {
            let entries = try orderedEntries(in: list)
            guard let index = entries.firstIndex(where: { $0.id == id }),
                  entries.indices.contains(index + step) else { return }
            let other = entries[index + step]
            try setPosition(other.position, of: id, in: list)
            try setPosition(entries[index].position, of: other.id, in: list)
        }
    }

    func sortByName(_ list: SnippetOrder) throws {
        guard try open(create: false) else { return }
        try transaction {
            let entries = try orderedEntries(in: list).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            for (position, entry) in entries.enumerated() where entry.position != position {
                try setPosition(position, of: entry.id, in: list)
            }
        }
    }

    /// 拖放到同级条目时替换其位置；拖放到分组上时追加至末尾。
    func place(_ id: UUID, in list: SnippetOrder, at peer: UUID?) throws {
        guard id != peer, try open(create: false) else { return }
        try transaction {
            let entries = try orderedEntries(in: list)
            var ids = entries.map(\.id)
            let destination: Int
            if let peer {
                guard let index = ids.firstIndex(of: peer) else { throw SnippetError.missingItem }
                destination = index
            } else { destination = ids.count }

            if let source = ids.firstIndex(of: id) {
                ids.remove(at: source)
            } else {
                guard case .snippets(let group) = list,
                      try firstString("SELECT kind FROM clips WHERE id=?", [id.uuidString]) == "snippet"
                else { throw SnippetError.missingItem }
                try requireGroup(group)
                try moveSnippetRow(id, to: group)
            }
            ids.insert(id, at: min(destination, ids.count))
            guard ids != entries.map(\.id) else { return }
            for (position, key) in ids.enumerated() { try setPosition(position, of: key, in: list) }
        }
    }

    func importSnippets(_ archive: SnippetArchive) throws -> SnippetImportResult {
        try archive.validate()
        guard !archive.groups.isEmpty else { return SnippetImportResult() }
        _ = try open(create: true)
        return try transaction {
            var result = SnippetImportResult()
            var used = Set<UUID>()
            // 在按名称合并新分组前，先预留全部已知的目标分组。
            // Clipy 允许在已导入的分组前插入同名分组。
            var known: [UUID: UUID] = [:]
            for id in archive.groups.flatMap({ [$0.id] + ($0.aliases ?? []) }) {
                let prior = try firstString("""
                    SELECT id FROM snippet_groups WHERE id=?
                    UNION ALL SELECT groupID FROM snippet_group_aliases WHERE id=? LIMIT 1
                    """, [id.uuidString, id.uuidString])
                known[id] = prior.flatMap(UUID.init(uuidString:))
            }
            var unavailableByName = Set(known.values)
            for folder in archive.groups {
                let target = try importGroup(folder, known: known, unavailableByName: unavailableByName, result: &result)
                guard used.insert(target).inserted else { throw SnippetError.invalidFile }
                unavailableByName.insert(target)
                for item in folder.snippets {
                    if let kind = try firstString("SELECT kind FROM clips WHERE id=?", [item.id.uuidString]) {
                        guard kind == "snippet" else { throw SnippetError.invalidFile }
                        result.existingSnippets += 1
                    } else {
                        try insertSnippet(item, into: target)
                        result.addedSnippets += 1
                    }
                }
            }
            return result
        }
    }

    private func importGroup(_ folder: SnippetArchive.Folder, known: [UUID: UUID], unavailableByName: Set<UUID>,
                             result: inout SnippetImportResult) throws -> UUID {
        let identities = [folder.id] + (folder.aliases ?? [])
        let existing = Set(identities.compactMap { known[$0] })
        guard existing.count <= 1 else { throw SnippetError.invalidFile }
        let target: UUID
        if let id = existing.first {
            target = id
        } else if let sameName = try namedGroup(folder.name), !unavailableByName.contains(sameName),
                  try firstString("SELECT enabled FROM snippet_groups WHERE id=?", [sameName.uuidString]) == (folder.enabled ? "1" : "0") {
            target = sameName
        } else {
            // Clipy 允许存在两个同名分组，导入时为其保持区分。
            var name = folder.name, number = 1
            while try namedGroup(name) != nil { number += 1; name = "\(folder.name)（\(number)）" }
            target = folder.id
            try insertGroup(id: target, name: name, enabled: folder.enabled)
            result.addedGroups += 1
        }
        for alias in identities where alias != target {
            try execute("INSERT OR IGNORE INTO snippet_group_aliases(id,groupID) VALUES(?,?)", [alias.uuidString, target.uuidString])
        }
        return target
    }
}

extension SnippetGroup {
    var removalDestination: String { name == "常用" ? "未分组" : "常用" }
}
