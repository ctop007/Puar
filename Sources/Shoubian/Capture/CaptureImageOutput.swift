import AppKit
import UniformTypeIdentifiers

enum CapturePNG {
    static func encode(_ image: CGImage) throws -> Data {
        try autoreleasepool {
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
            return data as Data
        }
    }

    static func datedStem(at date: Date = Date(), timeZone: TimeZone = .current) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.timeZone = timeZone
        format.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "Puar 截图_" + format.string(from: date)
    }

    static func filename(stem: String, number: Int = 1) -> String {
        (number == 1 ? stem : "\(stem)_\(number)") + ".png"
    }

    static func suggestedName(stem: String, in directory: URL?) -> String {
        var number = 1
        while let directory, FileManager.default.fileExists(atPath: directory.appendingPathComponent(filename(stem: stem, number: number)).path) {
            number += 1
        }
        return filename(stem: stem, number: number)
    }

    /// PNG 完整写入后才对外可见。自动命名时独占目标路径，
    /// 避免保存面板关闭后、写盘前完成的另一张截图占用同一文件名。
    @discardableResult
    static func write(_ image: CGImage, to url: URL, automaticStem: String? = nil) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let data = try encode(image)
            guard let automaticStem else {
                try data.write(to: url, options: .atomic)
                return url
            }
            let directory = url.deletingLastPathComponent()
            let temporary = directory.appendingPathComponent(".shoubian-\(UUID().uuidString).png")
            try data.write(to: temporary, options: .atomic)
            defer { try? FileManager.default.removeItem(at: temporary) }
            var candidate = url
            var suffix = 2
            while true {
                if renamex_np(temporary.path, candidate.path, UInt32(RENAME_EXCL)) == 0 { return candidate }
                let code = errno
                if code == ENOTSUP || code == EINVAL {
                    do {
                        try data.write(to: candidate, options: .withoutOverwriting)
                        return candidate
                    } catch let error as CocoaError where error.code == .fileWriteFileExists {}
                } else if code != EEXIST {
                    throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
                }
                candidate = directory.appendingPathComponent(filename(stem: automaticStem, number: suffix))
                suffix += 1
            }
        }.value
    }
}

@MainActor
final class CaptureSaveName: NSObject, NSOpenSavePanelDelegate {
    private let stem: String
    private var suggested: String

    init(panel: NSSavePanel, date: Date = Date()) {
        stem = CapturePNG.datedStem(at: date)
        suggested = CapturePNG.suggestedName(stem: stem, in: panel.directoryURL)
        super.init()
        panel.nameFieldStringValue = suggested
        panel.delegate = self
    }

    func panel(_ sender: Any, didChangeToDirectoryURL url: URL?) {
        guard let panel = sender as? NSSavePanel else { return }
        let current = panel.nameFieldStringValue
        guard current == suggested || current == (suggested as NSString).deletingPathExtension else { return }
        let next = CapturePNG.suggestedName(stem: stem, in: url)
        if next != suggested { suggested = next; panel.nameFieldStringValue = next }
    }

    func automaticStem(for url: URL) -> String? { url.lastPathComponent == suggested ? stem : nil }
}

enum ImagePasteboard {
    static let sourceType = NSPasteboard.PasteboardType("org.nspasteboard.source")

    @MainActor
    static func write(_ image: CGImage, png: Data? = nil, to board: NSPasteboard) -> Bool {
        autoreleasepool {
            guard let encoded = png ?? (try? CapturePNG.encode(image)) else { return false }
            let item = NSPasteboardItem()
            guard item.setData(encoded, forType: .png) else { return false }
            let bitmap = NSBitmapImageRep(cgImage: image)
            if let tiff = bitmap.tiffRepresentation(using: .lzw, factor: 1) {
                item.setData(tiff, forType: .tiff)
            }
            item.setString("com.tiwei.puar", forType: sourceType)
            board.clearContents()
            return board.writeObjects([item])
        }
    }
}
