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
        .handworkSlimScrollbars()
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
            PreferenceCard("手机剪贴板互通") {
                PreferenceSwitch(
                    title: "启用手机剪贴板互通",
                    detail: "手机连接到同一局域网后，双向同步剪贴板并在快捷面板「手机」栏快速取用。",
                    icon: "monitor-smartphone",
                    enabled: Binding(
                        get: { controller.phoneSyncConfig.enabled },
                        set: { value in controller.updatePhoneSyncConfig { $0.enabled = value } }
                    )
                )
                if controller.phoneSyncConfig.enabled {
                    PreferenceRule()
                    PreferenceRow("最大跨端历史数量", detail: "同时约束电脑与手机端保存的跨端剪贴板上限") {
                        Picker("最大跨端历史数量", selection: Binding(
                            get: { controller.phoneSyncConfig.maxHistoryCount },
                            set: { count in controller.updatePhoneSyncConfig { $0.maxHistoryCount = count } }
                        )) {
                            ForEach(ClipboardSyncConfig.maxHistoryOptions, id: \.self) { count in
                                Text("\(count) 条").tag(count)
                            }
                        }
                        .labelsHidden().monospacedDigit().fixedSize()
                    }
                    PreferenceRule()
                    PreferenceRow("同步内容类型", detail: "按需开启或关闭参与跨端同步的数据格式") {
                        HStack(spacing: 12) {
                            Toggle("文本", isOn: Binding(
                                get: { controller.phoneSyncConfig.syncText },
                                set: { v in controller.updatePhoneSyncConfig { $0.syncText = v } }
                            ))
                            Toggle("图片", isOn: Binding(
                                get: { controller.phoneSyncConfig.syncImage },
                                set: { v in controller.updatePhoneSyncConfig { $0.syncImage = v } }
                            ))
                            Toggle("视频", isOn: Binding(
                                get: { controller.phoneSyncConfig.syncVideo },
                                set: { v in controller.updatePhoneSyncConfig { $0.syncVideo = v } }
                            ))
                        }
                        .toggleStyle(.checkbox)
                        .font(HandworkStyle.bodyFont)
                    }
                    PreferenceRule()
                    PreferenceSwitch(
                        title: "同步常用片段到手机",
                        detail: "开启后手机端快捷输入悬浮窗与键盘面板可直接取用电脑上的常用片段。",
                        icon: "bookmark",
                        enabled: Binding(
                            get: { controller.phoneSyncConfig.syncSnippets },
                            set: { v in controller.updatePhoneSyncConfig { $0.syncSnippets = v } }
                        )
                    )
                    if !controller.phoneHistory.isEmpty {
                        PreferenceRule()
                        PreferenceRow("已接收手机剪贴记录", detail: "当前共保存 \(controller.phoneHistory.count) 条来自手机的记录") {
                            Button("清空手机记录") { controller.clearPhoneClipHistory() }
                                .buttonStyle(HandworkDestructiveButtonStyle())
                        }
                    }
                }
            }
            PreferenceCard("隐私") {
                PreferenceRow("已识别的密码管理器") { HandworkBadge(text: "始终排除", icon: "lock") }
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

/// 窗口关闭与退出应用使用同一份草稿，保存期间不接受重复提交或新的编辑。
@MainActor
final class SnippetEditorDraft: ObservableObject {
    private let original: ClipItem?
    private let initialGroup: String
    private let initialText: String
    @Published var title: String
    @Published var group: String
    @Published var text: String
    @Published private(set) var saving = false
    @Published private(set) var failure = ""
    @Published private(set) var conflict = false
    private(set) var savedID: UUID?

    init(item: ClipItem?, group: String, prefilledText: String? = nil) {
        original = item
        initialGroup = item?.group ?? group
        let resolvedText = item?.text ?? prefilledText ?? ""
        initialText = resolvedText
        title = item?.name ?? ""
        self.group = initialGroup
        text = resolvedText
    }

    var hasChanges: Bool {
        savedID == nil && (title != (original?.name ?? "") || group != initialGroup || text != initialText)
    }
    var tooLarge: Bool { text.utf8.count > 64 * 1024 }
    var canSave: Bool {
        !saving && savedID == nil && !tooLarge && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func save(using controller: ClipboardController, finish: @escaping @MainActor () -> Void) {
        guard canSave else { return }
        saving = true
        failure = ""
        let prior = conflict ? nil : original
        let title = title, group = group, text = text
        controller.changeSnippets({ store in
            try store.saveSnippet(id: prior?.id, text: text, name: title, group: group, replacing: prior)
        }) { [weak self] result in
            guard let self else { return }
            self.saving = false
            switch result {
            case .success(let id):
                self.savedID = id
                finish()
            case .failure(let error):
                if case SnippetError.changed = error { self.conflict = true }
                self.failure = error.localizedDescription
            }
        }
    }
}

struct ClipEditor: View {
    @ObservedObject var controller: ClipboardController
    @ObservedObject var draft: SnippetEditorDraft
    let cancel: () -> Void
    let finish: () -> Void

    private func save() { draft.save(using: controller, finish: finish) }

    private func field(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: label).font(HandworkStyle.rowTitle).accessibilityHidden(true)
            TextField("", text: text)
                .accessibilityLabel(label)
                .modifier(PreferenceInputStyle())
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HandworkCard(padding: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        field("片段名称", text: $draft.title)
                        HStack(alignment: .bottom, spacing: 3) {
                            field("分组", text: $draft.group)
                            if !controller.snippetLibrary.groups.isEmpty {
                                Menu {
                                    ForEach(controller.snippetLibrary.groups) { folder in
                                        Button(folder.name) { draft.group = folder.name }
                                    }
                                } label: { HandworkIcon("chevron-down", size: 12) }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                                .accessibilityLabel("选择已有分组").help("选择已有分组").padding(.bottom, 7)
                            }
                        }.frame(width: 133)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("片段内容").font(HandworkStyle.rowTitle).accessibilityHidden(true)
                            Spacer()
                            Text("\(draft.text.count) 字").font(HandworkStyle.micro).monospacedDigit()
                                .foregroundStyle(draft.tooLarge ? HandworkStyle.dangerInk : HandworkStyle.textSecondary)
                        }
                        ClipTextInput(label: "片段内容", text: $draft.text)
                    }
                }
            }
            if draft.tooLarge {
                HandworkStatusBanner(tone: .danger, message: ClipStoreError.tooLarge.localizedDescription)
            } else if !draft.failure.isEmpty {
                HandworkStatusBanner(tone: .danger, message: draft.failure)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("取消", action: cancel)
                    .buttonStyle(HandworkSecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button(draft.saving ? "正在保存…" : (draft.conflict ? "保存为副本" : "保存"), action: save)
                    .buttonStyle(HandworkPrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                    .disabled(!draft.canSave)
            }
        }
        .background {
            Button("保存片段", action: save)
                .keyboardShortcut("s").disabled(!draft.canSave)
                .frame(width: 0, height: 0).opacity(0).focusable(false).accessibilityHidden(true)
        }
        .disabled(draft.saving)
        .padding(14)
        .foregroundStyle(HandworkStyle.textPrimary)
        .tint(HandworkStyle.accent)
        .background(HandworkStyle.canvas)
    }
}
