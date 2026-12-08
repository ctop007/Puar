// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Puar",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "Puar", targets: ["Shoubian"]),
               .executable(name: "PuarFinder", targets: ["PuarFinder"])],
    targets: [
        .target(name: "FinderMenuKit"),
        .executableTarget(name: "Shoubian", dependencies: ["FinderMenuKit"]),
        .executableTarget(name: "PuarFinder", dependencies: ["FinderMenuKit"],
                          swiftSettings: [.unsafeFlags(["-application-extension"])],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])]),
        .testTarget(name: "ShoubianTests", dependencies: ["Shoubian", "FinderMenuKit"])
    ],
    swiftLanguageModes: [.v5]
)
