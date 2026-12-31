import AppKit
import Foundation
import SwiftUI

// ── 系统与开发工具垃圾分类 ──

/// 系统与开发工具缓存垃圾分类枚举。
enum SystemJunkCategory: String, CaseIterable, Identifiable, Sendable {
    case appCaches
    case appLogs
    case xcodeGlobal
    case packageCaches
    case trash

    var id: String { rawValue }

    /// 分类中文标题。
    var title: String {
        switch self {
        case .appCaches: "应用运行缓存"
        case .appLogs: "运行日志与诊断报告"
        case .xcodeGlobal: "Xcode 与模拟器编译缓存"
        case .packageCaches: "包管理器下载缓存"
        case .trash: "系统废纸篓"
        }
    }

    /// 分类用途与安全性说明。
    var subtitle: String {
        switch self {
        case .appCaches: "第三方与系统应用临时缓存，已自动排除云同步与登录态核心组件"
        case .appLogs: "应用历史运行日志与崩溃诊断报告，清理后不影响软件正常功能"
        case .xcodeGlobal: "全局派生编译数据、旧版真机调试符号与模拟器缓存"
        case .packageCaches: "Homebrew、CocoaPods、npm、Yarn、pnpm、Gradle、pip 离线安装包缓存"
        case .trash: "个人废纸篓中的待清空文件，清空后将永久移除且不可还原"
        }
    }

    /// 分类对应的统一矢量图标标识。
    var symbol: String {
        switch self {
        case .appCaches: "hard-drive"
        case .appLogs: "file-search"
        case .xcodeGlobal: "hammer"
        case .packageCaches: "package"
        case .trash: "trash-2"
        }
    }

    /// 分类对应的视觉强调色调。
    var tone: HandworkTone {
        switch self {
        case .appCaches: .info
        case .appLogs: .neutral
        case .xcodeGlobal: .accent
        case .packageCaches: .accent
        case .trash: .warning
        }
    }

    /// 该分类在常规推荐扫描中是否允许默认纳入勾选范围（具体条目仍以条目自身推荐标记为准）。
    var defaultSelected: Bool {
        switch self {
        case .trash: false
        case .appCaches, .appLogs, .xcodeGlobal, .packageCaches: true
        }
    }
}

// ── 开发者多语言项目生态 ──

/// 支持深度锚点与指纹识别的开发者项目技术栈枚举。
enum ProjectEcosystem: String, CaseIterable, Identifiable, Codable, Sendable {
    case flutter
    case android
    case ios
    case web
    case cpp
    case rust
    case python
    case jvm
    case unity

    var id: String { rawValue }

    /// 完整中文显示名称。
    var displayName: String {
        switch self {
        case .flutter: "Flutter / Dart"
        case .android: "Android / Gradle"
        case .ios: "iOS & macOS / Xcode · SwiftPM · CocoaPods"
        case .web: "Web 前端 / Node.js"
        case .cpp: "C / C++ · CMake & Bazel"
        case .rust: "Rust / Cargo"
        case .python: "Python"
        case .jvm: "Java / Maven"
        case .unity: "Unity 引擎"
        }
    }

    /// 用于筛选胶囊与项目卡片的紧凑徽章名称。
    var badgeTitle: String {
        switch self {
        case .flutter: "Flutter"
        case .android: "Android · Gradle"
        case .ios: "iOS & macOS"
        case .web: "Web · Node.js"
        case .cpp: "C/C++ · CMake"
        case .rust: "Rust · Cargo"
        case .python: "Python"
        case .jvm: "Java · Maven"
        case .unity: "Unity 引擎"
        }
    }

    /// 生态对应的统一矢量图标标识。
    var symbol: String {
        switch self {
        case .flutter: "layers"
        case .android: "cpu"
        case .ios: "bird"
        case .web: "globe"
        case .cpp: "memory-stick"
        case .rust: "cog"
        case .python: "terminal"
        case .jvm: "coffee"
        case .unity: "box"
        }
    }

    /// 构建缓存清理后的自动恢复方式说明。
    var recoveryHint: String {
        switch self {
        case .flutter: "构建缓存 · 重新运行 flutter pub get / build 自动生成"
        case .android: "Gradle 编译缓存 · 下次同步或构建工程时自动生成"
        case .ios: "Xcode / SwiftPM / Pods 缓存 · 重新构建或安装依赖自动恢复"
        case .web: "前端构建与依赖缓存 · 重新运行 build 或 install 自动恢复"
        case .cpp: "CMake / Ninja / Bazel 编译中间产物 · 重新构建自动生成"
        case .rust: "Cargo 编译目标缓存 · 重新运行 cargo build 自动生成"
        case .python: "测试、类型检查与字节码缓存 · 运行代码时自动生成"
        case .jvm: "Maven 编译输出产物 · 重新运行 mvn compile / package 自动生成"
        case .unity: "引擎导入库与临时编译缓存 · 重新打开 Unity 工程自动重建"
        }
    }

    /// 自适应浅色与深色外观的生态主题前景色。
    var themeInk: Color {
        switch self {
        case .flutter: Self.adaptiveColor(light: 0x165E96, dark: 0x7CC4FA)
        case .android: Self.adaptiveColor(light: 0x1D6F42, dark: 0x75D49B)
        case .ios: Self.adaptiveColor(light: 0x2E4EA3, dark: 0x93AEFF)
        case .web: Self.adaptiveColor(light: 0x8A5612, dark: 0xF0BA69)
        case .cpp: Self.adaptiveColor(light: 0x4B4399, dark: 0xAEA7F7)
        case .rust: Self.adaptiveColor(light: 0x8F3F22, dark: 0xF29F80)
        case .python: Self.adaptiveColor(light: 0x1D6373, dark: 0x7ACCE0)
        case .jvm: Self.adaptiveColor(light: 0x8C333B, dark: 0xF0929A)
        case .unity: Self.adaptiveColor(light: 0x3C4440, dark: 0xC2CCC6)
        }
    }

    /// 自适应浅色与深色外观的生态主题柔和底色。
    var themeFill: Color {
        switch self {
        case .flutter: Self.adaptiveColor(light: 0xE8F3FC, dark: 0x1B2E3D)
        case .android: Self.adaptiveColor(light: 0xE7F5EC, dark: 0x1B3326)
        case .ios: Self.adaptiveColor(light: 0xECF0FC, dark: 0x222940)
        case .web: Self.adaptiveColor(light: 0xFCF3E4, dark: 0x362B1A)
        case .cpp: Self.adaptiveColor(light: 0xEFEFFA, dark: 0x27253D)
        case .rust: Self.adaptiveColor(light: 0xFCEEE8, dark: 0x38231C)
        case .python: Self.adaptiveColor(light: 0xE7F4F7, dark: 0x1B3036)
        case .jvm: Self.adaptiveColor(light: 0xFCECEE, dark: 0x382024)
        case .unity: Self.adaptiveColor(light: 0xECEFED, dark: 0x2B322E)
        }
    }

    private static func adaptiveColor(light: UInt32, dark: UInt32) -> Color {
        let nsColor = NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        }
        return Color(nsColor: nsColor)
    }
}

// ── 清理条目与项目产物数据结构 ──

/// 单个可清理的系统缓存或开发工具全局缓存条目。
struct SystemJunkItem: Identifiable, Equatable, Sendable {
    let id: String
    let category: SystemJunkCategory
    let title: String
    let subtitle: String
    let url: URL
    let allocatedBytes: Int64
    let lastModified: Date?
    let recommended: Bool
    let cautionNote: String?

    init(
        id: String? = nil,
        category: SystemJunkCategory,
        title: String,
        subtitle: String,
        url: URL,
        allocatedBytes: Int64,
        lastModified: Date? = nil,
        recommended: Bool = true,
        cautionNote: String? = nil
    ) {
        let normalizedPath = url.standardizedFileURL.path
        self.id = id ?? "\(category.rawValue):\(normalizedPath)"
        self.category = category
        self.title = title
        self.subtitle = subtitle
        self.url = url.standardizedFileURL
        self.allocatedBytes = max(0, allocatedBytes)
        self.lastModified = lastModified
        self.recommended = recommended
        self.cautionNote = cautionNote
    }
}

/// 开发者工程内部经锚点与指纹校验确认的构建缓存或依赖目录。
struct ProjectArtifactDir: Identifiable, Equatable, Sendable {
    let id: String
    let relativePath: String
    let url: URL
    let allocatedBytes: Int64
    let kindLabel: String
    /// 标识该目录是否为第三方依赖包安装目录（如前端依赖目录或移动端依赖目录），以便智能区分默认勾选策略。
    let isDependencyDirectory: Bool

    init(
        id: String? = nil,
        relativePath: String,
        url: URL,
        allocatedBytes: Int64,
        kindLabel: String,
        isDependencyDirectory: Bool? = nil
    ) {
        let standardized = url.standardizedFileURL
        self.id = id ?? standardized.path
        self.relativePath = relativePath
        self.url = standardized
        self.allocatedBytes = max(0, allocatedBytes)
        self.kindLabel = kindLabel
        if let isDependencyDirectory {
            self.isDependencyDirectory = isDependencyDirectory
        } else {
            let lastName = standardized.lastPathComponent
            self.isDependencyDirectory = (lastName == "node_modules" || lastName == "Pods" || kindLabel.contains("依赖"))
        }
    }
}

/// 单个开发者工程的构建缓存清理汇总条目。
struct ProjectBuildCleanEntry: Identifiable, Equatable, Sendable {
    /// 项目根路径规范化字符串。
    let id: String
    let projectName: String
    let projectRoot: URL
    let ecosystem: ProjectEcosystem
    let lastActiveAt: Date?
    var artifacts: [ProjectArtifactDir]
    /// 是否为当前正在运行或所处的自身开发仓库目录。
    let isCurrentRunningRepo: Bool
    /// 更细粒度的构建工具链徽章文本（例如区分包管理器与工程类型）。
    let specificBadgeTitle: String?

    init(
        id: String? = nil,
        projectName: String,
        projectRoot: URL,
        ecosystem: ProjectEcosystem,
        lastActiveAt: Date? = nil,
        artifacts: [ProjectArtifactDir],
        isCurrentRunningRepo: Bool = false,
        specificBadgeTitle: String? = nil
    ) {
        let standardizedRoot = projectRoot.standardizedFileURL
        self.id = id ?? standardizedRoot.path
        self.projectName = projectName
        self.projectRoot = standardizedRoot
        self.ecosystem = ecosystem
        self.lastActiveAt = lastActiveAt
        self.artifacts = artifacts
        self.isCurrentRunningRepo = isCurrentRunningRepo
        self.specificBadgeTitle = specificBadgeTitle
    }

    /// 该项目下所有已识别缓存目录的总磁盘占用字节数。
    var totalBytes: Int64 {
        artifacts.reduce(0) { $0 + $1.allocatedBytes }
    }

    /// 根据当前已选中的缓存子目录标识集合，计算该项目被勾选的字节总数。
    func selectedBytes(selectedArtifactIDs: Set<String>) -> Int64 {
        artifacts.reduce(0) { partial, artifact in
            selectedArtifactIDs.contains(artifact.id) ? partial + artifact.allocatedBytes : partial
        }
    }

    /// 判断该项目是否早于指定天数未曾活跃。
    func isInactive(olderThanDays days: Int, referenceDate: Date = Date()) -> Bool {
        guard let lastActiveAt else { return true }
        let threshold = referenceDate.addingTimeInterval(-Double(max(1, days)) * 86_400)
        return lastActiveAt < threshold
    }

    /// 用于界面展示的生态徽章标题。
    var effectiveBadgeTitle: String {
        specificBadgeTitle ?? ecosystem.badgeTitle
    }
}

// ── 清理执行模式 ──

/// 空间清理落盘执行方式枚举，默认采用安全可找回的废纸篓模式。
enum CleanExecutionMode: String, CaseIterable, Identifiable, Sendable {
    case moveToTrash
    case permanentDelete

    var id: String { rawValue }

    /// 完整选项标题。
    var title: String {
        switch self {
        case .moveToTrash: "移至废纸篓（推荐 · 可随时找回）"
        case .permanentDelete: "直接永久删除（立即释放磁盘空间）"
        }
    }

    /// 紧凑选择器短标题。
    var shortTitle: String {
        switch self {
        case .moveToTrash: "移至废纸篓"
        case .permanentDelete: "直接永久删除"
        }
    }

    /// 执行方式安全说明（废纸篓本身条目始终执行永久清空）。
    var detail: String {
        switch self {
        case .moveToTrash: "清理目录将移入系统废纸篓，确认一切正常后再清空废纸篓即可；废纸篓分类本身将直接清空。"
        case .permanentDelete: "跳过废纸篓直接从磁盘永久移除所选缓存目录，立即释放可用容量，删除后不可通过废纸篓还原。"
        }
    }

    /// 执行方式对应的统一矢量图标标识。
    var symbol: String {
        switch self {
        case .moveToTrash: "trash-2"
        case .permanentDelete: "trash"
        }
    }
}

// ── 磁盘统计结果与格式化辅助工具 ──

/// 目录或文件真实磁盘块分配统计结果。
struct DiskMeasurement: Equatable, Sendable {
    let allocatedBytes: Int64
    let lastModified: Date?
    let itemCount: Int

    static let zero = DiskMeasurement(allocatedBytes: 0, lastModified: nil, itemCount: 0)
}

/// 清理前二次确认摘要模型。
struct CleanConfirmationSummary: Equatable, Sendable {
    let executionMode: CleanExecutionMode
    let systemItemCount: Int
    let systemBytes: Int64
    let includesTrash: Bool
    let includesXcodeArchives: Bool
    let projectCount: Int
    let artifactDirCount: Int
    let projectBytes: Int64

    var totalBytes: Int64 { systemBytes + projectBytes }
    var isEmpty: Bool { systemItemCount == 0 && artifactDirCount == 0 }
}

/// 空间清理模块统一容量、路径简写与活跃时间格式化工具。
enum CleanerFormatting {
    /// 将字节数格式化为清晰易读的磁盘容量字符串。
    static func formatBytes(_ bytes: Int64) -> String {
        let clamped = max(0, bytes)
        if clamped == 0 { return "0 B" }
        if clamped < 1_000 { return "\(clamped) B" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: clamped)
    }

    /// 将用户主目录下的绝对路径缩写为波浪号开头的易读路径。
    static func abbreviatePath(_ url: URL, homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let path = url.standardizedFileURL.path
        let home = homeDirectory.standardizedFileURL.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }

    /// 将最后活跃时间格式化为直观的中文相对时间描述。
    static func relativeActivityText(for date: Date?, now: Date = Date()) -> String {
        guard let date else { return "活跃时间未知" }
        let seconds = max(0, now.timeIntervalSince(date))
        let days = Int(seconds / 86_400)
        if days == 0 {
            let hours = Int(seconds / 3_600)
            if hours <= 0 { return "刚刚活跃" }
            return "\(hours) 小时前活跃"
        }
        if days == 1 { return "昨天活跃" }
        if days < 365 { return "\(days) 天前活跃" }
        let years = days / 365
        return "\(years) 年前活跃"
    }

    /// 计算最后活跃时间距今的整天数（未知时间返回空）。
    static func inactiveDays(for date: Date?, now: Date = Date()) -> Int? {
        guard let date else { return nil }
        return max(0, Int(now.timeIntervalSince(date) / 86_400))
    }
}

// ── 本机磁盘卷容量快照与排序筛选模型 ──

/// 本机主磁盘卷实时容量快照，用于在清理仪表盘展示清理前后可用空间变化。
struct DiskVolumeSnapshot: Equatable, Sendable {
    let volumeName: String
    let totalBytes: Int64
    let availableBytes: Int64

    /// 当前已用空间字节数。
    var usedBytes: Int64 {
        max(0, totalBytes - availableBytes)
    }

    /// 当前已用比例（0 到 1）。
    var usedRatio: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(usedBytes) / Double(totalBytes)))
    }

    /// 读取指定目录所在磁盘卷的真实容量与可用空间；若目录尚不存在则回退读取根卷信息。
    static func read(for url: URL = FileManager.default.homeDirectoryForCurrentUser) -> DiskVolumeSnapshot? {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]
        let probeURL = FileManager.default.fileExists(atPath: url.path) ? url : URL(fileURLWithPath: "/", isDirectory: true)
        guard let values = try? probeURL.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity, total > 0 else {
            return nil
        }
        let available = values.volumeAvailableCapacityForImportantUsage
            ?? values.volumeAvailableCapacity.map(Int64.init)
            ?? 0
        let name = values.volumeName?.trimmingCharacters(in: .whitespacesAndNewlines)
        return DiskVolumeSnapshot(
            volumeName: (name?.isEmpty == false) ? name! : "系统磁盘",
            totalBytes: Int64(total),
            availableBytes: max(0, available)
        )
    }
}

/// 开发者项目构建缓存列表排序方式枚举。
enum CleanerProjectSortOrder: String, CaseIterable, Identifiable, Sendable {
    case sizeDescending
    case oldestActivity
    case nameAscending

    var id: String { rawValue }

    /// 中文排序选项标题。
    var title: String {
        switch self {
        case .sizeDescending: "按占用体积"
        case .oldestActivity: "按闲置时长"
        case .nameAscending: "按项目名称"
        }
    }

    /// 紧凑展示短标题。
    var shortTitle: String {
        switch self {
        case .sizeDescending: "体积优先"
        case .oldestActivity: "闲置优先"
        case .nameAscending: "名称排序"
        }
    }

    /// 对应统一矢量图标标识。
    var symbol: String {
        switch self {
        case .sizeDescending: "arrow-down-wide-narrow"
        case .oldestActivity: "history"
        case .nameAscending: "arrow-down-az"
        }
    }
}

/// 空间清理智能快捷勾选策略枚举。
enum CleanerSelectionPreset: Equatable, Sendable {
    case recommended
    case inactiveProjects7Days
    case custom
}

/// 单个语言生态在当前扫描结果中的汇总统计信息。
struct CleanerEcosystemSummary: Identifiable, Equatable, Sendable {
    let ecosystem: ProjectEcosystem
    let projectCount: Int
    let totalBytes: Int64
    let selectedBytes: Int64

    var id: ProjectEcosystem { ecosystem }
}
