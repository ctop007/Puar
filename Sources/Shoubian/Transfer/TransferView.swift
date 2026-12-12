import AppKit
import SwiftUI

/// 工作台「局域网快传」主界面，设计力求简洁直觉、一屏完成扫码/密码配对与文件接收查看。
struct WorkspaceTransfer: View {
    @ObservedObject var model: TransferController
    @State private var editingPasscode = false
    @State private var passcodeDraft = ""
    @State private var editingDeviceName = false
    @State private var deviceNameDraft = ""
    @State private var dropTargeted = false
    @State private var confirmation: Confirmation?
    @FocusState private var focusedField: EditField?

    private enum EditField { case passcode, deviceName }
    private enum Confirmation {
        case stop, disablePasscode, clearDevices, removeDevice(TransferTrustedDevice, String)
        case clearRecords, cancelTransfer(OutgoingTransferItem)

        var title: String {
            switch self {
            case .stop: return "停止正在进行的传输？"
            case .disablePasscode: return "允许局域网内的设备免密连接？"
            case .clearDevices: return "移除所有已信任设备？"
            case .removeDevice(_, let name): return "移除「\(name)」？"
            case .clearRecords: return "清空接收记录？"
            case .cancelTransfer(let item): return "停止发送「\(item.fileName)」？"
            }
        }
        var detail: String {
            switch self {
            case .stop: return "未传完的文件需要重新传输。已保存的文件不受影响。"
            case .disablePasscode: return "同一网络中的设备将能发送文件、写入剪贴板和接收待发文件。"
            case .clearDevices, .removeDevice: return "设备将断开连接，下次使用需重新配对。"
            case .clearRecords: return "仅移除本页记录，已保存的文件会保留。"
            case .cancelTransfer: return "此文件将从发送队列移除，电脑上的原文件会保留。"
            }
        }
    }

    var body: some View {
        GeometryReader { bounds in
            let sideBySide = bounds.size.width >= 620
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    statusHeaderCard(showSendButton: !sideBySide || !model.outgoingTransfers.isEmpty)
                    if !model.errorMessage.isEmpty {
                        HandworkStatusBanner(tone: .danger, message: model.errorMessage, actionTitle: "关闭") {
                            model.errorMessage = ""
                        }
                    } else if !model.statusMessage.isEmpty {
                        HandworkStatusBanner(tone: .accent, message: model.statusMessage, actionTitle: "关闭") {
                            model.statusMessage = ""
                        }
                    }

                    if sideBySide {
                        HStack(alignment: .top, spacing: 14) {
                            connectionColumn.frame(width: min(300, bounds.size.width * 0.45))
                            receivedColumn.frame(maxWidth: .infinity)
                        }
                    } else {
                        if !model.outgoingTransfers.isEmpty { outgoingCard }
                        connectionCard
                        receivedCard
                        trustedDevicesCard
                    }
                }
                .padding(.horizontal, 2)
                .padding(.bottom, 8)
            }
        }
        .overlay {
            if dropTargeted {
                HandworkStyle.shape(14).fill(HandworkStyle.softAccent.opacity(0.95))
                    .overlay(HandworkStyle.shape(14).strokeBorder(HandworkStyle.accent, lineWidth: 2))
                    .overlay {
                        Label("松开发到手机", systemImage: "paperplane.fill")
                            .font(HandworkStyle.sectionTitle).foregroundStyle(HandworkStyle.inkAccent)
                    }
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.enqueueOutgoingFiles(urls) > 0
        } isTargeted: { dropTargeted = $0 }
        .onAppear { model.refreshNetwork() }
        .alert(confirmation?.title ?? "", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        ), presenting: confirmation) { action in
            switch action {
            case .stop: Button("停止快传", role: .destructive) { model.stop() }
            case .disablePasscode: Button("允许免密连接", role: .destructive) { model.updateRequirePasscode(false) }
            case .clearDevices: Button("全部移除", role: .destructive) { model.clearTrustedDevices() }
            case .removeDevice(let device, _): Button("移除", role: .destructive) { model.removeTrustedDevice(device) }
            case .clearRecords: Button("清空记录", role: .destructive) { model.clearRecords() }
            case .cancelTransfer(let item): Button("停止发送", role: .destructive) { model.removeOutgoingItem(item) }
            }
            Button("取消", role: .cancel) {}
        } message: { action in
            Text(verbatim: action.detail)
        }
    }

    private var connectionStatus: String {
        if model.starting { return "正在开启快传…" }
        guard model.running else { return "快传已关闭" }
        if let name = model.activePhoneName { return "已连接 " + name }
        if model.activePhones.count > 1 { return "已连接 \(model.activePhones.count) 台设备" }
        return model.localAddresses.isEmpty ? "未连接局域网" : "等待手机连接"
    }

    /// 顶部服务开关、局域网地址与保存目录总览卡片。
    private func statusHeaderCard(showSendButton: Bool) -> some View {
        HandworkCard(padding: 14) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(model.running && !model.localAddresses.isEmpty ? HandworkStyle.accent : HandworkStyle.textTertiary)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)

                    Text(verbatim: connectionStatus)
                        .font(HandworkStyle.cardTitle)
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)
                        .help(connectionStatus)

                    Spacer(minLength: 6)

                    if showSendButton {
                        Button { model.chooseFilesToSendToPhone() } label: {
                            Label("发到手机…", systemImage: "paperplane")
                        }
                        .buttonStyle(HandworkPrimaryButtonStyle())
                        .controlSize(.small)
                        .fixedSize()
                        .help(model.running ? "选择要发送的文件" : "选择文件后自动开启快传")
                    }

                    Toggle("开启局域网快传", isOn: Binding(
                        get: { model.running || model.starting },
                        set: { enabled in
                            if enabled { model.start() }
                            else if model.hasTransfersInProgress { confirmation = .stop }
                            else { model.stop() }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(HandworkSwitchToggleStyle())
                    .accessibilityLabel("开启局域网快传")
                    .help(model.running ? "关闭快传" : "开启快传")
                }

                if model.running {
                    HStack(spacing: 8) {
                        Image(systemName: "link").foregroundStyle(HandworkStyle.inkAccent)
                        if !model.localAddresses.isEmpty {
                            Text(verbatim: model.webAccessURL)
                                .font(HandworkStyle.bodyFont.monospacedDigit())
                                .textSelection(.enabled)
                                .lineLimit(1)
                            Button { model.copyWebAccessURL() } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(HandworkGhostIconButtonStyle())
                            .accessibilityLabel("复制网页地址")
                            .help("复制网页地址")
                            Spacer(minLength: 2)
                            Button { model.openWebPreview() } label: {
                                Image(systemName: "safari")
                            }
                            .buttonStyle(HandworkGhostIconButtonStyle())
                            .accessibilityLabel("在浏览器中打开快传")
                            .help("在浏览器中打开快传")
                        } else {
                            Text("请连接无线或有线网络后刷新").font(HandworkStyle.bodyFont)
                            Spacer(minLength: 2)
                        }
                        Button { model.refreshNetwork() } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(HandworkGhostIconButtonStyle())
                        .accessibilityLabel("刷新局域网地址")
                        .help("刷新局域网地址")
                    }
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .controlSize(.small)
                }

                HandworkDivider()

                HStack(spacing: 10) {
                    Image(systemName: "folder")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(HandworkStyle.inkAccent)
                    Text("保存位置")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                    Text(verbatim: model.saveDirectoryDisplay)
                        .font(HandworkStyle.bodyFont.monospacedDigit())
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(model.saveDirectoryDisplay)
                    Spacer(minLength: 6)
                    Button("打开目录") { model.openSaveDirectory() }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        .controlSize(.small)
                    Button("更改…") { model.chooseSaveDirectory() }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        .controlSize(.small)
                }
            }
        }
    }

    /// 左栏：扫码连接、局域网发现密码、设备设置与已信任设备。
    private var connectionColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            connectionCard
            trustedDevicesCard
        }
    }

    private var connectionCard: some View {
        HandworkCard(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HandworkSectionHeader(title: "扫码连接") {
                    if model.running && model.qrImage != nil {
                        Button { model.regenerateQRCode() } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        .buttonStyle(HandworkGhostIconButtonStyle())
                        .controlSize(.small)
                        .accessibilityLabel("刷新配对二维码")
                        .help("刷新后旧二维码失效")
                    }
                }
                qrPreviewSection
                HandworkDivider()
                passcodeSection
                HandworkDivider()
                deviceIdentitySection
            }
        }
    }

    private var qrPreviewSection: some View {
        VStack(spacing: 10) {
            if model.running, let qrImage = model.qrImage {
                Image(nsImage: qrImage)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 160, height: 160)
                    .padding(12)
                    .background(Color.white, in: HandworkStyle.shape(12))
                    .overlay(HandworkStyle.shape(12).strokeBorder(HandworkStyle.stroke, lineWidth: 1))
                    .accessibilityLabel("手机配对二维码")
                if let bonjour = model.bonjourAccessURL {
                    Text(verbatim: bonjour)
                        .font(HandworkStyle.caption.monospacedDigit())
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(bonjour)
                }
            } else if model.starting {
                ProgressView().controlSize(.small).padding(.vertical, 24)
            } else {
                Image(systemName: model.running ? "wifi.slash" : "qrcode.viewfinder")
                    .font(.system(size: 36, weight: .regular))
                    .foregroundStyle(HandworkStyle.inkAccent)
                    .accessibilityHidden(true)
                if model.running {
                    Button("重新检测网络") { model.refreshNetwork() }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                } else {
                    Text("让手机和电脑连接同一网络")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                    Button("开启快传") { model.start() }
                        .buttonStyle(HandworkPrimaryButtonStyle())
                }
            }
        }
        .padding(.vertical, model.running ? 0 : 10)
        .frame(maxWidth: .infinity)
    }

    private var passcodeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("连接密码")
                    .font(HandworkStyle.rowTitle)
                    .foregroundStyle(HandworkStyle.textPrimary)
                Spacer(minLength: 4)
                Toggle("启用连接密码", isOn: Binding(
                    get: { model.requirePasscode },
                    set: { enabled in
                        if enabled { model.updateRequirePasscode(true) }
                        else { confirmation = .disablePasscode }
                    }
                ))
                .labelsHidden()
                .toggleStyle(HandworkSwitchToggleStyle())
                .accessibilityLabel("启用连接密码")
            }

            if model.requirePasscode {
                if editingPasscode {
                    HStack(spacing: 6) {
                        TextField("4–16 位密码", text: $passcodeDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13, weight: .medium, design: .monospaced))
                            .focused($focusedField, equals: .passcode)
                            .onAppear { focusedField = .passcode }
                            .onSubmit(commitPasscode)
                            .onExitCommand { editingPasscode = false }
                        Button("保存", action: commitPasscode)
                            .disabled(!validPasscode)
                            .buttonStyle(HandworkPrimaryButtonStyle())
                            .controlSize(.small)
                        Button("取消") { editingPasscode = false }
                            .buttonStyle(HandworkSecondaryButtonStyle())
                            .controlSize(.small)
                    }
                    if !validPasscode {
                        Text("请输入 4–16 位密码").font(HandworkStyle.caption).foregroundStyle(HandworkStyle.warningInk)
                    }
                } else {
                    HStack(spacing: 6) {
                        Text(verbatim: model.passcode)
                            .font(.system(size: 18, weight: .semibold, design: .monospaced))
                            .tracking(model.passcode.count <= 8 ? 2 : 0)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                            .help(model.passcode)
                            .foregroundStyle(HandworkStyle.inkAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(HandworkStyle.softAccent, in: HandworkStyle.shape(HandworkStyle.Radius.button))
                            .textSelection(.enabled)
                        Spacer(minLength: 4)
                        Button { model.copyPasscode() } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(HandworkGhostIconButtonStyle())
                        .controlSize(.small)
                        .accessibilityLabel("复制密码")
                        .help("复制连接密码")

                        Button {
                            passcodeDraft = model.passcode
                            editingPasscode = true
                        } label: {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(HandworkGhostIconButtonStyle())
                        .controlSize(.small)
                        .accessibilityLabel("自定义密码")
                        .help("自定义连接密码")

                        Button { model.regeneratePasscode() } label: {
                            Image(systemName: "dice")
                        }
                        .buttonStyle(HandworkGhostIconButtonStyle())
                        .controlSize(.small)
                        .accessibilityLabel("随机生成新密码")
                        .help("随机生成 6 位新密码")
                    }
                }
            } else {
                Text("同一网络内的设备可免密连接").font(HandworkStyle.caption).foregroundStyle(HandworkStyle.warningInk)
            }
        }
    }

    private var validPasscode: Bool {
        (4...16).contains(passcodeDraft.trimmingCharacters(in: .whitespacesAndNewlines).count)
    }

    private var deviceIdentitySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("本机名称")
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
                Spacer(minLength: 4)
                if editingDeviceName {
                    TextField("例如：公司 Mac", text: $deviceNameDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(HandworkStyle.bodyFont)
                        .focused($focusedField, equals: .deviceName)
                        .onAppear { focusedField = .deviceName }
                        .onExitCommand { editingDeviceName = false }
                        .onSubmit(commitDeviceName)
                    Button("保存", action: commitDeviceName)
                        .disabled(deviceNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .buttonStyle(HandworkPrimaryButtonStyle())
                        .controlSize(.mini)
                    Button("取消") { editingDeviceName = false }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        .controlSize(.mini)
                } else {
                    Text(verbatim: model.deviceName)
                        .font(HandworkStyle.bodyFont)
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)
                        .help(model.deviceName)
                    Button {
                        deviceNameDraft = model.deviceName
                        editingDeviceName = true
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(HandworkGhostIconButtonStyle())
                    .controlSize(.mini)
                    .accessibilityLabel("修改本机名称")
                    .help("修改在手机端显示的电脑名称")
                }
            }

            HStack {
                Text("打开 Puar 时自动开启快传")
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
                Spacer(minLength: 4)
                Toggle("自动开启快传", isOn: Binding(
                    get: { model.autoStart },
                    set: { model.updateAutoStart($0) }
                ))
                .labelsHidden()
                .toggleStyle(HandworkSwitchToggleStyle())
                .accessibilityLabel("打开 Puar 时自动开启快传")
            }
        }
    }

    /// 已信任手机设备卡片，支持一键解除信任。
    private var trustedDevicesCard: some View {
        HandworkCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HandworkSectionHeader(
                    title: "已信任手机",
                    count: model.trustedDevices.isEmpty ? nil : model.trustedDevices.count
                ) {
                    if !model.trustedDevices.isEmpty {
                        Button("全部移除") { confirmation = .clearDevices }
                            .buttonStyle(HandworkSecondaryButtonStyle())
                            .controlSize(.mini)
                    }
                }

                if model.trustedDevices.isEmpty {
                    Text("配对后，手机下次可直接连接。")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(spacing: 6) {
                        ForEach(model.trustedDevices) { device in
                            let displayName = device.displayName(among: model.trustedDevices)
                            HStack(spacing: 8) {
                                Image(systemName: "iphone")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(HandworkStyle.inkAccent)
                                    .frame(width: 24, height: 24)
                                    .background(HandworkStyle.softAccent, in: HandworkStyle.shape(HandworkStyle.Radius.small))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: displayName)
                                        .font(HandworkStyle.rowTitle)
                                        .foregroundStyle(HandworkStyle.textPrimary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .help(displayName)
                                    Text(model.activePhones.contains(where: { $0.id == device.id }) ? "在线" : "最近连接 \(TransferFormatter.relativeTime(device.lastSeenAt))")
                                        .font(HandworkStyle.micro)
                                        .foregroundStyle(HandworkStyle.textSecondary)
                                }
                                Spacer(minLength: 4)
                                Button {
                                    confirmation = .removeDevice(device, displayName)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                .buttonStyle(HandworkGhostIconButtonStyle())
                                .controlSize(.mini)
                                .accessibilityLabel("移除\(displayName)")
                                .help("移除后该手机需重新配对")
                            }
                            if device.id != model.trustedDevices.last?.id {
                                HandworkDivider()
                            }
                        }
                    }
                }
            }
        }
    }

    /// 右栏：发往手机队列与最近已保存文件列表。
    private var receivedColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !model.outgoingTransfers.isEmpty {
                outgoingCard
            }
            if model.outgoingTransfers.isEmpty {
                Button { model.chooseFilesToSendToPhone() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "tray.and.arrow.up")
                        Text("拖入或选择文件发到手机")
                    }
                    .font(HandworkStyle.bodyFont)
                    .foregroundStyle(HandworkStyle.inkAccent)
                    .padding(.vertical, 22)
                    .frame(maxWidth: .infinity)
                    .background(HandworkStyle.softAccent.opacity(0.48), in: HandworkStyle.shape(12))
                    .overlay(HandworkStyle.shape(12).strokeBorder(HandworkStyle.accent.opacity(0.45),
                               style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                }
                .buttonStyle(.plain)
                .help(model.running ? "选择要发送的文件" : "选择文件后自动开启快传")
            }
            receivedCard
        }
    }

    private var receivedCard: some View {
        HandworkCard(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HandworkSectionHeader(
                    title: "最近接收",
                    count: model.records.isEmpty ? nil : model.records.count
                ) {
                    if !model.records.isEmpty {
                        Button("清空记录") { confirmation = .clearRecords }
                            .buttonStyle(HandworkSecondaryButtonStyle())
                            .controlSize(.small)
                    }
                }

                if !model.activeTransfers.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(model.activeTransfers) { task in
                            activeTransferRow(task)
                        }
                    }
                }

                if model.records.isEmpty && model.activeTransfers.isEmpty {
                    HandworkEmptyState(
                        symbol: "tray.and.arrow.down",
                        title: "还没有收到文件"
                    )
                    .padding(.vertical, 16)
                } else {
                    VStack(spacing: 0) {
                        ForEach(model.records) { record in
                            recordRow(record)
                            if record.id != model.records.last?.id {
                                HandworkDivider()
                            }
                        }
                    }
                }
            }
        }
    }

    private var outgoingCard: some View {
        let hasDelivered = model.outgoingTransfers.contains { $0.status == .delivered }
        let pending = model.outgoingTransfers.filter { $0.status == .choosingRecipient }
        return HandworkCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HandworkSectionHeader(
                    title: "发往手机",
                    count: model.outgoingTransfers.count
                ) {
                    if hasDelivered {
                        Button("清空已送达") { model.clearDeliveredOutgoing() }
                            .buttonStyle(HandworkSecondaryButtonStyle())
                            .controlSize(.mini)
                    }
                }

                if !pending.isEmpty {
                    if model.trustedDevices.isEmpty {
                        Text("请先用手机扫码连接").font(HandworkStyle.bodyFont)
                    } else if pending.count > 1 {
                        recipientMenu(for: pending, title: "为 \(pending.count) 个文件选择设备")
                    }
                }
                VStack(spacing: 0) {
                    ForEach(model.outgoingTransfers) { item in
                        outgoingRow(item)
                        if item.id != model.outgoingTransfers.last?.id {
                            HandworkDivider()
                        }
                    }
                }
            }
        }
    }

    private func recipientMenu(for items: [OutgoingTransferItem], title: String) -> some View {
        let current = items.count == 1 ? items.first?.recipientID : nil
        return Menu {
            ForEach(model.trustedDevices) { device in
                let online = model.activePhones.contains { $0.id == device.id }
                let label = device.displayName(among: model.trustedDevices) + (online ? " · 在线" : "")
                Button { model.chooseRecipient(device, for: items) } label: {
                    if current == device.id { Label(label, systemImage: "checkmark") }
                    else { Text(verbatim: label) }
                }.disabled(current == device.id)
            }
            if current != nil {
                Divider()
                Button("撤回待发文件") { model.chooseRecipient(nil, for: items) }
            }
        } label: {
            Text(title)
        }
        .tint(HandworkStyle.inkAccent)
        .controlSize(.small)
        .fixedSize()
        .accessibilityLabel(items.count == 1 ? title + " · " + (items.first?.fileName ?? "") : title)
    }

    private func outgoingRow(_ item: OutgoingTransferItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: item.status == .delivered ? "checkmark.circle.fill" : "paperplane.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(HandworkStyle.inkAccent)
                    .frame(width: 28, height: 28)
                    .background(HandworkStyle.softAccent, in: HandworkStyle.shape(HandworkStyle.Radius.button))

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.fileName)
                        .font(HandworkStyle.rowTitle)
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(item.fileName)
                    Text(verbatim: outgoingSubtitle(item))
                        .lineLimit(2)
                        .font(HandworkStyle.caption)
                        .foregroundStyle(item.failureMessage != nil ? HandworkStyle.warningInk :
                            (item.status == .delivered ? HandworkStyle.inkAccent : HandworkStyle.textSecondary))
                }

                Spacer(minLength: 6)

                if item.status == .choosingRecipient && !model.trustedDevices.isEmpty {
                    recipientMenu(for: [item], title: "选设备")
                } else if item.status == .waiting {
                    recipientMenu(for: [item], title: "更改")
                }
                if item.status == .failed {
                    Button("重试") { model.retryOutgoingItem(item) }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        .controlSize(.small)
                        .fixedSize()
                }
                Button {
                    if item.status == .sending { confirmation = .cancelTransfer(item) }
                    else { model.removeOutgoingItem(item) }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(HandworkGhostIconButtonStyle())
                .controlSize(.mini)
                .accessibilityLabel("移除\(item.fileName)")
                .help(item.status == .sending ? "停止发送" : "从列表移除")
            }
            if item.status == .sending {
                ProgressView(value: item.progress)
                    .tint(HandworkStyle.accent)
            }
        }
        .padding(.vertical, 8)
    }

    private func outgoingSubtitle(_ item: OutgoingTransferItem) -> String {
        let recipient = model.trustedDevices.first { $0.id == item.recipientID }?.displayName(among: model.trustedDevices)
            ?? item.deliveredTo ?? "手机"
        switch item.status {
        case .choosingRecipient:
            return "待分配 · \(TransferFormatter.byteCount(item.size))"
        case .waiting:
            if let reason = item.failureMessage { return reason }
            return "等待\(recipient)接收 · \(TransferFormatter.byteCount(item.size))"
        case .sending:
            return "发送中 · \(TransferFormatter.byteCount(item.sentBytes)) / \(TransferFormatter.byteCount(item.size))"
        case .awaitingReceipt:
            return "已发送，等待\(recipient)确认收件"
        case .delivered:
            return "已送达 \(item.deliveredTo ?? "手机") · \(TransferFormatter.byteCount(item.size))"
        case .failed:
            return item.failureMessage ?? "发送未完成 · \(TransferFormatter.byteCount(item.size))"
        }
    }

    private func activeTransferRow(_ task: ActiveTransfer) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(HandworkStyle.inkAccent)
                Text(verbatim: task.fileName)
                    .font(HandworkStyle.rowTitle)
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .lineLimit(1)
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
        .padding(10)
        .background(HandworkStyle.softAccent.opacity(0.65), in: HandworkStyle.shape(HandworkStyle.Radius.field))
    }

    private func recordRow(_ record: TransferRecord) -> some View {
        HStack(spacing: 10) {
            Image(systemName: record.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(HandworkStyle.inkAccent)
                .frame(width: 30, height: 30)
                .background(HandworkStyle.softAccent, in: HandworkStyle.shape(HandworkStyle.Radius.button))

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: record.fileName)
                    .font(HandworkStyle.rowTitle)
                    .foregroundStyle(HandworkStyle.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(record.savedPath)
                HStack(spacing: 6) {
                    Text(verbatim: TransferFormatter.byteCount(record.size))
                    Text("·")
                    Text(verbatim: record.senderName).lineLimit(1)
                    Text("·")
                    Text(TransferFormatter.relativeTime(record.receivedAt))
                }
                .font(HandworkStyle.micro)
                .foregroundStyle(HandworkStyle.textSecondary)
            }

            Spacer(minLength: 6)

            Button { model.revealInFinder(record) } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(HandworkGhostIconButtonStyle())
            .controlSize(.small)
            .accessibilityLabel("在访达中显示\(record.fileName)")
            .help("在访达中显示")

            Button { model.openFile(record) } label: {
                Image(systemName: "arrow.up.forward.square")
            }
            .buttonStyle(HandworkGhostIconButtonStyle())
            .controlSize(.small)
            .accessibilityLabel("打开\(record.fileName)")
            .help("打开文件")
        }
        .padding(.vertical, 8)
    }

    private func commitPasscode() {
        guard validPasscode else { return }
        model.updatePasscode(passcodeDraft)
        if model.errorMessage.isEmpty {
            editingPasscode = false
        }
    }

    private func commitDeviceName() {
        guard !deviceNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        model.updateDeviceName(deviceNameDraft)
        editingDeviceName = false
    }

}
