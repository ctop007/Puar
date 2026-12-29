// swift-tools-version: 6.0
// Puar iOS 原生主应用与自定义快捷键盘扩展共享的核心跨端互联协议与同步引擎包
import PackageDescription

let package = Package(
    name: "PuarShared",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "PuarShared",
            targets: ["PuarShared"]
        )
    ],
    targets: [
        .target(
            name: "PuarShared",
            path: "Sources/PuarShared"
        ),
        .testTarget(
            name: "PuarSharedTests",
            dependencies: ["PuarShared"],
            path: "Tests/PuarSharedTests"
        )
    ]
)
