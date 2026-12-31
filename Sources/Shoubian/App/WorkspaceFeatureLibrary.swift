import SwiftUI

enum HistoryFilter: String, CaseIterable {
    case all = "全部", text = "文本", link = "链接", image = "图片", color = "颜色"

    init(item: ClipItem) {
        switch ClipContentKind(item) {
        case .text, .snippet: self = .text
        case .color: self = .color
        case .link: self = .link
        case .image: self = .image
        }
    }

    var symbol: String {
        switch self {
        case .all: "layout-grid"
        case .text: "align-left"
        case .link: "link"
        case .image: "image"
        case .color: "pipette"
        }
    }
}

private enum WorkspaceClipCopy: Equatable {
    case original, text(String)
}

struct WorkspaceClipboard: View {
    @ObservedObject var controller: ClipboardController
    private var snippets: Bool { controller.workspaceSection == .snippets }
    private var isPhoneSection: Bool { controller.workspaceSection == .phone }
    @State private var filter = HistoryFilter.all
    @State private var snippetGroup: UUID?
    @State private var historyQuery = ""
    @State private var phoneQuery = ""
    @State private var snippetQuery = ""
    private var query: Binding<String> {
        switch controller.workspaceSection {
        case .history: $historyQuery
        case .phone: $phoneQuery
        case .snippets: $snippetQuery
        }
    }
    @State private var detail: ClipItem?
    @State private var copied: (id: UUID, content: WorkspaceClipCopy)?
    @State private var copyFeedback: Task<Void, Never>?
    @State private var pinnedID: UUID?
    @State private var pinFeedback: Task<Void, Never>?

    var body: some View {
        let matches = controller.rows(snippets: snippets, phone: isPhoneSection, query: query.wrappedValue, group: snippetGroup)
        let groups = (snippets || isPhoneSection) ? [:] : Dictionary(grouping: matches, by: HistoryFilter.init(item:))
        let visible = (snippets || isPhoneSection || filter == .all) ? matches : groups[filter, default: []]
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HandworkSegmentedPicker(options: [
                    .init(value: ClipboardController.WorkspaceSection.history, title: "历史记录", count: controller.history.count),
                    .init(value: ClipboardController.WorkspaceSection.phone, title: "手机剪贴板", count: controller.phoneHistory.count),
                    .init(value: ClipboardController.WorkspaceSection.snippets, title: "常用片段", count: controller.snippets.count)
                ], selection: $controller.workspaceSection, title: "剪贴板内容")
                .frame(width: 320)
                Spacer(minLength: 0)
                WorkspaceSearch(placeholder: snippets ? "搜索片段" : (isPhoneSection ? "搜索手机剪贴板" : "搜索历史"),
                                query: query, findShortcut: true) {
                    if let first = visible.first { detail = first }
                }.frame(minWidth: 102, maxWidth: 204)
                if snippets {
                    Button(action: newSnippet) { HandworkLabel("新建片段", icon: "plus") }
                        .buttonStyle(HandworkPrimaryButtonStyle()).keyboardShortcut("n").fixedSize()
                    SnippetTransferMenu(controller: controller)
                        .menuStyle(.button).buttonStyle(HandworkGhostIconButtonStyle())
                        .menuIndicator(.hidden).labelStyle(.iconOnly)
                        .help("导入或导出片段").accessibilityLabel("导入或导出片段")
                } else if isPhoneSection && !controller.phoneHistory.isEmpty {
                    Button("清空手机记录") { controller.clearPhoneClipHistory() }
                        .buttonStyle(HandworkDestructiveButtonStyle()).controlSize(.small)
                }
                Button(action: controller.showSettings) { HandworkIcon("sliders-horizontal", size: 13.5) }
                    .buttonStyle(HandworkGhostIconButtonStyle()).help("剪贴板设置").accessibilityLabel("剪贴板设置")
            }
            if !snippets && !isPhoneSection, controller.historyEnabled || !controller.history.isEmpty { historyStatus }
            if isPhoneSection { phoneSyncBanner }
            HandworkCard(padding: 0) {
                VStack(spacing: 0) {
                    if snippets {
                        snippetResults(matches)
                    } else if isPhoneSection {
                        if controller.phoneHistory.isEmpty && phoneQuery.isEmpty {
                            emptyPhoneHistory.frame(maxHeight: .infinity)
                        } else {
                            results(visible)
                        }
                    } else if controller.history.isEmpty, historyQuery.isEmpty {
                        emptyHistory.frame(maxHeight: .infinity)
                    } else {
                        filterBar(groups, total: matches.count)
                        HandworkDivider()
                        results(visible)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if !controller.status.isEmpty { HandworkStatusBanner(tone: .danger, message: controller.status) }
        }
        .onAppear { controller.refresh(); controller.reloadPhoneClipboardState() }
        .onDisappear {
            copyFeedback?.cancel(); copied = nil
            pinFeedback?.cancel(); pinnedID = nil
        }
        .sheet(item: $detail) { item in
            WorkspaceClipDetail(item: item, snippet: snippets, controller: controller,
                                copied: copied?.id == item.id ? copied?.content : nil,
                                pinned: pinnedID == item.id,
                                copy: { copy(item, content: $0) },
                                pin: { pin(item) },
                                close: { detail = nil })
        }
    }

    private var phoneSyncBanner: some View {
        HandworkCard(padding: 12) {
            HStack(spacing: 9) {
                HandworkIcon("monitor-smartphone", size: 14, weight: .medium).foregroundStyle(HandworkStyle.inkAccent)
                    .accessibilityHidden(true)
                Text("手机剪贴板互通").font(HandworkStyle.rowTitle)
                HandworkBadge(
                    text: controller.phoneSyncConfig.enabled ? "上限 \(controller.phoneSyncConfig.maxHistoryCount) 条" : "未开启",
                    tone: controller.phoneSyncConfig.enabled ? .accent : .neutral,
                    dot: true
                )
                if controller.phoneSyncConfig.enabled {
                    let enabledKinds = [
                        controller.phoneSyncConfig.syncText ? "文本" : nil,
                        controller.phoneSyncConfig.syncImage ? "图片" : nil,
                        controller.phoneSyncConfig.syncVideo ? "视频" : nil,
                        controller.phoneSyncConfig.syncSnippets ? "含常用片段" : nil
                    ].compactMap { $0 }.joined(separator: " · ")
                    Text(enabledKinds)
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button("同步设置…", action: controller.showSettings)
                    .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                Toggle("启用手机剪贴板互通", isOn: Binding(
                    get: { controller.phoneSyncConfig.enabled },
                    set: { v in controller.updatePhoneSyncConfig { $0.enabled = v } }
                ))
                .toggleStyle(HandworkSwitchToggleStyle()).labelsHidden().accessibilityLabel("启用手机剪贴板互通")
            }.foregroundStyle(HandworkStyle.textPrimary)
        }
    }

    @ViewBuilder private var emptyPhoneHistory: some View {
        if !controller.phoneSyncConfig.enabled {
            HandworkEmptyState(
                symbol: "wifi-off",
                title: "手机剪贴板互通已关闭",
                detail: "开启后，手机与电脑处于同一局域网连接时可双向同步剪贴板与常用片段。",
                actionTitle: "开启互通"
            ) {
                controller.updatePhoneSyncConfig { $0.enabled = true }
            }
        } else {
            HandworkEmptyState(
                symbol: "monitor-smartphone",
                title: "等待手机同步剪贴板",
                detail: "开启「局域网快传」并连接手机 Puar 客户端后，手机复制的内容会自动出现在这里。"
            )
        }
    }

    @ViewBuilder private func results(_ items: [ClipItem]) -> some View {
        if items.isEmpty {
            emptyState.frame(maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        WorkspaceClipRow(item: item, snippet: snippets, showGroup: snippetGroup == nil, controller: controller,
                                         copied: copied?.id == item.id, pinned: pinnedID == item.id,
                                         open: { detail = item },
                                         copy: { copy(item, content: $0) },
                                         pin: { pin(item) })
                        if item.id != items.last?.id { HandworkDivider().padding(.leading, 58) }
                    }
                }.padding(6)
            }
            .id(query.wrappedValue)
            .id(snippets ? snippetGroup?.uuidString : filter.rawValue)
        }
    }

    private var historyStatus: some View {
        HandworkCard(padding: 12) {
            HStack(spacing: 9) {
                HandworkIcon("history", size: 14, weight: .medium).foregroundStyle(HandworkStyle.inkAccent)
                    .accessibilityHidden(true)
                Text("记录剪贴板历史").font(HandworkStyle.rowTitle)
                if !controller.historyEnabled { HandworkBadge(text: "未开启", dot: true) }
                else if controller.paused { HandworkBadge(text: "已暂停", tone: .warning, dot: true) }
                else { HandworkBadge(text: "采集中", tone: .accent, dot: true) }
                Spacer(minLength: 4)
                if controller.historyEnabled {
                    Button(controller.paused ? "继续记录" : "暂停") {
                        controller.setPreference(!controller.paused, key: ClipPref.paused)
                    }.buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                }
                Toggle("记录剪贴板历史", isOn: Binding(get: { controller.historyEnabled }, set: { enabled in
                    if enabled { requestHistory() }
                    else if !enabled { controller.setPreference(false, key: ClipPref.history) }
                })).toggleStyle(HandworkSwitchToggleStyle()).labelsHidden().accessibilityLabel("记录剪贴板历史")
            }.foregroundStyle(HandworkStyle.textPrimary)
        }
    }

    private func requestHistory() {
        if let window = NSApp.keyWindow { controller.confirmEnable(from: window) }
    }

    @ViewBuilder private var emptyHistory: some View {
        if !controller.historyEnabled {
            HandworkEmptyState(symbol: "clipboard-list", title: "剪贴板历史未开启",
                               actionTitle: "开启历史记录", action: requestHistory)
        } else if controller.paused {
            HandworkEmptyState(symbol: "circle-pause", title: "暂无剪贴记录")
        } else {
            HandworkEmptyState(symbol: "clipboard-list", title: "等待复制内容",
                               detail: "复制文字、链接或图片后，会出现在这里。")
        }
    }

    private func filterBar(_ groups: [HistoryFilter: [ClipItem]], total: Int) -> some View {
        HStack(spacing: 4) {
            ViewThatFits(in: .horizontal) {
                filters(groups, total: total, icons: true)
                filters(groups, total: total, icons: false)
            }
            Spacer(minLength: 2)
            Button("清空历史…") {
                if let window = NSApp.keyWindow { controller.confirmClear(from: window) }
            }.buttonStyle(HandworkDestructiveButtonStyle()).controlSize(.small).disabled(controller.history.isEmpty)
        }.padding(.horizontal, 12).padding(.vertical, 9)
    }

    private func filters(_ groups: [HistoryFilter: [ClipItem]], total: Int, icons: Bool) -> some View {
        HStack(spacing: icons ? 4 : 1) {
            ForEach(HistoryFilter.allCases, id: \.self) { option in
                filterChip(option.rawValue, symbol: icons ? option.symbol : nil,
                           count: option == .all ? total : groups[option]?.count ?? 0,
                           selected: filter == option) { filter = option }
            }
        }.fixedSize()
    }

    private func snippetResults(_ matches: [ClipItem]) -> some View {
        HStack(spacing: 0) {
            SnippetSidebar(controller: controller, selection: $snippetGroup)
            Divider()
            results(matches).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func newSnippet() {
        let group = controller.snippetLibrary.groups.first { $0.id == snippetGroup }
        controller.edit(nil, group: group?.name ?? "常用")
    }

    private func filterChip(_ title: String, symbol: String?, count: Int, selected: Bool,
                            action: @escaping () -> Void) -> some View {
        let ink = selected ? HandworkStyle.inkAccent : HandworkStyle.textSecondary
        return Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { HandworkIcon(symbol, size: 11.5).accessibilityHidden(true) }
                Text(verbatim: title).font(.system(size: 12, weight: selected ? .semibold : .regular))
                Text(String(count)).font(HandworkStyle.micro)
                    .foregroundStyle(count == 0 ? HandworkStyle.textTertiary : ink)
            }
            .foregroundStyle(ink).fixedSize()
            .padding(.horizontal, symbol == nil ? 5 : 8).frame(height: 25)
            .background(selected ? HandworkStyle.softAccent : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityLabel(title).accessibilityValue("\(count) 条")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var emptyState: some View {
        if !query.wrappedValue.isEmpty || (!snippets && filter != .all) {
            HandworkEmptyState(symbol: "search", title: "没有匹配的内容",
                               actionTitle: "重置筛选") {
                query.wrappedValue = ""
                if !snippets { filter = .all }
            }
        } else if snippets, snippetGroup != nil {
            HandworkEmptyState(symbol: "folder", title: "这个分组还没有片段", actionTitle: "新建片段", action: newSnippet)
        } else {
            HandworkEmptyState(symbol: snippets ? "bookmark" : "clipboard-list", title: snippets ? "暂无常用片段" : "暂无剪贴记录")
        }
    }

    private func copy(_ item: ClipItem, content: WorkspaceClipCopy) {
        copyFeedback?.cancel()
        copied = nil
        copyFeedback = Task { @MainActor in
            let output: ClipItem
            switch content {
            case .original: output = item
            case .text(let value): output = item.replacingText(with: value)
            }
            guard !Task.isCancelled, await controller.copyToClipboard(output), !Task.isCancelled else { return }
            copied = (item.id, content)
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            copied = nil
        }
    }

    private func pin(_ item: ClipItem) {
        pinFeedback?.cancel()
        pinnedID = nil
        let hostWindow = NSApp.keyWindow
        pinFeedback = Task { @MainActor in
            guard !Task.isCancelled, await controller.pinImage(item, from: hostWindow), !Task.isCancelled else { return }
            pinnedID = item.id
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            pinnedID = nil
        }
    }
}

private struct WorkspaceClipRow: View {
    let item: ClipItem
    let snippet: Bool
    let showGroup: Bool
    let controller: ClipboardController
    let copied: Bool
    let pinned: Bool
    let open: () -> Void
    let copy: (WorkspaceClipCopy) -> Void
    let pin: () -> Void
    @State private var hovered = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        let kind = ClipContentKind(item, snippet: snippet)
        HStack(spacing: 5) {
            Button(action: open) {
                HStack(spacing: 11) {
                    thumbnail(kind)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: item.title).font(HandworkStyle.rowTitle).foregroundStyle(HandworkStyle.textPrimary)
                            .lineLimit(1).truncationMode(.tail)
                        HStack(spacing: 6) {
                            if snippet {
                                if showGroup, !item.group.isEmpty { HandworkBadge(text: item.group, tone: .accent) }
                                if !item.snippetEnabled { HandworkIcon("eye-off", size: 12).accessibilityLabel("已在快捷面板隐藏") }
                                if !item.preview.isEmpty { Text(verbatim: item.preview).lineLimit(1) }
                            } else {
                                if case .color = kind { HandworkBadge(text: kind.title, tone: .accent) }
                                if !item.source.isEmpty { HandworkBadge(text: item.source).lineLimit(1) }
                                Text(item.date.formatted(date: .abbreviated, time: .shortened))
                                    .monospacedDigit().lineLimit(1)
                            }
                        }.font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if !snippet {
                Button(role: .destructive, action: confirmRemoval) {
                    HandworkIcon("trash-2", size: 13).foregroundStyle(HandworkStyle.dangerInk)
                }
                .buttonStyle(HandworkGhostIconButtonStyle()).help("删除记录").accessibilityLabel("删除记录")
                .disabled(!hovered).opacity(hovered ? 1 : 0).accessibilityHidden(!hovered)
            }
            if item.isImage, controller.onPinImage != nil {
                Button(action: pin) {
                    HandworkIcon(pinned ? "check" : "pin", size: 13)
                        .foregroundStyle(pinned ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                }
                .buttonStyle(HandworkGhostIconButtonStyle())
                .background(pinned ? HandworkStyle.softAccent : .clear, in: HandworkStyle.shape(HandworkStyle.Radius.button))
                .accessibilityLabel(pinned ? "已贴图" : "贴图到桌面").help(pinned ? "已贴图" : "贴图到桌面")
            }
            Button { copy(.original) } label: {
                HandworkIcon(copied ? "check" : "copy", size: 13)
                    .foregroundStyle(copied ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
            }
            .buttonStyle(HandworkGhostIconButtonStyle())
            .background(copied ? HandworkStyle.softAccent : .clear, in: HandworkStyle.shape(HandworkStyle.Radius.button))
            .accessibilityLabel(copied ? "已复制" : "复制").help(copied ? "已复制" : "复制")
            Menu { actions } label: {
                HandworkIcon("ellipsis", size: 13.5).frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("更多操作").help("更多操作")
        }
        .controlSize(.small).padding(.horizontal, 9).padding(.vertical, 7)
        .background(hovered ? HandworkStyle.softAccent.opacity(0.55) : .clear, in: HandworkStyle.shape(HandworkStyle.Radius.field))
        .contentShape(Rectangle()).onHover { hovered = $0 }.contextMenu { actions }
        .modifier(SnippetRowDrop(item: item, controller: controller))
    }

    private func thumbnail(_ kind: ClipContentKind) -> some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.button)
        let side: CGFloat = item.isImage ? 32 : 36
        return Group {
            if case .color(let swatch) = kind {
                ClipSwatchPreview(swatch: swatch, cornerRadius: HandworkStyle.Radius.button, checkSize: 4)
                    .frame(width: 32, height: 32)
            } else {
                ZStack {
                    if item.isImage { ClipboardTransparencyGrid(side: 4) }
                    else { shape.fill(Color(nsColor: kind.tint)) }
                    if let data = item.thumbnail, let image = ClipThumbnailCache.image(for: item.id, data: data) {
                        Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(2)
                    } else {
                        HandworkIcon(kind.symbol, size: 15, weight: .medium)
                            .foregroundStyle(Color(nsColor: kind.ink))
                    }
                }
                .frame(width: side, height: side).clipShape(shape)
                .overlay {
                    if item.isImage { shape.strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(scale)) }
                }
            }
        }
        .frame(width: 36, height: 36)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var actions: some View {
        Button(item.isImage ? "查看图片" : "查看全文", action: open)
        Button("复制") { copy(.original) }
        if item.isImage, controller.onPinImage != nil {
            Button("贴图到桌面", action: pin)
        }
        if !snippet, let text = item.singleLineText {
            Button("压缩为单行并复制") { copy(.text(text)) }
        }
        if snippet {
            Button("编辑片段") { controller.edit(item) }
            if let group = item.snippetGroupID {
                Menu("移到分组") {
                    ForEach(controller.snippetLibrary.groups) { folder in
                        Button(folder.name) { controller.changeSnippets { try $0.moveSnippet(item.id, to: folder.id) } }
                            .disabled(folder.id == group)
                    }
                }
                Button("组内上移") { controller.changeSnippets { try $0.move(item.id, in: .snippets(in: group), by: -1) } }
                    .disabled(controller.snippets.first(where: { $0.snippetGroupID == group })?.id == item.id)
                Button("组内下移") { controller.changeSnippets { try $0.move(item.id, in: .snippets(in: group), by: 1) } }
                    .disabled(controller.snippets.last(where: { $0.snippetGroupID == group })?.id == item.id)
                Button(item.snippetEnabled ? "在快捷面板隐藏" : "在快捷面板显示") {
                    controller.changeSnippets { try $0.setSnippetEnabled(!item.snippetEnabled, id: item.id, group: false) }
                }
            }
        } else if !item.isImage {
            if controller.hasSelectableFavoriteGroups {
                Menu("加入常用片段") {
                    ForEach(controller.snippetLibrary.groups) { folder in
                        Button(folder.name) { controller.favorite(item, group: folder.name) }
                    }
                    Divider()
                    Button("编辑并选择分组…") {
                        let preferred = controller.snippetLibrary.groups.first(where: { $0.name == "常用" })?.name
                            ?? controller.snippetLibrary.groups.first?.name ?? "常用"
                        controller.edit(nil, group: preferred, prefilledText: item.text)
                    }
                }
            } else {
                Button("加入常用片段") { controller.favorite(item) }
            }
        }
        if !item.isImage, let translate = controller.onTranslate { Button("翻译") { translate(item.text, {}) } }
        if !item.isImage, let todo = controller.onTodo { Button("新建待办") { todo(item.text, {}) } }
        Divider()
        if snippet {
            Button("删除片段…", role: .destructive) { controller.remove(item, from: NSApp.keyWindow) }
        } else {
            Button("删除记录…", role: .destructive, action: confirmRemoval)
        }
    }

    private func confirmRemoval() {
        if controller.phoneHub.phoneEntry(id: item.id) != nil {
            controller.removePhoneClipItem(item)
            return
        }
        if let window = NSApp.keyWindow { controller.confirmRemoveHistoryItem(item, from: window) }
    }
}

private struct WorkspaceClipDetail: View {
    let item: ClipItem
    let snippet: Bool
    let controller: ClipboardController
    let copied: WorkspaceClipCopy?
    let pinned: Bool
    let copy: (WorkspaceClipCopy) -> Void
    let pin: () -> Void
    let close: () -> Void
    @State private var fullImage: NSImage?

    var body: some View {
        let kind = ClipContentKind(item, snippet: snippet)
        let copyTitle = if case .color = kind { "复制原文" } else { "复制" }
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(verbatim: title(for: kind)).font(HandworkStyle.sectionTitle).lineLimit(2).textSelection(.enabled)
                HandworkBadge(text: kind.title, icon: kind.symbol, tone: tone(for: kind))
                Spacer()
                if let pixels = fullImage?.representations.first {
                    Text(verbatim: "\(pixels.pixelsWide) × \(pixels.pixelsHigh) px")
                        .font(HandworkStyle.micro).foregroundStyle(HandworkStyle.textSecondary)
                }
            }
            HStack(spacing: 8) {
                if !item.group.isEmpty { HandworkLabel(item.group, icon: "folder", size: 12) }
                if !item.source.isEmpty { HandworkLabel(item.source, icon: "app-window", size: 12) }
                Text(item.date.formatted(date: .abbreviated, time: .shortened)).monospacedDigit()
            }.font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary).lineLimit(1)
            HandworkCard(padding: 0) {
                if case .color(let swatch) = kind {
                    VStack(alignment: .leading, spacing: 10) {
                        ClipSwatchPreview(swatch: swatch, cornerRadius: 10)
                            .frame(maxWidth: .infinity, minHeight: 48, maxHeight: .infinity)
                        HStack(spacing: 8) {
                            formatButton(swatch.hex, format: "HEX")
                            formatButton(swatch.rgb, format: swatch.alpha < 1 ? "RGBA" : "RGB")
                        }
                    }.padding(12)
                } else if item.isImage {
                    ZStack {
                        ClipboardTransparencyGrid()
                        if let image = fullImage ?? item.thumbnail.flatMap(NSImage.init(data:)) {
                            Image(nsImage: image).resizable().scaledToFit().padding(10).accessibilityLabel(item.title)
                        }
                    }.clipShape(HandworkStyle.shape(HandworkStyle.Radius.card))
                } else {
                    ScrollView {
                        Text(verbatim: item.text).font(.system(size: 14)).lineSpacing(4).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    }
                }
            }
            HStack(spacing: 8) {
                Button { copy(.original) } label: {
                    HandworkLabel(copied == .original ? "已复制" : copyTitle, icon: copied == .original ? "check" : "copy")
                        .foregroundStyle(copied == .original ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)
                }.buttonStyle(HandworkSecondaryButtonStyle())
                if item.isImage, controller.onPinImage != nil {
                    Button(action: pin) {
                        HandworkLabel(pinned ? "已贴图" : "贴图到桌面", icon: pinned ? "check" : "pin")
                            .foregroundStyle(pinned ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)
                    }.buttonStyle(HandworkSecondaryButtonStyle())
                }
                if !snippet, !item.isImage {
                    if controller.hasSelectableFavoriteGroups {
                        Menu {
                            ForEach(controller.snippetLibrary.groups) { folder in
                                Button(folder.name) { controller.favorite(item, group: folder.name) }
                            }
                            Divider()
                            Button("编辑并选择分组…") {
                                let preferred = controller.snippetLibrary.groups.first(where: { $0.name == "常用" })?.name
                                    ?? controller.snippetLibrary.groups.first?.name ?? "常用"
                                close()
                                controller.edit(nil, group: preferred, prefilledText: item.text)
                            }
                        } label: {
                            HandworkLabel("加入常用片段", icon: "bookmark")
                        }
                        .menuStyle(.button)
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        .fixedSize()
                    } else {
                        Button {
                            controller.favorite(item)
                        } label: {
                            HandworkLabel("加入常用片段", icon: "bookmark")
                        }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                    }
                }
                Spacer()
                Button("完成", action: close).buttonStyle(HandworkPrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
        }
        .padding(18).frame(minWidth: 380, idealWidth: 530, minHeight: 285, idealHeight: 360)
        .foregroundStyle(HandworkStyle.textPrimary).background(HandworkStyle.canvas)
        .task(id: item.id) {
            fullImage = nil
            if item.isImage, let data = try? await controller.imageData(for: item), !Task.isCancelled {
                fullImage = NSImage(data: data)
            }
        }
    }

    private func formatButton(_ value: String, format: String) -> some View {
        let didCopy = copied == .text(value)
        return Button { copy(.text(value)) } label: {
            HStack(spacing: 5) {
                Text(verbatim: value).font(.system(size: 12, weight: .medium, design: .monospaced)).lineLimit(1)
                HandworkIcon(didCopy ? "check" : "copy", size: 11.5)
            }.foregroundStyle(didCopy ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)
        }
        .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
        .help(didCopy ? "已复制" : "复制 \(format)").accessibilityLabel("复制 \(format)").accessibilityValue(value)
    }

    private func title(for kind: ClipContentKind) -> String {
        if snippet { return item.name.isEmpty ? "片段内容" : item.name }
        if case .color = kind { return item.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        return "剪贴记录"
    }

    private func tone(for kind: ClipContentKind) -> HandworkTone {
        switch kind {
        case .link: .info
        case .image: .neutral
        case .text, .snippet, .color: .accent
        }
    }
}

struct WorkspaceOrganizer: View {
    @ObservedObject var model: OrganizerController

    var body: some View {
        HandworkCard(padding: 0) {
            DeskView(model: model).clipShape(HandworkStyle.shape(HandworkStyle.Radius.card))
        }.onAppear { model.openStore() }
    }
}
