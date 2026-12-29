import AppKit
import Foundation
import SwiftUI

// ── 空间清理视图顶部分段枚举 ──

/// 空间清理工作台顶部分段标签枚举。
enum CleanerViewTab: String, CaseIterable, Identifiable, Sendable {
    case overview
    case systemJunk
    case projectCaches

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "总览与全部"
        case .systemJunk: "系统与工具缓存"
        case .projectCaches: "项目构建缓存"
        }
    }

    var icon: String {
        switch self {
        case .overview: "chart.pie.fill"
        case .systemJunk: "internaldrive"
        case .projectCaches: "hammer.fill"
        }
    }
}

/// 复选框三态视觉状态枚举。
enum CleanerCheckboxState: Equatable, Sendable {
    case unchecked
    case partial
    case checked
}

// ── 进度回调高频节流器 ──

/// 限制后台高速文件扫描向主线程派发状态文本的频率，确保界面流畅不卡顿。
private final class ScanProgressThrottler: @unchecked Sendable {
    private let lock = NSLock()
    private var lastEmitNanoseconds: UInt64 = 0
    private let minIntervalNanoseconds: UInt64
    private let onUpdate: @Sendable (String) -> Void

    init(intervalMilliseconds: UInt64 = 70, onUpdate: @escaping @Sendable (String) -> Void) {
        self.minIntervalNanoseconds = intervalMilliseconds * 1_000_000
        self.onUpdate = onUpdate
    }

    func emit(_ text: String) {
        let now = DispatchTime.now().uptimeNanoseconds
        lock.lock()
        let shouldEmit = (now - lastEmitNanoseconds) >= minIntervalNanoseconds
        if shouldEmit {
            lastEmitNanoseconds = now
        }
        lock.unlock()
        if shouldEmit {
            onUpdate(text)
        }
    }
}

// ── 空间清理核心状态控制器 ──

/// 统筹系统垃圾与多语言工程构建缓存扫描、目录管理、智能筛选及安全清理的主控制器。
@MainActor
final class CleanerController: ObservableObject {
    static let shared = CleanerController()

    private static let scanRootsStorageKey = "cleaner.scanRootPaths.v1"
    private static let scanRootsInitializedKey = "cleaner.scanRootsInitialized.v1"
    private static let executionModeStorageKey = "cleaner.executionMode.v1"

    /// 常见开发者本地代码工作区相对主目录的候选探测列表。
    static let defaultCandidateWorkspaceRelativePaths: [String] = [
        "projects",
        "Developer",
        "WeChatProjects",
        "Code",
        "Workspace",
        "Documents/GitHub"
    ]

    /// 判定项目为近期活跃工程的天数阈值（推荐安全项默认排除近期活跃工程的第三方依赖包目录）。
    static let activeProjectProtectionDays = 14

    let homeDirectory: URL
    private let userDefaults: UserDefaults
    private var scanTask: Task<Void, Never>?

    @Published private(set) var scanRoots: [URL] = []
    @Published private(set) var isScanning = false
    @Published private(set) var isCleaning = false
    @Published private(set) var hasCompletedScan = false
    @Published private(set) var lastScanDate: Date?
    @Published private(set) var scanProgressText = ""

    @Published private(set) var systemJunkItems: [SystemJunkItem] = []
    @Published private(set) var projectEntries: [ProjectBuildCleanEntry] = []

    @Published var selectedSystemItemIDs: Set<String> = []
    @Published var selectedArtifactIDs: Set<String> = []

    @Published var executionMode: CleanExecutionMode = .moveToTrash {
        didSet {
            userDefaults.set(executionMode.rawValue, forKey: Self.executionModeStorageKey)
        }
    }

    @Published var activeTab: CleanerViewTab = .overview
    @Published var searchQuery = ""
    @Published var ecosystemFilter: ProjectEcosystem?
    @Published var showingScanRootsPanel = false
    @Published var pendingConfirmation: CleanConfirmationSummary?

    @Published var statusMessage = ""
    @Published var errorMessage = ""
    @Published private(set) var lastFreedBytes: Int64?

    init(
        userDefaults: UserDefaults = .standard,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        autoDetectDefaults: Bool = true
    ) {
        self.userDefaults = userDefaults
        self.homeDirectory = homeDirectory.standardizedFileURL

        if let rawMode = userDefaults.string(forKey: Self.executionModeStorageKey),
           let savedMode = CleanExecutionMode(rawValue: rawMode) {
            self.executionMode = savedMode
        }

        loadOrDetectScanRoots(autoDetectDefaults: autoDetectDefaults)
    }

    // ── 代码扫描目录探测、添加、移除与持久化 ──

    private func loadOrDetectScanRoots(autoDetectDefaults: Bool) {
        let alreadyInitialized = userDefaults.bool(forKey: Self.scanRootsInitializedKey)
        if alreadyInitialized, let storedPaths = userDefaults.stringArray(forKey: Self.scanRootsStorageKey) {
            let urls = storedPaths.map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL }
            self.scanRoots = Self.deduplicateExistingDirectories(urls)
            return
        }

        guard autoDetectDefaults else {
            self.scanRoots = []
            return
        }

        let detected = Self.detectDefaultWorkspaceDirectories(homeDirectory: homeDirectory)
        self.scanRoots = detected
        persistScanRoots()
    }

    /// 自动探测本机实际存在的常见代码工作区目录，并按底层文件标识去重以兼容大小写不敏感文件系统。
    static func detectDefaultWorkspaceDirectories(homeDirectory: URL) -> [URL] {
        let home = homeDirectory.standardizedFileURL
        let candidates = defaultCandidateWorkspaceRelativePaths.map {
            home.appendingPathComponent($0, isDirectory: true).standardizedFileURL
        }
        return deduplicateExistingDirectories(candidates)
    }

    private static func deduplicateExistingDirectories(_ urls: [URL]) -> [URL] {
        var result: [URL] = []
        var seenFileIDs = Set<AnyHashable>()
        var seenLowerPaths = Set<String>()

        for url in urls {
            let standardized = url.standardizedFileURL
            guard DiskAllocationMeasurer.isRealDirectory(standardized) else { continue }
            let resolved = standardized.resolvingSymlinksInPath()

            if let resourceID = (try? resolved.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? AnyHashable {
                if seenFileIDs.contains(resourceID) { continue }
                seenFileIDs.insert(resourceID)
            }
            let lowerPath = resolved.path.lowercased()
            if seenLowerPaths.contains(lowerPath) { continue }
            seenLowerPaths.insert(lowerPath)

            result.append(resolved)
        }
        return result
    }

    private func persistScanRoots() {
        userDefaults.set(true, forKey: Self.scanRootsInitializedKey)
        userDefaults.set(scanRoots.map(\.path), forKey: Self.scanRootsStorageKey)
    }

    /// 弹出系统文件夹选择面板以添加自定义代码工作区扫描目录。
    func chooseAndAddScanRoots() {
        let panel = NSOpenPanel()
        panel.title = "添加代码工作区扫描目录"
        panel.message = "选择存放开发工程的文件夹（例如代码工作区根目录），仅扫描构建缓存，绝不改动源代码。"
        panel.prompt = "添加目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.treatsFilePackagesAsDirectories = false

        guard panel.runModal() == .OK else { return }
        var addedCount = 0
        for url in panel.urls {
            if addScanRoot(url) {
                addedCount += 1
            }
        }
        if addedCount > 0 {
            statusMessage = "已添加 \(addedCount) 个代码扫描目录。"
            if hasCompletedScan && !isScanning {
                startScan()
            }
        }
    }

    /// 校验并添加单个代码扫描根目录；若路径落入系统核心或个人主目录顶层则拒绝并给出提示。
    @discardableResult
    func addScanRoot(_ url: URL) -> Bool {
        errorMessage = ""
        let standardized = url.standardizedFileURL
        guard DiskAllocationMeasurer.isRealDirectory(standardized) else {
            errorMessage = "所选路径不是有效文件夹或为符号链接，已跳过。"
            return false
        }

        let resolved = standardized.resolvingSymlinksInPath()
        let homeResolved = homeDirectory.resolvingSymlinksInPath()

        // 防止用户误将磁盘根目录、个人主目录本身或系统资料库添加为工程扫描目录。
        let disallowedExactPaths: Set<String> = [
            "/",
            "/System",
            "/Library",
            "/Applications",
            "/Users",
            homeResolved.path,
            homeResolved.appendingPathComponent("Library").path,
            homeResolved.appendingPathComponent("Pictures").path,
            homeResolved.appendingPathComponent("Movies").path,
            homeResolved.appendingPathComponent("Music").path,
            homeResolved.appendingPathComponent(".Trash").path
        ]
        if disallowedExactPaths.contains(resolved.path) ||
            resolved.path.hasPrefix(homeResolved.appendingPathComponent("Library").path + "/") {
            errorMessage = "为确保安全与扫描效率，请添加具体的代码工作区目录（如 ~/projects），勿直接添加个人主目录或系统资料库。"
            return false
        }

        let deduplicated = Self.deduplicateExistingDirectories(scanRoots + [resolved])
        guard deduplicated.count > scanRoots.count else {
            return false
        }
        scanRoots = deduplicated
        persistScanRoots()
        AppLog.info("Cleaner", "添加代码扫描目录", metadata: ["path": resolved.path])
        return true
    }

    /// 移除指定的代码扫描目录，并同步清理界面中归属该目录的扫描条目。
    func removeScanRoot(_ url: URL) {
        let resolvedPath = url.standardizedFileURL.resolvingSymlinksInPath().path
        scanRoots.removeAll { $0.standardizedFileURL.resolvingSymlinksInPath().path == resolvedPath }
        persistScanRoots()

        // 若某项目不再归属于剩余任何扫描目录，则从当前结果中移除。
        let remainingRoots = scanRoots.map { $0.standardizedFileURL.resolvingSymlinksInPath().path }
        var removedArtifactIDs = Set<String>()
        projectEntries.removeAll { entry in
            let projPath = entry.projectRoot.resolvingSymlinksInPath().path
            let stillCovered = remainingRoots.contains { rootPath in
                projPath == rootPath || projPath.hasPrefix(rootPath + "/")
            }
            if !stillCovered {
                for artifact in entry.artifacts {
                    removedArtifactIDs.insert(artifact.id)
                }
            }
            return !stillCovered
        }
        selectedArtifactIDs.subtract(removedArtifactIDs)
        AppLog.info("Cleaner", "移除代码扫描目录", metadata: ["path": resolvedPath])
    }

    /// 恢复本机默认自动探测到的代码工作区目录集合。
    func restoreDefaultScanRoots() {
        errorMessage = ""
        let detected = Self.detectDefaultWorkspaceDirectories(homeDirectory: homeDirectory)
        scanRoots = detected
        persistScanRoots()
        statusMessage = detected.isEmpty ? "未探测到常见默认代码目录，请手动添加。" : "已恢复 \(detected.count) 个默认代码扫描目录。"
        if hasCompletedScan && !isScanning {
            startScan()
        }
    }

    // ── 并发扫描与取消控制 ──

    /// 启动系统与工具垃圾 + 多语言工程构建缓存并发深度扫描。
    func startScan() {
        guard !isCleaning else { return }
        scanTask?.cancel()

        isScanning = true
        errorMessage = ""
        statusMessage = ""
        lastFreedBytes = nil
        scanProgressText = "正在准备并发扫描引擎…"

        let home = homeDirectory
        let roots = scanRoots
        let bundleID = Bundle.main.bundleIdentifier

        let throttler = ScanProgressThrottler(intervalMilliseconds: 75) { [weak self] message in
            Task { @MainActor [weak self] in
                guard let self, self.isScanning else { return }
                self.scanProgressText = message
            }
        }

        scanTask = Task { [weak self] in
            let startedAt = Date()
            let systemScanner = SystemJunkScanner(homeDirectory: home, currentBundleIdentifier: bundleID)
            let projectScanner = ProjectBuildCacheScanner()

            do {
                async let systemTask = systemScanner.scanAsync { text in
                    throttler.emit(text)
                }
                async let projectsTask = projectScanner.scanAsync(roots: roots) { text in
                    throttler.emit(text)
                }

                let (scannedSystem, scannedProjects) = try await (systemTask, projectsTask)
                try Task.checkCancellation()

                guard let self else { return }
                self.systemJunkItems = scannedSystem
                self.projectEntries = scannedProjects
                self.hasCompletedScan = true
                self.lastScanDate = Date()
                self.isScanning = false
                self.scanProgressText = ""

                // 默认套用「推荐安全项」智能勾选方案。
                self.applyRecommendedSafeSelection()

                let elapsedMs = Int(Date().timeIntervalSince(startedAt) * 1000)
                AppLog.info(
                    "Cleaner",
                    "空间清理并发扫描完成",
                    metadata: [
                        "elapsedMs": "\(elapsedMs)",
                        "systemItems": "\(scannedSystem.count)",
                        "projects": "\(scannedProjects.count)",
                        "totalBytes": "\(self.totalDiscoveredBytes)"
                    ]
                )
                MemoryRelief.releaseUnusedHeap()
            } catch is CancellationError {
                guard let self else { return }
                self.isScanning = false
                self.scanProgressText = ""
                self.statusMessage = "已取消本次空间扫描。"
            } catch {
                guard let self else { return }
                self.isScanning = false
                self.scanProgressText = ""
                self.errorMessage = "扫描过程中发生异常：\(error.localizedDescription)"
                AppLog.error("Cleaner", "空间清理扫描异常", metadata: ["error": error.localizedDescription])
            }
        }
    }

    /// 立即中止正在执行的后台扫描任务。
    func cancelScan() {
        guard isScanning else { return }
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
        scanProgressText = ""
        statusMessage = "已取消扫描。"
    }

    // ── 智能勾选快捷动作 ──

    /// 智能快捷动作：「推荐安全项」
    /// 勾选所有推荐的系统缓存与项目编译构建缓存，默认排除历史打包归档、废纸篓、当前自身运行工程及活跃项目的依赖目录。
    func applyRecommendedSafeSelection() {
        let now = Date()
        var nextSystem = Set<String>()
        for item in systemJunkItems where item.recommended && item.category.defaultSelected {
            nextSystem.insert(item.id)
        }

        var nextArtifacts = Set<String>()
        for entry in projectEntries where !entry.isCurrentRunningRepo {
            let isInactiveProject = entry.isInactive(olderThanDays: Self.activeProjectProtectionDays, referenceDate: now)
            for artifact in entry.artifacts {
                if artifact.isDependencyDirectory {
                    // 近期活跃工程的 node_modules / Pods 默认排除，仅对长期闲置工程按需纳入或保持排除。
                    if isInactiveProject && entry.isInactive(olderThanDays: 30, referenceDate: now) {
                        nextArtifacts.insert(artifact.id)
                    }
                } else {
                    nextArtifacts.insert(artifact.id)
                }
            }
        }

        selectedSystemItemIDs = nextSystem
        selectedArtifactIDs = nextArtifacts
    }

    /// 智能快捷动作：「仅勾选 7 天前非活跃项目构建缓存」
    func selectInactiveProjectsOnly(olderThanDays days: Int = 7) {
        let now = Date()
        selectedSystemItemIDs.removeAll()
        var nextArtifacts = Set<String>()

        for entry in projectEntries where !entry.isCurrentRunningRepo {
            guard entry.isInactive(olderThanDays: days, referenceDate: now) else { continue }
            for artifact in entry.artifacts {
                nextArtifacts.insert(artifact.id)
            }
        }
        selectedArtifactIDs = nextArtifacts
        if activeTab == .systemJunk {
            activeTab = .projectCaches
        }
    }

    /// 一键在当前过滤可见的项目列表中包含或排除所有第三方依赖目录（如 `node_modules`、`Pods`）。
    func toggleAllDependencyDirectories() {
        let dependencyIDs = Set(
            filteredProjectEntries
                .filter { !$0.isCurrentRunningRepo }
                .flatMap(\.artifacts)
                .filter(\.isDependencyDirectory)
                .map(\.id)
        )
        guard !dependencyIDs.isEmpty else { return }

        if dependencyIDs.isSubset(of: selectedArtifactIDs) {
            selectedArtifactIDs.subtract(dependencyIDs)
        } else {
            selectedArtifactIDs.formUnion(dependencyIDs)
        }
    }

    /// 判断当前可见项目的依赖目录是否已全部勾选。
    var areVisibleDependencyDirectoriesAllSelected: Bool {
        let dependencyIDs = Set(
            filteredProjectEntries
                .filter { !$0.isCurrentRunningRepo }
                .flatMap(\.artifacts)
                .filter(\.isDependencyDirectory)
                .map(\.id)
        )
        return !dependencyIDs.isEmpty && dependencyIDs.isSubset(of: selectedArtifactIDs)
    }

    /// 当前是否存在可切换的第三方依赖目录。
    var hasAnyVisibleDependencyDirectory: Bool {
        filteredProjectEntries.contains { entry in
            entry.artifacts.contains(where: \.isDependencyDirectory)
        }
    }

    /// 全选当前标签页与筛选条件下的可见安全项（仍不强行勾选废纸篓与历史归档，除非用户单独点击它们）。
    func selectAllVisibleSafeItems() {
        if activeTab != .projectCaches {
            for item in filteredSystemItems where item.recommended {
                selectedSystemItemIDs.insert(item.id)
            }
        }
        if activeTab != .systemJunk {
            for entry in filteredProjectEntries where !entry.isCurrentRunningRepo {
                for artifact in entry.artifacts {
                    selectedArtifactIDs.insert(artifact.id)
                }
            }
        }
    }

    /// 清空所有已勾选条目。
    func clearAllSelections() {
        selectedSystemItemIDs.removeAll()
        selectedArtifactIDs.removeAll()
    }

    // ── 单项与分组勾选切换 ──

    func toggleSystemItem(_ item: SystemJunkItem) {
        if selectedSystemItemIDs.contains(item.id) {
            selectedSystemItemIDs.remove(item.id)
        } else {
            selectedSystemItemIDs.insert(item.id)
        }
    }

    func categoryCheckboxState(_ category: SystemJunkCategory, in items: [SystemJunkItem]) -> CleanerCheckboxState {
        let categoryItems = items.filter { $0.category == category }
        guard !categoryItems.isEmpty else { return .unchecked }
        let selectedCount = categoryItems.filter { selectedSystemItemIDs.contains($0.id) }.count
        if selectedCount == 0 { return .unchecked }
        if selectedCount == categoryItems.count { return .checked }
        return .partial
    }

    func toggleSystemCategory(_ category: SystemJunkCategory, in items: [SystemJunkItem]) {
        let categoryItems = items.filter { $0.category == category }
        guard !categoryItems.isEmpty else { return }
        let state = categoryCheckboxState(category, in: items)
        if state == .checked {
            for item in categoryItems {
                selectedSystemItemIDs.remove(item.id)
            }
        } else {
            for item in categoryItems {
                selectedSystemItemIDs.insert(item.id)
            }
        }
    }

    func projectCheckboxState(_ entry: ProjectBuildCleanEntry) -> CleanerCheckboxState {
        guard !entry.artifacts.isEmpty else { return .unchecked }
        let selectedCount = entry.artifacts.filter { selectedArtifactIDs.contains($0.id) }.count
        if selectedCount == 0 { return .unchecked }
        if selectedCount == entry.artifacts.count { return .checked }
        return .partial
    }

    func toggleProjectEntry(_ entry: ProjectBuildCleanEntry) {
        let state = projectCheckboxState(entry)
        if state == .checked {
            for artifact in entry.artifacts {
                selectedArtifactIDs.remove(artifact.id)
            }
        } else {
            for artifact in entry.artifacts {
                selectedArtifactIDs.insert(artifact.id)
            }
        }
    }

    func toggleArtifact(_ artifact: ProjectArtifactDir) {
        if selectedArtifactIDs.contains(artifact.id) {
            selectedArtifactIDs.remove(artifact.id)
        } else {
            selectedArtifactIDs.insert(artifact.id)
        }
    }

    // ── 容量汇总与搜索筛选计算属性 ──

    var totalDiscoveredSystemBytes: Int64 {
        systemJunkItems.reduce(0) { $0 + $1.allocatedBytes }
    }

    var totalDiscoveredProjectBytes: Int64 {
        projectEntries.reduce(0) { $0 + $1.totalBytes }
    }

    var totalDiscoveredBytes: Int64 {
        totalDiscoveredSystemBytes + totalDiscoveredProjectBytes
    }

    var selectedSystemBytes: Int64 {
        systemJunkItems.reduce(0) { partial, item in
            selectedSystemItemIDs.contains(item.id) ? partial + item.allocatedBytes : partial
        }
    }

    var selectedProjectBytes: Int64 {
        projectEntries.reduce(0) { partial, entry in
            partial + entry.selectedBytes(selectedArtifactIDs: selectedArtifactIDs)
        }
    }

    var totalSelectedBytes: Int64 {
        selectedSystemBytes + selectedProjectBytes
    }

    var selectedTotalCount: Int {
        selectedSystemItemIDs.count + selectedArtifactIDs.count
    }

    var filteredSystemItems: [SystemJunkItem] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return systemJunkItems }
        return systemJunkItems.filter { item in
            item.title.localizedCaseInsensitiveContains(trimmed) ||
            item.subtitle.localizedCaseInsensitiveContains(trimmed) ||
            item.category.title.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var filteredProjectEntries: [ProjectBuildCleanEntry] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return projectEntries.filter { entry in
            if let ecosystemFilter, entry.ecosystem != ecosystemFilter {
                return false
            }
            guard !trimmed.isEmpty else { return true }
            if entry.projectName.localizedCaseInsensitiveContains(trimmed) ||
                entry.projectRoot.path.localizedCaseInsensitiveContains(trimmed) ||
                entry.ecosystem.displayName.localizedCaseInsensitiveContains(trimmed) ||
                entry.effectiveBadgeTitle.localizedCaseInsensitiveContains(trimmed) {
                return true
            }
            return entry.artifacts.contains {
                $0.relativePath.localizedCaseInsensitiveContains(trimmed) ||
                $0.kindLabel.localizedCaseInsensitiveContains(trimmed)
            }
        }
    }

    /// 统计某个语言生态下的工程数量，用于筛选胶囊徽标。
    func projectCount(for ecosystem: ProjectEcosystem) -> Int {
        projectEntries.filter { $0.ecosystem == ecosystem }.count
    }

    /// 统计某个扫描根目录下发现的工程数量与总缓存字节数。
    func statsForScanRoot(_ root: URL) -> (projectCount: Int, totalBytes: Int64) {
        let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        var count = 0
        var bytes: Int64 = 0
        for entry in projectEntries {
            let projPath = entry.projectRoot.resolvingSymlinksInPath().path
            if projPath == rootPath || projPath.hasPrefix(rootPath + "/") {
                count += 1
                bytes += entry.totalBytes
            }
        }
        return (count, bytes)
    }

    // ── 清理确认摘要构建与安全执行闭环 ──

    /// 构建当前已勾选项目的清理前确认摘要并打开确认弹窗。
    func prepareCleanConfirmation() {
        guard !isScanning, !isCleaning else { return }
        let summary = buildConfirmationSummary()
        guard !summary.isEmpty else { return }
        pendingConfirmation = summary
    }

    func buildConfirmationSummary() -> CleanConfirmationSummary {
        let chosenSystem = systemJunkItems.filter { selectedSystemItemIDs.contains($0.id) }
        let sysBytes = chosenSystem.reduce(Int64(0)) { $0 + $1.allocatedBytes }
        let hasTrash = chosenSystem.contains { $0.category == .trash }
        let hasArchives = chosenSystem.contains {
            $0.category == .xcodeGlobal && $0.url.lastPathComponent == "Archives"
        }

        var projCount = 0
        var dirCount = 0
        var projBytes: Int64 = 0

        for entry in projectEntries {
            let chosenArtifacts = entry.artifacts.filter { selectedArtifactIDs.contains($0.id) }
            if !chosenArtifacts.isEmpty {
                projCount += 1
                dirCount += chosenArtifacts.count
                projBytes += chosenArtifacts.reduce(Int64(0)) { $0 + $1.allocatedBytes }
            }
        }

        return CleanConfirmationSummary(
            executionMode: executionMode,
            systemItemCount: chosenSystem.count,
            systemBytes: sysBytes,
            includesTrash: hasTrash,
            includesXcodeArchives: hasArchives,
            projectCount: projCount,
            artifactDirCount: dirCount,
            projectBytes: projBytes
        )
    }

    /// 执行经用户确认的空间清理，对每一个目标路径进行清理前安全守卫复核，并实时刷新释放结果。
    func executeConfirmedClean() {
        guard !isCleaning, !isScanning else { return }
        pendingConfirmation = nil

        let chosenSystem = systemJunkItems.filter { selectedSystemItemIDs.contains($0.id) }
        var chosenProjectArtifacts: [(projectRoot: URL, artifact: ProjectArtifactDir)] = []
        for entry in projectEntries {
            for artifact in entry.artifacts where selectedArtifactIDs.contains(artifact.id) {
                chosenProjectArtifacts.append((entry.projectRoot, artifact))
            }
        }

        guard !chosenSystem.isEmpty || !chosenProjectArtifacts.isEmpty else { return }

        isCleaning = true
        errorMessage = ""
        statusMessage = ""

        let mode = executionMode
        let home = homeDirectory
        let allowedRoots = scanRoots

        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                Self.performCleanInBackground(
                    systemItems: chosenSystem,
                    projectArtifacts: chosenProjectArtifacts,
                    mode: mode,
                    homeDirectory: home,
                    allowedRoots: allowedRoots
                )
            }.value

            guard let self else { return }
            self.applyCleanOutcome(outcome, mode: mode)
            self.isCleaning = false
            MemoryRelief.releaseUnusedHeap()
        }
    }

    private struct CleanExecutionOutcome: Sendable {
        var cleanedSystemIDs: Set<String> = []
        var cleanedArtifactIDs: Set<String> = []
        var freedBytes: Int64 = 0
        var failedCount: Int = 0
        var firstFailureReason: String?
    }

    private nonisolated static func performCleanInBackground(
        systemItems: [SystemJunkItem],
        projectArtifacts: [(projectRoot: URL, artifact: ProjectArtifactDir)],
        mode: CleanExecutionMode,
        homeDirectory: URL,
        allowedRoots: [URL]
    ) -> CleanExecutionOutcome {
        var outcome = CleanExecutionOutcome()
        let fm = FileManager.default

        // 1. 逐项校验并清理系统与开发工具缓存。
        for item in systemItems {
            guard SystemJunkScanner.canSafelyCleanSystemItem(item, homeDirectory: homeDirectory) else {
                outcome.failedCount += 1
                if outcome.firstFailureReason == nil {
                    outcome.firstFailureReason = "安全守卫已拦截受保护路径：\(item.title)"
                }
                AppLog.warn("Cleaner", "系统缓存清理被安全守卫拦截", metadata: ["path": item.url.path])
                continue
            }

            if item.category == .trash {
                // 废纸篓只清空其内部子项，绝不删除 ~/.Trash 目录本身。
                let children = (try? fm.contentsOfDirectory(at: item.url, includingPropertiesForKeys: nil, options: [])) ?? []
                var trashAllSucceeded = true
                for child in children {
                    if child.lastPathComponent == ".DS_Store" {
                        try? fm.removeItem(at: child)
                        continue
                    }
                    do {
                        try fm.removeItem(at: child)
                    } catch {
                        trashAllSucceeded = false
                        outcome.failedCount += 1
                        if outcome.firstFailureReason == nil {
                            outcome.firstFailureReason = "废纸篓中部分文件正被占用：\(error.localizedDescription)"
                        }
                    }
                }
                if trashAllSucceeded {
                    outcome.cleanedSystemIDs.insert(item.id)
                    outcome.freedBytes += item.allocatedBytes
                }
                continue
            }

            do {
                try removeTarget(at: item.url, mode: mode, fileManager: fm)
                outcome.cleanedSystemIDs.insert(item.id)
                outcome.freedBytes += item.allocatedBytes
            } catch {
                outcome.failedCount += 1
                if outcome.firstFailureReason == nil {
                    outcome.firstFailureReason = "\(item.title)：\(error.localizedDescription)"
                }
                AppLog.warn("Cleaner", "系统缓存条目清理失败", metadata: ["path": item.url.path, "error": error.localizedDescription])
            }
        }

        // 2. 逐项通过 CleanerSafetyGuard 二次校验并清理项目构建缓存目录。
        for pair in projectArtifacts {
            let target = pair.artifact.url
            guard CleanerSafetyGuard.canSafelyCleanProjectArtifact(
                target: target,
                projectRoot: pair.projectRoot,
                allowedRoots: allowedRoots
            ) else {
                outcome.failedCount += 1
                if outcome.firstFailureReason == nil {
                    outcome.firstFailureReason = "安全边界校验未通过，已跳过：\(pair.artifact.relativePath)"
                }
                AppLog.warn("Cleaner", "项目构建产物清理被安全守卫拦截", metadata: ["path": target.path])
                continue
            }

            do {
                try removeTarget(at: target, mode: mode, fileManager: fm)
                outcome.cleanedArtifactIDs.insert(pair.artifact.id)
                outcome.freedBytes += pair.artifact.allocatedBytes
            } catch {
                outcome.failedCount += 1
                if outcome.firstFailureReason == nil {
                    outcome.firstFailureReason = "\(pair.artifact.relativePath)：\(error.localizedDescription)"
                }
                AppLog.warn("Cleaner", "项目构建缓存目录清理失败", metadata: ["path": target.path, "error": error.localizedDescription])
            }
        }

        return outcome
    }

    private nonisolated static func removeTarget(at url: URL, mode: CleanExecutionMode, fileManager: FileManager) throws {
        // 执行删除前的最后一道物理级符号链接检查，绝对禁止对符号链接执行递归删除。
        guard DiskAllocationMeasurer.existsWithoutFollowingSymlink(url),
              !DiskAllocationMeasurer.isSymbolicLink(url) else {
            throw CocoaError(.fileNoSuchFile)
        }

        switch mode {
        case .moveToTrash:
            try fileManager.trashItem(at: url, resultingItemURL: nil)
        case .permanentDelete:
            try fileManager.removeItem(at: url)
        }
    }

    private func applyCleanOutcome(_ outcome: CleanExecutionOutcome, mode: CleanExecutionMode) {
        // 从内存列表中即时移除已成功清理的系统缓存与工程构建产物。
        systemJunkItems.removeAll { outcome.cleanedSystemIDs.contains($0.id) }
        selectedSystemItemIDs.subtract(outcome.cleanedSystemIDs)

        var updatedProjects: [ProjectBuildCleanEntry] = []
        for var entry in projectEntries {
            entry.artifacts.removeAll { outcome.cleanedArtifactIDs.contains($0.id) }
            if !entry.artifacts.isEmpty {
                updatedProjects.append(entry)
            }
        }
        projectEntries = updatedProjects
        selectedArtifactIDs.subtract(outcome.cleanedArtifactIDs)

        if outcome.freedBytes > 0 {
            lastFreedBytes = outcome.freedBytes
            let formattedSize = CleanerFormatting.formatBytes(outcome.freedBytes)
            let actionDesc = (mode == .moveToTrash) ? "已安全移至废纸篓" : "已永久释放磁盘空间"
            if outcome.failedCount > 0 {
                statusMessage = "本次成功清理 \(formattedSize)（\(actionDesc)）；另有 \(outcome.failedCount) 项因权限或占用未能移除。"
            } else {
                statusMessage = "清理完成！本次已成功释放 \(formattedSize) 空间（\(actionDesc)）。"
            }
        } else if outcome.failedCount > 0 {
            errorMessage = outcome.firstFailureReason ?? "所选条目因系统权限或进程占用未能清理。"
        }

        AppLog.info(
            "Cleaner",
            "空间清理执行结束",
            metadata: [
                "mode": mode.rawValue,
                "freedBytes": "\(outcome.freedBytes)",
                "cleanedSystem": "\(outcome.cleanedSystemIDs.count)",
                "cleanedArtifacts": "\(outcome.cleanedArtifactIDs.count)",
                "failed": "\(outcome.failedCount)"
            ]
        )
    }

    // ── 访达定位辅助 ──

    func revealInFinder(_ url: URL) {
        let standardized = url.standardizedFileURL
        if DiskAllocationMeasurer.existsWithoutFollowingSymlink(standardized) {
            NSWorkspace.shared.activateFileViewerSelecting([standardized])
        } else {
            let parent = standardized.deletingLastPathComponent()
            if DiskAllocationMeasurer.isRealDirectory(parent) {
                NSWorkspace.shared.open(parent)
            }
        }
    }
}

// ── 自适应流式换行胶囊容器布局 ──

/// 原生高性能多行自适应流式布局，用于紧凑排列项目内的缓存子目录胶囊与筛选标签。
private struct CleanerFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 7
    var verticalSpacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            usedWidth = max(usedWidth, currentX + size.width)
            rowHeight = max(rowHeight, size.height)
            currentX += size.width + horizontalSpacing
        }

        let totalHeight = subviews.isEmpty ? 0 : (currentY + rowHeight)
        return CGSize(width: proposal.width ?? usedWidth, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            rowHeight = max(rowHeight, size.height)
            currentX += size.width + horizontalSpacing
        }
    }
}

// ── 统一手作松青三态复选框组件 ──

private struct CleanerCheckbox: View {
    let state: CleanerCheckboxState
    let accessibilityTitle: String
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        let active = (state != .unchecked)
        let shape = HandworkStyle.shape(5)
        Button(action: action) {
            ZStack {
                shape
                    .fill(active ? HandworkStyle.accent : (hovered ? HandworkStyle.softAccent : HandworkStyle.surfaceElevated))
                shape
                    .strokeBorder(
                        active ? HandworkStyle.accentHover : (hovered ? HandworkStyle.accent : HandworkStyle.strokeStrong),
                        lineWidth: active ? 1 : max(1, HandworkStyle.hairline(scale) * 1.4)
                    )
                if state == .checked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(HandworkStyle.onAccent)
                } else if state == .partial {
                    Capsule()
                        .fill(HandworkStyle.onAccent)
                        .frame(width: 8, height: 2.2)
                }
            }
            .frame(width: 17, height: 17)
            .contentShape(Rectangle().inset(by: -3))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(state == .checked ? "已勾选" : (state == .partial ? "部分勾选" : "未勾选"))
    }
}

// ── 工作台「空间清理」主视图 ──

/// 工作台「空间清理」主界面，整合系统工具缓存与多语言工程构建产物深度分析与安全清理。
@MainActor
struct WorkspaceCleanerView: View {
    @ObservedObject var model: CleanerController
    @State private var expandedCategories: Set<SystemJunkCategory> = [.xcodeGlobal, .packageCaches]
    @State private var expandedProjectIDs: Set<String> = []

    init(model: CleanerController) {
        self.model = model
    }

    init() {
        self.model = .shared
    }

    var body: some View {
        GeometryReader { proxy in
            let wideLayout = proxy.size.width >= 680
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    overviewDashboardCard(wideLayout: wideLayout)

                    if !model.errorMessage.isEmpty {
                        HandworkStatusBanner(tone: .danger, message: model.errorMessage, actionTitle: "关闭") {
                            model.errorMessage = ""
                        }
                    } else if !model.statusMessage.isEmpty {
                        HandworkStatusBanner(tone: .accent, icon: "sparkles", message: model.statusMessage, actionTitle: "关闭") {
                            model.statusMessage = ""
                        }
                    }

                    if model.showingScanRootsPanel {
                        scanRootsManagementCard
                    }

                    navigationAndSearchBar(wideLayout: wideLayout)

                    if model.isScanning && !model.hasCompletedScan {
                        scanningPlaceholderCard
                    } else if !model.hasCompletedScan {
                        initialWelcomeCard
                    } else {
                        resultsContentSection
                    }
                }
                .padding(.horizontal, 2)
                .padding(.bottom, 14)
            }
        }
        .sheet(item: $model.pendingConfirmation) { summary in
            CleanerConfirmationSheet(
                summary: summary,
                onCancel: { model.pendingConfirmation = nil },
                onConfirm: { model.executeConfirmedClean() }
            )
        }
    }

    // ── 顶部空间概览仪表卡 ──

    private func overviewDashboardCard(wideLayout: Bool) -> some View {
        HandworkCard(padding: 16, elevated: true) {
            VStack(alignment: .leading, spacing: 13) {
                if wideLayout {
                    HStack(alignment: .top, spacing: 16) {
                        capacityReadoutHeader
                        Spacer(minLength: 8)
                        primaryActionControls
                    }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        capacityReadoutHeader
                        primaryActionControls
                    }
                }

                dualSegmentCapacityBar

                HandworkDivider()

                quickSelectionToolbar
            }
        }
    }

    private var capacityReadoutHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(model.hasCompletedScan ? "当前已选可释放空间" : "系统缓存与工程构建产物清理")
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)

                if let scanDate = model.lastScanDate, !model.isScanning {
                    HandworkBadge(
                        text: "扫描于 " + scanDate.formatted(.dateTime.hour().minute()),
                        icon: "clock",
                        tone: .neutral
                    )
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text(verbatim: CleanerFormatting.formatBytes(model.totalSelectedBytes))
                    .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(model.totalSelectedBytes > 0 ? HandworkStyle.textPrimary : HandworkStyle.textSecondary)

                if model.hasCompletedScan {
                    Text(verbatim: "/ 共发现 \(CleanerFormatting.formatBytes(model.totalDiscoveredBytes))")
                        .font(HandworkStyle.bodyFont.monospacedDigit())
                        .foregroundStyle(HandworkStyle.textSecondary)
                }
            }

            HStack(spacing: 14) {
                legendDot(
                    color: HandworkStyle.warning,
                    label: "系统与工具垃圾",
                    bytes: model.hasCompletedScan ? model.selectedSystemBytes : 0,
                    totalBytes: model.totalDiscoveredSystemBytes
                )
                legendDot(
                    color: HandworkStyle.accent,
                    label: "项目构建缓存",
                    bytes: model.hasCompletedScan ? model.selectedProjectBytes : 0,
                    totalBytes: model.totalDiscoveredProjectBytes
                )
            }
        }
    }

    private func legendDot(color: Color, label: String, bytes: Int64, totalBytes: Int64) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(verbatim: label)
                .font(HandworkStyle.caption)
                .foregroundStyle(HandworkStyle.textSecondary)
            if model.hasCompletedScan {
                Text(verbatim: CleanerFormatting.formatBytes(bytes))
                    .font(HandworkStyle.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(HandworkStyle.textPrimary)
                if totalBytes > bytes {
                    Text(verbatim: "(\(CleanerFormatting.formatBytes(totalBytes)))")
                        .font(HandworkStyle.micro)
                        .foregroundStyle(HandworkStyle.textTertiary)
                }
            }
        }
    }

    private var primaryActionControls: some View {
        VStack(alignment: .trailing, spacing: 9) {
            // 清理执行方式选择器（默认移至废纸篓，安全可逆）
            HStack(spacing: 6) {
                Text("清理方式")
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)

                Menu {
                    ForEach(CleanExecutionMode.allCases) { mode in
                        Button {
                            model.executionMode = mode
                        } label: {
                            Label(mode.title, systemImage: mode.symbol)
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: model.executionMode.symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(model.executionMode == .permanentDelete ? HandworkStyle.dangerInk : HandworkStyle.inkAccent)
                        Text(verbatim: model.executionMode.shortTitle)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(model.executionMode == .permanentDelete ? HandworkStyle.dangerInk : HandworkStyle.textPrimary)
                        if model.executionMode == .moveToTrash {
                            Text("推荐")
                                .font(HandworkStyle.micro)
                                .foregroundStyle(HandworkStyle.inkAccent)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(HandworkStyle.softAccent, in: Capsule())
                        }
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(HandworkStyle.textSecondary)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(
                        model.executionMode == .permanentDelete ? HandworkStyle.dangerSoft : HandworkStyle.surface,
                        in: HandworkStyle.shape(HandworkStyle.Radius.button)
                    )
                    .overlay {
                        HandworkStyle.shape(HandworkStyle.Radius.button)
                            .strokeBorder(
                                model.executionMode == .permanentDelete ? HandworkStyle.danger.opacity(0.35) : HandworkStyle.strokeStrong,
                                lineWidth: 1
                            )
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(model.executionMode.detail)
            }

            HStack(spacing: 8) {
                if model.isScanning {
                    Button {
                        model.cancelScan()
                    } label: {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("取消扫描")
                        }
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                } else if model.hasCompletedScan {
                    Button {
                        model.startScan()
                    } label: {
                        Label("重新扫描", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .disabled(model.isCleaning)
                } else {
                    Button {
                        model.startScan()
                    } label: {
                        Label("开始深度扫描", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle())
                    .disabled(model.isCleaning)
                }

                if model.hasCompletedScan || model.totalSelectedBytes > 0 {
                    cleanTriggerButton
                }
            }
        }
    }

    @ViewBuilder
    private var cleanTriggerButton: some View {
        let sizeText = CleanerFormatting.formatBytes(model.totalSelectedBytes)
        let labelText = model.isCleaning
            ? "正在清理…"
            : (model.totalSelectedBytes > 0 ? "立即清理已选（\(sizeText)）" : "请选择要清理的项")
        let disabled = model.isScanning || model.isCleaning || model.totalSelectedBytes <= 0

        if model.executionMode == .permanentDelete && !disabled {
            Button {
                model.prepareCleanConfirmation()
            } label: {
                Label(labelText, systemImage: "xmark.bin.fill")
            }
            .buttonStyle(HandworkDestructiveButtonStyle())
        } else {
            Button {
                model.prepareCleanConfirmation()
            } label: {
                Label(labelText, systemImage: "sparkles")
            }
            .buttonStyle(HandworkPrimaryButtonStyle())
            .disabled(disabled)
        }
    }

    /// 双色分段容量占比条（系统与工具垃圾 vs 开发者项目构建缓存）。
    private var dualSegmentCapacityBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let denominator = max(Int64(1), max(model.totalDiscoveredBytes, model.totalSelectedBytes))
                let sysRatio = model.hasCompletedScan ? CGFloat(model.selectedSystemBytes) / CGFloat(denominator) : 0
                let projRatio = model.hasCompletedScan ? CGFloat(model.selectedProjectBytes) / CGFloat(denominator) : 0
                let sysWidth = min(width, max(0, width * sysRatio))
                let projWidth = min(max(0, width - sysWidth), max(0, width * projRatio))

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(HandworkStyle.canvas)
                        .overlay {
                            Capsule().strokeBorder(HandworkStyle.stroke, lineWidth: 1)
                        }

                    if model.hasCompletedScan && (sysWidth > 0 || projWidth > 0) {
                        HStack(spacing: sysWidth > 0 && projWidth > 0 ? 1.5 : 0) {
                            if sysWidth > 0 {
                                Rectangle()
                                    .fill(HandworkStyle.warning)
                                    .frame(width: max(4, sysWidth))
                            }
                            if projWidth > 0 {
                                Rectangle()
                                    .fill(HandworkStyle.accent)
                                    .frame(width: max(4, projWidth))
                            }
                        }
                        .clipShape(Capsule())
                        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: model.selectedSystemBytes)
                        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: model.selectedProjectBytes)
                    }
                }
            }
            .frame(height: 10)

            if model.isScanning && !model.scanProgressText.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(verbatim: model.scanProgressText)
                        .font(HandworkStyle.caption.monospacedDigit())
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }

    private var quickSelectionToolbar: some View {
        HStack(spacing: 8) {
            CleanerFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                Button {
                    model.applyRecommendedSafeSelection()
                } label: {
                    Label("推荐安全项", systemImage: "checkmark.shield")
                }
                .buttonStyle(HandworkSecondaryButtonStyle())
                .controlSize(.small)
                .disabled(!model.hasCompletedScan || model.isScanning)
                .help("勾选推荐的系统缓存与项目编译构建产物，默认排除打包归档、废纸篓与近期活跃项目的依赖目录")

                Button {
                    model.selectInactiveProjectsOnly(olderThanDays: 7)
                } label: {
                    Label("仅勾选 7 天前非活跃项目", systemImage: "calendar.badge.clock")
                }
                .buttonStyle(HandworkSecondaryButtonStyle())
                .controlSize(.small)
                .disabled(!model.hasCompletedScan || model.isScanning || model.projectEntries.isEmpty)
                .help("仅勾选最后活跃时间在 7 天以前的开发工程构建缓存")

                if model.hasCompletedScan && model.hasAnyVisibleDependencyDirectory {
                    Button {
                        model.toggleAllDependencyDirectories()
                    } label: {
                        Label(
                            model.areVisibleDependencyDirectoriesAllSelected ? "排除依赖目录 (node_modules/Pods)" : "包含依赖目录 (node_modules/Pods)",
                            systemImage: "shippingbox"
                        )
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.small)
                    .disabled(model.isScanning)
                }

                if model.hasCompletedScan && model.selectedTotalCount > 0 {
                    Button {
                        model.clearAllSelections()
                    } label: {
                        Text("清空勾选")
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.small)
                    .disabled(model.isScanning)
                }
            }

            Spacer(minLength: 4)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    model.showingScanRootsPanel.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "folder.badge.gearshape")
                    Text("管理代码扫描目录")
                    Text(verbatim: "\(model.scanRoots.count)")
                        .font(HandworkStyle.micro)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(HandworkStyle.softAccent, in: Capsule())
                        .foregroundStyle(HandworkStyle.inkAccent)
                }
            }
            .buttonStyle(HandworkSecondaryButtonStyle())
            .controlSize(.small)
        }
    }

    // ── 代码工作区扫描目录管理面板 ──

    private var scanRootsManagementCard: some View {
        HandworkCard(padding: 14) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("代码工作区扫描目录")
                            .font(HandworkStyle.cardTitle)
                            .foregroundStyle(HandworkStyle.textPrimary)
                        Text("仅在以下目录内基于工程锚点文件与编译指纹识别构建缓存，绝不触碰任何源代码文件与个人文档。")
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textSecondary)
                    }
                    Spacer(minLength: 8)
                    Button {
                        model.restoreDefaultScanRoots()
                    } label: {
                        Text("恢复默认探测")
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.small)

                    Button {
                        model.chooseAndAddScanRoots()
                    } label: {
                        Label("添加扫描目录…", systemImage: "plus")
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle())
                    .controlSize(.small)
                }

                HandworkDivider()

                if model.scanRoots.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.badge.questionmark")
                            .foregroundStyle(HandworkStyle.warningInk)
                        Text("当前未配置任何代码扫描目录，点击右上角「添加扫描目录…」选择您的工程文件夹。")
                            .font(HandworkStyle.bodyFont)
                            .foregroundStyle(HandworkStyle.textSecondary)
                    }
                    .padding(.vertical, 6)
                } else {
                    VStack(spacing: 6) {
                        ForEach(model.scanRoots, id: \.path) { root in
                            let stats = model.statsForScanRoot(root)
                            HStack(spacing: 10) {
                                Image(systemName: "folder.fill")
                                    .foregroundStyle(HandworkStyle.inkAccent)
                                    .frame(width: 20)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: root.lastPathComponent)
                                        .font(HandworkStyle.rowTitle)
                                        .foregroundStyle(HandworkStyle.textPrimary)
                                    Text(verbatim: CleanerFormatting.abbreviatePath(root, homeDirectory: model.homeDirectory))
                                        .font(HandworkStyle.caption.monospacedDigit())
                                        .foregroundStyle(HandworkStyle.textSecondary)
                                }

                                Spacer(minLength: 8)

                                if model.hasCompletedScan {
                                    HandworkBadge(
                                        text: stats.projectCount > 0
                                            ? "\(stats.projectCount) 个项目 · \(CleanerFormatting.formatBytes(stats.totalBytes))"
                                            : "暂无构建缓存",
                                        tone: stats.projectCount > 0 ? .accent : .neutral
                                    )
                                }

                                Button {
                                    model.revealInFinder(root)
                                } label: {
                                    Image(systemName: "arrow.up.forward.app")
                                }
                                .buttonStyle(HandworkGhostIconButtonStyle())
                                .controlSize(.small)
                                .help("在访达中打开该工作区目录")

                                Button {
                                    model.removeScanRoot(root)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(HandworkGhostIconButtonStyle())
                                .controlSize(.small)
                                .help("从扫描列表中移除此目录（不会删除磁盘上的任何文件）")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(HandworkStyle.canvas, in: HandworkStyle.shape(HandworkStyle.Radius.button))
                        }
                    }
                }
            }
        }
    }

    // ── 顶部分段切换栏与搜索框 ──

    private func navigationAndSearchBar(wideLayout: Bool) -> some View {
        let pickerOptions: [HandworkSegmentedPicker<CleanerViewTab>.Option] = [
            .init(
                value: .overview,
                title: CleanerViewTab.overview.title,
                icon: CleanerViewTab.overview.icon,
                count: model.hasCompletedScan ? (model.systemJunkItems.count + model.projectEntries.count) : nil
            ),
            .init(
                value: .systemJunk,
                title: CleanerViewTab.systemJunk.title,
                icon: CleanerViewTab.systemJunk.icon,
                count: model.hasCompletedScan ? model.systemJunkItems.count : nil
            ),
            .init(
                value: .projectCaches,
                title: CleanerViewTab.projectCaches.title,
                icon: CleanerViewTab.projectCaches.icon,
                count: model.hasCompletedScan ? model.projectEntries.count : nil
            )
        ]

        return Group {
            if wideLayout {
                HStack(spacing: 10) {
                    HandworkSegmentedPicker(options: pickerOptions, selection: $model.activeTab, title: "清理视图分类")
                        .frame(maxWidth: 460)
                    Spacer(minLength: 4)
                    WorkspaceSearch(placeholder: "搜索项目、路径、语言框架或缓存目录…", query: $model.searchQuery, findShortcut: true)
                        .frame(minWidth: 220, maxWidth: 320)
                }
            } else {
                VStack(spacing: 8) {
                    HandworkSegmentedPicker(options: pickerOptions, selection: $model.activeTab, title: "清理视图分类")
                    WorkspaceSearch(placeholder: "搜索项目、路径、语言框架或缓存目录…", query: $model.searchQuery, findShortcut: true)
                }
            }
        }
    }

    // ── 未扫描欢迎态与扫描中占位视图 ──

    private var initialWelcomeCard: some View {
        HandworkCard(padding: 28) {
            HandworkEmptyState(
                symbol: "sparkles.rectangle.stack",
                title: "智能识别系统缓存与多语言工程构建产物",
                detail: "自动保护云同步、钥匙串与个人文档；通过项目清单锚点与目录内部指纹精准定位 Flutter、Xcode、Gradle、Node.js、CMake、Rust、Python、Maven、Unity 构建缓存。",
                actionTitle: "立即开始扫描"
            ) {
                model.startScan()
            }
        }
    }

    private var scanningPlaceholderCard: some View {
        HandworkCard(padding: 32) {
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.regular)
                Text("正在并发扫描系统缓存与开发者工程构建产物…")
                    .font(HandworkStyle.sectionTitle)
                    .foregroundStyle(HandworkStyle.textPrimary)
                if !model.scanProgressText.isEmpty {
                    Text(verbatim: model.scanProgressText)
                        .font(HandworkStyle.caption.monospacedDigit())
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }

    // ── 扫描结果主体区域 ──

    @ViewBuilder
    private var resultsContentSection: some View {
        if model.systemJunkItems.isEmpty && model.projectEntries.isEmpty {
            HandworkCard(padding: 26) {
                HandworkEmptyState(
                    symbol: "checkmark.seal.fill",
                    title: "磁盘非常清爽",
                    detail: "当前白名单路径与所配置的代码工作区目录下没有发现可清理的缓存垃圾。",
                    actionTitle: "管理扫描目录"
                ) {
                    model.showingScanRootsPanel = true
                }
            }
        } else {
            switch model.activeTab {
            case .overview:
                VStack(alignment: .leading, spacing: 18) {
                    projectBuildCachesSection
                    systemJunkSection
                }
            case .systemJunk:
                systemJunkSection
            case .projectCaches:
                projectBuildCachesSection
            }
        }
    }

    // ── 项目构建缓存专区（含生态筛选栏与安心卡片） ──

    private var projectBuildCachesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HandworkSectionHeader(
                title: "开发者项目构建缓存",
                count: model.filteredProjectEntries.count,
                subtitle: "基于工程清单锚点与编译指纹双重核验，清理后源代码毫发无损，下次构建时自动重新生成"
            ) {
                if !model.filteredProjectEntries.isEmpty {
                    Text(verbatim: "共 \(CleanerFormatting.formatBytes(model.filteredProjectEntries.reduce(0) { $0 + $1.totalBytes }))")
                        .font(HandworkStyle.bodyFont.monospacedDigit().weight(.semibold))
                        .foregroundStyle(HandworkStyle.inkAccent)
                }
            }

            ecosystemFilterStrip

            if model.filteredProjectEntries.isEmpty {
                HandworkCard(padding: 22) {
                    HandworkEmptyState(
                        symbol: "hammer",
                        title: model.projectEntries.isEmpty ? "暂未发现工程构建缓存" : "没有匹配筛选条件的项目",
                        detail: model.projectEntries.isEmpty
                            ? "可在上方「管理代码扫描目录」中添加您的常用代码工作区文件夹。"
                            : "尝试切换语言框架筛选条件或清空搜索关键词。"
                    )
                }
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(model.filteredProjectEntries) { entry in
                        projectEntryCard(entry)
                    }
                }
            }
        }
    }

    /// 按编程语言/框架一键筛选胶囊条。
    private var ecosystemFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ecosystemFilterChip(
                    title: "全部",
                    symbol: "square.grid.2x2",
                    count: model.projectEntries.count,
                    selected: model.ecosystemFilter == nil
                ) {
                    model.ecosystemFilter = nil
                }

                ForEach(ProjectEcosystem.allCases) { eco in
                    let count = model.projectCount(for: eco)
                    ecosystemFilterChip(
                        title: eco.badgeTitle,
                        symbol: eco.symbol,
                        count: count,
                        selected: model.ecosystemFilter == eco,
                        customInk: eco.themeInk,
                        customFill: eco.themeFill
                    ) {
                        model.ecosystemFilter = (model.ecosystemFilter == eco) ? nil : eco
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func ecosystemFilterChip(
        title: String,
        symbol: String,
        count: Int,
        selected: Bool,
        customInk: Color? = nil,
        customFill: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        let shape = Capsule()
        let ink = selected ? (customInk ?? HandworkStyle.inkAccent) : HandworkStyle.textSecondary
        let fill = selected ? (customFill ?? HandworkStyle.softAccent) : HandworkStyle.surface
        return Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(verbatim: title)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                if count > 0 {
                    Text(verbatim: "\(count)")
                        .font(HandworkStyle.micro)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 0.5)
                        .background(HandworkStyle.canvas.opacity(0.8), in: Capsule())
                }
            }
            .foregroundStyle(ink)
            .padding(.horizontal, 10)
            .frame(height: 27)
            .background(fill, in: shape)
            .overlay {
                shape.strokeBorder(
                    selected ? ink.opacity(0.45) : HandworkStyle.stroke,
                    lineWidth: 1
                )
            }
            .opacity(count == 0 && !selected ? 0.62 : 1)
        }
        .buttonStyle(.plain)
    }

    /// 单个开发项目的构建缓存卡片。
    private func projectEntryCard(_ entry: ProjectBuildCleanEntry) -> some View {
        let checkState = model.projectCheckboxState(entry)
        let selectedBytes = entry.selectedBytes(selectedArtifactIDs: model.selectedArtifactIDs)
        let totalBytes = entry.totalBytes
        let isExpanded = expandedProjectIDs.contains(entry.id)

        return HandworkCard(padding: 13) {
            VStack(alignment: .leading, spacing: 10) {
                // 第一行：勾选框 + 项目名 + 语言生态彩色徽章 + 安心恢复标签 + 右侧大号等宽总大小
                HStack(alignment: .center, spacing: 9) {
                    CleanerCheckbox(
                        state: checkState,
                        accessibilityTitle: "勾选项目 \(entry.projectName)"
                    ) {
                        model.toggleProjectEntry(entry)
                    }

                    Text(verbatim: entry.projectName)
                        .font(HandworkStyle.cardTitle)
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)

                    // 语言生态彩色徽章
                    HStack(spacing: 4) {
                        Image(systemName: entry.ecosystem.symbol)
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(verbatim: entry.effectiveBadgeTitle)
                            .lineLimit(1)
                    }
                    .font(HandworkStyle.micro)
                    .foregroundStyle(entry.ecosystem.themeInk)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(entry.ecosystem.themeFill, in: Capsule())

                    // 醒目安心标签
                    HandworkBadge(
                        text: "构建缓存 · 重编可恢复",
                        icon: "arrow.triangle.2.circlepath",
                        tone: .accent
                    )
                    .help(entry.ecosystem.recoveryHint)

                    if entry.isCurrentRunningRepo {
                        HandworkBadge(
                            text: "当前运行工程",
                            icon: "play.circle.fill",
                            tone: .warning
                        )
                        .help("检测到该工程可能是当前正在运行的工作目录，推荐安全项默认不自动勾选")
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 1) {
                        Text(verbatim: CleanerFormatting.formatBytes(selectedBytes > 0 ? selectedBytes : totalBytes))
                            .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(selectedBytes > 0 ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)

                        if selectedBytes > 0 && selectedBytes < totalBytes {
                            Text(verbatim: "已选 / 共 \(CleanerFormatting.formatBytes(totalBytes))")
                                .font(HandworkStyle.micro)
                                .foregroundStyle(HandworkStyle.textTertiary)
                        }
                    }
                }

                // 第二行：路径简写 + 最后活跃时间 + 展开详情与访达定位按钮
                HStack(spacing: 7) {
                    Text(verbatim: CleanerFormatting.abbreviatePath(entry.projectRoot, homeDirectory: model.homeDirectory))
                        .font(HandworkStyle.caption.monospacedDigit())
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text("·")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textTertiary)

                    Text(verbatim: CleanerFormatting.relativeActivityText(for: entry.lastActiveAt))
                        .font(HandworkStyle.caption)
                        .foregroundStyle(
                            entry.isInactive(olderThanDays: 30)
                                ? HandworkStyle.inkAccent
                                : HandworkStyle.textSecondary
                        )

                    Spacer(minLength: 6)

                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            if isExpanded {
                                expandedProjectIDs.remove(entry.id)
                            } else {
                                expandedProjectIDs.insert(entry.id)
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(isExpanded ? "收起明细" : "目录明细")
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .font(HandworkStyle.caption)
                    }
                    .buttonStyle(HandworkGhostIconButtonStyle())
                    .controlSize(.small)

                    Button {
                        model.revealInFinder(entry.projectRoot)
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(HandworkGhostIconButtonStyle())
                    .controlSize(.small)
                    .accessibilityLabel("在访达中定位项目 \(entry.projectName)")
                    .help("在访达中定位项目目录")
                }
                .padding(.leading, 26)

                // 第三行：胶囊式独立子目录勾选开关与大小
                CleanerFlowLayout(horizontalSpacing: 7, verticalSpacing: 7) {
                    ForEach(entry.artifacts) { artifact in
                        artifactCapsuleToggle(artifact)
                    }
                }
                .padding(.leading, 26)

                // 可展开详细子目录说明列表
                if isExpanded {
                    VStack(alignment: .leading, spacing: 6) {
                        HandworkDivider()
                        Text(verbatim: entry.ecosystem.recoveryHint)
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textSecondary)

                        ForEach(entry.artifacts) { artifact in
                            let isSelected = model.selectedArtifactIDs.contains(artifact.id)
                            HStack(spacing: 8) {
                                CleanerCheckbox(
                                    state: isSelected ? .checked : .unchecked,
                                    accessibilityTitle: "勾选缓存目录 \(artifact.relativePath)"
                                ) {
                                    model.toggleArtifact(artifact)
                                }

                                Text(verbatim: artifact.relativePath)
                                    .font(HandworkStyle.bodyFont.monospacedDigit().weight(.medium))
                                    .foregroundStyle(HandworkStyle.textPrimary)

                                HandworkBadge(
                                    text: artifact.kindLabel,
                                    tone: artifact.isDependencyDirectory ? .info : .neutral
                                )

                                Spacer(minLength: 6)

                                Text(verbatim: CleanerFormatting.formatBytes(artifact.allocatedBytes))
                                    .font(HandworkStyle.bodyFont.monospacedDigit())
                                    .foregroundStyle(HandworkStyle.textSecondary)

                                Button {
                                    model.revealInFinder(artifact.url)
                                } label: {
                                    Image(systemName: "arrow.up.forward.app")
                                }
                                .buttonStyle(HandworkGhostIconButtonStyle())
                                .controlSize(.mini)
                                .help("在访达中查看此缓存子目录")
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .padding(.leading, 26)
                    .padding(.top, 2)
                }
            }
        }
    }

    /// 单个构建缓存子目录的可单独勾选胶囊开关（如 `.build 1.42 GB`、`node_modules 680 MB`）。
    private func artifactCapsuleToggle(_ artifact: ProjectArtifactDir) -> some View {
        let selected = model.selectedArtifactIDs.contains(artifact.id)
        let shape = HandworkStyle.shape(7)
        return Button {
            model.toggleArtifact(artifact)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(selected ? HandworkStyle.accent : HandworkStyle.textTertiary)

                Text(verbatim: artifact.relativePath)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(selected ? HandworkStyle.textPrimary : HandworkStyle.textSecondary)

                if artifact.isDependencyDirectory {
                    Text("依赖")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(HandworkStyle.info)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 0.5)
                        .background(HandworkStyle.infoSoft, in: Capsule())
                }

                Text(verbatim: CleanerFormatting.formatBytes(artifact.allocatedBytes))
                    .font(HandworkStyle.micro)
                    .foregroundStyle(selected ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .background(
                selected ? HandworkStyle.softAccent.opacity(0.85) : HandworkStyle.canvas,
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    selected ? HandworkStyle.accent.opacity(0.45) : HandworkStyle.stroke,
                    lineWidth: 1
                )
            }
        }
        .buttonStyle(.plain)
        .help("\(artifact.relativePath) — \(artifact.kindLabel)")
    }

    // ── 系统与工具垃圾专区 ──

    private var systemJunkSection: some View {
        let items = model.filteredSystemItems
        return VStack(alignment: .leading, spacing: 10) {
            HandworkSectionHeader(
                title: "系统与开发工具全局缓存",
                count: items.count,
                subtitle: "严格遵循安全白名单路径，已永久隔离个人文档、钥匙串、云盘同步与浏览器登录态"
            ) {
                if !items.isEmpty {
                    Text(verbatim: "共 \(CleanerFormatting.formatBytes(items.reduce(0) { $0 + $1.allocatedBytes }))")
                        .font(HandworkStyle.bodyFont.monospacedDigit().weight(.semibold))
                        .foregroundStyle(HandworkStyle.warningInk)
                }
            }

            if items.isEmpty {
                HandworkCard(padding: 20) {
                    HandworkEmptyState(
                        symbol: "internaldrive",
                        title: "没有匹配的系统或工具缓存项",
                        detail: model.searchQuery.isEmpty ? "当前系统白名单缓存目录均已十分干净。" : "尝试清空搜索框查看全部系统缓存分类。"
                    )
                }
            } else {
                VStack(spacing: 10) {
                    ForEach(SystemJunkCategory.allCases) { category in
                        let catItems = items.filter { $0.category == category }
                        if !catItems.isEmpty {
                            systemCategoryGroupCard(category: category, items: catItems)
                        }
                    }
                }
            }
        }
    }

    private func systemCategoryGroupCard(category: SystemJunkCategory, items: [SystemJunkItem]) -> some View {
        let expanded = expandedCategories.contains(category) || !model.searchQuery.isEmpty
        let checkState = model.categoryCheckboxState(category, in: items)
        let catTotalBytes = items.reduce(Int64(0)) { $0 + $1.allocatedBytes }
        let catSelectedBytes = items.reduce(Int64(0)) {
            $0 + (model.selectedSystemItemIDs.contains($1.id) ? $1.allocatedBytes : 0)
        }

        return HandworkCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    CleanerCheckbox(
                        state: checkState,
                        accessibilityTitle: "勾选分类 \(category.title)"
                    ) {
                        model.toggleSystemCategory(category, in: items)
                    }

                    Image(systemName: category.symbol)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(category.tone.ink)
                        .frame(width: 28, height: 28)
                        .background(category.tone.fill, in: HandworkStyle.shape(HandworkStyle.Radius.button))

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(verbatim: category.title)
                                .font(HandworkStyle.cardTitle)
                                .foregroundStyle(HandworkStyle.textPrimary)
                            HandworkBadge(text: "\(items.count) 项", tone: .neutral)
                        }
                        Text(verbatim: category.subtitle)
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 1) {
                        Text(verbatim: CleanerFormatting.formatBytes(catSelectedBytes > 0 ? catSelectedBytes : catTotalBytes))
                            .font(.system(size: 14.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(catSelectedBytes > 0 ? HandworkStyle.textPrimary : HandworkStyle.textSecondary)
                        if catSelectedBytes > 0 && catSelectedBytes < catTotalBytes {
                            Text(verbatim: "共 \(CleanerFormatting.formatBytes(catTotalBytes))")
                                .font(HandworkStyle.micro)
                                .foregroundStyle(HandworkStyle.textTertiary)
                        }
                    }

                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            if expandedCategories.contains(category) {
                                expandedCategories.remove(category)
                            } else {
                                expandedCategories.insert(category)
                            }
                        }
                    } label: {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(HandworkGhostIconButtonStyle())
                    .controlSize(.small)
                    .accessibilityLabel(expanded ? "收起 \(category.title)" : "展开 \(category.title)")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if expandedCategories.contains(category) {
                            expandedCategories.remove(category)
                        } else {
                            expandedCategories.insert(category)
                        }
                    }
                }

                if expanded {
                    HandworkDivider()
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            if index > 0 {
                                HandworkDivider().padding(.leading, 40)
                            }
                            systemJunkRow(item)
                        }
                    }
                }
            }
        }
    }

    private func systemJunkRow(_ item: SystemJunkItem) -> some View {
        let selected = model.selectedSystemItemIDs.contains(item.id)
        return HStack(spacing: 10) {
            CleanerCheckbox(
                state: selected ? .checked : .unchecked,
                accessibilityTitle: "勾选 \(item.title)"
            ) {
                model.toggleSystemItem(item)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: item.title)
                        .font(HandworkStyle.rowTitle)
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)

                    if let caution = item.cautionNote {
                        HandworkBadge(
                            text: caution,
                            icon: "exclamationmark.triangle.fill",
                            tone: item.category == .trash ? .danger : .warning
                        )
                    }
                }

                HStack(spacing: 6) {
                    Text(verbatim: item.subtitle)
                        .font(HandworkStyle.caption.monospacedDigit())
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let modified = item.lastModified {
                        Text("·")
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textTertiary)
                        Text(verbatim: CleanerFormatting.relativeActivityText(for: modified))
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textTertiary)
                    }
                }
            }

            Spacer(minLength: 8)

            Text(verbatim: CleanerFormatting.formatBytes(item.allocatedBytes))
                .font(HandworkStyle.bodyFont.monospacedDigit().weight(.medium))
                .foregroundStyle(selected ? HandworkStyle.textPrimary : HandworkStyle.textSecondary)

            Button {
                model.revealInFinder(item.url)
            } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(HandworkGhostIconButtonStyle())
            .controlSize(.small)
            .help("在访达中查看此目录")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8.5)
    }
}

// ── 清理执行前二次确认摘要面板 ──

extension CleanConfirmationSummary: Identifiable {
    var id: String {
        "\(executionMode.rawValue)-\(systemItemCount)-\(artifactDirCount)-\(totalBytes)"
    }
}

private struct CleanerConfirmationSheet: View {
    let summary: CleanConfirmationSummary
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 11) {
                Image(systemName: summary.executionMode == .permanentDelete ? "exclamationmark.triangle.fill" : "sparkles")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(summary.executionMode == .permanentDelete ? HandworkStyle.dangerInk : HandworkStyle.inkAccent)
                    .frame(width: 40, height: 40)
                    .background(
                        summary.executionMode == .permanentDelete ? HandworkStyle.dangerSoft : HandworkStyle.softAccent,
                        in: HandworkStyle.shape(10)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(summary.executionMode == .permanentDelete ? "确认永久删除所选缓存？" : "确认将所选缓存移至废纸篓？")
                        .font(HandworkStyle.sectionTitle)
                        .foregroundStyle(HandworkStyle.textPrimary)
                    Text(verbatim: "预计可释放 \(CleanerFormatting.formatBytes(summary.totalBytes)) 磁盘空间")
                        .font(HandworkStyle.bodyFont.monospacedDigit().weight(.medium))
                        .foregroundStyle(HandworkStyle.inkAccent)
                }
                Spacer(minLength: 0)
            }

            HandworkCard(padding: 13) {
                VStack(alignment: .leading, spacing: 9) {
                    summaryLine(
                        icon: "internaldrive",
                        title: "系统与开发工具缓存",
                        value: summary.systemItemCount > 0
                            ? "\(summary.systemItemCount) 项 · \(CleanerFormatting.formatBytes(summary.systemBytes))"
                            : "未勾选"
                    )
                    HandworkDivider()
                    summaryLine(
                        icon: "hammer.fill",
                        title: "开发者项目构建缓存",
                        value: summary.artifactDirCount > 0
                            ? "\(summary.projectCount) 个项目（\(summary.artifactDirCount) 个缓存目录）· \(CleanerFormatting.formatBytes(summary.projectBytes))"
                            : "未勾选"
                    )
                    HandworkDivider()
                    summaryLine(
                        icon: summary.executionMode.symbol,
                        title: "执行方式",
                        value: summary.executionMode.title,
                        highlightDanger: summary.executionMode == .permanentDelete
                    )
                }
            }

            // 明确告知用户源代码绝对安全的安心提示
            HandworkStatusBanner(
                tone: .accent,
                icon: "checkmark.shield.fill",
                message: "构建缓存清理后不会丢失源代码或 Git 提交记录，下次编译或安装依赖时会自动重新生成。"
            )

            if summary.includesXcodeArchives {
                HandworkStatusBanner(
                    tone: .warning,
                    message: "您已勾选 Xcode 历史打包归档 (Archives)，清理后旧版线上崩溃日志可能无法在本地直接符号化。"
                )
            }

            if summary.includesTrash {
                HandworkStatusBanner(
                    tone: .danger,
                    message: "您已勾选「系统废纸篓」，废纸篓内的待清空文件将被直接永久移除且不可还原。"
                )
            }

            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button("取消", action: onCancel)
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)

                if summary.executionMode == .permanentDelete || summary.includesTrash {
                    Button {
                        onConfirm()
                    } label: {
                        Text(summary.executionMode == .permanentDelete
                             ? "确认永久删除（\(CleanerFormatting.formatBytes(summary.totalBytes))）"
                             : "确认清理并清空废纸篓（\(CleanerFormatting.formatBytes(summary.totalBytes))）")
                    }
                    .buttonStyle(HandworkDestructiveButtonStyle())
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button {
                        onConfirm()
                    } label: {
                        Text("确认移至废纸篓（\(CleanerFormatting.formatBytes(summary.totalBytes))）")
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 490)
        .background(HandworkStyle.surface)
    }

    private func summaryLine(icon: String, title: String, value: String, highlightDanger: Bool = false) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(highlightDanger ? HandworkStyle.dangerInk : HandworkStyle.inkAccent)
                .frame(width: 18)
            Text(verbatim: title)
                .font(HandworkStyle.bodyFont)
                .foregroundStyle(HandworkStyle.textSecondary)
            Spacer(minLength: 8)
            Text(verbatim: value)
                .font(HandworkStyle.bodyFont.monospacedDigit().weight(.medium))
                .foregroundStyle(highlightDanger ? HandworkStyle.dangerInk : HandworkStyle.textPrimary)
                .multilineTextAlignment(.trailing)
        }
    }
}
