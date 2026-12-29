import SwiftUI
import PuarShared

/// Puar iOS 根容器视图：顶部常驻自动连接状态胶囊栏 + 四大核心模块 TabView。
struct MainRootView: View {
    @Bindable var viewModel: PuarMobileViewModel
    @State private var showPairingSheet = false

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                topConnectionBar
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(HandworkTheme.canvasBackground)

                TabView(selection: $viewModel.selectedMainTab) {
                    TransferTabView(viewModel: viewModel, onOpenPairing: { showPairingSheet = true })
                        .tabItem {
                            Label("快传", systemImage: "arrow.left.arrow.right")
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
                .tint(HandworkTheme.pineAccent)
            }
            .background(HandworkTheme.canvasBackground.ignoresSafeArea())

            if let toast = viewModel.toastMessage {
                Text(toast)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color(red: 0.10, green: 0.13, blue: 0.11).opacity(0.92), in: Capsule())
                    .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                    .padding(.bottom, 64)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: viewModel.toastMessage)
        .sheet(isPresented: $showPairingSheet) {
            PairingSheetView(viewModel: viewModel)
        }
    }

    private var topConnectionBar: some View {
        let info = statusSummary(for: viewModel.connectionState)
        return HStack {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(HandworkTheme.pineAccent)
                        .frame(width: 30, height: 30)
                    Text("P")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.white)
                }
                Text("Puar")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(HandworkTheme.inkPrimary)
            }

            Spacer()

            Button {
                showPairingSheet = true
            } label: {
                HStack(spacing: 7) {
                    Circle()
                        .fill(info.dotColor)
                        .frame(width: 8, height: 8)
                    Text(info.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(HandworkTheme.inkPrimary)
                        .lineLimit(1)
                    Text(info.actionLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(HandworkTheme.pineAccent)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(HandworkTheme.cardSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(HandworkTheme.cardBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }

    private func statusSummary(for state: PuarConnectionState) -> (dotColor: Color, title: String, actionLabel: String) {
        switch state {
        case let .connected(comp, _, _):
            return (HandworkTheme.pineAccent, "已连接 · \(comp.deviceName)", "同网互通")
        case let .verifying(paired, _):
            return (HandworkTheme.warningAmber, "正在连接 \(paired.deviceName)…", "握手中")
        case let .searching(paired, _):
            return (HandworkTheme.warningAmber, "守候 \(paired.deviceName)", "自动重连")
        case .authRevoked:
            return (HandworkTheme.dangerRed, "信任凭证已失效", "重新配对")
        case .paused:
            return (HandworkTheme.inkSecondary, "跨端自动连接已暂停", "恢复")
        case .unpaired:
            return (HandworkTheme.inkSecondary, "未绑定 Mac 电脑", "扫码配对")
        }
    }
}
