import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/transfer_models.dart';
import 'native_bridge.dart';

/// 局域网 UDP 设备发现服务：同时监听电脑端定时广播并主动发送嗅探包触发极速响应。
class DiscoveryService {
  DiscoveryService({this.udpPort = TransferProtocol.discoveryUdpPort});

  final int udpPort;
  final Map<String, DiscoveredComputer> _devices = {};
  final StreamController<List<DiscoveredComputer>> _controller =
      StreamController<List<DiscoveredComputer>>.broadcast();

  RawDatagramSocket? _listenSocket;
  RawDatagramSocket? _probeSocket;
  Timer? _probeTimer;
  Timer? _pruneTimer;
  bool _running = false;

  Stream<List<DiscoveredComputer>> get devicesStream => _controller.stream;

  List<DiscoveredComputer> get currentDevices {
    final list = _devices.values.toList();
    list.sort((a, b) => a.deviceName.compareTo(b.deviceName));
    return list;
  }

  /// 启动局域网 UDP 监听与周期探测。
  Future<void> start() async {
    if (_running) return;
    _running = true;
    await NativeBridge.instance.acquireMulticastLock();

    // 绑定公共发现端口以被动接收电脑端定时广播。
    try {
      _listenSocket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        udpPort,
        reuseAddress: true,
        reusePort: !Platform.isAndroid,
      );
      _listenSocket!.broadcastEnabled = true;
      _listenSocket!.listen(_onListenEvent);
    } catch (_) {
      // 若系统不允许复用端口，仍可通过主动探测套接字单播接收电脑回复。
      _listenSocket = null;
    }

    // 绑定临时端口用于发送主动嗅探包并接收电脑端的立即单播回复。
    try {
      _probeSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      _probeSocket!.broadcastEnabled = true;
      _probeSocket!.listen(_onProbeEvent);
    } catch (_) {
      _probeSocket = null;
    }

    await sendProbeNow();

    _probeTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      sendProbeNow();
    });

    _pruneTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      _pruneStaleDevices();
    });
  }

  /// 立即向当前局域网所有活跃子网发送一次 UDP 嗅探包。
  Future<void> sendProbeNow() async {
    final socket = _probeSocket ?? _listenSocket;
    if (socket == null) return;
    final payload = utf8.encode(jsonEncode({
      'type': TransferProtocol.probeType,
      'v': TransferProtocol.version,
    }));

    final targets = await _collectBroadcastTargets();
    for (final target in targets) {
      try {
        socket.send(payload, target, udpPort);
      } catch (_) {}
    }
  }

  /// 停止发现服务并释放网络资源。
  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    _probeTimer?.cancel();
    _probeTimer = null;
    _pruneTimer?.cancel();
    _pruneTimer = null;
    _listenSocket?.close();
    _listenSocket = null;
    _probeSocket?.close();
    _probeSocket = null;
    await NativeBridge.instance.releaseMulticastLock();
  }

  void dispose() {
    stop();
    _controller.close();
  }

  void _onListenEvent(RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    _drainSocket(_listenSocket);
  }

  void _onProbeEvent(RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    _drainSocket(_probeSocket);
  }

  void _drainSocket(RawDatagramSocket? socket) {
    if (socket == null) return;
    while (true) {
      final datagram = socket.receive();
      if (datagram == null) break;
      try {
        final text = utf8.decode(datagram.data, allowMalformed: true);
        final decoded = jsonDecode(text);
        if (decoded is! Map<String, dynamic>) continue;
        final computer = DiscoveredComputer.fromPacket(decoded, datagram.address.address);
        if (computer == null) continue;
        _devices[computer.deviceId] = computer;
        _emit();
      } catch (_) {}
    }
  }

  void _pruneStaleDevices() {
    final now = DateTime.now();
    final before = _devices.length;
    _devices.removeWhere((_, item) => now.difference(item.lastSeenAt).inSeconds > 9);
    if (_devices.length != before) {
      _emit();
    }
  }

  void _emit() {
    if (!_controller.isClosed) {
      _controller.add(currentDevices);
    }
  }

  /// 收集全局广播地址和各活跃 Wi-Fi / 局域网接口的 /24 定向广播地址。
  Future<List<InternetAddress>> _collectBroadcastTargets() async {
    final unique = <String>{'255.255.255.255'};
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final parts = addr.address.split('.');
          if (parts.length == 4 && parts[0] != '127' && parts[0] != '169') {
            unique.add('${parts[0]}.${parts[1]}.${parts[2]}.255');
          }
        }
      }
    } catch (_) {}
    return unique.map(InternetAddress.new).toList();
  }
}
