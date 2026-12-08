import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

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
        guard !data.isEmpty, data.count <= Self.maxInputBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = metadata[kCGImagePropertyPixelWidth] as? Int, let h = metadata[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 64_000_000 / h,
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 192
              ] as CFDictionary), let preview = try? CapturePNG.encode(small) else { return nil }
        let isPNG = CGImageSourceGetType(source) as String? == UTType.png.identifier
        let orientation = metadata[kCGImagePropertyOrientation] as? Int ?? 1
        if isPNG && orientation == 1 { png = data }
        else {
            let image = orientation == 1 ? CGImageSourceCreateImageAtIndex(source, 0, nil) :
                CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: max(w, h)
                ] as CFDictionary)
            guard let image, let encoded = try? CapturePNG.encode(image) else { return nil }
            png = encoded
        }
        guard png.count <= Self.maxStoredBytes else { return nil }
        thumbnail = preview
        let rotated = (5...8).contains(orientation)
        title = "图片 · \(rotated ? h : w) × \(rotated ? w : h)"
        digest = Data(SHA256.hash(data: png)).base64EncodedString()
    }
}
