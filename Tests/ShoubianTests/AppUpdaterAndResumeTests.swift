import AppKit
import XCTest
@testable import Shoubian

@MainActor
final class AppUpdaterAndResumeTests: XCTestCase {
    func testUpdaterInstallScriptIncludesTimeoutAtomicRollbackAndFinderRegistration() {
        let script = AppUpdater.buildInstallScript(
            pid: 12345,
            currentAppPath: "/Applications/Puar.app",
            newAppPath: "/tmp/stage/Puar.app",
            tempRootPath: "/tmp/stage",
            archivePath: "/tmp/update.zip",
            logPath: "/tmp/updater.log"
        )
        XCTAssertTrue(script.contains("kill -0 12345"))
        XCTAssertTrue(script.contains("\"$waited\" -ge 100"))
        XCTAssertTrue(script.contains("pluginkit -e ignore"))
        XCTAssertTrue(script.contains("pkill -x PuarFinder"))
        XCTAssertTrue(script.contains("pluginkit -r"))
        XCTAssertTrue(script.contains("pluginkit -a"))
        XCTAssertTrue(script.contains("pluginkit -e use"))
        XCTAssertTrue(script.contains("BACKUP_APP"))
        XCTAssertTrue(script.contains("/usr/bin/ditto \"$NEW_APP\" \"$APP_PATH\""))
    }

    func testIdleRecorderTerminatesSynchronouslyWithoutDeadlockingMainActor() {
        let recorder = RecordingController()
        XCTAssertFalse(recorder.hasActiveTerminationWork)
        var completedSynchronously = false
        recorder.stopForTermination {
            completedSynchronously = true
        }
        XCTAssertTrue(completedSynchronously)
    }

    func testProxyResumeOnLaunchPreservedOnShutdownAndClearedOnManualStop() throws {
        let domain = "shoubian.proxy.resume.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }

        let controller = ProxyController(defaults: defaults, readLibrary: { RelayLibrary() }, saveLibrary: { _ in })
        controller.corePath = "/usr/bin/true"
        defaults.set(true, forKey: ProxyController.resumeOnLaunchKey)
        XCTAssertTrue(ProxyController.savedResumeOnLaunch(defaults: defaults))

        // 应用退出调用 shutdown 时不应清除“上次开启状态”，保证重启或升级后可自动恢复。
        controller.shutdown()
        XCTAssertTrue(ProxyController.savedResumeOnLaunch(defaults: defaults))

        // 用户主动停止代理后，应关闭自动恢复标记。
        controller.stop()
        XCTAssertFalse(ProxyController.savedResumeOnLaunch(defaults: defaults))
    }
}
