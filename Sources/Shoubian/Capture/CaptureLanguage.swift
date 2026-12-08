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

    static func detect(_ text: String) -> Self {
        guard let code = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue else { return .automatic }
        if code == "zh" { return .chinese }
        return Self(rawValue: code) ?? Self(rawValue: String(code.prefix(while: { $0 != "-" }))) ?? .automatic
    }
}
