import AppKit
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

enum DeskMarkdown {
    static let fileType = UTType(filenameExtension: "md") ?? .plainText

    static func imageData(_ url: URL) throws -> Data {
        guard try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]).isRegularFile == true,
              (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 32_000_000 else {
            throw DeskError("请选择 32 MB 以内的图片。")
        }
        return try Data(contentsOf: url)
    }

    static func imageType(_ data: Data) throws -> UTType {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let identifier = CGImageSourceGetType(source), let type = UTType(identifier as String),
              type.conforms(to: .image), type.preferredMIMEType != nil else { throw DeskError("无法读取这张图片。") }
        return type
    }

    static func addImage(_ data: Data, to item: inout DeskItem) throws -> String {
        guard data.count <= 32_000_000 else { throw DeskError("请选择 32 MB 以内的图片。") }
        let type = try imageType(data)
        let key = "media/" + UUID().uuidString.lowercased() + "." + (type.preferredFilenameExtension ?? "img")
        item.images = item.images ?? [:]
        item.images?[key] = data
        return key
    }

    // 匹配图片地址和链接定义，跳过代码字面内容。
    // 保留作者的替代文本、引用标签、标题及周边 Markdown。
    private static let destinations = try! NSRegularExpression(
        pattern: #"(?ms)^ {0,3}(`{3,}|~{3,})[^\n]*\n.*?^ {0,3}\1[ \t]*(?:\n|$)|(`+)[^`]*?\2|(?:!\[(?:\\.|[^\]\n])*\]\([ \t]*|^ {0,3}\[[^\]\n]+\]:[ \t]*)(?:<([^>\n]+)>|((?:[^\s()<>]++|\([^()\n]*\))+))"#)

    private static func rewrite(_ body: String, _ replacement: (String) throws -> String?) rethrows -> String {
        let source = body as NSString
        let output = NSMutableString(string: body)
        for match in destinations.matches(in: body, range: NSRange(location: 0, length: source.length)).reversed() {
            let range = match.range(at: 3).location != NSNotFound ? match.range(at: 3) : match.range(at: 4)
            if range.location != NSNotFound, let value = try replacement(source.substring(with: range)) {
                output.replaceCharacters(in: range, with: value)
            }
        }
        return output as String
    }

    static func portableBody(_ item: DeskItem) -> String {
        guard let images = item.images, !images.isEmpty else { return item.body }
        return rewrite(item.body) { key in
            guard let data = images[key], let mime = try? imageType(data).preferredMIMEType else { return nil }
            return "data:" + mime + ";base64," + data.base64EncodedString()
        }
    }

    /// 单篇笔记以普通相对链接引用图片，让访达、Markdown 编辑器和其他笔记应用
    /// 可以将导出的文稿与配图一起移动。
    static func exportNote(_ note: DeskItem, to file: URL) throws {
        let images = note.images ?? [:]
        let manager = FileManager.default
        let parent = file.deletingLastPathComponent()
        var assets = [String: Data]()
        let body = try rewrite(note.body) { key in
            guard let data = images[key] else { return nil }
            let type = try imageType(data)
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            let name = hash + "." + (type.preferredFilenameExtension ?? "img")
            assets[name] = data
            return "shoubian-media/" + name
        }
        if !assets.isEmpty {
            let directory = parent.appendingPathComponent("shoubian-media", isDirectory: true)
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            guard directory.resolvingSymlinksInPath().standardizedFileURL.path ==
                    parent.resolvingSymlinksInPath().standardizedFileURL.appendingPathComponent("shoubian-media").path else {
                throw DeskError("附件目录是符号链接，请选择其他导出位置。")
            }
            for (name, data) in assets {
                let target = directory.appendingPathComponent(name)
                if manager.fileExists(atPath: target.path) {
                    guard try target.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey]).isSymbolicLink != true,
                          try target.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
                          try Data(contentsOf: target) == data else { throw DeskError("同名附件内容不同，请选择其他导出位置。") }
                } else {
                    let temporary = directory.appendingPathComponent(UUID().uuidString)
                    defer { try? manager.removeItem(at: temporary) }
                    try data.write(to: temporary, options: .withoutOverwriting)
                    try manager.moveItem(at: temporary, to: target)
                }
            }
        }
        try Data(("# " + note.title + "\n\n" + body).utf8).write(to: file, options: .atomic)
    }

    static func read(_ url: URL) throws -> DeskItem {
        var body = try String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(of: "\r\n", with: "\n")
        if body.first == "\u{feff}" { body.removeFirst() }
        var title = url.deletingPathExtension().lastPathComponent
        let first = body.prefix(while: { $0 != "\n" })
        if first.hasPrefix("# "), !first.dropFirst(2).trimmingCharacters(in: .whitespaces).isEmpty {
            title = first.dropFirst(2).trimmingCharacters(in: .whitespaces)
            body = String(body.dropFirst(first.count))
            if body.hasPrefix("\n\n") { body.removeFirst(2) }
            else if body.hasPrefix("\n") { body.removeFirst() }
        }
        let directory = url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        var note = DeskItem(kind: .note, title: title)
        let parsed = try AttributedString(markdown: body)
        let images = Set(parsed.runs.compactMap { $0.imageURL?.absoluteString })
        var keys = [String: String]()
        note.body = try rewrite(body) { source in
            if let key = keys[source] { return key }
            guard let reference = URL(string: source), images.contains(reference.absoluteString) else { return nil }
            let data: Data
            if source.hasPrefix("data:image/"), let comma = source.firstIndex(of: ","),
               source[..<comma].hasSuffix(";base64"), let embedded = Data(base64Encoded: String(source[source.index(after: comma)...])) {
                data = embedded
            } else {
                guard reference.scheme == nil, reference.host == nil, !source.hasPrefix("/") else { return nil }
                let file = directory.appendingPathComponent(reference.path).standardizedFileURL.resolvingSymlinksInPath()
                guard file.path.hasPrefix(directory.path + "/") else { return nil }
                data = try imageData(file)
            }
            let key = try addImage(data, to: &note)
            keys[source] = key
            return key
        }
        return note
    }
}

extension DeskItem {
    static func parseTags(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(whereSeparator: { $0.isWhitespace || ",，#".contains($0) }).map(String.init)
            .filter { seen.insert($0.lowercased()).inserted }
    }

    func matches(_ query: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy { word in
            if word.hasPrefix("#") {
                return tags.contains { $0.localizedCaseInsensitiveContains(String(word.dropFirst())) }
            }
            return ([title, body] + tags).contains { $0.localizedCaseInsensitiveContains(String(word)) }
        }
    }

    func excerpt(matching query: String) -> String {
        for term in query.split(whereSeparator: \.isWhitespace) where !term.hasPrefix("#") {
            if let hit = body.range(of: String(term), options: [.caseInsensitive, .diacriticInsensitive]) {
                let before = body[..<hit.lowerBound].suffix(10).split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
                let after = body[hit.lowerBound...].prefix(while: { !$0.isNewline }).prefix(90)
                return String(before) + after
            }
        }
        return excerpt
    }
    var excerpt: String {
        body.split(whereSeparator: \.isNewline).first.map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: " #>*-`"))
        } ?? ""
    }
}
