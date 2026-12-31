import AppKit
import SwiftUI
import UniformTypeIdentifiers

// ── 清理模块通用布局与微交互基础件 ──

/// 原生高性能多行自适应流式布局，用于紧凑排列缓存子目录芯片与标签。
struct CleanerFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            usedWidth = max(usedWidth, currentX + size.width)
            rowHeight = max(rowHeight, size.height)
            currentX += size.width + horizontalSpacing
        }

        let totalHeight = subviews.isEmpty ? 0 : (currentY + rowHeight)
        return CGSize(width: proposal.width ?? usedWidth, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            rowHeight = max(rowHeight, size.height)
            currentX += size.width + horizontalSpacing
        }
    }
}

/// 统一手作三态复选框组件，兼顾视网膜微描边与柔和悬停反馈。
struct CleanerCheckbox: View {
    let state: CleanerCheckboxState
    let accessibilityTitle: String
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let active = (state != .unchecked)
        let shape = HandworkStyle.shape(5)
        Button(action: action) {
            ZStack {
                shape
                    .fill(active ? HandworkStyle.accent : (hovered ? HandworkStyle.softAccent : HandworkStyle.surface))
                shape
                    .strokeBorder(
                        active ? HandworkStyle.accentHover : (hovered ? HandworkStyle.accent : HandworkStyle.strokeStrong),
                        lineWidth: active ? HandworkStyle.hairline(scale) : max(1, HandworkStyle.hairline(scale) * 1.4)
                    )
                if state == .checked {
                    HandworkIcon("check", size: 9.5, weight: .bold)
                        .foregroundStyle(HandworkStyle.onAccent)
                } else if state == .partial {
                    Capsule()
                        .fill(HandworkStyle.onAccent)
                        .frame(width: 7.5, height: 2)
                }
            }
            .frame(width: 16, height: 16)
            .contentShape(Rectangle().inset(by: -4))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: state)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(state == .checked ? "已勾选" : (state == .partial ? "部分勾选" : "未勾选"))
    }
}

/// 极简迷你相对占比条，直观呈现单项在同类列表中的空间权重。
struct CleanerProportionalBar: View {
    let ratio: Double
    let tint: Color
    var width: CGFloat = 54
    var height: CGFloat = 3.5

    var body: some View {
        let clamped = min(1, max(0, ratio))
        ZStack(alignment: .leading) {
            Capsule()
                .fill(HandworkStyle.stroke.opacity(0.7))
            if clamped > 0 {
                Capsule()
                    .fill(tint)
                    .frame(width: max(height, width * clamped))
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}

// ── 顶部精炼空间概览仪表盘 ──

/// 顶部空间态势卡片：以克制高密度的排版呈现可释放体积、磁盘余量变化、双态分布条与一键策略。
@MainActor
struct CleanerHeroDashboard: View {
    @ObservedObject var model: CleanerController
    let wideLayout: Bool

    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HandworkCard(padding: 16, elevated: false) {
            VStack(alignment: .leading, spacing: 12) {
                if wideLayout {
                    HStack(alignment: .top, spacing: 16) {
                        readoutBlock
                        Spacer(minLength: 8)
                        rightContextAndTools
                    }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        readoutBlock
                        rightContextAndTools
                    }
                }

                dualLayerDistributionBar

                legendAndPresetRow(wideLayout: wideLayout)
            }
        }
    }

    private var readoutBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(model.hasCompletedScan ? "已选可释放空间" : "正在分析本机缓存占用")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(HandworkStyle.textSecondary)

                if let scanDate = model.lastScanDate, !model.isScanning {
                    Text(verbatim: "· 更新于 " + scanDate.formatted(.dateTime.hour().minute()))
                        .font(HandworkStyle.micro)
                        .foregroundStyle(HandworkStyle.textTertiary)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: CleanerFormatting.formatBytes(model.totalSelectedBytes))
                    .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(model.totalSelectedBytes > 0 ? HandworkStyle.textPrimary : HandworkStyle.textSecondary)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.totalSelectedBytes)

                if model.hasCompletedScan {
                    Text(verbatim: "/ 共发现 \(CleanerFormatting.formatBytes(model.totalDiscoveredBytes))")
                        .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(HandworkStyle.textSecondary)
                }
            }
        }
    }

    private var rightContextAndTools: some View {
        VStack(alignment: wideLayout ? .trailing : .leading, spacing: 8) {
            if let snapshot = model.diskSnapshot {
                diskVolumePill(snapshot)
            }

            HStack(spacing: 7) {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                        model.showingScanRootsPanel.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        HandworkIcon("folder-cog", size: 12)
                        Text("扫描目录")
                        Text(verbatim: "\(model.scanRoots.count)")
                            .font(HandworkStyle.micro)
                            .foregroundStyle(model.showingScanRootsPanel ? HandworkStyle.onAccent : HandworkStyle.inkAccent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 0.5)
                            .background(
                                model.showingScanRootsPanel ? HandworkStyle.accent : HandworkStyle.softAccent,
                                in: Capsule()
                            )
                    }
                }
                .buttonStyle(HandworkSecondaryButtonStyle())
                .controlSize(.small)
                .help("管理参与项目缓存扫描的代码工作区目录")

                if model.isScanning {
                    Button {
                        model.cancelScan()
                    } label: {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("取消扫描")
                        }
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.small)
                } else {
                    Button {
                        model.startScan()
                    } label: {
                        HandworkLabel("重新扫描", icon: "refresh-cw", size: 12)
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.small)
                    .disabled(model.isCleaning)
                    .help("重新统计系统缓存与项目构建产物占用")
                }
            }
        }
    }

    private func diskVolumePill(_ snapshot: DiskVolumeSnapshot) -> some View {
        let projectedAvailable = snapshot.availableBytes + model.totalSelectedBytes
        let shape = Capsule(style: .circular)

        return HStack(spacing: 6) {
            HandworkIcon("hard-drive", size: 11, weight: .semibold)
                .foregroundStyle(HandworkStyle.textSecondary)

            Text(verbatim: "磁盘可用 \(CleanerFormatting.formatBytes(snapshot.availableBytes))")
                .font(HandworkStyle.micro)
                .foregroundStyle(HandworkStyle.textSecondary)

            if model.hasCompletedScan && model.totalSelectedBytes > 0 {
                HandworkIcon("arrow-right", size: 9, weight: .bold)
                    .foregroundStyle(HandworkStyle.textTertiary)
                Text(verbatim: CleanerFormatting.formatBytes(projectedAvailable))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(HandworkStyle.inkAccent)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(HandworkStyle.canvas, in: shape)
        .overlay {
            shape.strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(scale))
        }
        .help("\(snapshot.volumeName) 总容量 \(CleanerFormatting.formatBytes(snapshot.totalBytes))，当前可用 \(CleanerFormatting.formatBytes(snapshot.availableBytes))")
    }

    /// 双层空间分布条：底层展示已发现总量构成，前景高亮展示当前已勾选占比。
    private var dualLayerDistributionBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let denominator = max(Int64(1), max(model.totalDiscoveredBytes, model.totalSelectedBytes))

                let discoveredProjectRatio = model.hasCompletedScan ? CGFloat(model.totalDiscoveredProjectBytes) / CGFloat(denominator) : 0
                let discoveredSystemRatio = model.hasCompletedScan ? CGFloat(model.totalDiscoveredSystemBytes) / CGFloat(denominator) : 0

                let selectedProjectRatio = model.hasCompletedScan ? CGFloat(model.selectedProjectBytes) / CGFloat(denominator) : 0
                let selectedSystemRatio = model.hasCompletedScan ? CGFloat(model.selectedSystemBytes) / CGFloat(denominator) : 0

                let projBgWidth = min(width, max(0, width * discoveredProjectRatio))
                let sysBgWidth = min(max(0, width - projBgWidth), max(0, width * discoveredSystemRatio))

                let projSelWidth = min(width, max(0, width * selectedProjectRatio))
                let sysSelWidth = min(max(0, width - projSelWidth), max(0, width * selectedSystemRatio))

                ZStack(alignment: .leading) {
                    Capsule(style: .circular)
                        .fill(HandworkStyle.canvas)
                        .overlay {
                            Capsule(style: .circular).strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(scale))
                        }

                    // 底层已发现分布（柔和低透明，帮助用户一眼判断勾选覆盖率）
                    if model.hasCompletedScan && (projBgWidth > 0 || sysBgWidth > 0) {
                        HStack(spacing: projBgWidth > 0 && sysBgWidth > 0 ? 1.5 : 0) {
                            if projBgWidth > 0 {
                                Rectangle()
                                    .fill(HandworkStyle.accent.opacity(0.20))
                                    .frame(width: max(3, projBgWidth))
                            }
                            if sysBgWidth > 0 {
                                Rectangle()
                                    .fill(HandworkStyle.warning.opacity(0.22))
                                    .frame(width: max(3, sysBgWidth))
                            }
                        }
                        .clipShape(Capsule(style: .circular))
                    }

                    // 前景已勾选分布
                    if model.hasCompletedScan && (projSelWidth > 0 || sysSelWidth > 0) {
                        HStack(spacing: projSelWidth > 0 && sysSelWidth > 0 ? 2 : 0) {
                            if projSelWidth > 0 {
                                Rectangle()
                                    .fill(HandworkStyle.accent)
                                    .frame(width: max(4, projSelWidth))
                            }
                            if sysSelWidth > 0 {
                                Rectangle()
                                    .fill(HandworkStyle.warning)
                                    .frame(width: max(4, sysSelWidth))
                            }
                        }
                        .clipShape(Capsule(style: .circular))
                        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.86), value: model.selectedProjectBytes)
                        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.86), value: model.selectedSystemBytes)
                    }
                }
            }
            .frame(height: 7)

            if model.isScanning && !model.scanProgressText.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(verbatim: model.scanProgressText)
                        .font(HandworkStyle.caption.monospacedDigit())
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }

    private func legendAndPresetRow(wideLayout: Bool) -> some View {
        let layout = wideLayout
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 10))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))

        return layout {
            HStack(spacing: 14) {
                legendInteractiveButton(
                    color: HandworkStyle.accent,
                    label: "项目构建缓存",
                    selectedBytes: model.selectedProjectBytes,
                    totalBytes: model.totalDiscoveredProjectBytes,
                    targetTab: .projectCaches
                )

                legendInteractiveButton(
                    color: HandworkStyle.warning,
                    label: "系统与工具",
                    selectedBytes: model.selectedSystemBytes,
                    totalBytes: model.totalDiscoveredSystemBytes,
                    targetTab: .systemJunk
                )
            }

            if wideLayout {
                Spacer(minLength: 6)
            }

            if model.hasCompletedScan {
                HStack(spacing: 6) {
                    CleanerPresetChip(
                        title: "推荐安全",
                        symbol: "checkmark.shield",
                        active: model.activeSelectionPreset == .recommended,
                        disabled: model.isScanning
                    ) {
                        model.applyRecommendedSafeSelection()
                    }
                    .help("勾选安全的系统缓存与编译产物，自动排除废纸篓、历史归档与近期活跃工程的依赖目录")

                    CleanerPresetChip(
                        title: "7天前闲置",
                        symbol: "clock",
                        active: model.activeSelectionPreset == .inactiveProjects7Days,
                        disabled: model.isScanning || model.projectEntries.isEmpty
                    ) {
                        model.selectInactiveProjectsOnly(olderThanDays: 7)
                    }
                    .help("仅勾选超过 7 天未活跃的开发者工程缓存")

                    if model.hasAnyVisibleDependencyDirectory {
                        CleanerPresetChip(
                            title: "含依赖",
                            symbol: model.areVisibleDependencyDirectoriesAllSelected ? "checkmark.circle.fill" : "shippingbox",
                            active: model.areVisibleDependencyDirectoriesAllSelected,
                            tone: .info,
                            disabled: model.isScanning
                        ) {
                            model.toggleAllDependencyDirectories()
                        }
                        .help("切换是否一并勾选 node_modules / Pods 等第三方依赖安装目录")
                    }
                }
            }
        }
    }

    private func legendInteractiveButton(
        color: Color,
        label: String,
        selectedBytes: Int64,
        totalBytes: Int64,
        targetTab: CleanerViewTab
    ) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                model.activeTab = (model.activeTab == targetTab) ? .overview : targetTab
            }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(verbatim: label)
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
                if model.hasCompletedScan {
                    Text(verbatim: CleanerFormatting.formatBytes(selectedBytes))
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(HandworkStyle.textPrimary)
                    if totalBytes > selectedBytes {
                        Text(verbatim: "/ \(CleanerFormatting.formatBytes(totalBytes))")
                            .font(HandworkStyle.micro)
                            .foregroundStyle(HandworkStyle.textTertiary)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("点击筛选查看「\(label)」")
    }
}

/// 轻量化无重框策略切换胶囊。
private struct CleanerPresetChip: View {
    let title: String
    let symbol: String
    let active: Bool
    var tone: HandworkTone = .accent
    var disabled: Bool = false
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = Capsule(style: .circular)
        let fg: Color = active ? tone.ink : (hovered ? HandworkStyle.textPrimary : HandworkStyle.textSecondary)
        let bg: Color = active ? tone.fill : (hovered ? HandworkStyle.canvas : HandworkStyle.canvas.opacity(0.7))
        let border: Color = active ? tone.ink.opacity(0.32) : (hovered ? HandworkStyle.strokeStrong : .clear)

        Button(action: action) {
            HStack(spacing: 4) {
                HandworkIcon(symbol, size: 10.5, weight: .semibold)
                Text(verbatim: title)
                    .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(fg)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(bg, in: shape)
            .overlay {
                shape.strokeBorder(border, lineWidth: HandworkStyle.hairline(scale))
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .onHover { hovered = $0 }
    }
}

// ── 单行分段导航、搜索与排序控制栏 ──

/// 紧凑单行控制条：合并视图分段器、关键词搜索与项目排序菜单。
@MainActor
struct CleanerControlStrip: View {
    @ObservedObject var model: CleanerController
    let wideLayout: Bool

    @State private var sortHovered = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        let pickerOptions: [HandworkSegmentedPicker<CleanerViewTab>.Option] = [
            .init(
                value: .overview,
                title: CleanerViewTab.overview.title,
                icon: CleanerViewTab.overview.icon,
                count: model.systemJunkItems.count + model.projectEntries.count
            ),
            .init(
                value: .projectCaches,
                title: CleanerViewTab.projectCaches.title,
                icon: CleanerViewTab.projectCaches.icon,
                count: model.projectEntries.count
            ),
            .init(
                value: .systemJunk,
                title: CleanerViewTab.systemJunk.title,
                icon: CleanerViewTab.systemJunk.icon,
                count: model.systemJunkItems.count
            )
        ]

        Group {
            if wideLayout {
                HStack(spacing: 8) {
                    HandworkSegmentedPicker(options: pickerOptions, selection: $model.activeTab, title: "清理视图分类")
                        .frame(maxWidth: 400)
                    Spacer(minLength: 4)
                    WorkspaceSearch(placeholder: "搜索项目、路径或缓存目录…", query: $model.searchQuery, findShortcut: true)
                        .frame(minWidth: 180, maxWidth: 260)
                    if model.activeTab != .systemJunk && !model.projectEntries.isEmpty {
                        sortOrderMenu
                    }
                }
            } else {
                VStack(spacing: 8) {
                    HandworkSegmentedPicker(options: pickerOptions, selection: $model.activeTab, title: "清理视图分类")
                    HStack(spacing: 8) {
                        WorkspaceSearch(placeholder: "搜索项目、路径或缓存目录…", query: $model.searchQuery, findShortcut: true)
                        if model.activeTab != .systemJunk && !model.projectEntries.isEmpty {
                            sortOrderMenu
                        }
                    }
                }
            }
        }
    }

    private var sortOrderMenu: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.button)
        return HStack(spacing: 5) {
            HandworkIcon(model.projectSortOrder.symbol, size: 11.5, weight: .semibold)
                .foregroundStyle(HandworkStyle.inkAccent)
            Text(verbatim: model.projectSortOrder.shortTitle)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(HandworkStyle.textPrimary)
            HandworkIcon("chevrons-up-down", size: 9.5, weight: .semibold)
                .foregroundStyle(HandworkStyle.textTertiary)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(sortHovered ? HandworkStyle.canvas : HandworkStyle.surface, in: shape)
        .overlay {
            shape.strokeBorder(
                sortHovered ? HandworkStyle.strokeStrong : HandworkStyle.stroke,
                lineWidth: HandworkStyle.hairline(scale)
            )
        }
        .accessibilityHidden(true)
        .overlay {
            Menu {
                ForEach(CleanerProjectSortOrder.allCases) { order in
                    Button {
                        model.projectSortOrder = order
                    } label: {
                        if model.projectSortOrder == order {
                            HandworkLabel(order.title, icon: "check", size: 12)
                        } else {
                            HandworkLabel(order.title, icon: order.symbol, size: 12)
                        }
                    }
                }
            } label: {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .opacity(0.02)
            .accessibilityLabel("排序方式：\(model.projectSortOrder.title)")
        }
        .fixedSize()
        .onHover { sortHovered = $0 }
        .help("切换开发者项目缓存列表排序方式")
    }
}

// ── 开发者项目构建缓存专区 ──

/// 开发者项目构建缓存专区：精简标题、智能非空生态筛选条与统一分组列表卡片。
@MainActor
struct CleanerProjectsSection: View {
    @ObservedObject var model: CleanerController
    @Binding var expandedProjectIDs: Set<String>

    var body: some View {
        let entries = model.filteredProjectEntries
        let maxBytes = entries.map(\.totalBytes).max() ?? 1
        let sectionTotalBytes = entries.reduce(Int64(0)) { $0 + $1.totalBytes }
        let ecoSummaries = model.availableEcosystemSummaries

        VStack(alignment: .leading, spacing: 10) {
            // 精炼分区头：全区仅保留一枚安心盾牌徽章，彻底消除卡片内重复标签噪音。
            HStack(alignment: .center, spacing: 8) {
                Text("项目构建缓存")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .accessibilityAddTraits(.isHeader)

                HandworkBadge(text: "\(entries.count)")

                HandworkBadge(
                    text: "源码安全 · 重编可恢复",
                    icon: "checkmark.shield",
                    tone: .accent
                )
                .help("基于工程清单锚点与目录编译指纹双重核验，清理后源代码与提交记录毫发无损，下次编译自动恢复")

                Spacer(minLength: 6)

                if !entries.isEmpty {
                    Text(verbatim: "共 \(CleanerFormatting.formatBytes(sectionTotalBytes))")
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(HandworkStyle.textSecondary)

                    Button(model.areAllFilteredProjectsSelected ? "取消全选" : "全选本区") {
                        model.toggleAllFilteredProjects()
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.mini)
                    .disabled(model.isScanning)
                }
            }

            // 仅当扫描到至少 2 种非空生态时展示智能生态筛选条，按占用体积降序排列，绝不展示 0 项空标签。
            if ecoSummaries.count >= 2 {
                CleanerEcosystemStrip(
                    summaries: ecoSummaries,
                    totalProjectCount: model.projectEntries.count,
                    selection: $model.ecosystemFilter
                )
            }

            if entries.isEmpty {
                HandworkCard(padding: 22) {
                    HandworkEmptyState(
                        symbol: "hammer",
                        title: model.projectEntries.isEmpty ? "暂未发现工程构建缓存" : "没有匹配条件的项目",
                        detail: model.projectEntries.isEmpty
                            ? "可点击上方「扫描目录」添加存放代码的文件夹。"
                            : "尝试切换语言框架筛选条件或清空搜索关键词。"
                    )
                }
            } else {
                HandworkCard(padding: 0, elevated: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 {
                                HandworkDivider().padding(.leading, 42)
                            }
                            CleanerProjectRow(
                                entry: entry,
                                maxProjectBytes: maxBytes,
                                isExpanded: expandedProjectIDs.contains(entry.id),
                                model: model
                            ) {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    if expandedProjectIDs.contains(entry.id) {
                                        expandedProjectIDs.remove(entry.id)
                                    } else {
                                        expandedProjectIDs.insert(entry.id)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// 智能语言生态筛选条：仅展示真实存在的生态，按占用体积排序，采用轻盈色点与柔和填充。
private struct CleanerEcosystemStrip: View {
    let summaries: [CleanerEcosystemSummary]
    let totalProjectCount: Int
    @Binding var selection: ProjectEcosystem?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                CleanerEcosystemChip(
                    title: "全部",
                    count: totalProjectCount,
                    dotColor: nil,
                    selected: selection == nil,
                    customInk: HandworkStyle.inkAccent,
                    customFill: HandworkStyle.softAccent
                ) {
                    selection = nil
                }

                ForEach(summaries) { item in
                    CleanerEcosystemChip(
                        title: item.ecosystem.badgeTitle,
                        count: item.projectCount,
                        dotColor: item.ecosystem.themeInk,
                        selected: selection == item.ecosystem,
                        customInk: item.ecosystem.themeInk,
                        customFill: item.ecosystem.themeFill
                    ) {
                        selection = (selection == item.ecosystem) ? nil : item.ecosystem
                    }
                    .help("\(item.ecosystem.displayName) · \(item.projectCount) 个项目 · 共 \(CleanerFormatting.formatBytes(item.totalBytes))")
                }
            }
            .padding(.vertical, 1)
        }
    }
}

private struct CleanerEcosystemChip: View {
    let title: String
    let count: Int
    let dotColor: Color?
    let selected: Bool
    let customInk: Color
    let customFill: Color
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = Capsule(style: .circular)
        let fg: Color = selected ? customInk : (hovered ? HandworkStyle.textPrimary : HandworkStyle.textSecondary)
        let bg: Color = selected ? customFill : (hovered ? HandworkStyle.surface : HandworkStyle.surface.opacity(0.65))
        let border: Color = selected ? customInk.opacity(0.35) : (hovered ? HandworkStyle.strokeStrong : HandworkStyle.stroke)

        Button(action: action) {
            HStack(spacing: 5) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6.5, height: 6.5)
                        .accessibilityHidden(true)
                }
                Text(verbatim: title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                Text(verbatim: "\(count)")
                    .font(HandworkStyle.micro)
                    .foregroundStyle(selected ? customInk.opacity(0.85) : HandworkStyle.textTertiary)
            }
            .foregroundStyle(fg)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(bg, in: shape)
            .overlay {
                shape.strokeBorder(border, lineWidth: HandworkStyle.hairline(scale))
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

/// 单个开发项目的构建缓存列表行：紧凑精致、悬停高亮、迷你占比条与平滑展开明细。
@MainActor
private struct CleanerProjectRow: View {
    let entry: ProjectBuildCleanEntry
    let maxProjectBytes: Int64
    let isExpanded: Bool
    @ObservedObject var model: CleanerController
    let onToggleExpand: () -> Void

    @State private var hovered = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        let checkState = model.projectCheckboxState(entry)
        let selectedBytes = entry.selectedBytes(selectedArtifactIDs: model.selectedArtifactIDs)
        let totalBytes = entry.totalBytes
        let relativeRatio = maxProjectBytes > 0 ? Double(totalBytes) / Double(maxProjectBytes) : 0
        let inactiveDays = CleanerFormatting.inactiveDays(for: entry.lastActiveAt)

        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 11) {
                CleanerCheckbox(
                    state: checkState,
                    accessibilityTitle: "勾选项目 \(entry.projectName)"
                ) {
                    model.toggleProjectEntry(entry)
                }
                .padding(.top, 2)

                VStack(alignment: .leading, spacing: 5) {
                    // 第一行：项目名 + 生态柔色标 + 仅在必要时出现的状态微标
                    HStack(spacing: 6) {
                        Text(verbatim: entry.projectName)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(HandworkStyle.textPrimary)
                            .lineLimit(1)

                        HStack(spacing: 3.5) {
                            HandworkIcon(entry.ecosystem.symbol, size: 9.5, weight: .semibold)
                            Text(verbatim: entry.effectiveBadgeTitle)
                                .lineLimit(1)
                        }
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(entry.ecosystem.themeInk)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(entry.ecosystem.themeFill, in: Capsule())

                        if entry.isCurrentRunningRepo {
                            HandworkBadge(text: "当前运行", icon: "play.fill", tone: .warning)
                                .help("检测到该工程可能是当前运行中的源码仓库，推荐方案默认不自动勾选")
                        } else if let days = inactiveDays, days >= 30 {
                            HandworkBadge(text: "闲置 \(days) 天", tone: .neutral)
                                .help("该项目已超过 \(days) 天未活跃，可放心清理构建缓存")
                        }
                    }

                    // 第二行：轻量路径与活跃时间
                    HStack(spacing: 5) {
                        Text(verbatim: CleanerFormatting.abbreviatePath(entry.projectRoot, homeDirectory: model.homeDirectory))
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(HandworkStyle.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Text("·")
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textTertiary)

                        Text(verbatim: CleanerFormatting.relativeActivityText(for: entry.lastActiveAt))
                            .font(.system(size: 11.5))
                            .foregroundStyle(
                                entry.isInactive(olderThanDays: 30)
                                    ? HandworkStyle.inkAccent
                                    : HandworkStyle.textTertiary
                            )
                            .fixedSize()
                    }

                    // 第三行：轻盈可点击子目录芯片
                    CleanerFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                        ForEach(entry.artifacts) { artifact in
                            CleanerArtifactChip(
                                artifact: artifact,
                                selected: model.selectedArtifactIDs.contains(artifact.id)
                            ) {
                                model.toggleArtifact(artifact)
                            }
                        }
                    }
                    .padding(.top, 2)
                }

                Spacer(minLength: 10)

                // 右侧体积读数、迷你相对占比条与快捷操作图标
                VStack(alignment: .trailing, spacing: 5) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(verbatim: CleanerFormatting.formatBytes(selectedBytes > 0 ? selectedBytes : totalBytes))
                            .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(selectedBytes > 0 ? HandworkStyle.textPrimary : HandworkStyle.textSecondary)

                        if selectedBytes > 0 && selectedBytes < totalBytes {
                            Text(verbatim: "共 \(CleanerFormatting.formatBytes(totalBytes))")
                                .font(HandworkStyle.micro)
                                .foregroundStyle(HandworkStyle.textTertiary)
                        }
                    }

                    CleanerProportionalBar(
                        ratio: relativeRatio,
                        tint: selectedBytes > 0 ? HandworkStyle.accent : HandworkStyle.textTertiary.opacity(0.6),
                        width: 56,
                        height: 3.5
                    )

                    HStack(spacing: 2) {
                        Button(action: onToggleExpand) {
                            HandworkIcon(isExpanded ? "chevron-up" : "chevron-down", size: 11, weight: .semibold)
                        }
                        .buttonStyle(HandworkGhostIconButtonStyle())
                        .controlSize(.small)
                        .accessibilityLabel(isExpanded ? "收起项目明细" : "展开项目明细")
                        .help(isExpanded ? "收起目录明细" : "查看目录明细与恢复方式")

                        Button {
                            model.revealInFinder(entry.projectRoot)
                        } label: {
                            HandworkIcon("folder", size: 12, weight: .medium)
                        }
                        .buttonStyle(HandworkGhostIconButtonStyle())
                        .controlSize(.small)
                        .accessibilityLabel("在访达中定位项目 \(entry.projectName)")
                        .help("在访达中打开项目目录")
                    }
                    .opacity(hovered || isExpanded ? 1 : 0.65)
                }
            }

            if isExpanded {
                expandedDetailDrawer
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(hovered ? HandworkStyle.surfaceElevated : .clear)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .contextMenu {
            Button("仅勾选此项目") {
                model.selectOnlyProject(entry)
            }
            if entry.artifacts.contains(where: \.isDependencyDirectory) {
                Button("仅选此项目的编译构建缓存（不含依赖）") {
                    model.selectProjectBuildCachesOnly(entry)
                }
            }
            Button(checkState == .checked ? "取消勾选此项目" : "全选此项目所有目录") {
                model.toggleProjectEntry(entry)
            }
            Divider()
            Button(isExpanded ? "收起目录明细" : "展开目录明细", action: onToggleExpand)
            Button("在访达中打开") {
                model.revealInFinder(entry.projectRoot)
            }
            Button("复制项目路径") {
                model.copyPathToPasteboard(entry.projectRoot)
            }
        }
    }

    private var expandedDetailDrawer: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.field)
        let maxArtifactBytes = entry.artifacts.map(\.allocatedBytes).max() ?? 1

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                HandworkIcon("refresh-cw", size: 11, weight: .semibold)
                    .foregroundStyle(HandworkStyle.inkAccent)
                Text(verbatim: entry.ecosystem.recoveryHint)
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
            }

            HandworkDivider()

            VStack(spacing: 6) {
                ForEach(entry.artifacts) { artifact in
                    let isSelected = model.selectedArtifactIDs.contains(artifact.id)
                    let ratio = maxArtifactBytes > 0 ? Double(artifact.allocatedBytes) / Double(maxArtifactBytes) : 0

                    HStack(spacing: 8) {
                        CleanerCheckbox(
                            state: isSelected ? .checked : .unchecked,
                            accessibilityTitle: "勾选缓存目录 \(artifact.relativePath)"
                        ) {
                            model.toggleArtifact(artifact)
                        }

                        Text(verbatim: artifact.relativePath)
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(HandworkStyle.textPrimary)

                        Text(verbatim: artifact.kindLabel)
                            .font(HandworkStyle.caption)
                            .foregroundStyle(artifact.isDependencyDirectory ? HandworkStyle.info : HandworkStyle.textTertiary)
                            .lineLimit(1)

                        Spacer(minLength: 6)

                        CleanerProportionalBar(
                            ratio: ratio,
                            tint: isSelected ? HandworkStyle.accent : HandworkStyle.textTertiary.opacity(0.45),
                            width: 40,
                            height: 3
                        )

                        Text(verbatim: CleanerFormatting.formatBytes(artifact.allocatedBytes))
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(isSelected ? HandworkStyle.textPrimary : HandworkStyle.textSecondary)
                            .frame(minWidth: 64, alignment: .trailing)

                        Button {
                            model.revealInFinder(artifact.url)
                        } label: {
                            HandworkIcon("external-link", size: 11.5)
                        }
                        .buttonStyle(HandworkGhostIconButtonStyle())
                        .controlSize(.mini)
                        .help("在访达中查看此缓存子目录")
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(HandworkStyle.surfaceElevated, in: shape)
        .overlay {
            shape.strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(scale))
        }
        .padding(.leading, 27)
    }
}

/// 轻盈精致的缓存子目录芯片开关：摒弃粗重嵌套胶囊，以微圆角、视网膜细描边与轻量色标区分构建缓存与依赖目录。
private struct CleanerArtifactChip: View {
    let artifact: ProjectArtifactDir
    let selected: Bool
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = HandworkStyle.shape(6)
        let bg: Color = selected
            ? HandworkStyle.softAccent.opacity(hovered ? 1.0 : 0.78)
            : (hovered ? HandworkStyle.canvas : HandworkStyle.canvas.opacity(0.72))
        let border: Color = selected
            ? HandworkStyle.accent.opacity(hovered ? 0.55 : 0.34)
            : (hovered ? HandworkStyle.strokeStrong : HandworkStyle.stroke)

        Button(action: action) {
            HStack(spacing: 4.5) {
                HandworkIcon(selected ? "circle-check-big" : "circle", size: 11, weight: .semibold)
                    .foregroundStyle(selected ? HandworkStyle.accent : HandworkStyle.textTertiary)

                Text(verbatim: artifact.relativePath)
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(selected ? HandworkStyle.textPrimary : HandworkStyle.textSecondary)

                if artifact.isDependencyDirectory {
                    Text("依赖")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(HandworkStyle.info)
                }

                Text(verbatim: CleanerFormatting.formatBytes(artifact.allocatedBytes))
                    .font(HandworkStyle.micro)
                    .foregroundStyle(selected ? HandworkStyle.inkAccent : HandworkStyle.textTertiary)
            }
            .padding(.horizontal, 7.5)
            .frame(height: 24)
            .background(bg, in: shape)
            .overlay {
                shape.strokeBorder(border, lineWidth: HandworkStyle.hairline(scale))
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("\(artifact.relativePath) — \(artifact.kindLabel)")
    }
}

// ── 系统与开发工具全局缓存专区 ──

/// 系统与开发工具全局缓存专区：按总占用降序排列分类，采用清晰占比条与柔和可折叠分组。
@MainActor
struct CleanerSystemSection: View {
    @ObservedObject var model: CleanerController
    @Binding var expandedCategories: Set<SystemJunkCategory>

    var body: some View {
        let items = model.filteredSystemItems
        let totalBytes = items.reduce(Int64(0)) { $0 + $1.allocatedBytes }

        let orderedGroups: [(category: SystemJunkCategory, items: [SystemJunkItem], totalBytes: Int64)] = SystemJunkCategory.allCases
            .compactMap { category in
                let catItems = items.filter { $0.category == category }
                guard !catItems.isEmpty else { return nil }
                let sum = catItems.reduce(Int64(0)) { $0 + $1.allocatedBytes }
                return (category, catItems, sum)
            }
            .sorted { lhs, rhs in
                if lhs.totalBytes != rhs.totalBytes {
                    return lhs.totalBytes > rhs.totalBytes
                }
                return lhs.category.title < rhs.category.title
            }
        let maxGroupBytes = orderedGroups.map(\.totalBytes).max() ?? 1

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text("系统与开发工具缓存")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .accessibilityAddTraits(.isHeader)

                HandworkBadge(text: "\(items.count)")

                HandworkBadge(
                    text: "安全白名单 · 隔离个人数据",
                    icon: "lock.shield",
                    tone: .neutral
                )
                .help("已永久隔离个人文档、钥匙串、云同步与浏览器登录态，仅扫描白名单缓存路径")

                Spacer(minLength: 6)

                if !items.isEmpty {
                    Text(verbatim: "共 \(CleanerFormatting.formatBytes(totalBytes))")
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(HandworkStyle.textSecondary)

                    Button(model.areAllFilteredSafeSystemItemsSelected ? "取消全选" : "全选推荐项") {
                        model.toggleAllFilteredSafeSystemItems()
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.mini)
                    .disabled(model.isScanning)
                }
            }

            if orderedGroups.isEmpty {
                HandworkCard(padding: 20) {
                    HandworkEmptyState(
                        symbol: "internaldrive",
                        title: "没有匹配的系统或工具缓存项",
                        detail: model.searchQuery.isEmpty ? "当前系统白名单缓存目录均已十分干净。" : "尝试清空搜索框查看全部系统缓存分类。"
                    )
                }
            } else {
                HandworkCard(padding: 0, elevated: false) {
                    VStack(spacing: 0) {
                        ForEach(Array(orderedGroups.enumerated()), id: \.element.category.id) { index, group in
                            if index > 0 {
                                HandworkDivider()
                            }
                            CleanerSystemCategoryGroup(
                                category: group.category,
                                items: group.items,
                                maxGroupBytes: maxGroupBytes,
                                isExpanded: expandedCategories.contains(group.category) || !model.searchQuery.isEmpty,
                                model: model
                            ) {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    if expandedCategories.contains(group.category) {
                                        expandedCategories.remove(group.category)
                                    } else {
                                        expandedCategories.insert(group.category)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@MainActor
private struct CleanerSystemCategoryGroup: View {
    let category: SystemJunkCategory
    let items: [SystemJunkItem]
    let maxGroupBytes: Int64
    let isExpanded: Bool
    @ObservedObject var model: CleanerController
    let onToggleExpand: () -> Void

    @State private var headerHovered = false

    var body: some View {
        let checkState = model.categoryCheckboxState(category, in: items)
        let catTotalBytes = items.reduce(Int64(0)) { $0 + $1.allocatedBytes }
        let selectedCount = items.filter { model.selectedSystemItemIDs.contains($0.id) }.count
        let catSelectedBytes = items.reduce(Int64(0)) {
            $0 + (model.selectedSystemItemIDs.contains($1.id) ? $1.allocatedBytes : 0)
        }
        let ratio = maxGroupBytes > 0 ? Double(catTotalBytes) / Double(maxGroupBytes) : 0

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                CleanerCheckbox(
                    state: checkState,
                    accessibilityTitle: "勾选分类 \(category.title)"
                ) {
                    model.toggleSystemCategory(category, in: items)
                }

                HandworkIcon(category.symbol, size: 13.5, weight: .semibold)
                    .foregroundStyle(category.tone.ink)
                    .frame(width: 28, height: 28)
                    .background(category.tone.fill, in: HandworkStyle.shape(HandworkStyle.Radius.button))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(verbatim: category.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(HandworkStyle.textPrimary)

                        Text(verbatim: selectedCount > 0 ? "已选 \(selectedCount)/\(items.count) 项" : "\(items.count) 项")
                            .font(HandworkStyle.micro)
                            .foregroundStyle(selectedCount > 0 ? HandworkStyle.inkAccent : HandworkStyle.textTertiary)
                    }

                    Text(verbatim: category.subtitle)
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 10)

                VStack(alignment: .trailing, spacing: 4) {
                    Text(verbatim: CleanerFormatting.formatBytes(catSelectedBytes > 0 ? catSelectedBytes : catTotalBytes))
                        .font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(catSelectedBytes > 0 ? HandworkStyle.textPrimary : HandworkStyle.textSecondary)

                    CleanerProportionalBar(
                        ratio: ratio,
                        tint: catSelectedBytes > 0 ? HandworkStyle.warning : HandworkStyle.textTertiary.opacity(0.55),
                        width: 52,
                        height: 3.5
                    )
                }

                Button(action: onToggleExpand) {
                    HandworkIcon(isExpanded ? "chevron-up" : "chevron-down", size: 11, weight: .semibold)
                }
                .buttonStyle(HandworkGhostIconButtonStyle())
                .controlSize(.small)
                .accessibilityLabel(isExpanded ? "收起 \(category.title)" : "展开 \(category.title)")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(headerHovered ? HandworkStyle.surfaceElevated : .clear)
            .contentShape(Rectangle())
            .onHover { headerHovered = $0 }
            .onTapGesture(perform: onToggleExpand)

            if isExpanded {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        HandworkDivider().padding(.leading, 42)
                        CleanerSystemJunkRow(item: item, model: model)
                    }
                }
                .background(HandworkStyle.surfaceElevated.opacity(0.5))
            }
        }
    }
}

@MainActor
private struct CleanerSystemJunkRow: View {
    let item: SystemJunkItem
    @ObservedObject var model: CleanerController

    @State private var hovered = false

    var body: some View {
        let selected = model.selectedSystemItemIDs.contains(item.id)
        return HStack(spacing: 10) {
            CleanerCheckbox(
                state: selected ? .checked : .unchecked,
                accessibilityTitle: "勾选 \(item.title)"
            ) {
                model.toggleSystemItem(item)
            }

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text(verbatim: item.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)

                    if let caution = item.cautionNote {
                        HandworkBadge(
                            text: caution,
                            icon: "exclamationmark.triangle.fill",
                            tone: item.category == .trash ? .danger : .warning
                        )
                    }
                }

                HStack(spacing: 5) {
                    Text(verbatim: item.subtitle)
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let modified = item.lastModified {
                        Text("·")
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textTertiary)
                        Text(verbatim: CleanerFormatting.relativeActivityText(for: modified))
                            .font(.system(size: 11.5))
                            .foregroundStyle(HandworkStyle.textTertiary)
                            .fixedSize()
                    }
                }
            }

            Spacer(minLength: 8)

            Text(verbatim: CleanerFormatting.formatBytes(item.allocatedBytes))
                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(selected ? HandworkStyle.textPrimary : HandworkStyle.textSecondary)

            Button {
                model.revealInFinder(item.url)
            } label: {
                HandworkIcon("folder", size: 12)
            }
            .buttonStyle(HandworkGhostIconButtonStyle())
            .controlSize(.small)
            .opacity(hovered ? 1 : 0.6)
            .help("在访达中查看此目录")
        }
        .padding(.leading, 26)
        .padding(.trailing, 14)
        .padding(.vertical, 8)
        .background(hovered ? HandworkStyle.surface : .clear)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .contextMenu {
            Button(selected ? "取消勾选此项" : "勾选此项") {
                model.toggleSystemItem(item)
            }
            Button("仅勾选此项") {
                model.selectOnlySystemItem(item)
            }
            Divider()
            Button("在访达中显示") {
                model.revealInFinder(item.url)
            }
            Button("复制路径") {
                model.copyPathToPasteboard(item.url)
            }
        }
    }
}

// ── 底部常驻悬浮清理操作栏 ──

/// 底部固定清理操作栏：无论列表滚动多长，始终直观呈现已选汇总、执行方式直切与主清理按钮。
@MainActor
struct CleanerStickyActionBar: View {
    @ObservedObject var model: CleanerController
    let wideLayout: Bool

    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.card)
        let hasSelection = model.totalSelectedBytes > 0

        Group {
            if wideLayout {
                HStack(spacing: 12) {
                    selectionSummary(hasSelection: hasSelection)
                    Spacer(minLength: 8)
                    CleanerModeSegmentedControl(mode: $model.executionMode)
                    primaryCleanButton(hasSelection: hasSelection)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    selectionSummary(hasSelection: hasSelection)
                    HStack(spacing: 8) {
                        CleanerModeSegmentedControl(mode: $model.executionMode)
                        Spacer(minLength: 4)
                        primaryCleanButton(hasSelection: hasSelection)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
            shape.fill(HandworkStyle.surface)
                .shadow(color: scheme == .dark ? .black.opacity(0.35) : .black.opacity(0.06), radius: 10, y: -2)
        }
        .overlay {
            shape.strokeBorder(HandworkStyle.strokeStrong, lineWidth: HandworkStyle.hairline(scale))
        }
    }

    private func selectionSummary(hasSelection: Bool) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(hasSelection ? HandworkStyle.accent : HandworkStyle.textTertiary.opacity(0.5))
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)

            if hasSelection {
                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 5) {
                        Text(verbatim: "已选 \(model.selectedTotalCount) 项")
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(HandworkStyle.textPrimary)

                        Text("·")
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textTertiary)

                        Button("清空勾选") {
                            model.clearAllSelections()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(HandworkStyle.inkAccent)
                        .disabled(model.isScanning || model.isCleaning)
                    }

                    Text(verbatim: summaryBreakdownText)
                        .font(HandworkStyle.micro)
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                }
            } else {
                HStack(spacing: 8) {
                    Text("尚未勾选任何条目")
                        .font(HandworkStyle.bodyFont)
                        .foregroundStyle(HandworkStyle.textSecondary)

                    Button("套用推荐项") {
                        model.applyRecommendedSafeSelection()
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.mini)
                    .disabled(model.isScanning || model.isCleaning)
                }
            }
        }
    }

    private var summaryBreakdownText: String {
        var parts: [String] = []
        if model.selectedProjectBytes > 0 {
            parts.append("项目 \(CleanerFormatting.formatBytes(model.selectedProjectBytes))")
        }
        if model.selectedSystemBytes > 0 {
            parts.append("系统 \(CleanerFormatting.formatBytes(model.selectedSystemBytes))")
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func primaryCleanButton(hasSelection: Bool) -> some View {
        let sizeText = CleanerFormatting.formatBytes(model.totalSelectedBytes)
        let disabled = model.isScanning || model.isCleaning || !hasSelection
        let actionPrefix = (model.executionMode == .permanentDelete) ? "永久删除" : "移至废纸篓"
        let title = model.isCleaning ? "正在清理…" : (hasSelection ? "\(actionPrefix) · \(sizeText)" : "请选择条目")

        if model.executionMode == .permanentDelete && !disabled {
            Button {
                model.prepareCleanConfirmation()
            } label: {
                HStack(spacing: 6) {
                    if model.isCleaning {
                        ProgressView().controlSize(.mini)
                    } else {
                        HandworkIcon("trash", size: 12.5, weight: .semibold)
                    }
                    Text(verbatim: title)
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(HandworkStyle.danger, in: HandworkStyle.shape(HandworkStyle.Radius.button))
            }
            .buttonStyle(.plain)
            .help("跳过废纸篓直接从磁盘永久移除所选缓存目录")
        } else {
            Button {
                model.prepareCleanConfirmation()
            } label: {
                HStack(spacing: 6) {
                    if model.isCleaning {
                        ProgressView().controlSize(.mini)
                    } else {
                        HandworkIcon("sparkles", size: 12.5, weight: .semibold)
                    }
                    Text(verbatim: title)
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                }
                .padding(.horizontal, 3)
            }
            .buttonStyle(HandworkPrimaryButtonStyle())
            .disabled(disabled)
            .help(model.executionMode.detail)
        }
    }
}

/// 精致双态清理方式直切胶囊，彻底替代系统原生塌陷下拉菜单。
private struct CleanerModeSegmentedControl: View {
    @Binding var mode: CleanExecutionMode
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let trackShape = HandworkStyle.shape(HandworkStyle.Radius.button)
        HStack(spacing: 2) {
            modeOption(.moveToTrash, title: "废纸篓", symbol: "trash")
            modeOption(.permanentDelete, title: "永久删除", symbol: "xmark.bin")
        }
        .padding(2)
        .background(HandworkStyle.canvas, in: trackShape)
        .overlay {
            trackShape.strokeBorder(HandworkStyle.stroke, lineWidth: HandworkStyle.hairline(scale))
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: mode)
    }

    private func modeOption(_ target: CleanExecutionMode, title: String, symbol: String) -> some View {
        let selected = (mode == target)
        let isDanger = (target == .permanentDelete)
        let shape = HandworkStyle.shape(6)

        return Button {
            mode = target
        } label: {
            HStack(spacing: 4) {
                HandworkIcon(symbol, size: 11, weight: .semibold)
                Text(verbatim: title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(
                selected
                    ? (isDanger ? HandworkStyle.dangerInk : HandworkStyle.inkAccent)
                    : HandworkStyle.textSecondary
            )
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background {
                if selected {
                    shape.fill(isDanger ? HandworkStyle.dangerSoft : HandworkStyle.surface)
                        .overlay {
                            shape.strokeBorder(
                                isDanger ? HandworkStyle.danger.opacity(0.32) : HandworkStyle.stroke,
                                lineWidth: HandworkStyle.hairline(scale)
                            )
                        }
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(target.detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// ── 代码工作区扫描目录管理面板（支持拖放添加） ──

/// 代码工作区扫描目录管理卡片，支持通过系统选择器或直接拖放文件夹添加工作区。
@MainActor
struct CleanerScanRootsCard: View {
    @ObservedObject var model: CleanerController

    @State private var dropTargeted = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        HandworkCard(padding: 14, elevated: false) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 6) {
                            Text("代码工作区扫描目录")
                                .font(HandworkStyle.cardTitle)
                                .foregroundStyle(HandworkStyle.textPrimary)
                            HandworkBadge(text: "\(model.scanRoots.count) 个目录", tone: .neutral)
                        }
                        Text("仅在以下目录内基于工程锚点与编译指纹识别构建缓存，支持直接将文件夹拖入此处添加。")
                            .font(HandworkStyle.caption)
                            .foregroundStyle(HandworkStyle.textSecondary)
                    }

                    Spacer(minLength: 8)

                    Button("恢复默认") {
                        model.restoreDefaultScanRoots()
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.small)

                    Button {
                        model.chooseAndAddScanRoots()
                    } label: {
                        HandworkLabel("添加目录…", icon: "plus", size: 12)
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle())
                    .controlSize(.small)

                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            model.showingScanRootsPanel = false
                        }
                    } label: {
                        HandworkIcon("x", size: 11, weight: .semibold)
                    }
                    .buttonStyle(HandworkGhostIconButtonStyle())
                    .controlSize(.small)
                    .accessibilityLabel("关闭扫描目录面板")
                }

                HandworkDivider()

                if model.scanRoots.isEmpty {
                    HStack(spacing: 8) {
                        HandworkIcon("folder-plus", size: 14)
                            .foregroundStyle(HandworkStyle.inkAccent)
                        Text("当前未配置代码扫描目录，可点击「添加目录…」或直接将代码文件夹拖入此处。")
                            .font(HandworkStyle.bodyFont)
                            .foregroundStyle(HandworkStyle.textSecondary)
                    }
                    .padding(.vertical, 6)
                } else {
                    VStack(spacing: 6) {
                        ForEach(model.scanRoots, id: \.path) { root in
                            let stats = model.statsForScanRoot(root)
                            HStack(spacing: 10) {
                                HandworkIcon("folder", size: 13.5)
                                    .foregroundStyle(HandworkStyle.inkAccent)
                                    .frame(width: 24, height: 24)
                                    .background(HandworkStyle.softAccent, in: HandworkStyle.shape(HandworkStyle.Radius.small))

                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text(verbatim: root.lastPathComponent)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(HandworkStyle.textPrimary)
                                    Text(verbatim: CleanerFormatting.abbreviatePath(root, homeDirectory: model.homeDirectory))
                                        .font(.system(size: 11.5).monospacedDigit())
                                        .foregroundStyle(HandworkStyle.textSecondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }

                                Spacer(minLength: 8)

                                if model.hasCompletedScan {
                                    HandworkBadge(
                                        text: stats.projectCount > 0
                                            ? "\(stats.projectCount) 个项目 · \(CleanerFormatting.formatBytes(stats.totalBytes))"
                                            : "暂无缓存",
                                        tone: stats.projectCount > 0 ? .accent : .neutral
                                    )
                                }

                                Button {
                                    model.revealInFinder(root)
                                } label: {
                                    HandworkIcon("external-link", size: 12.5)
                                }
                                .buttonStyle(HandworkGhostIconButtonStyle())
                                .controlSize(.small)
                                .help("在访达中打开该工作区目录")

                                Button {
                                    model.removeScanRoot(root)
                                } label: {
                                    HandworkIcon("trash-2", size: 12.5)
                                }
                                .buttonStyle(HandworkGhostIconButtonStyle())
                                .controlSize(.small)
                                .help("从扫描列表中移除此目录（不会删除磁盘上的任何文件）")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(HandworkStyle.canvas, in: HandworkStyle.shape(HandworkStyle.Radius.button))
                        }
                    }
                }
            }
        }
        .overlay {
            if dropTargeted {
                HandworkStyle.shape(HandworkStyle.Radius.card)
                    .strokeBorder(HandworkStyle.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .background(HandworkStyle.softAccent.opacity(0.28), in: HandworkStyle.shape(HandworkStyle.Radius.card))
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.addDroppedScanRoots(urls) > 0
        } isTargeted: { targeted in
            dropTargeted = targeted
        }
    }
}

// ── 未扫描精致欢迎态与扫描中动效态 ──

/// 未扫描欢迎首屏：展示本机磁盘概况、核心安全承诺与一键深度扫描入口。
@MainActor
struct CleanerWelcomeCard: View {
    @ObservedObject var model: CleanerController
    @Environment(\.displayScale) private var scale

    var body: some View {
        VStack(spacing: 12) {
            HandworkCard(padding: 26, elevated: false) {
                VStack(spacing: 16) {
                    ZStack {
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [HandworkStyle.softAccent, HandworkStyle.softAccent.opacity(0)],
                                    center: .center,
                                    startRadius: 14,
                                    endRadius: 40
                                )
                            )
                        Circle()
                            .strokeBorder(HandworkStyle.accent.opacity(0.25), lineWidth: HandworkStyle.hairline(scale))
                            .padding(8)
                        HandworkIcon("wand-sparkles", size: 24, weight: .medium)
                            .foregroundStyle(HandworkStyle.inkAccent)
                    }
                    .frame(width: 74, height: 74)
                    .accessibilityHidden(true)

                    VStack(spacing: 6) {
                        Text("精准释放系统缓存与多语言工程构建垃圾")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(HandworkStyle.textPrimary)
                            .multilineTextAlignment(.center)

                        Text("覆盖 Flutter、Xcode、Android、Node.js、Rust、CMake、Python、Maven 与 Unity 构建缓存，严格保护个人文档、云同步与项目源代码。")
                            .font(HandworkStyle.bodyFont)
                            .foregroundStyle(HandworkStyle.textSecondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 480)
                    }

                    if let snapshot = model.diskSnapshot {
                        HStack(spacing: 6) {
                            HandworkIcon("hard-drive", size: 11.5, weight: .semibold)
                                .foregroundStyle(HandworkStyle.inkAccent)
                            Text(verbatim: "\(snapshot.volumeName) 当前可用 \(CleanerFormatting.formatBytes(snapshot.availableBytes)) / 总计 \(CleanerFormatting.formatBytes(snapshot.totalBytes))")
                                .font(HandworkStyle.caption.monospacedDigit())
                                .foregroundStyle(HandworkStyle.textSecondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(HandworkStyle.canvas, in: Capsule())
                    }

                    HStack(spacing: 10) {
                        Button {
                            model.startScan()
                        } label: {
                            HandworkLabel("开始深度扫描", icon: "search")
                                .padding(.horizontal, 8)
                        }
                        .buttonStyle(HandworkPrimaryButtonStyle())

                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                model.showingScanRootsPanel.toggle()
                            }
                        } label: {
                            HandworkLabel("扫描目录（\(model.scanRoots.count)）", icon: "folder-cog")
                        }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                    }
                    .padding(.top, 2)

                    HandworkDivider()
                        .padding(.top, 4)

                    HStack(spacing: 14) {
                        safetyPillar(
                            icon: "checkmark.shield",
                            title: "源码零触碰",
                            detail: "工程锚点与编译指纹双重核验"
                        )
                        HandworkDivider(vertical: true).frame(height: 30)
                        safetyPillar(
                            icon: "link.badge.plus",
                            title: "软链不穿透",
                            detail: "物理级隔离符号链接与系统核心目录"
                        )
                        HandworkDivider(vertical: true).frame(height: 30)
                        safetyPillar(
                            icon: "trash",
                            title: "默认可找回",
                            detail: "默认移至系统废纸篓，确认无误再清空"
                        )
                    }

                    if !model.scanRoots.isEmpty {
                        HStack(spacing: 6) {
                            Text("已配置工作区")
                                .font(HandworkStyle.caption)
                                .foregroundStyle(HandworkStyle.textTertiary)
                            CleanerFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                                ForEach(model.scanRoots, id: \.path) { root in
                                    HandworkBadge(
                                        text: CleanerFormatting.abbreviatePath(root, homeDirectory: model.homeDirectory),
                                        icon: "folder",
                                        tone: .neutral
                                    )
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func safetyPillar(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 8) {
            HandworkIcon(icon, size: 13.5, weight: .semibold)
                .foregroundStyle(HandworkStyle.inkAccent)
                .frame(width: 26, height: 26)
                .background(HandworkStyle.softAccent, in: HandworkStyle.shape(HandworkStyle.Radius.small))
            VStack(alignment: .leading, spacing: 1.5) {
                Text(verbatim: title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textPrimary)
                Text(verbatim: detail)
                    .font(.system(size: 11))
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 首次扫描中占位卡片：清晰展示实时路径与中止入口。
@MainActor
struct CleanerScanningCard: View {
    @ObservedObject var model: CleanerController

    var body: some View {
        HandworkCard(padding: 32, elevated: false) {
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.regular)
                Text("正在并发扫描系统缓存与开发者工程构建产物…")
                    .font(HandworkStyle.sectionTitle)
                    .foregroundStyle(HandworkStyle.textPrimary)
                if !model.scanProgressText.isEmpty {
                    Text(verbatim: model.scanProgressText)
                        .font(HandworkStyle.caption.monospacedDigit())
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 460)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        }
    }
}

// ── 清理执行前二次确认摘要弹窗 ──

extension CleanConfirmationSummary: Identifiable {
    var id: String {
        "\(executionMode.rawValue)-\(systemItemCount)-\(artifactDirCount)-\(totalBytes)"
    }
}

/// 清理前二次确认弹窗：清晰分项展示释放体积、执行方式与风险提示。
struct CleanerConfirmationSheet: View {
    let summary: CleanConfirmationSummary
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                HandworkIcon(summary.executionMode == .permanentDelete ? "triangle-alert" : "sparkles", size: 20, weight: .semibold)
                    .foregroundStyle(summary.executionMode == .permanentDelete ? HandworkStyle.dangerInk : HandworkStyle.inkAccent)
                    .frame(width: 42, height: 42)
                    .background(
                        summary.executionMode == .permanentDelete ? HandworkStyle.dangerSoft : HandworkStyle.softAccent,
                        in: HandworkStyle.shape(11)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(summary.executionMode == .permanentDelete ? "确认永久删除所选缓存？" : "确认将所选缓存移至废纸篓？")
                        .font(HandworkStyle.sectionTitle)
                        .foregroundStyle(HandworkStyle.textPrimary)
                    Text(verbatim: "预计释放 \(CleanerFormatting.formatBytes(summary.totalBytes)) 磁盘空间")
                        .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(summary.executionMode == .permanentDelete ? HandworkStyle.dangerInk : HandworkStyle.inkAccent)
                }
                Spacer(minLength: 0)
            }

            HandworkCard(padding: 13, elevated: true) {
                VStack(alignment: .leading, spacing: 9) {
                    summaryLine(
                        icon: "hammer.fill",
                        title: "项目构建缓存",
                        value: summary.artifactDirCount > 0
                            ? "\(summary.projectCount) 个项目（\(summary.artifactDirCount) 个目录）· \(CleanerFormatting.formatBytes(summary.projectBytes))"
                            : "未勾选"
                    )
                    HandworkDivider()
                    summaryLine(
                        icon: "internaldrive",
                        title: "系统与工具缓存",
                        value: summary.systemItemCount > 0
                            ? "\(summary.systemItemCount) 项 · \(CleanerFormatting.formatBytes(summary.systemBytes))"
                            : "未勾选"
                    )
                    HandworkDivider()
                    summaryLine(
                        icon: summary.executionMode.symbol,
                        title: "执行方式",
                        value: summary.executionMode.title,
                        highlightDanger: summary.executionMode == .permanentDelete
                    )
                }
            }

            HandworkStatusBanner(
                tone: .accent,
                icon: "checkmark.shield.fill",
                message: "构建缓存清理后不会影响源代码或版本库记录，下次编译或安装依赖时将自动重建。"
            )

            if summary.includesXcodeArchives {
                HandworkStatusBanner(
                    tone: .warning,
                    message: "您已勾选历史打包归档 (Archives)，清理后旧版线上崩溃日志可能无法在本地直接符号化。"
                )
            }

            if summary.includesTrash {
                HandworkStatusBanner(
                    tone: .danger,
                    message: "您已勾选「系统废纸篓」，废纸篓内的文件将被直接永久清空且不可还原。"
                )
            }

            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button("取消", action: onCancel)
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)

                if summary.executionMode == .permanentDelete || summary.includesTrash {
                    Button {
                        onConfirm()
                    } label: {
                        Text(summary.executionMode == .permanentDelete
                             ? "确认永久删除（\(CleanerFormatting.formatBytes(summary.totalBytes))）"
                             : "确认清理并清空废纸篓（\(CleanerFormatting.formatBytes(summary.totalBytes))）")
                    }
                    .buttonStyle(HandworkDestructiveButtonStyle())
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button {
                        onConfirm()
                    } label: {
                        Text("确认移至废纸篓（\(CleanerFormatting.formatBytes(summary.totalBytes))）")
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 496)
        .background(HandworkStyle.surface)
    }

    private func summaryLine(icon: String, title: String, value: String, highlightDanger: Bool = false) -> some View {
        HStack(spacing: 8) {
            HandworkIcon(icon, size: 12.5, weight: .semibold)
                .foregroundStyle(highlightDanger ? HandworkStyle.dangerInk : HandworkStyle.inkAccent)
                .frame(width: 18)
            Text(verbatim: title)
                .font(HandworkStyle.bodyFont)
                .foregroundStyle(HandworkStyle.textSecondary)
            Spacer(minLength: 8)
            Text(verbatim: value)
                .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                .foregroundStyle(highlightDanger ? HandworkStyle.dangerInk : HandworkStyle.textPrimary)
                .multilineTextAlignment(.trailing)
        }
    }
}
