import CryptoKit
import Foundation

/// Markdown 结构化渲染块（供 SwiftUI 笔记阅读器原生渲染文本排版、原图放大与内联视频播放）。
public enum MarkdownBlock: Sendable, Equatable {
    case heading(level: Int, text: String)
    case paragraph(text: String)
    case bulletItem(text: String)
    case taskItem(checked: Bool, text: String)
    case quote(text: String)
    case codeBlock(language: String, code: String)
    case imageMedia(altText: String, relativePath: String, fileName: String)
    case videoMedia(altText: String, relativePath: String, fileName: String)
    case divider
}

/// Markdown 本地图床语法解析器与带 YAML Frontmatter 的 `.md` 文件序列化器。
public enum MarkdownMediaParser {
    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "webm"]

    public static func isVideoReference(altText: String, fileName: String) -> Bool {
        let ext = (fileName as NSString).pathExtension.lowercased()
        return videoExtensions.contains(ext) || altText.trimmingCharacters(in: .whitespaces).lowercased() == "video"
    }

    /// 扫描正文中引用的所有 `media/<sha256>.<ext>`，过滤非法路径并生成 `SyncMediaRef`。
    public static func extractMediaRefs(from markdownBody: String, mediaDirURL: URL? = nil) -> [SyncMediaRef] {
        guard let regex = try? NSRegularExpression(pattern: #"!\[([^\]]*)\]\((media/([^)\s]+))\)"#) else {
            return []
        }
        let nsRange = NSRange(markdownBody.startIndex..<markdownBody.endIndex, in: markdownBody)
        let matches = regex.matches(in: markdownBody, range: nsRange)

        var seenPaths = Set<String>()
        var results: [SyncMediaRef] = []

        for match in matches {
            guard let relRange = Range(match.range(at: 2), in: markdownBody),
                  let fileRange = Range(match.range(at: 3), in: markdownBody) else { continue }
            let fileName = String(markdownBody[fileRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard PuarFormatters.isSafeMediaFileName(fileName) else { continue }
            let normalizedPath = "media/\(fileName)"
            guard !seenPaths.contains(normalizedPath) else { continue }
            seenPaths.insert(normalizedPath)
            _ = relRange

            let sha256 = fileName.components(separatedBy: ".").first?.lowercased() ?? fileName
            var fileSize: Int64 = 0
            if let mediaDirURL {
                let fileURL = mediaDirURL.appendingPathComponent(fileName, isDirectory: false)
                if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
                   let num = attrs[.size] as? NSNumber {
                    fileSize = num.int64Value
                }
            }
            results.append(
                SyncMediaRef(
                    path: normalizedPath,
                    sha256: sha256,
                    size: fileSize,
                    mimeType: PuarFormatters.guessMimeType(for: fileName)
                )
            )
        }
        return results
    }

    /// 从正文中自动提取 `#标签` 并与现有标签去重合并。
    public static func extractInlineTags(from markdownBody: String, existingTags: [String] = []) -> [String] {
        var merged: [String] = []
        func addTag(_ raw: String) {
            var clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            while clean.hasPrefix("#") { clean.removeFirst() }
            guard !clean.isEmpty, !merged.contains(clean) else { return }
            merged.append(clean)
        }
        existingTags.forEach(addTag)

        guard let regex = try? NSRegularExpression(pattern: #"(?:^|\s)#([\p{L}\p{N}_\-]{1,24})"#) else {
            return merged
        }
        let nsRange = NSRange(markdownBody.startIndex..<markdownBody.endIndex, in: markdownBody)
        for match in regex.matches(in: markdownBody, range: nsRange) {
            if let tagRange = Range(match.range(at: 1), in: markdownBody) {
                addTag(String(markdownBody[tagRange]))
            }
        }
        return merged
    }

    /// 将 Markdown 文本拆分为结构化渲染块。
    public static func parseBlocks(_ markdownBody: String) -> [MarkdownBlock] {
        let trimmedBody = markdownBody.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBody.isEmpty else { return [] }

        let mediaRegex = try? NSRegularExpression(pattern: #"!\[([^\]]*)\]\((media/([^)\s]+))\)"#)
        let lines = markdownBody.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var idx = 0

        while idx < lines.count {
            let rawLine = lines[idx]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                idx += 1
                continue
            }

            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                idx += 1
                while idx < lines.count && !lines[idx].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[idx])
                    idx += 1
                }
                if idx < lines.count { idx += 1 }
                blocks.append(.codeBlock(language: lang, code: codeLines.joined(separator: "\n")))
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                blocks.append(.divider)
                idx += 1
                continue
            }

            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" }).count
                if (1...6).contains(hashes), trimmed.dropFirst(hashes).first == " " {
                    let headingText = String(trimmed.dropFirst(hashes + 1)).trimmingCharacters(in: .whitespaces)
                    blocks.append(.heading(level: hashes, text: headingText))
                    idx += 1
                    continue
                }
            }

            if let mediaRegex {
                let nsLineRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
                let matches = mediaRegex.matches(in: trimmed, range: nsLineRange)
                if !matches.isEmpty {
                    var cursor = trimmed.startIndex
                    for m in matches {
                        guard let fullRange = Range(m.range(at: 0), in: trimmed),
                              let altRange = Range(m.range(at: 1), in: trimmed),
                              let relRange = Range(m.range(at: 2), in: trimmed),
                              let fileRange = Range(m.range(at: 3), in: trimmed) else { continue }
                        let before = String(trimmed[cursor..<fullRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                        if !before.isEmpty {
                            blocks.append(.paragraph(text: before))
                        }
                        let alt = String(trimmed[altRange])
                        let rel = String(trimmed[relRange])
                        let fileName = String(trimmed[fileRange])
                        if PuarFormatters.isSafeMediaFileName(fileName) {
                            if isVideoReference(altText: alt, fileName: fileName) {
                                blocks.append(.videoMedia(altText: alt, relativePath: rel, fileName: fileName))
                            } else {
                                blocks.append(.imageMedia(altText: alt, relativePath: rel, fileName: fileName))
                            }
                        } else {
                            blocks.append(.paragraph(text: String(trimmed[fullRange])))
                        }
                        cursor = fullRange.upperBound
                    }
                    let tail = String(trimmed[cursor...]).trimmingCharacters(in: .whitespaces)
                    if !tail.isEmpty {
                        blocks.append(.paragraph(text: tail))
                    }
                    idx += 1
                    continue
                }
            }

            if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("* [ ] ") {
                blocks.append(.taskItem(checked: false, text: String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespaces)))
                idx += 1
                continue
            }
            if trimmed.lowercased().hasPrefix("- [x] ") || trimmed.lowercased().hasPrefix("* [x] ") {
                blocks.append(.taskItem(checked: true, text: String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespaces)))
                idx += 1
                continue
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                blocks.append(.bulletItem(text: String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)))
                idx += 1
                continue
            }
            if trimmed.hasPrefix(">") {
                blocks.append(.quote(text: String(trimmed.dropFirst(1)).trimmingCharacters(in: .whitespaces)))
                idx += 1
                continue
            }

            blocks.append(.paragraph(text: rawLine))
            idx += 1
        }
        return blocks
    }

    /// 序列化为带 YAML Frontmatter 的标准 `.md` 文件文本。
    public static func serializeToMarkdownFile(_ record: SyncDeskRecord) -> String {
        var lines: [String] = ["---"]
        lines.append("id: \(record.id)")
        lines.append("kind: \(record.kind)")
        lines.append("title: \(escapeYAML(record.title))")
        lines.append("created: \(record.created)")
        lines.append("updated: \(record.updated)")
        lines.append("pinned: \(record.pinned)")
        lines.append("priority: \(record.priority)")
        if let completed = record.completed { lines.append("completed: \(completed)") }
        if let scheduled = record.scheduled { lines.append("scheduled: \(scheduled)") }
        if let sortOrder = record.sortOrder { lines.append("sortOrder: \(sortOrder)") }
        if !record.tags.isEmpty {
            lines.append("tags: [\(record.tags.map(escapeYAML).joined(separator: ", "))]")
        }
        if !record.noteIDs.isEmpty {
            lines.append("noteIDs: [\(record.noteIDs.map(escapeYAML).joined(separator: ", "))]")
        }
        lines.append("---")
        lines.append("")
        return lines.joined(separator: "\n") + record.body
    }

    /// 从带 YAML Frontmatter 的 `.md` 文本还原 `SyncDeskRecord`。
    public static func parseFromMarkdownFile(_ content: String, fallbackId: String, mediaDirURL: URL? = nil) -> SyncDeskRecord {
        let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        let nowMillis = Int64(Date().timeIntervalSince1970 * 1000)
        guard normalized.hasPrefix("---\n"),
              let endRange = normalized.range(of: "\n---\n", range: normalized.index(normalized.startIndex, offsetBy: 4)..<normalized.endIndex) else {
            let firstLine = normalized.components(separatedBy: "\n").first?
                .replacingOccurrences(of: "#", with: "")
                .trimmingCharacters(in: .whitespaces) ?? ""
            return SyncDeskRecord(
                id: fallbackId,
                kind: SyncDeskRecord.kindNote,
                title: firstLine.isEmpty ? "未命名笔记" : firstLine,
                body: normalized,
                created: nowMillis,
                updated: nowMillis,
                mediaRefs: extractMediaRefs(from: normalized, mediaDirURL: mediaDirURL)
            )
        }

        let headerText = String(normalized[normalized.index(normalized.startIndex, offsetBy: 4)..<endRange.lowerBound])
        var body = String(normalized[endRange.upperBound...])
        if body.hasPrefix("\n") { body.removeFirst() }

        var meta: [String: String] = [:]
        for line in headerText.components(separatedBy: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { meta[key] = val }
        }

        let id = meta["id"].flatMap { $0.isEmpty ? nil : $0 } ?? fallbackId
        let kind = meta["kind"].flatMap { ($0 == SyncDeskRecord.kindTodo || $0 == SyncDeskRecord.kindNote) ? $0 : nil } ?? SyncDeskRecord.kindNote
        let title = unescapeYAML(meta["title"] ?? "")
        return SyncDeskRecord(
            id: id,
            kind: kind,
            title: title.isEmpty ? "未命名笔记" : title,
            body: body,
            created: meta["created"].flatMap { Int64($0) } ?? nowMillis,
            updated: meta["updated"].flatMap { Int64($0) } ?? nowMillis,
            completed: meta["completed"].flatMap { Int64($0) },
            pinned: meta["pinned"] == "true",
            scheduled: meta["scheduled"].flatMap { Int64($0) },
            tags: parseYAMLList(meta["tags"]),
            noteIDs: parseYAMLList(meta["noteIDs"]),
            priority: meta["priority"].flatMap { Int($0) } ?? 0,
            sortOrder: meta["sortOrder"].flatMap { Double($0) },
            mediaRefs: extractMediaRefs(from: body, mediaDirURL: mediaDirURL)
        )
    }

    /// 流式读取本地文件并计算 SHA-256 小写十六进制摘要（避免大视频整文件加载进内存）。
    public static func computeSHA256Hex(ofFileAt fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 128 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// 计算内存数据块的 SHA-256 摘要。
    public static func computeSHA256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func escapeYAML(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
        return "\"\(escaped)\""
    }

    private static func unescapeYAML(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, trimmed.hasPrefix("\""), trimmed.hasSuffix("\"") else {
            return trimmed
        }
        let inner = String(trimmed.dropFirst().dropLast())
        return inner
            .replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }

    private static func parseYAMLList(_ raw: String?) -> [String] {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              trimmed.hasPrefix("["), trimmed.hasSuffix("]") else {
            return []
        }
        let inner = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        guard !inner.isEmpty else { return [] }
        return inner.split(separator: ",").map { unescapeYAML(String($0)) }.filter { !$0.isEmpty }
    }
}

/// 本地文件系统目录图床管理器（`NotesVault/notes/<id>.md` + `NotesVault/media/<sha256>.<ext>`）。
public final class NotesVaultStorage: Sendable {
    public let vaultRootURL: URL
    public let notesDirURL: URL
    public let mediaDirURL: URL

    public init(vaultRootURL: URL) {
        self.vaultRootURL = vaultRootURL
        self.notesDirURL = vaultRootURL.appendingPathComponent("notes", isDirectory: true)
        self.mediaDirURL = vaultRootURL.appendingPathComponent("media", isDirectory: true)
        try? FileManager.default.createDirectory(at: notesDirURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: mediaDirURL, withIntermediateDirectories: true)
    }

    /// 将待办或笔记写入 `NotesVault/notes/<id>.md`（软删除记录自动清理对应 `.md` 文件）。
    public func writeRecordMarkdown(_ record: SyncDeskRecord) {
        try? FileManager.default.createDirectory(at: notesDirURL, withIntermediateDirectories: true)
        let safeId = PuarFormatters.sanitizeFileName(record.id, fallbackPrefix: "note")
        let targetURL = notesDirURL.appendingPathComponent("\(safeId).md", isDirectory: false)
        if record.deletedAt != nil {
            try? FileManager.default.removeItem(at: targetURL)
            return
        }
        let content = MarkdownMediaParser.serializeToMarkdownFile(record)
        try? Data(content.utf8).write(to: targetURL, options: .atomic)
    }

    /// 扫描 `NotesVault/notes/` 下的全部 `.md` 文件。
    public func scanAllMarkdownRecords() -> [SyncDeskRecord] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: notesDirURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return urls.filter { $0.pathExtension.lowercased() == "md" }.compactMap { url in
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            let fallbackId = url.deletingPathExtension().lastPathComponent
            return MarkdownMediaParser.parseFromMarkdownFile(text, fallbackId: fallbackId, mediaDirURL: mediaDirURL)
        }
    }

    /// 将本地文件流式哈希导入 `NotesVault/media/<sha256>.<ext>` 并返回标准 Markdown 媒体语法与引用对象。
    public func importMediaFile(
        from sourceURL: URL,
        preferredExtension: String? = nil,
        altLabel: String = "",
        isVideo: Bool = false
    ) throws -> (markdown: String, ref: SyncMediaRef) {
        try FileManager.default.createDirectory(at: mediaDirURL, withIntermediateDirectories: true)
        let sha256 = try MarkdownMediaParser.computeSHA256Hex(ofFileAt: sourceURL)
        let rawExt = preferredExtension ?? sourceURL.pathExtension
        let cleanExt = rawExt.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        let finalExt = cleanExt.isEmpty ? (isVideo ? "mp4" : "jpg") : cleanExt
        let finalFileName = "\(sha256).\(finalExt)"
        let destURL = mediaDirURL.appendingPathComponent(finalFileName, isDirectory: false)

        if !FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.copyItem(at: sourceURL, to: destURL)
        }
        let fileSize = ((try? FileManager.default.attributesOfItem(atPath: destURL.path)[.size]) as? NSNumber)?.int64Value ?? 0
        let relativePath = "media/\(finalFileName)"
        let resolvedVideo = isVideo || MarkdownMediaParser.isVideoReference(altText: altLabel, fileName: finalFileName)
        let effectiveAlt = resolvedVideo ? "video" : (altLabel.trimmingCharacters(in: .whitespaces).isEmpty ? "图片" : altLabel)
        let markdown = "![\(effectiveAlt)](\(relativePath))"
        let ref = SyncMediaRef(
            path: relativePath,
            sha256: sha256,
            size: fileSize,
            mimeType: PuarFormatters.guessMimeType(for: finalFileName)
        )
        return (markdown, ref)
    }

    /// 将内存图片数据按 SHA-256 存入 `NotesVault/media/<sha256>.<ext>`。
    public func importMediaData(
        _ data: Data,
        fileExtension: String = "jpg",
        altLabel: String = "图片",
        isVideo: Bool = false
    ) throws -> (markdown: String, ref: SyncMediaRef) {
        try FileManager.default.createDirectory(at: mediaDirURL, withIntermediateDirectories: true)
        let sha256 = MarkdownMediaParser.computeSHA256Hex(of: data)
        let cleanExt = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        let finalFileName = "\(sha256).\(cleanExt.isEmpty ? "jpg" : cleanExt)"
        let destURL = mediaDirURL.appendingPathComponent(finalFileName, isDirectory: false)
        if !FileManager.default.fileExists(atPath: destURL.path) {
            try data.write(to: destURL, options: .atomic)
        }
        let relativePath = "media/\(finalFileName)"
        let effectiveAlt = isVideo ? "video" : (altLabel.isEmpty ? "图片" : altLabel)
        let ref = SyncMediaRef(
            path: relativePath,
            sha256: sha256,
            size: Int64(data.count),
            mimeType: PuarFormatters.guessMimeType(for: finalFileName)
        )
        return ("![\(effectiveAlt)](\(relativePath))", ref)
    }

    /// 根据 `media/<sha256>.<ext>` 或纯文件名解析本地图床文件 URL。
    public func resolveMediaFileURL(_ pathOrName: String) -> URL? {
        let stripped = pathOrName.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileName = stripped.hasPrefix("media/") ? String(stripped.dropFirst("media/".count)) : stripped
        guard PuarFormatters.isSafeMediaFileName(fileName) else { return nil }
        return mediaDirURL.appendingPathComponent(fileName, isDirectory: false)
    }

    public func hasMediaFile(_ pathOrName: String) -> Bool {
        guard let url = resolveMediaFileURL(pathOrName),
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value else {
            return false
        }
        return size > 0
    }
}

/// 笔记双向增量同步合并结果。
public struct NotesMergeOutcome: Sendable, Equatable {
    public let mergedAllRecords: [SyncDeskRecord]
    public let updatedRecords: [SyncDeskRecord]
    public let generatedConflictCopies: [SyncDeskRecord]
    public let requiredMediaFileNames: Set<String>
}

/// 待办与 Markdown 笔记双向增量合并引擎（LWW + 并发修改冲突副本零丢失保护）。
public enum NotesMergeEngine {
    public static let conflictSuffix = "（同步冲突副本）"

    public static func merge(
        localRecords: [SyncDeskRecord],
        remoteChanges: [SyncDeskRecord],
        sinceMillis: Int64,
        nowMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        makeUUID: () -> String = { UUID().uuidString.lowercased() }
    ) -> NotesMergeOutcome {
        var mapById: [String: SyncDeskRecord] = [:]
        var orderedIds: [String] = []
        for item in localRecords {
            mapById[item.id] = item
            orderedIds.append(item.id)
        }

        var updatedMap: [String: SyncDeskRecord] = [:]
        var conflictCopies: [SyncDeskRecord] = []

        for incoming in remoteChanges {
            guard let local = mapById[incoming.id] else {
                mapById[incoming.id] = incoming
                orderedIds.append(incoming.id)
                updatedMap[incoming.id] = incoming
                continue
            }

            let isConcurrentBodyConflict =
                local.updated > sinceMillis &&
                incoming.updated > sinceMillis &&
                local.deletedAt == nil &&
                incoming.deletedAt == nil &&
                local.body != incoming.body

            if isConcurrentBodyConflict {
                let incomingIsNewer = incoming.effectiveTimestamp >= local.effectiveTimestamp
                let primary = incomingIsNewer ? incoming : local
                let secondary = incomingIsNewer ? local : incoming

                mapById[primary.id] = primary
                updatedMap[primary.id] = primary

                let duplicateExists = mapById.values.contains {
                    $0.deletedAt == nil &&
                    $0.title.contains(conflictSuffix) &&
                    $0.body == secondary.body
                }
                if !duplicateExists {
                    let baseTitle = secondary.title.replacingOccurrences(of: conflictSuffix, with: "")
                    let cleanTitle = baseTitle.trimmingCharacters(in: .whitespaces).isEmpty ? "未命名笔记" : baseTitle
                    let copyId = makeUUID()
                    var copyRecord = secondary
                    copyRecord.id = copyId
                    copyRecord.title = "\(cleanTitle)\(conflictSuffix)"
                    copyRecord.created = nowMillis
                    copyRecord.updated = max(nowMillis, primary.updated + 1)
                    copyRecord.deletedAt = nil
                    copyRecord.pinned = false

                    mapById[copyId] = copyRecord
                    orderedIds.append(copyId)
                    updatedMap[copyId] = copyRecord
                    conflictCopies.append(copyRecord)
                }
            } else if incoming.effectiveTimestamp > local.effectiveTimestamp ||
                        (incoming.effectiveTimestamp == local.effectiveTimestamp && incoming.deletedAt != nil && local.deletedAt == nil) {
                mapById[incoming.id] = incoming
                updatedMap[incoming.id] = incoming
            }
        }

        let allMerged = orderedIds.compactMap { mapById[$0] }
        var mediaSet = Set<String>()
        for rec in allMerged where rec.deletedAt == nil {
            for ref in rec.mediaRefs where !ref.fileName.isEmpty {
                mediaSet.insert(ref.fileName)
            }
            for ref in MarkdownMediaParser.extractMediaRefs(from: rec.body) where !ref.fileName.isEmpty {
                mediaSet.insert(ref.fileName)
            }
        }

        return NotesMergeOutcome(
            mergedAllRecords: allMerged,
            updatedRecords: Array(updatedMap.values),
            generatedConflictCopies: conflictCopies,
            requiredMediaFileNames: mediaSet
        )
    }
}
