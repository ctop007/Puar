import SwiftUI
import UIKit
import PuarShared

/// iOS 原生自定义快捷键盘扩展入口控制器（`PuarKeyboardExtension`）。
/// 用户在任意 App（微信、备忘录、浏览器等）的输入框轻点地球键切换至此键盘，
/// 即可直接浏览并一键上屏输入「电脑剪贴板 / 手机历史 / 常用片段」或复制图片。
final class KeyboardViewController: UIInputViewController {
    private var hostingController: UIHostingController<PuarQuickKeyboardPanel>?

    override func viewDidLoad() {
        super.viewDidLoad()
        setupKeyboardHostingView()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 每次展开键盘时通知面板从 App Group 刷新最新跨端剪贴板与常用片段快照
        NotificationCenter.default.post(name: .puarKeyboardShouldReload, object: nil)
    }

    private func setupKeyboardHostingView() {
        let rootView = PuarQuickKeyboardPanel(
            needsGlobeKey: needsInputModeSwitchKey,
            onInsertText: { [weak self] text in
                guard let self, !text.isEmpty else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                self.textDocumentProxy.insertText(text)
            },
            onDeleteBackward: { [weak self] in
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
                self?.textDocumentProxy.deleteBackward()
            },
            onAdvanceNextKeyboard: { [weak self] in
                self?.advanceToNextInputMode()
            }
        )

        let host = UIHostingController(rootView: rootView)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear

        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let heightConstraint = view.heightAnchor.constraint(equalToConstant: 292)
        heightConstraint.priority = .defaultHigh

        NSLayoutConstraint.activate([
            heightConstraint,
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        hostingController = host
    }
}

extension Notification.Name {
    static let puarKeyboardShouldReload = Notification.Name("com.tiwei.puar.keyboard.reload")
}

/// Puar Handwork 风格紧凑快捷输入键盘面板。
struct PuarQuickKeyboardPanel: View {
    private enum PanelSection: Int, CaseIterable {
        case mac = 0
        case phone = 1
        case snippets = 2

        var title: String {
            switch self {
            case .mac: "电脑剪贴板"
            case .phone: "手机历史"
            case .snippets: "常用片段"
            }
        }
    }

    let needsGlobeKey: Bool
    let onInsertText: (String) -> Void
    let onDeleteBackward: () -> Void
    let onAdvanceNextKeyboard: () -> Void

    @State private var sharedStore = SharedAppGroupStorage()
    @State private var snapshot = SharedClipboardSnapshot()
    @State private var section: PanelSection = .mac
    @State private var selectedGroupId: String?
    @State private var bannerTip: String?
    @State private var isRefreshingRemote: Bool = false

    private let pineGreen = Color(red: 0.180, green: 0.490, blue: 0.357)

    var body: some View {
        VStack(spacing: 6) {
            // 顶部切换栏与实时拉取电脑剪贴板按钮
            HStack(spacing: 6) {
                ForEach(visibleSections, id: \.rawValue) { tab in
                    Button {
                        section = tab
                    } label: {
                        Text(tab.title)
                            .font(.system(size: 12.5, weight: section == tab ? .bold : .medium))
                            .foregroundStyle(section == tab ? Color.white : Color.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                section == tab ? pineGreen : Color(UIColor.secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 4)

                Button {
                    Task { await refreshDirectlyFromPairedMac() }
                } label: {
                    if isRefreshingRemote {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(pineGreen)
                            .padding(6)
                            .background(Color(UIColor.secondarySystemBackground), in: Circle())
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)

            if let tip = bannerTip {
                Text(tip)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(pineGreen, in: Capsule())
            }

            // 常用片段分组快速过滤胶囊
            if section == .snippets && !snapshot.snippetGroups.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        groupChip(title: "全部", active: selectedGroupId == nil) {
                            selectedGroupId = nil
                        }
                        ForEach(snapshot.snippetGroups) { group in
                            groupChip(title: group.name, active: selectedGroupId == group.id) {
                                selectedGroupId = (selectedGroupId == group.id) ? nil : group.id
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                }
            }

            // 条目滚动列表（点击直接上屏填入当前输入框）
            ScrollView {
                LazyVStack(spacing: 6) {
                    switch section {
                    case .mac:
                        clipListView(items: snapshot.macItems, emptyHint: "暂无电脑同步剪贴板，点击右上角刷新或打开 Puar 连接 Mac")
                    case .phone:
                        clipListView(items: snapshot.phoneItems, emptyHint: "暂无本机剪贴板历史")
                    case .snippets:
                        snippetListView()
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
            }

            // 底部键盘控制键行（地球切换键、空格、换行、退格删除）
            HStack(spacing: 8) {
                if needsGlobeKey {
                    keyboardActionKey(systemIcon: "globe", title: nil, action: onAdvanceNextKeyboard)
                }
                keyboardActionKey(systemIcon: nil, title: "空格") {
                    onInsertText(" ")
                }
                .frame(maxWidth: .infinity)

                keyboardActionKey(systemIcon: "return", title: "换行") {
                    onInsertText("\n")
                }
                keyboardActionKey(systemIcon: "delete.left", title: nil, action: onDeleteBackward)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        }
        .background(Color(UIColor.systemGroupedBackground))
        .onAppear {
            reloadFromAppGroup()
        }
        .onReceive(NotificationCenter.default.publisher(for: .puarKeyboardShouldReload)) { _ in
            reloadFromAppGroup()
        }
    }

    private var visibleSections: [PanelSection] {
        if snapshot.config.syncSnippets {
            return [.mac, .phone, .snippets]
        }
        return [.mac, .phone]
    }

    @ViewBuilder
    private func clipListView(items: [SyncClipEntry], emptyHint: String) -> some View {
        if items.isEmpty {
            Text(emptyHint)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.vertical, 32)
        } else {
            ForEach(items) { item in
                Button {
                    handleTapClip(item)
                } label: {
                    HStack(spacing: 8) {
                        if let b64 = item.thumbnailBase64,
                           let data = Data(base64Encoded: b64),
                           let uiImg = UIImage(data: data) {
                            Image(uiImage: uiImg)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 36, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(item.kind == SyncClipEntry.kindImage ? "图片 · 点击复制粘贴" : "点击直接上屏") · \(item.deviceName)")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(pineGreen)
                            Text(item.text?.isEmpty == false ? item.text! : (item.mediaFileName ?? "媒体条目"))
                                .font(.system(size: 13))
                                .foregroundStyle(Color.primary)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func snippetListView() -> some View {
        let list = snapshot.snippets.filter { selectedGroupId == nil || $0.groupId == selectedGroupId }
        if list.isEmpty {
            Text("暂无同步的电脑常用片段")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.vertical, 32)
        } else {
            ForEach(list) { snip in
                Button {
                    onInsertText(snip.text)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(snip.groupName.isEmpty ? snip.name : "\(snip.groupName) · \(snip.name)")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(pineGreen)
                        Text(snip.text)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.primary)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func groupChip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(active ? pineGreen : .secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    active ? pineGreen.opacity(0.15) : Color(UIColor.secondarySystemGroupedBackground),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private func keyboardActionKey(systemIcon: String?, title: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemIcon {
                    Image(systemName: systemIcon)
                        .font(.system(size: 13.5, weight: .medium))
                }
                if let title {
                    Text(title)
                        .font(.system(size: 12.5, weight: .medium))
                }
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func reloadFromAppGroup() {
        snapshot = sharedStore.loadClipboardSnapshot()
        if !snapshot.config.syncSnippets && section == .snippets {
            section = .mac
        }
    }

    private func handleTapClip(_ item: SyncClipEntry) {
        if item.kind == SyncClipEntry.kindText {
            onInsertText(item.text ?? "")
            return
        }
        // 图片条目：优先从 App Group 共享缓存读取原图写入系统剪贴板，未下载时使用缩略图
        if let mediaId = item.mediaId, PuarFormatters.isSafeMediaFileName(mediaId) {
            let fileURL = sharedStore.clipboardMediaDirURL.appendingPathComponent(mediaId, isDirectory: false)
            if let data = try? Data(contentsOf: fileURL), let img = UIImage(data: data) {
                UIPasteboard.general.image = img
                showBanner("原图已复制，在输入框长按粘贴")
                return
            }
        }
        if let b64 = item.thumbnailBase64,
           let data = Data(base64Encoded: b64),
           let img = UIImage(data: data) {
            UIPasteboard.general.image = img
            showBanner("图片已复制，在输入框长按粘贴")
            return
        }
        if let text = item.text, !text.isEmpty {
            onInsertText(text)
        }
    }

    /// 当用户在键盘设置中开启「允许完全访问」时，键盘可直接通过局域网从已绑定 Mac 实时拉取最新剪贴板与常用片段。
    private func refreshDirectlyFromPairedMac() async {
        reloadFromAppGroup()
        guard let paired = sharedStore.loadPairedComputer(), !paired.primaryHost.isEmpty else {
            showBanner("已刷新本地共享缓存")
            return
        }
        isRefreshingRemote = true
        defer { isRefreshingRemote = false }

        let client = PuarApiClient()
        for host in paired.lastHosts where !host.isEmpty {
            if let state = try? await client.fetchClipboardState(host: host, port: paired.port, token: paired.token, sinceMillis: 0) {
                let macTrim = ClipboardPolicyEngine.trimHistoryAndFindOrphanMedia(
                    candidates: ClipboardPolicyEngine.filterBySyncTypes(entries: state.macItems, config: state.config),
                    maxHistoryCount: state.config.normalizedMaxCount
                )
                let phoneTrim = ClipboardPolicyEngine.trimHistoryAndFindOrphanMedia(
                    candidates: ClipboardPolicyEngine.filterBySyncTypes(entries: state.phoneItems + snapshot.phoneItems, config: state.config),
                    maxHistoryCount: state.config.normalizedMaxCount,
                    otherRetainedEntries: macTrim.retainedEntries
                )
                let snips = ClipboardPolicyEngine.resolveSyncedSnippets(
                    config: state.config,
                    groups: state.snippetGroups,
                    snippets: state.snippets
                )
                let fresh = SharedClipboardSnapshot(
                    config: state.config,
                    macItems: macTrim.retainedEntries,
                    phoneItems: phoneTrim.retainedEntries,
                    snippetGroups: snips.groups,
                    snippets: snips.snippets,
                    updatedAtMillis: state.serverTime
                )
                sharedStore.saveClipboardSnapshot(fresh)
                snapshot = fresh
                showBanner("已从 \(paired.deviceName) 同步最新内容")
                return
            }
        }
        showBanner("已刷新缓存（电脑暂不在同网）")
    }

    private func showBanner(_ text: String) {
        bannerTip = text
        Task {
            try? await Task.sleep(for: .seconds(2.0))
            if bannerTip == text {
                bannerTip = nil
            }
        }
    }
}
