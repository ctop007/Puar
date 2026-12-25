import AppKit
import Combine
import Foundation
import XCTest
@testable import Shoubian

/// 只用临时文件、挂起的下载任务和模拟响应，不联网、不执行安装脚本。
@MainActor
final class AppUpdaterReliabilityTests: XCTestCase {
    private let bytes = Data([0x50, 0x4b, 0x03, 0x04]) + Data("puar".utf8)
    private let digest = "sha256:ecdeb0f897e137a0c7fb8efed28d312d5ca3cab642f8d181951abfe9884109f8"
    private let base = "https://github.com/ctop007/Puar/releases"

    private func defaults() throws -> UserDefaults {
        let domain = "puar.updater.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        addTeardownBlock { defaults.removePersistentDomain(forName: domain) }
        return defaults
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func response(_ status: Int = 200) throws -> HTTPURLResponse {
        try XCTUnwrap(HTTPURLResponse(url: AppUpdater.releasesAPIURL, statusCode: status, httpVersion: nil, headerFields: nil))
    }

    private func releaseJSON(_ tag: String = "v99.0.0", assets: [[String: Any]]? = nil) throws -> Data {
        let name = "Puar-macOS.zip"
        let downloads: [[String: Any]] = assets ?? [
            ["name": name, "size": bytes.count, "digest": digest, "browser_download_url": "\(base)/download/\(tag)/\(name)"]
        ]
        return try JSONSerialization.data(withJSONObject: [
            ["tag_name": tag, "prerelease": false, "html_url": "\(base)/tag/\(tag)", "assets": downloads]
        ])
    }

    private func release(_ tag: String = "v99.0.0") throws -> AppReleaseInfo {
        try XCTUnwrap(AppUpdater.selectLatestRelease(from: releaseJSON(tag), includePrerelease: true))
    }

    func testInvalidAndUnrelatedVersionsDoNotOfferUpdates() throws {
        for tag in ["", "v", "2..0", "02.0", "2.", ".2", "2.stable.0", "2.0.0-", "2.0-a..b", "2.0-01",
                    "2.0+meta+", "2.0+", "2.0.0.1", "PuarDrop.99.0", "3.0-beta/2"] {
            XCTAssertNil(SemanticVersion(tag), tag)
        }
        XCTAssertTrue(AppUpdater.isVersionNewer("v2.0-rc.100000000000000000000", than: "2.0-rc.99999999999999999999"))
        XCTAssertTrue(AppUpdater.isVersionNewer("2.0-beta2", than: "2.0-beta10"))
        XCTAssertEqual(SemanticVersion("V2.0.0+build.1"), SemanticVersion("2.0"))
        let beta = try releaseJSON("v99.0.1-beta.4")
        XCTAssertNil(AppUpdater.selectLatestRelease(from: beta, includePrerelease: false))
        XCTAssertEqual(AppUpdater.selectLatestRelease(from: beta, includePrerelease: true)?.isPrerelease, true)
    }

    func testSelectsOnlyOfficialMatchingMacAssetAndPreservesDigest() throws {
        let names = ["Puar-源码.zip", "PuarDrop-macOS.zip", "Puar-macOS-debug.zip", "Puar-macOS.dmg", "Puar-macOS.zip"]
        var assets: [[String: Any]] = names.map {
            ["name": $0, "browser_download_url": "\(base)/download/v99.0.0/\($0)", "digest": digest]
        }
        let url = "\(base)/download/v99.0.0/Puar.zip"
        for invalid in [url.replacingOccurrences(of: "https:", with: "http:"), url + "?other",
                        url.replacingOccurrences(of: "Puar/releases", with: "Other/releases"),
                        url.replacingOccurrences(of: "v99.0.0", with: "v1.0.0"), "file:///tmp/Puar.zip"] {
            assets.insert(["name": "Puar.zip", "browser_download_url": invalid], at: 0)
        }
        func selected() throws -> AppReleaseInfo {
            try XCTUnwrap(AppUpdater.selectLatestRelease(from: releaseJSON(assets: assets), includePrerelease: false))
        }
        XCTAssertEqual(try selected().assetName, "Puar-macOS.zip")
        XCTAssertEqual(try selected().assetDigest, digest)
        assets.removeLast()
        XCTAssertEqual(try selected().assetName, "Puar-macOS.dmg")
        assets.removeLast()
        XCTAssertNil(try selected().assetURL)
    }

    func testBadResponseIsRetryableAndDoesNotStartCooldown() async throws {
        let defaults = try defaults()
        let ok = try response()
        var replies = [Data("<html>proxy</html>".utf8), Data("[{}]".utf8), Data("[]".utf8)]
        let updater = AppUpdater(defaults: defaults, fetchReleases: { _ in (replies.removeFirst(), ok) })
        await updater.checkForUpdates()
        guard case .failed = updater.state else { return XCTFail("错误页面不应显示为最新版本") }
        await updater.retry()
        guard case .failed = updater.state else { return XCTFail("无法识别的版本列表应提示重试") }
        XCTAssertNil(defaults.object(forKey: "updater.lastCheckTimestamp"))
        await updater.retry()
        XCTAssertEqual(updater.state, .upToDate(current: SettingsDiagnostics.appVersion))
        XCTAssertGreaterThan(defaults.double(forKey: "updater.lastCheckTimestamp"), 0)
        updater.includePrerelease = false
        XCTAssertEqual(updater.state, .idle)
        XCTAssertNil(defaults.object(forKey: "updater.lastCheckTimestamp"))
    }

    func testManualCheckWinsOverLateSilentCheck() async throws {
        let old = try releaseJSON("v98.0.0")
        let latest = try releaseJSON()
        let ok = try response()
        let started = expectation(description: "静默检查已挂起")
        var pending: CheckedContinuation<Void, Never>?
        var calls = 0
        let updater = AppUpdater(defaults: try defaults(), fetchReleases: { _ in
            calls += 1
            if calls == 1 {
                await withCheckedContinuation { pending = $0; started.fulfill() }
                return (old, ok)
            }
            return (latest, ok)
        })
        let silent = Task { await updater.checkForUpdates(silent: true) }
        await fulfillment(of: [started], timeout: 2)
        await updater.checkForUpdates()
        pending?.resume()
        await silent.value
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(updater.state, .available(try release()))
    }

    func testOptingOutDuringSilentCheckDoesNotPublishLateResult() async throws {
        let data = try releaseJSON()
        let ok = try response()
        let started = expectation(description: "等待模拟响应")
        var pending: CheckedContinuation<Void, Never>?
        let defaults = try defaults()
        let updater = AppUpdater(defaults: defaults, fetchReleases: { _ in
            await withCheckedContinuation { pending = $0; started.fulfill() }
            return (data, ok)
        })
        let silent = Task { await updater.checkForUpdates(silent: true) }
        await fulfillment(of: [started], timeout: 2)
        updater.autoCheckEnabled = false
        pending?.resume()
        await silent.value
        XCTAssertEqual(updater.state, .idle)
        XCTAssertNil(defaults.object(forKey: "updater.lastCheckTimestamp"))
    }

    func testCancelledDownloadCannotFinishOrFailItsReplacement() async throws {
        var tasks: [URLSessionDownloadTask] = []
        defer { tasks.forEach { $0.cancel() } }
        let updater = AppUpdater(defaults: try defaults(), fetchReleases: { _ in
            XCTFail("已有下载时不应发起新检查")
            throw URLError(.cancelled)
        }, resumeDownload: { tasks.append($0) })
        let release = try release()
        updater.startDownload(release: release)
        let old = try XCTUnwrap(tasks.last)
        updater.cancelDownload()
        XCTAssertEqual(updater.state, .available(release))
        updater.startDownload(release: release)
        updater.startDownload(release: release)
        XCTAssertEqual(tasks.count, 2)
        let current = try XCTUnwrap(tasks.last)
        let folder = try temporaryDirectory()
        let stale = folder.appendingPathComponent("old.zip")
        try bytes.write(to: stale)
        updater.urlSession(.shared, task: old, didCompleteWithError: URLError(.timedOut))
        updater.urlSession(.shared, downloadTask: old, didWriteData: 8, totalBytesWritten: 8, totalBytesExpectedToWrite: 8)
        await updater.completeDownload(task: old, response: try response(), file: stale)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path))
        await updater.checkForUpdates()
        await Task.yield()
        XCTAssertEqual(updater.state, .downloading(release: release, progress: 0, receivedBytes: 0, totalBytes: 8))
        let valid = folder.appendingPathComponent("new.zip")
        try bytes.write(to: valid)
        await updater.completeDownload(task: current, response: try response(), file: valid)
        await updater.checkForUpdates()
        XCTAssertEqual(updater.state, .readyToInstall(release: release, downloadedFile: valid))
        XCTAssertEqual(try Data(contentsOf: valid), bytes)
    }

    func testHTTPFailureAndChecksumMismatchRetryDownloadDirectly() async throws {
        let release = try release()
        let folder = try temporaryDirectory()
        var tasks: [URLSessionDownloadTask] = []
        defer { tasks.forEach { $0.cancel() } }
        let updater = AppUpdater(defaults: try defaults(), fetchReleases: { _ in
            XCTFail("下载重试不应重新检查版本")
            throw URLError(.cancelled)
        }, resumeDownload: { tasks.append($0) })
        updater.startDownload(release: release)
        for (status, payload) in [(404, bytes), (200, Data(bytes.dropLast() + [1])), (200, Data(bytes.prefix(4)))] {
            let file = folder.appendingPathComponent("test.zip")
            try payload.write(to: file)
            await updater.completeDownload(task: try XCTUnwrap(tasks.last), response: try response(status), file: file)
            guard case .failed(let message) = updater.state else { return XCTFail("异常内容不应进入安装状态") }
            if status == 404 { XCTAssertTrue(message.contains("404")) }
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            await updater.retry()
        }
        XCTAssertEqual(tasks.count, 4)
        updater.cancelDownload()
        XCTAssertEqual(updater.state, .available(release))
    }

    func testProgressUsesAssetSizeAndNetworkFailureCanResumeWithNewTask() async throws {
        let release = try release()
        var tasks: [URLSessionDownloadTask] = []
        defer { tasks.forEach { $0.cancel() } }
        let updater = AppUpdater(defaults: try defaults(), resumeDownload: { tasks.append($0) })
        updater.startDownload(release: release)
        let task = try XCTUnwrap(tasks.last)
        let first = expectation(description: "收到第一个分块")
        let last = expectation(description: "收到最后一个分块")
        let failed = expectation(description: "网络中断")
        let observation = updater.$state.sink { state in
            switch state {
            case .downloading(_, 0.25, 2, 8): first.fulfill()
            case .downloading(_, 1, 8, 8): last.fulfill()
            case .failed: failed.fulfill()
            default: break
            }
        }
        defer { observation.cancel() }
        updater.urlSession(.shared, downloadTask: task, didWriteData: 2, totalBytesWritten: 2, totalBytesExpectedToWrite: -1)
        await fulfillment(of: [first], timeout: 2)
        updater.urlSession(.shared, downloadTask: task, didWriteData: 6, totalBytesWritten: 8, totalBytesExpectedToWrite: 8)
        await fulfillment(of: [last], timeout: 2)
        updater.urlSession(.shared, task: task, didCompleteWithError: URLError(.networkConnectionLost))
        await fulfillment(of: [failed], timeout: 2)
        await updater.retry()
        XCTAssertEqual(tasks.count, 2)
        XCTAssertFalse(task === tasks.last)
        XCTAssertEqual(updater.state, .downloading(release: release, progress: 0, receivedBytes: 0, totalBytes: 8))
        updater.cancelDownload()
    }

    func testDisablingPrereleasesRemovesBetaAndDiscardsLateCallbacks() async throws {
        let beta = try release("v99.0.0-beta.1")
        var task: URLSessionDownloadTask?
        let updater = AppUpdater(defaults: try defaults(), resumeDownload: { task = $0 })
        updater.startDownload(release: beta)
        updater.includePrerelease = false
        XCTAssertEqual(updater.state, .idle)
        let file = try temporaryDirectory().appendingPathComponent("beta.zip")
        try bytes.write(to: file)
        await updater.completeDownload(task: try XCTUnwrap(task), response: try response(), file: file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(updater.state, .idle)
    }

    func testDisablingPrereleasesAlsoRemovesAlreadyDownloadedBeta() async throws {
        let beta = try release("v99.0.0-beta.1")
        var task: URLSessionDownloadTask?
        defer { task?.cancel() }
        let updater = AppUpdater(defaults: try defaults(), resumeDownload: { task = $0 })
        updater.startDownload(release: beta)
        let file = try temporaryDirectory().appendingPathComponent("beta.zip")
        try bytes.write(to: file)
        await updater.completeDownload(task: try XCTUnwrap(task), response: try response(), file: file)
        XCTAssertEqual(updater.state, .readyToInstall(release: beta, downloadedFile: file))
        updater.includePrerelease = false
        XCTAssertEqual(updater.state, .idle)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testLegacyArchiveWithoutDigestStillRequiresFormatSizeAndRegularFile() throws {
        let dir = try temporaryDirectory()
        let zip = dir.appendingPathComponent("fake.zip")
        var info = try release()
        info.assetDigest = nil
        try Data("<html />".utf8).write(to: zip)
        XCTAssertThrowsError(try AppUpdater.validateArchive(zip, release: info))
        try bytes.write(to: zip)
        XCTAssertNoThrow(try AppUpdater.validateArchive(zip, release: info))
        XCTAssertThrowsError(try AppUpdater.validateArchive(zip, release: info, expectedLength: 9))
        let alias = dir.appendingPathComponent("alias.zip")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: zip)
        XCTAssertThrowsError(try AppUpdater.validateArchive(alias, release: info))
    }

    func testDiskImageChecksUDIFTrailerBeforeOfferingToOpen() throws {
        let name = "Puar-macOS.dmg"
        let json = try releaseJSON(assets: [["name": name, "size": 1024,
                                              "browser_download_url": "\(base)/download/v99.0.0/\(name)"]])
        let info = try XCTUnwrap(AppUpdater.selectLatestRelease(from: json, includePrerelease: false))
        let file = try temporaryDirectory().appendingPathComponent(name)
        var image = Data(repeating: 0, count: 1024)
        try image.write(to: file)
        XCTAssertThrowsError(try AppUpdater.validateArchive(file, release: info))
        image.replaceSubrange(512..<516, with: "koly".utf8)
        try image.write(to: file)
        XCTAssertNoThrow(try AppUpdater.validateArchive(file, release: info))
    }

    func testRollbackIsVisibleUntilExplicitRetry() async throws {
        let ok = try response()
        var checks = 0
        let updater = AppUpdater(defaults: try defaults(), launchArguments: ["Puar", "--puar-update-rolled-back"],
                                 fetchReleases: { _ in checks += 1; return (Data("[]".utf8), ok) })
        await updater.checkForUpdates(silent: true)
        XCTAssertEqual(checks, 0)
        guard case .failed(let message) = updater.state else { return XCTFail("回滚结果应保留到用户重试") }
        XCTAssertTrue(message.contains("原版本"))
        await updater.retry()
        XCTAssertEqual(checks, 1)
        XCTAssertEqual(updater.state, .upToDate(current: SettingsDiagnostics.appVersion))
    }

    func testBundleInfoMatchesTheReleaseAndAllowsNumericBetaVersion() throws {
        let beta = try release("v99.0.0-beta.1")
        let stable = try release()
        var info = ["CFBundleIdentifier": "com.tiwei.puar", "CFBundlePackageType": "APPL",
                    "CFBundleExecutable": "Puar", "CFBundleShortVersionString": "99.0.0"]
        XCTAssertNoThrow(try AppUpdater.validateBundleInfo(info, release: beta))
        XCTAssertNoThrow(try AppUpdater.validateBundleInfo(info, release: stable))
        for (key, value) in [("CFBundleIdentifier", "com.other.app"), ("CFBundleExecutable", "Other"),
                             ("CFBundleShortVersionString", "98.0.0"), ("CFBundleShortVersionString", "99.0.0-beta.2"),
                             ("LSMinimumSystemVersion", "9999.0")] {
            var invalid = info
            invalid[key] = value
            XCTAssertThrowsError(try AppUpdater.validateBundleInfo(invalid, release: beta))
        }
        info["CFBundleShortVersionString"] = "99.0.0-beta.1"
        XCTAssertThrowsError(try AppUpdater.validateBundleInfo(info, release: stable))
    }

    func testCancelQuitRetainsArchiveAndNeverLaunchesInstaller() async throws {
        let release = try release()
        let root = try temporaryDirectory()
        let archive = root.appendingPathComponent("update.zip")
        let stage = root.appendingPathComponent("stage")
        try bytes.write(to: archive)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        let installation = AppUpdater.PendingInstallation(release: release, archiveURL: archive, tempRoot: stage,
                                                          scriptURL: stage.appendingPathComponent("unused"))
        let updater = AppUpdater(defaults: try defaults(), fetchReleases: { _ in
            XCTFail("等待退出时不应重新检查")
            throw URLError(.cancelled)
        })
        var quitRequests = 0
        updater.requestInstallation(installation) { quitRequests += 1 }
        updater.requestInstallation(installation) { quitRequests += 1 }
        await updater.checkForUpdates()
        XCTAssertEqual(quitRequests, 1)
        guard case .installing = updater.state else { return XCTFail("确认退出前应保持安装状态") }
        updater.cancelPendingInstallation()
        XCTAssertTrue(updater.commitPendingInstallation { _ in XCTFail("取消退出后不得启动脚本") })
        XCTAssertEqual(updater.state, .readyToInstall(release: release, downloadedFile: archive))
        XCTAssertEqual(try Data(contentsOf: archive), bytes)
    }

    func testInstallerLaunchFailureCancelsTerminationAndCannotRunTwice() throws {
        let updater = AppUpdater(defaults: try defaults())
        let stage = try temporaryDirectory()
        let installation = AppUpdater.PendingInstallation(release: try release(), archiveURL: stage.appendingPathComponent("archive.zip"),
                                                          tempRoot: stage, scriptURL: stage.appendingPathComponent("unused"))
        updater.requestInstallation(installation) {}
        XCTAssertFalse(updater.commitPendingInstallation { _ in throw CocoaError(.fileNoSuchFile) })
        guard case .failed = updater.state else { return XCTFail("启动失败应允许用户重试") }
        XCTAssertTrue(updater.commitPendingInstallation { _ in XCTFail("安装任务只能提交一次") })
    }

    func testInstallerOnlyCommitsOnceAfterTerminationIsConfirmed() throws {
        let updater = AppUpdater(defaults: try defaults())
        let dir = try temporaryDirectory()
        let url = dir.appendingPathComponent("unused")
        let pending = AppUpdater.PendingInstallation(release: try release(), archiveURL: dir.appendingPathComponent("archive.zip"),
                                                     tempRoot: dir, scriptURL: url)
        var events: [String] = []
        updater.requestInstallation(pending) { events.append("等待退出") }
        XCTAssertEqual(events, ["等待退出"])
        XCTAssertTrue(updater.commitPendingInstallation { script in
            XCTAssertEqual(script, url)
            events.append("已确认")
        })
        XCTAssertTrue(updater.commitPendingInstallation { _ in XCTFail("重复确认不能重复提交") })
        XCTAssertEqual(events, ["等待退出", "已确认"])
    }

    func testInstallerQuotesAllPathsAndPreparesCopyBeforeMovingOriginal() throws {
        let app = "/tmp/用户's folder/$(example) Puar.app"
        let script = AppUpdater.buildInstallScript(pid: 12345, currentAppPath: app, newAppPath: "/tmp/$app/Puar.app",
                                                   tempRootPath: "/tmp/$stage", archivePath: "/tmp/$file.zip", logPath: "/tmp/$log")
        XCTAssertTrue(script.contains("DESTINATION='/tmp/用户'\\''s folder/$(example) Puar.app'"))
        XCTAssertTrue(script.contains("NEW_APP='/tmp/$app/Puar.app'"))
        XCTAssertTrue(script.contains("STAGE='/tmp/$stage'"))
        XCTAssertTrue(script.contains("ARCHIVE='/tmp/$file.zip'"))
        XCTAssertTrue(script.contains("exec >>'/tmp/$log'"))
        let verify = try XCTUnwrap(script.range(of: "codesign --verify --deep --strict"))
        let backup = try XCTUnwrap(script.range(of: "/bin/mv \"$DESTINATION\" \"$BACKUP_APP\""))
        XCTAssertLessThan(verify.lowerBound, backup.lowerBound)
        XCTAssertTrue(script.contains("/usr/bin/open -n \"$DESTINATION\" || rollback"))
        XCTAssertTrue(script.contains("--args --puar-update-rolled-back"))
        XCTAssertTrue(script.contains("/bin/mv \"$BACKUP_APP\" \"$DESTINATION\" || exit 1"))
        XCTAssertFalse(script.contains("rm -rf \"$DESTINATION\""))
    }

    /// 验证用户点击重启更新时优先级高于局域网快传未完成或待发队列，不弹窗阻断并直接提交安装脚本。
    func testUpdateRestartPrioritizesOverPendingLanTransfersAndNeverBlocksUpdate() throws {
        let dir = try temporaryDirectory()
        let transferStore = TransferStore(fileURL: dir.appendingPathComponent("transfer.json"))
        var transferConfig = TransferConfiguration.makeDefault()
        transferConfig.preferredPort = 0
        transferConfig.saveDirectoryPath = dir.path
        transferStore.save(transferConfig)

        let transfer = TransferController(store: transferStore, loopbackOnly: true)
        defer { transfer.shutdown() }
        let sample = dir.appendingPathComponent("待发文件.txt")
        try Data("payload".utf8).write(to: sample)
        XCTAssertEqual(transfer.enqueueOutgoingFiles([sample]), 1)
        XCTAssertTrue(transfer.hasPendingTransfers)

        let organizer = OrganizerController(database: dir.appendingPathComponent("organizer.sqlite"))
        let delegate = AppDelegate(organizer: organizer, transferController: transfer)

        // 普通手动退出时仍保留未完成快传的防误退提醒。
        XCTAssertTrue(delegate.shouldPromptForPendingTransfers(forUpdate: false))

        // 应用更新重启时，即使局域网快传存在待发送文件也不应阻断更新。
        let updater = AppUpdater(defaults: try defaults())
        let scriptURL = dir.appendingPathComponent("apply_update.sh")
        let pending = AppUpdater.PendingInstallation(
            release: try release(),
            archiveURL: dir.appendingPathComponent("archive.zip"),
            tempRoot: dir,
            scriptURL: scriptURL
        )
        XCTAssertFalse(updater.hasPendingInstallation)
        updater.requestInstallation(pending) {}
        XCTAssertTrue(updater.hasPendingInstallation)
        XCTAssertFalse(delegate.shouldPromptForPendingTransfers(forUpdate: updater.hasPendingInstallation))

        var launchedScript: URL?
        let reply = delegate.resolveTermination(
            updater: updater,
            launchInstaller: { launchedScript = $0 },
            replyLater: { _ in XCTFail("未录屏时应同步确认退出并执行更新") }
        )
        XCTAssertEqual(reply, NSApplication.TerminateReply.terminateNow)
        XCTAssertEqual(launchedScript, scriptURL)
        XCTAssertFalse(updater.hasPendingInstallation)
    }
}
