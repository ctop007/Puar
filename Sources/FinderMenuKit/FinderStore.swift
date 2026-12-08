import Foundation
import Security

package struct FinderRequest: Codable {
    package let command: FinderCommand
    package let selection: FinderSelection
    let created: Date

    package init(command: FinderCommand, selection: FinderSelection) {
        self.command = command
        self.selection = selection
        created = Date()
    }
}

package enum FinderIntegrationError: LocalizedError {
    case sharedFolder, expired, applicationMissing, invalidDestination
    package var errorDescription: String? {
        switch self {
        case .sharedFolder: "无法访问 Puar 与访达扩展的共享目录。请重新打开同一安装包中的 Puar。"
        case .expired: "这次右键操作已过期，请重新右键。"
        case .applicationMissing: "找不到这款软件，请在右键助手设置中重新选择。"
        case .invalidDestination: "请在一个文件夹中使用“新建文件”。"
        }
    }
}

package struct FinderStore {
    let directory: URL
    package init(directory: URL) { self.directory = directory }

    package static func shared() throws -> Self {
        guard let task = SecTaskCreateFromSelf(nil),
              let groups = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil) as? [String],
              let id = groups.first(where: { $0.hasSuffix(".com.shoubian.toolbox.finder") }),
              let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) else {
            throw FinderIntegrationError.sharedFolder
        }
        return Self(directory: directory)
    }

    private var settingsURL: URL { directory.appendingPathComponent("FinderMenus.json") }
    package func preferences() throws -> FinderPreferences {
        do { return try JSONDecoder().decode(FinderPreferences.self, from: Data(contentsOf: settingsURL)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return .initial() }
    }

    package func save(_ value: FinderPreferences) throws {
        try JSONEncoder().encode(value).write(to: settingsURL, options: .atomic)
    }

    // 自定义 URL 只携带一次性编号。操作和路径只能来自同一应用组写入的请求文件。
    private var inbox: URL { directory.appendingPathComponent("Requests", isDirectory: true) }
    private func ticket(_ id: UUID) -> URL { inbox.appendingPathComponent(id.uuidString) }

    package func enqueue(_ request: FinderRequest) throws -> URL {
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        for entry in try FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: [.contentModificationDateKey]) {
            if let date = try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               date.timeIntervalSinceNow < -120 { try? FileManager.default.removeItem(at: entry) }
        }
        let id = UUID()
        try JSONEncoder().encode(request).write(to: ticket(id), options: .atomic)
        return URL(string: "puar-finder://request/\(id.uuidString)")!
    }

    package static func requestID(_ url: URL) -> UUID? {
        guard url.scheme == "puar-finder", url.host == "request", url.pathComponents.count == 2 else { return nil }
        return UUID(uuidString: url.lastPathComponent)
    }

    package func discard(_ id: UUID) { try? FileManager.default.removeItem(at: ticket(id)) }

    package func take(_ id: UUID) throws -> FinderRequest {
        // 原子领取，重复的打开事件或两个进程都只会执行一次。
        let claimed = inbox.appendingPathComponent("active-" + UUID().uuidString)
        try FileManager.default.moveItem(at: ticket(id), to: claimed)
        defer { try? FileManager.default.removeItem(at: claimed) }
        let request = try JSONDecoder().decode(FinderRequest.self, from: Data(contentsOf: claimed))
        guard abs(request.created.timeIntervalSinceNow) <= 120,
              !request.selection.urls.isEmpty, request.selection.urls.allSatisfy(\.isFileURL),
              request.command.allowed(in: try preferences()) else { throw FinderIntegrationError.expired }
        return request
    }
}
