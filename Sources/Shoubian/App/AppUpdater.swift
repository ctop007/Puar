import AppKit
import Foundation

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
        // 去除构建元数据（+ 之后的部分）。
        if let plusIndex = cleaned.firstIndex(of: "+") {
            cleaned = String(cleaned[..<plusIndex])
        }
        let mainAndPre = cleaned.split(separator: "-", maxSplits: 1)
        guard let corePart = mainAndPre.first else { return nil }
        let numbers = corePart.split(separator: ".").compactMap { Int($0) }
        guard !numbers.isEmpty, numbers.count <= 3 else { return nil }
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
            if let lNum = Int(left), let rNum = Int(right) {
                return lNum < rNum
            }
            if Int(left) != nil { return true }
            if Int(right) != nil { return false }
            return left.localizedStandardCompare(right) == .orderedAscending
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
}

/// 软件内检查更新与一键升级控制器（对接 GitHub Releases API）。
@MainActor
final class AppUpdater: NSObject, ObservableObject {
    static let shared = AppUpdater()
    static let repositorySlug = "ctop007/Puar"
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
        didSet { UserDefaults.standard.set(includePrerelease, forKey: "updater.includePrerelease") }
    }
    @Published var autoCheckEnabled: Bool {
        didSet { UserDefaults.standard.set(autoCheckEnabled, forKey: "updater.autoCheck") }
    }

    var availableRelease: AppReleaseInfo? {
        switch state {
        case .available(let info), .downloading(let info, _, _, _), .readyToInstall(let info, _):
            return info
        default:
            return nil
        }
    }

    private var downloadSession: URLSession?
    private var downloadTask: URLSessionDownloadTask?
    private var activeDownloadRelease: AppReleaseInfo?

    override init() {
        let defaults = UserDefaults.standard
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
    }

    /// 应用启动后静默检查一次更新（测试环境自动跳过，且遵守 12 小时冷却间隔）。
    func checkSilentlyIfNeeded() {
        guard autoCheckEnabled else { return }
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        let lastCheck = UserDefaults.standard.double(forKey: "updater.lastCheckTimestamp")
        let now = Date().timeIntervalSince1970
        guard now - lastCheck >= 12 * 3600 else { return }
        Task {
            try? await Task.sleep(for: .seconds(6))
            await checkForUpdates(silent: true)
        }
    }

    /// 从 GitHub Releases 检查最新版本。
    func checkForUpdates(silent: Bool = false) async {
        if case .checking = state { return }
        if case .downloading = state { return }
        if !silent {
            state = .checking
        }
        let currentVersion = SettingsDiagnostics.appVersion
        do {
            var request = URLRequest(url: Self.releasesAPIURL, timeoutInterval: 15)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Puar/\(currentVersion)", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                if !silent { state = .failed("无法解析更新服务器响应。") }
                return
            }
            guard (200..<300).contains(http.statusCode) else {
                if !silent {
                    let message = http.statusCode == 403 ? "GitHub 接口请求过于频繁，请稍后再试。" : "检查更新失败（HTTP \(http.statusCode)）。"
                    state = .failed(message)
                }
                return
            }

            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "updater.lastCheckTimestamp")
            let selected = Self.selectLatestRelease(from: data, includePrerelease: includePrerelease)
            guard let candidate = selected else {
                if !silent { state = .upToDate(current: currentVersion) }
                return
            }
            if Self.isVersionNewer(candidate.version, than: currentVersion) {
                state = .available(candidate)
                AppLog.info("Updater", "发现新版本", metadata: ["current": currentVersion, "latest": candidate.tagName])
            } else if !silent {
                state = .upToDate(current: currentVersion)
            }
        } catch {
            if !silent {
                state = .failed("无法连接 GitHub 检查更新：\(error.localizedDescription)")
            }
        }
    }

    /// 开始下载指定版本的 macOS 安装包。
    func startDownload(release: AppReleaseInfo) {
        guard let url = release.assetURL else {
            NSWorkspace.shared.open(release.htmlURL)
            return
        }
        cancelDownload()
        activeDownloadRelease = release
        state = .downloading(release: release, progress: 0, receivedBytes: 0, totalBytes: release.assetSize)

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 600
        let session = URLSession(configuration: config, delegate: self, delegateQueue: .main)
        downloadSession = session
        var request = URLRequest(url: url)
        request.setValue("Puar/\(SettingsDiagnostics.appVersion)", forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: request)
        downloadTask = task
        task.resume()
    }

    /// 取消进行中的更新包下载。
    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        downloadSession?.invalidateAndCancel()
        downloadSession = nil
        if let release = activeDownloadRelease {
            activeDownloadRelease = nil
            state = .available(release)
        }
    }

    /// 对已下载的 macOS ZIP 安装包执行校验、替换并重启应用；若为 DMG 或路径只读则交由访达打开。
    func installDownloadedUpdate() {
        guard case .readyToInstall(let release, let archiveURL) = state else { return }
        let ext = archiveURL.pathExtension.lowercased()
        if ext != "zip" {
            NSWorkspace.shared.open(archiveURL)
            state = .available(release)
            return
        }

        let currentAppURL = Bundle.main.bundleURL
        guard currentAppURL.pathExtension == "app",
              FileManager.default.isWritableFile(atPath: currentAppURL.deletingLastPathComponent().path) else {
            NSWorkspace.shared.activateFileViewerSelecting([archiveURL])
            state = .failed("当前运行位置不支持原地替换，已在访达中定位更新包，请手动解压并拖入「应用程序」。")
            return
        }

        state = .installing("正在解压并校验新版应用…")
        Task.detached(priority: .userInitiated) {
            let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("puar-update-\(UUID().uuidString)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
                let unzip = Process()
                unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                unzip.arguments = ["-xk", archiveURL.path, tempRoot.path]
                try unzip.run()
                unzip.waitUntilExit()
                guard unzip.terminationStatus == 0 else {
                    throw NSError(domain: "AppUpdater", code: 1, userInfo: [NSLocalizedDescriptionKey: "解压更新包失败"])
                }

                let contents = try FileManager.default.contentsOfDirectory(at: tempRoot, includingPropertiesForKeys: nil)
                guard let newAppURL = contents.first(where: { $0.pathExtension == "app" }) else {
                    throw NSError(domain: "AppUpdater", code: 2, userInfo: [NSLocalizedDescriptionKey: "更新包内未找到 Puar.app"])
                }

                let pid = ProcessInfo.processInfo.processIdentifier
                let scriptURL = tempRoot.appendingPathComponent("apply_update.sh")
                let script = """
                #!/bin/bash
                set -e
                while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
                /bin/rm -rf "\(currentAppURL.path)"
                /usr/bin/ditto "\(newAppURL.path)" "\(currentAppURL.path)"
                /usr/bin/xattr -dr com.apple.quarantine "\(currentAppURL.path)" 2>/dev/null || true
                /usr/bin/open -n "\(currentAppURL.path)"
                /bin/rm -rf "\(tempRoot.path)" "\(archiveURL.path)"
                """
                try script.write(to: scriptURL, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

                let runner = Process()
                runner.executableURL = URL(fileURLWithPath: "/bin/bash")
                runner.arguments = [scriptURL.path]
                try runner.run()

                await MainActor.run {
                    NSApp.terminate(nil)
                }
            } catch {
                try? FileManager.default.removeItem(at: tempRoot)
                await MainActor.run {
                    self.state = .failed("准备安装更新失败：\(error.localizedDescription)")
                }
            }
        }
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
        guard let rawList = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        var best: (SemanticVersion, AppReleaseInfo)?
        for item in rawList {
            if item["draft"] as? Bool == true { continue }
            let isPre = item["prerelease"] as? Bool ?? false
            if isPre && !includePrerelease { continue }
            guard let tag = item["tag_name"] as? String,
                  let parsed = SemanticVersion(tag),
                  let htmlString = item["html_url"] as? String,
                  let htmlURL = URL(string: htmlString) else { continue }

            let assets = item["assets"] as? [[String: Any]] ?? []
            let matchedAsset = pickMacOSAsset(from: assets)
            let versionText = tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag
            let info = AppReleaseInfo(
                tagName: tag,
                version: versionText,
                title: (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    ? (item["name"] as! String) : tag,
                notes: (item["body"] as? String) ?? "",
                htmlURL: htmlURL,
                publishedAt: (item["published_at"] as? String) ?? "",
                isPrerelease: isPre,
                assetName: matchedAsset?.name,
                assetURL: matchedAsset?.url,
                assetSize: matchedAsset?.size ?? 0
            )
            if let currentBest = best {
                if parsed > currentBest.0 {
                    best = (parsed, info)
                }
            } else {
                best = (parsed, info)
            }
        }
        return best?.1
    }

    private nonisolated static func pickMacOSAsset(from assets: [[String: Any]]) -> (name: String, url: URL, size: Int64)? {
        let parsed: [(name: String, lower: String, url: URL, size: Int64)] = assets.compactMap { entry in
            guard let name = entry["name"] as? String,
                  let rawURL = entry["browser_download_url"] as? String,
                  let url = URL(string: rawURL) else { return nil }
            let size = (entry["size"] as? NSNumber)?.int64Value ?? 0
            return (name, name.lowercased(), url, size)
        }
        if let zip = parsed.first(where: { $0.lower.hasSuffix(".zip") && ($0.lower.contains("macos") || $0.lower.contains("puar")) && !$0.lower.contains("source") }) {
            return (zip.name, zip.url, zip.size)
        }
        if let dmg = parsed.first(where: { $0.lower.hasSuffix(".dmg") }) {
            return (dmg.name, dmg.url, dmg.size)
        }
        return nil
    }
}

extension AppUpdater: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                                totalBytesExpectedToWrite: Int64) {
        Task { @MainActor in
            guard let release = self.activeDownloadRelease else { return }
            let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : release.assetSize
            let progress = total > 0 ? min(1, max(0, Double(totalBytesWritten) / Double(total))) : 0
            self.state = .downloading(release: release, progress: progress, receivedBytes: totalBytesWritten, totalBytes: total)
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        let tempCopy = FileManager.default.temporaryDirectory
            .appendingPathComponent("PuarUpdate-\(UUID().uuidString).tmp")
        do {
            try FileManager.default.copyItem(at: location, to: tempCopy)
        } catch {
            Task { @MainActor in
                self.activeDownloadRelease = nil
                self.state = .failed("保存下载的更新包失败：\(error.localizedDescription)")
            }
            return
        }

        Task { @MainActor in
            defer {
                self.downloadTask = nil
                self.downloadSession?.finishTasksAndInvalidate()
                self.downloadSession = nil
            }
            guard let release = self.activeDownloadRelease else {
                try? FileManager.default.removeItem(at: tempCopy)
                return
            }
            self.activeDownloadRelease = nil
            let fileName = release.assetName ?? "Puar-macOS.zip"
            let finalURL = FileManager.default.temporaryDirectory.appendingPathComponent("Puar-\(release.version)-\(fileName)")
            try? FileManager.default.removeItem(at: finalURL)
            do {
                try FileManager.default.moveItem(at: tempCopy, to: finalURL)
                self.state = .readyToInstall(release: release, downloadedFile: finalURL)
            } catch {
                try? FileManager.default.removeItem(at: tempCopy)
                self.state = .failed("整理更新包失败：\(error.localizedDescription)")
            }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        if (error as? URLError)?.code == .cancelled { return }
        Task { @MainActor in
            self.downloadTask = nil
            self.downloadSession?.invalidateAndCancel()
            self.downloadSession = nil
            self.activeDownloadRelease = nil
            self.state = .failed("下载更新失败：\(error.localizedDescription)")
        }
    }
}
