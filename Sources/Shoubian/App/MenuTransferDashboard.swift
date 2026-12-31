import AppKit
import SwiftUI

/// 状态栏第二栏「局域网快传」内嵌工作面板，无需打开主窗口即可完成启停、扫码配对、双向收发与记录管理。
struct MenuTransferDashboard: View {
    @ObservedObject var transfer: TransferController
    let chooseFiles: () -> Void
    let chooseDirectory: () -> Void
    let openWorkspace: () -> Void
    let resize: () -> Void

    @Environment(\.displayScale) private var scale
    @State private var showPairingManual: Bool?
    @State private var editingPasscode = false
    @State private var passcodeDraft = ""
    @State private var pendingConfirmation: InlineConfirmation?
    @State private var expandedRecords = false
    @State private var expandedDevices = false
    @State private var dropTargeted = false
    @State private var copiedAddress = false
    @State private var copiedPasscode = false
    @FocusState private var passcodeFocused: Bool

    private let onlineDotColor = Color(red: 0.40, green: 0.91, blue: 0.88)
    private let previewRecordLimit = 4

    private enum InlineConfirmation: Equatable {
        case stopTransferring
        case disablePasscode
        case clearRecords
        case clearDevices

        var message: String {
            switch self {
            case .stopTransferring: return "有文件正在传输，确定停止快传服务？"
            case .disablePasscode: return "允许同一局域网内的设备免密直连？"
            case .clearRecords: return "清空列表记录？（磁盘已存文件会保留）"
            case .clearDevices: return "移除所有已信任手机？（下次需重新配对）"
            }
        }

        var actionTitle: String {
            switch self {
            case .stopTransferring: return "停止"
            case .disablePasscode: return "允许免密"
            case .clearRecords: return "清空"
            case .clearDevices: return "全部移除"
            }
        }
    }

    /// 未连接在线手机且服务运行中时默认展开扫码配对卡片；已连接手机时默认折叠以突出收发操作，用户也可手动切换。
    private var isPairingExpanded: Bool {
        if let showPairingManual { return showPairingManual }
        return transfer.running && transfer.activePhones.isEmpty
    }

    private var validPasscodeDraft: Bool {
        (4...16).contains(passcodeDraft.trimmingCharacters(in: .whitespacesAndNewlines).count)
    }

    private var statusHeadline: String {
        if transfer.starting { return "正在开启快传…" }
        guard transfer.running else { return "局域网快传已关闭" }
        if !transfer.activePhones.isEmpty {
            return "已连接 " + transfer.connectedNames
        }
        return transfer.localAddresses.isEmpty ? "未检测到局域网" : "等待手机扫码或直连"
    }

    private var statusSubheadline: String {
        if transfer.starting { return "正在准备局域网端口与自动发现广播" }
        guard transfer.running else { return "开启或直接选文件，即可与同一网络手机互传" }
        if transfer.localAddresses.isEmpty { return "请连接 Wi-Fi 或有线网络后点击刷新" }
        return transfer.webAccessURL
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            heroStatusCard

            if let confirm = pendingConfirmation {
                inlineConfirmationBanner(confirm)
            }

            if !transfer.errorMessage.isEmpty {
                HandworkStatusBanner(tone: .danger, icon: "circle-alert", message: transfer.errorMessage, actionTitle: "关闭") {
                    transfer.errorMessage = ""
                }
            } else if !transfer.statusMessage.isEmpty {
                HandworkStatusBanner(tone: .accent, icon: "circle-check", message: transfer.statusMessage, actionTitle: "关闭") {
                    transfer.statusMessage = ""
                }
            }

            if transfer.running && isPairingExpanded {
                pairingCard
            }

            quickSendToolbar

            if !transfer.activeTransfers.isEmpty || !transfer.outgoingTransfers.isEmpty {
                liveQueueCard
            }

            receivedHistoryCard

            if !transfer.trustedDevices.isEmpty {
                trustedDevicesSection
            }

            footerDirectoryBar
        }
        .overlay {
            if dropTargeted {
                HandworkStyle.shape(13)
                    .fill(HandworkStyle.softAccent.opacity(0.95))
                    .overlay {
                        HandworkStyle.shape(13)
                            .strokeBorder(HandworkStyle.accent, style: StrokeStyle(lineWidth: 1.8, dash: [6, 4]))
                    }
                    .overlay {
                        VStack(spacing: 6) {
                            HandworkIcon("send", size: 20, weight: .semibold)
                            Text("松开发送到手机").font(.system(size: 13.5, weight: .semibold))
                        }
                        .foregroundStyle(HandworkStyle.inkAccent)
                    }
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            transfer.enqueueOutgoingFiles(urls) > 0
        } isTargeted: { targeted in
            dropTargeted = targeted
        }
        .onAppear {
            transfer.refreshNetwork()
            resize()
        }
        .onChange(of: transfer.running) {
            if !transfer.running {
                showPairingManual = nil
                editingPasscode = false
            }
            resize()
        }
        .onChange(of: transfer.starting) { resize() }
        .onChange(of: transfer.activePhones) {
            if !transfer.activePhones.isEmpty && showPairingManual == nil {
                editingPasscode = false
            }
            resize()
        }
        .onChange(of: transfer.activeTransfers.count) { resize() }
        .onChange(of: transfer.outgoingTransfers) { resize() }
        .onChange(of: transfer.records.count) {
            if transfer.records.count <= previewRecordLimit { expandedRecords = false }
            resize()
        }
        .onChange(of: transfer.trustedDevices.count) {
            if transfer.trustedDevices.isEmpty { expandedDevices = false }
            resize()
        }
        .onChange(of: transfer.errorMessage) { resize() }
        .onChange(of: transfer.statusMessage) { resize() }
        .onChange(of: pendingConfirmation) { resize() }
        .onChange(of: isPairingExpanded) { resize() }
    }

    // MARK: - 顶部连接总览卡片

    private var heroStatusCard: some View {
        let hasPhone = transfer.running && !transfer.activePhones.isEmpty
        let dotColor: Color = if hasPhone {
            onlineDotColor
        } else if transfer.running || transfer.starting {
            Color(red: 0.96, green: 0.78, blue: 0.36)
        } else {
            .white.opacity(0.42)
        }

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                    .shadow(color: hasPhone ? onlineDotColor.opacity(0.65) : .clear, radius: 3)
                    .accessibilityHidden(true)

                Text(verbatim: statusHeadline)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(statusHeadline)

                Spacer(minLength: 4)

                if transfer.running {
                    heroIconButton(
                        isPairingExpanded ? "收起配对码" : "展开扫码与密码",
                        icon: "qr-code",
                        active: isPairingExpanded
                    ) {
                        showPairingManual = !isPairingExpanded
                        if showPairingManual == false { editingPasscode = false }
                        resize()
                    }
                }

                Toggle("开启局域网快传", isOn: Binding(
                    get: { transfer.running || transfer.starting },
                    set: { enabled in
                        pendingConfirmation = nil
                        if enabled {
                            transfer.start()
                        } else if transfer.hasTransfersInProgress {
                            pendingConfirmation = .stopTransferring
                        } else {
                            transfer.stop()
                        }
                    }
                ))
                .labelsHidden()
                .toggleStyle(HandworkSwitchToggleStyle())
                .controlSize(.mini)
                .accessibilityLabel("开启局域网快传")
            }

            if transfer.running {
                HStack(spacing: 6) {
                    HandworkIcon(transfer.localAddresses.isEmpty ? "wifi-off" : "link", size: 11.5, weight: .medium)
                        .foregroundStyle(transfer.localAddresses.isEmpty ? Color(red: 0.98, green: 0.76, blue: 0.42) : onlineDotColor)
                        .accessibilityHidden(true)

                    Text(verbatim: statusSubheadline)
                        .font(.system(size: 11, weight: .medium, design: transfer.localAddresses.isEmpty ? .default : .monospaced))
                        .foregroundStyle(.white.opacity(0.84))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)

                    Spacer(minLength: 2)

                    if !transfer.localAddresses.isEmpty {
                        heroIconButton(copiedAddress ? "已复制地址" : "复制网页快传地址",
                                       icon: copiedAddress ? "check" : "copy",
                                       active: copiedAddress) {
                            transfer.copyWebAccessURL()
                            flashCopiedAddress()
                        }

                        heroIconButton("在浏览器中打开网页版快传", icon: "compass") {
                            transfer.openWebPreview()
                        }
                    }

                    heroIconButton("刷新局域网地址", icon: "refresh-cw") {
                        transfer.refreshNetwork()
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(.white.opacity(0.08), in: HandworkStyle.shape(8))
            } else {
                Text(verbatim: statusSubheadline)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.74))
                    .lineLimit(2)
            }
        }
        .padding(12)
        .foregroundStyle(.white)
        .background(
            LinearGradient(
                colors: [Color(red: 0.09, green: 0.17, blue: 0.20), Color(red: 0.12, green: 0.14, blue: 0.23)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: HandworkStyle.shape(13)
        )
    }

    private func heroIconButton(_ label: String, icon: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HandworkIcon(icon, size: 12, weight: .medium)
                .foregroundStyle(active ? onlineDotColor : .white.opacity(0.86))
                .frame(width: 23, height: 23)
                .background(active ? onlineDotColor.opacity(0.18) : .white.opacity(0.08), in: HandworkStyle.shape(6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }

    private func inlineConfirmationBanner(_ confirm: InlineConfirmation) -> some View {
        HStack(spacing: 7) {
            HandworkIcon("triangle-alert", size: 13, weight: .medium)
                .foregroundStyle(HandworkStyle.warningInk)
            Text(confirm.message)
                .font(HandworkStyle.caption)
                .foregroundStyle(HandworkStyle.textPrimary)
                .lineLimit(2)
            Spacer(minLength: 2)
            Button(confirm.actionTitle) {
                pendingConfirmation = nil
                switch confirm {
                case .stopTransferring: transfer.stop()
                case .disablePasscode: transfer.updateRequirePasscode(false)
                case .clearRecords: transfer.clearRecords()
                case .clearDevices: transfer.clearTrustedDevices()
                }
            }
            .buttonStyle(HandworkDestructiveButtonStyle())
            .controlSize(.mini)

            Button("取消") { pendingConfirmation = nil }
                .buttonStyle(HandworkSecondaryButtonStyle())
                .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(HandworkTone.warning.fill, in: HandworkStyle.shape(10))
    }

    // MARK: - 紧凑横向扫码与密码配对卡片

    private var pairingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 11) {
                if let qrImage = transfer.qrImage {
                    ZStack(alignment: .bottomTrailing) {
                        Image(nsImage: qrImage)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 96, height: 96)
                            .padding(7)
                            .background(Color.white, in: HandworkStyle.shape(10))
                            .overlay {
                                HandworkStyle.shape(10).strokeBorder(HandworkStyle.stroke, lineWidth: 1)
                            }
                            .accessibilityLabel("手机扫码配对二维码")
                    }
                } else {
                    VStack(spacing: 6) {
                        HandworkIcon("wifi-off", size: 22, weight: .medium)
                            .foregroundStyle(HandworkStyle.warningInk)
                        Text("无局域网")
                            .font(HandworkStyle.micro)
                            .foregroundStyle(HandworkStyle.textSecondary)
                    }
                    .frame(width: 110, height: 110)
                    .background(HandworkStyle.canvas, in: HandworkStyle.shape(10))
                }

                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 4) {
                        Text("手机扫码配对")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(HandworkStyle.textPrimary)
                        Spacer(minLength: 2)
                        if transfer.qrImage != nil {
                            Button { transfer.regenerateQRCode() } label: {
                                HandworkIcon("refresh-cw", size: 11.5)
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(HandworkGhostIconButtonStyle())
                            .controlSize(.mini)
                            .accessibilityLabel("刷新配对二维码")
                            .help("刷新二维码，旧二维码立即失效")
                        }
                    }

                    Text("支持系统相机、浏览器或 Puar 客户端一码直连")
                        .font(.system(size: 11))
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HandworkDivider()

                    HStack(spacing: 6) {
                        HandworkIcon("key-round", size: 11.5)
                            .foregroundStyle(HandworkStyle.inkAccent)
                        Text("连接密码")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(HandworkStyle.textSecondary)
                        Spacer(minLength: 2)
                        Toggle("启用连接密码", isOn: Binding(
                            get: { transfer.requirePasscode },
                            set: { enabled in
                                if enabled {
                                    transfer.updateRequirePasscode(true)
                                } else {
                                    pendingConfirmation = .disablePasscode
                                }
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(HandworkSwitchToggleStyle())
                        .controlSize(.mini)
                        .accessibilityLabel("启用连接密码")
                    }

                    if transfer.requirePasscode {
                        HStack(spacing: 4) {
                            Text(verbatim: transfer.passcode)
                                .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                                .tracking(transfer.passcode.count <= 8 ? 1.4 : 0)
                                .foregroundStyle(HandworkStyle.inkAccent)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(HandworkStyle.softAccent, in: HandworkStyle.shape(6))

                            Spacer(minLength: 2)

                            Button {
                                transfer.copyPasscode()
                                flashCopiedPasscode()
                            } label: {
                                HandworkIcon(copiedPasscode ? "check" : "copy", size: 11.5)
                                    .foregroundStyle(copiedPasscode ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(HandworkGhostIconButtonStyle())
                            .controlSize(.mini)
                            .accessibilityLabel("复制连接密码")
                            .help("复制连接密码")

                            Button {
                                passcodeDraft = transfer.passcode
                                editingPasscode.toggle()
                                resize()
                            } label: {
                                HandworkIcon("pencil", size: 11.5)
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(HandworkGhostIconButtonStyle())
                            .controlSize(.mini)
                            .accessibilityLabel("自定义连接密码")
                            .help("自定义 4–16 位连接密码")

                            Button { transfer.regeneratePasscode() } label: {
                                HandworkIcon("dices", size: 11.5)
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(HandworkGhostIconButtonStyle())
                            .controlSize(.mini)
                            .accessibilityLabel("随机换新密码")
                            .help("随机生成新的 6 位密码")
                        }
                    } else {
                        Text("局域网内设备当前可免密连接")
                            .font(.system(size: 10.5))
                            .foregroundStyle(HandworkStyle.warningInk)
                    }
                }
            }

            if editingPasscode && transfer.requirePasscode {
                HStack(spacing: 6) {
                    TextField("输入 4–16 位连接密码", text: $passcodeDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .focused($passcodeFocused)
                        .onAppear { passcodeFocused = true }
                        .onSubmit(commitPasscode)
                    Button("保存", action: commitPasscode)
                        .buttonStyle(HandworkPrimaryButtonStyle())
                        .controlSize(.small)
                        .disabled(!validPasscodeDraft)
                    Button("取消") {
                        editingPasscode = false
                        resize()
                    }
                    .buttonStyle(HandworkSecondaryButtonStyle())
                    .controlSize(.small)
                }
            }
        }
        .padding(10)
        .background(HandworkStyle.surface, in: HandworkStyle.shape(11))
        .overlay {
            HandworkStyle.shape(11).strokeBorder(HandworkStyle.strokeStrong, lineWidth: HandworkStyle.hairline(scale))
                .allowsHitTesting(false)
        }
    }

    // MARK: - 快捷发送栏（选文件 / 拖拽 / 发剪贴板）

    private var quickSendToolbar: some View {
        HStack(spacing: 7) {
            Button(action: chooseFiles) {
                HStack(spacing: 6) {
                    HandworkIcon("upload", size: 13, weight: .medium)
                    Text("选择或拖入文件发手机")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(HandworkPrimaryButtonStyle())
            .help(transfer.running ? "选择或拖入电脑文件发往手机" : "选择文件后自动开启快传并发送")

            Button {
                _ = transfer.sendPasteboardToPhone()
            } label: {
                HStack(spacing: 5) {
                    HandworkIcon("clipboard-paste", size: 12.5, weight: .medium)
                    Text("发剪贴板")
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                }
            }
            .buttonStyle(HandworkSecondaryButtonStyle())
            .fixedSize()
            .help("一键将当前剪贴板中的文件、截图或文字发往手机")
        }
    }

    // MARK: - 实时传输与待发队列卡片

    private var liveQueueCard: some View {
        let hasDelivered = transfer.outgoingTransfers.contains { $0.status == .delivered }
        let pendingAssign = transfer.outgoingTransfers.filter { $0.status == .choosingRecipient }
        let totalActive = transfer.activeTransfers.count + transfer.outgoingTransfers.count

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                HandworkIcon("send", size: 12.5, weight: .medium)
                    .foregroundStyle(HandworkStyle.inkAccent)
                Text("传输队列")
                    .font(.system(size: 12, weight: .semibold))
                HandworkBadge(text: String(totalActive), tone: .accent)
                Spacer(minLength: 2)
                if !pendingAssign.isEmpty && !transfer.trustedDevices.isEmpty && pendingAssign.count > 1 {
                    recipientMenu(for: pendingAssign, title: "批量选设备")
                }
                if hasDelivered {
                    Button("清空已送达") { transfer.clearDeliveredOutgoing() }
                        .font(HandworkStyle.micro)
                        .buttonStyle(.plain)
                        .foregroundStyle(HandworkStyle.inkAccent)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)

            ForEach(transfer.activeTransfers) { task in
                HandworkDivider()
                incomingProgressRow(task)
            }

            ForEach(transfer.outgoingTransfers.prefix(6)) { item in
                HandworkDivider()
                outgoingQueueRow(item)
            }

            if transfer.outgoingTransfers.count > 6 {
                HandworkDivider()
                Button { openWorkspace() } label: {
                    Text("查看全部 \(transfer.outgoingTransfers.count) 项待发任务…")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.inkAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.plain)
            }
        }
        .background(HandworkStyle.surface, in: HandworkStyle.shape(11))
        .overlay {
            HandworkStyle.shape(11).strokeBorder(HandworkStyle.strokeStrong, lineWidth: HandworkStyle.hairline(scale))
                .allowsHitTesting(false)
        }
    }

    private func incomingProgressRow(_ task: ActiveTransfer) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                HandworkIcon("download", size: 12.5, weight: .medium)
                    .foregroundStyle(HandworkStyle.inkAccent)
                Text(verbatim: task.fileName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Text(verbatim: TransferFormatter.speed(task.bytesPerSecond))
                    .font(HandworkStyle.micro)
                    .foregroundStyle(HandworkStyle.inkAccent)
            }
            ProgressView(value: task.progress)
                .tint(HandworkStyle.accent)
            HStack {
                Text("来自 \(task.senderName)").lineLimit(1)
                Spacer()
                Text(verbatim: "\(TransferFormatter.byteCount(task.receivedBytes)) / \(TransferFormatter.byteCount(task.totalBytes))")
            }
            .font(HandworkStyle.micro)
            .foregroundStyle(HandworkStyle.textSecondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(HandworkStyle.softAccent.opacity(0.45))
    }

    private func outgoingQueueRow(_ item: OutgoingTransferItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                HandworkIcon(item.status == .delivered ? "circle-check-big" : "file-up", size: 13, weight: .medium)
                    .foregroundStyle(item.failureMessage != nil ? HandworkStyle.warningInk : HandworkStyle.inkAccent)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(verbatim: item.fileName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(item.fileName)
                    Text(verbatim: outgoingSubtitle(item))
                        .font(.system(size: 10.5))
                        .foregroundStyle(item.failureMessage != nil ? HandworkStyle.warningInk :
                            (item.status == .delivered ? HandworkStyle.inkAccent : HandworkStyle.textSecondary))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if item.status == .choosingRecipient {
                    if transfer.trustedDevices.isEmpty {
                        Button("扫码") {
                            if !transfer.running { transfer.start() }
                            showPairingManual = true
                            resize()
                        }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        .controlSize(.mini)
                    } else {
                        recipientMenu(for: [item], title: "选手机")
                    }
                } else if item.status == .waiting && transfer.trustedDevices.count > 1 {
                    recipientMenu(for: [item], title: "换设备")
                }

                if item.status == .failed {
                    Button("重试") { transfer.retryOutgoingItem(item) }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        .controlSize(.mini)
                }

                Button {
                    transfer.removeOutgoingItem(item)
                } label: {
                    HandworkIcon("x", size: 11, weight: .medium)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(HandworkGhostIconButtonStyle())
                .controlSize(.mini)
                .accessibilityLabel("移除\(item.fileName)")
                .help(item.status == .sending ? "取消发送" : "移除此项")
            }

            if item.status == .sending {
                ProgressView(value: item.progress)
                    .tint(HandworkStyle.accent)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    private func recipientMenu(for items: [OutgoingTransferItem], title: String) -> some View {
        let current = items.count == 1 ? items.first?.recipientID : nil
        return Menu {
            ForEach(transfer.trustedDevices) { device in
                let online = transfer.activePhones.contains { $0.id == device.id }
                let label = device.displayName(among: transfer.trustedDevices) + (online ? " · 在线" : "")
                Button { transfer.chooseRecipient(device, for: items) } label: {
                    if current == device.id {
                        HandworkLabel(label, icon: "check", size: 12)
                    } else {
                        Text(verbatim: label)
                    }
                }
                .disabled(current == device.id)
            }
            if current != nil {
                Divider()
                Button("撤回分配") { transfer.chooseRecipient(nil, for: items) }
            }
        } label: {
            Text(title).font(.system(size: 11, weight: .medium))
        }
        .controlSize(.mini)
        .fixedSize()
    }

    private func outgoingSubtitle(_ item: OutgoingTransferItem) -> String {
        let recipient = transfer.trustedDevices.first { $0.id == item.recipientID }?.displayName(among: transfer.trustedDevices)
            ?? item.deliveredTo ?? "手机"
        switch item.status {
        case .choosingRecipient:
            return transfer.trustedDevices.isEmpty
                ? "等待手机扫码连接 · \(TransferFormatter.byteCount(item.size))"
                : "待选接收手机 · \(TransferFormatter.byteCount(item.size))"
        case .waiting:
            return item.failureMessage ?? "等待 \(recipient) 接收 · \(TransferFormatter.byteCount(item.size))"
        case .sending:
            return "发送中 \(TransferFormatter.byteCount(item.sentBytes)) / \(TransferFormatter.byteCount(item.size))"
        case .awaitingReceipt:
            return "等待 \(recipient) 确认完成"
        case .delivered:
            return "已送达 \(item.deliveredTo ?? "手机") · \(TransferFormatter.byteCount(item.size))"
        case .failed:
            return item.failureMessage ?? "发送中断 · \(TransferFormatter.byteCount(item.size))"
        }
    }

    // MARK: - 最近接收历史卡片

    private var receivedHistoryCard: some View {
        let records = transfer.records
        let visibleRecords = expandedRecords ? Array(records.prefix(25)) : Array(records.prefix(previewRecordLimit))

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                HandworkIcon("inbox", size: 12.5, weight: .medium)
                    .foregroundStyle(HandworkStyle.inkAccent)
                Text("最近接收")
                    .font(.system(size: 12, weight: .semibold))
                if !records.isEmpty {
                    HandworkBadge(text: String(records.count))
                }
                Spacer(minLength: 2)
                if !records.isEmpty {
                    Button("清空") {
                        pendingConfirmation = .clearRecords
                    }
                    .font(HandworkStyle.micro)
                    .buttonStyle(.plain)
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .help("清空接收列表记录（保留磁盘文件）")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)

            HandworkDivider()

            if records.isEmpty {
                HStack(spacing: 8) {
                    HandworkIcon("inbox", size: 15, weight: .regular)
                        .foregroundStyle(HandworkStyle.textTertiary)
                    Text("暂未收到文件 · 手机发来的文件与文字会显示在此")
                        .font(.system(size: 11.5))
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 12)
            } else {
                let listContent = VStack(spacing: 0) {
                    ForEach(Array(visibleRecords.enumerated()), id: \.element.id) { index, record in
                        if index > 0 { HandworkDivider().padding(.leading, 36) }
                        receivedRecordRow(record)
                    }
                }

                if expandedRecords && visibleRecords.count > previewRecordLimit {
                    ScrollView(.vertical) {
                        listContent
                    }
                    .frame(height: CGFloat(min(6, visibleRecords.count)) * 38)
                } else {
                    listContent
                }

                if records.count > previewRecordLimit {
                    HandworkDivider()
                    Button(expandedRecords ? "收起历史记录" : "展开查看全部 \(records.count) 条记录") {
                        expandedRecords.toggle()
                        resize()
                    }
                    .font(HandworkStyle.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(HandworkStyle.inkAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                }
            }
        }
        .background(HandworkStyle.surface, in: HandworkStyle.shape(11))
        .overlay {
            HandworkStyle.shape(11).strokeBorder(HandworkStyle.strokeStrong, lineWidth: HandworkStyle.hairline(scale))
                .allowsHitTesting(false)
        }
    }

    private func receivedRecordRow(_ record: TransferRecord) -> some View {
        HStack(spacing: 8) {
            HandworkIcon(record.symbol, size: 13.5, weight: .medium)
                .foregroundStyle(HandworkStyle.inkAccent)
                .frame(width: 24, height: 24)
                .background(HandworkStyle.softAccent, in: HandworkStyle.shape(6))

            VStack(alignment: .leading, spacing: 1.5) {
                Text(verbatim: record.fileName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(record.savedPath)
                Text(verbatim: "\(TransferFormatter.byteCount(record.size)) · \(record.senderName) · \(TransferFormatter.relativeTime(record.receivedAt))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { transfer.openFile(record) }

            Button { transfer.revealInFinder(record) } label: {
                HandworkIcon("folder", size: 12)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(HandworkGhostIconButtonStyle())
            .controlSize(.mini)
            .accessibilityLabel("在访达中显示\(record.fileName)")
            .help("在访达中显示")

            Button { transfer.openFile(record) } label: {
                HandworkIcon("square-arrow-out-up-right", size: 12)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(HandworkGhostIconButtonStyle())
            .controlSize(.mini)
            .accessibilityLabel("打开\(record.fileName)")
            .help("打开文件")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .onDrag {
            guard record.existsOnDisk else { return NSItemProvider() }
            return NSItemProvider(object: record.fileURL as NSURL)
        }
    }

    // MARK: - 已信任手机折叠管理

    private var trustedDevicesSection: some View {
        let onlineCount = transfer.activePhones.count
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                expandedDevices.toggle()
                resize()
            } label: {
                HStack(spacing: 6) {
                    HandworkIcon("smartphone", size: 12.5, weight: .medium)
                        .foregroundStyle(HandworkStyle.inkAccent)
                    Text("已信任手机")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(HandworkStyle.textPrimary)
                    HandworkBadge(
                        text: onlineCount > 0 ? "\(onlineCount)/\(transfer.trustedDevices.count) 在线" : "\(transfer.trustedDevices.count) 台",
                        tone: onlineCount > 0 ? .accent : .neutral,
                        dot: onlineCount > 0
                    )
                    Spacer(minLength: 2)
                    HandworkIcon(expandedDevices ? "chevron-up" : "chevron-down", size: 11.5)
                        .foregroundStyle(HandworkStyle.textSecondary)
                }
                .padding(.horizontal, 10)
                .frame(height: 31)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expandedDevices {
                ForEach(transfer.trustedDevices) { device in
                    let name = device.displayName(among: transfer.trustedDevices)
                    let online = transfer.activePhones.contains { $0.id == device.id }
                    HandworkDivider()
                    HStack(spacing: 7) {
                        Circle()
                            .fill(online ? HandworkStyle.accent : HandworkStyle.textTertiary.opacity(0.5))
                            .frame(width: 6, height: 6)
                        Text(verbatim: name)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(online ? "已连接" : TransferFormatter.relativeTime(device.lastSeenAt))
                            .font(HandworkStyle.micro)
                            .foregroundStyle(online ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                        Button {
                            transfer.removeTrustedDevice(device)
                        } label: {
                            HandworkIcon("x", size: 10.5)
                                .frame(width: 20, height: 20)
                        }
                        .buttonStyle(HandworkGhostIconButtonStyle())
                        .controlSize(.mini)
                        .accessibilityLabel("移除\(name)")
                        .help("移除设备信任")
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                }
                if transfer.trustedDevices.count > 1 {
                    HandworkDivider()
                    HStack {
                        Spacer()
                        Button("移除全部已信任手机") {
                            pendingConfirmation = .clearDevices
                        }
                        .font(HandworkStyle.micro)
                        .buttonStyle(.plain)
                        .foregroundStyle(HandworkStyle.dangerInk)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
            }
        }
        .background(HandworkStyle.surface, in: HandworkStyle.shape(11))
        .overlay {
            HandworkStyle.shape(11).strokeBorder(HandworkStyle.strokeStrong, lineWidth: HandworkStyle.hairline(scale))
                .allowsHitTesting(false)
        }
    }

    // MARK: - 底部保存位置与工作台跳转栏

    private var footerDirectoryBar: some View {
        HStack(spacing: 6) {
            Button { transfer.openSaveDirectory() } label: {
                HStack(spacing: 5) {
                    HandworkIcon("folder-open", size: 12, weight: .medium)
                        .foregroundStyle(HandworkStyle.inkAccent)
                    Text(verbatim: transfer.saveDirectoryDisplay)
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("点击打开保存目录：\(transfer.saveDirectoryDisplay)")
            .accessibilityLabel("打开保存目录")

            Spacer(minLength: 4)

            Button("更改目录", action: chooseDirectory)
                .buttonStyle(HandworkSecondaryButtonStyle())
                .controlSize(.mini)
                .help("更改接收文件的保存文件夹")

            Button(action: openWorkspace) {
                HandworkIcon("arrow-up-right", size: 12, weight: .medium)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(HandworkGhostIconButtonStyle())
            .controlSize(.mini)
            .accessibilityLabel("在工作台中打开局域网快传")
            .help("在主界面查看完整快传设置")
        }
        .padding(.horizontal, 4)
    }

    private func commitPasscode() {
        guard validPasscodeDraft else { return }
        transfer.updatePasscode(passcodeDraft)
        if transfer.errorMessage.isEmpty {
            editingPasscode = false
            resize()
        }
    }

    private func flashCopiedAddress() {
        copiedAddress = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            copiedAddress = false
        }
    }

    private func flashCopiedPasscode() {
        copiedPasscode = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            copiedPasscode = false
        }
    }
}
