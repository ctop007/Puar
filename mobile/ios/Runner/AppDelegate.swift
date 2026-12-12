import Flutter
import Network
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let discovery = NearbyPuarComputers()
    let discoveryChannel = FlutterMethodChannel(
      name: "com.tiwei.puarDrop/discovery",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    discoveryChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "nearby": result(discovery.nearby())
      case "stop":
        discovery.stop()
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
    let channel = FlutterMethodChannel(
      name: "com.tiwei.puarDrop/native",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      if call.method == "openAppSettings" {
        guard let url = URL(string: UIApplication.openSettingsURLString) else {
          result(false)
          return
        }
        UIApplication.shared.open(url, options: [:]) { result($0) }
        return
      }
      if call.method == "getAppVersion" {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        result(["versionName": version, "versionCode": Int(build) ?? 0])
        return
      }
      guard call.method == "saveToDownloads" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let arguments = call.arguments as? [String: String],
            let source = arguments["sourcePath"], let name = arguments["fileName"] else {
        result(FlutterError(code: "INVALID_ARGS", message: "缺少文件名或路径", details: nil))
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        do {
          let saved = try Self.saveToDocuments(source: source, name: name)
          DispatchQueue.main.async {
            result(saved == name ? "「文件」中的 Puar 快传" : "「文件」中的 Puar 快传 / " + saved)
          }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "SAVE_FAILED", message: "无法保存到「文件」，请检查存储空间", details: nil))
          }
        }
      }
    }
  }

  /// 只在系统「文件」可见的文稿目录完成移动后签收。重名时保留所有副本。
  private static func saveToDocuments(source: String, name: String) throws -> String {
    let manager = FileManager.default
    let directory = try manager.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    let file = URL(fileURLWithPath: source)
    let safeName = (name as NSString).lastPathComponent.replacingOccurrences(of: ":", with: "_")
    guard !safeName.isEmpty, ![".", "..", "/"].contains(safeName) else { throw CocoaError(.fileWriteInvalidFileName) }
    let base = (safeName as NSString).deletingPathExtension
    let ext = (safeName as NSString).pathExtension
    let suffix = ext.isEmpty ? "" : "." + ext
    var index = 1
    while true {
      let next = index == 1 ? safeName : "\(base) (\(index))\(suffix)"
      do {
        try manager.moveItem(at: file, to: directory.appendingPathComponent(next))
        return next
      } catch let error as CocoaError where error.code == .fileWriteFileExists {
        index += 1
      }
    }
  }
}

/// 只读取 Puar 主动公布的局域网服务，不连接其他网页服务。配对前由客户端再核实设备标识。
private final class NearbyPuarComputers {
  private var browser: NWBrowser?
  private var computers: [[String: Any]] = []

  func nearby() -> [[String: Any]] {
    if browser == nil {
      let next = NWBrowser(for: .bonjourWithTXTRecord(type: "_http._tcp", domain: "local."), using: .tcp)
      browser = next
      next.browseResultsChangedHandler = { [weak self, weak next] results, _ in
        guard let self, let next, self.browser === next else { return }
        self.computers = results.compactMap { entry in
          guard case .bonjour(let record) = entry.metadata else { return nil }
          let fields = record.dictionary
          guard fields["type"] == "puar_drop_announce", fields["v"] == "1",
                let id = fields["id"], !id.isEmpty, let name = fields["name"],
                let port = Int(fields["port"] ?? ""), (1...65535).contains(port),
                let raw = fields["hosts"] else { return nil }
          let addresses = raw.split(separator: ",").prefix(8).compactMap { value -> String? in
            let host = String(value)
            guard IPv4Address(host) != nil, host != "0.0.0.0", !host.hasPrefix("127.") else { return nil }
            return host
          }
          guard !addresses.isEmpty else { return nil }
          return [
            "type": "puar_drop_announce", "deviceId": id, "deviceName": name, "hosts": addresses,
            "port": port, "requiresPasscode": fields["locked"] != "0"
          ]
        }
      }
      next.stateUpdateHandler = { [weak self, weak next] state in
        guard let self, let next, self.browser === next else { return }
        switch state {
        case .failed, .cancelled: self.stop()
        case .waiting: self.computers = []
        default: break
        }
      }
      next.start(queue: .main)
    }
    return computers
  }

  func stop() {
    let active = browser
    browser = nil
    computers = []
    active?.cancel()
  }

  deinit { browser?.cancel() }
}
