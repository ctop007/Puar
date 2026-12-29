import AVFoundation
import PuarShared
import SwiftUI
import UIKit

// ─── 一、跨端配对与设置中心主视图

/// 跨端配对授权、动态主题外观与同网自动重连设置中心。
struct PairingSheetView: View {
    @Bindable var viewModel: PuarMobileViewModel
    @Bindable private var themeManager = HandworkThemeManager.shared

    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // 本机身份编辑状态
    @State private var isEditingPhoneName = false
    @State private var displayPhoneName = ""
    @State private var phoneNameDraft = ""

    // 扫码取景与雷达动效状态
    @State private var showCameraScanner = false
    @State private var cameraFallbackReason: String?
    @State private var radarAnimating = false
    @State private var onlinePulse = false
    @State private var scanBeamDown = false

    // 附近电脑配对与六位数字密码舱状态
    @State private var selectedComputerForPasscode: DiscoveredComputer?
    @State private var passcodeDigits = ""
    @FocusState private var isPasscodeFieldFocused: Bool

    // 手动连接折叠抽屉状态
    @State private var isManualDrawerExpanded = false
    @State private var manualAddress = ""
    @State private var manualPasscode = ""
    @State private var qrLinkInput = ""

    // 全局异步交互与错误反馈状态
    @State private var isBusy = false
    @State private var errorMessage: String?

    var body: some View {
        // 订阅动态主题色变更以实时刷新全页色调
        let _ = themeManager.accentRGB

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    appearanceAndIdentityCard

                    connectionHeroCard

                    if showCameraScanner {
                        qrScannerCard
                            .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                    }

                    if let errorMessage {
                        errorBannerCard(message: errorMessage)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    nearbyComputersCard

                    manualConnectDrawerCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(HandworkStyle.canvas.ignoresSafeArea())
            .navigationTitle("配对与跨端设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        viewModel.triggerImmediateReconnect()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(HandworkStyle.textSecondary)
                    }
                    .accessibilityLabel("立即重新探测局域网设备")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(HandworkStyle.inkAccent)
                }
            }
            .onAppear {
                let currentName = viewModel.currentPhoneName
                displayPhoneName = currentName
                phoneNameDraft = currentName
                evaluateInitialCameraSupport()
                viewModel.triggerImmediateReconnect(userInitiated: false)

                if !reduceMotion {
                    withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                        onlinePulse = true
                    }
                    withAnimation(.easeOut(duration: 2.2).repeatForever(autoreverses: false)) {
                        radarAnimating = true
                    }
                }
            }
        }
    }

    // ─── 二、顶部外观与本机身份卡

    private var appearanceAndIdentityCard: some View {
        HandworkCard(padding: 15) {
            VStack(alignment: .leading, spacing: 13) {
                // 品牌主题色选择区
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 8) {
                        Text("品牌主题色")
                            .font(HandworkStyle.cardTitle)
                            .foregroundStyle(HandworkStyle.textPrimary)

                        HandworkBadge(
                            text: themeManager.currentPresetName,
                            icon: "paintpalette.fill",
                            tone: .accent
                        )

                        Spacer(minLength: 4)

                        Text("跨端与键盘同步")
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textTertiary)
                    }

                    HandworkAccentChooser()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 2)
                }

                HandworkDivider()

                // 本机名称即点即改区
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 11) {
                        HandworkIconTile(
                            symbol: "iphone.gen3",
                            tone: .accent,
                            size: 38,
                            cornerRadius: 10,
                            symbolSize: 16.5
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            Text("本机显示名称")
                                .font(HandworkStyle.caption)
                                .foregroundStyle(HandworkStyle.textTertiary)

                            Text(displayPhoneName.isEmpty ? viewModel.currentPhoneName : displayPhoneName)
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(HandworkStyle.textPrimary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                if !isEditingPhoneName {
                                    phoneNameDraft = displayPhoneName.isEmpty ? viewModel.currentPhoneName : displayPhoneName
                                    isEditingPhoneName = true
                                } else {
                                    isEditingPhoneName = false
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: isEditingPhoneName ? "chevron.up" : "pencil")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(isEditingPhoneName ? "收起" : "编辑")
                            }
                        }
                        .buttonStyle(HandworkSecondaryButtonStyle(compact: true))
                    }

                    if isEditingPhoneName {
                        HStack(spacing: 8) {
                            HandworkSoftField(
                                placeholder: "输入本机名称（例如 我的手机）",
                                text: $phoneNameDraft,
                                icon: "person.text.rectangle",
                                submitLabel: .done,
                                surfaceFill: HandworkStyle.canvas,
                                onSubmit: commitPhoneNameChange
                            )

                            Button("保存") {
                                commitPhoneNameChange()
                            }
                            .buttonStyle(HandworkPrimaryButtonStyle(compact: true))
                            .disabled(phoneNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
        }
    }

    private func commitPhoneNameChange() {
        let cleaned = phoneNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        viewModel.updatePhoneDisplayName(cleaned)
        displayPhoneName = cleaned
        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
            isEditingPhoneName = false
        }
    }

    // ─── 三、连接状态工作舱英雄卡

    @ViewBuilder
    private var connectionHeroCard: some View {
        switch viewModel.connectionState {
        case let .connected(comp, host, port):
            connectedHeroCard(computer: comp, host: host, port: port)

        case let .searching(paired, message):
            searchingHeroCard(paired: paired, message: message)

        case let .verifying(paired, candidateHost):
            verifyingHeroCard(paired: paired, candidateHost: candidateHost)

        case let .paused(paired):
            pausedHeroCard(paired: paired)

        case let .authRevoked(previous, reason):
            authRevokedHeroCard(previous: previous, reason: reason)

        case .unpaired:
            unpairedRadarHeroCard
        }
    }

    /// 已连接状态：桌面工作舱英雄卡。
    private func connectedHeroCard(computer: PairedComputer, host: String, port: UInt16) -> some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.panel)
        let hairline = HandworkStyle.hairline(scale)

        return VStack(alignment: .leading, spacing: 14) {
            // 顶部在线呼吸脉冲状态行
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(HandworkStyle.accent.opacity(0.26))
                            .frame(width: 15, height: 15)
                            .scaleEffect(onlinePulse ? 1.18 : 0.76)

                        Circle()
                            .fill(HandworkStyle.accent)
                            .frame(width: 7.5, height: 7.5)
                    }
                    .frame(width: 15, height: 15)

                    Text("同网高速互通 · 免密信任已生效")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(HandworkStyle.inkAccent)
                }
                .padding(.horizontal, 9.5)
                .padding(.vertical, 4.5)
                .background(HandworkStyle.surface.opacity(0.82), in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(HandworkStyle.accent.opacity(0.26), lineWidth: hairline)
                }

                Spacer(minLength: 4)

                Button {
                    toggleScannerDrawer()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(showCameraScanner ? "收起扫码" : "切换电脑")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(HandworkStyle.inkAccent)
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 4.5)
                    .background(HandworkStyle.surface.opacity(0.75), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            // 电脑身份与地址目录徽章
            HStack(alignment: .center, spacing: 13) {
                HandworkIconTile(
                    symbol: "laptopcomputer",
                    tone: .accent,
                    size: 48,
                    cornerRadius: 13,
                    symbolSize: 21,
                    customFill: HandworkStyle.surface.opacity(0.92)
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text(computer.deviceName)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        HandworkBadge(
                            text: "\(host):\(port)",
                            icon: "wifi",
                            tone: .neutral
                        )

                        HandworkBadge(
                            text: "保存至 \(computer.saveDirName)",
                            icon: "folder.fill",
                            tone: .accent
                        )
                    }
                }
            }

            HandworkDivider()
                .opacity(0.7)

            // 底部三个精致操作按钮
            HStack(spacing: 8) {
                Button {
                    viewModel.triggerManualFullSync()
                } label: {
                    HStack(spacing: 4.5) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("立即全量同步")
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(HandworkPrimaryButtonStyle(compact: true))

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    viewModel.setConnectionPaused(true)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "pause.circle")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("暂停连接")
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(HandworkSecondaryButtonStyle(compact: true))

                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    viewModel.unbindPairedComputer()
                } label: {
                    Text("解除绑定")
                        .lineLimit(1)
                }
                .buttonStyle(HandworkDestructiveButtonStyle(compact: true))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            shape.fill(
                LinearGradient(
                    colors: [
                        HandworkStyle.softAccent,
                        HandworkStyle.softAccent.opacity(0.45),
                        HandworkStyle.surface
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }
        .overlay {
            shape.strokeBorder(HandworkStyle.accent.opacity(0.35), lineWidth: hairline)
                .allowsHitTesting(false)
        }
    }

    /// 寻找重连状态卡。
    private func searchingHeroCard(paired: PairedComputer, message: String) -> some View {
        HandworkCard(
            padding: 15,
            fill: HandworkStyle.surface,
            stroke: HandworkStyle.warning.opacity(0.35)
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    HandworkIconTile(
                        symbol: "dot.radiowaves.left.and.right",
                        tone: .warning,
                        size: 44,
                        cornerRadius: 12,
                        symbolSize: 19
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(paired.deviceName)
                                .font(.system(size: 16.5, weight: .bold))
                                .foregroundStyle(HandworkStyle.textPrimary)
                                .lineLimit(1)

                            HandworkBadge(text: "自动寻回中", tone: .warning, dot: true)
                        }

                        Text(message)
                            .font(HandworkStyle.bodyFont)
                            .foregroundStyle(HandworkStyle.textSecondary)

                        if !paired.primaryHost.isEmpty {
                            Text("最近节点：\(paired.primaryHost):\(paired.port)")
                                .font(HandworkStyle.caption)
                                .foregroundStyle(HandworkStyle.textTertiary)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        viewModel.triggerImmediateReconnect()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("立即探测重连")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle(compact: true))

                    Button {
                        toggleScannerDrawer()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "qrcode.viewfinder")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(showCameraScanner ? "收起扫码" : "扫码重绑")
                        }
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle(compact: true))

                    Button("解除绑定") {
                        viewModel.unbindPairedComputer()
                    }
                    .buttonStyle(HandworkDestructiveButtonStyle(compact: true))
                }
            }
        }
    }

    /// 握手中验证状态卡。
    private func verifyingHeroCard(paired: PairedComputer, candidateHost: String) -> some View {
        HandworkCard(padding: 15, stroke: HandworkStyle.accent.opacity(0.28)) {
            HStack(spacing: 12) {
                ZStack {
                    HandworkIconTile(
                        symbol: "lock.shield.fill",
                        tone: .accent,
                        size: 44,
                        cornerRadius: 12,
                        symbolSize: 18
                    )
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text("正在免密握手验证…")
                            .font(HandworkStyle.cardTitle)
                            .foregroundStyle(HandworkStyle.textPrimary)
                        ProgressView()
                            .controlSize(.small)
                            .tint(HandworkStyle.accent)
                    }

                    Text("正在与「\(paired.deviceName)」(\(candidateHost)) 校验安全令牌")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                }
            }
        }
    }

    /// 已暂停连接状态卡。
    private func pausedHeroCard(paired: PairedComputer?) -> some View {
        HandworkCard(padding: 15) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    HandworkIconTile(
                        symbol: "pause.circle.fill",
                        tone: .neutral,
                        size: 44,
                        cornerRadius: 12,
                        symbolSize: 20
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("跨端自动连接已暂停")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(HandworkStyle.textPrimary)
                            HandworkBadge(text: "已挂起", tone: .neutral)
                        }

                        Text(
                            paired != nil
                                ? "已暂时挂起与「\(paired!.deviceName)」的同网自动互通，随时可一键恢复。"
                                : "当前已暂停局域网自动连接，恢复后将继续无感互通。"
                        )
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        viewModel.setConnectionPaused(false)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text("恢复同网自动连接")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle(compact: true))

                    if paired != nil {
                        Button("解除绑定") {
                            viewModel.unbindPairedComputer()
                        }
                        .buttonStyle(HandworkDestructiveButtonStyle(compact: true))
                    }
                }
            }
        }
    }

    /// 信任凭证失效状态卡。
    private func authRevokedHeroCard(previous: PairedComputer, reason: String) -> some View {
        HandworkCard(
            padding: 15,
            fill: HandworkStyle.dangerSoft.opacity(0.65),
            stroke: HandworkStyle.danger.opacity(0.35)
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    HandworkIconTile(
                        symbol: "exclamationmark.shield.fill",
                        tone: .danger,
                        size: 44,
                        cornerRadius: 12,
                        symbolSize: 20
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        Text("电脑端信任凭证已失效")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(HandworkStyle.dangerInk)

                        Text("「\(previous.deviceName)」已移除此手机授权：\(reason)")
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textSecondary)
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        viewModel.unbindPairedComputer()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            showCameraScanner = true
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "qrcode.viewfinder")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("清除并重新扫码配对")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle(compact: true))

                    Button("仅清除凭证") {
                        viewModel.unbindPairedComputer()
                    }
                    .buttonStyle(HandworkDestructiveButtonStyle(compact: true))
                }
            }
        }
    }

    /// 未配对状态：双环雷达脉冲视觉头与大尺寸扫码绑定主按钮。
    private var unpairedRadarHeroCard: some View {
        HandworkCard(padding: 18, cornerRadius: HandworkStyle.Radius.panel, elevated: true) {
            VStack(spacing: 14) {
                // 双环雷达脉冲视觉头
                ZStack {
                    // 外层扩散脉冲环
                    Circle()
                        .strokeBorder(HandworkStyle.accent.opacity(radarAnimating ? 0.0 : 0.30), lineWidth: 1.5)
                        .frame(width: 96, height: 96)
                        .scaleEffect(radarAnimating ? 1.16 : 0.72)

                    // 内层扩散涟漪环
                    Circle()
                        .fill(HandworkStyle.softAccent.opacity(radarAnimating ? 0.35 : 0.85))
                        .frame(width: 76, height: 76)
                        .scaleEffect(radarAnimating ? 1.06 : 0.86)

                    Circle()
                        .strokeBorder(HandworkStyle.accent.opacity(0.24), lineWidth: 1)
                        .frame(width: 74, height: 74)

                    // 中心渐变无线跨端徽章
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [HandworkStyle.accent, HandworkStyle.accentHover],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 52, height: 52)
                            .shadow(color: HandworkStyle.accent.opacity(0.28), radius: 8, y: 3)

                        Image(systemName: "laptopcomputer.and.iphone")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(HandworkStyle.onAccent)
                    }
                }
                .frame(height: 102)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)

                VStack(spacing: 6) {
                    Text("一次扫码授权，同网无感自动重连")
                        .font(.system(size: 17.5, weight: .bold))
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .multilineTextAlignment(.center)

                    Text("安全令牌加密存入系统钥匙串，此后处于同一局域网自动发现电脑并互通文件、待办笔记与剪贴板。")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                        .padding(.horizontal, 6)
                }

                // 大尺寸高质感扫码极速绑定主按钮
                Button {
                    toggleScannerDrawer()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: showCameraScanner ? "chevron.up.circle.fill" : "qrcode.viewfinder")
                            .font(.system(size: 16, weight: .semibold))
                        Text(showCameraScanner ? "收起扫码取景器" : "扫码极速绑定")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(showCameraScanner ? HandworkStyle.textPrimary : HandworkStyle.onAccent)
                    .background(
                        showCameraScanner ? HandworkStyle.softFill : HandworkStyle.accent,
                        in: HandworkStyle.shape(12)
                    )
                    .shadow(
                        color: showCameraScanner ? .clear : HandworkStyle.accent.opacity(0.24),
                        radius: 8,
                        y: 3
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func toggleScannerDrawer() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        errorMessage = nil
        evaluateInitialCameraSupport()
        withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
            showCameraScanner.toggle()
        }
    }

    // ─── 四、高颜值扫码相机卡片与无摄像头优雅插画卡

    private var qrScannerCard: some View {
        HandworkCard(padding: 15, elevated: true, stroke: HandworkStyle.accent.opacity(0.32)) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    HStack(spacing: 7) {
                        HandworkBadge(text: "扫码配对", icon: "qrcode.viewfinder", tone: .accent)
                        Text("对准电脑端快传二维码")
                            .font(HandworkStyle.cardTitle)
                            .foregroundStyle(HandworkStyle.textPrimary)
                    }

                    Spacer()

                    Button {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                            showCameraScanner = false
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(HandworkStyle.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭扫码取景框")
                }

                if let reason = cameraFallbackReason {
                    cameraUnavailableIllustrationCard(reason: reason)
                } else {
                    ZStack {
                        QRCodeCameraScannerRepresentable(
                            onDetected: { scanned in
                                handleScannedQRCode(scanned)
                            },
                            onCameraUnavailable: { reason in
                                withAnimation(.easeOut(duration: 0.2)) {
                                    cameraFallbackReason = reason
                                }
                            }
                        )
                        .frame(height: 236)

                        // 四角主题色取景框与往复微动效扫描光条
                        scannerViewportOverlay
                    }
                    .frame(height: 236)
                    .clipShape(HandworkStyle.shape(13))
                    .overlay {
                        HandworkStyle.shape(13)
                            .strokeBorder(HandworkStyle.strokeStrong, lineWidth: HandworkStyle.hairline(scale))
                    }
                    .onAppear {
                        scanBeamDown = false
                        guard !reduceMotion else { return }
                        withAnimation(.easeInOut(duration: 1.9).repeatForever(autoreverses: true)) {
                            scanBeamDown = true
                        }
                    }
                }
            }
        }
    }

    /// 叠加在相机实时画面之上的主题色四角折角框与往复扫描光条。
    private var scannerViewportOverlay: some View {
        let boxSize: CGFloat = 164

        return ZStack {
            // 四周微暗视觉聚焦渐变层
            Color.black.opacity(0.22)
                .allowsHitTesting(false)

            ZStack {
                // 四角圆润折角框
                ScannerCornerBracketsShape(cornerLength: 24, cornerRadius: 12)
                    .stroke(
                        HandworkStyle.accent,
                        style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round)
                    )
                    .frame(width: boxSize, height: boxSize)
                    .shadow(color: HandworkStyle.accent.opacity(0.45), radius: 4)

                // 上下往复微动效扫描光条
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [
                            HandworkStyle.accent.opacity(0.0),
                            HandworkStyle.accent.opacity(0.32),
                            HandworkStyle.accent.opacity(0.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(width: boxSize - 18, height: 18)
                    .overlay {
                        Capsule()
                            .fill(HandworkStyle.accent)
                            .frame(width: boxSize - 16, height: 2)
                            .shadow(color: HandworkStyle.accent.opacity(0.8), radius: 4)
                    }
                }
                .offset(y: scanBeamDown ? (boxSize * 0.38) : (-boxSize * 0.38))
            }

            // 底部提示胶囊
            VStack {
                Spacer()
                HStack(spacing: 5) {
                    if isBusy {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(.white)
                        Text("正在握手绑定…")
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("识别到配对二维码后将自动完成绑定")
                    }
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 5.5)
                .background(.black.opacity(0.52), in: Capsule())
                .padding(.bottom, 10)
            }
        }
        .allowsHitTesting(false)
    }

    /// 模拟器或无可用摄像头环境下的优雅引导插画卡。
    private func cameraUnavailableIllustrationCard(reason: String) -> some View {
        let shape = HandworkStyle.shape(13)

        return VStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                HandworkIconTile(
                    symbol: "camera.metering.unknown",
                    tone: .accent,
                    size: 54,
                    cornerRadius: 15,
                    symbolSize: 23
                )

                ZStack {
                    Circle()
                        .fill(HandworkStyle.surface)
                        .frame(width: 22, height: 22)
                    Image(systemName: "link.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(HandworkStyle.inkAccent)
                }
                .offset(x: 4, y: 4)
            }

            VStack(spacing: 5) {
                Text("当前环境无可用摄像头")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textPrimary)

                Text(reason)
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                   QrPairPayload.tryParse(clip) != nil {
                    qrLinkInput = clip
                }
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    showCameraScanner = false
                    isManualDrawerExpanded = true
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "link.badge.plus")
                        .font(.system(size: 12, weight: .semibold))
                    Text("展开手动输入与粘贴配对链接")
                }
            }
            .buttonStyle(HandworkSecondaryButtonStyle(compact: true))
        }
        .padding(.vertical, 18)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .background(HandworkStyle.canvas, in: shape)
        .overlay {
            shape.strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(scale))
        }
    }

    private func evaluateInitialCameraSupport() {
        let auth = AVCaptureDevice.authorizationStatus(for: .video)
        if auth == .denied || auth == .restricted {
            cameraFallbackReason = "相机访问权限尚未开启，可直接点击下方附近在线电脑或展开手动连接粘贴配对链接。"
            return
        }
        if AVCaptureDevice.default(for: .video) == nil {
            cameraFallbackReason = "当前环境无可用摄像头，可直接点击下方附近在线 Mac 或展开手动连接粘贴配对链接"
        } else {
            cameraFallbackReason = nil
        }
    }

    private func handleScannedQRCode(_ scanned: String) {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        Task {
            let res = await viewModel.pairWithQRText(scanned)
            isBusy = false
            switch res {
            case .success:
                showCameraScanner = false
                dismiss()
            case let .failure(err):
                withAnimation(.easeOut(duration: 0.2)) {
                    errorMessage = err.localizedDescription
                }
            }
        }
    }

    // ─── 五、错误提示横幅

    private func errorBannerCard(message: String) -> some View {
        HandworkCard(
            padding: 12,
            fill: HandworkStyle.dangerSoft,
            stroke: HandworkStyle.danger.opacity(0.32)
        ) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(HandworkStyle.dangerInk)
                    .padding(.top, 1)

                Text(message)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(HandworkStyle.dangerInk)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        errorMessage = nil
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(HandworkStyle.dangerInk.opacity(0.75))
                        .padding(4)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // ─── 六、附近在线电脑列表与六位圆角独立数字密码舱

    private var nearbyComputersCard: some View {
        HandworkCard(padding: 15) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 8) {
                    Text("附近在线 Mac")
                        .font(HandworkStyle.sectionTitle)
                        .foregroundStyle(HandworkStyle.textPrimary)

                    if !viewModel.discoveredComputers.isEmpty {
                        HandworkBadge(
                            text: "\(viewModel.discoveredComputers.count)",
                            tone: .accent
                        )
                    }

                    Spacer(minLength: 4)

                    HandworkBadge(
                        text: "UDP + Bonjour",
                        icon: "dot.radiowaves.left.and.right",
                        tone: .info
                    )

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        viewModel.triggerImmediateReconnect()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(HandworkStyle.inkAccent)
                            .frame(width: 28, height: 28)
                            .background(HandworkStyle.softAccent, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("刷新探测附近在线电脑")
                }

                if viewModel.discoveredComputers.isEmpty {
                    HStack(spacing: 11) {
                        HandworkIconTile(
                            symbol: "antenna.radiowaves.left.and.right",
                            tone: .neutral,
                            size: 38,
                            cornerRadius: 10,
                            symbolSize: 16
                        )

                        VStack(alignment: .leading, spacing: 2.5) {
                            Text("正在自动嗅探同一局域网电脑…")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(HandworkStyle.textPrimary)

                            Text("请确认电脑端已开启「局域网快传」，或展开下方手动连接。")
                                .font(HandworkStyle.caption)
                                .foregroundStyle(HandworkStyle.textSecondary)
                        }
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(HandworkStyle.canvas, in: HandworkStyle.shape(12))
                } else {
                    VStack(spacing: 10) {
                        ForEach(viewModel.discoveredComputers) { comp in
                            discoveredComputerRow(comp)
                        }
                    }
                }
            }
        }
    }

    private func discoveredComputerRow(_ comp: DiscoveredComputer) -> some View {
        let isConnected = isCurrentlyConnected(comp)
        let isEnteringCode = (selectedComputerForPasscode?.deviceId == comp.deviceId)
        let rowShape = HandworkStyle.shape(13)
        let hairline = HandworkStyle.hairline(scale)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                HandworkIconTile(
                    symbol: "desktopcomputer",
                    tone: isConnected ? .accent : .link,
                    size: 40,
                    cornerRadius: 11,
                    symbolSize: 17
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(comp.deviceName)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(HandworkStyle.textPrimary)
                            .lineLimit(1)

                        if comp.requiresPasscode {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(HandworkStyle.textTertiary)
                        }
                    }

                    Text("\(comp.host):\(comp.port) · \(comp.requiresPasscode ? "6 位密码保护" : "开放直连")")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                if isConnected {
                    HandworkBadge(
                        text: "已连接",
                        icon: "checkmark.circle.fill",
                        tone: .accent
                    )
                } else if isEnteringCode {
                    Button("收起") {
                        handleTapComputerPairButton(comp: comp, isEnteringCode: true)
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle(compact: true))
                    .disabled(isBusy)
                } else {
                    Button("配对") {
                        handleTapComputerPairButton(comp: comp, isEnteringCode: false)
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle(compact: true))
                    .disabled(isBusy)
                }
            }

            if isEnteringCode {
                passcodePodSection(for: comp)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(12)
        .background(HandworkStyle.canvas, in: rowShape)
        .overlay {
            rowShape.strokeBorder(
                isEnteringCode ? HandworkStyle.accent.opacity(0.55) : HandworkStyle.stroke,
                lineWidth: isEnteringCode ? 1.2 : hairline
            )
            .allowsHitTesting(false)
        }
    }

    private func handleTapComputerPairButton(comp: DiscoveredComputer, isEnteringCode: Bool) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        errorMessage = nil
        if comp.requiresPasscode {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                if isEnteringCode {
                    selectedComputerForPasscode = nil
                    passcodeDigits = ""
                    isPasscodeFieldFocused = false
                } else {
                    selectedComputerForPasscode = comp
                    passcodeDigits = ""
                    isPasscodeFieldFocused = true
                }
            }
        } else {
            submitPasscodePair(comp: comp, code: nil)
        }
    }

    /// 六位圆角独立数字密码输入舱（底层绑定隐藏数字键盘输入框，满六位自动提交）。
    private func passcodePodSection(for comp: DiscoveredComputer) -> some View {
        let hairline = HandworkStyle.hairline(scale)
        let characters = Array(passcodeDigits)

        return VStack(alignment: .leading, spacing: 10) {
            HandworkDivider()

            HStack {
                Label("输入电脑端 6 位连接密码", systemImage: "key.horizontal.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(HandworkStyle.inkAccent)

                Spacer()

                if !passcodeDigits.isEmpty {
                    Button("清空") {
                        passcodeDigits = ""
                        isPasscodeFieldFocused = true
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .buttonStyle(.plain)
                }
            }

            // 六格独立圆角数字方格 + 底层透明数字输入框
            ZStack {
                TextField("", text: Binding(
                    get: { passcodeDigits },
                    set: { newValue in
                        let filtered = String(newValue.filter(\.isNumber).prefix(6))
                        let previousCount = passcodeDigits.count
                        passcodeDigits = filtered
                        if filtered.count != previousCount {
                            UISelectionFeedbackGenerator().selectionChanged()
                        }
                        if filtered.count == 6 && previousCount < 6 && !isBusy {
                            submitPasscodePair(comp: comp, code: filtered)
                        }
                    }
                ))
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused($isPasscodeFieldFocused)
                .opacity(0.01)
                .frame(maxWidth: .infinity, minHeight: 48)
                .accessibilityLabel("六位数字连接密码输入框")

                HStack(spacing: 8) {
                    ForEach(0..<6, id: \.self) { index in
                        let hasDigit = index < characters.count
                        let isActiveCursor = isPasscodeFieldFocused && (index == min(characters.count, 5)) && characters.count < 6
                        let cellShape = HandworkStyle.shape(10)

                        ZStack {
                            cellShape
                                .fill(hasDigit ? HandworkStyle.softAccent : HandworkStyle.surface)

                            cellShape
                                .strokeBorder(
                                    isActiveCursor
                                        ? HandworkStyle.accent
                                        : (hasDigit ? HandworkStyle.accent.opacity(0.45) : HandworkStyle.strokeStrong),
                                    lineWidth: isActiveCursor ? 1.6 : hairline
                                )

                            if hasDigit {
                                Text(String(characters[index]))
                                    .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(HandworkStyle.textPrimary)
                            } else if isActiveCursor {
                                Capsule()
                                    .fill(HandworkStyle.accent)
                                    .frame(width: 2, height: 18)
                            } else {
                                Circle()
                                    .fill(HandworkStyle.textTertiary.opacity(0.32))
                                    .frame(width: 5, height: 5)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    isPasscodeFieldFocused = true
                }
            }

            HStack(spacing: 8) {
                Text("输入满 6 位数字将自动发起安全验证")
                    .font(.system(size: 11.5))
                    .foregroundStyle(HandworkStyle.textTertiary)

                Spacer()

                Button {
                    submitPasscodePair(comp: comp, code: passcodeDigits)
                } label: {
                    HStack(spacing: 5) {
                        if isBusy {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(HandworkStyle.onAccent)
                        }
                        Text("确认配对")
                    }
                }
                .buttonStyle(HandworkPrimaryButtonStyle(compact: true))
                .disabled(passcodeDigits.count < 4 || isBusy)
            }
        }
    }

    private func isCurrentlyConnected(_ comp: DiscoveredComputer) -> Bool {
        if case let .connected(paired, _, _) = viewModel.connectionState {
            return paired.deviceId == comp.deviceId
        }
        return false
    }

    // ─── 七、可折叠手动输入地址与粘贴配对链接抽屉

    private var manualConnectDrawerCard: some View {
        HandworkCard(padding: 15) {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        isManualDrawerExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 11) {
                        HandworkIconTile(
                            symbol: "network",
                            tone: isManualDrawerExpanded ? .accent : .neutral,
                            size: 38,
                            cornerRadius: 10,
                            symbolSize: 16
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            Text("手动输入 IP / 粘贴配对链接")
                                .font(HandworkStyle.cardTitle)
                                .foregroundStyle(HandworkStyle.textPrimary)

                            Text("支持跨子网地址直连或剪贴板二维码链接识别")
                                .font(HandworkStyle.caption)
                                .foregroundStyle(HandworkStyle.textSecondary)
                        }

                        Spacer(minLength: 8)

                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(HandworkStyle.textTertiary)
                            .rotationEffect(.degrees(isManualDrawerExpanded ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isManualDrawerExpanded {
                    VStack(alignment: .leading, spacing: 14) {
                        HandworkDivider()
                            .padding(.top, 13)

                        // 手动输入局域网地址与密码
                        VStack(alignment: .leading, spacing: 8) {
                            Text("方式一：电脑局域网地址直连")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(HandworkStyle.textSecondary)

                            HandworkSoftField(
                                placeholder: "电脑地址（如 192.168.1.10:52310）",
                                text: $manualAddress,
                                icon: "server.rack",
                                keyboardType: .URL,
                                submitLabel: .next,
                                surfaceFill: HandworkStyle.canvas
                            )
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                            HStack(spacing: 8) {
                                HandworkSoftField(
                                    placeholder: "6 位连接密码（未设可留空）",
                                    text: $manualPasscode,
                                    icon: "key.fill",
                                    isSecure: true,
                                    keyboardType: .numberPad,
                                    submitLabel: .go,
                                    surfaceFill: HandworkStyle.canvas,
                                    onSubmit: submitManualAddressPair
                                )

                                Button {
                                    submitManualAddressPair()
                                } label: {
                                    Text("连接")
                                }
                                .buttonStyle(HandworkPrimaryButtonStyle())
                                .disabled(
                                    manualAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isBusy
                                )
                            }
                        }

                        HandworkDivider()

                        // 粘贴配对链接快速识别
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("方式二：粘贴配对二维码链接")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(HandworkStyle.textSecondary)

                                Spacer()

                                Button {
                                    if let str = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                                       !str.isEmpty {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        qrLinkInput = str
                                    } else {
                                        viewModel.showToast("系统剪贴板暂无文本链接")
                                    }
                                } label: {
                                    Label("粘贴剪贴板", systemImage: "doc.on.clipboard")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(HandworkStyle.inkAccent)
                                }
                                .buttonStyle(.plain)
                            }

                            HStack(spacing: 8) {
                                HandworkSoftField(
                                    placeholder: "粘贴 puardrop://pair?... 或 http:// 链接",
                                    text: $qrLinkInput,
                                    icon: "link",
                                    keyboardType: .URL,
                                    submitLabel: .go,
                                    surfaceFill: HandworkStyle.canvas,
                                    onSubmit: submitQRLinkPair
                                )
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()

                                Button {
                                    submitQRLinkPair()
                                } label: {
                                    Text("识别绑定")
                                }
                                .buttonStyle(HandworkSecondaryButtonStyle())
                                .disabled(
                                    qrLinkInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isBusy
                                )
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    // ─── 八、配对提交动作

    private func submitPasscodePair(comp: DiscoveredComputer, code: String?) {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        isPasscodeFieldFocused = false
        Task {
            let res = await viewModel.pairWithPasscode(
                hosts: comp.hosts,
                port: comp.port,
                passcode: code,
                expectedDeviceId: comp.deviceId
            )
            isBusy = false
            switch res {
            case .success:
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                selectedComputerForPasscode = nil
                passcodeDigits = ""
                dismiss()
            case let .failure(err):
                withAnimation(.easeOut(duration: 0.2)) {
                    errorMessage = err.localizedDescription
                }
            }
        }
    }

    private func submitManualAddressPair() {
        let trimmed = manualAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isBusy else { return }
        isBusy = true
        errorMessage = nil
        Task {
            let res = await viewModel.pairWithManualInput(addressText: trimmed, passcode: manualPasscode)
            isBusy = false
            switch res {
            case .success:
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                dismiss()
            case let .failure(err):
                withAnimation(.easeOut(duration: 0.2)) {
                    errorMessage = err.localizedDescription
                }
            }
        }
    }

    private func submitQRLinkPair() {
        let trimmed = qrLinkInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isBusy else { return }
        isBusy = true
        errorMessage = nil
        Task {
            let res = await viewModel.pairWithQRText(trimmed)
            isBusy = false
            switch res {
            case .success:
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                dismiss()
            case let .failure(err):
                withAnimation(.easeOut(duration: 0.2)) {
                    errorMessage = err.localizedDescription
                }
            }
        }
    }
}

// ─── 九、扫码四角取景框矢量图形

/// 绘制圆润四角取景折线框。
private struct ScannerCornerBracketsShape: Shape {
    let cornerLength: CGFloat
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = min(cornerRadius, cornerLength * 0.5)
        let l = cornerLength

        // 左上角
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + l))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + r, y: rect.minY),
            control: CGPoint(x: rect.minX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX + l, y: rect.minY))

        // 右上角
        path.move(to: CGPoint(x: rect.maxX - l, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + r),
            control: CGPoint(x: rect.maxX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + l))

        // 右下角
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - l))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - r, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - l, y: rect.maxY))

        // 左下角
        path.move(to: CGPoint(x: rect.minX + l, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - r),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - l))

        return path
    }
}

// ─── 十、原生实时二维码相机扫描控制器桥接

/// 基于系统原生视频捕获会话的二维码扫描视图（严格遵循并发隔离与后台会话启停规范）。
private struct QRCodeCameraScannerRepresentable: UIViewControllerRepresentable {
    let onDetected: @MainActor (String) -> Void
    let onCameraUnavailable: @MainActor (String) -> Void

    func makeUIViewController(context: Context) -> ScannerHostViewController {
        let controller = ScannerHostViewController()
        controller.onDetected = onDetected
        controller.onCameraUnavailable = onCameraUnavailable
        return controller
    }

    func updateUIViewController(_ uiViewController: ScannerHostViewController, context: Context) {
        uiViewController.onDetected = onDetected
        uiViewController.onCameraUnavailable = onCameraUnavailable
    }

    final class ScannerHostViewController: UIViewController {
        var onDetected: (@MainActor (String) -> Void)?
        var onCameraUnavailable: (@MainActor (String) -> Void)?

        private let captureSession = AVCaptureSession()
        private var previewLayer: AVCaptureVideoPreviewLayer?
        private var metadataProxy: MetadataOutputProxy?
        private var didConfigureSession = false
        private var didEmitResult = false

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = UIColor(white: 0.08, alpha: 1.0)
            checkPermissionAndConfigureCamera()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            previewLayer?.frame = view.bounds
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            stopSessionInBackground()
        }

        private func checkPermissionAndConfigureCamera() {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                configureCaptureSession()
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if granted {
                            self.configureCaptureSession()
                        } else {
                            self.onCameraUnavailable?("尚未开启相机访问权限，可直接点击下方附近在线 Mac 或展开手动连接粘贴配对链接")
                        }
                    }
                }
            case .denied, .restricted:
                onCameraUnavailable?("相机访问权限未开启，可直接点击下方附近在线 Mac 或展开手动连接粘贴配对链接")
            @unknown default:
                onCameraUnavailable?("当前环境无可用摄像头，可直接点击下方附近在线 Mac 或展开手动连接粘贴配对链接")
            }
        }

        private func configureCaptureSession() {
            guard !didConfigureSession else { return }
            guard let videoDevice = AVCaptureDevice.default(for: .video),
                  let videoInput = try? AVCaptureDeviceInput(device: videoDevice),
                  captureSession.canAddInput(videoInput) else {
                onCameraUnavailable?("当前环境无可用摄像头，可直接点击下方附近在线 Mac 或展开手动连接粘贴配对链接")
                return
            }

            let metadataOutput = AVCaptureMetadataOutput()
            guard captureSession.canAddOutput(metadataOutput) else {
                onCameraUnavailable?("当前环境无法初始化二维码扫描组件，请使用下方附近电脑列表或粘贴配对链接")
                return
            }

            didConfigureSession = true
            captureSession.beginConfiguration()
            captureSession.addInput(videoInput)
            captureSession.addOutput(metadataOutput)

            let proxy = MetadataOutputProxy { [weak self] rawCode in
                Task { @MainActor [weak self] in
                    self?.handleDetectedString(rawCode)
                }
            }
            self.metadataProxy = proxy
            metadataOutput.setMetadataObjectsDelegate(proxy, queue: .main)
            if metadataOutput.availableMetadataObjectTypes.contains(.qr) {
                metadataOutput.metadataObjectTypes = [.qr]
            }
            captureSession.commitConfiguration()

            let layer = AVCaptureVideoPreviewLayer(session: captureSession)
            layer.videoGravity = .resizeAspectFill
            layer.frame = view.bounds
            view.layer.insertSublayer(layer, at: 0)
            self.previewLayer = layer

            let runner = UncheckedSessionBox(session: captureSession)
            DispatchQueue.global(qos: .userInitiated).async {
                if !runner.session.isRunning {
                    runner.session.startRunning()
                }
            }
        }

        private func handleDetectedString(_ rawValue: String) {
            guard !didEmitResult, QrPairPayload.tryParse(rawValue) != nil else { return }
            didEmitResult = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            stopSessionInBackground()
            onDetected?(rawValue)
        }

        private func stopSessionInBackground() {
            guard didConfigureSession else { return }
            let runner = UncheckedSessionBox(session: captureSession)
            DispatchQueue.global(qos: .userInitiated).async {
                if runner.session.isRunning {
                    runner.session.stopRunning()
                }
            }
        }
    }

    /// 跨队列安全启停相机会话的包装盒。
    private struct UncheckedSessionBox: @unchecked Sendable {
        let session: AVCaptureSession
    }

    /// 非主线程隔离的二维码元数据识别代理，通过可发送闭包回传扫描文本。
    private final class MetadataOutputProxy: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        private let onStringValue: @Sendable (String) -> Void

        init(onStringValue: @escaping @Sendable (String) -> Void) {
            self.onStringValue = onStringValue
        }

        func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                  let value = readable.stringValue else {
                return
            }
            onStringValue(value)
        }
    }
}
