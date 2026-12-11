import AppKit
import Foundation
import ServiceManagement

/// 统一管理 macOS 开机自启动：优先使用原生 SMAppService，
/// 当应用未安装到应用程序目录或为自签名包导致系统登录项注册失败时，自动回退到用户级 LaunchAgent。
@MainActor
final class LaunchAtLoginManager: ObservableObject {
    static let shared = LaunchAtLoginManager()

    @Published private(set) var isEnabled = false
    @Published private(set) var requiresApproval = false
    @Published private(set) var isUpdating = false
    @Published private(set) var usingLaunchAgentFallback = false
    @Published private(set) var statusMessage = ""

    private let agentLabel = "com.tiwei.puar.login"
    private let launchAgentURL: URL
    private let bundlePathProvider: () -> String
    private let executablePathProvider: () -> String

    init(
        launchAgentURL: URL? = nil,
        bundlePathProvider: @escaping () -> String = { Bundle.main.bundlePath },
        executablePathProvider: @escaping () -> String = { Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments[0] }
    ) {
        self.launchAgentURL = launchAgentURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.tiwei.puar.login.plist")
        self.bundlePathProvider = bundlePathProvider
        self.executablePathProvider = executablePathProvider
        refresh()
    }

    /// 检查当前登录项状态并同步到界面。
    func refresh() {
        let serviceStatus = SMAppService.mainApp.status
        let hasFallback = FileManager.default.fileExists(atPath: launchAgentURL.path)
        usingLaunchAgentFallback = hasFallback && serviceStatus != .enabled
        requiresApproval = serviceStatus == .requiresApproval && !hasFallback
        isEnabled = serviceStatus == .enabled || serviceStatus == .requiresApproval || hasFallback
    }

    /// 切换开机自启动状态，返回操作后是否处于开启状态。
    func setEnabled(_ enabled: Bool) {
        guard !isUpdating else { return }
        isUpdating = true
        statusMessage = ""
        Task { @MainActor in
            defer {
                refresh()
                isUpdating = false
            }
            if enabled {
                await enableLoginItem()
            } else {
                await disableLoginItem()
            }
        }
    }

    func openSystemLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// 根据当前运行包类型生成 LaunchAgent 属性列表内容，便于单元测试校验。
    func makeLaunchAgentPlist() -> [String: Any] {
        let bundlePath = bundlePathProvider()
        let programArguments: [String]
        if bundlePath.hasSuffix(".app") {
            programArguments = ["/usr/bin/open", "-g", "-a", bundlePath, "--args", "--login-launch"]
        } else {
            programArguments = [executablePathProvider(), "--login-launch"]
        }
        return [
            "Label": agentLabel,
            "ProgramArguments": programArguments,
            "RunAtLoad": true,
            "ProcessType": "Interactive",
            "KeepAlive": false
        ]
    }

    /// 写入用户级 LaunchAgent 配置。
    func installLaunchAgent() throws {
        let directory = launchAgentURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: makeLaunchAgentPlist(), format: .xml, options: 0)
        try data.write(to: launchAgentURL, options: .atomic)
    }

    /// 移除用户级 LaunchAgent 配置。
    func removeLaunchAgent() throws {
        guard FileManager.default.fileExists(atPath: launchAgentURL.path) else { return }
        try FileManager.default.removeItem(at: launchAgentURL)
    }

    private func enableLoginItem() async {
        // 优先走系统原生 SMAppService 登录项。
        do {
            try SMAppService.mainApp.register()
            let status = SMAppService.mainApp.status
            if status == .enabled || status == .requiresApproval {
                try? removeLaunchAgent()
                if status == .requiresApproval {
                    statusMessage = "已注册登录项，请在系统设置「登录项与扩展」中允许 Puar。"
                }
                return
            }
        } catch {
            AppLog.warn("LaunchAtLogin", "原生登录项注册失败，自动切换为用户级 LaunchAgent", metadata: ["error": error.localizedDescription])
        }

        // 原生登录项不可用时（如未放入应用程序目录或自签名构建），自动写入用户级 LaunchAgent 兜底。
        do {
            try installLaunchAgent()
            statusMessage = ""
        } catch {
            statusMessage = "开启开机自启动失败：\(error.localizedDescription)"
        }
    }

    private func disableLoginItem() async {
        var unregisterError: Error?
        if SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval {
            do {
                try await SMAppService.mainApp.unregister()
            } catch {
                unregisterError = error
            }
        }
        do {
            try removeLaunchAgent()
        } catch {
            if unregisterError == nil { unregisterError = error }
        }
        if let unregisterError, SMAppService.mainApp.status == .enabled {
            statusMessage = "关闭登录项未完全生效：\(unregisterError.localizedDescription)"
        }
    }
}
