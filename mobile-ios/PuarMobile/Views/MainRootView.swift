import PuarShared
import SwiftUI

/// Puar iOS 旗舰根导航容器：精简 3-Tab（笔记默认首屏 / 待办 / 剪贴板）+ 按需唤起无感快传大尺寸 Sheet + 统一设置中心。
struct MainRootView: View {
    @Bindable var viewModel: PuarMobileViewModel
    @Bindable private var themeManager = HandworkThemeManager.shared

    @State private var showSettingsSheet = false
    @State private var showDirectPairingSheet = false
    @State private var showKeyboardGuideSheet = false

    @Environment(\.displayScale) private var scale

    var body: some View {
        // 订阅动态品牌主题色以实时刷新全局高亮色
        let _ = themeManager.accentRGB

        ZStack(alignment: .bottom) {
            TabView(selection: $viewModel.selectedMainTab) {
                NotesTabView(
                    viewModel: viewModel,
                    onOpenSettings: { showSettingsSheet = true },
                    onOpenTransfer: { viewModel.showTransferSheet = true }
                )
                .tabItem {
                    Label("笔记", systemImage: "doc.richtext")
                }
                .tag(2)

                TodoTabView(
                    viewModel: viewModel,
                    onOpenSettings: { showSettingsSheet = true },
                    onOpenTransfer: { viewModel.showTransferSheet = true }
                )
                .tabItem {
                    Label("待办", systemImage: "checklist")
                }
                .tag(1)

                ClipboardTabView(
                    viewModel: viewModel,
                    onOpenSettings: { showSettingsSheet = true },
                    onOpenTransfer: { viewModel.showTransferSheet = true },
                    onOpenPairing: { showDirectPairingSheet = true },
                    onOpenKeyboardGuide: { showKeyboardGuideSheet = true }
                )
                .tabItem {
                    Label("剪贴板", systemImage: "doc.on.clipboard")
                }
                .tag(3)
            }
            .tint(HandworkStyle.accent)

            if let toast = viewModel.toastMessage {
                HStack(spacing: 7) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HandworkStyle.accent)
                    Text(toast)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.11), radius: 12, y: 4)
                .padding(.horizontal, 20)
                .padding(.bottom, 64)
                .allowsHitTesting(false)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(HandworkStyle.canvas.ignoresSafeArea())
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: viewModel.toastMessage)
        .sheet(isPresented: $viewModel.showTransferSheet) {
            TransferTabView(
                viewModel: viewModel,
                onOpenSettings: {
                    viewModel.showTransferSheet = false
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(260))
                        showSettingsSheet = true
                    }
                },
                onOpenPairing: {
                    viewModel.showTransferSheet = false
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(260))
                        showDirectPairingSheet = true
                    }
                },
                isPresentedAsSheet: true
            )
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSettingsSheet) {
            SettingsView(viewModel: viewModel)
        }
        .sheet(isPresented: $showDirectPairingSheet) {
            PairingSheetView(viewModel: viewModel, isStandaloneSheet: true)
        }
        .sheet(isPresented: $showKeyboardGuideSheet) {
            KeyboardSetupGuideSheetView()
        }
    }
}
