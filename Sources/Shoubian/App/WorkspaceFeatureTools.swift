import AVFoundation
import SwiftUI

struct WorkspaceCapture: View {
    @ObservedObject var collection: PinCollection
    let capture: () -> Void
    var ocr: (() -> Void)? = nil

    private var regionOCR: (() -> Void)? {
        if let ocr { return ocr }
        guard let app = NSApp?.delegate as? AppDelegate, app.capture.pins === collection else { return nil }
        return app.captureTextFromWorkspace
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HandworkCard(padding: 0) {
                HStack(spacing: 15) {
                    ZStack {
                        Circle().fill(HandworkStyle.surface.opacity(0.75))
                        Circle().strokeBorder(HandworkStyle.accent.opacity(0.22))
                        Image(systemName: "viewfinder").font(.system(size: 30, weight: .light))
                        Circle().strokeBorder(HandworkStyle.inkAccent, lineWidth: 1.5).frame(width: 9, height: 9)
                    }
                    .foregroundStyle(HandworkStyle.inkAccent).frame(width: 54, height: 54).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("区域截图").font(HandworkStyle.sectionTitle).foregroundStyle(HandworkStyle.textPrimary)
                        Text("框选标注 · OCR 提取文字 · 一键贴图").font(HandworkStyle.bodyFont)
                            .foregroundStyle(HandworkStyle.textSecondary)
                    }
                    Spacer(minLength: 2)
                    HStack(spacing: 8) {
                        if let regionOCR {
                            Button(action: regionOCR) { Label("截图取字", systemImage: "text.viewfinder") }
                                .buttonStyle(HandworkSecondaryButtonStyle())
                        }
                        Button("开始框选", action: capture).buttonStyle(HandworkPrimaryButtonStyle())
                    }.fixedSize()
                }
                .padding(18)
                .background {
                    LinearGradient(colors: [HandworkStyle.softAccent, HandworkStyle.surface],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    RadialGradient(colors: [HandworkStyle.accent.opacity(0.10), .clear],
                                   center: .leading, startRadius: 4, endRadius: 190)
                }
                .clipShape(HandworkStyle.shape(HandworkStyle.Radius.card))
            }
            HandworkCard(padding: 0) {
                VStack(spacing: 0) {
                    HandworkSectionHeader(title: "屏幕贴图", count: collection.pins.count).padding(14)
                    HandworkDivider()
                    PinManager(collection: collection).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }
}

extension AppDelegate {
    func captureTextFromWorkspace() {
        guard enabled(.capture), let window = workspaceWindow else { return }
        window.orderOut(nil)
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.workspaceWindow === window else { return }
            let restore: () -> Void = { [weak window] in
                if NSApp.isActive { window?.makeKeyAndOrderFront(nil) }
                else { window?.orderBack(nil) }
            }
            guard self.enabled(.capture) else { restore(); return }
            self.capture.startRegionOCR(onCancel: restore)
        }
    }
}

struct WorkspaceTranslation: View {
    let capture: CaptureController
    let region: () -> Void
    let settings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button(action: region) { Label("截图翻译", systemImage: "text.viewfinder") }
                    .buttonStyle(HandworkPrimaryButtonStyle())
                Button { capture.translateClipboard() } label: { Label("剪贴板翻译", systemImage: "clipboard") }
                    .buttonStyle(HandworkSecondaryButtonStyle())
            }
            TextTranslationView(editor: capture.workspaceTranslation, model: capture.workspaceTranslation.model,
                                settings: settings, closeTitle: nil, close: {})
        }
    }
}

struct WorkspaceRecording: View {
    @ObservedObject var model: RecordingController
    var readPermissions: () -> PermissionState = PermissionState.current
    let begin: (Bool) -> Void
    @State private var playbackFailed = false
    @State private var permissions: PermissionState?
    @State private var audioPreferences = false
    @AppStorage("record.video.microphone") private var videoMic = false
    @AppStorage("record.audio.microphone") private var audioMic = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let permissions { permissionBanners(permissions) }
                if model.isBusy {
                    RecordingSessionCard(model: model)
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        RecordingLaunchCard(title: "录制屏幕", detail: "选区/窗口/全屏 · 系统声音与点击效果",
                                            symbol: "macwindow", tone: .accent) { begin(false) }
                        RecordingLaunchCard(title: "录制音频", detail: "麦克风与系统内录 · 实时波形",
                                            symbol: "waveform", tone: .info) { begin(true) }
                    }
                    RecordingQuickPreferences(model: model, audio: $audioPreferences,
                                              microphone: audioPreferences ? $audioMic : $videoMic)
                }
                if let result = model.result { savedRecording(result) }
                if !model.pending.isEmpty { drafts }
                if let message = model.message, model.stage == .draft || model.stage == .saved {
                    HandworkStatusBanner(tone: .warning, message: message)
                }
            }.padding(1)
        }
        .onAppear { model.refreshPendingDrafts() }
        .onChange(of: model.stage) { model.refreshPendingDrafts() }
        .onChange(of: model.mode, initial: true) { audioPreferences = model.mode == .audio }
        .modifier(ObservePermissionChanges(window: { (NSApp.delegate as? AppDelegate)?.workspaceWindow }) {
            let latest = readPermissions()
            if latest != permissions { permissions = latest }
        })
        .alert("无法打开录制文件", isPresented: $playbackFailed) { Button("好") {} }
    }

    @ViewBuilder private func permissionBanners(_ permissions: PermissionState) -> some View {
        if !permissions.screen {
            HandworkStatusBanner(tone: .warning, icon: "display", message: "录制画面或系统声音需要屏幕录制权限。",
                                 actionTitle: "前往设置") { PermissionState.openPrivacyPane("Privacy_ScreenCapture") }
        }
        let microphoneEnabled = model.isRecording ? model.microphone : (audioPreferences ? audioMic : videoMic)
        if microphoneEnabled, permissions.microphone == .denied || permissions.microphone == .restricted {
            HandworkStatusBanner(tone: .warning, icon: "mic.slash", message: "请允许「Puar」使用麦克风以录制输入声音。",
                                 actionTitle: "前往设置") { PermissionState.openPrivacyPane("Privacy_Microphone") }
        }
    }

    private func savedRecording(_ result: RecordingResult) -> some View {
        HandworkCard {
            VStack(alignment: .leading, spacing: 12) {
                HandworkSectionHeader(title: "最近保存") {
                    HandworkBadge(text: RecordingView.duration(result.duration), icon: "clock")
                }
                HStack(spacing: 10) {
                    Image(systemName: result.size == nil ? "waveform" : "film").foregroundStyle(HandworkStyle.inkAccent)
                        .accessibilityHidden(true)
                    Text(verbatim: result.url.lastPathComponent).font(HandworkStyle.rowTitle)
                        .lineLimit(1).truncationMode(.middle).help(result.url.lastPathComponent)
                    Spacer(minLength: 2)
                    RecordingPathCopyButton(url: result.url)
                    Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([result.url]) }
                        .buttonStyle(HandworkSecondaryButtonStyle()).fixedSize()
                    Button {
                        playbackFailed = !NSWorkspace.shared.open(result.url)
                    } label: { Label("打开播放", systemImage: "play.fill") }
                        .buttonStyle(HandworkPrimaryButtonStyle()).fixedSize()
                }.controlSize(.small)
            }
        }
    }

    private var drafts: some View {
        HandworkCard {
            VStack(alignment: .leading, spacing: 10) {
                HandworkSectionHeader(title: "未保存的录制", count: model.pending.count)
                ForEach(model.pending) { draft in
                    HandworkDivider()
                    HStack(spacing: 10) {
                        Image(systemName: draft.mode == .audio ? "waveform" : "film.stack")
                            .foregroundStyle(HandworkStyle.warningInk).frame(width: 31, height: 31)
                            .background(HandworkStyle.warningSoft, in: HandworkStyle.shape(HandworkStyle.Radius.button))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(draft.mode.rawValue).font(HandworkStyle.rowTitle)
                            Text(draft.created.formatted(date: .abbreviated, time: .shortened))
                                .font(HandworkStyle.caption.monospacedDigit()).foregroundStyle(HandworkStyle.textSecondary)
                        }
                        Spacer()
                        Button("处理…") { model.showDraft(draft) }
                            .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small).disabled(model.isBusy)
                    }
                }
            }
        }
    }
}

private struct RecordingPathCopyButton: View {
    let url: URL
    @State private var copiedAt: Date?

    var body: some View {
        Button {
            let board = NSPasteboard.general
            board.clearContents()
            copiedAt = board.setString(url.path, forType: .string) ? .now : nil
        } label: {
            Image(systemName: copiedAt == nil ? "doc.on.doc" : "checkmark")
                .foregroundStyle(copiedAt == nil ? HandworkStyle.textSecondary : HandworkStyle.inkAccent)
        }
        .buttonStyle(HandworkGhostIconButtonStyle())
        .help(copiedAt == nil ? "复制路径" : "已复制路径")
        .accessibilityLabel("复制路径").accessibilityValue(copiedAt == nil ? "" : "已复制")
        .onChange(of: url) { copiedAt = nil }
        .task(id: copiedAt) {
            guard copiedAt != nil else { return }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            copiedAt = nil
        }
    }
}

private struct RecordingLaunchCard: View {
    let title: String
    let detail: String
    let symbol: String
    let tone: HandworkTone
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        Button(action: action) {
            HandworkCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: symbol).font(.system(size: 20, weight: .medium))
                            .foregroundStyle(tone.ink).frame(width: 37, height: 37)
                            .background(tone.fill, in: HandworkStyle.shape(HandworkStyle.Radius.field))
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(hovered ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                    }
                    Text(title).font(HandworkStyle.sectionTitle).foregroundStyle(HandworkStyle.textPrimary)
                    Text(detail).font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .overlay {
                HandworkStyle.shape(HandworkStyle.Radius.card)
                    .strokeBorder(hovered ? HandworkStyle.accent.opacity(0.65) : .clear, lineWidth: HandworkStyle.hairline(scale))
                    .allowsHitTesting(false)
            }
            .contentShape(HandworkStyle.shape(HandworkStyle.Radius.card))
        }
        .buttonStyle(.plain).onHover { hovered = $0 }.accessibilityLabel(title).accessibilityHint(detail)
    }
}

private struct RecordingQuickPreferences: View {
    @ObservedObject var model: RecordingController
    @Binding var audio: Bool
    @Binding var microphone: Bool
    @AppStorage("record.countdown") private var countdown = 3
    @AppStorage("record.showCursor") private var cursor = true
    @AppStorage("record.showClicks") private var clicks = true
    @AppStorage("record.video.systemSound") private var videoSound = true
    @AppStorage("record.video.device") private var videoDeviceID = ""
    @AppStorage("record.audio.systemSound") private var audioSound = false
    @AppStorage("record.audio.device") private var audioDeviceID = ""
    private let durations = [0, 3, 5, 10]
    private var editingCurrentMode: Bool { audio == (model.mode == .audio) }

    var body: some View {
        HandworkCard {
            VStack(alignment: .leading, spacing: 11) {
                HandworkSectionHeader(title: "录制偏好速览") {
                    HandworkSegmentedPicker(options: [.init(value: false, title: "录屏"), .init(value: true, title: "录音")],
                                            selection: $audio, title: "录制偏好类型")
                        .frame(width: 105)
                }
                HandworkDivider()
                HStack(spacing: 8) {
                    Label("倒计时", systemImage: "timer").font(HandworkStyle.bodyFont)
                    HandworkSegmentedPicker(options: durations.map { .init(value: $0, title: $0 == 0 ? "无" : "\($0) 秒") },
                                            selection: countdownSelection, title: "倒计时").frame(width: 198)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 20), GridItem(.flexible())],
                          alignment: .leading, spacing: 8) {
                    quickToggle("系统声音", symbol: "speaker.wave.2", saved: audio ? $audioSound : $videoSound,
                                live: $model.systemSound, applies: editingCurrentMode)
                    quickToggle("麦克风", symbol: "mic", saved: $microphone,
                                live: $model.microphone, applies: editingCurrentMode)
                    if !audio {
                        quickToggle("显示光标", symbol: "cursorarrow", saved: $cursor, live: $model.showCursor)
                        quickToggle("点击效果", symbol: "cursorarrow.click.2", saved: $clicks, live: $model.showClicks)
                    }
                }
                HandworkDivider()
                microphoneDeviceRow
                HandworkDivider()
                saveFolderRow
            }
        }
        .task {
            let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external],
                                                            mediaType: .audio, position: .unspecified)
            for await devices in discovery.publisher(for: \.devices).values {
                model.devices = devices
            }
        }
    }

    private var saveFolderRow: some View {
        HStack(spacing: 8) {
            Label("保存位置", systemImage: "folder").font(HandworkStyle.bodyFont).fixedSize()
            Text(verbatim: model.saveFolderLabel)
                .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                .lineLimit(1).truncationMode(.middle).help(model.saveFolderLabel)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !model.defaultSaveFolder.isEmpty {
                Button(action: model.clearDefaultSaveFolder) { Text("恢复询问").padding(.horizontal, 5) }
                    .buttonStyle(HandworkGhostIconButtonStyle()).fixedSize()
            }
            Button("选择文件夹…", action: model.chooseDefaultSaveFolder)
                .buttonStyle(HandworkSecondaryButtonStyle()).fixedSize()
        }
        .controlSize(.small)
    }

    // 启动浮窗时控制器会重读偏好；写回同一套键，并同步正在配置的同类录制。
    private var countdownSelection: Binding<Int> {
        Binding(get: { durations.contains(countdown) ? countdown : 3 }, set: { value in
            countdown = value
            model.countdownSeconds = value
        })
    }

    private func preference<Value>(_ saved: Binding<Value>, live: Binding<Value>, applies: Bool) -> Binding<Value> {
        Binding(get: { saved.wrappedValue }, set: { value in
            saved.wrappedValue = value
            if applies { live.wrappedValue = value }
        })
    }

    private func quickToggle(_ title: String, symbol: String, saved: Binding<Bool>,
                             live: Binding<Bool>, applies: Bool = true) -> some View {
        let selection = preference(saved, live: live, applies: applies)
        return Toggle(isOn: selection) {
            HStack(spacing: 6) {
                Image(systemName: symbol).frame(width: 17).foregroundStyle(HandworkStyle.textSecondary).accessibilityHidden(true)
                Text(title).font(HandworkStyle.bodyFont)
                Spacer(minLength: 3)
            }
        }
        .toggleStyle(HandworkSwitchToggleStyle()).accessibilityLabel(title)
    }

    private var microphoneDeviceRow: some View {
        let enabled = microphone
        let device = preference(audio ? $audioDeviceID : $videoDeviceID, live: $model.deviceID, applies: editingCurrentMode)
        return HStack(spacing: 8) {
            Label("当前麦克风设备", systemImage: "mic")
                .font(HandworkStyle.bodyFont)
                .foregroundStyle(enabled ? HandworkStyle.textSecondary : HandworkStyle.textTertiary)
                .accessibilityHidden(true)
            Spacer(minLength: 4)
            Picker("当前麦克风设备", selection: device) {
                Text("系统默认").tag("")
                ForEach(model.devices, id: \.uniqueID) { input in
                    Text(verbatim: input.localizedName).tag(input.uniqueID)
                }
                if !device.wrappedValue.isEmpty, !model.devices.contains(where: { $0.uniqueID == device.wrappedValue }) {
                    Text("设备已断开").tag(device.wrappedValue).disabled(true)
                }
            }
            .pickerStyle(.menu).labelsHidden().controlSize(.small)
            .tint(enabled ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)
            .frame(maxWidth: 225, alignment: .trailing)
        }
        .disabled(!enabled)
    }
}

private struct RecordingSessionCard: View {
    @ObservedObject var model: RecordingController

    private var status: String {
        switch model.stage {
        case .running: model.mode == .audio ? "正在录音" : "正在录屏"
        case .starting: "正在启动"
        case .countdown: "录制倒计时"
        case .pausing: "正在暂停"
        case .paused: "录制已暂停"
        case .stopping: "正在停止"
        case .saving: "正在保存"
        default: ""
        }
    }

    var body: some View {
        HandworkCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 7) {
                    if model.stage == .running || model.isPaused { WorkspaceRecordingDot(paused: model.isPaused) }
                    else { ProgressView().controlSize(.small) }
                    Text(status).font(HandworkStyle.cardTitle)
                    Spacer()
                    if model.stage == .running || model.isPaused {
                        Button("显示控制条", action: model.show).buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                    }
                }
                HStack(spacing: 9) {
                    Text(verbatim: model.stage == .countdown ? "\(model.remaining) 秒" : RecordingView.duration(model.seconds))
                        .font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(HandworkStyle.textPrimary)
                    Spacer(minLength: 2)
                    if model.stage == .running || model.isPaused {
                        Button(action: model.pauseOrResume) {
                            Label(model.isPaused ? "继续" : "暂停", systemImage: model.isPaused ? "play.fill" : "pause.fill")
                        }.buttonStyle(HandworkSecondaryButtonStyle())
                    }
                    if model.isRecording && model.stage != .stopping {
                        Button(action: model.stop) { Label("停止并保存", systemImage: "stop.fill") }
                            .buttonStyle(HandworkDestructiveButtonStyle())
                    }
                }
            }
        }
    }
}

struct WorkspaceProxy: View {
    @ObservedObject var model: ProxyController

    var body: some View {
        RelayView(model: model, embedded: true).onAppear { model.load() }
    }
}
