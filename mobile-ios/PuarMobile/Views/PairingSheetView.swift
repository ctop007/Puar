import AVFoundation
import SwiftUI
import UIKit
import PuarShared

/// 跨端首次配对与同网自动连接管理面板。
struct PairingSheetView: View {
    @Bindable var viewModel: PuarMobileViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var showCameraScanner = false
    @State private var selectedDiscovered: DiscoveredComputer?
    @State private var passcodeInput = ""
    @State private var manualAddress = ""
    @State private var manualPasscode = ""
    @State private var qrLinkInput = ""
    @State private var phoneName = ""
    @State private var isBusy = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    currentConnectionCard

                    if showCameraScanner {
                        HandworkCard {
                            HStack {
                                Text("对准电脑端 Puar 快传二维码")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(HandworkTheme.inkPrimary)
                                Spacer()
                                Button("收起相机") { showCameraScanner = false }
                                    .font(.system(size: 13))
                            }
                            .padding(.bottom, 8)

                            QRCodeCameraScannerRepresentable { scanned in
                                guard !isBusy else { return }
                                isBusy = true
                                errorMessage = nil
                                Task {
                                    let res = await viewModel.pairWithQRText(scanned)
                                    isBusy = false
                                    switch res {
                                    case .success:
                                        showCameraScanner = false
                                        dismiss()
                                    case let .failure(err):
                                        errorMessage = err.localizedDescription
                                    }
                                }
                            }
                            .frame(height: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    } else {
                        Button {
                            errorMessage = nil
                            showCameraScanner = true
                        } label: {
                            HStack {
                                Image(systemName: "qrcode.viewfinder")
                                Text("扫描电脑端二维码一键永久绑定")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(HandworkTheme.pineAccent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .foregroundStyle(Color.white)
                        }
                        .buttonStyle(.plain)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 12.5))
                            .foregroundStyle(HandworkTheme.dangerRed)
                    }

                    nearbyComputersCard
                    manualConnectCard
                    phoneNameCard
                }
                .padding(16)
            }
            .background(HandworkTheme.canvasBackground)
            .navigationTitle("跨端互联与自动重连")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        viewModel.triggerImmediateReconnect()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                phoneName = viewModel.currentPhoneName
                viewModel.triggerImmediateReconnect()
            }
        }
    }

    @ViewBuilder
    private var currentConnectionCard: some View {
        switch viewModel.connectionState {
        case let .connected(comp, host, port):
            HandworkCard(background: HandworkTheme.pineSoft) {
                HandworkBadge(text: "已自动连接 · 免密信任生效中", background: HandworkTheme.pineAccent, foreground: .white)
                Text(comp.deviceName)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(HandworkTheme.inkPrimary)
                    .padding(.top, 6)
                Text("局域网地址 \(host):\(port) · 电脑保存目录 \(comp.saveDirName)")
                    .font(.system(size: 12))
                    .foregroundStyle(HandworkTheme.inkSecondary)
                    .padding(.top, 2)

                HStack(spacing: 12) {
                    Button("暂停自动连接") {
                        viewModel.setConnectionPaused(true)
                    }
                    .font(.system(size: 13, weight: .medium))

                    Button("解除绑定", role: .destructive) {
                        viewModel.unbindPairedComputer()
                    }
                    .font(.system(size: 13, weight: .medium))
                }
                .padding(.top, 10)
            }

        case let .searching(paired, msg):
            HandworkCard {
                Text("已记住受信任电脑：\(paired.deviceName)")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(HandworkTheme.inkPrimary)
                Text(msg)
                    .font(.system(size: 12.5))
                    .foregroundStyle(HandworkTheme.inkSecondary)
                    .padding(.top, 2)
                HStack(spacing: 14) {
                    Button("立即重连") { viewModel.triggerImmediateReconnect() }
                    Button("解除绑定", role: .destructive) { viewModel.unbindPairedComputer() }
                }
                .font(.system(size: 13, weight: .medium))
                .padding(.top, 8)
            }

        case let .verifying(paired, host):
            HandworkCard {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在与 \(paired.deviceName) (\(host)) 免密握手验证…")
                        .font(.system(size: 13.5))
                }
            }

        case let .authRevoked(prev, reason):
            HandworkCard {
                Text("电脑端已移除此手机信任：\(prev.deviceName)")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(HandworkTheme.dangerRed)
                Text(reason)
                    .font(.system(size: 12.5))
                    .foregroundStyle(HandworkTheme.inkSecondary)
                    .padding(.top, 2)
                Button("清除失效凭证并重新配对") {
                    viewModel.unbindPairedComputer()
                }
                .font(.system(size: 13, weight: .medium))
                .padding(.top, 8)
            }

        case .paused:
            HandworkCard {
                Text("跨端同网自动连接已暂停")
                    .font(.system(size: 15, weight: .semibold))
                Button("恢复同网自动连接") {
                    viewModel.setConnectionPaused(false)
                }
                .font(.system(size: 13.5, weight: .semibold))
                .padding(.top, 6)
            }

        case .unpaired:
            HandworkCard {
                Text("一次授权，永久同网无感自动连接")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(HandworkTheme.inkPrimary)
                Text("首次扫码或输入 6 位密码绑定后，凭证将加密保存在 iOS Keychain。此后同一 Wi-Fi 下自动发现并同步笔记与剪贴板。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(HandworkTheme.inkSecondary)
                    .padding(.top, 4)
            }
        }
    }

    private var nearbyComputersCard: some View {
        HandworkCard {
            HStack {
                Text("附近在线的 Mac 电脑")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(HandworkTheme.inkPrimary)
                Spacer()
                HandworkBadge(text: "UDP 52311 + Bonjour")
            }
            .padding(.bottom, 10)

            if viewModel.discoveredComputers.isEmpty {
                Text("正在嗅探同一局域网在线的 Mac… 请确认电脑已开启 Puar「局域网快传」。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(HandworkTheme.inkSecondary)
            } else {
                VStack(spacing: 10) {
                    ForEach(viewModel.discoveredComputers) { comp in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: "desktopcomputer")
                                    .foregroundStyle(HandworkTheme.pineAccent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(comp.deviceName)
                                        .font(.system(size: 14.5, weight: .medium))
                                        .foregroundStyle(HandworkTheme.inkPrimary)
                                    Text("\(comp.host):\(comp.port)" + (comp.requiresPasscode ? " · 需 6 位密码" : " · 开放连接"))
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(HandworkTheme.inkSecondary)
                                }
                                Spacer()
                                Button("配对") {
                                    if comp.requiresPasscode {
                                        selectedDiscovered = comp
                                        passcodeInput = ""
                                    } else {
                                        submitPasscodePair(comp: comp, code: nil)
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(HandworkTheme.pineAccent)
                                .controlSize(.small)
                            }

                            if selectedDiscovered?.deviceId == comp.deviceId {
                                HStack(spacing: 8) {
                                    TextField("输入电脑端 6 位连接密码", text: $passcodeInput)
                                        .keyboardType(.numberPad)
                                        .textFieldStyle(.roundedBorder)
                                    Button("确认") {
                                        submitPasscodePair(comp: comp, code: passcodeInput)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(HandworkTheme.pineAccent)
                                    .disabled(passcodeInput.count < 4 || isBusy)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var manualConnectCard: some View {
        HandworkCard {
            Text("手动输入电脑 IP 或配对链接")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(HandworkTheme.inkPrimary)
                .padding(.bottom, 8)

            VStack(spacing: 8) {
                TextField("电脑 IP 地址（例如 192.168.1.10:52310）", text: $manualAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)

                HStack(spacing: 8) {
                    SecureField("6 位连接密码（未设可留空）", text: $manualPasscode)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                    Button("连接") {
                        isBusy = true
                        errorMessage = nil
                        Task {
                            let res = await viewModel.pairWithManualInput(addressText: manualAddress, passcode: manualPasscode)
                            isBusy = false
                            switch res {
                            case .success: dismiss()
                            case let .failure(err): errorMessage = err.localizedDescription
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(HandworkTheme.pineAccent)
                    .disabled(manualAddress.trimmingCharacters(in: .whitespaces).isEmpty || isBusy)
                }

                HStack(spacing: 8) {
                    TextField("或粘贴二维码链接（puardrop:// 或 http://）", text: $qrLinkInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                    Button("识别") {
                        isBusy = true
                        errorMessage = nil
                        Task {
                            let res = await viewModel.pairWithQRText(qrLinkInput)
                            isBusy = false
                            switch res {
                            case .success: dismiss()
                            case let .failure(err): errorMessage = err.localizedDescription
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(qrLinkInput.trimmingCharacters(in: .whitespaces).isEmpty || isBusy)
                }
            }
        }
    }

    private var phoneNameCard: some View {
        HandworkCard {
            Text("本机显示名称")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(HandworkTheme.inkPrimary)
                .padding(.bottom, 6)
            HStack(spacing: 8) {
                TextField("例如 ctop 的 iPhone", text: $phoneName)
                    .textFieldStyle(.roundedBorder)
                Button("保存") {
                    viewModel.updatePhoneDisplayName(phoneName)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func submitPasscodePair(comp: DiscoveredComputer, code: String?) {
        isBusy = true
        errorMessage = nil
        Task {
            let res = await viewModel.pairWithPasscode(
                hosts: comp.hosts,
                port: comp.port,
                passcode: code,
                expectedDeviceId: comp.deviceId
            )
            isBusy = false
            switch res {
            case .success: dismiss()
            case let .failure(err): errorMessage = err.localizedDescription
            }
        }
    }
}

/// 基于 `AVCaptureSession` 的原生二维码实时扫描视图（在无摄像头的模拟器环境自动提示粘贴链接或使用密码连接）。
private struct QRCodeCameraScannerRepresentable: UIViewControllerRepresentable {
    let onDetected: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerHostViewController {
        let vc = ScannerHostViewController()
        vc.onDetected = onDetected
        return vc
    }

    func updateUIViewController(_ uiViewController: ScannerHostViewController, context: Context) {}

    final class ScannerHostViewController: UIViewController {
        var onDetected: ((String) -> Void)?
        private let captureSession = AVCaptureSession()
        private var previewLayer: AVCaptureVideoPreviewLayer?
        private var metadataProxy: MetadataOutputProxy?
        private var didEmit = false

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = UIColor(white: 0.1, alpha: 1)
            configureCamera()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            previewLayer?.frame = view.bounds
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            if captureSession.isRunning {
                captureSession.stopRunning()
            }
        }

        private func configureCamera() {
            guard let videoDevice = AVCaptureDevice.default(for: .video),
                  let videoInput = try? AVCaptureDeviceInput(device: videoDevice),
                  captureSession.canAddInput(videoInput) else {
                showFallbackLabel("当前设备（如模拟器）无可用摄像头，请在下方选择附近 Mac 或粘贴二维码链接配对")
                return
            }
            captureSession.addInput(videoInput)

            let metadataOutput = AVCaptureMetadataOutput()
            guard captureSession.canAddOutput(metadataOutput) else {
                showFallbackLabel("无法初始化二维码识别器")
                return
            }
            captureSession.addOutput(metadataOutput)

            let proxy = MetadataOutputProxy { [weak self] code in
                Task { @MainActor [weak self] in
                    self?.handleDetectedCode(code)
                }
            }
            self.metadataProxy = proxy
            metadataOutput.setMetadataObjectsDelegate(proxy, queue: .main)
            if metadataOutput.availableMetadataObjectTypes.contains(.qr) {
                metadataOutput.metadataObjectTypes = [.qr]
            }

            let layer = AVCaptureVideoPreviewLayer(session: captureSession)
            layer.videoGravity = .resizeAspectFill
            layer.frame = view.bounds
            view.layer.addSublayer(layer)
            previewLayer = layer

            let runner = UncheckedSessionBox(session: captureSession)
            DispatchQueue.global(qos: .userInitiated).async {
                runner.session.startRunning()
            }
        }

        private func handleDetectedCode(_ value: String) {
            guard !didEmit, QrPairPayload.tryParse(value) != nil else { return }
            didEmit = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            captureSession.stopRunning()
            onDetected?(value)
        }

        private func showFallbackLabel(_ text: String) {
            let label = UILabel()
            label.text = text
            label.textColor = .lightGray
            label.font = .systemFont(ofSize: 13)
            label.numberOfLines = 0
            label.textAlignment = .center
            label.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
                label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
                label.centerYAnchor.constraint(equalTo: view.centerYAnchor)
            ])
        }
    }

    private struct UncheckedSessionBox: @unchecked Sendable {
        let session: AVCaptureSession
    }

    private final class MetadataOutputProxy: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        private let onStringValue: @Sendable (String) -> Void

        init(onStringValue: @escaping @Sendable (String) -> Void) {
            self.onStringValue = onStringValue
        }

        func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                  let value = readable.stringValue else {
                return
            }
            onStringValue(value)
        }
    }
}
