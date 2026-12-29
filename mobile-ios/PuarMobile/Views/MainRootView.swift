import PuarShared
import SwiftUI

/// Puar iOS 旗舰根容器视图：顶部 Handwork 品牌与跨端状态胶囊栏 + 四大核心工作台 `TabView` + 毛玻璃悬浮轻提示。
struct MainRootView: View {
    @Bindable var viewModel: PuarMobileViewModel
    @Bindable private var themeManager = HandworkThemeManager.shared
    @State private var showPairingSheet = false
    @State private var pulseOnlineDot = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        let _ = themeManager.accentRGB

        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                topConnectionHeader
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 9)
                    .background(HandworkStyle.canvas)
                    .overlay(alignment: .bottom) {
                        HandworkDivider()
                    }

                TabView(selection: $viewModel.selectedMainTab) {
                    TransferTabView(
                        viewModel: viewModel,
                        onOpenPairing: { showPairingSheet = true }
                    )
                    .tabItem {
                        Label("快传", systemImage: "arrow.left.arrow.right.circle")
                    }
                    .tag(0)

                    TodoTabView(viewModel: viewModel)
                        .tabItem {
                            Label("待办", systemImage: "checklist")
                        }
                        .tag(1)

                    NotesTabView(viewModel: viewModel)
                        .tabItem {
                            Label("笔记", systemImage: "doc.richtext")
                        }
                        .tag(2)

                    ClipboardTabView(viewModel: viewModel)
                        .tabItem {
                            Label("剪贴板", systemImage: "doc.on.clipboard")
                        }
                        .tag(3)
                }
                .tint(HandworkStyle.accent)
            }
            .background(HandworkStyle.canvas.ignoresSafeArea())

            if let toast = viewModel.toastMessage {
                HStack(spacing: 7) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(HandworkStyle.accent)
                    Text(toast)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(HandworkStyle.strokeStrong, lineWidth: HandworkStyle.hairline(scale))
                }
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                .padding(.horizontal, 20)
                .padding(.bottom, 62)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.30, dampingFraction: 0.86), value: viewModel.toastMessage)
        .sheet(isPresented: $showPairingSheet) {
            PairingSheetView(viewModel: viewModel)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) {
                pulseOnlineDot = true
            }
        }
    }

    private var topConnectionHeader: some View {
        let summary = statusSummary(for: viewModel.connectionState)
        let hairline = HandworkStyle.hairline(scale)

        return HStack(spacing: 10) {
            // 左侧品牌印记
            HStack(spacing: 9) {
                ZStack {
                    HandworkStyle.shape(9)
                        .fill(
                            LinearGradient(
                                colors: [HandworkStyle.accent, HandworkStyle.accentHover],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 30, height: 30)
                        .shadow(color: HandworkStyle.accent.opacity(0.24), radius: 4, y: 1.5)

                    Image(systemName: "leaf.fill")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(HandworkStyle.onAccent)
                }

                VStack(alignment: .leading, spacing: 0.5) {
                    Text("Puar")
                        .font(.system(size: 18.5, weight: .bold, design: .rounded))
                        .foregroundStyle(HandworkStyle.textPrimary)
                    Text(currentTabSubtitle)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(HandworkStyle.textTertiary)
                }
            }

            Spacer(minLength: 6)

            // 右侧跨端连接状态舱胶囊按钮（固定圆点树结构与柔和渐变，杜绝状态切换抖动）
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showPairingSheet = true
            } label: {
                HStack(spacing: 7) {
                    ZStack {
                        Circle()
                            .fill(summary.dotColor.opacity(summary.isOnline ? (pulseOnlineDot ? 0.34 : 0.12) : 0))
                            .frame(width: 14, height: 14)
                        Circle()
                            .fill(summary.dotColor)
                            .frame(width: 7.5, height: 7.5)
                    }
                    .frame(width: 14, height: 14)

                    Text(summary.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)

                    Text(summary.badgeText)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(summary.badgeTone.ink)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(summary.badgeTone.fill, in: Capsule())
                }
                .padding(.leading, 9)
                .padding(.trailing, 7)
                .padding(.vertical, 5.5)
                .background(HandworkStyle.surface, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(
                            summary.isOnline ? HandworkStyle.accent.opacity(0.32) : HandworkStyle.stroke,
                            lineWidth: hairline
                        )
                }
                .animation(.easeInOut(duration: 0.22), value: summary.badgeText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("跨端配对与连接设置：\(summary.title)")
        }
    }

    private var currentTabSubtitle: String {
        switch viewModel.selectedMainTab {
        case 0: "局域网高速快传工作台"
        case 1: "今日聚焦与跨端待办"
        case 2: "本地图床 Markdown 笔记"
        default: "跨端剪贴板与速贴键盘"
        }
    }

    private func statusSummary(for state: PuarConnectionState) -> (
        dotColor: Color,
        title: String,
        badgeText: String,
        badgeTone: HandworkTone,
        isOnline: Bool
    ) {
        switch state {
        case let .connected(comp, _, _):
            return (HandworkStyle.accent, comp.deviceName, "同网互通", .accent, true)
        case let .verifying(paired, _):
            return (HandworkStyle.warning, paired.deviceName, "握手中", .warning, false)
        case let .searching(paired, _):
            let nearbyCount = viewModel.discoveredComputers.count
            let badge = nearbyCount > 0 ? "发现 \(nearbyCount) 台" : "自动重连"
            return (HandworkStyle.warning, paired.deviceName, badge, .warning, false)
        case .authRevoked:
            return (HandworkStyle.danger, "信任凭证失效", "重新绑定", .danger, false)
        case .paused:
            return (HandworkStyle.textTertiary, "连接已暂停", "恢复", .neutral, false)
        case .unpaired:
            let nearbyCount = viewModel.discoveredComputers.count
            if nearbyCount > 0 {
                return (HandworkStyle.accent, "附近 \(nearbyCount) 台 Mac", "去配对", .accent, true)
            }
            return (HandworkStyle.textTertiary, "未绑定 Mac", "扫码绑定", .accent, false)
        }
    }
}
