import Foundation

struct RelayRuleArchive {
    private static let format = "puar-proxy-rules"

    private struct Backup: Codable {
        let format: String
        let version: Int
        let prepend: [String]
        let append: [String]
        let delete: [String]
        let presets: [String: RelayRuleAction]
        let fallback: RelayRuleAction?
    }

    struct ImportResult {
        var added = 0
        var excluded = 0
        var duplicates = 0
        var settingsChanged = false

        var changed: Bool { added > 0 || excluded > 0 || settingsChanged }

        var message: String {
            var parts = ["导入 \(added) 条规则"]
            if excluded > 0 { parts.append("新增 \(excluded) 项订阅排除") }
            if duplicates > 0 { parts.append("跳过 \(duplicates) 项重复") }
            if settingsChanged { parts.append("已更新规则设置") }
            return parts.joined(separator: "，")
        }
    }

    private var prepend = [RelayRule]()
    private var append = [RelayRule]()
    private var delete = [String]()
    private var presets: [String: RelayRuleAction]?
    private var fallback: RelayRuleAction?

    static func export(_ library: RelayLibrary, to file: URL) throws {
        let backup = Backup(format: format, version: 1, prepend: library.rules.map(\.wire),
                            append: library.appendedRules.map(\.wire), delete: library.excludedRules,
                            presets: library.presetActions, fallback: library.fallback)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(backup).write(to: file, options: .atomic)
    }

    static func read(_ file: URL) throws -> Self {
        try parse(Data(contentsOf: file))
    }

    static func parse(_ data: Data) throws -> Self {
        guard let text = String(data: data, encoding: .utf8) else { throw RelayError("请选择 UTF-8 编码的规则文件。") }
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated().compactMap { offset, line -> (Int, String)? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty || trimmed.hasPrefix("#") ? nil : (offset + 1, trimmed)
        }
        guard let first = lines.first?.1 else { throw RelayError("规则文件为空。") }

        var archive = Self()
        if first.range(of: #"^[A-Za-z][A-Za-z0-9-]*\s*,"#, options: .regularExpression) != nil {
            archive.prepend = try archive.parseRules(lines, section: "", allowsFallback: true)
            return archive
        }

        let json = try RelayImport.configurationJSON(data)
        let content = try JSONSerialization.jsonObject(with: json, options: .fragmentsAllowed)
        if let rows = content as? [String] {
            archive.prepend = try archive.parseRules(numbered(rows), section: "规则", allowsFallback: true)
            return archive
        }
        guard let object = content as? [String: Any] else { throw RelayError("请选择轻拾规则备份、Clash 规则 YAML 或规则文本。") }
        if let identifier = object["format"] {
            guard identifier as? String == format, object["version"] as? Int == 1 else {
                throw RelayError("规则备份格式或版本不兼容。")
            }
            let backup: Backup
            do { backup = try JSONDecoder().decode(Backup.self, from: json) }
            catch { throw RelayError("规则备份内容不完整或格式有误。") }
            archive.prepend = try archive.parseRules(numbered(backup.prepend), section: "prepend")
            archive.append = try archive.parseRules(numbered(backup.append), section: "append")
            archive.delete = try parseExclusions(backup.delete)
            archive.presets = backup.presets
            archive.fallback = backup.fallback
        } else if ["prepend", "append", "delete"].contains(where: { object[$0] != nil }) {
            guard object["rules"] == nil else { throw RelayError("规则文件同时含 rules 列表和订阅覆写。请分别导入。") }
            archive.prepend = try archive.parseRules(numbered(entries("prepend", in: object)), section: "prepend")
            archive.append = try archive.parseRules(numbered(entries("append", in: object)), section: "append")
            archive.delete = try parseExclusions(entries("delete", in: object))
        } else if object["rules"] != nil {
            archive.prepend = try archive.parseRules(numbered(entries("rules", in: object)), section: "rules", allowsFallback: true)
        } else {
            throw RelayError("文件里找不到规则列表。")
        }
        return archive
    }

    func merge(into library: inout RelayLibrary) -> ImportResult {
        var result = ImportResult()
        var known = Set(library.rules.map(\.wire) + library.appendedRules.map(\.wire))
        func additions(_ rules: [RelayRule]) -> [RelayRule] {
            rules.filter { rule in
                if known.insert(rule.wire).inserted { result.added += 1; return true }
                result.duplicates += 1
                return false
            }
        }
        library.rules += additions(prepend)
        library.appendedRules += additions(append)
        var excluded = Set(library.excludedRules)
        for rule in delete {
            if excluded.insert(rule).inserted {
                library.excludedRules.append(rule)
                result.excluded += 1
            } else { result.duplicates += 1 }
        }
        if let presets, library.presetActions != presets {
            library.presetActions = presets
            result.settingsChanged = true
        }
        if (presets != nil || fallback != nil) && library.fallback != fallback {
            library.fallback = fallback
            result.settingsChanged = true
        }
        return result
    }

    private mutating func parseRules(_ rows: [(Int, String)], section: String, allowsFallback: Bool = false) throws -> [RelayRule] {
        let lastLine = rows.last?.0
        return try rows.compactMap { index, line in
            do {
                let rule = try RelayRuleText(line)
                guard let action = RelayRuleAction(wire: rule.target) else {
                    throw RelayError("请选择 DIRECT、PROXY 或 REJECT 策略。")
                }
                if let kind = rule.kind {
                    return try RelayRule(kind: kind, value: rule.value, action: action, noResolve: rule.noResolve)
                }
                guard allowsFallback, index == lastLine else { throw RelayError("MATCH 只能放在 rules 列表或文本的最后一条。") }
                fallback = action
                return nil
            } catch {
                let location = section.isEmpty ? "第 \(index) 行" : "\(section) 第 \(index) 条"
                throw RelayError(location + "，" + error.localizedDescription)
            }
        }
    }

    private static func entries(_ key: String, in object: [String: Any]) throws -> [String] {
        guard let value = object[key] else { return [] }
        guard let rows = value as? [String] else { throw RelayError("\(key) 必须是规则列表。") }
        return rows
    }

    private static func numbered(_ rows: [String]) -> [(Int, String)] {
        rows.enumerated().map { ($0.offset + 1, $0.element) }
    }

    private static func parseExclusions(_ rows: [String]) throws -> [String] {
        try rows.enumerated().map { index, line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.contains(","), trimmed.rangeOfCharacter(from: .newlines) == nil else {
                throw RelayError("delete 第 \(index + 1) 条格式有误。")
            }
            return trimmed
        }
    }
}
