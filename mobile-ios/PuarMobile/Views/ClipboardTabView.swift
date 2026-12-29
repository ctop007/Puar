import SwiftUI
import UIKit
import PuarShared

/// iOS 跨端剪贴板、电脑端常用片段同步与 `PuarKeyboardExtension` 自定义快捷键盘控制台页。
struct ClipboardTabView: View {
    @Bindable var viewModel: PuarMobileViewModel
    @State private var selectedSection: Int = 0 // 0:电脑剪贴板 1:手机历史 2:常用片段
    @State private var searchQuery: String = ""
    @State private var selectedGroupId: String?

    private var config: ClipboardSyncConfig {
        viewModel.clipboardSnapshot.config
    }

    private var filteredMacClips: [SyncClipEntry] {
        filterClips(viewModel.clipboardSnapshot.macItems)
    }

    private var filteredPhoneClips: [SyncClipEntry] {
        filterClips(viewModel.clipboardSnapshot.phoneItems)
    }

    private var filteredSnippets: [SyncSnippet] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return viewModel.clipboardSnapshot.snippets.filter { snip in
            let gMatch = (selectedGroupId == nil) || snip.groupId == selectedGroupId
            let qMatch = q.isEmpty ||
                snip.name.lowercased().contains(q) ||
                snip.groupName.lowercased().contains(q) ||
                snip.text.lowercased().contains(q)
            return gMatch && qMatch
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 1. 电脑主控策略状态与快捷键盘扩展启用指引
                HandworkCard {
                    Text("跨端剪贴板与快捷输入键盘")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(HandworkTheme.inkPrimary)
                    Text("内置原生 Puar 快捷键盘扩展，在任意 App 轻按地球键即可一键上屏输入电脑剪贴板与常用片段")
                        .font(.system(size: 12))
                        .foregroundStyle(HandworkTheme.inkSecondary)
                        .padding(.top, 2)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            HandworkBadge(text: "上限 \(config.normalizedMaxCount) 条")
                            HandworkBadge(text: enabledTypesSummary)
                            HandworkBadge(
                                text: config.syncSnippets ? "常用片段已同步" : "常用片段已关闭",
                                background: HandworkTheme.subtleSurface,
                                foreground: HandworkTheme.inkSecondary
                            )
                        }
                    }
                    .padding(.top, 10)

                    HStack(spacing: 10) {
                        Button {
                            viewModel.pushCurrentSystemPasteboard()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.up.doc.on.clipboard")
                                Text("发送当前剪贴板到电脑")
                                    .font(.system(size: 13.5, weight: .semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(HandworkTheme.pineAccent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .foregroundStyle(Color.white)
                        }
                        .buttonStyle(.plain)

                        Button {
                            Task { await viewModel.syncClipboardNow(silent: false) }
                        } label: {
                            if viewModel.isSyncingClipboard {
                                ProgressView()
                                    .frame(width: 42, height: 42)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .foregroundStyle(HandworkTheme.pineAccent)
                                    .frame(width: 42, height: 42)
                                    .background(HandworkTheme.pineSoft, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 12)

                    Divider().padding(.vertical, 12)

                    HStack {
                        Image(systemName: "keyboard")
                            .foregroundStyle(HandworkTheme.pineAccent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("开启 Puar 快捷输入键盘")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(HandworkTheme.inkPrimary)
                            Text("前往「系统设置 → 通用 → 键盘 → 添加新键盘 → Puar」并开启完全访问，即可在任意输入框直接上屏。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(HandworkTheme.inkSecondary)
                        }
                        Spacer()
                        Button("去设置") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .buttonStyle(.bordered)
                        .tint(HandworkTheme.pineAccent)
                        .controlSize(.small)
                    }
                }

                // 2. 搜索框与三栏切换
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(HandworkTheme.inkSecondary)
                    TextField("搜索电脑剪贴板、手机历史或常用片段…", text: $searchQuery)
                        .font(.system(size: 14))
                }
                .padding(11)
                .background(HandworkTheme.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(HandworkTheme.cardBorder, lineWidth: 1))

                Picker("分区", selection: $selectedSection) {
                    Text("电脑 (\(filteredMacClips.count))").tag(0)
                    Text("手机 (\(filteredPhoneClips.count))").tag(1)
                    Text("常用片段 (\(viewModel.clipboardSnapshot.snippets.count))").tag(2)
                }
                .pickerStyle(.segmented)

                switch selectedSection {
                case 0:
                    clipSectionList(items: filteredMacClips, emptyMessage: "暂无电脑同步的剪贴板。连接电脑后将自动拉取最新复制内容。")
                case 1:
                    clipSectionList(items: filteredPhoneClips, emptyMessage: "暂无本机剪贴板历史，点击上方「发送当前剪贴板到电脑」即可同步。")
                default:
                    snippetsSectionList
                }
            }
            .padding(16)
        }
        .background(HandworkTheme.canvasBackground)
    }

    private var enabledTypesSummary: String {
        guard config.enabled else { return "电脑已关闭同步" }
        var parts: [String] = []
        if config.syncText { parts.append("文本") }
        if config.syncImage { parts.append("图片") }
        if config.syncVideo { parts.append("视频") }
        return parts.isEmpty ? "未勾选类型" : "类型：\(parts.joined(separator: "/"))"
    }

    @ViewBuilder
    private func clipSectionList(items: [SyncClipEntry], emptyMessage: String) -> some View {
        if items.isEmpty {
            HandworkCard {
                Text(emptyMessage)
                    .font(.system(size: 13))
                    .foregroundStyle(HandworkTheme.inkSecondary)
            }
        } else {
            ForEach(items) { item in
                HandworkCard(padding: 13) {
                    HStack {
                        HandworkBadge(
                            text: item.kind == SyncClipEntry.kindImage ? "图片" : (item.kind == SyncClipEntry.kindVideo ? "视频" : "文本")
                        )
                        Text(item.deviceName)
                            .font(.system(size: 12))
                            .foregroundStyle(HandworkTheme.inkSecondary)
                        if let size = item.mediaSize, size > 0 {
                            Text("· \(PuarFormatters.formatBytes(size))")
                                .font(.system(size: 11.5))
                                .foregroundStyle(HandworkTheme.inkSecondary)
                        }
                        Spacer()
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 13.5))
                            .foregroundStyle(HandworkTheme.pineAccent)
                    }
                    .padding(.bottom, 6)

                    if let b64 = item.thumbnailBase64,
                       let data = Data(base64Encoded: b64),
                       let uiImg = UIImage(data: data) {
                        Image(uiImage: uiImg)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity)
                            .frame(height: 140)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        Text(item.text?.isEmpty == false ? item.text! : (item.mediaFileName ?? "多媒体内容"))
                            .font(.system(size: 14))
                            .foregroundStyle(HandworkTheme.inkPrimary)
                            .lineLimit(5)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    viewModel.copyClipEntryToSystemPasteboard(item)
                }
            }
        }
    }

    @ViewBuilder
    private var snippetsSectionList: some View {
        if !config.syncSnippets {
            HandworkCard {
                Text("电脑端当前未开启「同步常用片段」，可在 Mac 端 Puar「设置 → 剪贴板 → 手机剪贴板互通」中按需开启。")
                    .font(.system(size: 13))
                    .foregroundStyle(HandworkTheme.inkSecondary)
            }
        } else {
            if !viewModel.clipboardSnapshot.snippetGroups.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button("全部分组") { selectedGroupId = nil }
                            .font(.system(size: 12, weight: selectedGroupId == nil ? .bold : .medium))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(selectedGroupId == nil ? HandworkTheme.pineAccent : HandworkTheme.cardSurface, in: Capsule())
                            .foregroundStyle(selectedGroupId == nil ? Color.white : HandworkTheme.inkPrimary)

                        ForEach(viewModel.clipboardSnapshot.snippetGroups) { group in
                            let active = selectedGroupId == group.id
                            Button(group.name) {
                                selectedGroupId = active ? nil : group.id
                            }
                            .font(.system(size: 12, weight: active ? .bold : .medium))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(active ? HandworkTheme.pineAccent : HandworkTheme.cardSurface, in: Capsule())
                            .foregroundStyle(active ? Color.white : HandworkTheme.inkPrimary)
                        }
                    }
                }
            }

            if filteredSnippets.isEmpty {
                HandworkCard {
                    Text("暂无匹配的常用片段。")
                        .font(.system(size: 13))
                        .foregroundStyle(HandworkTheme.inkSecondary)
                }
            } else {
                ForEach(filteredSnippets) { snip in
                    HandworkCard(padding: 13) {
                        HStack {
                            if !snip.groupName.isEmpty {
                                HandworkBadge(text: snip.groupName)
                            }
                            Text(snip.name)
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(HandworkTheme.inkPrimary)
                            Spacer()
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 13.5))
                                .foregroundStyle(HandworkTheme.pineAccent)
                        }
                        Text(snip.text)
                            .font(.system(size: 13.5))
                            .foregroundStyle(HandworkTheme.inkPrimary)
                            .lineLimit(4)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(HandworkTheme.subtleSurface, in: RoundedRectangle(cornerRadius: 10))
                            .padding(.top, 6)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        UIPasteboard.general.string = snip.text
                        viewModel.showToast("已复制常用片段「\(snip.name)」")
                    }
                }
            }
        }
    }

    private func filterClips(_ list: [SyncClipEntry]) -> [SyncClipEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return list }
        return list.filter {
            ($0.text?.lowercased().contains(q) == true) ||
            ($0.mediaFileName?.lowercased().contains(q) == true)
        }
    }
}
