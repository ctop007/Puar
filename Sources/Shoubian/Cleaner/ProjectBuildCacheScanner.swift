import Darwin
import Foundation

// ── 清理执行前二次安全边界守卫 ──

/// 路径边界、符号链接防外跳、层级深度与版本库保护纯函数安全校验器。
enum CleanerSafetyGuard {
    /// 无论允许根目录如何配置，均绝对禁止删除的系统核心与个人隐私凭证目录。
    private static func unconditionalForbiddenPaths(homeDirectory: URL) -> [String] {
        let home = homeDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        return [
            "/",
            "/System",
            "/Library",
            "/Applications",
            "/Users",
            "/bin",
            "/sbin",
            "/usr",
            "/etc",
            "/private/etc",
            home,
            home + "/Desktop",
            home + "/Documents",
            home + "/Pictures",
            home + "/Movies",
            home + "/Music",
            home + "/Library",
            home + "/Library/Preferences",
            home + "/Library/Keychains",
            home + "/Library/Cookies",
            home + "/Library/Mail",
            home + "/Library/Messages",
            home + "/Library/Safari",
            home + "/.ssh",
            home + "/.gnupg",
            home + "/.aws"
        ]
    }

    /// 严格核验目标路径是否可安全清理：
    /// 1. 目标真实存在且自身与相对祖先链均不是符号链接外跳；
    /// 2. 目标位于允许的工程扫描根目录下至少第 2 层（绝不能是扫描根目录本身或第 1 层项目根目录本身），或位于明确的系统缓存白名单容器下至少第 1 层；
    /// 3. 目标目录本身不是版本控制目录且内部不包含 `.git` 版本库。
    static func canSafelyClean(target: URL, allowedRoots: [URL]) -> Bool {
        guard !allowedRoots.isEmpty else { return false }
        let standardizedTarget = target.standardizedFileURL

        // ① 校验目标真实存在，且目标自身绝不能是符号链接。
        guard DiskAllocationMeasurer.existsWithoutFollowingSymlink(standardizedTarget),
              !DiskAllocationMeasurer.isSymbolicLink(standardizedTarget) else {
            return false
        }

        let targetName = standardizedTarget.lastPathComponent
        if targetName.isEmpty || targetName == ".git" || targetName == ".svn" || targetName == ".hg" {
            return false
        }

        // ③ 校验目标目录内部不包含 `.git` 版本库目录或子模块索引文件。
        if containsGitRepositoryMarker(at: standardizedTarget) {
            return false
        }

        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.resolvingSymlinksInPath()
        let resolvedParent = standardizedTarget.deletingLastPathComponent().resolvingSymlinksInPath()
        let resolvedTarget = resolvedParent.appendingPathComponent(targetName)
        let resolvedTargetPath = resolvedTarget.path

        // 硬性禁区检查：绝不允许目标等于任何顶层系统或个人核心目录；对于个人媒体与密钥目录，其任何子路径也一律禁止。
        for forbidden in unconditionalForbiddenPaths(homeDirectory: home) {
            if resolvedTargetPath == forbidden {
                return false
            }
        }
        let subtreeForbidden = [
            "/System",
            "/Applications",
            home.path + "/Pictures",
            home.path + "/Movies",
            home.path + "/Music",
            home.path + "/Library/Preferences",
            home.path + "/Library/Keychains",
            home.path + "/Library/Cookies",
            home.path + "/Library/Mail",
            home.path + "/Library/Messages",
            home.path + "/Library/Safari",
            home.path + "/.ssh",
            home.path + "/.gnupg",
            home.path + "/.aws"
        ]
        for prefix in subtreeForbidden {
            if resolvedTargetPath == prefix || resolvedTargetPath.hasPrefix(prefix + "/") {
                return false
            }
        }

        // Application Support 除 CrashReporter 外一律严禁清理。
        let appSupportPath = home.appendingPathComponent("Library/Application Support", isDirectory: true).resolvingSymlinksInPath().path
        let crashReporterPath = home.appendingPathComponent("Library/Application Support/CrashReporter", isDirectory: true).resolvingSymlinksInPath().path
        if resolvedTargetPath == appSupportPath ||
            (resolvedTargetPath.hasPrefix(appSupportPath + "/") &&
             resolvedTargetPath != crashReporterPath &&
             !resolvedTargetPath.hasPrefix(crashReporterPath + "/")) {
            return false
        }

        let systemCacheContainers = Set(
            SystemJunkScanner.allowedSystemCacheContainers(homeDirectory: home)
                .map { $0.resolvingSymlinksInPath().path }
        )

        // ② 核验允许根目录归属、无符号链接逐级穿透以及最小安全层级深度。
        for rawRoot in allowedRoots {
            let standardizedRoot = rawRoot.standardizedFileURL
            // 扫描根目录自身不能是指向外部的悬空或伪造符号链接（系统顶层如 /tmp -> /private/tmp 由 resolvingSymlinksInPath 规范化）。
            if DiskAllocationMeasurer.isSymbolicLink(standardizedRoot) {
                continue
            }
            let resolvedRoot = standardizedRoot.resolvingSymlinksInPath()
            let rootPath = resolvedRoot.path
            guard !rootPath.isEmpty, rootPath != "/" else { continue }

            let requiredPrefix = rootPath.hasSuffix("/") ? rootPath : (rootPath + "/")
            guard resolvedTargetPath.hasPrefix(requiredPrefix) else { continue }

            let relativeSuffix = String(resolvedTargetPath.dropFirst(requiredPrefix.count))
            let components = relativeSuffix.split(separator: "/").map(String.init)
            guard !components.isEmpty else { continue }

            // 逐级检查从 allowedRoot 向下到 target 的每一个路径段，确认中间没有任何一级是符号链接。
            if hasIntermediateSymlink(base: resolvedRoot, relativeComponents: components) {
                continue
            }

            if systemCacheContainers.contains(rootPath) {
                // 系统缓存白名单容器下至少第 1 层，且不得命中系统关键缓存保护黑名单。
                if components.count >= 1 && !SystemJunkScanner.isForbiddenSystemJunkTarget(resolvedTarget, homeDirectory: home) {
                    return true
                }
            } else {
                // 用户工程扫描根目录下必须至少位于第 2 层（第 1 层为项目根目录，第 2 层及以下才可能是构建缓存目录）。
                if components.count >= 2 {
                    return true
                }
            }
        }

        return false
    }

    /// 针对已确认项目锚点的构建产物执行安全复核；兼顾常规工作区根目录（至少第 2 层）与用户直接添加单个项目根目录的场景。
    static func canSafelyCleanProjectArtifact(target: URL, projectRoot: URL, allowedRoots: [URL]) -> Bool {
        if canSafelyClean(target: target, allowedRoots: allowedRoots) {
            return true
        }

        // 若用户将单个工程目录本身直接添加为扫描根目录，则验证 projectRoot 确在 allowedRoots 中且 target 位于其内部至少第 1 层。
        let resolvedProjectRoot = projectRoot.standardizedFileURL.resolvingSymlinksInPath()
        let matchesDirectProjectRoot = allowedRoots.contains { root in
            !DiskAllocationMeasurer.isSymbolicLink(root.standardizedFileURL) &&
            root.standardizedFileURL.resolvingSymlinksInPath().path == resolvedProjectRoot.path
        }
        guard matchesDirectProjectRoot else { return false }

        // 单项目根目录自身绝不能是主目录或个人核心顶层目录，且必须真实包含受支持的工程锚点清单。
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.resolvingSymlinksInPath()
        if unconditionalForbiddenPaths(homeDirectory: home).contains(resolvedProjectRoot.path) {
            return false
        }
        guard ProjectBuildCacheScanner.hasRecognizedAnchorManifest(in: resolvedProjectRoot) else {
            return false
        }

        // 以该单项目的父目录作为虚拟工作区根复用完整的 2 层深度、无软链与无版本库校验。
        let syntheticWorkspaceRoot = resolvedProjectRoot.deletingLastPathComponent()
        return canSafelyClean(target: target, allowedRoots: [syntheticWorkspaceRoot])
    }

    private static func containsGitRepositoryMarker(at directory: URL) -> Bool {
        let gitMarker = directory.appendingPathComponent(".git")
        if DiskAllocationMeasurer.existsWithoutFollowingSymlink(gitMarker) {
            return true
        }
        return false
    }

    private static func hasIntermediateSymlink(base: URL, relativeComponents: [String]) -> Bool {
        var cursor = base
        for component in relativeComponents {
            cursor.appendPathComponent(component)
            if DiskAllocationMeasurer.isSymbolicLink(cursor) {
                return true
            }
        }
        return false
    }
}

// ── 多语言工程构建缓存锚点与内部指纹扫描器 ──

/// 基于工程锚点清单文件与候选目录内部构建指纹双重校验的项目缓存扫描器。
struct ProjectBuildCacheScanner: Sendable {
    /// 向下递归寻找工程根目录的最大层级深度。
    let maxSearchDepth: Int
    /// 当前正在运行或调试的应用自身源码仓库路径，用于在界面上给出醒目提示。
    let currentRunningRepo: URL?

    init(
        maxSearchDepth: Int = 6,
        currentRunningRepo: URL? = ProjectBuildCacheScanner.detectCurrentRunningRepo()
    ) {
        self.maxSearchDepth = max(1, maxSearchDepth)
        self.currentRunningRepo = currentRunningRepo?.standardizedFileURL.resolvingSymlinksInPath()
    }

    /// 自动探测当前运行进程是否处于某个开发仓库目录中。
    static func detectCurrentRunningRepo() -> URL? {
        let fm = FileManager.default
        let candidates: [URL] = [
            URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true),
            Bundle.main.bundleURL
        ]
        for start in candidates {
            var cursor = start.standardizedFileURL.resolvingSymlinksInPath()
            for _ in 0..<6 {
                if cursor.path == "/" || cursor.path.isEmpty { break }
                let pkg = cursor.appendingPathComponent("Package.swift")
                let git = cursor.appendingPathComponent(".git")
                if DiskAllocationMeasurer.isRealRegularFile(pkg),
                   DiskAllocationMeasurer.existsWithoutFollowingSymlink(git) {
                    return cursor
                }
                let parent = cursor.deletingLastPathComponent()
                if parent.path == cursor.path { break }
                cursor = parent
            }
        }
        return nil
    }

    /// 快速判断某个目录是否包含受支持的多语言工程根锚点清单文件。
    static func hasRecognizedAnchorManifest(in directory: URL) -> Bool {
        guard DiskAllocationMeasurer.isRealDirectory(directory) else { return false }
        let fileAnchors = [
            "pubspec.yaml",
            "build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts",
            "Package.swift", "Podfile",
            "package.json",
            "CMakeLists.txt", "Makefile", "GNUmakefile", "meson.build", "WORKSPACE", "WORKSPACE.bazel", "MODULE.bazel",
            "Cargo.toml",
            "pyproject.toml", "setup.py", "requirements.txt",
            "pom.xml"
        ]
        for name in fileAnchors {
            if DiskAllocationMeasurer.isRealRegularFile(directory.appendingPathComponent(name)) {
                return true
            }
        }
        if DiskAllocationMeasurer.isRealDirectory(directory.appendingPathComponent("Assets")),
           DiskAllocationMeasurer.isRealDirectory(directory.appendingPathComponent("ProjectSettings")) {
            return true
        }
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return entries.contains { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }
    }

    /// 遍历工程搜索时直接剪枝跳过的目录名称集合，避免深入依赖树或版本库空转。
    private static let prunedTraversalDirNames: Set<String> = [
        ".git", ".svn", ".hg", ".idea", ".vscode",
        "node_modules", ".build", "Pods", "DerivedData",
        ".dart_tool", ".gradle", ".next", ".nuxt", ".svelte-kit",
        ".turbo", ".vite", ".parcel-cache", "CMakeFiles",
        "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache",
        ".tox", ".eggs", ".venv", "venv", "env",
        "Library", "Temp", "Obj", "Logs",
        "vendor", "ThirdParty", "Carthage"
    ]

    /// 遍历时应直接跳过的打包束后缀集合。
    private static let prunedBundleSuffixes: [String] = [
        ".app", ".xcodeproj", ".xcworkspace", ".playground",
        ".framework", ".xcframework", ".bundle", ".dSYM", ".photoslibrary"
    ]

    // ── 异步与同步扫描入口 ──

    /// 异步并发扫描多个代码工作区根目录下的所有项目构建缓存。
    func scanAsync(roots: [URL], progress: (@Sendable (String) -> Void)? = nil) async throws -> [ProjectBuildCleanEntry] {
        let scanner = self
        let worker = Task.detached(priority: .userInitiated) {
            try scanner.scan(roots: roots, progress: progress)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    /// 同步扫描指定根目录列表下的所有开发者工程构建缓存，按可清理空间降序返回。
    func scan(roots: [URL], progress: (@Sendable (String) -> Void)? = nil) throws -> [ProjectBuildCleanEntry] {
        try Task.checkCancellation()
        var visitedProjectRoots = Set<String>()
        var claimedArtifactPaths = Set<String>()
        var skippedSubprojectRoots = Set<String>()
        var entries: [ProjectBuildCleanEntry] = []

        for rawRoot in roots {
            try Task.checkCancellation()
            let root = rawRoot.standardizedFileURL
            guard DiskAllocationMeasurer.isRealDirectory(root) else { continue }
            let resolvedRoot = root.resolvingSymlinksInPath()

            try traverseDirectory(
                resolvedRoot,
                depth: 0,
                visitedProjectRoots: &visitedProjectRoots,
                claimedArtifactPaths: &claimedArtifactPaths,
                skippedSubprojectRoots: &skippedSubprojectRoots,
                results: &entries,
                progress: progress
            )
        }

        return entries.sorted { lhs, rhs in
            let leftBytes = lhs.totalBytes
            let rightBytes = rhs.totalBytes
            if leftBytes != rightBytes {
                return leftBytes > rightBytes
            }
            return lhs.projectName.localizedStandardCompare(rhs.projectName) == .orderedAscending
        }
    }

    /// 对单个指定项目目录执行锚点与构建产物指纹检测（便于单项目诊断与自动化测试验证）。
    func inspectProject(at directory: URL) throws -> ProjectBuildCleanEntry? {
        var claimed = Set<String>()
        var skipped = Set<String>()
        return try inspectProjectInternal(
            at: directory.standardizedFileURL.resolvingSymlinksInPath(),
            claimedArtifactPaths: &claimed,
            skippedSubprojectRoots: &skipped
        )?.entry
    }

    // ── 递归探测与剪枝引擎 ──

    private struct ProjectInspectionResult {
        let entry: ProjectBuildCleanEntry?
        let haltSubtreeProjectSearch: Bool
        let detectedArtifactPaths: Set<String>
    }

    private func traverseDirectory(
        _ directory: URL,
        depth: Int,
        visitedProjectRoots: inout Set<String>,
        claimedArtifactPaths: inout Set<String>,
        skippedSubprojectRoots: inout Set<String>,
        results: inout [ProjectBuildCleanEntry],
        progress: (@Sendable (String) -> Void)?
    ) throws {
        try Task.checkCancellation()
        let dirPath = directory.path
        if skippedSubprojectRoots.contains(dirPath) || claimedArtifactPaths.contains(dirPath) {
            return
        }

        var localArtifactPaths = Set<String>()
        if !visitedProjectRoots.contains(dirPath) {
            if let inspection = try inspectProjectInternal(
                at: directory,
                claimedArtifactPaths: &claimedArtifactPaths,
                skippedSubprojectRoots: &skippedSubprojectRoots
            ) {
                visitedProjectRoots.insert(dirPath)
                localArtifactPaths = inspection.detectedArtifactPaths
                if let entry = inspection.entry {
                    progress?("已分析项目：\(entry.projectName)")
                    results.append(entry)
                }
                if inspection.haltSubtreeProjectSearch {
                    return
                }
            }
        }

        guard depth < maxSearchDepth else { return }

        let children = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        for child in children {
            try Task.checkCancellation()
            let name = child.lastPathComponent
            if Self.shouldPruneDirectory(named: name) {
                continue
            }
            if DiskAllocationMeasurer.isSymbolicLink(child) {
                continue
            }
            guard DiskAllocationMeasurer.isRealDirectory(child) else {
                continue
            }
            let resolvedChild = child.standardizedFileURL.resolvingSymlinksInPath()
            let childPath = resolvedChild.path

            // 已被确认为构建产物目录或已被跨端宿主接管的子目录，绝不再深入递归寻找子项目。
            if localArtifactPaths.contains(childPath) ||
                claimedArtifactPaths.contains(childPath) ||
                skippedSubprojectRoots.contains(childPath) {
                continue
            }

            if depth <= 1 {
                progress?("正在扫描：\(CleanerFormatting.abbreviatePath(resolvedChild))")
            }

            try traverseDirectory(
                resolvedChild,
                depth: depth + 1,
                visitedProjectRoots: &visitedProjectRoots,
                claimedArtifactPaths: &claimedArtifactPaths,
                skippedSubprojectRoots: &skippedSubprojectRoots,
                results: &results,
                progress: progress
            )
        }
    }

    private static func shouldPruneDirectory(named name: String) -> Bool {
        if name.isEmpty || name.hasPrefix(".") { return true }
        if prunedTraversalDirNames.contains(name) { return true }
        for suffix in prunedBundleSuffixes where name.hasSuffix(suffix) {
            return true
        }
        return false
    }

    // ── 多生态锚点识别与内部指纹校验核心 ──

    private struct CandidateArtifactSpec {
        let relativePath: String
        let url: URL
        let kindLabel: String
        let isDependency: Bool
    }

    private func inspectProjectInternal(
        at directory: URL,
        claimedArtifactPaths: inout Set<String>,
        skippedSubprojectRoots: inout Set<String>
    ) throws -> ProjectInspectionResult? {
        try Task.checkCancellation()
        guard DiskAllocationMeasurer.isRealDirectory(directory) else { return nil }

        let childURLs = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey],
            options: []
        )) ?? []

        var regularFiles = Set<String>()
        var realDirectories = Set<String>()
        var hasXcodeProjOrWorkspace = false
        var latestAnchorDate: Date?

        for item in childURLs {
            let name = item.lastPathComponent
            if DiskAllocationMeasurer.isSymbolicLink(item) { continue }
            if DiskAllocationMeasurer.isRealRegularFile(item) {
                regularFiles.insert(name)
                if let mod = (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
                    if latestAnchorDate == nil || mod > latestAnchorDate! { latestAnchorDate = mod }
                }
            } else if DiskAllocationMeasurer.isRealDirectory(item) {
                realDirectories.insert(name)
                if name.hasSuffix(".xcodeproj") || name.hasSuffix(".xcworkspace") {
                    hasXcodeProjOrWorkspace = true
                }
            }
        }

        // 各生态锚点命中判定。
        let isUnity = realDirectories.contains("Assets") && realDirectories.contains("ProjectSettings")
        let isFlutter = regularFiles.contains("pubspec.yaml")
        let isGradle = regularFiles.contains("build.gradle") || regularFiles.contains("build.gradle.kts") ||
            regularFiles.contains("settings.gradle") || regularFiles.contains("settings.gradle.kts")
        let hasSwiftPM = regularFiles.contains("Package.swift")
        let hasPodfile = regularFiles.contains("Podfile")
        let isIOS = hasSwiftPM || hasPodfile || hasXcodeProjOrWorkspace
        let isRust = regularFiles.contains("Cargo.toml")
        let isCMake = regularFiles.contains("CMakeLists.txt")
        let isMeson = regularFiles.contains("meson.build")
        let isBazel = regularFiles.contains("WORKSPACE") || regularFiles.contains("WORKSPACE.bazel") || regularFiles.contains("MODULE.bazel")
        let isMake = regularFiles.contains("Makefile") || regularFiles.contains("GNUmakefile")
        let isCpp = isCMake || isMeson || isBazel || isMake
        let isMaven = regularFiles.contains("pom.xml")
        let isWeb = regularFiles.contains("package.json")
        let isPython = regularFiles.contains("pyproject.toml") || regularFiles.contains("setup.py") || regularFiles.contains("requirements.txt")

        guard isUnity || isFlutter || isGradle || isIOS || isRust || isCpp || isMaven || isWeb || isPython else {
            return nil
        }

        var primaryEcosystem: ProjectEcosystem?
        var specificBadge: String?
        var specs: [CandidateArtifactSpec] = []
        var haltSubtree = false

        func appendCandidate(relativePath: String, kindLabel: String, isDependency: Bool = false) {
            let target = directory.appendingPathComponent(relativePath, isDirectory: true).standardizedFileURL
            // 严禁把包含 .git 的子仓库或符号链接纳入候选构建产物。
            guard DiskAllocationMeasurer.isRealDirectory(target),
                  !DiskAllocationMeasurer.existsWithoutFollowingSymlink(target.appendingPathComponent(".git")) else {
                return
            }
            specs.append(CandidateArtifactSpec(
                relativePath: relativePath,
                url: target,
                kindLabel: kindLabel,
                isDependency: isDependency
            ))
        }

        // 1. Unity 引擎（同时具备 Assets 与 ProjectSettings）
        if isUnity {
            primaryEcosystem = .unity
            specificBadge = "Unity 引擎"
            // Unity 工程只清理引擎缓存与临时构建目录，并立即剪枝整个工程子树以保护百万级美术资源目录不被遍历。
            haltSubtree = true
            appendCandidate(relativePath: "Library", kindLabel: "引擎导入资产缓存库")
            appendCandidate(relativePath: "Temp", kindLabel: "编译临时交换目录")
            appendCandidate(relativePath: "Obj", kindLabel: "脚本中间编译产物")
            appendCandidate(relativePath: "Logs", kindLabel: "编辑器运行日志")
        }

        // 2. Flutter / Dart（具备 pubspec.yaml）
        if isFlutter {
            if primaryEcosystem == nil {
                primaryEcosystem = .flutter
                specificBadge = "Flutter"
            }
            appendCandidate(relativePath: "build", kindLabel: "编译产物缓存")
            appendCandidate(relativePath: ".dart_tool", kindLabel: "Dart 编译与工具缓存")
            appendCandidate(relativePath: "android/.gradle", kindLabel: "Android 宿主 Gradle 缓存")
            appendCandidate(relativePath: "android/app/build", kindLabel: "Android 应用构建产物")
            appendCandidate(relativePath: "android/build", kindLabel: "Android 工程构建产物")
            appendCandidate(relativePath: "ios/Pods", kindLabel: "依赖目录 · pod install 可恢复", isDependency: true)
            appendCandidate(relativePath: "ios/.symlinks", kindLabel: "Flutter 原生插件链接缓存")
            appendCandidate(relativePath: "macos/Pods", kindLabel: "依赖目录 · pod install 可恢复", isDependency: true)

            // 标记 Flutter 的多端平台宿主子目录，防止递归时将 android/ios/macos 重复识别为独立工程造成双重统计。
            for platformHost in ["android", "ios", "macos", "linux", "windows"] {
                let hostURL = directory.appendingPathComponent(platformHost, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
                if !DiskAllocationMeasurer.existsWithoutFollowingSymlink(hostURL.appendingPathComponent(".git")) {
                    skippedSubprojectRoots.insert(hostURL.path)
                }
            }
        }

        // 3. 苹果生态工程（SwiftPM / CocoaPods / Xcode）
        if isIOS && !isFlutter {
            if primaryEcosystem == nil {
                primaryEcosystem = .ios
                if hasSwiftPM && hasXcodeProjOrWorkspace {
                    specificBadge = "iOS/macOS · Xcode & SwiftPM"
                } else if hasSwiftPM {
                    specificBadge = "SwiftPM"
                } else if hasPodfile {
                    specificBadge = "iOS · CocoaPods"
                } else {
                    specificBadge = "iOS/macOS · Xcode"
                }
            }

            if hasSwiftPM {
                let spmBuild = directory.appendingPathComponent(".build", isDirectory: true)
                if Self.verifySwiftPMBuildFingerprint(at: spmBuild) {
                    appendCandidate(relativePath: ".build", kindLabel: "SwiftPM 编译产物缓存")
                }
            }
            if hasPodfile {
                appendCandidate(relativePath: "Pods", kindLabel: "依赖目录 · 重新 pod install 可恢复", isDependency: true)
            }
            if hasXcodeProjOrWorkspace {
                let localDerivedData = directory.appendingPathComponent("DerivedData", isDirectory: true)
                if Self.verifyXcodeDerivedDataFingerprint(at: localDerivedData) {
                    appendCandidate(relativePath: "DerivedData", kindLabel: "项目级 Xcode 派生编译缓存")
                }
                let xcodeBuild = directory.appendingPathComponent("build", isDirectory: true)
                if Self.verifyXcodeBuildDirFingerprint(at: xcodeBuild) {
                    appendCandidate(relativePath: "build", kindLabel: "Xcode 编译中间产物")
                }
            }
        }

        // 4. Android / Gradle（非 Flutter 宿主目录）
        if isGradle && !isFlutter {
            if primaryEcosystem == nil {
                primaryEcosystem = .android
                specificBadge = "Android · Gradle"
            }
            appendCandidate(relativePath: ".gradle", kindLabel: "Gradle 本地编译缓存")
            appendCandidate(relativePath: "build", kindLabel: "根工程编译产物缓存")

            // 检查一级 Gradle 子模块（包含 build.gradle 或 build.gradle.kts 的直接子目录）下的 build/ 目录。
            for subName in realDirectories.sorted() where !Self.shouldPruneDirectory(named: subName) {
                let subDir = directory.appendingPathComponent(subName, isDirectory: true)
                let hasGroovy = DiskAllocationMeasurer.isRealRegularFile(subDir.appendingPathComponent("build.gradle"))
                let hasKts = DiskAllocationMeasurer.isRealRegularFile(subDir.appendingPathComponent("build.gradle.kts"))
                guard hasGroovy || hasKts else { continue }

                appendCandidate(relativePath: "\(subName)/build", kindLabel: "子模块 \(subName) 编译产物缓存")
                // 若子模块没有独立版本库且仅作为 Gradle 子模块存在，避免下钻重复建立子项目条目。
                if !Self.hasNonGradleStandaloneAnchor(in: subDir) &&
                    !DiskAllocationMeasurer.existsWithoutFollowingSymlink(subDir.appendingPathComponent(".git")) {
                    skippedSubprojectRoots.insert(subDir.standardizedFileURL.resolvingSymlinksInPath().path)
                }
            }
        }

        // 5. Rust 与 Cargo 编译目标指纹检测
        if isRust {
            if primaryEcosystem == nil {
                primaryEcosystem = .rust
                specificBadge = "Rust · Cargo"
            }
            let rustTarget = directory.appendingPathComponent("target", isDirectory: true)
            if Self.verifyCargoTargetFingerprint(at: rustTarget) {
                appendCandidate(relativePath: "target", kindLabel: "Cargo 编译目标产物缓存")
            }
        }

        // 6. C 与 C++ 编译构建系统强指纹检测（CMake / Meson / Ninja / Bazel）
        if isCpp {
            if primaryEcosystem == nil {
                primaryEcosystem = .cpp
                if isCMake {
                    specificBadge = "C/C++ · CMake"
                } else if isBazel {
                    specificBadge = "C/C++ · Bazel"
                } else if isMeson {
                    specificBadge = "C/C++ · Meson"
                } else {
                    specificBadge = "C/C++ · Make"
                }
            }

            // 枚举项目根下符合 build*、cmake-build-*、out 命名特征的候选子目录，并执行严格的内部编译指纹核验。
            for dirName in realDirectories.sorted() {
                let isCandidateName = (dirName == "out" || dirName == "build" ||
                                       dirName.hasPrefix("build") || dirName.hasPrefix("cmake-build-"))
                guard isCandidateName else { continue }
                let candidateURL = directory.appendingPathComponent(dirName, isDirectory: true)
                if Self.verifyCppBuildDirFingerprint(at: candidateURL) {
                    appendCandidate(relativePath: dirName, kindLabel: "C/C++ 编译中间产物缓存")
                }
            }
        }

        // 7. Java 与 Maven 多模块构建目录检测
        if isMaven {
            if primaryEcosystem == nil {
                primaryEcosystem = .jvm
                specificBadge = "Java · Maven"
            }
            let mavenTarget = directory.appendingPathComponent("target", isDirectory: true)
            if Self.verifyMavenTargetFingerprint(at: mavenTarget) {
                appendCandidate(relativePath: "target", kindLabel: "Maven 编译输出产物缓存")
            }
            // 支持 Maven 多模块父工程的一级子模块 target/ 检测。
            for subName in realDirectories.sorted() where !Self.shouldPruneDirectory(named: subName) {
                let subDir = directory.appendingPathComponent(subName, isDirectory: true)
                guard DiskAllocationMeasurer.isRealRegularFile(subDir.appendingPathComponent("pom.xml")) else { continue }
                let subTarget = subDir.appendingPathComponent("target", isDirectory: true)
                if Self.verifyMavenTargetFingerprint(at: subTarget) {
                    appendCandidate(relativePath: "\(subName)/target", kindLabel: "子模块 \(subName) Maven 编译产物")
                }
                if !DiskAllocationMeasurer.existsWithoutFollowingSymlink(subDir.appendingPathComponent(".git")) {
                    skippedSubprojectRoots.insert(subDir.standardizedFileURL.resolvingSymlinksInPath().path)
                }
            }
        }

        // 8. Web 前端 / Node.js
        if isWeb {
            if primaryEcosystem == nil {
                primaryEcosystem = .web
                specificBadge = "Web · Node.js"
            }

            let frameworkBuildCaches: [(String, String)] = [
                (".next", "Next.js 编译产物缓存"),
                (".nuxt", "Nuxt 编译产物缓存"),
                (".svelte-kit", "SvelteKit 编译缓存"),
                (".turbo", "Turborepo 构建加速缓存"),
                (".vite", "Vite 预构建缓存"),
                (".parcel-cache", "Parcel 打包编译缓存"),
                (".angular/cache", "Angular 编译缓存"),
                ("storybook-static", "Storybook 静态构建产物"),
                ("coverage", "单元测试覆盖率报告产物")
            ]
            for (rel, label) in frameworkBuildCaches {
                appendCandidate(relativePath: rel, kindLabel: label)
            }

            // dist/ 与 build/ 严格双重校验：仅当 package.json 存在 build 脚本且该目录未被 Git 追踪时才纳入。
            let packageJSONURL = directory.appendingPathComponent("package.json")
            if Self.packageJSONHasBuildScript(at: packageJSONURL) {
                for outputName in ["dist", "build"] where realDirectories.contains(outputName) {
                    let outputURL = directory.appendingPathComponent(outputName, isDirectory: true)
                    if Self.isSafeUntrackedWebBuildOutput(outputDir: outputURL, projectRoot: directory, dirName: outputName) {
                        appendCandidate(relativePath: outputName, kindLabel: "前端打包输出产物 (\(outputName))")
                    }
                }
            }

            // 单独标记 node_modules 为依赖包目录，供用户一键筛选是否连同依赖一起清理。
            if realDirectories.contains("node_modules") {
                appendCandidate(
                    relativePath: "node_modules",
                    kindLabel: "依赖目录 · 重新 install 可恢复",
                    isDependency: true
                )
            }
        }

        // 9. Python 测试检查与字节码缓存检测
        if isPython {
            if primaryEcosystem == nil {
                primaryEcosystem = .python
                specificBadge = "Python"
            }
            let pythonCaches: [(String, String)] = [
                (".pytest_cache", "pytest 测试缓存"),
                (".mypy_cache", "mypy 静态类型检查缓存"),
                (".ruff_cache", "Ruff 代码检查缓存"),
                (".tox", "tox 多环境自动化测试缓存"),
                ("__pycache__", "Python 字节码缓存"),
                (".eggs", "Setuptools 构建临时鸡蛋包缓存")
            ]
            for (rel, label) in pythonCaches {
                appendCandidate(relativePath: rel, kindLabel: label)
            }
            // 一级源码包目录下的 __pycache__ 字节码缓存一并安全纳入。
            for subName in realDirectories.sorted() where !Self.shouldPruneDirectory(named: subName) {
                let subPycache = directory.appendingPathComponent("\(subName)/__pycache__", isDirectory: true)
                if DiskAllocationMeasurer.isRealDirectory(subPycache) {
                    appendCandidate(relativePath: "\(subName)/__pycache__", kindLabel: "Python 字节码缓存")
                }
            }
        }

        guard let resolvedEcosystem = primaryEcosystem else {
            return nil
        }

        // 对候选产物目录按规范化物理路径去重并测量真实磁盘块占用。
        var seenLocalPaths = Set<String>()
        var measuredArtifacts: [ProjectArtifactDir] = []
        var latestDate = Self.latestGitActivityDate(in: directory) ?? latestAnchorDate

        for spec in specs {
            try Task.checkCancellation()
            let resolvedArtifactPath = spec.url.resolvingSymlinksInPath().path
            if seenLocalPaths.contains(resolvedArtifactPath) || claimedArtifactPaths.contains(resolvedArtifactPath) {
                continue
            }
            seenLocalPaths.insert(resolvedArtifactPath)

            let measurement = try DiskAllocationMeasurer.measure(at: spec.url)
            claimedArtifactPaths.insert(resolvedArtifactPath)

            if let mod = measurement.lastModified {
                if latestDate == nil || mod > latestDate! {
                    latestDate = mod
                }
            }

            guard measurement.allocatedBytes > 0 else { continue }

            measuredArtifacts.append(
                ProjectArtifactDir(
                    relativePath: spec.relativePath,
                    url: spec.url,
                    allocatedBytes: measurement.allocatedBytes,
                    kindLabel: spec.kindLabel,
                    isDependencyDirectory: spec.isDependency
                )
            )
        }

        measuredArtifacts.sort { lhs, rhs in
            if lhs.allocatedBytes != rhs.allocatedBytes {
                return lhs.allocatedBytes > rhs.allocatedBytes
            }
            return lhs.relativePath.localizedStandardCompare(rhs.relativePath) == .orderedAscending
        }

        guard !measuredArtifacts.isEmpty else {
            return ProjectInspectionResult(
                entry: nil,
                haltSubtreeProjectSearch: haltSubtree,
                detectedArtifactPaths: seenLocalPaths
            )
        }

        let isRunningSelf: Bool = {
            guard let currentRunningRepo else { return false }
            let projectPath = directory.resolvingSymlinksInPath().path
            return projectPath == currentRunningRepo.path
        }()

        let entry = ProjectBuildCleanEntry(
            projectName: directory.lastPathComponent,
            projectRoot: directory,
            ecosystem: resolvedEcosystem,
            lastActiveAt: latestDate,
            artifacts: measuredArtifacts,
            isCurrentRunningRepo: isRunningSelf,
            specificBadgeTitle: specificBadge
        )

        return ProjectInspectionResult(
            entry: entry,
            haltSubtreeProjectSearch: haltSubtree,
            detectedArtifactPaths: seenLocalPaths
        )
    }

    // ── 各语言构建产物目录内部指纹强校验函数 ──

    /// 校验 SwiftPM `.build` 目录内部必须包含标准包管理或架构编译子项。
    private static func verifySwiftPMBuildFingerprint(at dir: URL) -> Bool {
        guard DiskAllocationMeasurer.isRealDirectory(dir) else { return false }
        let markers = [
            "checkouts",
            "repositories",
            "arm64-apple-macosx",
            "x86_64-apple-macosx",
            "apple",
            "debug",
            "release",
            "workspace-state.json",
            "artifacts"
        ]
        for marker in markers {
            if DiskAllocationMeasurer.existsWithoutFollowingSymlink(dir.appendingPathComponent(marker)) {
                return true
            }
        }
        return false
    }

    /// 校验项目内 `DerivedData` 目录包含 Xcode 派生数据特征结构。
    private static func verifyXcodeDerivedDataFingerprint(at dir: URL) -> Bool {
        guard DiskAllocationMeasurer.isRealDirectory(dir) else { return false }
        let directMarkers = ["Build", "ModuleCache.noindex", "Index.noindex", "Logs", "SDKStatCaches.noindex"]
        for marker in directMarkers {
            if DiskAllocationMeasurer.existsWithoutFollowingSymlink(dir.appendingPathComponent(marker)) {
                return true
            }
        }
        let children = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return children.contains { child in
            DiskAllocationMeasurer.isRealRegularFile(child.appendingPathComponent("info.plist")) ||
            DiskAllocationMeasurer.isRealRegularFile(child.appendingPathComponent("Info.plist")) ||
            DiskAllocationMeasurer.isRealDirectory(child.appendingPathComponent("Build"))
        }
    }

    /// 校验 Xcode 项目内 `build/` 目录确实包含 `XCBuildData`、`Intermediates.noindex` 或 `*.build` 中间编译目录。
    private static func verifyXcodeBuildDirFingerprint(at dir: URL) -> Bool {
        guard DiskAllocationMeasurer.isRealDirectory(dir) else { return false }
        if DiskAllocationMeasurer.isRealDirectory(dir.appendingPathComponent("XCBuildData")) ||
            DiskAllocationMeasurer.isRealDirectory(dir.appendingPathComponent("Intermediates.noindex")) {
            return true
        }
        let children = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for child in children where DiskAllocationMeasurer.isRealDirectory(child) {
            let name = child.lastPathComponent
            if name.hasSuffix(".build") {
                return true
            }
            // 例如 build/Debug-iphoneos/XCBuildData 或 build/Release/*.build
            let subChildren = (try? FileManager.default.contentsOfDirectory(atPath: child.path)) ?? []
            if subChildren.contains(where: { $0 == "XCBuildData" || $0.hasSuffix(".build") }) {
                return true
            }
        }
        return false
    }

    /// 校验 C/C++ 候选构建目录（如 `build*`、`cmake-build-*`、`out/`）内部必须真实存在 CMake、Meson 或 Ninja 编译指纹。
    /// 绝不误判用户手动创建的 `build_scripts`、`prebuilt_libs` 等源码或预编译依赖目录。
    static func verifyCppBuildDirFingerprint(at dir: URL) -> Bool {
        guard DiskAllocationMeasurer.isRealDirectory(dir) else { return false }

        // CMake 强指纹：存在 CMakeCache.txt 文件或 CMakeFiles 目录。
        if DiskAllocationMeasurer.isRealRegularFile(dir.appendingPathComponent("CMakeCache.txt")) {
            return true
        }
        if DiskAllocationMeasurer.isRealDirectory(dir.appendingPathComponent("CMakeFiles")) {
            return true
        }

        // Ninja 强指纹：存在 build.ninja 且存在 .ninja_log 或 .ninja_deps，或直接存在 .ninja_log 编译日志。
        let hasBuildNinja = DiskAllocationMeasurer.isRealRegularFile(dir.appendingPathComponent("build.ninja"))
        let hasNinjaLog = DiskAllocationMeasurer.isRealRegularFile(dir.appendingPathComponent(".ninja_log"))
        let hasNinjaDeps = DiskAllocationMeasurer.isRealRegularFile(dir.appendingPathComponent(".ninja_deps"))
        if (hasBuildNinja && (hasNinjaLog || hasNinjaDeps)) || hasNinjaLog {
            return true
        }

        // Meson 强指纹：存在 meson-private 元数据目录。
        if DiskAllocationMeasurer.isRealDirectory(dir.appendingPathComponent("meson-private")) {
            return true
        }

        return false
    }

    /// 校验 Rust Cargo `target/` 目录内部确实存在 `CACHEDIR.TAG` 或编译指纹目录。
    static func verifyCargoTargetFingerprint(at dir: URL) -> Bool {
        guard DiskAllocationMeasurer.isRealDirectory(dir) else { return false }
        if DiskAllocationMeasurer.isRealRegularFile(dir.appendingPathComponent("CACHEDIR.TAG")) {
            return true
        }
        if DiskAllocationMeasurer.isRealDirectory(dir.appendingPathComponent("debug/.fingerprint")) ||
            DiskAllocationMeasurer.isRealDirectory(dir.appendingPathComponent("release/.fingerprint")) ||
            DiskAllocationMeasurer.isRealRegularFile(dir.appendingPathComponent(".rustc_info.json")) {
            return true
        }
        return false
    }

    /// 校验 Java Maven `target/` 目录内部确实存在类字节码输出或 Maven 状态目录。
    static func verifyMavenTargetFingerprint(at dir: URL) -> Bool {
        guard DiskAllocationMeasurer.isRealDirectory(dir) else { return false }
        let markers = ["classes", "test-classes", "maven-status", "generated-sources", "maven-archiver"]
        for marker in markers {
            if DiskAllocationMeasurer.isRealDirectory(dir.appendingPathComponent(marker)) {
                return true
            }
        }
        return false
    }

    // ── Web 前端构建脚本与 Git 未追踪校验 ──

    /// 解析 `package.json` 判断 `"scripts"` 字段中是否明确定义了非空的 `"build"` 脚本。
    static func packageJSONHasBuildScript(at packageJSONURL: URL) -> Bool {
        guard DiskAllocationMeasurer.isRealRegularFile(packageJSONURL),
              let data = try? Data(contentsOf: packageJSONURL, options: [.mappedIfSafe]),
              data.count <= 4 * 1024 * 1024,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let scripts = json["scripts"] as? [String: Any],
              let buildCmd = scripts["build"] as? String else {
            return false
        }
        return !buildCmd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 校验 Web 工程下的 `dist/` 或 `build/` 目录未被 Git 追踪且不含独立源码工程清单。
    static func isSafeUntrackedWebBuildOutput(outputDir: URL, projectRoot: URL, dirName: String) -> Bool {
        guard DiskAllocationMeasurer.isRealDirectory(outputDir) else { return false }

        // 1. 严禁候选目录内部自带其他语言的源码工程清单或未编译前端源码文件。
        if containsSourceManifestOrRawSource(in: outputDir) {
            return false
        }

        // 2. 查找所属 Git 仓库（支持单仓与 Monorepo 多包仓库）。
        if let gitRoot = findEnclosingGitRoot(startingAt: projectRoot) {
            // 若 .git/index 中已有任何已追踪文件落在该候选目录内，说明该目录受版本控制保护，绝对禁止清理！
            if isDirectoryTrackedInGitIndex(targetDir: outputDir, gitRoot: gitRoot) {
                return false
            }

            // 检查项目级或仓库根级 .gitignore 是否已忽略该目录名称；若存在 .gitignore 则要求明确忽略或确认无源码工程清单。
            if isIgnoredByGitignore(dirName: dirName, projectRoot: projectRoot, gitRoot: gitRoot) {
                return true
            }

            // 若未在 .gitignore 显式声明，但已被证实未进入 Git 索引且目录内不含任何源码工程清单，同样符合未追踪安全条件。
            return true
        }

        // 3. 非 Git 目录下，已确认存在 build 脚本且该目录内无任何源码工程清单。
        return true
    }

    /// 检查候选输出目录内部是否意外包含工程清单文件或原始未编译的前端/原生源码。
    private static func containsSourceManifestOrRawSource(in dir: URL) -> Bool {
        let forbiddenManifests = [
            ".git", "CMakeLists.txt", "Cargo.toml", "Package.swift",
            "Podfile", "pubspec.yaml", "pom.xml", "build.gradle", "build.gradle.kts",
            "tsconfig.json", "vite.config.ts", "vite.config.js", "webpack.config.js"
        ]
        for manifest in forbiddenManifests {
            if DiskAllocationMeasurer.existsWithoutFollowingSymlink(dir.appendingPathComponent(manifest)) {
                return true
            }
        }

        // 抽样检查顶层与一级子文件是否包含典型未编译前端或原生源代码后缀。
        let rawSourceExtensions: Set<String> = ["ts", "tsx", "jsx", "vue", "svelte", "swift", "rs", "cpp", "c", "mm", "py", "java", "kt"]
        let topItems = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        for item in topItems.prefix(64) {
            let ext = item.pathExtension.lowercased()
            // 排除 .d.ts 类型声明产物，拦截真正的 .ts / .tsx / .vue 等源码。
            if rawSourceExtensions.contains(ext) && !item.lastPathComponent.lowercased().hasSuffix(".d.ts") {
                return true
            }
        }
        return false
    }

    private static func findEnclosingGitRoot(startingAt projectRoot: URL) -> URL? {
        var cursor = projectRoot.standardizedFileURL.resolvingSymlinksInPath()
        for _ in 0..<5 {
            if cursor.path == "/" || cursor.path.isEmpty { break }
            let gitEntry = cursor.appendingPathComponent(".git")
            if DiskAllocationMeasurer.existsWithoutFollowingSymlink(gitEntry) {
                return cursor
            }
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path { break }
            cursor = parent
        }
        return nil
    }

    /// 直接解析 Git 二进制索引文件（v2 / v3），纯内存零子进程开销核验目标目录下是否存在任何被 Git 追踪的文件。
    private static func isDirectoryTrackedInGitIndex(targetDir: URL, gitRoot: URL) -> Bool {
        let gitEntry = gitRoot.appendingPathComponent(".git")
        let indexURL: URL
        if DiskAllocationMeasurer.isRealDirectory(gitEntry) {
            indexURL = gitEntry.appendingPathComponent("index")
        } else if DiskAllocationMeasurer.isRealRegularFile(gitEntry),
                  let content = try? String(contentsOf: gitEntry, encoding: .utf8),
                  let line = content.split(whereSeparator: \.isNewline).first,
                  line.lowercased().hasPrefix("gitdir:") {
            let rawGitDir = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
            let resolvedGitDir = URL(fileURLWithPath: rawGitDir, relativeTo: gitRoot).standardizedFileURL
            indexURL = resolvedGitDir.appendingPathComponent("index")
        } else {
            return false
        }

        guard DiskAllocationMeasurer.isRealRegularFile(indexURL),
              let data = try? Data(contentsOf: indexURL, options: [.mappedIfSafe]),
              data.count >= 12,
              data.count <= 64 * 1024 * 1024 else {
            return false
        }

        let rootPath = gitRoot.resolvingSymlinksInPath().path
        let targetPath = targetDir.resolvingSymlinksInPath().path
        let prefix = rootPath.hasSuffix("/") ? rootPath : (rootPath + "/")
        guard targetPath.hasPrefix(prefix) else { return false }
        let relativeTargetPrefix = String(targetPath.dropFirst(prefix.count)) + "/"

        // 校验 "DIRC" 魔数与版本号。
        return data.withUnsafeBytes { rawBuffer -> Bool in
            guard let bytes = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return false }
            let count = rawBuffer.count
            guard bytes[0] == 0x44, bytes[1] == 0x49, bytes[2] == 0x52, bytes[3] == 0x43 else {
                return false
            }
            let version = (UInt32(bytes[4]) << 24) | (UInt32(bytes[5]) << 16) | (UInt32(bytes[6]) << 8) | UInt32(bytes[7])
            let entryCount = Int((UInt32(bytes[8]) << 24) | (UInt32(bytes[9]) << 16) | (UInt32(bytes[10]) << 8) | UInt32(bytes[11]))

            let targetUTF8 = Array(relativeTargetPrefix.utf8)
            guard !targetUTF8.isEmpty else { return false }

            // 标准解析 v2 与 v3 格式的索引条目。
            if version == 2 || version == 3 {
                var offset = 12
                for _ in 0..<entryCount {
                    guard offset + 62 <= count else { break }
                    let flags = (UInt16(bytes[offset + 60]) << 8) | UInt16(bytes[offset + 61])
                    let isExtended = (version >= 3) && ((flags & 0x4000) != 0)
                    let headerLen = isExtended ? 64 : 62
                    let pathStart = offset + headerLen
                    guard pathStart < count else { break }

                    var pathEnd = pathStart
                    while pathEnd < count && bytes[pathEnd] != 0 {
                        pathEnd += 1
                    }
                    let pathLen = pathEnd - pathStart
                    if pathLen >= targetUTF8.count {
                        var matched = true
                        for idx in 0..<targetUTF8.count where bytes[pathStart + idx] != targetUTF8[idx] {
                            matched = false
                            break
                        }
                        if matched {
                            return true
                        }
                    }

                    // Git index v2/v3 每条记录总长度填充 NUL 对齐到 8 字节整数倍。
                    let entryLen = ((headerLen + pathLen) + 8) & ~7
                    guard entryLen > 0 else { break }
                    offset += entryLen
                }
                return false
            }

            // 若遇到 v4 路径前缀压缩格式，回退采用保守子序列检索以确保宁可漏选绝不误删。
            return data.range(of: Data(targetUTF8)) != nil
        }
    }

    /// 检查从项目目录到仓库根目录的 `.gitignore` 是否声明忽略了指定构建输出目录。
    private static func isIgnoredByGitignore(dirName: String, projectRoot: URL, gitRoot: URL) -> Bool {
        var dirsToCheck: [URL] = [projectRoot]
        if projectRoot.path != gitRoot.path {
            dirsToCheck.append(gitRoot)
        }
        let acceptedPatterns: Set<String> = [
            dirName,
            "\(dirName)/",
            "/\(dirName)",
            "/\(dirName)/",
            "**/\(dirName)",
            "**/\(dirName)/",
            "**/\(dirName)/**",
            "\(dirName)/**"
        ]

        for dir in dirsToCheck {
            let ignoreFile = dir.appendingPathComponent(".gitignore")
            guard DiskAllocationMeasurer.isRealRegularFile(ignoreFile),
                  let content = try? String(contentsOf: ignoreFile, encoding: .utf8) else {
                continue
            }
            for rawLine in content.split(whereSeparator: \.isNewline) {
                let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("!") {
                    continue
                }
                if acceptedPatterns.contains(trimmed) {
                    return true
                }
            }
        }
        return false
    }

    /// 读取项目 `.git/index` 或 `.git/HEAD` 的最后更新时间以辅助估算项目最近活跃度。
    private static func latestGitActivityDate(in projectRoot: URL) -> Date? {
        let gitDir = projectRoot.appendingPathComponent(".git")
        guard DiskAllocationMeasurer.isRealDirectory(gitDir) else { return nil }
        var latest: Date?
        for sub in ["index", "HEAD", "FETCH_HEAD"] {
            let target = gitDir.appendingPathComponent(sub)
            if let mod = (try? target.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
                if latest == nil || mod > latest! {
                    latest = mod
                }
            }
        }
        return latest
    }

    private static func hasNonGradleStandaloneAnchor(in directory: URL) -> Bool {
        let otherAnchors = [
            "pubspec.yaml", "Package.swift", "Podfile", "package.json",
            "Cargo.toml", "CMakeLists.txt", "pyproject.toml", "pom.xml"
        ]
        return otherAnchors.contains {
            DiskAllocationMeasurer.isRealRegularFile(directory.appendingPathComponent($0))
        }
    }
}
