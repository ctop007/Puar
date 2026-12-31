import AppKit
import CoreImage
import CryptoKit
import Foundation

/// 局域网快传协议常量。
enum TransferProtocol {
    static let version = 1
    static let defaultHTTPPort: UInt16 = 52310
    static let discoveryUDPPort: UInt16 = 52311
    static let announceType = "puar_drop_announce"
    static let probeType = "puar_drop_probe"
    static let qrScheme = "puardrop"
    static let bonjourServiceType = "_http._tcp"
}

/// 已配对的受信任手机设备。
struct TransferTrustedDevice: Codable, Equatable, Identifiable {
    let id: UUID
    let clientId: String
    var name: String
    let token: String
    let pairedAt: Date
    var lastSeenAt: Date

    init(id: UUID = UUID(), clientId: String, name: String, token: String, pairedAt: Date = Date(), lastSeenAt: Date = Date()) {
        self.id = id
        self.clientId = clientId
        self.name = name
        self.token = token
        self.pairedAt = pairedAt
        self.lastSeenAt = lastSeenAt
    }

    /// 同名设备共用配对时间标记。界面上显示的时间也相同时，按设备标识排序编号，避免按在线顺序跳号。
    func displayName(among devices: [Self]) -> String {
        let others = devices.filter { $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
        guard !others.isEmpty else { return name }
        let style = Date.FormatStyle.dateTime.month(.twoDigits).day(.twoDigits).hour().minute().locale(Locale(identifier: "zh_CN"))
        let time = pairedAt.formatted(style)
        let label = name + " · " + time + " 配对"
        let matching = others.filter { $0.pairedAt.formatted(style) == time }
        guard !matching.isEmpty else { return label }
        let index = matching.filter { $0.id.uuidString < id.uuidString }.count + 1
        return label + " · \(index)"
    }

    static func cleanName(_ value: String) -> String {
        let words = value.components(separatedBy: CharacterSet.controlCharacters.union(.newlines))
        return String(words.filter { !$0.isEmpty }.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))
    }
}

/// 重试只认同一台受信设备、同一次选取。重传的文件名或长度变化时必须重新选择。
struct TransferUploadKey: Codable, Equatable {
    let deviceID: UUID
    let requestID: UUID
    let fileName: String

    func matchesRequest(_ other: TransferUploadKey) -> Bool {
        deviceID == other.deviceID && requestID == other.requestID
    }
}

/// 已接收完成的文件历史记录。
struct TransferRecord: Codable, Equatable, Identifiable {
    let id: UUID
    let fileName: String
    let savedPath: String
    let size: Int64
    let senderName: String
    let receivedAt: Date
    let uploadKey: TransferUploadKey?

    init(id: UUID = UUID(), fileName: String, savedPath: String, size: Int64, senderName: String,
         receivedAt: Date = Date(), uploadKey: TransferUploadKey? = nil) {
        self.id = id
        self.fileName = fileName
        self.savedPath = savedPath
        self.size = size
        self.senderName = senderName
        self.receivedAt = receivedAt
        self.uploadKey = uploadKey
    }

    var fileURL: URL { URL(fileURLWithPath: savedPath) }

    var existsOnDisk: Bool { FileManager.default.fileExists(atPath: savedPath) }

    /// 根据文件扩展名返回对应的统一矢量图标标识。
    var symbol: String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "mp4", "mov", "m4v", "mkv", "avi", "webm", "3gp":
            return "file-video"
        case "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "bmp", "tiff":
            return "image"
        case "mp3", "m4a", "wav", "aac", "flac", "ogg":
            return "file-audio"
        case "zip", "rar", "7z", "tar", "gz", "dmg":
            return "file-archive"
        case "apk", "ipa", "app":
            return "package"
        case "pdf", "txt", "md", "log", "json", "xml", "csv":
            return "file-text"
        default:
            return "file"
        }
    }
}

/// 正在接收中的传输任务状态。
struct ActiveTransfer: Equatable, Identifiable {
    let id: UUID
    let fileName: String
    let senderName: String
    let totalBytes: Int64
    var receivedBytes: Int64
    let startedAt: Date
    var bytesPerSecond: Double

    var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(receivedBytes) / Double(totalBytes)))
    }
}

/// 电脑发往手机的文件传输状态。
enum OutgoingTransferStatus: String, Codable, Equatable {
    case choosingRecipient, waiting, sending, awaitingReceipt, delivered, failed
}

/// 电脑通过右键菜单或工作台发往手机的文件条目。
struct OutgoingTransferItem: Equatable, Identifiable {
    let id: UUID
    let fileName: String
    let filePath: String
    let size: Int64
    var sentBytes: Int64
    var status: OutgoingTransferStatus
    var recipientID: UUID?
    var deliveredTo: String?
    var failureMessage: String?
    let createdAt: Date

    init(id: UUID = UUID(),
         fileName: String,
         filePath: String,
         size: Int64,
         sentBytes: Int64 = 0,
         status: OutgoingTransferStatus = .waiting,
         recipientID: UUID? = nil,
         deliveredTo: String? = nil,
         createdAt: Date = Date()) {
        self.id = id
        self.fileName = fileName
        self.filePath = filePath
        self.size = size
        self.sentBytes = sentBytes
        self.status = recipientID == nil && status == .waiting ? .choosingRecipient : status
        self.recipientID = recipientID
        self.deliveredTo = deliveredTo
        self.createdAt = createdAt
    }

    var fileURL: URL { URL(fileURLWithPath: filePath) }

    var progress: Double {
        if status == .delivered || status == .awaitingReceipt { return 1 }
        guard size > 0 else { return 0 }
        return min(1, max(0, Double(sentBytes) / Double(size)))
    }

    func isVisible(to device: TransferTrustedDevice) -> Bool {
        guard recipientID == device.id else { return false }
        return status == .waiting || status == .sending || status == .awaitingReceipt
    }

    mutating func assign(to device: TransferTrustedDevice?) {
        recipientID = device?.id
        deliveredTo = device?.name
        status = device == nil ? .choosingRecipient : .waiting
        sentBytes = 0
        failureMessage = nil
    }
}

/// 局域网快传持久化配置。
struct TransferConfiguration: Codable, Equatable {
    var deviceId: String
    var deviceName: String
    var passcode: String
    var requirePasscode: Bool
    var qrPairCode: String
    var saveDirectoryPath: String
    var autoStart: Bool
    var preferredPort: UInt16
    var trustedDevices: [TransferTrustedDevice]
    var records: [TransferRecord]

    static func makeDefault() -> TransferConfiguration {
        let downloads = TransferStore.defaultDownloadsURL.path
        let hostName = Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = ProcessInfo.processInfo.hostName
        let name = (hostName?.isEmpty == false ? hostName! : fallbackName)
        return TransferConfiguration(
            deviceId: UUID().uuidString.lowercased(),
            deviceName: name,
            passcode: TransferTokenGenerator.numericPasscode(length: 6),
            requirePasscode: true,
            qrPairCode: TransferTokenGenerator.randomHex(byteCount: 16),
            saveDirectoryPath: downloads,
            autoStart: false,
            preferredPort: TransferProtocol.defaultHTTPPort,
            trustedDevices: [],
            records: []
        )
    }
}

/// 密码与凭证随机生成器。
enum TransferTokenGenerator {
    static func randomHex(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: max(1, byteCount))
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func numericPasscode(length: Int = 6) -> String {
        let count = max(4, min(16, length))
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
        }
        return bytes.map { String($0 % 10) }.joined()
    }
}

/// 局域网快传本地配置与记录存储。
final class TransferStore {
    static var defaultDownloadsURL: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
    }

    static var defaultStorageURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("Puar", isDirectory: true).appendingPathComponent("transfer.json")
    }

    private let fileURL: URL
    private let maxRecords = 100

    init(fileURL: URL = TransferStore.defaultStorageURL) {
        self.fileURL = fileURL
    }

    func load() -> TransferConfiguration {
        guard let data = try? Data(contentsOf: fileURL) else {
            let initial = TransferConfiguration.makeDefault()
            save(initial)
            return initial
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard var config = try? decoder.decode(TransferConfiguration.self, from: data) else {
            let initial = TransferConfiguration.makeDefault()
            save(initial)
            return initial
        }
        if config.deviceId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            config.deviceId = UUID().uuidString.lowercased()
        }
        if config.deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            config.deviceName = Host.current().localizedName ?? "Mac"
        }
        if config.qrPairCode.isEmpty {
            config.qrPairCode = TransferTokenGenerator.randomHex(byteCount: 16)
        }
        if config.requirePasscode && !(4...16).contains(config.passcode.trimmingCharacters(in: .whitespacesAndNewlines).count) {
            config.passcode = TransferTokenGenerator.numericPasscode()
        }
        if config.saveDirectoryPath.isEmpty {
            config.saveDirectoryPath = Self.defaultDownloadsURL.path
        }
        if config.records.count > maxRecords {
            config.records = Array(config.records.prefix(maxRecords))
        }
        return config
    }

    func save(_ config: TransferConfiguration) {
        var trimmed = config
        if trimmed.records.count > maxRecords {
            trimmed.records = Array(trimmed.records.prefix(maxRecords))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(trimmed) else { return }
        let folder = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
        // 仅允许当前用户读写，保护配对密码与信任设备凭证。
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

/// 文件名安全净化与防重名落盘路径解析器。
enum TransferFilenameResolver {
    /// 净化远端传入的文件名，防止路径穿越和非法字符。
    static func sanitize(_ rawName: String) -> String {
        let decoded = rawName.removingPercentEncoding ?? rawName
        let lastComponent = (decoded as NSString).lastPathComponent
        let cleanedScalars = lastComponent.unicodeScalars.map { scalar -> Character in
            if CharacterSet.controlCharacters.contains(scalar) || scalar == "/" || scalar == "\\" || scalar == ":" || scalar == "\0" {
                return "_"
            }
            return Character(scalar)
        }
        var name = String(cleanedScalars).trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") {
            name.removeFirst()
        }
        if name.isEmpty || name == "." || name == ".." {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            return "file-\(formatter.string(from: Date()))"
        }
        // 按字节而非字数为外接磁盘和重名编号留出空间，避免截断中文、表情或文件扩展名。
        guard name.count > 180 || name.utf8.count > 240 else { return name }
        let ext = (name as NSString).pathExtension
        let suffix = ext.isEmpty || ext.utf8.count > 40 ? "" : "." + ext
        let stem = suffix.isEmpty ? name : (name as NSString).deletingPathExtension
        var result = ""
        for character in stem.prefix(180 - suffix.count) {
            guard result.utf8.count + character.utf8.count + suffix.utf8.count <= 240 else { break }
            result.append(character)
        }
        return (result.isEmpty ? "file" : result) + suffix
    }

    /// 在目标目录下生成不与现有文件冲突的最终保存路径。
    static func uniqueURL(in directory: URL, rawFileName: String, fileManager: FileManager = .default) -> URL {
        let safeName = sanitize(rawFileName)
        let candidate = directory.appendingPathComponent(safeName, isDirectory: false)
        if !fileManager.fileExists(atPath: candidate.path) {
            return candidate
        }
        let ext = (safeName as NSString).pathExtension
        let stem = (safeName as NSString).deletingPathExtension
        for index in 1...9999 {
            let numbered = ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
            let url = directory.appendingPathComponent(numbered, isDirectory: false)
            if !fileManager.fileExists(atPath: url.path) {
                return url
            }
        }
        let suffix = UUID().uuidString.prefix(8)
        let fallback = ext.isEmpty ? "\(stem)-\(suffix)" : "\(stem)-\(suffix).\(ext)"
        return directory.appendingPathComponent(fallback, isDirectory: false)
    }

    /// 两台手机可能同时传来同名文件。仅在落盘瞬间串行分配名称，不影响传输速度。
    private static let commitLock = NSLock()
    static func commit(_ temporary: URL, in directory: URL, rawFileName: String) throws -> URL {
        commitLock.lock()
        defer { commitLock.unlock() }
        let destination = uniqueURL(in: directory, rawFileName: rawFileName)
        try FileManager.default.moveItem(at: temporary, to: destination)
        return destination
    }
}

/// 扫码配对 URI 生成与原生二维码图像渲染。
enum TransferQRCode {
    static func pairingURI(deviceId: String, deviceName: String, hosts: [String], port: UInt16, qrPairCode: String) -> String {
        var components = URLComponents()
        components.scheme = TransferProtocol.qrScheme
        components.host = "pair"
        components.queryItems = [
            URLQueryItem(name: "v", value: String(TransferProtocol.version)),
            URLQueryItem(name: "id", value: deviceId),
            URLQueryItem(name: "name", value: deviceName),
            URLQueryItem(name: "hosts", value: hosts.joined(separator: ",")),
            URLQueryItem(name: "port", value: String(port)),
            URLQueryItem(name: "code", value: qrPairCode)
        ]
        return components.string ?? ""
    }

    /// 生成兼容 iOS 相机、手机浏览器与 Puar 快传 App 一码通扫的统一网页直连二维码地址。
    static func webPairingURL(deviceId: String, deviceName: String, hosts: [String], port: UInt16, qrPairCode: String) -> String {
        let primaryHost = hosts.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? "127.0.0.1"
        var components = URLComponents()
        components.scheme = "http"
        components.host = primaryHost
        components.port = Int(port)
        components.path = "/"
        components.queryItems = [
            URLQueryItem(name: "v", value: String(TransferProtocol.version)),
            URLQueryItem(name: "id", value: deviceId),
            URLQueryItem(name: "name", value: deviceName),
            URLQueryItem(name: "hosts", value: hosts.joined(separator: ",")),
            URLQueryItem(name: "port", value: String(port)),
            URLQueryItem(name: "code", value: qrPairCode)
        ]
        return components.string ?? ""
    }

    /// 使用系统 CoreImage 生成清晰无模糊的二维码 NSImage。
    static func makeImage(from text: String, size: CGFloat = 220) -> NSImage? {
        guard let data = text.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let extent = output.extent.integral
        guard extent.width > 0, extent.height > 0 else { return nil }
        let scale = max(1, floor(size / max(extent.width, extent.height)))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
        image.isTemplate = false
        return image
    }
}

/// 快传记录时间、文件大小与速率的中文格式。
enum TransferFormatter {
    static func relativeTime(_ date: Date, now: Date = Date()) -> String {
        let elapsed = now.timeIntervalSince(date)
        if abs(elapsed) < 60 { return "刚刚" }
        let locale = Locale(identifier: "zh_CN")
        if elapsed < 0 { return date.formatted(.dateTime.month().day().hour().minute().locale(locale)) }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: now)
    }

    static func byteCount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    static func speed(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond > 1 else { return "计算中…" }
        return ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .file) + "/s"
    }
}
