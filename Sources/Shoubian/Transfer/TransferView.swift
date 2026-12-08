import AppKit
import SwiftUI

/// 工作台「局域网快传」主界面，设计力求简洁直觉、一屏完成扫码/密码配对与文件接收查看。
struct WorkspaceTransfer: View {
    @ObservedObject var model: TransferController
    @State private var editingPasscode = false
    @State private var passcodeDraft = ""
    @State private var editingDeviceName = false
    @State private var deviceNameDraft = ""

    var body: some View {
        GeometryReader { bounds in
            let sideBySide = bounds.size.width >= 680
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    statusHeaderCard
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
                            connectionColumn.frame(width: 300)
                            receivedColumn.frame(maxWidth: .infinity)
                        }
                    } else {
                        connectionColumn
                        receivedColumn
                    }
                }
                .padding(.horizontal, 2)
                .padding(.bottom, 8)
            }
        }
        .onAppear {
            model.refreshNetwork()
        }
    }

    /// 顶部服务开关、局域网地址与保存目录总览卡片。
    private var statusHeaderCard: some View {
        HandworkCard(padding: 14) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(model.running ? HandworkStyle.accent : HandworkStyle.textTertiary)
                        .frame(width: 9, height: 9)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 7) {
                            Text(model.running ? "正在等待手机发送文件" : (model.starting ? "正在启动接收服务…" : "接收服务未开启"))
                                .font(HandworkStyle.cardTitle)
                                .foregroundStyle(HandworkStyle.textPrimary)
                            if let phone = model.activePhoneName {
                                HandworkBadge(text: "已连 \(phone)", tone: .accent, dot: true)
                            } else if model.running {
                                HandworkBadge(text: "UDP / 网页就绪", tone: .accent, dot: true)
                            }
                        }
                        if model.running {
                            Text(verbatim: model.webAccessURL)
                                .font(HandworkStyle.caption.monospacedDigit())
                                .foregroundStyle(HandworkStyle.textSecondary)
                        } else {
                            Text("开启后支持手机 App 自动发现，或 iOS / 浏览器扫码直连 H5 网页快传")
                                .font(HandworkStyle.caption)
                                .foregroundStyle(HandworkStyle.textSecondary)
                        }
                    }

                    Spacer(minLength: 8)

                    if model.running {
                        Button { model.chooseFilesToSendToPhone() } label: {
                            Label("发到手机", systemImage: "paperplane")
                        }
                        .buttonStyle(HandworkPrimaryButtonStyle())
                        .controlSize(.small)

                        Button { model.copyWebAccessURL() } label: {
                            Label("复制网页地址", systemImage: "link")
                        }
                        .buttonStyle(HandworkSecondaryButtonStyle())
                        .controlSize(.small)

                        Button { model.openWebPreview() } label: {
                            Image(systemName: "safari")
                        }
                        .buttonStyle(HandworkGhostIconButtonStyle())
                        .controlSize(.small)
                        .accessibilityLabel("在浏览器中预览 H5 快传页")
                        .help("在浏览器中打开移动 H5 网页版快传")

                        Button { model.refreshNetwork() } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(HandworkGhostIconButtonStyle())
                        .controlSize(.small)
                        .accessibilityLabel("刷新局域网地址")
                        .help("切换 Wi-Fi 后点击刷新局域网地址")
                    }

                    Toggle("开启局域网快传", isOn: Binding(
                        get: { model.running || model.starting },
                        set: { shouldRun in shouldRun ? model.start() : model.stop() }
                    ))
                    .labelsHidden()
                    .toggleStyle(HandworkSwitchToggleStyle())
                    .accessibilityLabel("开启局域网快传")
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
            HandworkCard(padding: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    HandworkSectionHeader(title: "连接本机", subtitle: "扫码一次，后续同局域网免密自动重连") {
                        if model.running {
                            Button { model.regenerateQRCode() } label: {
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                            .buttonStyle(HandworkGhostIconButtonStyle())
                            .controlSize(.small)
                            .accessibilityLabel("刷新配对二维码")
                            .help("刷新配对二维码（旧二维码会失效）")
                        }
                    }

                    qrPreviewSection

                    HandworkDivider()

                    passcodeSection

                    HandworkDivider()

                    deviceIdentitySection
                }
            }

            trustedDevicesCard
        }
    }

    private var qrPreviewSection: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white)
                    .frame(width: 176, height: 176)
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(HandworkStyle.stroke, lineWidth: 1)
                    }

                if let qrImage = model.qrImage {
                    Image(nsImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 154, height: 154)
                        .opacity(model.running ? 1 : 0.22)
                }

                if !model.running {
                    Button { model.start() } label: {
                        Label("开启快传服务", systemImage: "play.fill")
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle())
                }
            }
            .frame(maxWidth: .infinity)

            if model.running && model.localAddresses.isEmpty {
                Text("未检测到局域网 Wi-Fi / 有线地址，请确认已联网")
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.warningInk)
                    .multilineTextAlignment(.center)
            } else {
                Text(model.running ? "iOS 相机 / 浏览器 / Puar 快传 App 扫码均可直连" : "开启后自动广播本机并生成可扫描二维码")
                    .font(HandworkStyle.caption)
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .multilineTextAlignment(.center)
                if model.running, let bonjour = model.bonjourAccessURL {
                    Text(verbatim: "零配置直达：\(bonjour)")
                        .font(HandworkStyle.micro.monospacedDigit())
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var passcodeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("局域网发现密码")
                        .font(HandworkStyle.rowTitle)
                        .foregroundStyle(HandworkStyle.textPrimary)
                    Text("手机嗅探到本机后，凭密码配对连接")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                }
                Spacer(minLength: 4)
                Toggle("启用连接密码", isOn: Binding(
                    get: { model.requirePasscode },
                    set: { model.updateRequirePasscode($0) }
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
                            .onSubmit(commitPasscode)
                        Button("保存", action: commitPasscode)
                            .buttonStyle(HandworkPrimaryButtonStyle())
                            .controlSize(.small)
                        Button("取消") { editingPasscode = false }
                            .buttonStyle(HandworkSecondaryButtonStyle())
                            .controlSize(.small)
                    }
                } else {
                    HStack(spacing: 6) {
                        Text(verbatim: model.passcode)
                            .font(.system(size: 18, weight: .semibold, design: .monospaced))
                            .tracking(2)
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
            }
        }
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
                        .frame(maxWidth: 140)
                        .onSubmit(commitDeviceName)
                    Button("好", action: commitDeviceName)
                        .buttonStyle(HandworkPrimaryButtonStyle())
                        .controlSize(.mini)
                } else {
                    Text(verbatim: model.deviceName)
                        .font(HandworkStyle.bodyFont)
                        .foregroundStyle(HandworkStyle.textPrimary)
                        .lineLimit(1)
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
                        Button("清空") { model.clearTrustedDevices() }
                            .buttonStyle(HandworkSecondaryButtonStyle())
                            .controlSize(.mini)
                    }
                }

                if model.trustedDevices.isEmpty {
                    Text("尚未配对设备。手机扫码或输入密码连接一次后，会保存在这里，下次直接免密连接。")
                        .font(HandworkStyle.caption)
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(spacing: 6) {
                        ForEach(model.trustedDevices) { device in
                            HStack(spacing: 8) {
                                Image(systemName: "iphone")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(HandworkStyle.inkAccent)
                                    .frame(width: 24, height: 24)
                                    .background(HandworkStyle.softAccent, in: HandworkStyle.shape(HandworkStyle.Radius.small))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: device.name)
                                        .font(HandworkStyle.rowTitle)
                                        .foregroundStyle(HandworkStyle.textPrimary)
                                        .lineLimit(1)
                                    Text("最近连接 \(relativeTime(device.lastSeenAt))")
                                        .font(HandworkStyle.micro)
                                        .foregroundStyle(HandworkStyle.textSecondary)
                                }
                                Spacer(minLength: 4)
                                Button {
                                    model.removeTrustedDevice(device)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                .buttonStyle(HandworkGhostIconButtonStyle())
                                .controlSize(.mini)
                                .accessibilityLabel("移除\(device.name)")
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
            HandworkCard(padding: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    HandworkSectionHeader(
                        title: "最近接收",
                        count: model.records.isEmpty ? nil : model.records.count,
                        subtitle: "文件直接保存至 \(model.saveDirectoryDisplay)"
                    ) {
                        if !model.records.isEmpty {
                            Button("清空记录") { model.clearRecords() }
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
                            title: "还没有收到文件",
                            detail: "手机传来的文件会自动保存到下载目录；在访达右键文件选「快传到手机」也可直接传给手机。"
                        )
                        .padding(.vertical, 28)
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
    }

    private var outgoingCard: some View {
        let hasDelivered = model.outgoingTransfers.contains { $0.status == .delivered }
        return HandworkCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HandworkSectionHeader(
                    title: "发往手机",
                    count: model.outgoingTransfers.count,
                    subtitle: model.activePhoneName.map { "已连接 \($0)，自动发送中" } ?? "手机连接本机后将自动接收"
                ) {
                    if hasDelivered {
                        Button("清空已送达") { model.clearDeliveredOutgoing() }
                            .buttonStyle(HandworkSecondaryButtonStyle())
                            .controlSize(.mini)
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
                    Text(verbatim: outgoingSubtitle(item))
                        .font(HandworkStyle.micro)
                        .foregroundStyle(item.status == .delivered ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                }

                Spacer(minLength: 6)

                Button { model.removeOutgoingItem(item) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(HandworkGhostIconButtonStyle())
                .controlSize(.mini)
                .accessibilityLabel("移除\(item.fileName)")
            }
            if item.status == .sending {
                ProgressView(value: item.progress)
                    .tint(HandworkStyle.accent)
            }
        }
        .padding(.vertical, 8)
    }

    private func outgoingSubtitle(_ item: OutgoingTransferItem) -> String {
        switch item.status {
        case .waiting:
            return "等待手机接收 · \(TransferFormatter.byteCount(item.size))"
        case .sending:
            return "发送中 · \(TransferFormatter.byteCount(item.sentBytes)) / \(TransferFormatter.byteCount(item.size))"
        case .delivered:
            return "已送达 \(item.deliveredTo ?? "手机") · \(TransferFormatter.byteCount(item.size))"
        case .failed:
            return "发送未完成 · \(TransferFormatter.byteCount(item.size))"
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
                Text("来自 \(task.senderName)")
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
                HStack(spacing: 6) {
                    Text(verbatim: TransferFormatter.byteCount(record.size))
                    Text("·")
                    Text(verbatim: record.senderName)
                    Text("·")
                    Text(relativeTime(record.receivedAt))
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
        model.updatePasscode(passcodeDraft)
        if model.errorMessage.isEmpty {
            editingPasscode = false
        }
    }

    private func commitDeviceName() {
        model.updateDeviceName(deviceNameDraft)
        editingDeviceName = false
    }

    private func relativeTime(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
