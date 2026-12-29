import PuarShared
import SwiftUI

/// Puar iOS 旗舰根导航容器：原生四标签页骨架 + 统一二级设置中心与毛玻璃轻提示浮层。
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
                TransferTabView(
                    viewModel: viewModel,
                    onOpenSettings: { showSettingsSheet = true },
                    onOpenPairing: { showDirectPairingSheet = true }
                )
                .tabItem {
                    Label("快传", systemImage: "arrow.left.arrow.right")
                }
                .badge(viewModel.outboxItems.count)
                .tag(0)

                TodoTabView(
                    viewModel: viewModel,
                    onOpenSettings: { showSettingsSheet = true }
                )
                .tabItem {
                    Label("待办", systemImage: "checklist")
                }
                .tag(1)

                NotesTabView(
                    viewModel: viewModel,
                    onOpenSettings: { showSettingsSheet = true }
                )
                .tabItem {
                    Label("笔记", systemImage: "doc.richtext")
                }
                .tag(2)

                ClipboardTabView(
                    viewModel: viewModel,
                    onOpenSettings: { showSettingsSheet = true },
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
                .padding(.horizontal, 15)
                .padding(.vertical, 9.5)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(HandworkStyle.strokeStrong, lineWidth: HandworkStyle.hairline(scale))
                }
                .shadow(color: .black.opacity(0.11), radius: 12, y: 4)
                .padding(.horizontal, 20)
                .padding(.bottom, 64)
                .allowsHitTesting(false)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(HandworkStyle.canvas.ignoresSafeArea())
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: viewModel.toastMessage)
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
