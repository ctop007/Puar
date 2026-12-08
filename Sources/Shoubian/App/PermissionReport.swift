import AppKit
import AVFoundation
import ApplicationServices

/// 通过 LaunchServices 启动已安装的应用，以其自身身份读取权限状态。
/// 诊断期间不会请求权限或调用捕捉接口。
@MainActor
enum PermissionReport {
    static func write(to url: URL) throws {
        let mic: String
        switch AVCaptureDevice.authorizationStatus(for:.audio) {
        case .authorized: mic = "已允许"; case .notDetermined: mic = "尚未请求"
        case .denied: mic = "未允许"; case .restricted: mic = "受限制"
        @unknown default: mic = "未知"
        }
        let report: [String:Any] = [
            "bundleID":Bundle.main.bundleIdentifier ?? "",
            "version":Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "",
            "accessibility":AXIsProcessTrusted(),
            "postEvents":CGPreflightPostEventAccess(),
            "screenCapture":CGPreflightScreenCaptureAccess(),
            "microphone":mic,
            "screens":NSScreen.screens.map { ["frame":NSStringFromRect($0.frame),"visible":NSStringFromRect($0.visibleFrame),"scale":$0.backingScaleFactor] }
        ]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:url,options:.withoutOverwriting)
    }
}
