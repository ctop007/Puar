import AppKit
import Foundation
import SwiftUI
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

        // 6. 验证安全守卫严禁删除扫描根目录、项目根目录或带版本库的源码目录本身。
        XCTAssertFalse(CleanerSafetyGuard.canSafelyClean(target: workspaceRoot, allowedRoots: [workspaceRoot]))
        XCTAssertFalse(CleanerSafetyGuard.canSafelyClean(target: flutterProj, allowedRoots: [workspaceRoot]))
        XCTAssertTrue(CleanerSafetyGuard.canSafelyClean(target: cmakeRealBuild, allowedRoots: [workspaceRoot]))
    }

    // MARK: - 控制器排序、非空生态聚合与精准勾选测试

    @MainActor
    func testControllerSortingEcosystemSummaryAndQuickSelection() throws {
        let suiteName = "CleanerControllerTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let fakeHome = FileManager.default.temporaryDirectory.appendingPathComponent(suiteName, isDirectory: true)
        let controller = CleanerController(userDefaults: defaults, homeDirectory: fakeHome, autoDetectDefaults: false)

        let now = Date()
        let projects = Self.makeSampleProjects(home: fakeHome, now: now)
        let systemItems = Self.makeSampleSystemItems(home: fakeHome, now: now)
        let disk = DiskVolumeSnapshot(
            volumeName: "Macintosh HD",
            totalBytes: 1_000_000_000_000,
            availableBytes: 86_400_000_000
        )

        controller.loadScannedResults(
            systemItems: systemItems,
            projectEntries: projects,
            scanDate: now,
            diskSnapshot: disk
        )

        // 1. 验证默认按占用体积降序排列。
        XCTAssertEqual(controller.projectSortOrder, .sizeDescending)
        XCTAssertEqual(controller.filteredProjectEntries.first?.projectName, "aimoss")

        // 2. 验证按闲置时长排序后，最久未活跃的项目排在最前。
        controller.projectSortOrder = .oldestActivity
        XCTAssertEqual(controller.filteredProjectEntries.first?.projectName, "legacy_portal")

        // 3. 验证按名称排序。
        controller.projectSortOrder = .nameAscending
        XCTAssertEqual(controller.filteredProjectEntries.first?.projectName, "aimoss")

        // 4. 验证生态汇总仅包含真实存在的非空生态，且按体积降序排列（排除 0 项目生态）。
        let summaries = controller.availableEcosystemSummaries
        XCTAssertEqual(summaries.map(\.ecosystem), [.flutter, .rust, .web])
        XCTAssertFalse(summaries.contains { $0.ecosystem == .cpp })
        XCTAssertFalse(summaries.contains { $0.ecosystem == .unity })

        // 5. 验证快捷预设状态切换与单项目精准勾选。
        XCTAssertEqual(controller.activeSelectionPreset, .recommended)
        controller.selectInactiveProjectsOnly(olderThanDays: 7)
        XCTAssertEqual(controller.activeSelectionPreset, .inactiveProjects7Days)

        let targetProject = try XCTUnwrap(projects.first { $0.projectName == "aimoss" })
        controller.selectOnlyProject(targetProject)
        XCTAssertEqual(controller.activeSelectionPreset, .custom)
        XCTAssertTrue(controller.selectedSystemItemIDs.isEmpty)
        XCTAssertEqual(controller.selectedArtifactIDs, Set(targetProject.artifacts.map(\.id)))

        controller.selectProjectBuildCachesOnly(targetProject)
        let deps = targetProject.artifacts.filter(\.isDependencyDirectory).map(\.id)
        for depID in deps {
            XCTAssertFalse(controller.selectedArtifactIDs.contains(depID))
        }

        // 若环境变量指定了预览输出目录，则导出浅色/深色与不同主题色的真实界面快照供视觉审查。
        if let outputDirPath = ProcessInfo.processInfo.environment["PUAR_CLEANER_PREVIEW_DIR"], !outputDirPath.isEmpty {
            let outputDir = URL(fileURLWithPath: outputDirPath, isDirectory: true)
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

            controller.projectSortOrder = .sizeDescending
            controller.activeTab = .overview
            controller.applyRecommendedSafeSelection()

            let originalRGB = HandworkTheme.shared.palette.rgb
            defer { HandworkTheme.shared.select(originalRGB) }

            // 1. 浅色 + 石墨主题（对齐用户截图中的外观）
            HandworkTheme.shared.select(0x586472)
            try Self.renderPreview(
                view: WorkspaceCleanerView(model: controller),
                size: CGSize(width: 980, height: 760),
                appearanceName: .aqua,
                to: outputDir.appendingPathComponent("cleaner-light-graphite.png")
            )

            // 2. 浅色 + 品牌松绿默认主题
            HandworkTheme.shared.select(AccentPalette.defaultRGB)
            try Self.renderPreview(
                view: WorkspaceCleanerView(model: controller),
                size: CGSize(width: 980, height: 760),
                appearanceName: .aqua,
                to: outputDir.appendingPathComponent("cleaner-light-pine.png")
            )

            // 3. 深色 + 品牌松绿主题
            try Self.renderPreview(
                view: WorkspaceCleanerView(model: controller),
                size: CGSize(width: 980, height: 760),
                appearanceName: .darkAqua,
                to: outputDir.appendingPathComponent("cleaner-dark-pine.png")
            )

            // 4. 浅色 + 系统与工具视图
            controller.activeTab = .systemJunk
            try Self.renderPreview(
                view: WorkspaceCleanerView(model: controller),
                size: CGSize(width: 980, height: 760),
                appearanceName: .aqua,
                to: outputDir.appendingPathComponent("cleaner-system-tab.png")
            )

            // 5. 浅色 + 未扫描欢迎首屏
            let emptyController = CleanerController(userDefaults: defaults, homeDirectory: fakeHome, autoDetectDefaults: false)
            try Self.renderPreview(
                view: WorkspaceCleanerView(model: emptyController),
                size: CGSize(width: 980, height: 760),
                appearanceName: .aqua,
                to: outputDir.appendingPathComponent("cleaner-welcome.png")
            )
        }
    }

    @MainActor
    private static func renderPreview<V: View>(
        view: V,
        size: CGSize,
        appearanceName: NSAppearance.Name,
        to url: URL
    ) throws {
        _ = NSApplication.shared
        let appearance = NSAppearance(named: appearanceName)
        let framed = VStack(alignment: .leading, spacing: 14) {
            Text("空间清理")
                .font(HandworkStyle.pageTitle)
                .foregroundStyle(HandworkStyle.textPrimary)
            view
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 24)
        .padding(.top, 17)
        .padding(.bottom, 16)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(HandworkStyle.canvas)
        .environment(\.colorScheme, appearanceName == .darkAqua ? .dark : .light)

        let hosting = NSHostingView(rootView: framed)
        hosting.appearance = appearance
        hosting.frame = CGRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.contentView = hosting
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            throw NSError(domain: "CleanerPreview", code: 1)
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "CleanerPreview", code: 2)
        }
        try pngData.write(to: url)
        window.orderOut(nil)
    }

    private static func makeSampleProjects(home: URL, now: Date) -> [ProjectBuildCleanEntry] {
        let aimossRoot = home.appendingPathComponent("projects/hezehai/flutter/aimoss", isDirectory: true)
        let aigsmRoot = home.appendingPathComponent("projects/hezehai/rust/offline-rs/flutter_aigsm", isDirectory: true)
        let exampleRoot = home.appendingPathComponent("projects/hezehai/rust/offline-rs/offline_translate_plugin/example", isDirectory: true)
        let webRoot = home.appendingPathComponent("projects/studio/legacy_portal", isDirectory: true)
        let rustRoot = home.appendingPathComponent("projects/core/whisper_engine", isDirectory: true)

        return [
            ProjectBuildCleanEntry(
                projectName: "aimoss",
                projectRoot: aimossRoot,
                ecosystem: .flutter,
                lastActiveAt: now.addingTimeInterval(-900),
                artifacts: [
                    ProjectArtifactDir(relativePath: ".dart_tool", url: aimossRoot.appendingPathComponent(".dart_tool"), allocatedBytes: 11_270_000_000, kindLabel: "Dart 编译与工具缓存"),
                    ProjectArtifactDir(relativePath: "build", url: aimossRoot.appendingPathComponent("build"), allocatedBytes: 9_010_000_000, kindLabel: "编译产物缓存"),
                    ProjectArtifactDir(relativePath: "android/.gradle", url: aimossRoot.appendingPathComponent("android/.gradle"), allocatedBytes: 84_700_000, kindLabel: "Android 宿主 Gradle 缓存"),
                    ProjectArtifactDir(relativePath: "ios/Pods", url: aimossRoot.appendingPathComponent("ios/Pods"), allocatedBytes: 41_300_000, kindLabel: "依赖目录 · pod install 可恢复", isDependencyDirectory: true)
                ],
                specificBadgeTitle: "Flutter"
            ),
            ProjectBuildCleanEntry(
                projectName: "flutter_aigsm",
                projectRoot: aigsmRoot,
                ecosystem: .flutter,
                lastActiveAt: now.addingTimeInterval(-86_400),
                artifacts: [
                    ProjectArtifactDir(relativePath: "build", url: aigsmRoot.appendingPathComponent("build"), allocatedBytes: 10_810_000_000, kindLabel: "编译产物缓存"),
                    ProjectArtifactDir(relativePath: ".dart_tool", url: aigsmRoot.appendingPathComponent(".dart_tool"), allocatedBytes: 6_030_000_000, kindLabel: "Dart 编译与工具缓存"),
                    ProjectArtifactDir(relativePath: "ios/Pods", url: aigsmRoot.appendingPathComponent("ios/Pods"), allocatedBytes: 1_870_000_000, kindLabel: "依赖目录 · pod install 可恢复", isDependencyDirectory: true),
                    ProjectArtifactDir(relativePath: "android/.gradle", url: aigsmRoot.appendingPathComponent("android/.gradle"), allocatedBytes: 124_600_000, kindLabel: "Android 宿主 Gradle 缓存"),
                    ProjectArtifactDir(relativePath: "android/build", url: aigsmRoot.appendingPathComponent("android/build"), allocatedBytes: 168_000, kindLabel: "Android 工程构建产物")
                ],
                specificBadgeTitle: "Flutter"
            ),
            ProjectBuildCleanEntry(
                projectName: "example",
                projectRoot: exampleRoot,
                ecosystem: .flutter,
                lastActiveAt: now.addingTimeInterval(-18 * 3_600),
                artifacts: [
                    ProjectArtifactDir(relativePath: "build", url: exampleRoot.appendingPathComponent("build"), allocatedBytes: 6_640_000_000, kindLabel: "编译产物缓存"),
                    ProjectArtifactDir(relativePath: "ios/Pods", url: exampleRoot.appendingPathComponent("ios/Pods"), allocatedBytes: 1_360_000_000, kindLabel: "依赖目录 · pod install 可恢复", isDependencyDirectory: true)
                ],
                specificBadgeTitle: "Flutter"
            ),
            ProjectBuildCleanEntry(
                projectName: "legacy_portal",
                projectRoot: webRoot,
                ecosystem: .web,
                lastActiveAt: now.addingTimeInterval(-64 * 86_400),
                artifacts: [
                    ProjectArtifactDir(relativePath: ".next", url: webRoot.appendingPathComponent(".next"), allocatedBytes: 1_450_000_000, kindLabel: "Next.js 编译产物缓存"),
                    ProjectArtifactDir(relativePath: "node_modules", url: webRoot.appendingPathComponent("node_modules"), allocatedBytes: 920_000_000, kindLabel: "依赖目录 · 重新 install 可恢复", isDependencyDirectory: true)
                ],
                specificBadgeTitle: "Web · Node.js"
            ),
            ProjectBuildCleanEntry(
                projectName: "whisper_engine",
                projectRoot: rustRoot,
                ecosystem: .rust,
                lastActiveAt: now.addingTimeInterval(-12 * 86_400),
                artifacts: [
                    ProjectArtifactDir(relativePath: "target", url: rustRoot.appendingPathComponent("target"), allocatedBytes: 4_820_000_000, kindLabel: "Cargo 编译目标产物缓存")
                ],
                isCurrentRunningRepo: true,
                specificBadgeTitle: "Rust · Cargo"
            )
        ]
    }

    private static func makeSampleSystemItems(home: URL, now: Date) -> [SystemJunkItem] {
        [
            SystemJunkItem(
                category: .xcodeGlobal,
                title: "Xcode 全局编译派生数据 (DerivedData)",
                subtitle: "~/Library/Developer/Xcode/DerivedData",
                url: home.appendingPathComponent("Library/Developer/Xcode/DerivedData"),
                allocatedBytes: 18_420_000_000,
                lastModified: now.addingTimeInterval(-3_600),
                recommended: true
            ),
            SystemJunkItem(
                category: .xcodeGlobal,
                title: "Xcode 历史打包归档 (Archives)",
                subtitle: "~/Library/Developer/Xcode/Archives",
                url: home.appendingPathComponent("Library/Developer/Xcode/Archives"),
                allocatedBytes: 4_120_000_000,
                lastModified: now.addingTimeInterval(-40 * 86_400),
                recommended: false,
                cautionNote: "历史打包归档，请确认无需符号化后再勾选"
            ),
            SystemJunkItem(
                category: .packageCaches,
                title: "Homebrew 软件包下载缓存",
                subtitle: "~/Library/Caches/Homebrew",
                url: home.appendingPathComponent("Library/Caches/Homebrew"),
                allocatedBytes: 6_350_000_000,
                lastModified: now.addingTimeInterval(-5 * 86_400),
                recommended: true
            ),
            SystemJunkItem(
                category: .packageCaches,
                title: "pnpm 全局存储仓库缓存 (pnpm store)",
                subtitle: "~/Library/pnpm/store",
                url: home.appendingPathComponent("Library/pnpm/store"),
                allocatedBytes: 5_810_000_000,
                lastModified: now.addingTimeInterval(-2 * 86_400),
                recommended: true
            ),
            SystemJunkItem(
                category: .appCaches,
                title: "Chrome 浏览器缓存 (Google/Chrome)",
                subtitle: "~/Library/Caches/Google/Chrome",
                url: home.appendingPathComponent("Library/Caches/Google/Chrome"),
                allocatedBytes: 2_980_000_000,
                lastModified: now.addingTimeInterval(-600),
                recommended: true
            ),
            SystemJunkItem(
                category: .trash,
                title: "废纸篓 (14 个待清空项)",
                subtitle: "~/.Trash",
                url: home.appendingPathComponent(".Trash"),
                allocatedBytes: 3_110_000_000,
                lastModified: now.addingTimeInterval(-10_800),
                recommended: false,
                cautionNote: "清空废纸篓后不可还原"
            )
        ]
    }
}
