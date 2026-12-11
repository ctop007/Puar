import AppKit
import ApplicationServices
import AVFoundation
import Combine
import SwiftUI

struct PermissionState: Equatable {
    enum Grant {
        case allowed, denied, unrequested, restricted, unknown

        var label: String {
            switch self {
            case .allowed: "已允许"
            case .denied: "未授权"
            case .unrequested: "尚未请求"
            case .restricted: "受限制"
            case .unknown: "未知"
            }
        }

        var tone: HandworkTone {
            switch self {
            case .allowed: .accent
            case .denied, .restricted: .warning
            case .unrequested, .unknown: .neutral
            }
        }
    }

    var screen: Bool
    var microphone: AVAuthorizationStatus
    var accessibility: Bool

    static func current() -> Self {
        Self(screen: CGPreflightScreenCaptureAccess(),
             microphone: AVCaptureDevice.authorizationStatus(for: .audio),
             accessibility: AXIsProcessTrusted())
    }

    var screenGrant: Grant { screen ? .allowed : .denied }
    var accessibilityGrant: Grant { accessibility ? .allowed : .denied }

    var microphoneGrant: Grant {
        switch microphone {
        case .authorized: .allowed
        case .notDetermined: .unrequested
        case .restricted: .restricted
        case .denied: .denied
        @unknown default: .unknown
        }
    }

    var microphoneLabel: String { microphoneGrant.label }

    var missingCount: Int {
        [screenGrant, microphoneGrant, accessibilityGrant].filter { $0 != .allowed }.count
    }

    static func openAccessibilitySettings() {
        if !AXIsProcessTrusted() {
            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        }
        openPrivacyPane("Privacy_Accessibility")
    }

    static func requestAndOpenScreenCapture() {
        if !CGPreflightScreenCaptureAccess() {
            _ = CGRequestScreenCaptureAccess()
        }
        if !CGPreflightScreenCaptureAccess() {
            openPrivacyPane("Privacy_ScreenCapture")
        }
    }

    static func openPrivacyPane(_ name: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + name) {
            NSWorkspace.shared.open(url)
        }
    }
}

/// 系统设置遮住窗口时仍需跟踪授权变化，关闭或最小化 Puar 窗口后暂停刷新。
struct ObservePermissionChanges: ViewModifier {
    let window: () -> NSWindow?
    let refresh: () -> Void
    @State private var suspended = false

    func body(content: Content) -> some View {
        content
            .onAppear { suspended = false }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
                .merge(with: NotificationCenter.default.publisher(for: NSWindow.didDeminiaturizeNotification))) { note in
                if let host = note.object as? NSWindow, host === window() { suspended = false; refresh() }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)
                .merge(with: NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification))) { note in
                if let host = note.object as? NSWindow, host === window() { suspended = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                if window()?.isVisible == true && !suspended { refresh() }
            }
            .task(id: suspended) {
                guard !suspended else { return }
                refresh()
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    refresh()
                }
            }
    }
}

struct PermissionSettings: View {
    let window: () -> NSWindow?
    var read: () -> PermissionState = PermissionState.current
    var openGuide: (() -> Void)? = nil
    @State private var state = PermissionState.current()
    @State private var requestingMicrophone = false
    @State private var requestedAccessibility = false
    @State private var autoShowOnboarding = PermissionOnboardingStore.autoShowEnabled()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let missing = state.missingCount
            HandworkStatusBanner(
                tone: missing == 0 ? .accent : .warning,
                message: missing == 0 ? "三项权限均已就绪" : "还有 \(missing) 项权限未就绪",
                actionTitle: openGuide != nil ? (missing == 0 ? "查看引导" : "分步权限引导") : nil,
                action: openGuide
            )
            PreferenceCard {
                row("屏幕与系统声音", icon: "display", grant: state.screenGrant, purpose: "截图、屏幕翻译、录屏与系统声音") {
                    PermissionState.requestAndOpenScreenCapture()
                }
                PreferenceRule()
                row("麦克风", icon: "mic", grant: state.microphoneGrant, purpose: "录制时选择的麦克风",
                    buttonTitle: state.microphone == .notDetermined ? "请求授权" : "系统设置") {
                    if state.microphone == .notDetermined {
                        guard !requestingMicrophone else { return }
                        requestingMicrophone = true
                        Task { @MainActor in
                            _ = await AVCaptureDevice.requestAccess(for: .audio)
                            state = read()
                            requestingMicrophone = false
                        }
                    } else {
                        PermissionState.openPrivacyPane("Privacy_Microphone")
                    }
                }
                .disabled(requestingMicrophone)
                PreferenceRule()
                row("辅助功能", icon: "hand.raised", grant: state.accessibilityGrant, purpose: "划词翻译、排列窗口、定位插入点和直接粘贴") {
                    requestedAccessibility = true
                    PermissionState.openAccessibilitySettings()
                }
            }
            if requestedAccessibility && !state.accessibility {
                HandworkStatusBanner(message: "开关已打开？请在系统设置中移除旧的「Puar」，再将当前应用拖入列表并打开开关。",
                                     actionTitle: "在访达中显示当前应用") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
            }
            if openGuide != nil {
                PreferenceCard("权限引导") {
                    PreferenceSwitch(
                        title: "启动时缺失权限自动弹出引导面板",
                        detail: "启动应用检测到有未开通权限时，弹出独立向导逐步引导授权",
                        icon: "checklist.checked",
                        enabled: Binding(
                            get: { autoShowOnboarding },
                            set: {
                                autoShowOnboarding = $0
                                PermissionOnboardingStore.setAutoShow($0)
                            }
                        )
                    )
                }
            }
        }
        .modifier(ObservePermissionChanges(window: window) {
            let latest = read()
            if state != latest { state = latest }
            if latest.accessibility { requestedAccessibility = false }
        })
    }

    private func row(_ title: String, icon: String, grant: PermissionState.Grant, purpose: String,
                     buttonTitle: String = "系统设置", action: @escaping () -> Void) -> some View {
        PreferenceRow(title, detail: purpose, icon: icon) {
            HandworkBadge(text: grant.label, tone: grant.tone, dot: true).fixedSize()
            Button(buttonTitle, action: action)
                .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                .fixedSize()
                .accessibilityLabel(buttonTitle == "系统设置" ? "打开" + title + "的系统设置" : "请求" + title + "授权")
        }
    }
}
