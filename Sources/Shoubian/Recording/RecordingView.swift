import AppKit
import AVFoundation
import Combine
import SwiftUI

final class RecordingControlsHost: NSHostingView<RecordingView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private enum RecordingPalette {
    static let rock = Color(red: 27 / 255, green: 32 / 255, blue: 30 / 255)
    static let red = Color(red: 232 / 255, green: 72 / 255, blue: 82 / 255)
    static var meter: LinearGradient { LinearGradient(colors: [HandworkStyle.accent, HandworkStyle.inkAccent, .white.opacity(0.93)],
                                      startPoint: .leading, endPoint: .trailing) }
}

struct RecordingView: View {
    @ObservedObject var model: RecordingController
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var holdingConfirmation = false

    private var audio: Bool { model.mode == .audio }
    private var needsSource: Bool { audio && !model.microphone && !model.systemSound }
    private var startTitle: String { audio ? "开始录音" : "开始录屏" }
    private var inputName: String {
        guard model.microphone else { return "关闭" }
        guard !model.deviceID.isEmpty else { return "系统默认" }
        return model.devices.first(where: { $0.uniqueID == model.deviceID })?.localizedName ?? "设备已断开"
    }

    var body: some View {
        let shell = HandworkStyle.shape(model.isRecording || model.stage == .saving ? 48 : HandworkStyle.Radius.panel)
        Group {
            switch model.stage {
            case .setup: setup
            case .countdown where audio: audioCountdown
            case .running, .paused, .pausing: live
            case .draft: draft
            case .saving:
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small)
                    Text(model.selectedDraft?.mode == .audio ? "正在保存录音…" : "正在保存录屏…")
                        .font(HandworkStyle.bodyFont)
                    icon("隐藏保存进度", "chevron.down", action: model.hide)
                }
                .padding(.horizontal, 12).frame(height: 42)
            case .saved:
                if let result = model.result { savedConfirmation(result) }
            default: EmptyView()
            }
        }
        .foregroundStyle(HandworkStyle.textPrimary)
        .tint(HandworkStyle.accent)
        .background {
            shell.fill(.ultraThinMaterial)
            shell.fill(RecordingPalette.rock.opacity(reduceTransparency ? 1 : 0.94))
                .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
        }
        .overlay {
            shell.strokeBorder(LinearGradient(colors: [.white.opacity(0.30), .white.opacity(0.16)],
                                              startPoint: .top, endPoint: .bottom),
                               lineWidth: HandworkStyle.hairline(scale))
                .allowsHitTesting(false)
        }
        .environment(\.colorScheme, .dark)
        .fixedSize()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { model.sizeControls($0) }
        .onChange(of: model.deviceID) { model.cancelPreview() }
        .onChange(of: model.microphone) { if !model.microphone { model.cancelPreview() } }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                modeIcon(audio ? "waveform" : "video.fill")
                Text(audio ? "录音" : "录屏").font(HandworkStyle.sectionTitle)
                if !audio { scopeMenu }
                Spacer(minLength: 4)
                if !audio { icon("重新框选", "viewfinder", action: model.selectRegion) }
                icon("取消", "xmark", action: model.hide)
            }
            HStack(spacing: 8) {
                optionGroup {
                    HStack(spacing: 4) {
                        optionLabel("麦克风", "mic")
                        Spacer(minLength: 0)
                        if model.microphone {
                            icon(model.previewing ? "结束试音" : "试音", model.previewing ? "stop.circle" : "waveform.circle",
                                 action: model.preview)
                                .disabled(model.selectedMicrophoneMissing)
                        }
                    }
                    .frame(height: 21)
                    microphoneMenu
                    if model.previewing { microphoneLevel }
                    HandworkDivider()
                    soundToggle("系统声音", "speaker.wave.2", $model.systemSound)
                    if audio { countdown }
                }
                if !audio {
                    optionGroup {
                        countdown
                        HandworkDivider()
                        soundToggle("显示光标", "cursorarrow", $model.showCursor)
                        soundToggle("点击效果", "cursorarrow.click.2", $model.showClicks)
                    }
                    .frame(width: 133)
                }
                RecordingButton(title: startTitle, action: model.start)
                    .keyboardShortcut(.defaultAction)
                    .disabled(needsSource || model.working || model.selectedMicrophoneMissing)
            }
            if model.mode == .window {
                HStack(spacing: 8) {
                    if !model.windows.isEmpty {
                        Picker("窗口", selection: $model.windowID) {
                            ForEach(model.windows, id: \.windowID) { window in
                                Text([window.owningApplication?.applicationName, window.title]
                                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                    .lineLimit(1).tag(Optional(window.windowID))
                            }
                        }.pickerStyle(.menu).controlSize(.small)
                    }
                    if model.working {
                        ProgressView().controlSize(.small)
                        Text("正在读取窗口…").font(HandworkStyle.caption)
                    } else {
                        Button("刷新窗口", action: model.loadWindows)
                            .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                    }
                }
            }
            if let message = model.message {
                HandworkStatusBanner(tone: .warning, message: message)
                if let permission = model.permission {
                    HStack(spacing: 7) {
                        Button("打开系统设置…", action: model.permissionsSettings)
                        Button(permission == "mic" ? (audio ? "改为仅录系统声音" : "关闭麦克风") : "改为仅麦克风录音",
                               action: model.useAlternative)
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                }
            } else if needsSource {
                HandworkStatusBanner(tone: .warning, icon: "mic.slash", message: "请至少选择一个音源。")
            }
            if model.selectedMicrophoneMissing || needsSource {
                Button("使用系统默认麦克风") { model.chooseMicrophone("") }
                    .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
            }
            if !model.defaultSaveFolder.isEmpty {
                Label {
                    Text(verbatim: model.saveFolderLabel).lineLimit(1).truncationMode(.middle)
                } icon: { Image(systemName: "folder") }
                .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                .help("自动保存到 " + model.saveFolderLabel)
                .accessibilityLabel("自动保存到 " + model.saveFolderLabel)
            }
        }
        .padding(13).frame(width: audio ? 330 : 434)
        .onChange(of: model.mode) { model.updatePresentation() }
        .onChange(of: model.display) { model.updatePresentation() }
        .onChange(of: model.windowID) { model.updatePresentation() }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)
            .merge(with: NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification))
            .receive(on: DispatchQueue.main)) { _ in
                model.refreshMicrophones()
            }
    }

    private func modeIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
            .foregroundStyle(HandworkStyle.inkAccent)
            .frame(width: 28, height: 28)
            .background(HandworkStyle.softAccent, in: HandworkStyle.shape(HandworkStyle.Radius.button))
            .accessibilityHidden(true)
    }

    private func optionGroup<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.field)
        return VStack(alignment: .leading, spacing: 6, content: content)
            .frame(maxWidth: .infinity, alignment: .leading).padding(9)
            .background(HandworkStyle.surfaceElevated.opacity(0.82), in: shape)
            .overlay {
                shape.strokeBorder(.white.opacity(0.10), lineWidth: HandworkStyle.hairline(scale))
                    .allowsHitTesting(false)
            }
    }

    private var scopeMenu: some View {
        Menu {
            if model.region != nil { Button("选区") { model.mode = .region } }
            Menu("全屏") {
                ForEach(NSScreen.screens, id: \.self) { screen in
                    Button(screen.localizedName) {
                        model.display = model.screenID(screen)
                        model.mode = .display
                    }
                }
            }
            Button("选择窗口…") {
                model.mode = .window
                model.loadWindows()
            }
        } label: {
            HStack(spacing: 5) {
                Text(model.mode.rawValue)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(HandworkStyle.inkAccent)
            .padding(.horizontal, 8).frame(height: 22)
            .background(HandworkStyle.softAccent, in: Capsule())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("录制范围").accessibilityValue(model.mode.rawValue)
    }

    private var microphoneMenu: some View {
        Menu {
            Button("关闭") { model.chooseMicrophone(nil) }
            Button("系统默认") { model.chooseMicrophone("") }
            ForEach(model.devices, id: \.uniqueID) { device in
                Button(device.localizedName) { model.chooseMicrophone(device.uniqueID) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(inputName).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 2)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textPrimary)
            .padding(.horizontal, 7).frame(height: 22)
            .background(RecordingPalette.rock, in: HandworkStyle.shape(HandworkStyle.Radius.small))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .accessibilityLabel("麦克风输入").accessibilityValue(inputName).help(inputName)
    }

    private var microphoneLevel: some View {
        let power = min(1, max(0, model.micPower))
        return GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(HandworkStyle.strokeStrong)
                Capsule().fill(RecordingPalette.meter)
                    .frame(width: geometry.size.width * power)
            }
        }
        .frame(height: 5)
        .animation(reduceMotion ? nil : .linear(duration: 0.09), value: power)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("输入电平").accessibilityValue(Text(power, format: .percent.precision(.fractionLength(0))))
    }

    private var countdown: some View {
        HStack(spacing: 4) {
            optionLabel("倒计时", "timer")
            Spacer(minLength: 1)
            Menu {
                Picker("倒计时", selection: $model.countdownSeconds) {
                    Text("无倒计时").tag(0)
                    ForEach([3, 5, 10], id: \.self) { Text("\($0) 秒").tag($0) }
                }.pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: 3) {
                    Text(model.countdownSeconds == 0 ? "无" : "\(model.countdownSeconds) 秒").monospacedDigit()
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                }
                .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.inkAccent)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("倒计时").accessibilityValue(model.countdownSeconds == 0 ? "无倒计时" : "\(model.countdownSeconds) 秒")
        }
        .frame(minHeight: 21)
    }

    private func optionLabel(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(HandworkStyle.textSecondary)
                .frame(width: 14).accessibilityHidden(true)
            Text(title).font(.system(size: 12, weight: .medium)).fixedSize()
        }
    }

    private func soundToggle(_ title: String, _ symbol: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) { optionLabel(title, symbol) }
            .toggleStyle(RecordingSwitchStyle()).accessibilityLabel(title)
    }

    private func icon(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                .frame(width: 21, height: 21).contentShape(Rectangle())
        }
        .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
        .accessibilityLabel(title).help(title)
    }

    private var audioCountdown: some View {
        HStack(spacing: 9) {
            ZStack {
                Circle().fill(RecordingPalette.red.opacity(0.18)).frame(width: 18, height: 18)
                Image(systemName: "waveform")
                    .font(.system(size: 9, weight: .bold)).foregroundStyle(RecordingPalette.red)
            }
            Text("即将开始录音").font(HandworkStyle.bodyFont)
            Text("\(model.remaining) 秒")
                .font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(HandworkStyle.inkAccent)
            HandworkDivider(vertical: true).frame(height: 16)
            icon("取消录音", "xmark", action: model.hide)
        }
        .padding(.horizontal, 12).frame(height: 40)
    }

    private var live: some View {
        let running = model.stage == .running
        let indicator = running ? RecordingPalette.red : HandworkStyle.warning
        return HStack(spacing: 9) {
            ZStack {
                Circle().fill(indicator.opacity(0.16)).frame(width: 16, height: 16)
                Image(systemName: running ? "circle.fill" : "pause.fill")
                    .font(.system(size: 8, weight: .bold)).foregroundStyle(indicator)
                    .symbolEffect(.pulse, options: .repeating, isActive: running && !reduceMotion)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(running ? (audio ? "录音中" : "录屏中") : (model.isPaused ? "已暂停" : "正在暂停"))
            Text(Self.duration(model.seconds))
                .font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit().fixedSize()
            if audio || model.microphone || model.systemSound {
                RecordingWaveform(samples: model.waveform, paused: !running)
            }
            HandworkDivider(vertical: true).frame(height: 17)
            icon(model.isPaused ? "继续" : "暂停", model.isPaused ? "play.fill" : "pause.fill", action: model.pauseOrResume)
                .disabled(model.stage == .pausing)
            RecordingButton(title: "停止并保存", stop: true, action: model.stop)
            icon("隐藏控制条", "chevron.down", action: model.hide)
        }
        .padding(.horizontal, 11).frame(height: 42)
    }

    @ViewBuilder private var draft: some View {
        if let item = model.selectedDraft {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 9) {
                    modeIcon(item.mode == .audio ? "waveform" : "film.stack")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.mode == .audio ? "未保存的录音" : "未保存的录屏").font(HandworkStyle.sectionTitle)
                        Text(item.created.formatted(date: .abbreviated, time: .standard))
                            .font(HandworkStyle.caption.monospacedDigit()).foregroundStyle(HandworkStyle.textSecondary)
                    }
                }
                if let message = model.message { HandworkStatusBanner(tone: .warning, message: message) }
                HandworkDivider()
                HStack(spacing: 7) {
                    Button("丢弃…", role: .destructive, action: model.discard)
                        .buttonStyle(HandworkDestructiveButtonStyle())
                    Spacer(minLength: 2)
                    Button("稍后处理", action: model.hide).buttonStyle(HandworkSecondaryButtonStyle())
                    Button("选择保存位置…", action: model.save)
                        .buttonStyle(HandworkPrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                }.controlSize(.small)
            }
            .padding(15).frame(width: 370)
        }
    }

    private func savedConfirmation(_ result: RecordingResult) -> some View {
        let partial = result.skipped > 0 || !result.missingAudio.isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Image(systemName: partial ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(partial ? HandworkStyle.warningInk : HandworkStyle.inkAccent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(partial ? "已保存可用片段" : "已保存").font(HandworkStyle.rowTitle)
                    Text(verbatim: result.url.lastPathComponent).font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary).lineLimit(1).truncationMode(.middle)
                        .help(result.url.path)
                }
                Spacer(minLength: 0)
                Button("在访达中显示") {
                    model.hide()
                    NSWorkspace.shared.activateFileViewerSelecting([result.url])
                }.buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small).fixedSize()
                icon("关闭", "xmark", action: model.hide)
            }
            if let message = model.message { HandworkStatusBanner(tone: .warning, message: message) }
        }
        .padding(.horizontal, 12).padding(.vertical, 9).frame(width: 370)
        .onHover { holdingConfirmation = $0 }
        .onDisappear { holdingConfirmation = false }
        .task(id: holdingConfirmation) {
            guard !holdingConfirmation else { return }
            do { try await Task.sleep(for: .seconds(model.message == nil ? 6 : 14)) } catch { return }
            if model.stage == .saved, model.result?.url == result.url { model.hide() }
        }
    }

    static func duration(_ seconds: Double) -> String {
        let n = max(0, Int(seconds))
        return String(format: "%02d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
    }
}

private struct RecordingSwitchStyle: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 5) {
                configuration.label
                Spacer(minLength: 0)
                Capsule().fill(configuration.isOn ? HandworkStyle.accent : HandworkStyle.strokeStrong)
                    .frame(width: 25, height: 15)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).frame(width: 11, height: 11).padding(.horizontal, 2)
                    }
            }
            .frame(minHeight: 21).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: configuration.isOn)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }
}

private struct RecordingButton: View {
    let title: String
    var stop = false
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.displayScale) private var scale

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    Circle().fill(RecordingPalette.red.opacity(hovered ? 0.24 : 0.12))
                    Circle().strokeBorder(RecordingPalette.red.opacity(hovered ? 0.90 : 0.52),
                                          lineWidth: HandworkStyle.hairline(scale))
                    Circle().fill(RecordingPalette.red)
                        .shadow(color: RecordingPalette.red.opacity(hovered ? 0.45 : 0.17), radius: hovered ? 5 : 2)
                        .padding(stop ? 3 : 5)
                    if stop {
                        HandworkStyle.shape(2).fill(.white).frame(width: 9, height: 9)
                    } else {
                        Circle().fill(.white).frame(width: 14, height: 14)
                    }
                }
                .frame(width: stop ? 29 : 49, height: stop ? 29 : 49)
                if !stop {
                    Text(title).font(.system(size: 12.5, weight: .semibold)).fixedSize()
                }
            }
            .frame(width: stop ? 29 : 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(RecordingPressStyle()).opacity(enabled ? 1 : 0.46)
        .onHover { hovered = $0 && enabled }
        .accessibilityLabel(title).help(title)
    }
}

private struct RecordingPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.78 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
    }
}

private struct RecordingWaveform: View {
    let samples: [Double]
    let paused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let recent = samples.suffix(20)
        RecordingPalette.meter
            .frame(width: 59, height: 22)
            .mask {
                HStack(spacing: 1) {
                    ForEach(Array(recent.enumerated()), id: \.offset) { _, level in
                        Capsule().frame(width: 2, height: max(2, min(1, level) * 22))
                    }
                }
                .animation(reduceMotion || paused ? nil : .linear(duration: 0.13), value: samples)
            }
            .opacity(paused ? 0.55 : 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("声音电平")
            .accessibilityValue(Text(recent.last ?? 0, format: .percent.precision(.fractionLength(0))))
    }
}
