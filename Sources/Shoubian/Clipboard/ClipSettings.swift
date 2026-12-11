import SwiftUI
import ApplicationServices
import UniformTypeIdentifiers

struct ClipSettings: View {
    @ObservedObject var controller: ClipboardController
    let hostWindow: () -> NSWindow?
    var embedded = false
    var shortcut: String?
    var configureShortcut: (() -> Void)?
    @State private var trusted = AXIsProcessTrusted()
    @State private var excluded = ""

    var body: some View {
        Group {
            if embedded {
                controls
            } else {
                ScrollView { controls.padding(18) }
                    .background(HandworkStyle.canvas)
            }
        }
        .tint(HandworkStyle.accent)
        .onAppear { excluded = controller.customExclusions.joined(separator: "\n") }
        .modifier(ObservePermissionChanges(window: hostWindow) { trusted = AXIsProcessTrusted() })
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 18) {
            ClipAppearanceSettings(controller: controller, shortcut: shortcut, configureShortcut: configureShortcut)
            PreferenceCard("取用记录") {
                PreferenceRow("插入点定位") {
                    if trusted {
                        HandworkBadge(text: "辅助功能已授权", tone: .accent, dot: true)
                    } else {
                        Button("授权辅助功能…", action: PermissionState.openAccessibilitySettings)
                            .buttonStyle(HandworkSecondaryButtonStyle())
                    }
                }
                PreferenceRule()
                PreferenceSwitch(
                    title: "选中后直接粘贴到原输入框",
                    detail: controller.directPaste && !trusted ? "允许辅助功能后，可直接粘贴到原输入框。" : nil,
                    enabled: Binding(get: { controller.directPaste }, set: { controller.setPreference($0, key: ClipPref.paste) })
                )
                PreferenceRule()
                PreferenceSwitch(
                    title: "使用后移至最前",
                    detail: "复制或粘贴某条历史记录后，自动将其移到列表顶部。",
                    enabled: Binding(get: { controller.moveToTopAfterUse }, set: { controller.setPreference($0, key: ClipPref.moveToTop) })
                )
            }
            PreferenceCard("记录范围") {
                PreferenceSwitch(title: "保存剪贴板历史", enabled: Binding(get: { controller.historyEnabled }, set: { enabled in
                    if enabled {
                        if let window = hostWindow() { controller.confirmEnable(from: window) }
                    } else {
                        controller.setPreference(false, key: ClipPref.history)
                    }
                }))
                if controller.historyEnabled {
                    PreferenceRule()
                    PreferenceSwitch(title: "暂停新记录", enabled: Binding(
                        get: { controller.paused }, set: { controller.setPreference($0, key: ClipPref.paused) }
                    ))
                }
                PreferenceRule()
                PreferenceRow("保留时间") {
                    Picker("保留时间", selection: Binding(get: { controller.days }, set: { controller.setPreference($0, key: ClipPref.days) })) {
                        ForEach([1, 3, 7, 14, 30], id: \.self) { Text("\($0) 天").tag($0) }
                    }.labelsHidden().monospacedDigit().fixedSize()
                }
                PreferenceRule()
                PreferenceRow("最多保留") {
                    Picker("最多保留", selection: Binding(get: { controller.limit }, set: { controller.setPreference($0, key: ClipPref.limit) })) {
                        ForEach([50, 100, 200, 500], id: \.self) { Text("\($0) 条").tag($0) }
                    }.labelsHidden().monospacedDigit().fixedSize()
                }
            }
            PreferenceCard("隐私") {
                PreferenceRow("已识别的密码管理器") { HandworkBadge(text: "始终排除", icon: "lock.fill") }
                PreferenceRule()
                VStack(alignment: .leading, spacing: 9) {
                    Text("其他排除应用").font(HandworkStyle.rowTitle).foregroundStyle(HandworkStyle.textPrimary)
                    ClipTextInput(label: "其他排除应用", text: $excluded, prompt: "每行一个 Bundle ID")
                        .frame(height: 64)
                    HStack {
                        Button("选择应用…", action: chooseExcludedApplications)
                            .buttonStyle(HandworkSecondaryButtonStyle())
                        Spacer()
                        Button("保存") { saveExclusions(excluded) }
                            .buttonStyle(HandworkPrimaryButtonStyle())
                            .disabled(ClipCapturePolicy.customExclusions(in: excluded) == controller.customExclusions)
                    }
                }
                .padding(16)
            }
            PreferenceCard {
                PreferenceRow("剪贴板历史") {
                    Button("清空历史…") { if let window = hostWindow() { controller.confirmClear(from: window) } }
                        .buttonStyle(HandworkDestructiveButtonStyle())
                        .disabled(controller.history.isEmpty)
                }
            }
            if !controller.status.isEmpty { HandworkStatusBanner(tone: .danger, message: controller.status) }
        }
    }

    private func saveExclusions(_ text: String) {
        excluded = ClipCapturePolicy.customExclusions(in: text).joined(separator: "\n")
        controller.setPreference(excluded, key: ClipPref.excluded)
    }

    private func chooseExcludedApplications() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.directoryURL = FileManager.default.urls(for: .applicationDirectory, in: .localDomainMask).first
        panel.prompt = "排除"
        guard panel.runModal() == .OK else { return }
        let identifiers = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
        saveExclusions(([excluded] + identifiers).joined(separator: "\n"))
    }
}

private struct ClipTextInput: View {
    let label: String
    @Binding var text: String
    var prompt: String? = nil

    var body: some View {
        TextEditor(text: $text)
            .textEditorStyle(.plain)
            .scrollContentBackground(.hidden)
            .overlay(alignment: .topLeading) {
                if text.isEmpty, let prompt {
                    Text(verbatim: prompt).font(HandworkStyle.bodyFont)
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .padding(.leading, 5)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .accessibilityLabel(label)
            .accessibilityHint(prompt ?? "")
            .modifier(PreferenceInputStyle())
    }
}

struct ClipEditor: View {
    @ObservedObject var controller: ClipboardController
    let cancel: () -> Void
    let save: (String, String, String) -> Void
    @State private var title: String
    @State private var group: String
    @State private var text: String

    init(item: ClipItem?, group: String = "常用", controller: ClipboardController, cancel: @escaping () -> Void, save: @escaping (String, String, String) -> Void) {
        self.controller = controller
        self.cancel = cancel
        self.save = save
        _title = State(initialValue: item?.name ?? "")
        _group = State(initialValue: item?.group ?? group)
        _text = State(initialValue: item?.text ?? "")
    }
    private func field(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: label).font(HandworkStyle.rowTitle).accessibilityHidden(true)
            TextField("", text: text)
                .accessibilityLabel(label)
                .modifier(PreferenceInputStyle())
        }
    }

    var body: some View {
        let tooLarge = text.utf8.count > 64 * 1024
        VStack(alignment: .leading, spacing: 10) {
            HandworkCard(padding: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        field("片段名称", text: $title)
                        HStack(alignment: .bottom, spacing: 3) {
                            field("分组", text: $group)
                            if !controller.snippetLibrary.groups.isEmpty {
                                Menu {
                                    ForEach(controller.snippetLibrary.groups) { folder in
                                        Button(folder.name) { group = folder.name }
                                    }
                                } label: { Image(systemName: "chevron.down") }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                                .accessibilityLabel("选择已有分组").help("选择已有分组").padding(.bottom, 7)
                            }
                        }.frame(width: 133)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("片段内容").font(HandworkStyle.rowTitle).accessibilityHidden(true)
                            Spacer()
                            Text("\(text.count) 字").font(HandworkStyle.micro)
                                .foregroundStyle(tooLarge ? HandworkStyle.dangerInk : HandworkStyle.textSecondary)
                        }
                        ClipTextInput(label: "片段内容", text: $text)
                    }
                }
            }
            if tooLarge {
                HandworkStatusBanner(tone: .danger, message: ClipStoreError.tooLarge.localizedDescription)
            } else if !controller.status.isEmpty {
                HandworkStatusBanner(tone: .danger, message: controller.status)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("取消", action: cancel)
                    .buttonStyle(HandworkSecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button("保存") { save(title, group, text) }
                    .buttonStyle(HandworkPrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                    .disabled(tooLarge || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .foregroundStyle(HandworkStyle.textPrimary)
        .tint(HandworkStyle.accent)
        .background(HandworkStyle.canvas)
    }
}
