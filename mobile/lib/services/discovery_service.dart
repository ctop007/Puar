import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../models/transfer_models.dart';
import 'native_bridge.dart';

/// 局域网 UDP 设备发现服务：同时监听电脑端定时广播并主动发送嗅探包触发极速响应。
class DiscoveryService {
  DiscoveryService({this.udpPort = TransferProtocol.discoveryUdpPort});

  static const _bonjour = MethodChannel('com.tiwei.puarDrop/discovery');
  final int udpPort;
  final Map<String, DiscoveredComputer> _devices = {};
  final StreamController<List<DiscoveredComputer>> _controller =
      StreamController<List<DiscoveredComputer>>.broadcast();

  RawDatagramSocket? _listenSocket;
  RawDatagramSocket? _probeSocket;
  Timer? _probeTimer;
  Timer? _pruneTimer;
  bool _running = false;
  int _generation = 0;

  Stream<List<DiscoveredComputer>> get devicesStream => _controller.stream;

  List<DiscoveredComputer> get currentDevices {
    final list = _devices.values.toList();
    list.sort((a, b) => a.deviceName.compareTo(b.deviceName));
    return list;
  }

  /// 启动局域网 UDP 监听与周期探测。
  Future<void> start() async {
    if (_running || _controller.isClosed) return;
    _running = true;
    final current = ++_generation;
    await NativeBridge.instance.acquireMulticastLock();
    if (_generation != current) return;

    // 绑定公共发现端口以被动接收电脑端定时广播。
    try {
      final listening = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        udpPort,
        reuseAddress: true,
        reusePort: !Platform.isAndroid,
      );
      if (_generation != current) {
        listening.close();
        return;
      }
      _listenSocket = listening;
      listening.broadcastEnabled = true;
      listening.listen(_onListenEvent, onError: (Object _) {});
    } catch (_) {
      // 若系统不允许复用端口，仍可通过主动探测套接字单播接收电脑回复。
      if (_generation != current) return;
      _listenSocket?.close();
      _listenSocket = null;
    }

    // 绑定临时端口用于发送主动嗅探包并接收电脑端的立即单播回复。
    try {
      final probe = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      if (_generation != current) {
        probe.close();
        return;
      }
      _probeSocket = probe;
      probe.broadcastEnabled = true;
      probe.listen(_onProbeEvent, onError: (Object _) {});
    } catch (_) {
      if (_generation != current) return;
      _probeSocket?.close();
      _probeSocket = null;
    }

    await sendProbeNow();
    if (_generation != current) return;

    _probeTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      sendProbeNow();
    });

    _pruneTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      _pruneStaleDevices();
    });
  }

  /// 立即向当前局域网所有活跃子网发送一次 UDP 嗅探包。
  Future<void> sendProbeNow() async {
    // iOS 无法广播时也能通过系统 Bonjour 发现同网的电脑。
    if (Platform.isIOS && _running) {
      final current = _generation;
      try {
        final nearby = await _bonjour.invokeMethod<List<dynamic>>('nearby');
        if (!_running || _generation != current) return;
        for (final entry in nearby ?? const []) {
          if (entry is! Map) continue;
          final computer = DiscoveredComputer.fromPacket(Map<String, dynamic>.from(entry), '');
          if (computer != null) _remember(computer);
        }
      } on PlatformException {
        // 拒绝本地网络访问时仍可使用页面上的手动连接入口。
      } on MissingPluginException {
        // 没有原生发现通道的旧版本继续使用 UDP。
      }
    }
    final socket = _probeSocket ?? _listenSocket;
    if (socket == null) return;
    final payload = utf8.encode(
      jsonEncode({'type': TransferProtocol.probeType, 'v': TransferProtocol.version}),
    );

    final targets = await _collectBroadcastTargets();
    if (socket != (_probeSocket ?? _listenSocket)) return;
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
    _generation++;
    _probeTimer?.cancel();
    _probeTimer = null;
    _pruneTimer?.cancel();
    _pruneTimer = null;
    _listenSocket?.close();
    _listenSocket = null;
    _probeSocket?.close();
    _probeSocket = null;
    if (Platform.isIOS) {
      try {
        await _bonjour.invokeMethod<void>('stop');
      } on PlatformException {
        // 页面退出时原生引擎可能已断开。
      } on MissingPluginException {
        // 旧版引擎没有需要停止的服务。
      }
    }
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
      final Datagram? datagram;
      try {
        datagram = socket.receive();
      } on SocketException {
        return;
      }
      if (datagram == null) break;
      try {
        final text = utf8.decode(datagram.data, allowMalformed: true);
        final decoded = jsonDecode(text);
        if (decoded is! Map<String, dynamic>) continue;
        final computer = DiscoveredComputer.fromPacket(decoded, datagram.address.address);
        if (computer == null) continue;
        _remember(computer);
      } catch (_) {}
    }
  }

  void _remember(DiscoveredComputer computer) {
    final old = _devices[computer.deviceId];
    _devices[computer.deviceId] = computer;
    if (old != null &&
        old.deviceName == computer.deviceName &&
        old.port == computer.port &&
        old.requiresPasscode == computer.requiresPasscode &&
        old.hosts.join(',') == computer.hosts.join(',')) {
      return;
    }
    _emit();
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
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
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
