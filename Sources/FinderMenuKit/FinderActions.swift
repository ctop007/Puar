import AppKit

package enum FinderFileTemplate: String, Codable, CaseIterable, Identifiable {
    case text = "txt", markdown = "md", json, html
    package var id: Self { self }
    package var title: String {
        switch self {
        case .text: "纯文本"
        case .markdown: "Markdown"
        case .json: "JSON"
        case .html: "HTML"
        }
    }

    package func create(in directory: URL) throws -> URL {
        let contents: String
        switch self {
        case .text, .markdown: contents = ""
        case .json: contents = "{}\n"
        case .html: contents = "<!doctype html>\n<html>\n<head><meta charset=\"utf-8\"><title></title></head>\n<body></body>\n</html>\n"
        }
        var number = 1
        while true {
            let name = number == 1 ? "未命名" : "未命名 \(number)"
            let url = directory.appendingPathComponent(name).appendingPathExtension(rawValue)
            do {
                // 排他创建，连续点击或另一个程序同时创建同名文件时都保留已有文件。
                try Data(contents.utf8).write(to: url, options: .withoutOverwriting)
                return url
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                number += 1
            }
        }
    }
}

package struct FinderApplication: Codable, Identifiable, Equatable {
    package let id: String
    package let name: String
    let path: String
    package var pinned = true

    package init?(url: URL) {
        guard url.isFileURL, url.pathExtension.lowercased() == "app",
              let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier,
              bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL" else { return nil }
        id = identifier
        path = url.path
        let display = FileManager.default.displayName(atPath: url.path)
        name = display.lowercased().hasSuffix(".app") ? String(display.dropLast(4)) : display
    }

    package var url: URL? {
        let original = URL(fileURLWithPath: path, isDirectory: true)
        if FileManager.default.fileExists(atPath: path), Bundle(url: original)?.bundleIdentifier == id { return original }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
    }
}

package struct FinderPreferences: Codable, Equatable {
    package var enabled = true
    package var copyPaths = true
    package var copyNames = true
    package var openWith = true
    package var newFile = true
    package var sendToPhone = true
    package var templates = Set(FinderFileTemplate.allCases)
    package var applications: [FinderApplication]

    package init(applications: [FinderApplication]) { self.applications = applications }

    private enum CodingKeys: String, CodingKey {
        case enabled, copyPaths, copyNames, openWith, newFile, sendToPhone, templates, applications
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        copyPaths = try container.decodeIfPresent(Bool.self, forKey: .copyPaths) ?? true
        copyNames = try container.decodeIfPresent(Bool.self, forKey: .copyNames) ?? true
        openWith = try container.decodeIfPresent(Bool.self, forKey: .openWith) ?? true
        newFile = try container.decodeIfPresent(Bool.self, forKey: .newFile) ?? true
        sendToPhone = try container.decodeIfPresent(Bool.self, forKey: .sendToPhone) ?? true
        templates = try container.decodeIfPresent(Set<FinderFileTemplate>.self, forKey: .templates) ?? Set(FinderFileTemplate.allCases)
        applications = try container.decodeIfPresent([FinderApplication].self, forKey: .applications) ?? []
    }

    package static func initial() -> Self {
        let apps = ["dev.herdr.app", "dev.zed.ZedG"].compactMap { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).flatMap(FinderApplication.init)
        }
        return Self(applications: apps)
    }
}

package struct FinderSelection: Codable, Equatable {
    package let urls: [URL]
    package let isContainer: Bool

    package init?(items: [URL], target: URL?, isContainer: Bool) {
        let raw = isContainer || items.isEmpty ? [target].compactMap { $0 } : items
        guard !raw.isEmpty, raw.allSatisfy(\.isFileURL) else { return nil }
        // 按标准化路径保序去重，避免访达偶发重复返回同一项导致多行路径重复。
        var seen = Set<String>()
        var deduplicated = [URL]()
        deduplicated.reserveCapacity(raw.count)
        for url in raw {
            let key = url.standardizedFileURL.path
            if seen.insert(key).inserted {
                deduplicated.append(url)
            }
        }
        guard !deduplicated.isEmpty else { return nil }
        self.urls = deduplicated
        self.isContainer = isContainer
    }

    /// 当点击菜单项时结合访达实时多选列表校准非容器选区，确保多选文件完整参与操作。
    package func resolved(liveItems: [URL]) -> FinderSelection {
        guard !isContainer, let refreshed = FinderSelection(items: liveItems, target: nil, isContainer: false) else {
            return self
        }
        return refreshed
    }

    /// 生成跨进程右键菜单去重指纹，使用排序后的标准化路径屏蔽不同实例返回顺序差异。
    package func menuSignature(menuKind: Int) -> String {
        let normalized = urls.map { $0.standardizedFileURL.path }.sorted().joined(separator: "\0")
        return "\(menuKind)|\(isContainer ? 1 : 0)|\(normalized)"
    }

    /// 导出复制到剪贴板的路径或文件名，选中多个文件时统一按换行符分隔。
    package func copiedText(paths: Bool) -> String {
        urls.map { paths ? $0.path : $0.lastPathComponent }.joined(separator: "\n")
    }

    package var creationDirectory: URL? {
        guard let first = urls.first else { return nil }
        if isContainer { return first }
        if urls.count == 1 {
            let values = try? first.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            if (values?.isDirectory ?? first.hasDirectoryPath) && values?.isPackage != true { return first }
        }
        let parent = first.deletingLastPathComponent()
        return urls.allSatisfy { $0.deletingLastPathComponent().standardizedFileURL == parent.standardizedFileURL } ? parent : nil
    }
}

package enum FinderCommand: Codable, Equatable {
    case create(FinderFileTemplate), openApplication(String), chooseApplication, sendToPhone

    package func allowed(in prefs: FinderPreferences) -> Bool {
        guard prefs.enabled else { return false }
        switch self {
        case .create(let template): return prefs.newFile && prefs.templates.contains(template)
        case .openApplication(let id): return prefs.openWith && prefs.applications.contains { $0.id == id }
        case .chooseApplication: return prefs.openWith
        case .sendToPhone: return prefs.sendToPhone
        }
    }
}
