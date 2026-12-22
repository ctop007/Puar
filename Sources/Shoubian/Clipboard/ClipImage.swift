import AppKit
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 缓存剪贴板缩略图解码结果，避免滚动与视图刷新时重复解码 PNG 字节。
@MainActor
enum ClipThumbnailCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let store = NSCache<NSString, NSImage>()
        store.countLimit = 96
        return store
    }()

    static func image(for id: UUID, data: Data) -> NSImage? {
        let key = id.uuidString as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let decoded = NSImage(data: data) else { return nil }
        cache.setObject(decoded, forKey: key)
        return decoded
    }

    static func removeAll() {
        cache.removeAllObjects()
    }
}

/// 在剪贴板存储队列中准备图像，列表查询只返回缩略图。
struct ClipImage {
    let png: Data
    let thumbnail: Data
    let title: String
    let digest: String

    static let maxInputBytes = 256 * 1024 * 1024
    static let maxStoredBytes = 64 * 1024 * 1024
    static let historyBytes = 256 * 1024 * 1024

    init?(data: Data) {
        let decoded: (png: Data, thumbnail: Data, title: String, digest: String)? = autoreleasepool {
            guard !data.isEmpty, data.count <= Self.maxInputBytes,
                  let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let w = metadata[kCGImagePropertyPixelWidth] as? Int, let h = metadata[kCGImagePropertyPixelHeight] as? Int,
                  w > 0, h > 0, w <= 64_000_000 / h,
                  let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 192,
                    kCGImageSourceShouldCache: false
                  ] as CFDictionary), let preview = try? CapturePNG.encode(small) else { return nil }
            let isPNG = CGImageSourceGetType(source) as String? == UTType.png.identifier
            let orientation = metadata[kCGImagePropertyOrientation] as? Int ?? 1
            let storedPNG: Data
            if isPNG && orientation == 1 { storedPNG = data }
            else {
                let image = orientation == 1 ? CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) :
                    CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: max(w, h),
                        kCGImageSourceShouldCache: false
                    ] as CFDictionary)
                guard let image, let encoded = try? CapturePNG.encode(image) else { return nil }
                storedPNG = encoded
            }
            guard storedPNG.count <= Self.maxStoredBytes else { return nil }
            let rotated = (5...8).contains(orientation)
            let title = "图片 · \(rotated ? h : w) × \(rotated ? w : h)"
            let digest = Data(SHA256.hash(data: storedPNG)).base64EncodedString()
            return (storedPNG, preview, title, digest)
        }
        guard let decoded else { return nil }
        png = decoded.png
        thumbnail = decoded.thumbnail
        title = decoded.title
        digest = decoded.digest
    }
}
