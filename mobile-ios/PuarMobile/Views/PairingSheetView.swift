import AVFoundation
import PuarShared
import SwiftUI
import UIKit

// ─── 一、跨端配对与设备管理视图（支持独立 Sheet 弹出或由设置中心二级推入）

/// 专注跨端扫码配对、附近 Mac 局域网发现、6 位独立数字密码舱与手动直连的设备管理页。
struct PairingSheetView: View {
    @Bindable var viewModel: PuarMobileViewModel
    var isStandaloneSheet: Bool = true

    @Bindable private var themeManager = HandworkThemeManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // 扫码取景与微动效状态
    @State private var showCameraScanner = false
    @State private var cameraFallbackReason: String?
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
        let _ = themeManager.accentRGB

        Group {
            if isStandaloneSheet {
                NavigationStack {
                    pairingScrollContent
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                refreshProbeButton
                            }
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("完成") {
                                    dismiss()
                                }
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(HandworkStyle.inkAccent)
                            }
                        }
                }
            } else {
                pairingScrollContent
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            refreshProbeButton
                        }
                    }
            }
        }
        .tint(HandworkStyle.accent)
    }

    private var refreshProbeButton: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            viewModel.triggerImmediateReconnect()
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(HandworkStyle.textSecondary)
        }
        .accessibilityLabel("重新搜索附近电脑")
    }

    private var pairingScrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                connectionStatusCard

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
        .navigationTitle("配对与设备管理")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            evaluateInitialCameraSupport()
            viewModel.triggerImmediateReconnect(userInitiated: false)
        }
    }

    // ─── 二、连接状态卡片（已连接 / 寻回 / 握手 / 暂停 / 失效 / 未绑定）

    @ViewBuilder
    private var connectionStatusCard: some View {
        switch viewModel.connectionState {
        case let .connected(comp, host, port):
            connectedDeviceCard(computer: comp, host: host, port: port)
        case let .searching(paired, message):
            searchingDeviceCard(paired: paired, message: message)
        case let .verifying(paired, candidateHost):
            verifyingDeviceCard(paired: paired, candidateHost: candidateHost)
        case let .paused(paired):
            pausedDeviceCard(paired: paired)
        case let .authRevoked(previous, reason):
            authRevokedDeviceCard(previous: previous, reason: reason)
        case .unpaired:
            unpairedHeroCard
        }
    }

    private func connectedDeviceCard(computer: PairedComputer, host: String, port: UInt16) -> some View {
        HandworkCard(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    HandworkIconTile(
                        symbol: "laptopcomputer",
                        tone: .accent,
                        size: 46,
                        cornerRadius: 12,
                        symbolSize: 20
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(computer.deviceName)
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(HandworkStyle.textPrimary)
                                .lineLimit(1)

                            HandworkBadge(text: "已连接", tone: .accent, dot: true)
                        }

                        Text("\(host):\(port) · 保存至 \(computer.saveDirName)")
                            .font(.system(size: 12.5))
                            .foregroundStyle(HandworkStyle.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Button {
                        toggleScannerDrawer()
                    } label: {
                        Image(systemName: showCameraScanner ? "xmark" : "qrcode.viewfinder")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(HandworkStyle.inkAccent)
                            .frame(width: 34, height: 34)
                            .background(HandworkStyle.softAccent, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showCameraScanner ? "收起扫码框" : "扫码更换绑定电脑")
                }

                HandworkDivider()

                HStack(spacing: 8) {
                    Button {
                        viewModel.triggerManualFullSync()
                    } label: {
                        HStack(spacing: 4.5) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("全量同步")
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle(compact: true))

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        viewModel.setConnectionPaused(true)
                    } label: {
                        Text("暂停连接")
                            .lineLimit(1)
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
        }
    }

    private func searchingDeviceCard(paired: PairedComputer, message: String) -> some View {
        HandworkCard(padding: 15, stroke: HandworkStyle.warning.opacity(0.35)) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    HandworkIconTile(
                        symbol: "dot.radiowaves.left.and.right",
                        tone: .warning,
                        size: 42,
                        cornerRadius: 11,
                        symbolSize: 18
                    )

                    VStack(alignment: .leading, spacing: 3.5) {
                        HStack(spacing: 6) {
                            Text(paired.deviceName)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(HandworkStyle.textPrimary)
                                .lineLimit(1)
                            HandworkBadge(text: "自动重连中", tone: .warning, dot: true)
                        }

                        Text(message)
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textSecondary)

                        if !paired.primaryHost.isEmpty {
                            Text("上次地址：\(paired.primaryHost):\(paired.port)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(HandworkStyle.textTertiary)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        viewModel.triggerImmediateReconnect()
                    } label: {
                        Text("立即重试")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle(compact: true))

                    Button {
                        toggleScannerDrawer()
                    } label: {
                        Text(showCameraScanner ? "收起扫码" : "扫码换绑")
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle(compact: true))

                    Button("解绑") {
                        viewModel.unbindPairedComputer()
                    }
                    .buttonStyle(HandworkDestructiveButtonStyle(compact: true))
                }
            }
        }
    }

    private func verifyingDeviceCard(paired: PairedComputer, candidateHost: String) -> some View {
        HandworkCard(padding: 15, stroke: HandworkStyle.accent.opacity(0.28)) {
            HStack(spacing: 12) {
                HandworkIconTile(
                    symbol: "lock.shield.fill",
                    tone: .accent,
                    size: 42,
                    cornerRadius: 11,
                    symbolSize: 18
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text("正在免密握手验证…")
                            .font(HandworkStyle.cardTitle)
                            .foregroundStyle(HandworkStyle.textPrimary)
                        ProgressView()
                            .controlSize(.small)
                            .tint(HandworkStyle.accent)
                    }

                    Text("正在校验「\(paired.deviceName)」(\(candidateHost)) 安全令牌")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                }
            }
        }
    }

    private func pausedDeviceCard(paired: PairedComputer?) -> some View {
        HandworkCard(padding: 15) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    HandworkIconTile(
                        symbol: "pause.circle.fill",
                        tone: .neutral,
                        size: 42,
                        cornerRadius: 11,
                        symbolSize: 19
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("自动连接已暂停")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(HandworkStyle.textPrimary)
                            HandworkBadge(text: "已暂停", tone: .neutral)
                        }

                        Text(
                            paired != nil
                                ? "已挂起与「\(paired!.deviceName)」的自动互通，随时可一键恢复。"
                                : "已暂停同网自动连接。"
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
                        Text("恢复自动连接")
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

    private func authRevokedDeviceCard(previous: PairedComputer, reason: String) -> some View {
        HandworkCard(
            padding: 15,
            fill: HandworkStyle.dangerSoft.opacity(0.65),
            stroke: HandworkStyle.danger.opacity(0.32)
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    HandworkIconTile(
                        symbol: "exclamationmark.shield.fill",
                        tone: .danger,
                        size: 42,
                        cornerRadius: 11,
                        symbolSize: 19
                    )

                    VStack(alignment: .leading, spacing: 3.5) {
                        Text("电脑端信任凭证已失效")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(HandworkStyle.dangerInk)
                        Text("「\(previous.deviceName)」已移除此设备授权：\(reason)")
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
                        Text("清除并重新扫码")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle(compact: true))

                    Button("清除凭证") {
                        viewModel.unbindPairedComputer()
                    }
                    .buttonStyle(HandworkDestructiveButtonStyle(compact: true))
                }
            }
        }
    }

    private var unpairedHeroCard: some View {
        HandworkCard(padding: 18, cornerRadius: HandworkStyle.Radius.panel) {
            VStack(spacing: 14) {
                HandworkIconTile(
                    symbol: "laptopcomputer.and.iphone",
                    tone: .accent,
                    size: 56,
                    cornerRadius: 16,
                    symbolSize: 24
                )

                VStack(spacing: 5) {
                    Text("一次扫码授权，同网自动直连")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .multilineTextAlignment(.center)

                    Text("安全令牌仅保存在系统钥匙串，局域网内端到端直连互传文件、待办笔记与剪贴板。")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                        .padding(.horizontal, 4)
                }

                Button {
                    toggleScannerDrawer()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: showCameraScanner ? "chevron.up.circle.fill" : "qrcode.viewfinder")
                            .font(.system(size: 15.5, weight: .semibold))
                        Text(showCameraScanner ? "收起扫码取景器" : "扫码极速绑定")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(showCameraScanner ? HandworkStyle.textPrimary : HandworkStyle.onAccent)
                    .background(
                        showCameraScanner ? HandworkStyle.softFill : HandworkStyle.accent,
                        in: HandworkStyle.shape(12)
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
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            showCameraScanner.toggle()
        }
    }

    // ─── 三、实时二维码扫码卡片与无相机优雅降级卡

    private var qrScannerCard: some View {
        HandworkCard(padding: 15, stroke: HandworkStyle.accent.opacity(0.32)) {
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
                    cameraUnavailableCard(reason: reason)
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
                        .frame(height: 232)

                        scannerViewportOverlay
                    }
                    .frame(height: 232)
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

    private var scannerViewportOverlay: some View {
        let boxSize: CGFloat = 160

        return ZStack {
            Color.black.opacity(0.22)
                .allowsHitTesting(false)

            ZStack {
                ScannerCornerBracketsShape(cornerLength: 24, cornerRadius: 12)
                    .stroke(
                        HandworkStyle.accent,
                        style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
                    )
                    .frame(width: boxSize, height: boxSize)

                Capsule()
                    .fill(HandworkStyle.accent)
                    .frame(width: boxSize - 18, height: 2)
                    .shadow(color: HandworkStyle.accent.opacity(0.75), radius: 4)
                    .offset(y: scanBeamDown ? (boxSize * 0.36) : (-boxSize * 0.36))
            }

            VStack {
                Spacer()
                HStack(spacing: 5) {
                    if isBusy {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(.white)
                        Text("正在握手绑定…")
                    } else {
                        Text("识别到配对二维码后将自动完成绑定")
                    }
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 5.5)
                .background(.black.opacity(0.54), in: Capsule())
                .padding(.bottom, 10)
            }
        }
        .allowsHitTesting(false)
    }

    private func cameraUnavailableCard(reason: String) -> some View {
        let shape = HandworkStyle.shape(13)

        return VStack(spacing: 12) {
            HandworkIconTile(
                symbol: "camera.metering.unknown",
                tone: .accent,
                size: 50,
                cornerRadius: 14,
                symbolSize: 22
            )

            VStack(spacing: 4) {
                Text("当前环境无可用摄像头")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textPrimary)

                Text(reason)
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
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
                Text("展开手动输入或粘贴配对链接")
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
            cameraFallbackReason = "相机权限未开启，可点选下方附近在线 Mac 或手动输入地址。"
            return
        }
        if AVCaptureDevice.default(for: .video) == nil {
            cameraFallbackReason = "未检测到摄像头，可点选下方附近在线 Mac 或粘贴配对链接。"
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
                if isStandaloneSheet { dismiss() }
            case let .failure(err):
                withAnimation(.easeOut(duration: 0.2)) {
                    errorMessage = err.localizedDescription
                }
            }
        }
    }

    // ─── 四、错误提示横幅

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

    // ─── 五、附近发现的 Mac 与六位圆角独立数字密码舱

    private var nearbyComputersCard: some View {
        HandworkCard(padding: 15) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 8) {
                    Text("附近发现的 Mac")
                        .font(HandworkStyle.sectionTitle)
                        .foregroundStyle(HandworkStyle.textPrimary)

                    if !viewModel.discoveredComputers.isEmpty {
                        HandworkBadge(text: "\(viewModel.discoveredComputers.count)", tone: .accent)
                    }

                    Spacer(minLength: 4)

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

                        VStack(alignment: .leading, spacing: 2) {
                            Text("正在自动发现同一局域网的 Mac…")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(HandworkStyle.textPrimary)
                            Text("请确认电脑端 Puar 已开启快传服务，或展开下方手动连接。")
                                .font(HandworkStyle.caption)
                                .foregroundStyle(HandworkStyle.textSecondary)
                        }
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(HandworkStyle.canvas, in: HandworkStyle.shape(11))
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
        let rowShape = HandworkStyle.shape(12)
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
                                .font(.system(size: 10))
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
                    HandworkBadge(text: "已连接", icon: "checkmark.circle.fill", tone: .accent)
                } else if isEnteringCode {
                    Button("收起") {
                        handleTapComputerPairButton(comp: comp, isEnteringCode: true)
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle(compact: true))
                    .disabled(isBusy)
                } else {
                    Button("连接") {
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

    /// 六位独立圆角数字密码舱（满六位自动提交配对）。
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
                .frame(maxWidth: .infinity, minHeight: 46)
                .accessibilityLabel("六位数字连接密码输入框")

                HStack(spacing: 8) {
                    ForEach(0..<6, id: \.self) { index in
                        let hasDigit = index < characters.count
                        let isActiveCursor = isPasscodeFieldFocused && (index == min(characters.count, 5)) && characters.count < 6
                        let cellShape = HandworkStyle.shape(10)

                        ZStack {
                            cellShape.fill(hasDigit ? HandworkStyle.softAccent : HandworkStyle.surface)
                            cellShape.strokeBorder(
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
                        .frame(height: 46)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    isPasscodeFieldFocused = true
                }
            }

            HStack(spacing: 8) {
                Text("输满 6 位自动验证配对")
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

    // ─── 六、折叠式手动输入 IP / 粘贴配对链接抽屉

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
                            size: 36,
                            cornerRadius: 10,
                            symbolSize: 15.5
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            Text("手动输入 IP / 粘贴配对链接")
                                .font(HandworkStyle.cardTitle)
                                .foregroundStyle(HandworkStyle.textPrimary)
                            Text("适合跨子网直连或无相机场景")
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

                        VStack(alignment: .leading, spacing: 8) {
                            Text("电脑局域网地址直连")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(HandworkStyle.textSecondary)

                            HandworkSoftField(
                                placeholder: "如 192.168.1.10:52310",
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
                                    placeholder: "6 位密码（无密码可留空）",
                                    text: $manualPasscode,
                                    icon: "key.fill",
                                    isSecure: true,
                                    keyboardType: .numberPad,
                                    submitLabel: .go,
                                    surfaceFill: HandworkStyle.canvas,
                                    onSubmit: submitManualAddressPair
                                )

                                Button("连接") {
                                    submitManualAddressPair()
                                }
                                .buttonStyle(HandworkPrimaryButtonStyle())
                                .disabled(
                                    manualAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isBusy
                                )
                            }
                        }

                        HandworkDivider()

                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("粘贴配对二维码链接")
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
                                    Label("粘贴", systemImage: "doc.on.clipboard")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(HandworkStyle.inkAccent)
                                }
                                .buttonStyle(.plain)
                            }

                            HStack(spacing: 8) {
                                HandworkSoftField(
                                    placeholder: "粘贴 puardrop://pair?...",
                                    text: $qrLinkInput,
                                    icon: "link",
                                    keyboardType: .URL,
                                    submitLabel: .go,
                                    surfaceFill: HandworkStyle.canvas,
                                    onSubmit: submitQRLinkPair
                                )
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()

                                Button("绑定") {
                                    submitQRLinkPair()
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

    // ─── 七、配对提交逻辑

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
                if isStandaloneSheet { dismiss() }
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
                if isStandaloneSheet { dismiss() }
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
                if isStandaloneSheet { dismiss() }
            case let .failure(err):
                withAnimation(.easeOut(duration: 0.2)) {
                    errorMessage = err.localizedDescription
                }
            }
        }
    }
}

// ─── 八、扫码四角取景框矢量图形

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

// ─── 九、原生实时二维码相机扫描控制器桥接

/// 基于系统原生视频捕获会话的二维码扫描视图（遵循 Swift 6 严格并发安全隔离）。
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
