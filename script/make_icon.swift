// swift script/make_icon.swift [输出.icns 或图标集目录] [母版.png]
// 默认读取 Resources/AppIcon.png，写入 Resources/AppIcon.icns。
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct IconError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func generate() throws {
    let files = FileManager.default
    let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Resources")
    let arguments = Array(CommandLine.arguments.dropFirst())
    guard arguments.count <= 2 else {
        throw IconError(message: "用法：swift script/make_icon.swift [输出.icns 或图标集目录] [母版.png]")
    }
    let target = arguments.first.map { URL(fileURLWithPath: $0) } ?? resources.appendingPathComponent("AppIcon.icns")
    let master = arguments.count == 2 ? URL(fileURLWithPath: arguments[1]) : resources.appendingPathComponent("AppIcon.png")
    guard let source = CGImageSourceCreateWithURL(master as CFURL, nil),
          CGImageSourceGetType(source) as String? == UTType.png.identifier,
          let original = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        throw IconError(message: "无法读取 PNG 图标母版：\(master.path)")
    }
    guard original.width == original.height, original.width >= 1024 else {
        throw IconError(message: "图标母版须为正方形，边长至少 1024 像素。当前为 \(original.width) × \(original.height)。")
    }
    guard target.standardizedFileURL != master.standardizedFileURL else {
        throw IconError(message: "母版和输出不能指向同一文件。")
    }

    let work = files.temporaryDirectory.appendingPathComponent("shoubian-icons-" + UUID().uuidString, isDirectory: true)
    let icons = work.appendingPathComponent("AppIcon.iconset", isDirectory: true)
    try files.createDirectory(at: icons, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: work) }

    let input = CIImage(cgImage: original)
    let context = CIContext(options: [.useSoftwareRenderer: true])
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    for points in [16, 32, 128, 256, 512] {
        for density in [1, 2] {
            let pixels = points * density
            let bounds = CGRect(x: 0, y: 0, width: pixels, height: pixels)
            let image: CIImage
            if pixels == original.width {
                image = input
            } else {
                // 每档直接从母版重采样，保留透明边缘，避免连续缩小损失细节。
                image = input.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [
                    kCIInputScaleKey: CGFloat(pixels) / CGFloat(original.width),
                    kCIInputAspectRatioKey: 1.0
                ]).cropped(to: bounds)
            }
            let filename = "icon_\(points)x\(points)" + (density == 2 ? "@2x.png" : ".png")
            try context.writePNGRepresentation(of: image, to: icons.appendingPathComponent(filename),
                                               format: .RGBA8, colorSpace: colorSpace)
        }
    }

    if target.pathExtension.lowercased() == "icns" {
        let result = work.appendingPathComponent("AppIcon.icns")
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        tool.arguments = ["-c", "icns", icons.path, "-o", result.path]
        try tool.run()
        tool.waitUntilExit()
        guard tool.terminationStatus == 0 else { throw IconError(message: "iconutil 生成 ICNS 失败。") }
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contentsOf: result).write(to: target, options: .atomic)
    } else {
        // 兼容原命令传入图标集目录的用法，并保留目录中的其他文件。
        try files.createDirectory(at: target, withIntermediateDirectories: true)
        for file in try files.contentsOfDirectory(at: icons, includingPropertiesForKeys: nil) {
            try Data(contentsOf: file).write(to: target.appendingPathComponent(file.lastPathComponent), options: .atomic)
        }
    }
}

do {
    try generate()
} catch {
    FileHandle.standardError.write(Data(("图标生成失败：" + error.localizedDescription + "\n").utf8))
    exit(EXIT_FAILURE)
}
