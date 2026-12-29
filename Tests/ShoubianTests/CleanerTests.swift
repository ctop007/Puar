import Foundation
import XCTest
@testable import Shoubian

final class CleanerTests: XCTestCase {

    // MARK: - 系统垃圾保护黑名单与符号链接不穿透安全测试

    func testSystemJunkProtectionBlacklistAndSymlinkIsolation() throws {
        let fm = FileManager.default
        let fakeHome = fm.temporaryDirectory.appendingPathComponent("CleanerHome-" + UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: fakeHome) }

        // 1. 验证个人重要目录永久处于禁止清理黑名单。
        let docsFile = fakeHome.appendingPathComponent("Documents/重要合同.pdf")
        let keychainDir = fakeHome.appendingPathComponent("Library/Keychains/login.keychain-db")
        let prefsFile = fakeHome.appendingPathComponent("Library/Preferences/com.apple.Finder.plist")
        XCTAssertTrue(SystemJunkScanner.isForbiddenSystemJunkTarget(docsFile, homeDirectory: fakeHome))
        XCTAssertTrue(SystemJunkScanner.isForbiddenSystemJunkTarget(keychainDir, homeDirectory: fakeHome))
        XCTAssertTrue(SystemJunkScanner.isForbiddenSystemJunkTarget(prefsFile, homeDirectory: fakeHome))

        // 2. 验证关键系统服务与 Puar 自身缓存目录受保护。
        XCTAssertTrue(SystemJunkScanner.isProtectedSystemCacheName("CloudKit"))
        XCTAssertTrue(SystemJunkScanner.isProtectedSystemCacheName("com.apple.bird"))
        XCTAssertTrue(SystemJunkScanner.isProtectedSystemCacheName("com.tiwei.puar"))

        // 3. 验证符号链接隔离：缓存目录内的软链指向外部重要目录时，绝不跟随软链统计或穿透。
        let importantOutside = fakeHome.appendingPathComponent("Documents/ImportantPhotos", isDirectory: true)
        try fm.createDirectory(at: importantOutside, withIntermediateDirectories: true)
        try Data(repeating: 0xAA, count: 64 * 1024).write(to: importantOutside.appendingPathComponent("family.jpg"))

        let safeCacheDir = fakeHome.appendingPathComponent("Library/Caches/com.example.demoapp", isDirectory: true)
        try fm.createDirectory(at: safeCacheDir, withIntermediateDirectories: true)
        try Data(repeating: 0xBB, count: 4096).write(to: safeCacheDir.appendingPathComponent("thumb.cache"))
        let symlinkInsideCache = safeCacheDir.appendingPathComponent("linked_photos")
        try fm.createSymbolicLink(at: symlinkInsideCache, withDestinationURL: importantOutside)

        XCTAssertTrue(DiskAllocationMeasurer.isSymbolicLink(symlinkInsideCache))
        let measured = try DiskAllocationMeasurer.measure(at: safeCacheDir)
        // 统计结果仅包含 thumb.cache，绝不能把软链指向的 64KB 照片累加进来。
        XCTAssertLessThan(measured.allocatedBytes, 32 * 1024)
    }

    // MARK: - 多语言构建缓存双重指纹识别与防误删边界测试

    func testMultiLanguageBuildCacheFingerprintsAndAntiMisdeletion() throws {
        let fm = FileManager.default
        let workspaceRoot = fm.temporaryDirectory.appendingPathComponent("DevProjects-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: workspaceRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workspaceRoot) }

        // 1. 普通非项目文件夹即使含有名叫 build / target / dist 的目录，因无工程锚点清单绝不可被识别！
        let userPersonalFolder = workspaceRoot.appendingPathComponent("我的个人设计稿", isDirectory: true)
        let userBuildNamedFolder = userPersonalFolder.appendingPathComponent("build", isDirectory: true)
        try fm.createDirectory(at: userBuildNamedFolder, withIntermediateDirectories: true)
        try Data("设计原稿".utf8).write(to: userBuildNamedFolder.appendingPathComponent("poster.psd"))

        // 2. Flutter 项目：含 pubspec.yaml -> 准确识别 build 与 .dart_tool。
        let flutterProj = workspaceRoot.appendingPathComponent("flutter_shop", isDirectory: true)
        try fm.createDirectory(at: flutterProj.appendingPathComponent("build"), withIntermediateDirectories: true)
        try fm.createDirectory(at: flutterProj.appendingPathComponent(".dart_tool"), withIntermediateDirectories: true)
        try fm.createDirectory(at: flutterProj.appendingPathComponent("lib"), withIntermediateDirectories: true)
        try Data("name: flutter_shop\n".utf8).write(to: flutterProj.appendingPathComponent("pubspec.yaml"))
        try Data(repeating: 0x11, count: 8192).write(to: flutterProj.appendingPathComponent("build/app.dill"))
        try Data(repeating: 0x22, count: 4096).write(to: flutterProj.appendingPathComponent(".dart_tool/package_config.json"))
        try Data("void main() {}".utf8).write(to: flutterProj.appendingPathComponent("lib/main.dart"))

        // 3. C++ CMake 项目：含 CMakeLists.txt
        // - cmake-build-debug 含 CMakeCache.txt -> 应识别为构建缓存；
        // - build_important_assets 不含 CMake 指纹 -> 严禁被误判为构建垃圾！
        let cppProj = workspaceRoot.appendingPathComponent("engine_cpp", isDirectory: true)
        let cmakeRealBuild = cppProj.appendingPathComponent("cmake-build-debug", isDirectory: true)
        let cppHandcraftedDir = cppProj.appendingPathComponent("build_important_assets", isDirectory: true)
        try fm.createDirectory(at: cmakeRealBuild, withIntermediateDirectories: true)
        try fm.createDirectory(at: cppHandcraftedDir, withIntermediateDirectories: true)
        try Data("cmake_minimum_required(VERSION 3.20)\n".utf8).write(to: cppProj.appendingPathComponent("CMakeLists.txt"))
        try Data("CMAKE_CACHEFILE_DIR:INTERNAL=/tmp\n".utf8).write(to: cmakeRealBuild.appendingPathComponent("CMakeCache.txt"))
        try Data(repeating: 0x33, count: 16384).write(to: cmakeRealBuild.appendingPathComponent("libengine.a"))
        try Data("手工美术资源".utf8).write(to: cppHandcraftedDir.appendingPathComponent("shader.glsl"))

        // 4. Web 前端项目：含 package.json（带 build 脚本）-> 识别 .next 与 node_modules（区分依赖标签）。
        let webProj = workspaceRoot.appendingPathComponent("next_portal", isDirectory: true)
        try fm.createDirectory(at: webProj.appendingPathComponent(".next"), withIntermediateDirectories: true)
        try fm.createDirectory(at: webProj.appendingPathComponent("node_modules/react"), withIntermediateDirectories: true)
        try Data(#"{"name":"next_portal","scripts":{"build":"next build"}}"#.utf8)
            .write(to: webProj.appendingPathComponent("package.json"))
        try Data(repeating: 0x44, count: 8192).write(to: webProj.appendingPathComponent(".next/trace"))
        try Data(repeating: 0x55, count: 8192).write(to: webProj.appendingPathComponent("node_modules/react/index.js"))

        // 5. Rust 项目：含 Cargo.toml 且 target 含 CACHEDIR.TAG -> 识别 target。
        let rustProj = workspaceRoot.appendingPathComponent("rust_core", isDirectory: true)
        try fm.createDirectory(at: rustProj.appendingPathComponent("target/debug"), withIntermediateDirectories: true)
        try Data("[package]\nname = \"rust_core\"\n".utf8).write(to: rustProj.appendingPathComponent("Cargo.toml"))
        try Data("Signature: 8a477f597d28d172789f06886806bc55".utf8)
            .write(to: rustProj.appendingPathComponent("target/CACHEDIR.TAG"))

        let scanner = ProjectBuildCacheScanner(currentRunningRepo: nil)
        let results = try scanner.scan(roots: [workspaceRoot])

        // 核对扫描结果：绝不包含非项目的「我的个人设计稿」
        XCTAssertFalse(results.contains { $0.projectName == "我的个人设计稿" })

        let flutterEntry = try XCTUnwrap(results.first { $0.projectName == "flutter_shop" })
        XCTAssertEqual(flutterEntry.ecosystem, .flutter)
        XCTAssertEqual(Set(flutterEntry.artifacts.map(\.relativePath)), Set(["build", ".dart_tool"]))
        XCTAssertFalse(flutterEntry.artifacts.contains { $0.relativePath == "lib" })

        let cppEntry = try XCTUnwrap(results.first { $0.projectName == "engine_cpp" })
        XCTAssertEqual(cppEntry.ecosystem, .cpp)
        XCTAssertEqual(cppEntry.artifacts.map(\.relativePath), ["cmake-build-debug"], "不含 CMake 指纹的目录绝不能被识别为垃圾")

        let webEntry = try XCTUnwrap(results.first { $0.projectName == "next_portal" })
        XCTAssertEqual(webEntry.ecosystem, .web)
        let nodeModules = try XCTUnwrap(webEntry.artifacts.first { $0.relativePath == "node_modules" })
        XCTAssertTrue(nodeModules.isDependencyDirectory, "node_modules 应明确标记为依赖目录供用户按需选择")

        let rustEntry = try XCTUnwrap(results.first { $0.projectName == "rust_core" })
        XCTAssertEqual(rustEntry.ecosystem, .rust)

        // 6. 验证 CleanerSafetyGuard 严禁删除扫描根目录、项目根目录或带 .git 的源码库本身。
        XCTAssertFalse(CleanerSafetyGuard.canSafelyClean(target: workspaceRoot, allowedRoots: [workspaceRoot]))
        XCTAssertFalse(CleanerSafetyGuard.canSafelyClean(target: flutterProj, allowedRoots: [workspaceRoot]))
        XCTAssertTrue(CleanerSafetyGuard.canSafelyClean(target: cmakeRealBuild, allowedRoots: [workspaceRoot]))
    }
}
