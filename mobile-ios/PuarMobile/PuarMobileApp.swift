import SwiftUI
import PuarShared

/// Puar iOS 原生应用入口。
@main
struct PuarMobileApp: App {
    @State private var viewModel = PuarMobileViewModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            MainRootView(viewModel: viewModel)
                .onOpenURL { incomingURL in
                    viewModel.handleIncomingURL(incomingURL)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        viewModel.onAppBecameActive()
                    }
                }
        }
    }
}
