import AppKit
import CryptoKit
import Foundation
import Security

/// 语义化版本解析与比较工具（支持如 v1.8.0、1.8.0-beta.1、1.8.0-rc.2 等格式）。
struct SemanticVersion: Comparable, Equatable {
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: [String]

    init?(_ raw: String) {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("v") || cleaned.hasPrefix("V") {
            cleaned.removeFirst()
        }
        // 不要把有空段或混入其它产品名的标签误解析为本机的新版本。
        func identifiers(_ value: Substring, numeric: Bool) -> Bool {
            value.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { item in
                guard !item.isEmpty, item.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return false }
                return !numeric || item.count == 1 || item.first != "0" || !item.allSatisfy(\.isNumber)
            }
        }
        let build = cleaned.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        guard build.count == 1 || identifiers(build[1], numeric: false) else { return nil }
        let mainAndPre = build[0].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard mainAndPre.count == 1 || identifiers(mainAndPre[1], numeric: true) else { return nil }
        let parts = mainAndPre[0].split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { Int($0) }
        guard !numbers.isEmpty, numbers.count == parts.count, numbers.count <= 3,
              zip(parts, numbers).allSatisfy({ $0.0 == String($0.1) }) else { return nil }
        self.major = numbers[0]
        self.minor = numbers.count > 1 ? numbers[1] : 0
        self.patch = numbers.count > 2 ? numbers[2] : 0
        if mainAndPre.count > 1 {
            self.prerelease = mainAndPre[1].split(separator: ".").map(String.init)
        } else {
            self.prerelease = []
        }
    }

    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        if lhs.prerelease.isEmpty && rhs.prerelease.isEmpty { return false }
        if lhs.prerelease.isEmpty { return false }
        if rhs.prerelease.isEmpty { return true }
        let count = max(lhs.prerelease.count, rhs.prerelease.count)
        for index in 0..<count {
            if index >= lhs.prerelease.count { return true }
            if index >= rhs.prerelease.count { return false }
            let left = lhs.prerelease[index]
            let right = rhs.prerelease[index]
            if left == right { continue }
            let lNum = left.allSatisfy(\.isNumber), rNum = right.allSatisfy(\.isNumber)
            if lNum != rNum { return lNum }
            if lNum && left.count != right.count { return left.count < right.count }
            return left < right
        }
        return false
    }
}

/// GitHub Release 更新元数据。
struct AppReleaseInfo: Equatable {
    let tagName: String
    let version: String
    let title: String
    let notes: String
    let htmlURL: URL
    let publishedAt: String
    let isPrerelease: Bool
    let assetName: String?
    let assetURL: URL?
    let assetSize: Int64
    var assetDigest: String?
}

private struct UpdateIssue: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// 软件内检查更新与一键升级控制器（对接 GitHub Releases API）。
@MainActor
final class AppUpdater: NSObject, ObservableObject {
    static let shared = AppUpdater()
    private nonisolated static let rollbackArgument = "--puar-update-rolled-back"
    nonisolated static let repositorySlug = "ctop007/Puar"
    static let repositoryURL = URL(string: "https://github.com/\(repositorySlug)")!
    static let releasesAPIURL = URL(string: "https://api.github.com/repos/\(repositorySlug)/releases?per_page=10")!

    enum State: Equatable {
        case idle
        case checking
        case upToDate(current: String)
        case available(AppReleaseInfo)
        case downloading(release: AppReleaseInfo, progress: Double, receivedBytes: Int64, totalBytes: Int64)
        case readyToInstall(release: AppReleaseInfo, downloadedFile: URL)
        case installing(String)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published var includePrerelease: Bool {
        didSet {
            guard includePrerelease != oldValue else { return }
            defaults.set(includePrerelease, forKey: "updater.includePrerelease")
            if case .installing = state { return }
            if !includePrerelease, availableRelease?.isPrerelease == true {
                cancelDownload()
                if case .readyToInstall(_, let file) = state { try? FileManager.default.removeItem(at: file) }
                state = .idle
            }
            if case .upToDate = state { state = .idle }
            if includePrerelease, case .available = state { state = .idle }
            if case .failed = state { discardRetry(); state = .idle }
            defaults.removeObject(forKey: "updater.lastCheckTimestamp")
        }
    }
    @Published var autoCheckEnabled: Bool {
        didSet {
            defaults.set(autoCheckEnabled, forKey: "updater.autoCheck")
            if !autoCheckEnabled {
                delayedCheck?.cancel()
                delayedCheck = nil
                if case .idle = state { checkingID = nil }
            }
        }
    }

    var availableRelease: AppReleaseInfo? {
        switch state {
        case .available(let info), .downloading(let info, _, _, _), .readyToInstall(let info, _):
            return info
        default:
            return nil
        }
    }

    // 脚本在录制等退出工作全部完成后启动。取消退出时只有暂存文件，无后台安装进程。
    struct PendingInstallation {
        let release: AppReleaseInfo
        let archiveURL: URL
        let tempRoot: URL
        let scriptURL: URL
    }
    private var pendingInstallation: PendingInstallation?
    /// 当前是否已准备好更新安装包并正在等待应用退出重启。
    var hasPendingInstallation: Bool { pendingInstallation != nil }
    private enum RetryAction {
        case download(AppReleaseInfo)
        case install(AppReleaseInfo, URL)
    }
    private var retryAction: RetryAction?

    private func discardRetry() {
        if case .install(_, let archive) = retryAction { try? FileManager.default.removeItem(at: archive) }
        retryAction = nil
    }

    func retry() async {
        guard case .failed = state else { return }
        switch retryAction {
        case .download(let release):
            startDownload(release: release)
        case .install(let release, let archive):
            retryAction = nil
            state = .readyToInstall(release: release, downloadedFile: archive)
            installDownloadedUpdate()
        case nil:
            await checkForUpdates()
        }
    }

    private let defaults: UserDefaults
    private let fetchReleases: (URLRequest) async throws -> (Data, URLResponse)
    private let resumeDownload: (URLSessionDownloadTask) -> Void
    private var checkingID: UUID?
    private var delayedCheck: Task<Void, Never>?
    private var downloadSession: URLSession?
    private var downloadTask: URLSessionDownloadTask?
    private var lastProgressUpdate: TimeInterval = 0
    private var activeDownloadRelease: AppReleaseInfo?

    init(defaults: UserDefaults = .standard, launchArguments: [String] = CommandLine.arguments,
         fetchReleases: @escaping (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) },
         resumeDownload: @escaping (URLSessionDownloadTask) -> Void = { $0.resume() }) {
        self.defaults = defaults
        self.fetchReleases = fetchReleases
        self.resumeDownload = resumeDownload
        if defaults.object(forKey: "updater.includePrerelease") == nil {
            self.includePrerelease = true
        } else {
            self.includePrerelease = defaults.bool(forKey: "updater.includePrerelease")
        }
        if defaults.object(forKey: "updater.autoCheck") == nil {
            self.autoCheckEnabled = true
        } else {
            self.autoCheckEnabled = defaults.bool(forKey: "updater.autoCheck")
        }
        super.init()
        if launchArguments.contains(Self.rollbackArgument) {
            state = .failed("更新未完成，已重新打开原版本。请重试。")
        }
    }

    /// 应用启动后静默检查一次更新（测试环境自动跳过，且遵守 12 小时冷却间隔）。
    func checkSilentlyIfNeeded() {
        guard autoCheckEnabled, delayedCheck == nil, checkingID == nil, case .idle = state else { return }
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        let lastCheck = defaults.double(forKey: "updater.lastCheckTimestamp")
        let now = Date().timeIntervalSince1970
        guard lastCheck > now || now - lastCheck >= 12 * 3600 else { return }
        delayedCheck = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.delayedCheck = nil
            await self.checkForUpdates(silent: true)
        }
    }

    /// 从 GitHub Releases 检查最新版本。
    func checkForUpdates(silent: Bool = false) async {
        switch state {
        case .checking, .downloading, .readyToInstall, .installing: return
        default: break
        }
        if silent {
            guard autoCheckEnabled, checkingID == nil, case .idle = state else { return }
        } else {
            delayedCheck?.cancel()
            delayedCheck = nil
            discardRetry()
            state = .checking
        }
        // 手动检查优先。旧的静默请求即使更晚返回，也不能覆盖新操作。
        let id = UUID()
        checkingID = id
        defer { if checkingID == id { checkingID = nil } }
        let currentVersion = SettingsDiagnostics.appVersion
        do {
            guard SemanticVersion(currentVersion) != nil else { throw UpdateIssue("无法读取当前版本，请在发行页查看更新。") }
            var request = URLRequest(url: Self.releasesAPIURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Puar/\(currentVersion)", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await fetchReleases(request)
            guard checkingID == id else { return }
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse else {
                throw UpdateIssue("无法解析更新服务器响应。")
            }
            guard http.statusCode == 200 else {
                let limited = http.statusCode == 429 || (http.statusCode == 403 && http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0")
                throw UpdateIssue(limited ? "GitHub 请求过于频繁，请稍后再试。" : "检查更新失败（HTTP \(http.statusCode)）。")
            }

            let selected = try Self.checkedRelease(from: data, includePrerelease: includePrerelease)
            defaults.set(Date().timeIntervalSince1970, forKey: "updater.lastCheckTimestamp")
            if let candidate = selected, Self.isVersionNewer(candidate.version, than: currentVersion) {
                state = .available(candidate)
                AppLog.info("Updater", "发现新版本", metadata: ["current": currentVersion, "latest": candidate.tagName])
            } else if !silent {
                state = .upToDate(current: currentVersion)
            }
        } catch {
            guard checkingID == id, !silent else { return }
            if Task.isCancelled || error is CancellationError { state = .idle }
            else if let issue = error as? UpdateIssue { state = .failed(issue.localizedDescription) }
            else { state = .failed("无法连接 GitHub：\(error.localizedDescription)") }
        }
    }

    /// 开始下载指定版本的 macOS 安装包。
    func startDownload(release: AppReleaseInfo) {
        switch state {
        case .downloading, .readyToInstall, .installing, .checking: return
        case .available(let current) where current != release: return
        default: break
        }
        guard !release.isPrerelease || includePrerelease else { return }
        guard let url = release.assetURL else {
            NSWorkspace.shared.open(release.htmlURL)
            return
        }
        checkingID = nil
        discardRetry()
        activeDownloadRelease = release
        state = .downloading(release: release, progress: 0, receivedBytes: 0, totalBytes: release.assetSize)

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 600
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        downloadSession = session
        var request = URLRequest(url: url)
        request.setValue("Puar/\(SettingsDiagnostics.appVersion)", forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: request)
        downloadTask = task
        resumeDownload(task)
    }

    /// 取消进行中的更新包下载。
    func cancelDownload() {
        guard let release = activeDownloadRelease else { return }
        endDownload(cancel: true)
        state = .available(release)
    }

    private func endDownload(cancel: Bool = false) {
        if cancel { downloadSession?.invalidateAndCancel() }
        else { downloadSession?.finishTasksAndInvalidate() }
        downloadTask = nil
        downloadSession = nil
        activeDownloadRelease = nil
    }

    private func failDownload(_ task: URLSessionTask, message: String) {
        guard task === downloadTask, let release = activeDownloadRelease else { return }
        endDownload(cancel: true)
        retryAction = .download(release)
        state = .failed(message)
    }

    /// 对已下载的 macOS ZIP 安装包执行校验、替换并重启应用；若为 DMG 或路径只读则交由访达打开。
    func installDownloadedUpdate() {
        guard case .readyToInstall(let release, let archiveURL) = state else { return }
        let currentAppURL = Bundle.main.bundleURL
        let isZIP = archiveURL.pathExtension.lowercased() == "zip"
        state = .installing(isZIP ? "正在解压并校验新版应用…" : "正在校验安装包…")
        let updaterLogURL = AppLog.ensureLogDirectory().appendingPathComponent("updater.log")
        Task.detached(priority: .userInitiated) {
            let files = FileManager.default
            let tempRoot = files.temporaryDirectory.appendingPathComponent("puar-update-\(UUID().uuidString)", isDirectory: true)
            do {
                // 下载完成和用户确认安装可能相隔很久，再次确认文件未丢失或被替换。
                try Self.validateArchive(archiveURL, release: release)
                if !isZIP {
                    await MainActor.run {
                        if NSWorkspace.shared.open(archiveURL) { self.state = .available(release) }
                        else {
                            NSWorkspace.shared.activateFileViewerSelecting([archiveURL])
                            self.state = .failed("未能打开安装包，已在访达中定位。")
                        }
                    }
                    return
                }
                guard currentAppURL.pathExtension == "app", Bundle.main.bundleIdentifier == "com.tiwei.puar",
                      files.isWritableFile(atPath: currentAppURL.deletingLastPathComponent().path) else {
                    await MainActor.run {
                        NSWorkspace.shared.activateFileViewerSelecting([archiveURL])
                        self.state = .failed("当前运行位置不支持原地替换，已在访达中定位更新包，请手动解压并拖入「应用程序」。")
                    }
                    return
                }

                try files.createDirectory(at: tempRoot, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                let payload = tempRoot.appendingPathComponent("Payload", isDirectory: true)
                let unzip = Process()
                unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                unzip.arguments = ["-xk", archiveURL.path, payload.path]
                unzip.standardInput = FileHandle.nullDevice
                unzip.standardOutput = FileHandle.nullDevice
                unzip.standardError = FileHandle.nullDevice
                try unzip.run()
                unzip.waitUntilExit()
                guard unzip.terminationStatus == 0 else { throw UpdateIssue("解压更新包失败，请重新下载。") }
                let newAppURL = payload.appendingPathComponent("Puar.app", isDirectory: true)
                try Self.validateBundle(at: newAppURL, currentApp: currentAppURL, release: release)

                let pid = ProcessInfo.processInfo.processIdentifier
                let scriptURL = tempRoot.appendingPathComponent("apply_update.sh")
                let script = Self.buildInstallScript(
                    pid: pid,
                    currentAppPath: currentAppURL.path,
                    newAppPath: newAppURL.path,
                    tempRootPath: tempRoot.path,
                    archivePath: archiveURL.path,
                    logPath: updaterLogURL.path
                )
                try script.write(to: scriptURL, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

                // 切回主线程通过 GCD 触发退出，绝不在 MainActor Task 内部同步调用 NSApp.terminate，
                // 防止 .terminateLater 异步清理任务与 MainActor 串行执行器互锁导致整个应用假死。
                DispatchQueue.main.async {
                    self.requestInstallation(PendingInstallation(release: release, archiveURL: archiveURL,
                        tempRoot: tempRoot, scriptURL: scriptURL))
                }
            } catch {
                try? files.removeItem(at: tempRoot)
                try? files.removeItem(at: archiveURL)
                await MainActor.run {
                    self.retryAction = .download(release)
                    self.state = .failed("准备安装更新失败：\(error.localizedDescription)")
                }
            }
        }
    }

    nonisolated static func validateBundleInfo(_ info: [String: Any], release: AppReleaseInfo) throws {
        guard info["CFBundleIdentifier"] as? String == "com.tiwei.puar",
              info["CFBundleExecutable"] as? String == "Puar",
              info["CFBundlePackageType"] as? String == "APPL" else {
            throw UpdateIssue("安装包与当前应用不匹配。")
        }
        // 预发布包的 CFBundleShortVersionString 通常只写数字版本。
        guard let version = info["CFBundleShortVersionString"] as? String,
              let actual = SemanticVersion(version), let expected = SemanticVersion(release.version),
              actual == expected || (release.isPrerelease && actual.prerelease.isEmpty
                && actual.major == expected.major && actual.minor == expected.minor && actual.patch == expected.patch) else {
            throw UpdateIssue("安装包版本与发行页不符。")
        }
        if let minimum = info["LSMinimumSystemVersion"] as? String, let required = SemanticVersion(minimum),
           !ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(
            majorVersion: required.major, minorVersion: required.minor, patchVersion: required.patch)) {
            throw UpdateIssue("此版本需要 macOS \(minimum) 或更高版本。")
        }
    }

    private nonisolated static func validateBundle(at app: URL, currentApp: URL, release: AppReleaseInfo) throws {
        let infoURL = app.appendingPathComponent("Contents/Info.plist")
        let executable = app.appendingPathComponent("Contents/MacOS/Puar")
        let root = app.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent("Puar.app")
        guard app.resolvingSymlinksInPath().path == root.path,
              infoURL.resolvingSymlinksInPath().path == root.appendingPathComponent("Contents/Info.plist").path,
              executable.resolvingSymlinksInPath().path == root.appendingPathComponent("Contents/MacOS/Puar").path,
              FileManager.default.isExecutableFile(atPath: executable.path),
              let data = try? Data(contentsOf: infoURL),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw UpdateIssue("更新包内未找到完整的 Puar.app。")
        }
        try validateBundleInfo(info, release: release)
        var current, candidate: SecStaticCode?
        var signing: CFDictionary?
        guard SecStaticCodeCreateWithPath(currentApp as CFURL, [], &current) == errSecSuccess, let current,
              SecCodeCopySigningInformation(current, SecCSFlags(rawValue: kSecCSSigningInformation), &signing) == errSecSuccess,
              let identity = signing as? [String: Any],
              SecStaticCodeCreateWithPath(app as CFURL, [], &candidate) == errSecSuccess, let candidate else {
            throw UpdateIssue("无法读取应用签名。")
        }
        // 本机使用开发者签名时，新版也必须由同一个 Apple 开发团队签名。
        var rule = #"identifier "com.tiwei.puar""#
        if let team = identity[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty {
            rule += " and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        }
        var requirement: SecRequirement?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCheckValidity(candidate, flags, requirement) == errSecSuccess else {
            throw UpdateIssue("应用签名无效或开发团队不匹配。")
        }
    }

    /// 由应用统一确认所有未保存内容，避免同一份草稿弹出两次提示。
    func requestInstallation(_ installation: PendingInstallation, terminate: @MainActor () -> Void = { NSApp.terminate(nil) }) {
        guard pendingInstallation == nil else { return }
        pendingInstallation = installation
        state = .installing("正在等待当前任务保存并退出…")
        terminate()
    }

    func cancelPendingInstallation() {
        guard let pending = pendingInstallation else { return }
        pendingInstallation = nil
        state = .readyToInstall(release: pending.release, downloadedFile: pending.archiveURL)
        Self.discardStage(pending.tempRoot)
    }

    private nonisolated static func discardStage(_ url: URL) {
        Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: url) }
    }

    /// 应用代理在确认退出且录制收尾完成后调用，普通退出无需安装。
    @discardableResult
    func commitPendingInstallation(launch: (URL) throws -> Void = AppUpdater.launchInstaller) -> Bool {
        guard let pending = pendingInstallation else { return true }
        pendingInstallation = nil
        do {
            try launch(pending.scriptURL)
            state = .installing("正在重启并安装更新…")
            AppLog.info("Updater", "已启动安装脚本并准备重启升级", metadata: ["version": pending.release.tagName], sync: true)
            return true
        } catch {
            Self.discardStage(pending.tempRoot)
            retryAction = .install(pending.release, pending.archiveURL)
            state = .failed("未能启动安装程序，当前版本未更改。\(error.localizedDescription)")
            return false
        }
    }

    nonisolated static func launchInstaller(_ scriptURL: URL) throws {
        let runner = Process()
        runner.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        runner.arguments = ["/bin/bash", scriptURL.path]
        runner.standardInput = FileHandle.nullDevice
        runner.standardOutput = FileHandle.nullDevice
        runner.standardError = FileHandle.nullDevice
        try runner.run()
    }

    /// 生成具备等待超时、访达扩展重注册、原子回滚与日志记录的替换脚本。
    nonisolated static func buildInstallScript(pid: Int32, currentAppPath: String, newAppPath: String,
                                               tempRootPath: String, archivePath: String, logPath: String) -> String {
        // 保留空格、单引号及 $() 等合法文件名，避免将路径交给 shell 二次解释。
        func quote(_ value: String) -> String {
            "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        return """
        #!/bin/bash
        set -euo pipefail
        umask 077
        exec >>\(quote(logPath)) 2>&1 || exec >/dev/null 2>&1
        DESTINATION=\(quote(currentAppPath))
        NEW_APP=\(quote(newAppPath))
        STAGE=\(quote(tempRootPath))
        ARCHIVE=\(quote(archivePath))
        WORK_DIR=""
        BACKUP_APP=""
        cleanup() {
            # 恢复失败时保留旧版和日志中的路径，绝不误删仅存的备份。
            if [ -n "$WORK_DIR" ] && [ ! -e "$BACKUP_APP" ]; then
                /bin/rm -rf "$WORK_DIR" || true
            fi
            /bin/rm -rf "$STAGE" "$ARCHIVE" || true
        }
        trap cleanup EXIT
        reopen_previous() {
            /usr/bin/open -n "$DESTINATION" --args \(rollbackArgument) || true
            exit 1
        }
        echo "[$(date '+%Y-%m-%d %H:%M:%S')] 开始应用更新 pid=\(pid)"
        waited=0
        while kill -0 \(pid) 2>/dev/null; do
            sleep 0.2
            waited=$((waited + 1))
            if [ "$waited" -ge 100 ]; then
                echo "等待旧进程退出超时，放弃本次替换"
                exit 1
            fi
        done

        # 先在安装位置旁完整复制并校验，磁盘空间不足时不影响原应用与扩展。
        if ! WORK_DIR=$(/usr/bin/mktemp -d "$(/usr/bin/dirname "$DESTINATION")/.puar-update.XXXXXXXX"); then
            echo "无法建立更新目录，保留当前版本"
            reopen_previous
        fi
        APP_PATH="$WORK_DIR/Puar.app"
        BACKUP_APP="$WORK_DIR/previous-backup.app"
        if ! /usr/bin/ditto "$NEW_APP" "$APP_PATH" || ! /usr/bin/codesign --verify --deep --strict "$APP_PATH"; then
            echo "复制或校验新版应用失败，保留当前版本"
            reopen_previous
        fi

        LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        FINDER_PLUGIN_ID="com.tiwei.puar.finder"
        PLUGIN="$DESTINATION/Contents/PlugIns/PuarFinder.appex"
        FINDER_WAS_ENABLED=0
        if /usr/bin/pluginkit -m -i "$FINDER_PLUGIN_ID" 2>/dev/null | /usr/bin/grep -q '^+'; then
            FINDER_WAS_ENABLED=1
        fi
        unregister_app() {
            if [ -d "$PLUGIN" ]; then
                /usr/bin/pluginkit -e ignore -i "$FINDER_PLUGIN_ID" >/dev/null 2>&1 || true
                /usr/bin/pkill -x PuarFinder >/dev/null 2>&1 || true
                /usr/bin/pluginkit -r "$PLUGIN" >/dev/null 2>&1 || true
            fi
            [ -x "$LSREGISTER" ] && "$LSREGISTER" -u "$DESTINATION" >/dev/null 2>&1 || true
        }
        register_app() {
            [ -x "$LSREGISTER" ] && "$LSREGISTER" -f "$DESTINATION" >/dev/null 2>&1 || true
            if [ -d "$PLUGIN" ]; then
                /usr/bin/pluginkit -a "$PLUGIN" >/dev/null 2>&1 || true
                if [ "$FINDER_WAS_ENABLED" -eq 1 ]; then
                    /usr/bin/pluginkit -e use -i "$FINDER_PLUGIN_ID" >/dev/null 2>&1 || true
                fi
            fi
        }
        rollback() {
            echo "更新失败，正在恢复旧版，备份位置：$BACKUP_APP"
            if [ -e "$DESTINATION" ]; then
                unregister_app
                /bin/mv "$DESTINATION" "$WORK_DIR/failed.app" || exit 1
            fi
            /bin/mv "$BACKUP_APP" "$DESTINATION" || exit 1
            register_app
            reopen_previous
        }

        unregister_app
        if ! /bin/mv "$DESTINATION" "$BACKUP_APP"; then
            echo "无法备份当前应用，取消更新"
            register_app
            reopen_previous
        fi
        /bin/mv "$APP_PATH" "$DESTINATION" || rollback
        register_app
        /usr/bin/open -n "$DESTINATION" || rollback
        /bin/rm -rf "$BACKUP_APP"
        echo "[$(date '+%Y-%m-%d %H:%M:%S')] 已完成更新并请求启动新版"
        """
    }

    /// 比较候选版本是否高于当前版本。
    nonisolated static func isVersionNewer(_ candidate: String, than current: String) -> Bool {
        guard let next = SemanticVersion(candidate), let cur = SemanticVersion(current) else {
            return false
        }
        return next > cur
    }

    /// 从 GitHub Releases JSON 列表中挑选符合条件的最新版本与 macOS 资产包。
    nonisolated static func selectLatestRelease(from data: Data, includePrerelease: Bool) -> AppReleaseInfo? {
        try? checkedRelease(from: data, includePrerelease: includePrerelease)
    }

    private nonisolated static func checkedRelease(from data: Data, includePrerelease: Bool) throws -> AppReleaseInfo? {
        guard let rawList = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw UpdateIssue("无法读取 GitHub 版本列表，请稍后重试。")
        }
        var best: (SemanticVersion, AppReleaseInfo)?
        var recognized = rawList.isEmpty
        for item in rawList {
            if item["draft"] as? Bool == true { recognized = true; continue }
            guard let tag = item["tag_name"] as? String, let parsed = SemanticVersion(tag),
                  let html = item["html_url"] as? String,
                  let htmlURL = releaseURL(html, path: "tag/\(tag)") else { continue }
            recognized = true
            let isPre = item["prerelease"] as? Bool == true || !parsed.prerelease.isEmpty
            if isPre && !includePrerelease { continue }
            if let best, parsed <= best.0 { continue }
            let assets = item["assets"] as? [[String: Any]] ?? []
            let asset = pickMacOSAsset(from: assets, tag: tag)
            let title = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let info = AppReleaseInfo(
                tagName: tag,
                version: tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag,
                title: title.isEmpty ? tag : title,
                notes: (item["body"] as? String) ?? "",
                htmlURL: htmlURL,
                publishedAt: (item["published_at"] as? String) ?? "",
                isPrerelease: isPre,
                assetName: asset?.name,
                assetURL: asset?.url,
                assetSize: asset?.size ?? 0,
                assetDigest: asset?.digest
            )
            best = (parsed, info)
        }
        guard recognized else { throw UpdateIssue("无法识别 GitHub 返回的版本信息，请稍后重试。") }
        return best?.1
    }

    private nonisolated static func releaseURL(_ raw: String, path: String) -> URL? {
        guard let url = URL(string: raw), url.scheme == "https", url.host == "github.com",
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              url.path(percentEncoded: false) == "/\(repositorySlug)/releases/\(path)" else { return nil }
        return url
    }

    private struct Asset {
        let name: String
        let url: URL
        let size: Int64
        let digest: String?
    }

    private nonisolated static func pickMacOSAsset(from assets: [[String: Any]], tag: String) -> Asset? {
        var diskImage: Asset?
        for entry in assets {
            guard let name = entry["name"] as? String,
                  let rawURL = entry["browser_download_url"] as? String,
                  let url = releaseURL(rawURL, path: "download/\(tag)/\(name)"),
                  !name.contains("/"), !name.contains("\\"),
                  (entry["state"] as? String ?? "uploaded") == "uploaded" else { continue }
            let lower = name.lowercased()
            let stem = (lower as NSString).deletingPathExtension
            guard stem == "puar" || stem.hasPrefix("puar-macos") || stem.hasPrefix("puar_macos")
                    || (stem.hasPrefix("puar-") && SemanticVersion(String(stem.dropFirst(5))) != nil),
                  !["source", "源码", "dsym", "symbols", "debug"].contains(where: lower.contains) else { continue }
            #if arch(arm64)
            let isForeignArch = (lower.contains("x86_64") || lower.contains("x86") || lower.contains("amd64") || lower.contains("intel")) && !lower.contains("arm64")
            if isForeignArch { continue }
            #elseif arch(x86_64)
            let isForeignArch = (lower.contains("arm64") || lower.contains("aarch64")) && !lower.contains("x86_64") && !lower.contains("x86") && !lower.contains("amd64") && !lower.contains("intel")
            if isForeignArch { continue }
            #endif
            let size = (entry["size"] as? NSNumber)?.int64Value ?? 0
            guard size >= 0 else { continue }
            let asset = Asset(name: name, url: url, size: size, digest: entry["digest"] as? String)
            if lower.hasSuffix(".zip") { return asset }
            if lower.hasSuffix(".dmg"), diskImage == nil { diskImage = asset }
        }
        return diskImage
    }

    /// 下载代理回调返回后系统会删除原文件。拿到独立副本后，在后台分块校验。
    func completeDownload(task: URLSessionDownloadTask, response: URLResponse?, file: URL) async {
        guard task === downloadTask, let release = activeDownloadRelease else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        do {
            guard let http = response as? HTTPURLResponse, http.url?.scheme == "https" else {
                throw UpdateIssue("无法验证下载来源，请重新下载。")
            }
            guard http.statusCode == 200 else { throw UpdateIssue("下载更新失败（HTTP \(http.statusCode)）。") }
            try await Task.detached(priority: .userInitiated) {
                try Self.validateArchive(file, release: release, expectedLength: http.expectedContentLength)
            }.value
            guard task === downloadTask else {
                try? FileManager.default.removeItem(at: file)
                return
            }
            endDownload()
            state = .readyToInstall(release: release, downloadedFile: file)
        } catch {
            try? FileManager.default.removeItem(at: file)
            failDownload(task, message: error.localizedDescription)
        }
    }

    nonisolated static func validateArchive(_ file: URL, release: AppReleaseInfo, expectedLength: Int64 = -1) throws {
        let attrs = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attrs.isRegularFile == true, attrs.isSymbolicLink != true, let size = attrs.fileSize, size > 0,
              release.assetSize <= 0 || size == release.assetSize,
              expectedLength <= 0 || size == expectedLength else {
            throw UpdateIssue("更新包大小与下载信息不符，请重新下载。")
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let ext = file.pathExtension.lowercased()
        guard ext == release.assetURL?.pathExtension.lowercased(), ext == "zip" || ext == "dmg" else {
            throw UpdateIssue("不支持此更新包格式。")
        }
        if ext == "dmg", size >= 512 { try handle.seek(toOffset: UInt64(size - 512)) }
        let signature = ext == "zip" ? Data([0x50, 0x4b, 0x03, 0x04]) : Data("koly".utf8)
        guard (ext == "zip" || size >= 512), try handle.read(upToCount: 4) == signature else {
            throw UpdateIssue("下载内容不是有效的安装包，请重新下载。")
        }
        // 旧版 GitHub 资产可能没有 digest，提供了就必须完整匹配。
        guard let digest = release.assetDigest else { return }
        try handle.seek(toOffset: 0)
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            hash.update(data: chunk)
        }
        let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard "sha256:" + actual == digest.lowercased() else {
            throw UpdateIssue("更新包校验未通过，请重新下载。")
        }
    }
}

extension AppUpdater: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                                totalBytesExpectedToWrite: Int64) {
        Task { @MainActor in
            guard downloadTask === self.downloadTask, let release = self.activeDownloadRelease,
                  case .downloading(_, _, let received, _) = self.state, totalBytesWritten > received else { return }
            let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : release.assetSize
            // 菜单栏和侧边栏也观察此状态。保留首尾进度，避免每个网络分块都触发重绘。
            let now = ProcessInfo.processInfo.systemUptime
            guard received == 0 || (total > 0 && totalBytesWritten >= total) || now - self.lastProgressUpdate >= 0.1 else { return }
            self.lastProgressUpdate = now
            let progress = total > 0 ? min(1, max(0, Double(totalBytesWritten) / Double(total))) : 0
            self.state = .downloading(release: release, progress: progress, receivedBytes: totalBytesWritten, totalBytes: total)
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        let ext = downloadTask.originalRequest?.url?.pathExtension.lowercased() == "dmg" ? "dmg" : "zip"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Puar-\(UUID().uuidString).\(ext)")
        do {
            try FileManager.default.moveItem(at: location, to: file)
            Task { @MainActor in
                await self.completeDownload(task: downloadTask, response: downloadTask.response, file: file)
            }
        } catch {
            Task { @MainActor in
                self.failDownload(downloadTask, message: "保存更新包失败：\(error.localizedDescription)")
            }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        Task { @MainActor in
            self.failDownload(task, message: "下载更新失败：\(error.localizedDescription)")
        }
    }
}
