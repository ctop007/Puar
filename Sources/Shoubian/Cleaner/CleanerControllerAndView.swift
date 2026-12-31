import AppKit
import Foundation
import SwiftUI

// ── 空间清理视图顶部分段枚举 ──

/// 空间清理工作台顶部分段标签枚举。
enum CleanerViewTab: String, CaseIterable, Identifiable, Sendable {
    case overview
    case projectCaches
    case systemJunk

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "全部"
        case .projectCaches: "项目缓存"
        case .systemJunk: "系统缓存"
        }
    }

    var icon: String {
        switch self {
        case .overview: "layout-grid"
        case .projectCaches: "hammer"
        case .systemJunk: "hard-drive"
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
    private static let sortOrderStorageKey = "cleaner.projectSortOrder.v1"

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
    @Published private(set) var diskSnapshot: DiskVolumeSnapshot?
    @Published private(set) var isScanning = false
    @Published private(set) var isCleaning = false
    @Published private(set) var hasCompletedScan = false
    @Published private(set) var lastScanDate: Date?
    @Published private(set) var scanProgressText = ""

    @Published private(set) var systemJunkItems: [SystemJunkItem] = []
    @Published private(set) var projectEntries: [ProjectBuildCleanEntry] = []

    @Published var selectedSystemItemIDs: Set<String> = []
    @Published var selectedArtifactIDs: Set<String> = []
    @Published private(set) var activeSelectionPreset: CleanerSelectionPreset = .recommended

    @Published var executionMode: CleanExecutionMode = .moveToTrash {
        didSet {
            userDefaults.set(executionMode.rawValue, forKey: Self.executionModeStorageKey)
        }
    }

    @Published var projectSortOrder: CleanerProjectSortOrder = .sizeDescending {
        didSet {
            userDefaults.set(projectSortOrder.rawValue, forKey: Self.sortOrderStorageKey)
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
    @Published private(set) var lastCleanMode: CleanExecutionMode?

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

        if let rawSort = userDefaults.string(forKey: Self.sortOrderStorageKey),
           let savedSort = CleanerProjectSortOrder(rawValue: rawSort) {
            self.projectSortOrder = savedSort
        }

        loadOrDetectScanRoots(autoDetectDefaults: autoDetectDefaults)
        refreshDiskSnapshot()
    }

    /// 刷新本机主磁盘卷的实时可用与总容量快照。
    func refreshDiskSnapshot() {
        if let latest = DiskVolumeSnapshot.read(for: homeDirectory) {
            diskSnapshot = latest
        }
    }

    /// 注入已完成的扫描结果并自动应用推荐安全勾选方案，供单元测试与界面预览复用。
    func loadScannedResults(
        systemItems: [SystemJunkItem],
        projectEntries: [ProjectBuildCleanEntry],
        scanDate: Date = Date(),
        diskSnapshot: DiskVolumeSnapshot? = nil
    ) {
        self.systemJunkItems = systemItems
        self.projectEntries = projectEntries
        self.hasCompletedScan = true
        self.lastScanDate = scanDate
        self.isScanning = false
        self.scanProgressText = ""
        if let diskSnapshot {
            self.diskSnapshot = diskSnapshot
        }
        self.applyRecommendedSafeSelection()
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
        _ = addDroppedScanRoots(panel.urls)
    }

    /// 批量接收并添加通过选择器或拖放传入的文件夹列表。
    @discardableResult
    func addDroppedScanRoots(_ urls: [URL]) -> Int {
        var addedCount = 0
        for url in urls {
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
        return addedCount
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
        if let currentEco = ecosystemFilter, projectCount(for: currentEco) == 0 {
            ecosystemFilter = nil
        }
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
        lastCleanMode = nil
        scanProgressText = "正在初始化并发扫描引擎…"
        refreshDiskSnapshot()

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
                self.refreshDiskSnapshot()

                if let currentEco = self.ecosystemFilter, self.projectCount(for: currentEco) == 0 {
                    self.ecosystemFilter = nil
                }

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
                    // 近期活跃工程的依赖目录默认排除，仅对长期闲置工程按需纳入。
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
        activeSelectionPreset = .recommended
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
        activeSelectionPreset = .inactiveProjects7Days
        if activeTab == .systemJunk {
            activeTab = .projectCaches
        }
    }

    /// 一键在当前过滤可见的项目列表中包含或排除所有第三方依赖目录（如前端依赖或移动端依赖目录）。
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
        activeSelectionPreset = .custom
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

    /// 当前筛选出的所有项目缓存是否已全部勾选（忽略当前运行仓库保护项）。
    var areAllFilteredProjectsSelected: Bool {
        let eligibleIDs = Set(
            filteredProjectEntries
                .filter { !$0.isCurrentRunningRepo }
                .flatMap(\.artifacts)
                .map(\.id)
        )
        return !eligibleIDs.isEmpty && eligibleIDs.isSubset(of: selectedArtifactIDs)
    }

    /// 全选或取消勾选当前筛选可见的全部项目构建缓存。
    func toggleAllFilteredProjects() {
        let eligibleIDs = Set(
            filteredProjectEntries
                .filter { !$0.isCurrentRunningRepo }
                .flatMap(\.artifacts)
                .map(\.id)
        )
        guard !eligibleIDs.isEmpty else { return }
        if eligibleIDs.isSubset(of: selectedArtifactIDs) {
            selectedArtifactIDs.subtract(eligibleIDs)
        } else {
            selectedArtifactIDs.formUnion(eligibleIDs)
        }
        activeSelectionPreset = .custom
    }

    /// 当前筛选出的推荐系统缓存项是否已全部勾选。
    var areAllFilteredSafeSystemItemsSelected: Bool {
        let eligibleIDs = Set(filteredSystemItems.filter(\.recommended).map(\.id))
        return !eligibleIDs.isEmpty && eligibleIDs.isSubset(of: selectedSystemItemIDs)
    }

    /// 全选或取消勾选当前筛选可见的全部推荐系统缓存项。
    func toggleAllFilteredSafeSystemItems() {
        let eligibleIDs = Set(filteredSystemItems.filter(\.recommended).map(\.id))
        guard !eligibleIDs.isEmpty else { return }
        if eligibleIDs.isSubset(of: selectedSystemItemIDs) {
            selectedSystemItemIDs.subtract(eligibleIDs)
        } else {
            selectedSystemItemIDs.formUnion(eligibleIDs)
        }
        activeSelectionPreset = .custom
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
        activeSelectionPreset = .custom
    }

    /// 清空所有已勾选条目。
    func clearAllSelections() {
        selectedSystemItemIDs.removeAll()
        selectedArtifactIDs.removeAll()
        activeSelectionPreset = .custom
    }

    // ── 单项与分组勾选切换 ──

    func toggleSystemItem(_ item: SystemJunkItem) {
        if selectedSystemItemIDs.contains(item.id) {
            selectedSystemItemIDs.remove(item.id)
        } else {
            selectedSystemItemIDs.insert(item.id)
        }
        activeSelectionPreset = .custom
    }

    /// 仅勾选单个系统缓存项，便于精准单独清理。
    func selectOnlySystemItem(_ item: SystemJunkItem) {
        selectedSystemItemIDs = [item.id]
        selectedArtifactIDs.removeAll()
        activeSelectionPreset = .custom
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
        activeSelectionPreset = .custom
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
        activeSelectionPreset = .custom
    }

    /// 仅勾选指定项目的全部缓存目录，取消其余所有勾选。
    func selectOnlyProject(_ entry: ProjectBuildCleanEntry) {
        selectedSystemItemIDs.removeAll()
        selectedArtifactIDs = Set(entry.artifacts.map(\.id))
        activeSelectionPreset = .custom
    }

    /// 仅勾选指定项目的编译构建缓存（排除第三方依赖目录）。
    func selectProjectBuildCachesOnly(_ entry: ProjectBuildCleanEntry) {
        for artifact in entry.artifacts {
            if artifact.isDependencyDirectory {
                selectedArtifactIDs.remove(artifact.id)
            } else {
                selectedArtifactIDs.insert(artifact.id)
            }
        }
        activeSelectionPreset = .custom
    }

    func toggleArtifact(_ artifact: ProjectArtifactDir) {
        if selectedArtifactIDs.contains(artifact.id) {
            selectedArtifactIDs.remove(artifact.id)
        } else {
            selectedArtifactIDs.insert(artifact.id)
        }
        activeSelectionPreset = .custom
    }

    // ── 容量汇总与搜索排序计算属性 ──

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
        let filtered = projectEntries.filter { entry in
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

        switch projectSortOrder {
        case .sizeDescending:
            return filtered.sorted { lhs, rhs in
                if lhs.totalBytes != rhs.totalBytes {
                    return lhs.totalBytes > rhs.totalBytes
                }
                return lhs.projectName.localizedStandardCompare(rhs.projectName) == .orderedAscending
            }
        case .oldestActivity:
            return filtered.sorted { lhs, rhs in
                let leftDate = lhs.lastActiveAt ?? .distantPast
                let rightDate = rhs.lastActiveAt ?? .distantPast
                if leftDate != rightDate {
                    return leftDate < rightDate
                }
                return lhs.totalBytes > rhs.totalBytes
            }
        case .nameAscending:
            return filtered.sorted { lhs, rhs in
                lhs.projectName.localizedStandardCompare(rhs.projectName) == .orderedAscending
            }
        }
    }

    /// 仅返回当前扫描结果中真实存在的非空语言生态汇总，并按占用体积降序排列。
    var availableEcosystemSummaries: [CleanerEcosystemSummary] {
        ProjectEcosystem.allCases.compactMap { eco in
            let entries = projectEntries.filter { $0.ecosystem == eco }
            guard !entries.isEmpty else { return nil }
            let total = entries.reduce(Int64(0)) { $0 + $1.totalBytes }
            let selected = entries.reduce(Int64(0)) { $0 + $1.selectedBytes(selectedArtifactIDs: selectedArtifactIDs) }
            return CleanerEcosystemSummary(
                ecosystem: eco,
                projectCount: entries.count,
                totalBytes: total,
                selectedBytes: selected
            )
        }
        .sorted { lhs, rhs in
            if lhs.totalBytes != rhs.totalBytes {
                return lhs.totalBytes > rhs.totalBytes
            }
            return lhs.projectCount > rhs.projectCount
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
            self.refreshDiskSnapshot()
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
                // 废纸篓只清空其内部子项，绝不删除废纸篓目录本身。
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

        // 2. 逐项通过安全边界守卫二次校验并清理项目构建缓存目录。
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

        if let currentEco = ecosystemFilter, projectCount(for: currentEco) == 0 {
            ecosystemFilter = nil
        }

        if outcome.freedBytes > 0 {
            lastFreedBytes = outcome.freedBytes
            lastCleanMode = mode
            let formattedSize = CleanerFormatting.formatBytes(outcome.freedBytes)
            let actionDesc = (mode == .moveToTrash) ? "已安全移至废纸篓" : "已永久释放磁盘空间"
            if outcome.failedCount > 0 {
                statusMessage = "本次已清理 \(formattedSize)（\(actionDesc)）；另有 \(outcome.failedCount) 项因权限或占用未能移除。"
            } else {
                statusMessage = "清理完成，本次已释放 \(formattedSize)（\(actionDesc)）。"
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

    // ── 访达定位与剪贴板辅助 ──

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

    /// 打开系统废纸篓，方便用户在移至废纸篓后复核或一键倾倒。
    func openTrashInFinder() {
        let trashURL = homeDirectory.appendingPathComponent(".Trash", isDirectory: true)
        NSWorkspace.shared.open(trashURL)
    }

    /// 将指定路径复制到系统剪贴板。
    func copyPathToPasteboard(_ url: URL) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(url.standardizedFileURL.path, forType: .string)
        statusMessage = "已复制路径：\(CleanerFormatting.abbreviatePath(url, homeDirectory: homeDirectory))"
    }
}

// ── 工作台「空间清理」主视图 ──

/// 工作台「空间清理」主界面，融合紧凑仪表盘、分组列表与底部常驻清理操作栏。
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
            let wideLayout = proxy.size.width >= 660
            let showStickyBar = model.hasCompletedScan && (!model.systemJunkItems.isEmpty || !model.projectEntries.isEmpty)

            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if model.hasCompletedScan || model.isScanning {
                            CleanerHeroDashboard(model: model, wideLayout: wideLayout)
                        }

                        statusFeedbackBanner

                        if model.showingScanRootsPanel {
                            CleanerScanRootsCard(model: model)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }

                        if model.isScanning && !model.hasCompletedScan {
                            CleanerScanningCard(model: model)
                        } else if !model.hasCompletedScan {
                            CleanerWelcomeCard(model: model)
                        } else {
                            CleanerControlStrip(model: model, wideLayout: wideLayout)
                            resultsContentSection
                        }
                    }
                    .padding(.horizontal, 2)
                    .padding(.bottom, showStickyBar ? 18 : 12)
                }

                if showStickyBar {
                    CleanerStickyActionBar(model: model, wideLayout: wideLayout)
                        .padding(.top, 6)
                }
            }
        }
        .onAppear {
            if model.diskSnapshot == nil {
                model.refreshDiskSnapshot()
            }
        }
        .handworkSlimScrollbars()
        .sheet(item: $model.pendingConfirmation) { summary in
            CleanerConfirmationSheet(
                summary: summary,
                onCancel: { model.pendingConfirmation = nil },
                onConfirm: { model.executeConfirmedClean() }
            )
        }
    }

    @ViewBuilder
    private var statusFeedbackBanner: some View {
        if !model.errorMessage.isEmpty {
            HandworkStatusBanner(tone: .danger, message: model.errorMessage, actionTitle: "关闭") {
                model.errorMessage = ""
            }
        } else if !model.statusMessage.isEmpty {
            if model.lastFreedBytes != nil && model.lastCleanMode == .moveToTrash {
                HandworkStatusBanner(
                    tone: .accent,
                    icon: "checkmark.circle.fill",
                    message: model.statusMessage,
                    actionTitle: "查看废纸篓"
                ) {
                    model.openTrashInFinder()
                }
            } else {
                HandworkStatusBanner(
                    tone: .accent,
                    icon: "sparkles",
                    message: model.statusMessage,
                    actionTitle: "关闭"
                ) {
                    model.statusMessage = ""
                }
            }
        }
    }

    @ViewBuilder
    private var resultsContentSection: some View {
        if model.systemJunkItems.isEmpty && model.projectEntries.isEmpty {
            HandworkCard(padding: 28) {
                HandworkEmptyState(
                    symbol: "checkmark.seal.fill",
                    title: "磁盘非常清爽",
                    detail: "当前白名单路径与所配置的代码工作区目录下没有发现可清理的缓存垃圾。",
                    actionTitle: "管理扫描目录"
                ) {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        model.showingScanRootsPanel = true
                    }
                }
            }
        } else {
            switch model.activeTab {
            case .overview:
                VStack(alignment: .leading, spacing: 18) {
                    if !model.filteredProjectEntries.isEmpty || model.searchQuery.isEmpty {
                        CleanerProjectsSection(model: model, expandedProjectIDs: $expandedProjectIDs)
                    }
                    if !model.filteredSystemItems.isEmpty || model.searchQuery.isEmpty {
                        CleanerSystemSection(model: model, expandedCategories: $expandedCategories)
                    }
                    if model.filteredProjectEntries.isEmpty && model.filteredSystemItems.isEmpty && !model.searchQuery.isEmpty {
                        searchEmptyCard
                    }
                }
            case .projectCaches:
                CleanerProjectsSection(model: model, expandedProjectIDs: $expandedProjectIDs)
            case .systemJunk:
                CleanerSystemSection(model: model, expandedCategories: $expandedCategories)
            }
        }
    }

    private var searchEmptyCard: some View {
        HandworkCard(padding: 24) {
            HandworkEmptyState(
                symbol: "magnifyingglass",
                title: "未找到与「\(model.searchQuery)」匹配的条目",
                detail: "尝试更换项目名、路径关键词，或清空搜索条件查看全部结果。",
                actionTitle: "清空搜索"
            ) {
                model.searchQuery = ""
                model.ecosystemFilter = nil
            }
        }
    }
}
