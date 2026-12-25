import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import zlib

/// 局域网快传媒体类型、响应头安全构造与缩略图生成辅助工具。
enum TransferMediaSupport {
    /// 根据文件名扩展名返回准确的媒体类型，减少移动端浏览器误判后缀或错配类型的问题。
    static func mimeType(for fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "heic": return "image/heic"
        case "heif": return "image/heif"
        case "bmp": return "image/bmp"
        case "tif", "tiff": return "image/tiff"
        case "avif": return "image/avif"
        case "svg": return "image/svg+xml"
        case "mp3": return "audio/mpeg"
        case "m4a": return "audio/mp4"
        case "wav": return "audio/wav"
        case "aac": return "audio/aac"
        case "flac": return "audio/flac"
        case "ogg", "oga": return "audio/ogg"
        case "opus": return "audio/opus"
        case "amr": return "audio/amr"
        case "caf": return "audio/x-caf"
        case "mp4", "m4v": return "video/mp4"
        case "mov": return "video/quicktime"
        case "webm": return "video/webm"
        case "mkv": return "video/x-matroska"
        case "avi": return "video/x-msvideo"
        case "3gp": return "video/3gpp"
        case "pdf": return "application/pdf"
        case "txt", "log": return "text/plain; charset=utf-8"
        case "md": return "text/markdown; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "csv": return "text/csv; charset=utf-8"
        case "xml": return "application/xml"
        case "html", "htm": return "text/html; charset=utf-8"
        case "doc": return "application/msword"
        case "docx": return "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        case "xls": return "application/vnd.ms-excel"
        case "xlsx": return "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        case "ppt": return "application/vnd.ms-powerpoint"
        case "pptx": return "application/vnd.openxmlformats-officedocument.presentationml.presentation"
        case "zip": return "application/zip"
        case "gz": return "application/gzip"
        case "tar": return "application/x-tar"
        case "7z": return "application/x-7z-compressed"
        case "rar": return "application/vnd.rar"
        case "dmg": return "application/x-apple-diskimage"
        case "apk": return "application/vnd.android.package-archive"
        default: return "application/octet-stream"
        }
    }

    /// 是否支持服务端安全生成缩略图及灯箱预览的栅格图片格式（排除矢量脚本格式以防安全风险）。
    static func isPreviewableImage(_ fileName: String) -> Bool {
        let ext = (fileName as NSString).pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "bmp", "tif", "tiff", "avif"].contains(ext)
    }

    /// 浏览器可能无法直接原生解码的图片格式（如苹果高效图格式），在网页预览时自动转为通用图格式。
    static func needsTranscodeForWebPreview(_ fileName: String) -> Bool {
        let ext = (fileName as NSString).pathExtension.lowercased()
        return ["heic", "heif", "tif", "tiff", "bmp"].contains(ext)
    }

    /// 是否支持在移动网页端直接试听的音频格式。
    static func isPreviewableAudio(_ fileName: String) -> Bool {
        let ext = (fileName as NSString).pathExtension.lowercased()
        return ["mp3", "m4a", "wav", "aac", "ogg", "oga", "opus", "flac", "caf"].contains(ext)
    }

    /// 用于请求头及路径末段的严格百分号编码字符集。
    private static let percentEncodedAllowed = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"
    )

    /// 对文件名进行标准百分号编码，用于请求头与下载地址路径。
    static func percentEncodeFileName(_ fileName: String) -> String {
        let safe = TransferFilenameResolver.sanitize(fileName)
        return safe.addingPercentEncoding(withAllowedCharacters: percentEncodedAllowed) ?? "file"
    }

    /// 构造严格安全的下载文件名响应头，同时修复分号破坏头部与多中文名退化撞名问题。
    static func attachmentDisposition(fileName: String, fallbackTag: String) -> String {
        let safe = TransferFilenameResolver.sanitize(fileName)
        let encodedName = percentEncodeFileName(safe)
        let fallbackName = makeSafeASCIIFallback(safe, fallbackTag: fallbackTag)
        return "attachment; filename=\"\(fallbackName)\"; filename*=UTF-8''\(encodedName)"
    }

    /// 生成不包含敏感分隔符且在全中文场景下仍具备唯一区分度的纯英文降级文件名。
    static func makeSafeASCIIFallback(_ safeName: String, fallbackTag: String) -> String {
        let nsName = safeName as NSString
        let rawExt = nsName.pathExtension
        let rawStem = rawExt.isEmpty ? safeName : nsName.deletingPathExtension

        let cleanExt = String(rawExt.unicodeScalars.filter {
            ($0.value >= 48 && $0.value <= 57) || ($0.value >= 65 && $0.value <= 90) || ($0.value >= 97 && $0.value <= 122)
        }.prefix(16).map(Character.init))

        var lostNonASCIIOrUnsafe = false
        var stemChars: [Character] = []
        for scalar in rawStem.unicodeScalars {
            let v = scalar.value
            let isAllowed = (v >= 48 && v <= 57) || (v >= 65 && v <= 90) || (v >= 97 && v <= 122) ||
                scalar == "-" || scalar == "_" || scalar == "." || scalar == " "
            if isAllowed {
                stemChars.append(Character(scalar))
            } else {
                lostNonASCIIOrUnsafe = true
                if stemChars.last != "_" {
                    stemChars.append("_")
                }
            }
        }
        var cleanStem = String(stemChars)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ._"))
        let hasAlnum = cleanStem.unicodeScalars.contains {
            ($0.value >= 48 && $0.value <= 57) || ($0.value >= 65 && $0.value <= 90) || ($0.value >= 97 && $0.value <= 122)
        }
        let shortTag = String(fallbackTag.unicodeScalars.filter {
            ($0.value >= 48 && $0.value <= 57) || ($0.value >= 65 && $0.value <= 90) || ($0.value >= 97 && $0.value <= 122)
        }.prefix(8).map(Character.init))

        if !hasAlnum {
            cleanStem = shortTag.isEmpty ? "file" : "file-\(shortTag)"
        } else if lostNonASCIIOrUnsafe, !shortTag.isEmpty {
            cleanStem = String(cleanStem.prefix(40)) + "-" + shortTag
        } else {
            cleanStem = String(cleanStem.prefix(64))
        }
        return cleanExt.isEmpty ? cleanStem : "\(cleanStem).\(cleanExt)"
    }

    /// 使用系统图像接口按需生成极低内存占用的缩略图或兼容预览图，自动校正拍摄方向。
    static func makeJPEGImage(for fileURL: URL, maxPixelSize: Int = 200, quality: CGFloat = 0.78) -> Data? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixelSize)
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: min(1.0, max(0.3, quality))
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return mutableData as Data
    }
}

/// 零外部依赖的纯流式无压缩归档打包计划（支持通用编码文件名与超大体积格式）。
struct TransferZipArchivePlan {
    struct Entry {
        let itemID: UUID
        let fileURL: URL
        let archiveName: String
        let fileSize: UInt64
        let crc32: UInt32
        let dosTime: UInt16
        let dosDate: UInt16
        let localHeaderOffset: UInt64
        let localHeaderData: Data
    }

    let entries: [Entry]
    let centralDirectoryAndEOCD: Data
    let totalByteCount: UInt64

    private static let scanChunkSize = 256 * 1024
    private static let zip32Max: UInt64 = 0xFFFF_FFFF
    private static let zip16Max: Int = 0xFFFF
    /// 第 11 位标记文件名采用通用编码，确保中文、表情与特殊字符跨平台零乱码。
    private static let utf8Flag: UInt16 = 0x0800

    /// 预扫描待打包文件列表，校验可读性、流式计算校验值、自动处理重名并得出精确总字节数。
    static func build(
        items: [OutgoingTransferItem],
        onHeartbeat: () -> Void = {},
        onInvalidItem: (OutgoingTransferItem, String) -> Void = { _, _ in }
    ) -> TransferZipArchivePlan? {
        var usedNames = Set<String>()
        var entries: [Entry] = []
        var currentOffset: UInt64 = 0
        var scannedSinceBeat: UInt64 = 0

        for item in items {
            let fileURL = item.fileURL
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                  values.isRegularFile == true,
                  let actualSize = values.fileSize,
                  Int64(actualSize) == item.size else {
                onInvalidItem(item, "原文件已更改或无法读取，请在电脑上重试。")
                continue
            }
            let expectedSize = UInt64(max(0, item.size))
            guard let checksum = computeCRC32(
                fileURL: fileURL,
                expectedBytes: expectedSize,
                onChunk: { chunkBytes in
                    scannedSinceBeat += chunkBytes
                    if scannedSinceBeat >= 8 * 1024 * 1024 {
                        scannedSinceBeat = 0
                        onHeartbeat()
                    }
                }
            ) else {
                onInvalidItem(item, "无法读取原文件，请在电脑上重试。")
                continue
            }

            let archiveName = uniqueArchiveName(rawName: item.fileName, usedLowercased: &usedNames)
            let nameData = Data(archiveName.utf8)
            let (dosTime, dosDate) = dosTimestamp(from: values.contentModificationDate ?? item.createdAt)
            let localHeader = buildLocalFileHeader(
                nameData: nameData,
                crc32: checksum,
                fileSize: expectedSize,
                dosTime: dosTime,
                dosDate: dosDate
            )

            let entry = Entry(
                itemID: item.id,
                fileURL: fileURL,
                archiveName: archiveName,
                fileSize: expectedSize,
                crc32: checksum,
                dosTime: dosTime,
                dosDate: dosDate,
                localHeaderOffset: currentOffset,
                localHeaderData: localHeader
            )
            entries.append(entry)
            currentOffset += UInt64(localHeader.count) + expectedSize
        }

        guard !entries.isEmpty else { return nil }

        let cdOffset = currentOffset
        var tail = Data()
        for entry in entries {
            let nameData = Data(entry.archiveName.utf8)
            tail.append(buildCentralDirectoryHeader(entry: entry, nameData: nameData))
        }
        let cdSize = UInt64(tail.count)
        let entryCount = UInt64(entries.count)
        let needsZip64End = entries.count >= zip16Max || cdOffset >= zip32Max || cdSize >= zip32Max

        if needsZip64End {
            let zip64EOCDOffset = cdOffset + cdSize
            tail.append(buildZip64EndOfCentralDirectory(
                entryCount: entryCount,
                centralDirectorySize: cdSize,
                centralDirectoryOffset: cdOffset
            ))
            tail.append(buildZip64Locator(zip64EOCDOffset: zip64EOCDOffset))
        }

        tail.append(buildEndOfCentralDirectory(
            entryCount: entryCount,
            centralDirectorySize: cdSize,
            centralDirectoryOffset: cdOffset
        ))

        return TransferZipArchivePlan(
            entries: entries,
            centralDirectoryAndEOCD: tail,
            totalByteCount: cdOffset + UInt64(tail.count)
        )
    }

    /// 忽略大小写进行包内防重名处理，避免解压到手机或电脑文件系统时相互覆盖。
    static func uniqueArchiveName(rawName: String, usedLowercased: inout Set<String>) -> String {
        let safe = TransferFilenameResolver.sanitize(rawName)
        if usedLowercased.insert(safe.lowercased()).inserted {
            return safe
        }
        let nsName = safe as NSString
        let ext = nsName.pathExtension
        let stem = ext.isEmpty ? safe : nsName.deletingPathExtension
        for index in 1...9999 {
            let candidate = ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
            if usedLowercased.insert(candidate.lowercased()).inserted {
                return candidate
            }
        }
        let suffix = UUID().uuidString.prefix(8)
        let fallback = ext.isEmpty ? "\(stem)-\(suffix)" : "\(stem)-\(suffix).\(ext)"
        usedLowercased.insert(fallback.lowercased())
        return fallback
    }

    /// 按固定分块大小流式计算校验值并核对字节长度，确保零大块内存占用。
    private static func computeCRC32(fileURL: URL, expectedBytes: UInt64, onChunk: (UInt64) -> Void) -> UInt32? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }

        var crc: uLong = zlib.crc32(0, nil, 0)
        var totalRead: UInt64 = 0
        do {
            while true {
                guard let chunk = try handle.read(upToCount: scanChunkSize), !chunk.isEmpty else {
                    break
                }
                totalRead += UInt64(chunk.count)
                if totalRead > expectedBytes { return nil }
                chunk.withUnsafeBytes { raw in
                    guard let base = raw.bindMemory(to: Bytef.self).baseAddress else { return }
                    crc = zlib.crc32(crc, base, uInt(chunk.count))
                }
                onChunk(UInt64(chunk.count))
            }
        } catch {
            return nil
        }
        guard totalRead == expectedBytes else { return nil }
        return UInt32(truncatingIfNeeded: crc)
    }

    /// 将系统时间转换为归档规范要求的双字节时间与双字节日期格式。
    private static func dosTimestamp(from date: Date) -> (UInt16, UInt16) {
        let cal = Calendar(identifier: .gregorian)
        let comp = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, min(2107, comp.year ?? 2026))
        let month = max(1, min(12, comp.month ?? 1))
        let day = max(1, min(31, comp.day ?? 1))
        let hour = max(0, min(23, comp.hour ?? 0))
        let minute = max(0, min(59, comp.minute ?? 0))
        let second = max(0, min(59, comp.second ?? 0)) / 2
        let dosTime = UInt16((hour << 11) | (minute << 5) | second)
        let dosDate = UInt16(((year - 1980) << 9) | (month << 5) | day)
        return (dosTime, dosDate)
    }

    private static func buildLocalFileHeader(
        nameData: Data,
        crc32: UInt32,
        fileSize: UInt64,
        dosTime: UInt16,
        dosDate: UInt16
    ) -> Data {
        let needsZip64 = fileSize >= zip32Max
        var extra = Data()
        if needsZip64 {
            extra.appendLE(UInt16(0x0001))
            extra.appendLE(UInt16(16))
            extra.appendLE(fileSize)
            extra.appendLE(fileSize)
        }
        var data = Data(capacity: 30 + nameData.count + extra.count)
        data.appendLE(UInt32(0x0403_4b50))
        data.appendLE(UInt16(needsZip64 ? 45 : 20))
        data.appendLE(utf8Flag)
        data.appendLE(UInt16(0))
        data.appendLE(dosTime)
        data.appendLE(dosDate)
        data.appendLE(crc32)
        data.appendLE(needsZip64 ? UInt32(0xFFFF_FFFF) : UInt32(fileSize))
        data.appendLE(needsZip64 ? UInt32(0xFFFF_FFFF) : UInt32(fileSize))
        data.appendLE(UInt16(nameData.count))
        data.appendLE(UInt16(extra.count))
        data.append(nameData)
        data.append(extra)
        return data
    }

    private static func buildCentralDirectoryHeader(entry: Entry, nameData: Data) -> Data {
        let needsSize64 = entry.fileSize >= zip32Max
        let needsOffset64 = entry.localHeaderOffset >= zip32Max
        let needsZip64 = needsSize64 || needsOffset64
        var extraPayload = Data()
        if needsSize64 {
            extraPayload.appendLE(entry.fileSize)
            extraPayload.appendLE(entry.fileSize)
        }
        if needsOffset64 {
            extraPayload.appendLE(entry.localHeaderOffset)
        }
        var extra = Data()
        if !extraPayload.isEmpty {
            extra.appendLE(UInt16(0x0001))
            extra.appendLE(UInt16(extraPayload.count))
            extra.append(extraPayload)
        }

        let version: UInt16 = needsZip64 ? 45 : 20
        var data = Data(capacity: 46 + nameData.count + extra.count)
        data.appendLE(UInt32(0x0201_4b50))
        data.appendLE(UInt16((3 << 8) | version))
        data.appendLE(version)
        data.appendLE(utf8Flag)
        data.appendLE(UInt16(0))
        data.appendLE(entry.dosTime)
        data.appendLE(entry.dosDate)
        data.appendLE(entry.crc32)
        data.appendLE(needsSize64 ? UInt32(0xFFFF_FFFF) : UInt32(entry.fileSize))
        data.appendLE(needsSize64 ? UInt32(0xFFFF_FFFF) : UInt32(entry.fileSize))
        data.appendLE(UInt16(nameData.count))
        data.appendLE(UInt16(extra.count))
        data.appendLE(UInt16(0))
        data.appendLE(UInt16(0))
        data.appendLE(UInt16(0))
        data.appendLE(UInt32(0o100644 << 16))
        data.appendLE(needsOffset64 ? UInt32(0xFFFF_FFFF) : UInt32(entry.localHeaderOffset))
        data.append(nameData)
        data.append(extra)
        return data
    }

    private static func buildZip64EndOfCentralDirectory(
        entryCount: UInt64,
        centralDirectorySize: UInt64,
        centralDirectoryOffset: UInt64
    ) -> Data {
        var data = Data(capacity: 56)
        data.appendLE(UInt32(0x0606_4b50))
        data.appendLE(UInt64(44))
        data.appendLE(UInt16((3 << 8) | 45))
        data.appendLE(UInt16(45))
        data.appendLE(UInt32(0))
        data.appendLE(UInt32(0))
        data.appendLE(entryCount)
        data.appendLE(entryCount)
        data.appendLE(centralDirectorySize)
        data.appendLE(centralDirectoryOffset)
        return data
    }

    private static func buildZip64Locator(zip64EOCDOffset: UInt64) -> Data {
        var data = Data(capacity: 20)
        data.appendLE(UInt32(0x0706_4b50))
        data.appendLE(UInt32(0))
        data.appendLE(zip64EOCDOffset)
        data.appendLE(UInt32(1))
        return data
    }

    private static func buildEndOfCentralDirectory(
        entryCount: UInt64,
        centralDirectorySize: UInt64,
        centralDirectoryOffset: UInt64
    ) -> Data {
        var data = Data(capacity: 22)
        data.appendLE(UInt32(0x0605_4b50))
        data.appendLE(UInt16(0))
        data.appendLE(UInt16(0))
        data.appendLE(entryCount >= UInt64(zip16Max) ? UInt16(0xFFFF) : UInt16(entryCount))
        data.appendLE(entryCount >= UInt64(zip16Max) ? UInt16(0xFFFF) : UInt16(entryCount))
        data.appendLE(centralDirectorySize >= zip32Max ? UInt32(0xFFFF_FFFF) : UInt32(centralDirectorySize))
        data.appendLE(centralDirectoryOffset >= zip32Max ? UInt32(0xFFFF_FFFF) : UInt32(centralDirectoryOffset))
        data.appendLE(UInt16(0))
        return data
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ value: UInt64) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
