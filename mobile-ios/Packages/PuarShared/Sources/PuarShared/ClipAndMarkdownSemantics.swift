import Foundation

// ─── 一、桌面端同款 6 套 Handwork 主题色预设与明暗色阶解析器

/// Puar 跨端共享的 6 套品牌主题色预设（与 macOS 桌面端 `ThemeAccent.swift` 1:1 对齐）。
public struct PuarThemeAccentPreset: Sendable, Equatable, Identifiable {
    public var id: UInt32 { rgb }
    public let name: String
    public let rgb: UInt32

    public init(name: String, rgb: UInt32) {
        self.name = name
        self.rgb = rgb
    }

    public static let pineGreenRGB: UInt32 = 0x0B8762
    public static let oceanBlueRGB: UInt32 = 0x2563B8
    public static let indigoPurpleRGB: UInt32 = 0x7351B1
    public static let roseCrimsonRGB: UInt32 = 0xB83E72
    public static let terracottaOrangeRGB: UInt32 = 0xB65323
    public static let graphiteSlateRGB: UInt32 = 0x586472

    public static let allPresets: [PuarThemeAccentPreset] = [
        PuarThemeAccentPreset(name: "松绿", rgb: pineGreenRGB),
        PuarThemeAccentPreset(name: "海蓝", rgb: oceanBlueRGB),
        PuarThemeAccentPreset(name: "靛紫", rgb: indigoPurpleRGB),
        PuarThemeAccentPreset(name: "玫红", rgb: roseCrimsonRGB),
        PuarThemeAccentPreset(name: "陶橙", rgb: terracottaOrangeRGB),
        PuarThemeAccentPreset(name: "石墨", rgb: graphiteSlateRGB)
    ]

    public static func presetName(for rgb: UInt32) -> String {
        allPresets.first(where: { $0.rgb == rgb })?.name ?? "自定义"
    }
}

/// 单套主题色在浅色与深色模式下的精确 RGB 派生色阶（`fill` / `hover` / `ink` / `soft` / `onFill`）。
public struct PuarAccentRGBPalette: Sendable, Equatable {
    public struct ToneRGB: Sendable, Equatable {
        public let light: UInt32
        public let dark: UInt32

        public init(light: UInt32, dark: UInt32) {
            self.light = light
            self.dark = dark
        }
    }

    public let baseRGB: UInt32
    public let fill: ToneRGB
    public let hover: ToneRGB
    public let ink: ToneRGB
    public let soft: ToneRGB
    public let onFill: ToneRGB

    public init(rgb: UInt32) {
        let safeRGB = rgb <= 0xFFFFFF ? rgb : PuarThemeAccentPreset.pineGreenRGB
        self.baseRGB = safeRGB

        if safeRGB == PuarThemeAccentPreset.pineGreenRGB {
            // 默认灵动松绿精确匹配桌面端特调色值
            self.fill = ToneRGB(light: 0x0B8762, dark: 0x22B588)
            self.hover = ToneRGB(light: 0x087454, dark: 0x2BC495)
            self.ink = ToneRGB(light: 0x087050, dark: 0x6FE3BA)
            self.soft = ToneRGB(light: 0xE6F5EE, dark: 0x1C362D)
            self.onFill = ToneRGB(light: 0xFFFFFF, dark: 0x09281E)
        } else {
            // 其余主题色严格复刻桌面端相对亮度收敛与混色算法
            var light = Self.unpack(safeRGB)
            var dark = light
            let black = (0.0, 0.0, 0.0)
            let white = (1.0, 1.0, 1.0)
            let darkCanvas = Self.unpack(0x161918)

            var guardSteps = 0
            while Self.luminance(light) > 0.18 && guardSteps < 24 {
                light = Self.mix(light, black, 0.12)
                guardSteps += 1
            }
            guardSteps = 0
            while Self.luminance(dark) < 0.36 && guardSteps < 24 {
                dark = Self.mix(dark, white, 0.12)
                guardSteps += 1
            }

            self.fill = ToneRGB(light: Self.pack(light), dark: Self.pack(dark))
            self.hover = ToneRGB(
                light: Self.pack(Self.mix(light, black, 0.12)),
                dark: Self.pack(Self.mix(dark, white, 0.12))
            )
            self.ink = ToneRGB(
                light: Self.pack(Self.mix(light, black, 0.20)),
                dark: Self.pack(Self.mix(dark, white, 0.34))
            )
            self.soft = ToneRGB(
                light: Self.pack(Self.mix(light, white, 0.91)),
                dark: Self.pack(Self.mix(dark, darkCanvas, 0.83))
            )
            self.onFill = ToneRGB(light: 0xFFFFFF, dark: 0x101413)
        }
    }

    private static func unpack(_ rgb: UInt32) -> (Double, Double, Double) {
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        return (r, g, b)
    }

    private static func pack(_ tuple: (Double, Double, Double)) -> UInt32 {
        func byte(_ v: Double) -> UInt32 {
            UInt32((min(1.0, max(0.0, v)) * 255.0).rounded())
        }
        return (byte(tuple.0) << 16) | (byte(tuple.1) << 8) | byte(tuple.2)
    }

    private static func mix(
        _ a: (Double, Double, Double),
        _ b: (Double, Double, Double),
        _ fraction: Double
    ) -> (Double, Double, Double) {
        (
            a.0 + (b.0 - a.0) * fraction,
            a.1 + (b.1 - a.1) * fraction,
            a.2 + (b.2 - a.2) * fraction
        )
    }

    private static func luminance(_ rgb: (Double, Double, Double)) -> Double {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.0) + 0.7152 * linear(rgb.1) + 0.0722 * linear(rgb.2)
    }
}

// ─── 二、桌面端 ClipPalette 同款剪贴板颜色解析与智能语义分类器

/// 剪贴板文本中的颜色色值解析结果（支持 `#RGB` / `#RGBA` / `#RRGGBB` / `#RRGGBBAA` / `rgb(...)` / `rgba(...)`）。
public struct ClipColorSwatchValue: Sendable, Equatable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8
    public let alpha: Double
    private let inputAlphaText: String?

    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: Double = 1.0, inputAlphaText: String? = nil) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = min(1.0, max(0.0, alpha))
        self.inputAlphaText = inputAlphaText
    }

    /// 尝试从剪贴板文本解析标准 HEX 或 RGB/RGBA 颜色值。
    public static func parse(_ rawText: String) -> ClipColorSwatchValue? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("#") {
            let digits = String(trimmed.dropFirst())
            let length = digits.utf8.count
            guard [3, 4, 6, 8].contains(length),
                  digits.unicodeScalars.allSatisfy({
                      ("0"..."9").contains($0) || ("a"..."f").contains($0) || ("A"..."F").contains($0)
                  }) else {
                return nil
            }
            let expanded = length <= 4 ? digits.map { "\($0)\($0)" }.joined() : digits
            guard let value = UInt32(expanded, radix: 16) else { return nil }
            let rgba = expanded.count == 8 ? value : ((value << 8) | 0xFF)
            return ClipColorSwatchValue(
                red: UInt8((rgba >> 24) & 0xFF),
                green: UInt8((rgba >> 16) & 0xFF),
                blue: UInt8((rgba >> 8) & 0xFF),
                alpha: Double(rgba & 0xFF) / 255.0
            )
        }

        let lower = trimmed.lowercased()
        guard (lower.hasPrefix("rgb(") || lower.hasPrefix("rgba(")), trimmed.hasSuffix(")") else {
            return nil
        }
        let isRGBA = lower.hasPrefix("rgba(")
        let prefixLen = isRGBA ? 5 : 4
        let inner = String(trimmed.dropFirst(prefixLen).dropLast())
        let parts = inner.split(separator: ",", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard parts.count == (isRGBA ? 4 : 3) else { return nil }
        guard parts[0...2].allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              let r = UInt8(parts[0]),
              let g = UInt8(parts[1]),
              let b = UInt8(parts[2]) else {
            return nil
        }

        if isRGBA {
            let alphaRaw = parts[3]
            guard !alphaRaw.isEmpty,
                  !alphaRaw.hasPrefix("+"),
                  !alphaRaw.hasPrefix("-"),
                  !alphaRaw.hasSuffix("."),
                  let alphaVal = Double(alphaRaw),
                  (0.0...1.0).contains(alphaVal) else {
                return nil
            }
            let normalizedAlpha = alphaRaw.hasPrefix(".") ? ("0" + alphaRaw) : alphaRaw
            return ClipColorSwatchValue(red: r, green: g, blue: b, alpha: alphaVal, inputAlphaText: normalizedAlpha)
        } else {
            return ClipColorSwatchValue(red: r, green: g, blue: b, alpha: 1.0)
        }
    }

    /// 标准大写十六进制颜色字符串（带透明度时输出 8 位 HEX）。
    public var hexString: String {
        let base = String(format: "#%02X%02X%02X", red, green, blue)
        guard alpha < 0.9995 else { return base }
        return base + String(format: "%02X", Int((alpha * 255.0).rounded()))
    }

    /// 标准 `RGB(...)` 或 `RGBA(...)` 函数字符串。
    public var rgbString: String {
        let components = "\(red), \(green), \(blue)"
        guard alpha < 0.9995 else { return "RGB(\(components))" }
        if let inputAlphaText {
            return "RGBA(\(components), \(inputAlphaText))"
        }
        let formatted = alpha.formatted(
            .number
                .locale(Locale(identifier: "en_US_POSIX"))
                .precision(.fractionLength(0...3))
        )
        return "RGBA(\(components), \(formatted))"
    }
}

/// 跨端剪贴板条目的智能语义分类（供主应用与 `PuarKeyboardExtension` 统一渲染色块、链接徽章与媒体卡片）。
public enum ClipSemanticKind: Sendable, Equatable {
    case text
    case link(url: URL, domain: String)
    case color(ClipColorSwatchValue)
    case image
    case video
    case snippet

    public var badgeTitle: String {
        switch self {
        case .text: "文本"
        case .link: "链接"
        case .color: "颜色"
        case .image: "图片"
        case .video: "视频"
        case .snippet: "片段"
        }
    }

    public var symbolName: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .color: "eyedropper"
        case .image: "photo"
        case .video: "video.fill"
        case .snippet: "bookmark.fill"
        }
    }
}

/// 剪贴板条目语义分类器。
public enum ClipContentClassifier {
    public static func classify(_ entry: SyncClipEntry) -> ClipSemanticKind {
        let normalizedKind = entry.kind.lowercased()
        if normalizedKind == SyncClipEntry.kindImage {
            return .image
        }
        if normalizedKind == SyncClipEntry.kindVideo {
            return .video
        }
        return classifyText(entry.text ?? "")
    }

    public static func classifyText(_ rawText: String) -> ClipSemanticKind {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .text }

        if let swatch = ClipColorSwatchValue.parse(trimmed) {
            return .color(swatch)
        }

        if trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
           (trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://")),
           let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           let host = url.host?.trimmingCharacters(in: .whitespacesAndNewlines),
           !host.isEmpty {
            let cleanDomain = host.lowercased().hasPrefix("www.") ? String(host.dropFirst(4)) : host
            return .link(url: url, domain: cleanDomain)
        }

        return .text
    }
}

// ─── 三、Markdown 纯净摘要提取、交互式复选框写回与封面媒体探测

extension MarkdownMediaParser {
    /// 彻底剥离 `#`、`**`、`` ` ``、`![...](media/...)`、`- [ ]` 等原始 Markdown 标记，生成干净温润的纯文本摘要。
    public static func plainTextExcerpt(from markdownBody: String, maxLength: Int = 140) -> String {
        let normalized = markdownBody.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var cleanedSegments: [String] = []
        var insideCodeFence = false

        let imagePattern = try? NSRegularExpression(pattern: #"!\[[^\]]*\]\([^)]*\)"#)
        let linkPattern = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^)]*\)"#)
        let inlineTagOnlyPattern = try? NSRegularExpression(pattern: #"^(?:#[\p{L}\p{N}_\-]+\s*)+$"#)

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("```") {
                insideCodeFence.toggle()
                continue
            }

            if insideCodeFence {
                if !trimmed.isEmpty {
                    cleanedSegments.append(trimmed)
                }
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                continue
            }

            var line = trimmed

            // 去除标题行首井号（# ~ ######）
            let leadingHashes = line.prefix(while: { $0 == "#" }).count
            if (1...6).contains(leadingHashes) {
                let rest = line.dropFirst(leadingHashes)
                if rest.isEmpty || rest.first == " " {
                    line = String(rest).trimmingCharacters(in: .whitespaces)
                }
            }

            // 去除引用前缀 >
            while line.hasPrefix(">") {
                line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
            }

            // 去除任务复选框与无序/有序列表前缀
            let lowerLine = line.lowercased()
            if lowerLine.hasPrefix("- [ ] ") || lowerLine.hasPrefix("* [ ] ") ||
                lowerLine.hasPrefix("- [x] ") || lowerLine.hasPrefix("* [x] ") {
                line = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            } else if let dotIndex = line.firstIndex(of: "."),
                      line[..<dotIndex].allSatisfy(\.isNumber),
                      line.index(after: dotIndex) < line.endIndex,
                      line[line.index(after: dotIndex)] == " " {
                line = String(line[line.index(dotIndex, offsetBy: 2)...]).trimmingCharacters(in: .whitespaces)
            }

            // 剔除图片与视频语法 ![alt](...)
            if let imagePattern {
                let range = NSRange(line.startIndex..<line.endIndex, in: line)
                line = imagePattern.stringByReplacingMatches(in: line, range: range, withTemplate: "")
            }

            // 将超链接 [文字](url) 替换为纯文字
            if let linkPattern {
                let range = NSRange(line.startIndex..<line.endIndex, in: line)
                line = linkPattern.stringByReplacingMatches(in: line, range: range, withTemplate: "$1")
            }

            // 若整行仅为 #标签1 #标签2，则在摘要中跳过（卡片底部已单独展示标签胶囊）
            let afterMediaTrim = line.trimmingCharacters(in: .whitespaces)
            if let inlineTagOnlyPattern, !afterMediaTrim.isEmpty {
                let nsRange = NSRange(afterMediaTrim.startIndex..<afterMediaTrim.endIndex, in: afterMediaTrim)
                if inlineTagOnlyPattern.firstMatch(in: afterMediaTrim, range: nsRange) != nil {
                    continue
                }
            }

            // 剥离行内加粗、斜体、删除线与反引号标记
            line = line
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "__", with: "")
                .replacingOccurrences(of: "~~", with: "")
                .replacingOccurrences(of: "`", with: "")

            // 剥离成对单星号斜体 *文字*
            if let italicRegex = try? NSRegularExpression(pattern: #"\*([^*]+)\*"#) {
                let range = NSRange(line.startIndex..<line.endIndex, in: line)
                line = italicRegex.stringByReplacingMatches(in: line, range: range, withTemplate: "$1")
            }

            // 将正文行内的 #标签 转为不带 # 的自然词或保持整洁
            if let inlineHashRegex = try? NSRegularExpression(pattern: #"(?:^|\s)#([\p{L}\p{N}_\-]+)"#) {
                let range = NSRange(line.startIndex..<line.endIndex, in: line)
                line = inlineHashRegex.stringByReplacingMatches(in: line, range: range, withTemplate: " $1")
            }

            let compactLine = line
                .split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
            if !compactLine.isEmpty {
                cleanedSegments.append(compactLine)
            }
        }

        let joined = cleanedSegments.joined(separator: " ")
        guard joined.count > maxLength, maxLength > 1 else {
            return joined
        }
        return String(joined.prefix(maxLength)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// 在阅读态轻点第 `taskIndex`（从 0 开始，与 `parseBlocks` 解析出的 `.taskItem` 顺序严格一致）个复选框时，切换原文对应行的勾选状态。
    public static func toggleTaskItem(in markdownBody: String, taskIndex: Int) -> String {
        guard taskIndex >= 0 else { return markdownBody }
        let usesCRLF = markdownBody.contains("\r\n")
        var lines = markdownBody.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var insideCodeFence = false
        var currentTaskCursor = 0

        for idx in lines.indices {
            let rawLine = lines[idx]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                insideCodeFence.toggle()
                continue
            }
            if insideCodeFence || trimmed.isEmpty {
                continue
            }

            let isUnchecked = trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("* [ ] ")
            let isChecked = trimmed.lowercased().hasPrefix("- [x] ") || trimmed.lowercased().hasPrefix("* [x] ")
            guard isUnchecked || isChecked else { continue }

            if currentTaskCursor == taskIndex {
                let leadingWhitespaceCount = rawLine.prefix(while: { $0 == " " || $0 == "\t" }).count
                let leadingIndent = String(rawLine.prefix(leadingWhitespaceCount))
                let bulletChar = trimmed.first ?? "-"
                let contentPart = String(trimmed.dropFirst(6))
                let nextBox = isUnchecked ? "[x]" : "[ ]"
                lines[idx] = "\(leadingIndent)\(bulletChar) \(nextBox) \(contentPart)"
                break
            }
            currentTaskCursor += 1
        }

        return lines.joined(separator: usesCRLF ? "\r\n" : "\n")
    }

    /// 提取笔记引用的首个本地图床媒体（用于笔记列表卡片右侧渲染 68x68pt 高清缩略图或视频首帧）。
    public static func firstMediaCover(of record: SyncDeskRecord) -> (fileName: String, isVideo: Bool)? {
        let refs = record.mediaRefs.isEmpty ? extractMediaRefs(from: record.body) : record.mediaRefs
        guard let first = refs.first, PuarFormatters.isSafeMediaFileName(first.fileName) else {
            return nil
        }
        let isVideo = first.mimeType.lowercased().hasPrefix("video/")
            || isVideoReference(altText: "", fileName: first.fileName)
        return (first.fileName, isVideo)
    }

    /// 统计去除媒体路径噪声后的有效阅读字数。
    public static func readableCharacterCount(of markdownBody: String) -> Int {
        let imagePattern = try? NSRegularExpression(pattern: #"!\[[^\]]*\]\((media/[^)]+)\)"#)
        var working = markdownBody
        if let imagePattern {
            let range = NSRange(working.startIndex..<working.endIndex, in: working)
            working = imagePattern.stringByReplacingMatches(in: working, range: range, withTemplate: "")
        }
        return working.filter { !$0.isWhitespace }.count
    }
}
