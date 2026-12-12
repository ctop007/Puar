import Darwin
import Foundation
import SQLite3

struct SnippetGroup: Identifiable, Equatable {
    let id: UUID
    let name: String
    let enabled: Bool
}

struct SnippetLibrary {
    var groups: [SnippetGroup] = []
    var items: [ClipItem] = []
}

enum SnippetError: LocalizedError {
    case invalidFile, unsupportedVersion, missingClipy, unreadableClipy, emptyGroup, duplicateGroup, missingItem
    case changed

    var errorDescription: String? {
        switch self {
        case .invalidFile: return "片段文件不完整或格式不正确，未导入。"
        case .unsupportedVersion: return "此片段文件需要更新版本的轻拾。"
        case .missingClipy: return "未找到本机 Clipy 的片段数据库（sqlite.db）。"
        case .unreadableClipy: return "无法读取 Clipy 片段，请检查数据库版本和读取权限。"
        case .emptyGroup: return "请输入分组名称。"
        case .duplicateGroup: return "已有同名分组。"
        case .missingItem: return "这个分组或片段已经移除，请重新选择。"
        case .changed: return "片段已在别处更改或删除。"
        }
    }
}

struct SnippetArchive: Codable, Equatable {
    struct Folder: Codable, Equatable {
        let id: UUID
        let name: String
        let enabled: Bool
        var snippets: [Entry]
        var aliases: [UUID]? = nil
    }
    struct Entry: Codable, Equatable {
        let id: UUID
        let name: String
        let text: String
        let enabled: Bool
        var createdAt: Double? = nil
    }

    private let format: String
    private let version: Int
    var groups: [Folder]

    init(groups: [Folder]) {
        format = "puar.snippets"
        version = 1
        self.groups = groups
    }

    static func read(from url: URL) throws -> Self {
        let data = try Data(contentsOf: url)
        struct Header: Decodable { let format: String; let version: Int }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data), header.format == "puar.snippets"
        else { throw SnippetError.invalidFile }
        guard header.version == 1 else { throw SnippetError.unsupportedVersion }
        guard let archive = try? decoder.decode(Self.self, from: data) else { throw SnippetError.invalidFile }
        return archive
    }

    func validate() throws {
        var groupIDs = Set<UUID>(), itemIDs = Set<UUID>()
        for group in groups {
            guard !group.name.isEmpty else { throw SnippetError.invalidFile }
            for id in [group.id] + (group.aliases ?? []) {
                guard groupIDs.insert(id).inserted else { throw SnippetError.invalidFile }
            }
            for item in group.snippets {
                guard itemIDs.insert(item.id).inserted else { throw SnippetError.invalidFile }
                try Self.validate(text: item.text)
            }
        }
    }

    static func validate(text: String) throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ClipStoreError.empty }
        guard text.utf8.count <= 65536 else { throw ClipStoreError.tooLarge }
    }

    func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        // 使用 mkstemp 预先创建 0600 权限文件，确保片段内容落盘前受保护。
        var path = Array(url.deletingLastPathComponent().appendingPathComponent(".puar-snippets-XXXXXX").path.utf8CString)
        let fd = mkstemp(&path)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { unlink(path) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.close()
        guard rename(path, url.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }
}

/// SQLite 文本字段可能包含内嵌 NUL 字节（例如复制的源代码）。
func clipString(_ statement: OpaquePointer, _ column: Int32) -> String {
    guard let start = sqlite3_column_text(statement, column) else { return "" }
    return String(decoding: UnsafeBufferPointer(start: start, count: Int(sqlite3_column_bytes(statement, column))), as: UTF8.self)
}

enum ClipySnippets {
    static let defaultURL = URL.applicationSupportDirectory.appending(path: "com.clipy-app.Clipy/sqlite.db")

    static func read(from url: URL = defaultURL) throws -> SnippetArchive {
        guard FileManager.default.fileExists(atPath: url.path) else { throw SnippetError.missingClipy }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw SnippetError.unreadableClipy }
        sqlite3_busy_timeout(db, 2000)
        // 单次读取快照同时覆盖活跃 WAL 日志与空分组。
        let sql = """
            SELECT f.id,f.title,f.isEnabled,s.id,s.title,s.content,s.isEnabled FROM snippetFolders f
            LEFT JOIN snippets s ON s.folderID=f.id ORDER BY f.[index],f.rowid,s.[index],s.rowid
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw SnippetError.unreadableClipy }
        defer { sqlite3_finalize(statement) }
        var groups: [SnippetArchive.Folder] = []
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            guard let groupID = UUID(uuidString: clipString(statement, 0)) else { throw SnippetError.unreadableClipy }
            if groups.last?.id != groupID {
                let title = clipString(statement, 1)
                groups.append(.init(id: groupID, name: title.isEmpty ? "未命名分组" : title,
                                    enabled: sqlite3_column_int(statement, 2) != 0, snippets: []))
            }
            if sqlite3_column_type(statement, 3) != SQLITE_NULL {
                guard let id = UUID(uuidString: clipString(statement, 3)) else { throw SnippetError.unreadableClipy }
                let item = SnippetArchive.Entry(id: id, name: clipString(statement, 4), text: clipString(statement, 5),
                                                enabled: sqlite3_column_int(statement, 6) != 0)
                groups[groups.count - 1].snippets.append(item)
            }
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw SnippetError.unreadableClipy }
        return SnippetArchive(groups: groups)
    }
}
