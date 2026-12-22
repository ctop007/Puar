import Foundation
import NaturalLanguage

struct CaptureLanguage: RawRepresentable, Identifiable, Hashable, CaseIterable {
    let rawValue: String
    var id: String { rawValue }
    private init(_ code: String) { rawValue = code }
    init?(rawValue: String) {
        guard rawValue == "auto" || Self.codes.contains(rawValue) else { return nil }
        self.init(rawValue)
    }
    static let automatic = Self("auto"), chinese = Self("zh-Hans"), english = Self("en")
    static let japanese = Self("ja"), arabic = Self("ar")
    private static let codes = """
    zh-Hans en zh-Hant ja ko fr ru de es it pt pl nl ar hi bn ur fa he tr vi th id ms fil ta te mr gu kn ml pa or as ne si km lo my ka hy az kk uz ky tg tk mn ps ku uk be bg sr hr bs sl mk sk cs ro hu el lv lt et fi sv no da is ga cy ca eu gl mt sq am sw af zu xh yo ig ha so rw mg ny sn st lb ht mi sm ceb jv su yue
    """.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    static let targets = codes.map(Self.init(_:))
    static let allCases = [automatic] + targets
    private static let chineseNames = Locale(identifier: "zh-Hans")
    private static let englishNames = Locale(identifier: "en")
    var name: String {
        switch rawValue {
        case "auto": "自动识别"
        case "zh-Hans": "简体中文"
        case "zh-Hant": "繁体中文"
        case "en": "英语"
        case "ja": "日语"
        case "ar": "阿拉伯语"
        default: Self.chineseNames.localizedString(forIdentifier: rawValue) ?? rawValue
        }
    }
    var englishName: String { Self.englishNames.localizedString(forIdentifier: rawValue) ?? rawValue }
    var isRightToLeft: Bool { Locale.Language(identifier: rawValue).characterDirection == .rightToLeft }

    /// 输入 en、es 等短代码时，准确命中应排在英文名称含该片段的语言之前。
    static func matching(_ query: String, in choices: [Self], automatic: String = "自动识别") -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "_", with: "-")
        guard !term.isEmpty else { return choices }
        let aliases = ["zh-cn": "zh-hans", "zh-sg": "zh-hans", "zh-hk": "zh-hant", "zh-tw": "zh-hant"]
        let key = aliases[term] ?? term
        var exact = [Self](), prefixes = [Self](), others = [Self]()
        for language in choices {
            let values = [language.rawValue.lowercased(), language == .automatic ? automatic : language.name,
                          language.englishName.lowercased()]
            if values.contains(key) { exact.append(language) }
            else if values.contains(where: { $0.hasPrefix(key) }) { prefixes.append(language) }
            else if values.contains(where: { $0.contains(key) }) { others.append(language) }
        }
        return exact + prefixes + others
    }

    static func detect(_ text: String) -> Self {
        guard let code = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue else { return .automatic }
        let detected: Self
        if code == "zh" { detected = .chinese }
        else { detected = Self(rawValue: code) ?? Self(rawValue: String(code.prefix(while: { $0 != "-" }))) ?? .automatic }
        // 中英混排且英文占比显著时，若用户默认目标为中文，优先判为英文避免反向翻译或跳过。
        if detected == .chinese || detected.rawValue == "zh-Hant" {
            let preferred = UserDefaults.standard.string(forKey: "capture.translation.target") ?? CaptureLanguage.chinese.rawValue
            if preferred == CaptureLanguage.chinese.rawValue || preferred == "zh-Hant" {
                let nonWhitespaceCount = text.filter { !$0.isWhitespace && !$0.isNewline }.count
                let latinCount = text.unicodeScalars.filter { (0x41...0x5A).contains($0.value) || (0x61...0x7A).contains($0.value) }.count
                let englishWords = (try? NSRegularExpression(pattern: #"[A-Za-z]{2,}"#))?
                    .numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)) ?? 0
                if nonWhitespaceCount > 0, englishWords >= 3, Double(latinCount) / Double(nonWhitespaceCount) >= 0.25 {
                    return .english
                }
            }
        }
        return detected
    }
}
