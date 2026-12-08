import AppKit
import FinderMenuKit
import FinderSync
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum FinderAppPicker {
    static func choose(multiple: Bool) -> [URL] {
        let panel = NSOpenPanel()
        panel.title = multiple ? "添加常用软件" : "指定软件打开"
        panel.prompt = multiple ? "添加" : "打开"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = multiple
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        return panel.runModal() == .OK ? panel.urls : []
    }
}

@MainActor
private final class FinderSettingsModel: ObservableObject {
    @Published private(set) var preferences = FinderPreferences(applications: [])
    @Published private(set) var systemEnabled = false
    @Published private(set) var error: String?

    func reload() {
        systemEnabled = FIFinderSyncController.isExtensionEnabled
        do { preferences = try FinderStore.shared().preferences(); error = nil }
        catch { self.error = error.localizedDescription }
    }

    func change(_ edit: (inout FinderPreferences) -> Void) {
        do {
            let store = try FinderStore.shared()
            var updated = try store.preferences()
            edit(&updated)
            try store.save(updated)
            preferences = updated
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    func flag(_ path: WritableKeyPath<FinderPreferences, Bool>) -> Binding<Bool> {
        Binding(get: { self.preferences[keyPath: path] }, set: { value in self.change { $0[keyPath: path] = value } })
    }

    func addApps() {
        let apps = FinderAppPicker.choose(multiple: true).compactMap(FinderApplication.init)
        guard !apps.isEmpty else { return }
        change { prefs in
            for app in apps where !prefs.applications.contains(where: { $0.id == app.id }) { prefs.applications.append(app) }
        }
    }
}

struct FinderSettings: View {
    @StateObject private var model = FinderSettingsModel()
    @State private var tab = "右键菜单"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PreferenceCard {
                PreferenceRow("访达扩展", detail: model.systemEnabled ? "已启用" : "请在系统设置中启用「Puar 右键助手」。",
                              icon: "macwindow") {
                    Button("管理扩展…") { FIFinderSyncController.showExtensionManagementInterface() }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                }
            }
            Picker("设置内容", selection: $tab) {
                ForEach(["右键菜单", "常用软件", "新建文件"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented).labelsHidden()
            switch tab {
            case "常用软件": appList
            case "新建文件":
                PreferenceCard("文件类型") {
                    ForEach(FinderFileTemplate.allCases) { template in
                        if template != FinderFileTemplate.allCases.first { PreferenceRule() }
                        PreferenceSwitch(title: "\(template.title) (.\(template.rawValue))", enabled:
                            Binding(get: { model.preferences.templates.contains(template) }, set: { enabled in
                                model.change { prefs in
                                    if enabled { prefs.templates.insert(template) } else { prefs.templates.remove(template) }
                                }
                            }))
                    }
                }
            default:
                PreferenceCard {
                    PreferenceSwitch(title: "显示右键菜单", enabled: model.flag(\.enabled))
                    PreferenceRule()
                    VStack(spacing: 0) {
                        PreferenceSwitch(title: "拷贝路径", icon: "link", enabled: model.flag(\.copyPaths))
                        PreferenceRule()
                        PreferenceSwitch(title: "复制文件名", icon: "doc.on.doc", enabled: model.flag(\.copyNames))
                        PreferenceRule()
                        PreferenceSwitch(title: "指定软件打开", icon: "macwindow", enabled: model.flag(\.openWith))
                        PreferenceRule()
                        PreferenceSwitch(title: "新建文件", icon: "document.badge.plus", enabled: model.flag(\.newFile))
                        PreferenceRule()
                        PreferenceSwitch(title: "快传到手机", detail: "右键文件直接发送到已连接的手机，未连接时自动打开连接页。", icon: "iphone.radiowaves.left.and.right", enabled: model.flag(\.sendToPhone))
                    }.disabled(!model.preferences.enabled)
                }
            }
            if let error = model.error { HandworkStatusBanner(tone: .danger, message: error) }
        }
        .onAppear { model.reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.reload() }
    }

    private var appList: some View {
        PreferenceCard {
            PreferenceRow("常用软件", detail: "固定的软件会直接出现在访达右键菜单。") {
                Button("添加软件…", action: model.addApps).buttonStyle(HandworkSecondaryButtonStyle())
            }
            ForEach(model.preferences.applications) { app in
                PreferenceRule()
                HStack {
                    if let url = app.url {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 22, height: 22)
                    }
                    Text(verbatim: app.name).lineLimit(1)
                    Spacer()
                    Toggle("固定", isOn: Binding(get: { app.pinned }, set: { pinned in
                        model.change { prefs in
                            if let index = prefs.applications.firstIndex(where: { $0.id == app.id }) {
                                prefs.applications[index].pinned = pinned
                            }
                        }
                    })).toggleStyle(.checkbox).accessibilityLabel("固定 \(app.name)")
                    Button {
                        model.change { $0.applications.removeAll { $0.id == app.id } }
                    } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain).help("移除 \(app.name)").accessibilityLabel("移除 \(app.name)")
                }.padding(.horizontal, 16).padding(.vertical, 9)
            }
        }
    }
}
