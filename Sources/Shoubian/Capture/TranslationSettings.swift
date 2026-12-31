import SwiftUI

struct TranslationSettings: View {
    @ObservedObject private var store = AIServiceStore.shared
    @AppStorage("capture.translation.target") private var target = CaptureLanguage.chinese.rawValue
    @State private var servicesOpen = false
    var manageServices: (() -> Void)?
    var close: (() -> Void)?

    init(manageServices: (() -> Void)? = nil, close: (() -> Void)? = nil) {
        self.manageServices = manageServices
        self.close = close
    }

    var body: some View {
        Group {
            if let close {
                VStack {
                    ScrollView { fields }
                    HStack { Spacer(); Button("完成", action: close).keyboardShortcut(.cancelAction) }
                }.padding(14)
            } else { fields }
        }
        .handworkSlimScrollbars()
        .sheet(isPresented: $servicesOpen) {
            VStack(alignment: .leading) {
                Text("AI 服务").font(.title2.weight(.semibold))
                ScrollView { AIServiceSettings() }
                HStack { Spacer(); Button("完成") { servicesOpen = false } }
            }.padding(18).frame(width: 490, height: 400).handworkSlimScrollbars()
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 14) {
            PreferenceCard {
                PreferenceRow("默认译为") {
                    TranslationLanguageMenu(title: "目标语言", selection: Binding(get: {
                        CaptureLanguage(rawValue: target) ?? .chinese
                    }, set: { target = $0.rawValue }), choices: CaptureLanguage.targets)
                }
            }
            PreferenceCard("翻译服务") {
                PreferenceRow("多个服务时") {
                    HandworkSegmentedPicker(
                        options: TranslationRouting.allCases.map { .init(value: $0, title: $0.rawValue) },
                        selection: $store.configuration.translationRouting, title: "多个服务时"
                    ).frame(width: 168)
                }
                ForEach(store.configuration.providers) { provider in
                    PreferenceRule()
                    PreferenceSwitch(title: provider.name, detail: provider.model, enabled: Binding(get: {
                        store.configuration.translationServices.contains(provider.id)
                    }, set: { enabled in
                        if enabled { store.configuration.translationServices.insert(provider.id) }
                        else { store.configuration.translationServices.remove(provider.id) }
                    }))
                }
                PreferenceRule()
                HStack(spacing: 10) {
                    Button {
                        if let manageServices { manageServices() } else { servicesOpen = true }
                    } label: { HandworkLabel("管理 AI 服务", icon: "sliders-horizontal") }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                    if store.configuration.translationQueue.isEmpty {
                        Text(store.configuration.providers.isEmpty ? "请先添加服务" : "请至少启用一个服务")
                            .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.warningInk)
                    }
                }.padding(10)
            }
        }.tint(HandworkStyle.accent)
    }
}
