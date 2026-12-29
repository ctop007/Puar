import Darwin
import Foundation

// ── 符号链接隔离与真实磁盘分配测量器 ──

/// 严格隔离符号链接的磁盘空间测量器，绝不跟随任何软链接穿透至外部目录。
enum DiskAllocationMeasurer {
    private static let resourceKeys: Set<URLResourceKey> = [
        .isSymbolicLinkKey,
        .isDirectoryKey,
        .isRegularFileKey,
        .totalFileAllocatedSizeKey,
        .fileAllocatedSizeKey,
        .fileSizeKey,
        .contentModificationDateKey
    ]

    /// 不解引用路径末尾，直接通过底层文件系统元数据判断路径是否存在。
    static func existsWithoutFollowingSymlink(_ url: URL) -> Bool {
        var info = stat()
        return url.standardizedFileURL.withUnsafeFileSystemRepresentation { ptr in
            guard let ptr else { return false }
            return lstat(ptr, &info) == 0
        }
    }

    /// 判断目标自身是否为符号链接（绝不跟随目标）。
    static func isSymbolicLink(_ url: URL) -> Bool {
        var info = stat()
        let lstatSymlink = url.standardizedFileURL.withUnsafeFileSystemRepresentation { ptr -> Bool in
            guard let ptr, lstat(ptr, &info) == 0 else { return false }
            return (info.st_mode & S_IFMT) == S_IFLNK
        }
        if lstatSymlink { return true }
        if let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]), values.isSymbolicLink == true {
            return true
        }
        return false
    }

    /// 判断目标是否为真实目录（存在、为目录且自身绝非符号链接）。
    static func isRealDirectory(_ url: URL) -> Bool {
        var info = stat()
        return url.standardizedFileURL.withUnsafeFileSystemRepresentation { ptr in
            guard let ptr, lstat(ptr, &info) == 0 else { return false }
            return (info.st_mode & S_IFMT) == S_IFDIR
        }
    }

    /// 判断目标是否为真实常规文件（存在、为常规文件且自身绝非符号链接）。
    static func isRealRegularFile(_ url: URL) -> Bool {
        var info = stat()
        return url.standardizedFileURL.withUnsafeFileSystemRepresentation { ptr in
            guard let ptr, lstat(ptr, &info) == 0 else { return false }
            return (info.st_mode & S_IFMT) == S_IFREG
        }
    }

    /// 统计单个目录或文件的真实磁盘块分配大小；遇到符号链接仅计链接本身并跳过其子树，支持随时响应取消。
    static func measure(at targetURL: URL) throws -> DiskMeasurement {
        try Task.checkCancellation()
        let standardized = targetURL.standardizedFileURL

        var rootStat = stat()
        let statOK = standardized.withUnsafeFileSystemRepresentation { ptr -> Bool in
            guard let ptr else { return false }
            return lstat(ptr, &rootStat) == 0
        }
        guard statOK else { return .zero }

        let rootMode = rootStat.st_mode & S_IFMT
        // 根路径本身如果是符号链接，直接跳过不深入目标目录。
        if rootMode == S_IFLNK {
            return .zero
        }

        let rootValues = try? standardized.resourceValues(forKeys: resourceKeys)
        if rootValues?.isSymbolicLink == true {
            return .zero
        }

        // 若目标本身是单个常规文件，直接返回其真实磁盘块占用。
        if rootMode != S_IFDIR {
            let bytes = allocatedBytes(from: rootValues, fallbackStat: rootStat)
            return DiskMeasurement(
                allocatedBytes: bytes,
                lastModified: rootValues?.contentModificationDate,
                itemCount: 1
            )
        }

        var totalBytes: Int64 = 0
        var latestModified = rootValues?.contentModificationDate
        var count = 0

        guard let enumerator = FileManager.default.enumerator(
            at: standardized,
            includingPropertiesForKeys: Array(resourceKeys),
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return DiskMeasurement(allocatedBytes: 0, lastModified: latestModified, itemCount: 0)
        }

        while let itemURL = enumerator.nextObject() as? URL {
            count += 1
            if (count & 31) == 0 {
                try Task.checkCancellation()
            }

            let values = try? itemURL.resourceValues(forKeys: resourceKeys)
            // 遇到任何符号链接（无论是链接到文件还是目录），立即阻断向下递归并仅计链接自身字节。
            if values?.isSymbolicLink == true || isSymbolicLink(itemURL) {
                enumerator.skipDescendants()
                if let linkSize = values?.fileAllocatedSize ?? values?.fileSize {
                    totalBytes += Int64(max(0, linkSize))
                }
                continue
            }

            if let modDate = values?.contentModificationDate {
                if let currentLatest = latestModified {
                    if modDate > currentLatest { latestModified = modDate }
                } else {
                    latestModified = modDate
                }
            }

            if values?.isDirectory == true {
                continue
            }

            if let size = values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? values?.fileSize {
                totalBytes += Int64(max(0, size))
            }
        }

        return DiskMeasurement(allocatedBytes: totalBytes, lastModified: latestModified, itemCount: count)
    }

    /// 统计容器目录（如废纸篓）内部所有一级子项的总占用，不将空外壳目录本身计为有效条目。
    static func measureImmediateChildren(of directory: URL) throws -> DiskMeasurement {
        try Task.checkCancellation()
        guard isRealDirectory(directory) else { return .zero }
        let children = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: Array(resourceKeys),
            options: []
        )) ?? []

        var totalBytes: Int64 = 0
        var latestDate: Date?
        var validChildren = 0

        for child in children {
            try Task.checkCancellation()
            if child.lastPathComponent == ".DS_Store" { continue }
            validChildren += 1
            if isSymbolicLink(child) {
                let values = try? child.resourceValues(forKeys: [.fileAllocatedSizeKey, .fileSizeKey, .contentModificationDateKey])
                totalBytes += Int64(max(0, values?.fileAllocatedSize ?? values?.fileSize ?? 0))
                if let mod = values?.contentModificationDate, latestDate == nil || mod > latestDate! {
                    latestDate = mod
                }
                continue
            }
            let sub = try measure(at: child)
            totalBytes += sub.allocatedBytes
            if let mod = sub.lastModified, latestDate == nil || mod > latestDate! {
                latestDate = mod
            }
        }

        return DiskMeasurement(allocatedBytes: totalBytes, lastModified: latestDate, itemCount: validChildren)
    }

    private static func allocatedBytes(from values: URLResourceValues?, fallbackStat: stat) -> Int64 {
        if let size = values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? values?.fileSize {
            return Int64(max(0, size))
        }
        return max(0, Int64(fallbackStat.st_blocks) * 512)
    }
}

// ── 系统与工具垃圾白名单安全扫描器 ──

/// 基于严格白名单路径与系统关键缓存黑名单隔离机制的系统垃圾扫描器。
struct SystemJunkScanner: Sendable {
    let homeDirectory: URL
    let currentBundleIdentifier: String?

    init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        currentBundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) {
        self.homeDirectory = homeDirectory.standardizedFileURL
        self.currentBundleIdentifier = currentBundleIdentifier
    }

    // ── 黑名单与系统核心缓存保护规则 ──

    /// 严禁系统垃圾扫描器触碰的用户个人文档、媒体与敏感凭证目录集合。
    static func forbiddenDirectories(homeDirectory: URL) -> [URL] {
        let home = homeDirectory.standardizedFileURL
        let relativePaths = [
            "Documents",
            "Desktop",
            "Pictures",
            "Movies",
            "Music",
            "Library/Preferences",
            "Library/Keychains",
            "Library/Cookies",
            "Library/Mail",
            "Library/Messages",
            "Library/Safari",
            "Library/Calendars",
            "Library/Contacts",
            "Library/Notes",
            ".ssh",
            ".gnupg",
            ".aws"
        ]
        return relativePaths.map { home.appendingPathComponent($0, isDirectory: true).standardizedFileURL }
    }

    /// 系统缓存目录中必须永久跳过的关键系统服务、云同步、登录态及当前应用自身标识集合。
    private static let exactProtectedCacheNamesLowercased: Set<String> = [
        "cloudkit",
        "com.apple.bird",
        "com.apple.cloudd",
        "com.apple.icloud.fmfd",
        "com.apple.icloudhelper",
        "com.apple.safari",
        "com.apple.safari.safebrowsing",
        "com.apple.nsurlsessiond",
        "familycircle",
        "com.apple.familycircle",
        "com.apple.familycontrols",
        "passkit",
        "com.apple.passkit",
        "com.apple.passd",
        "com.apple.accountsd",
        "com.apple.akd",
        "com.apple.authkit",
        "com.apple.protectedcloudstorage",
        "com.apple.containermanagerd",
        "com.apple.iconservices.store",
        "com.apple.homekit",
        "com.apple.ap.adprivacyd",
        "com.tiwei.puar",
        "com.shoubian.toolbox",
        "shoubian",
        "puar"
    ]

    /// 系统缓存目录中按前缀匹配保护的组件名称（全部小写比较）。
    private static let prefixProtectedCacheNamesLowercased: [String] = [
        "com.apple.launchservices",
        "com.apple.cloudkit",
        "com.apple.safari.",
        "com.apple.webkit"
    ]

    /// 已被单独归类到「Xcode 全局缓存」或「包管理器缓存」的专属缓存目录名，防止在应用缓存中重复统计。
    private static let dedicatedCategoryCacheNamesLowercased: Set<String> = [
        "com.apple.dt.xcode",
        "homebrew",
        "cocoapods",
        "yarn",
        "pip",
        "pnpm",
        "org.carthage.carthagekit"
    ]

    /// 判断 `~/Library/Caches` 下的子目录名是否属于受保护的系统关键缓存或当前应用自身。
    static func isProtectedSystemCacheName(_ name: String, currentBundleIdentifier: String? = Bundle.main.bundleIdentifier) -> Bool {
        let lowered = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lowered.isEmpty || lowered.hasPrefix(".") { return true }
        if exactProtectedCacheNamesLowercased.contains(lowered) { return true }
        if let bundleID = currentBundleIdentifier?.lowercased(), !bundleID.isEmpty, lowered == bundleID {
            return true
        }
        for prefix in prefixProtectedCacheNamesLowercased where lowered.hasPrefix(prefix) {
            return true
        }
        return false
    }

    /// 判断路径是否落入严禁扫描或删除的个人数据与系统核心黑名单（`Application Support` 仅放行明确的 `CrashReporter`）。
    static func isForbiddenSystemJunkTarget(_ targetURL: URL, homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let home = homeDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let resolvedParent = targetURL.standardizedFileURL.deletingLastPathComponent().resolvingSymlinksInPath()
        let candidatePath = resolvedParent.appendingPathComponent(targetURL.lastPathComponent).path

        if candidatePath == "/" || candidatePath == home.path || candidatePath == home.appendingPathComponent("Library").path {
            return true
        }

        // 检查个人核心目录黑名单。
        for forbidden in forbiddenDirectories(homeDirectory: home) {
            let forbiddenPath = forbidden.resolvingSymlinksInPath().path
            if candidatePath == forbiddenPath || candidatePath.hasPrefix(forbiddenPath + "/") {
                return true
            }
        }

        // Application Support 除 CrashReporter 外一律严禁触碰。
        let appSupport = home.appendingPathComponent("Library/Application Support", isDirectory: true).resolvingSymlinksInPath().path
        let crashReporter = home.appendingPathComponent("Library/Application Support/CrashReporter", isDirectory: true).resolvingSymlinksInPath().path
        if candidatePath == appSupport {
            return true
        }
        if candidatePath.hasPrefix(appSupport + "/") {
            let isCrashReporter = (candidatePath == crashReporter || candidatePath.hasPrefix(crashReporter + "/"))
            if !isCrashReporter {
                return true
            }
        }

        // 若位于 ~/Library/Caches 下，二次核验关键系统缓存保护名单。
        let cachesRoot = home.appendingPathComponent("Library/Caches", isDirectory: true).resolvingSymlinksInPath().path
        if candidatePath == cachesRoot {
            return true
        }
        if candidatePath.hasPrefix(cachesRoot + "/") {
            let relative = String(candidatePath.dropFirst(cachesRoot.count + 1))
            if let topComponent = relative.split(separator: "/").first {
                if isProtectedSystemCacheName(String(topComponent)) {
                    return true
                }
            }
        }

        // 若位于 ~/Library/Logs 下，保护当前正在写入的应用自身日志目录。
        let logsRoot = home.appendingPathComponent("Library/Logs", isDirectory: true).resolvingSymlinksInPath().path
        if candidatePath == logsRoot {
            return true
        }
        if candidatePath.hasPrefix(logsRoot + "/") {
            let relative = String(candidatePath.dropFirst(logsRoot.count + 1)).lowercased()
            if relative == "puar" || relative.hasPrefix("puar/") || relative == "shoubian" || relative.hasPrefix("shoubian/") {
                return true
            }
        }

        return false
    }

    /// 系统垃圾清理允许的明确父级缓存容器集合（供安全守卫联合校验）。
    static func allowedSystemCacheContainers(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let home = homeDirectory.standardizedFileURL
        let relativeContainers = [
            "Library/Caches",
            "Library/Logs",
            "Library/Application Support/CrashReporter",
            "Library/Developer/Xcode",
            "Library/Developer/CoreSimulator/Caches",
            "Library/pnpm",
            ".npm",
            ".gradle/caches",
            ".Trash"
        ]
        return relativeContainers.map { home.appendingPathComponent($0, isDirectory: true).standardizedFileURL }
    }

    /// 在真正执行删除前二次核验系统垃圾条目是否完全符合安全白名单与非符号链接约束。
    static func canSafelyCleanSystemItem(_ item: SystemJunkItem, homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let target = item.url.standardizedFileURL
        guard DiskAllocationMeasurer.existsWithoutFollowingSymlink(target),
              !DiskAllocationMeasurer.isSymbolicLink(target) else {
            return false
        }
        if isForbiddenSystemJunkTarget(target, homeDirectory: homeDirectory) {
            return false
        }

        let home = homeDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let resolvedParent = target.deletingLastPathComponent().resolvingSymlinksInPath()
        let resolvedTargetPath = resolvedParent.appendingPathComponent(target.lastPathComponent).path

        // 废纸篓特例：条目本身代表 ~/.Trash，实际执行时只清空其内部子项，绝不删除 ~/.Trash 目录壳。
        let trashPath = home.appendingPathComponent(".Trash", isDirectory: true).resolvingSymlinksInPath().path
        if item.category == .trash {
            return resolvedTargetPath == trashPath && DiskAllocationMeasurer.isRealDirectory(target)
        }

        // CrashReporter 与 CoreSimulator/Caches 允许清理该明确白名单目录本身或其子项。
        let explicitCleanableDirectories = [
            home.appendingPathComponent("Library/Application Support/CrashReporter", isDirectory: true).resolvingSymlinksInPath().path,
            home.appendingPathComponent("Library/Developer/CoreSimulator/Caches", isDirectory: true).resolvingSymlinksInPath().path,
            home.appendingPathComponent("Library/pnpm/store", isDirectory: true).resolvingSymlinksInPath().path,
            home.appendingPathComponent(".npm/_cacache", isDirectory: true).resolvingSymlinksInPath().path
        ]
        if explicitCleanableDirectories.contains(resolvedTargetPath) {
            return true
        }

        // 其余系统缓存条目必须严格位于白名单父容器的至少下一级子路径中。
        for container in allowedSystemCacheContainers(homeDirectory: homeDirectory) {
            let containerPath = container.resolvingSymlinksInPath().path
            if resolvedTargetPath != containerPath && resolvedTargetPath.hasPrefix(containerPath + "/") {
                return true
            }
        }
        return false
    }

    // ── 异步与同步扫描主流程 ──

    /// 异步执行系统与开发工具垃圾扫描，自动在后台线程运行并响应任务取消。
    func scanAsync(progress: (@Sendable (String) -> Void)? = nil) async throws -> [SystemJunkItem] {
        let scanner = self
        let worker = Task.detached(priority: .userInitiated) {
            try scanner.scan(progress: progress)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    /// 同步执行系统与开发工具垃圾扫描，严格限制在安全白名单路径内。
    func scan(progress: (@Sendable (String) -> Void)? = nil) throws -> [SystemJunkItem] {
        try Task.checkCancellation()
        var results: [SystemJunkItem] = []

        progress?("正在扫描应用运行缓存 (~/Library/Caches)…")
        try results.append(contentsOf: scanAppCaches())

        try Task.checkCancellation()
        progress?("正在扫描运行日志与崩溃诊断报告…")
        try results.append(contentsOf: scanAppLogs())

        try Task.checkCancellation()
        progress?("正在扫描 Xcode 与模拟器全局缓存…")
        try results.append(contentsOf: scanXcodeGlobalCaches())

        try Task.checkCancellation()
        progress?("正在扫描包管理器离线下载缓存…")
        try results.append(contentsOf: scanPackageManagerCaches())

        try Task.checkCancellation()
        progress?("正在统计废纸篓占用空间…")
        if let trashItem = try scanTrash() {
            results.append(trashItem)
        }

        return results.sorted { lhs, rhs in
            if lhs.allocatedBytes != rhs.allocatedBytes {
                return lhs.allocatedBytes > rhs.allocatedBytes
            }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }

    // ── 分项白名单扫描实现 ──

    private func scanAppCaches() throws -> [SystemJunkItem] {
        let cachesDir = homeDirectory.appendingPathComponent("Library/Caches", isDirectory: true)
        guard DiskAllocationMeasurer.isRealDirectory(cachesDir) else { return [] }

        let children = (try? FileManager.default.contentsOfDirectory(
            at: cachesDir,
            includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        var items: [SystemJunkItem] = []
        for child in children {
            try Task.checkCancellation()
            let folderName = child.lastPathComponent
            let lowered = folderName.lowercased()

            // 跳过系统关键保护缓存、专属开发工具缓存及所有符号链接。
            if Self.isProtectedSystemCacheName(folderName, currentBundleIdentifier: currentBundleIdentifier) {
                continue
            }
            if Self.dedicatedCategoryCacheNamesLowercased.contains(lowered) {
                continue
            }
            if DiskAllocationMeasurer.isSymbolicLink(child) {
                continue
            }
            if Self.isForbiddenSystemJunkTarget(child, homeDirectory: homeDirectory) {
                continue
            }

            let measurement = try DiskAllocationMeasurer.measure(at: child)
            // 忽略不足 64 KB 的极小空壳缓存目录，保持列表聚焦高价值空间项。
            guard measurement.allocatedBytes >= 65_536 else { continue }

            items.append(
                SystemJunkItem(
                    category: .appCaches,
                    title: Self.friendlyCacheTitle(for: folderName),
                    subtitle: CleanerFormatting.abbreviatePath(child, homeDirectory: homeDirectory),
                    url: child,
                    allocatedBytes: measurement.allocatedBytes,
                    lastModified: measurement.lastModified,
                    recommended: true
                )
            )
        }
        return items
    }

    private func scanAppLogs() throws -> [SystemJunkItem] {
        var items: [SystemJunkItem] = []

        // 扫描 ~/Library/Logs 下安全的一级日志目录或日志文件（自动避开当前应用自身日志目录）。
        let logsDir = homeDirectory.appendingPathComponent("Library/Logs", isDirectory: true)
        if DiskAllocationMeasurer.isRealDirectory(logsDir) {
            let children = (try? FileManager.default.contentsOfDirectory(
                at: logsDir,
                includingPropertiesForKeys: [.isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            )) ?? []

            for child in children {
                try Task.checkCancellation()
                let name = child.lastPathComponent
                let lowered = name.lowercased()
                if lowered == "puar" || lowered == "shoubian" { continue }
                if child.standardizedFileURL == AppLog.defaultUserLogDirectory.standardizedFileURL { continue }
                if DiskAllocationMeasurer.isSymbolicLink(child) { continue }
                if Self.isForbiddenSystemJunkTarget(child, homeDirectory: homeDirectory) { continue }

                let measurement = try DiskAllocationMeasurer.measure(at: child)
                guard measurement.allocatedBytes >= 16_384 else { continue }

                let title = (name == "DiagnosticReports") ? "系统诊断与崩溃报告 (DiagnosticReports)" : "\(name) 运行日志"
                items.append(
                    SystemJunkItem(
                        category: .appLogs,
                        title: title,
                        subtitle: CleanerFormatting.abbreviatePath(child, homeDirectory: homeDirectory),
                        url: child,
                        allocatedBytes: measurement.allocatedBytes,
                        lastModified: measurement.lastModified,
                        recommended: true
                    )
                )
            }
        }

        // 唯一允许触碰的 Application Support 子目录：CrashReporter 历史崩溃转储。
        let crashReporter = homeDirectory.appendingPathComponent("Library/Application Support/CrashReporter", isDirectory: true)
        if DiskAllocationMeasurer.isRealDirectory(crashReporter) {
            let measurement = try DiskAllocationMeasurer.measure(at: crashReporter)
            if measurement.allocatedBytes > 0 {
                items.append(
                    SystemJunkItem(
                        category: .appLogs,
                        title: "应用崩溃历史记录 (CrashReporter)",
                        subtitle: CleanerFormatting.abbreviatePath(crashReporter, homeDirectory: homeDirectory),
                        url: crashReporter,
                        allocatedBytes: measurement.allocatedBytes,
                        lastModified: measurement.lastModified,
                        recommended: true
                    )
                )
            }
        }

        return items
    }

    private func scanXcodeGlobalCaches() throws -> [SystemJunkItem] {
        struct Spec {
            let relativePath: String
            let title: String
            let recommended: Bool
            let caution: String?
        }

        let specs: [Spec] = [
            Spec(
                relativePath: "Library/Developer/Xcode/DerivedData",
                title: "Xcode 全局编译派生数据 (DerivedData)",
                recommended: true,
                caution: nil
            ),
            Spec(
                relativePath: "Library/Developer/Xcode/iOS DeviceSupport",
                title: "iOS 真机调试符号缓存 (iOS DeviceSupport)",
                recommended: true,
                caution: nil
            ),
            Spec(
                relativePath: "Library/Developer/Xcode/watchOS DeviceSupport",
                title: "watchOS 真机调试符号缓存",
                recommended: true,
                caution: nil
            ),
            Spec(
                relativePath: "Library/Developer/Xcode/tvOS DeviceSupport",
                title: "tvOS 真机调试符号缓存",
                recommended: true,
                caution: nil
            ),
            Spec(
                relativePath: "Library/Developer/Xcode/visionOS DeviceSupport",
                title: "visionOS 真机调试符号缓存",
                recommended: true,
                caution: nil
            ),
            Spec(
                relativePath: "Library/Caches/com.apple.dt.Xcode",
                title: "Xcode 运行时缓存 (Xcode Caches)",
                recommended: true,
                caution: nil
            ),
            Spec(
                relativePath: "Library/Developer/CoreSimulator/Caches",
                title: "CoreSimulator 模拟器系统缓存",
                recommended: true,
                caution: nil
            ),
            Spec(
                relativePath: "Library/Developer/Xcode/Archives",
                title: "Xcode 历史打包归档 (Archives)",
                recommended: false,
                caution: "历史打包归档，请确认无需符号化后再勾选"
            )
        ]

        var items: [SystemJunkItem] = []
        for spec in specs {
            try Task.checkCancellation()
            let target = homeDirectory.appendingPathComponent(spec.relativePath, isDirectory: true)
            guard DiskAllocationMeasurer.isRealDirectory(target) else { continue }
            let measurement = try DiskAllocationMeasurer.measure(at: target)
            guard measurement.allocatedBytes > 0 else { continue }

            items.append(
                SystemJunkItem(
                    category: .xcodeGlobal,
                    title: spec.title,
                    subtitle: CleanerFormatting.abbreviatePath(target, homeDirectory: homeDirectory),
                    url: target,
                    allocatedBytes: measurement.allocatedBytes,
                    lastModified: measurement.lastModified,
                    recommended: spec.recommended,
                    cautionNote: spec.caution
                )
            )
        }
        return items
    }

    private func scanPackageManagerCaches() throws -> [SystemJunkItem] {
        struct PackageSpec {
            let relativePath: String
            let title: String
            let caution: String?
        }

        let fixedSpecs: [PackageSpec] = [
            PackageSpec(relativePath: "Library/Caches/Homebrew", title: "Homebrew 软件包下载缓存", caution: nil),
            PackageSpec(relativePath: "Library/Caches/CocoaPods", title: "CocoaPods 依赖源码缓存", caution: nil),
            PackageSpec(relativePath: ".npm/_cacache", title: "npm 内容寻址下载缓存 (_cacache)", caution: nil),
            PackageSpec(relativePath: "Library/Caches/Yarn", title: "Yarn 软件包下载缓存", caution: nil),
            PackageSpec(relativePath: "Library/pnpm/store", title: "pnpm 全局存储仓库缓存 (pnpm store)", caution: nil),
            PackageSpec(relativePath: "Library/Caches/pnpm", title: "pnpm 下载元数据缓存", caution: nil),
            PackageSpec(relativePath: "Library/Caches/pip", title: "Python pip 离线轮子下载缓存", caution: nil)
        ]

        var items: [SystemJunkItem] = []
        for spec in fixedSpecs {
            try Task.checkCancellation()
            let target = homeDirectory.appendingPathComponent(spec.relativePath, isDirectory: true)
            guard DiskAllocationMeasurer.isRealDirectory(target) else { continue }
            let measurement = try DiskAllocationMeasurer.measure(at: target)
            guard measurement.allocatedBytes > 0 else { continue }

            items.append(
                SystemJunkItem(
                    category: .packageCaches,
                    title: spec.title,
                    subtitle: CleanerFormatting.abbreviatePath(target, homeDirectory: homeDirectory),
                    url: target,
                    allocatedBytes: measurement.allocatedBytes,
                    lastModified: measurement.lastModified,
                    recommended: true,
                    cautionNote: spec.caution
                )
            )
        }

        // 扫描 Gradle 全局构建缓存目录 ~/.gradle/caches/build-cache-*
        let gradleCachesRoot = homeDirectory.appendingPathComponent(".gradle/caches", isDirectory: true)
        if DiskAllocationMeasurer.isRealDirectory(gradleCachesRoot) {
            let children = (try? FileManager.default.contentsOfDirectory(
                at: gradleCachesRoot,
                includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []

            for child in children where child.lastPathComponent.hasPrefix("build-cache-") {
                try Task.checkCancellation()
                guard DiskAllocationMeasurer.isRealDirectory(child) else { continue }
                let measurement = try DiskAllocationMeasurer.measure(at: child)
                guard measurement.allocatedBytes > 0 else { continue }

                items.append(
                    SystemJunkItem(
                        category: .packageCaches,
                        title: "Gradle 全局构建缓存 (\(child.lastPathComponent))",
                        subtitle: CleanerFormatting.abbreviatePath(child, homeDirectory: homeDirectory),
                        url: child,
                        allocatedBytes: measurement.allocatedBytes,
                        lastModified: measurement.lastModified,
                        recommended: true
                    )
                )
            }
        }

        return items
    }

    private func scanTrash() throws -> SystemJunkItem? {
        let trashDir = homeDirectory.appendingPathComponent(".Trash", isDirectory: true)
        guard DiskAllocationMeasurer.isRealDirectory(trashDir) else { return nil }
        let measurement = try DiskAllocationMeasurer.measureImmediateChildren(of: trashDir)
        guard measurement.allocatedBytes > 0, measurement.itemCount > 0 else { return nil }

        return SystemJunkItem(
            category: .trash,
            title: "废纸篓 (\(measurement.itemCount) 个待清空项)",
            subtitle: CleanerFormatting.abbreviatePath(trashDir, homeDirectory: homeDirectory),
            url: trashDir,
            allocatedBytes: measurement.allocatedBytes,
            lastModified: measurement.lastModified,
            recommended: false,
            cautionNote: "清空废纸篓后不可还原"
        )
    }

    /// 将反向域名形式的缓存目录名称转换为更直观的可读标题。
    private static func friendlyCacheTitle(for folderName: String) -> String {
        let parts = folderName.split(separator: ".")
        if parts.count >= 3,
           let first = parts.first?.lowercased(),
           ["com", "org", "io", "net", "app", "dev", "me", "co"].contains(first),
           let tail = parts.last,
           tail.count >= 2 {
            let readable = String(tail)
            return "\(readable) (\(folderName))"
        }
        return folderName
    }
}
