import PuarShared
import SwiftUI
import UIKit

// ─── 一、澎湃纸感 × iOS 18 旗舰级统一设置中心

/// Puar iOS 统一设置中心：20pt 无框纯白分组浮卡浮于暖纸画布之上，每行配备 32pt 连续圆角柔底图标徽章。
struct SettingsView: View {
    @Bindable var viewModel: PuarMobileViewModel
    @Bindable private var themeManager = HandworkThemeManager.shared

    @Environment(\.dismiss) private var dismiss

    @State private var storageSummary = PuarLocalStorageSummary()
    @State private var isEditingPhoneNameAlert = false
    @State private var phoneNameDraft = ""
    @State private var currentDisplayName = ""

    private var isAnySyncRunning: Bool {
        viewModel.isSyncingNotes || viewModel.isSyncingClipboard
    }

    private var appVersionText: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.0.0"
        return "v\(short)"
    }

    var body: some View {
        let _ = themeManager.accentRGB

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // 分组一：我的电脑与跨端连接
                    settingsGroup(title: "我的电脑与跨端连接") {
                        connectionCardContent
                    }

                    // 分组二：剪贴板与快捷输入
                    settingsGroup(title: "剪贴板与快捷输入") {
                        clipboardAndKeyboardContent
                    }

                    // 分组三：外观与体验
                    settingsGroup(
                        title: "外观与体验",
                        footer: "主题色将自动同步至「Puar 速贴键盘」扩展，浅色暖纸与深炭画布随系统自动切换。"
                    ) {
                        appearanceContent
                    }

                    // 分组四：数据与本地存储
                    settingsGroup(
                        title: "数据与本地存储",
                        footer: "本地合计占用 \(PuarFormatters.formatBytes(storageSummary.totalBytes)) · 所有同步与快传均在局域网内端到端直连完成，不经过任何云端。"
                    ) {
                        dataAndStorageContent
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .background(HandworkStyle.canvas.ignoresSafeArea())
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(HandworkStyle.inkAccent)
                }
            }
            .alert("修改本机显示名", isPresented: $isEditingPhoneNameAlert) {
                TextField("例如 我的 iPhone", text: $phoneNameDraft)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    let cleaned = phoneNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleaned.isEmpty else { return }
                    viewModel.updatePhoneDisplayName(cleaned)
                    currentDisplayName = cleaned
                }
            } message: {
                Text("此名称将展示在电脑端快传设备列表与跨端剪贴板来源中。")
            }
            .onAppear {
                currentDisplayName = viewModel.currentPhoneName
                storageSummary = viewModel.computeLocalStorageSummary()
            }
            .onChange(of: viewModel.isSyncingNotes) { _, syncing in
                if !syncing {
                    storageSummary = viewModel.computeLocalStorageSummary()
                }
            }
        }
        .tint(HandworkStyle.accent)
    }

    // ─── 分组浮卡外壳

    private func settingsGroup<Content: View>(
        title: String,
        footer: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(HandworkStyle.textTertiary)
                .padding(.horizontal, 10)

            HandworkCard(padding: 0, cornerRadius: 20) {
                VStack(spacing: 0) {
                    content()
                }
            }

            if let footer {
                Text(verbatim: footer)
                    .font(.system(size: 12))
                    .foregroundStyle(HandworkStyle.textTertiary)
                    .lineSpacing(2)
                    .padding(.horizontal, 10)
                    .padding(.top, 1)
            }
        }
    }

    /// 32pt 连续圆角（Squircle）柔底图标徽章。
    private func squircleBadge(symbol: String, tone: HandworkTone) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(tone.fill)
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tone.ink)
        }
        .frame(width: 32, height: 32)
        .accessibilityHidden(true)
    }

    private var rowDivider: some View {
        HandworkDivider()
            .padding(.leading, 58)
            .opacity(0.65)
    }

    // ─── 分组一：我的电脑与跨端连接

    private var connectionCardContent: some View {
        let meta = connectionRowMeta(for: viewModel.connectionState)

        return Group {
            NavigationLink {
                PairingSheetView(viewModel: viewModel, isStandaloneSheet: false)
            } label: {
                HStack(spacing: 12) {
                    squircleBadge(symbol: meta.symbol, tone: meta.tone)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(verbatim: meta.title)
                                .font(.system(size: 15.5, weight: .semibold))
                                .foregroundStyle(HandworkStyle.textPrimary)
                                .lineLimit(1)

                            if let statusTag = meta.statusTag {
                                HandworkBadge(text: statusTag, tone: meta.tone, dot: meta.showDot)
                            }
                        }

                        Text(verbatim: meta.subtitle)
                            .font(.system(size: 12.5))
                            .foregroundStyle(HandworkStyle.textSecondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }

                    Spacer(minLength: 6)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textTertiary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            rowDivider

            Button {
                phoneNameDraft = currentDisplayName.isEmpty ? viewModel.currentPhoneName : currentDisplayName
                isEditingPhoneNameAlert = true
            } label: {
                HStack(spacing: 12) {
                    squircleBadge(symbol: "iphone.gen3", tone: .link)

                    Text("本机显示名")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(HandworkStyle.textPrimary)

                    Spacer(minLength: 8)

                    Text(verbatim: currentDisplayName.isEmpty ? viewModel.currentPhoneName : currentDisplayName)
                        .font(.system(size: 14))
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textTertiary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func connectionRowMeta(for state: PuarConnectionState) -> (
        symbol: String,
        tone: HandworkTone,
        title: String,
        subtitle: String,
        statusTag: String?,
        showDot: Bool
    ) {
        switch state {
        case let .connected(comp, host, port):
            return (
                "laptopcomputer",
                .accent,
                comp.deviceName,
                "已连接 · \(host):\(port) · 保存至 \(comp.saveDirName)",
                "在线",
                true
            )
        case let .verifying(paired, host):
            return (
                "lock.shield.fill",
                .warning,
                paired.deviceName,
                "正在验证节点 \(host) 的安全信任令牌…",
                "握手中",
                false
            )
        case let .searching(paired, _):
            return (
                "dot.radiowaves.left.and.right",
                .warning,
                paired.deviceName,
                "正在自动寻回电脑 · 点此管理或扫码换绑",
                "重连中",
                false
            )
        case let .paused(paired):
            return (
                "pause.circle.fill",
                .neutral,
                paired?.deviceName ?? "跨端连接已暂停",
                "同网自动互通已暂停 · 点此一键恢复连接",
                "已暂停",
                false
            )
        case let .authRevoked(previous, _):
            return (
                "exclamationmark.shield.fill",
                .danger,
                previous.deviceName,
                "电脑端信任凭证已失效 · 点此重新扫码绑定",
                "需重绑",
                false
            )
        case .unpaired:
            let nearbyCount = viewModel.discoveredComputers.count
            return (
                "laptopcomputer.and.iphone",
                .accent,
                "连接我的 Mac",
                nearbyCount > 0
                    ? "附近发现 \(nearbyCount) 台 Mac · 一次授权，此后同网自动直连"
                    : "一次授权，此后同网自动直连互传与同步",
                nearbyCount > 0 ? "附近在线" : nil,
                nearbyCount > 0
            )
        }
    }

    // ─── 分组二：剪贴板与快捷输入

    private var clipboardAndKeyboardContent: some View {
        let cfg = viewModel.clipboardSnapshot.config

        return Group {
            HStack(alignment: .center, spacing: 12) {
                squircleBadge(symbol: "doc.on.clipboard", tone: cfg.enabled ? .media : .warning)

                VStack(alignment: .leading, spacing: 3) {
                    Text("电脑主控同步策略")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(HandworkStyle.textPrimary)

                    Text(verbatim: clipboardPolicySummaryText(cfg))
                        .font(.system(size: 12.5))
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13.5)

            rowDivider

            NavigationLink {
                KeyboardSetupGuideContentView()
            } label: {
                HStack(spacing: 12) {
                    squircleBadge(symbol: "keyboard", tone: .snippet)

                    VStack(alignment: .leading, spacing: 2.5) {
                        Text("Puar 速贴键盘")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(HandworkStyle.textPrimary)
                        Text("在微信、备忘录等任意输入框一键上屏")
                            .font(.system(size: 12.5))
                            .foregroundStyle(HandworkStyle.textSecondary)
                    }

                    Spacer(minLength: 6)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textTertiary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13.5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func clipboardPolicySummaryText(_ config: ClipboardSyncConfig) -> String {
        guard config.enabled else {
            return "电脑端暂未开启手机剪贴板互通，请在 Mac 端 Puar 设置中开启。"
        }
        var types: [String] = []
        if config.syncText { types.append("文本") }
        if config.syncImage { types.append("图片") }
        if config.syncVideo { types.append("视频") }
        let typesText = types.isEmpty ? "未勾选类型" : types.joined(separator: "/")
        let snippetText = config.syncSnippets ? "常用片段已同步" : "常用片段未开启"
        return "上限 \(config.normalizedMaxCount) 条 · \(typesText) · \(snippetText)"
    }

    // ─── 分组三：外观与体验

    private var appearanceContent: some View {
        Group {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    squircleBadge(symbol: "paintpalette.fill", tone: .accent)

                    Text("主题色")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(HandworkStyle.textPrimary)

                    Spacer()

                    Text(themeManager.currentPresetName)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(HandworkStyle.inkAccent)
                }

                HandworkCompactAccentChooser()
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            rowDivider

            HStack(spacing: 12) {
                squircleBadge(symbol: "circle.lefthalf.filled", tone: .violet)

                Text("外观模式")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(HandworkStyle.textPrimary)

                Spacer()

                Text("自动跟随系统")
                    .font(.system(size: 14))
                    .foregroundStyle(HandworkStyle.textSecondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
        }
    }

    // ─── 分组四：数据与本地存储

    private var dataAndStorageContent: some View {
        Group {
            Button {
                viewModel.triggerManualFullSync()
                Task {
                    try? await Task.sleep(for: .milliseconds(600))
                    storageSummary = viewModel.computeLocalStorageSummary()
                }
            } label: {
                HStack(spacing: 12) {
                    squircleBadge(symbol: "arrow.triangle.2.circlepath", tone: .accent)

                    Text(isAnySyncRunning ? "正在全量双向同步…" : "立即全量双向同步")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(HandworkStyle.inkAccent)

                    Spacer()

                    if isAnySyncRunning {
                        ProgressView()
                            .controlSize(.small)
                            .tint(HandworkStyle.accent)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13.5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isAnySyncRunning)

            rowDivider

            storageOverviewRow(
                icon: "doc.richtext",
                tone: .snippet,
                title: "Markdown 笔记与图床",
                detail: "\(storageSummary.noteCount) 篇笔记 · \(storageSummary.noteMediaCount) 项媒体",
                sizeText: PuarFormatters.formatBytes(storageSummary.notesVaultTotalBytes)
            )

            rowDivider

            storageOverviewRow(
                icon: "folder.fill",
                tone: .link,
                title: "已接收快传文件",
                detail: "\(storageSummary.receivedFileCount) 个文件",
                sizeText: PuarFormatters.formatBytes(storageSummary.receivedFileBytes)
            )

            rowDivider

            storageOverviewRow(
                icon: "photo.on.rectangle",
                tone: .media,
                title: "剪贴板媒体缓存",
                detail: "\(storageSummary.clipboardMediaCount) 项缓存",
                sizeText: PuarFormatters.formatBytes(storageSummary.clipboardMediaBytes)
            )

            rowDivider

            HStack(spacing: 12) {
                squircleBadge(symbol: "leaf.fill", tone: .accent)

                Text("关于 Puar")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(HandworkStyle.textPrimary)

                Spacer()

                Text("Sync v2 · \(appVersionText)")
                    .font(.system(size: 13.5).monospacedDigit())
                    .foregroundStyle(HandworkStyle.textSecondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
        }
    }

    private func storageOverviewRow(
        icon: String,
        tone: HandworkTone,
        title: String,
        detail: String,
        sizeText: String
    ) -> some View {
        HStack(spacing: 12) {
            squircleBadge(symbol: icon, tone: tone)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(HandworkStyle.textPrimary)
                Text(verbatim: detail)
                    .font(.system(size: 12))
                    .foregroundStyle(HandworkStyle.textSecondary)
            }

            Spacer(minLength: 8)

            Text(verbatim: sizeText)
                .font(.system(size: 13.5, weight: .medium).monospacedDigit())
                .foregroundStyle(HandworkStyle.textSecondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12.5)
    }
}

// ─── 二、Puar 速贴键盘 3 步开启引导页（支持二级推入与独立 Sheet 复用）

/// 独立弹窗版「Puar 速贴键盘」开启指南。
struct KeyboardSetupGuideSheetView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            KeyboardSetupGuideContentView()
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") {
                            dismiss()
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(HandworkStyle.inkAccent)
                    }
                }
        }
        .presentationDetents([.fraction(0.80), .large])
        .presentationDragIndicator(.visible)
    }
}

/// Puar 跨端速贴键盘 3 步图文开启引导内容页。
struct KeyboardSetupGuideContentView: View {
    private struct GuideStep: Identifiable {
        let id: Int
        let badge: String
        let symbol: String
        let tone: HandworkTone
        let title: String
        let detail: String
    }

    private let steps: [GuideStep] = [
        GuideStep(
            id: 1,
            badge: "第 1 步",
            symbol: "gearshape.2.fill",
            tone: .accent,
            title: "进入系统键盘设置",
            detail: "打开 iOS「设置 → 通用 → 键盘 → 键盘」，查看本机已安装的输入法列表。"
        ),
        GuideStep(
            id: 2,
            badge: "第 2 步",
            symbol: "keyboard.badge.ellipsis",
            tone: .link,
            title: "添加「Puar 跨端速贴」键盘",
            detail: "轻点「添加新键盘…」，在第三方键盘栏选择「Puar」，之后在任意输入框按左下角地球键即可切换。"
        ),
        GuideStep(
            id: 3,
            badge: "第 3 步",
            symbol: "wifi.circle.fill",
            tone: .snippet,
            title: "开启「允许完全访问」直连同步",
            detail: "在键盘列表中点进 Puar 并开启「允许完全访问」，即可在键盘内局域网直连 Mac 实时拉取剪贴板与高清截图。"
        )
    ]

    var body: some View {
        let _ = HandworkThemeManager.shared.accentRGB

        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 13) {
                        HandworkIconTile(
                            symbol: "keyboard.fill",
                            tone: .accent,
                            size: 48,
                            cornerRadius: 14,
                            symbolSize: 21
                        )

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Puar 速贴键盘")
                                .font(.system(size: 19, weight: .bold))
                                .foregroundStyle(HandworkStyle.textPrimary)
                            Text("无需切回主应用，在微信、浏览器、备忘录一键上屏电脑剪贴板与常用片段")
                                .font(HandworkStyle.caption)
                                .foregroundStyle(HandworkStyle.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.bottom, 4)

                    ForEach(steps) { step in
                        HandworkCard(padding: 15) {
                            HStack(alignment: .top, spacing: 12) {
                                HandworkIconTile(
                                    symbol: step.symbol,
                                    tone: step.tone,
                                    size: 40,
                                    cornerRadius: 11,
                                    symbolSize: 17
                                )

                                VStack(alignment: .leading, spacing: 4.5) {
                                    HStack(spacing: 6) {
                                        HandworkBadge(text: step.badge, tone: step.tone)
                                        Text(verbatim: step.title)
                                            .font(HandworkStyle.cardTitle)
                                            .foregroundStyle(HandworkStyle.textPrimary)
                                    }

                                    Text(verbatim: step.detail)
                                        .font(HandworkStyle.bodyFont)
                                        .foregroundStyle(HandworkStyle.textSecondary)
                                        .lineSpacing(2.5)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }

            VStack(spacing: 8) {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(settingsURL)
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "arrow.up.forward.app.fill")
                            .font(.system(size: 14.5, weight: .semibold))
                        Text("一键打开系统设置")
                            .font(.system(size: 15.5, weight: .semibold))
                    }
                    .foregroundStyle(HandworkStyle.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(HandworkStyle.accent, in: Capsule())
                    .shadow(color: HandworkStyle.accent.opacity(0.32), radius: 10, y: 4)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(HandworkStyle.canvas)
        }
        .background(HandworkStyle.canvas.ignoresSafeArea())
        .navigationTitle("Puar 速贴键盘")
        .navigationBarTitleDisplayMode(.inline)
    }
}
