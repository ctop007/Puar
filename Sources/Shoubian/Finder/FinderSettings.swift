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

/// 配置和扩展状态一起读取，允许界面测试使用临时目录而不接触真实访达设置。
struct FinderSettingsSource {
    var store: () throws -> FinderStore = FinderStore.shared
    var isEnabled: @MainActor () -> Bool = { FIFinderSyncController.isExtensionEnabled }
}

extension EnvironmentValues {
    @Entry var finderSettingsSource = FinderSettingsSource()
}

@MainActor
final class FinderSettingsModel: ObservableObject {
    @Published private(set) var preferences = FinderPreferences(applications: [])
    @Published private(set) var systemEnabled = false
    @Published private(set) var error: String?
    @Published private(set) var removed: (app: FinderApplication, index: Int)?
    @Published private(set) var notice: String?
    private var store: FinderStore?

    func reload(_ source: FinderSettingsSource) {
        systemEnabled = source.isEnabled()
        do {
            let current = try source.store()
            preferences = try current.preferences()
            store = current
            error = nil
        } catch {
            store = nil
            self.error = error.localizedDescription
        }
    }

    @discardableResult
    func change(_ edit: (inout FinderPreferences) -> Void) -> Bool {
        guard let store else { return false }
        do {
            var updated = try store.preferences()
            let initial = updated
            edit(&updated)
            if initial != updated { try store.save(updated) }
            preferences = updated
            notice = nil
            error = nil
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func flag(_ path: WritableKeyPath<FinderPreferences, Bool>) -> Binding<Bool> {
        Binding(get: { self.preferences[keyPath: path] }, set: { value in self.change { $0[keyPath: path] = value } })
    }

    func addApps(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let apps = urls.compactMap(FinderApplication.init)
        var added = 0, refreshed = 0
        guard change({ prefs in
            for var app in apps {
                if let index = prefs.applications.firstIndex(where: { $0.id == app.id }) {
                    // 同一软件重新安装或移到新目录时保留固定状态和排序。
                    app.pinned = prefs.applications[index].pinned
                    if prefs.applications[index] != app {
                        prefs.applications[index] = app
                        refreshed += 1
                    }
                } else {
                    prefs.applications.append(app)
                    added += 1
                }
            }
        }) else { return }
        removed = nil
        if apps.count < urls.count { notice = "已跳过 \(urls.count - apps.count) 个无效的应用" }
        else if refreshed > 0 { notice = "已更新 \(refreshed) 款软件的位置" }
        else if added == 0 { notice = "所选软件已在列表中" }
    }

    func move(_ id: String, by offset: Int) {
        guard offset == 1 || offset == -1 else { return }
        change { prefs in
            guard let index = prefs.applications.firstIndex(where: { $0.id == id }) else { return }
            let group = prefs.applications.indices.filter { prefs.applications[$0].pinned == prefs.applications[index].pinned }
            guard let position = group.firstIndex(of: index), group.indices.contains(position + offset) else { return }
            prefs.applications.swapAt(index, group[position + offset])
        }
    }

    func remove(_ id: String) {
        var result: (FinderApplication, Int)?
        if change({ prefs in
            guard let index = prefs.applications.firstIndex(where: { $0.id == id }) else { return }
            result = (prefs.applications.remove(at: index), index)
        }) { removed = result }
    }

    func undoRemoval() {
        guard let removed else { return }
        if change({ prefs in
            guard !prefs.applications.contains(where: { $0.id == removed.app.id }) else { return }
            prefs.applications.insert(removed.app, at: min(removed.index, prefs.applications.count))
        }) { self.removed = nil }
    }
}

struct FinderSettings: View {
    @Environment(\.finderSettingsSource) private var source
    @StateObject private var model = FinderSettingsModel()
    @State private var tab = "右键菜单"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PreferenceCard {
                PreferenceRow("访达扩展", detail: model.systemEnabled ? nil : "请在系统设置中启用「Puar 右键助手」",
                              icon: "macwindow") {
                    if model.systemEnabled { HandworkBadge(text: "已启用", tone: .accent, dot: true) }
                    Button("管理扩展…") { FIFinderSyncController.showExtensionManagementInterface() }
                        .buttonStyle(HandworkSecondaryButtonStyle()).fixedSize()
                }
            }
            if let error = model.error {
                HandworkStatusBanner(tone: .danger, message: error, actionTitle: "重试") { model.reload(source) }
            } else {
                HandworkSegmentedPicker(options: ["右键菜单", "常用软件", "新建文件"].map { .init(value: $0, title: $0) },
                                        selection: $tab, title: "右键助手设置")
                if tab != "右键菜单", !model.preferences.enabled {
                    HandworkStatusBanner(tone: .neutral, message: "右键菜单已关闭", actionTitle: "开启") {
                        model.change { $0.enabled = true }
                    }
                }
                switch tab {
                case "常用软件": appList
                case "新建文件": fileTypes
                default: menuOptions
                }
            }
        }
        .onAppear { model.reload(source) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.reload(source) }
    }

    private var menuOptions: some View {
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
                PreferenceSwitch(title: "快传到手机", icon: "iphone.radiowaves.left.and.right", enabled: model.flag(\.sendToPhone))
            }.disabled(!model.preferences.enabled)
        }
    }

    @ViewBuilder private var fileTypes: some View {
        if model.preferences.enabled && !model.preferences.newFile {
            HandworkStatusBanner(tone: .neutral, message: "新建文件菜单已关闭", actionTitle: "开启") {
                model.change { $0.newFile = true }
            }
        } else if model.preferences.templates.isEmpty {
            HandworkStatusBanner(tone: .neutral, message: "选择文件类型后才会显示新建菜单", actionTitle: "全部开启") {
                model.change { $0.templates = Set(FinderFileTemplate.allCases) }
            }
        }
        PreferenceCard {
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
    }

    @ViewBuilder private var appList: some View {
        if model.preferences.enabled && !model.preferences.openWith {
            HandworkStatusBanner(tone: .neutral, message: "指定软件打开已关闭", actionTitle: "开启") {
                model.change { $0.openWith = true }
            }
        }
        if let removed = model.removed {
            HandworkStatusBanner(tone: .neutral, message: "已移除\(removed.app.name)", actionTitle: "撤销", action: model.undoRemoval)
        } else if let message = model.notice {
            HandworkStatusBanner(tone: .info, message: message)
        }
        PreferenceCard {
            PreferenceRow("常用软件", detail: "固定的软件直接显示在右键菜单中") {
                Button("添加软件…") { model.addApps(FinderAppPicker.choose(multiple: true)) }
                    .buttonStyle(HandworkSecondaryButtonStyle()).fixedSize()
            }
            ForEach([true, false], id: \.self) { pinned in
                let items = model.preferences.applications.filter { $0.pinned == pinned }
                ForEach(items) { app in
                    PreferenceRule()
                    appRow(app, group: items)
                }
            }
        }
    }

    private func appRow(_ app: FinderApplication, group: [FinderApplication]) -> some View {
        let url = app.url
        return HStack(spacing: 10) {
            if let url {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 24, height: 24)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "questionmark.app.dashed").frame(width: 24).foregroundStyle(HandworkStyle.warningInk)
                    .accessibilityHidden(true)
            }
            Text(verbatim: app.name).font(HandworkStyle.rowTitle).lineLimit(1).truncationMode(.middle)
                .help(url?.path ?? app.name)
            if url == nil { HandworkBadge(text: "找不到软件", tone: .warning) }
            Spacer(minLength: 0)
            Toggle("固定", isOn: Binding(get: { app.pinned }, set: { pinned in
                model.change { prefs in
                    if let index = prefs.applications.firstIndex(where: { $0.id == app.id }) {
                        prefs.applications[index].pinned = pinned
                    }
                }
            })).toggleStyle(.checkbox).accessibilityLabel("固定 \(app.name)")
            Menu {
                Button("上移") { model.move(app.id, by: -1) }.disabled(group.first?.id == app.id)
                Button("下移") { model.move(app.id, by: 1) }.disabled(group.last?.id == app.id)
                Divider()
                if let url {
                    Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
                Button("从列表移除", role: .destructive) { model.remove(app.id) }
            } label: {
                Image(systemName: "ellipsis").frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("排序或移除").accessibilityLabel("\(app.name) 的更多操作")
        }.padding(.horizontal, 16).padding(.vertical, 8)
    }
}
