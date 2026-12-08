import 'dart:async';

import 'package:flutter/material.dart';

import '../models/transfer_models.dart';
import '../services/discovery_service.dart';
import '../services/storage_service.dart';
import '../services/transfer_client.dart';
import 'scanner_page.dart';

/// 二级页面：集中提供扫码连接、手动输入地址与局域网 UDP 嗅探发现。
/// 配对成功后直接返回 [SavedComputer]，由首页接管保存并跳转至传输页。
class ConnectDevicePage extends StatefulWidget {
  const ConnectDevicePage({
    super.key,
    required this.discovery,
    required this.client,
    required this.storage,
    required this.clientId,
    required this.clientName,
    required this.onClientNameChanged,
  });

  final DiscoveryService discovery;
  final TransferClient client;
  final StorageService storage;
  final String clientId;
  final String clientName;
  final ValueChanged<String> onClientNameChanged;

  @override
  State<ConnectDevicePage> createState() => _ConnectDevicePageState();
}

class _ConnectDevicePageState extends State<ConnectDevicePage> {
  List<DiscoveredComputer> _devices = [];
  StreamSubscription<List<DiscoveredComputer>>? _sub;
  late String _clientName;
  bool _busy = false;
  String? _busyText;

  @override
  void initState() {
    super.initState();
    _clientName = widget.clientName;
    _devices = widget.discovery.currentDevices;
    _sub = widget.discovery.devicesStream.listen((list) {
      if (mounted) setState(() => _devices = list);
    });
    widget.discovery.sendProbeNow();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _scanQr() async {
    final payload = await Navigator.of(context).push<QrPairPayload>(
      MaterialPageRoute(builder: (_) => const ScannerPage()),
    );
    if (payload == null || !mounted) return;

    await _runBusy('正在连接 ${payload.deviceName}…', () async {
      final paired = await widget.client.pairWithQr(
        payload: payload,
        clientId: widget.clientId,
        clientName: _clientName,
      );
      await widget.storage.upsertSavedComputer(paired);
      if (mounted) Navigator.of(context).pop(paired);
    });
  }

  Future<void> _manualConnect() async {
    final controller = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('输入电脑地址'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            hintText: '192.168.1.105:52310',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(controller.text), child: const Text('下一步')),
        ],
      ),
    );
    if (raw == null || raw.trim().isEmpty || !mounted) return;

    final cleaned = raw.trim().replaceFirst(RegExp(r'^https?://'), '');
    final parts = cleaned.split(':');
    final host = parts.first.trim();
    final port = parts.length > 1
        ? (int.tryParse(parts[1].trim()) ?? TransferProtocol.defaultHttpPort)
        : TransferProtocol.defaultHttpPort;
    if (host.isEmpty) {
      _toast('请输入有效的 IP 地址');
      return;
    }

    ComputerPublicInfo? info;
    await _runBusy('正在连接 $host:$port…', () async {
      info = await widget.client.fetchInfo(host, port);
    });
    if (info == null || !mounted) return;

    await _pairByPasscode(
      deviceName: info!.deviceName,
      hosts: [host],
      port: port,
      requiresPasscode: info!.requiresPasscode,
    );
  }

  Future<void> _connectDiscovered(DiscoveredComputer device) async {
    await _pairByPasscode(
      deviceName: device.deviceName,
      hosts: device.hosts,
      port: device.port,
      requiresPasscode: device.requiresPasscode,
    );
  }

  Future<void> _pairByPasscode({
    required String deviceName,
    required List<String> hosts,
    required int port,
    required bool requiresPasscode,
  }) async {
    String? passcode;
    if (requiresPasscode) {
      final controller = TextEditingController();
      passcode = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(deviceName),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: '输入电脑端连接密码',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (v) => Navigator.of(ctx).pop(v),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(controller.text), child: const Text('连接')),
          ],
        ),
      );
      if (passcode == null || !mounted) return;
    }

    await _runBusy('正在配对 $deviceName…', () async {
      final paired = await widget.client.pairWithPasscode(
        hosts: hosts,
        port: port,
        passcode: passcode,
        clientId: widget.clientId,
        clientName: _clientName,
      );
      await widget.storage.upsertSavedComputer(paired);
      if (mounted) Navigator.of(context).pop(paired);
    });
  }

  Future<void> _editPhoneName() async {
    final controller = TextEditingController(text: _clientName);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('本机名称'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '显示在电脑端的手机名称',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(controller.text), child: const Text('保存')),
        ],
      ),
    );
    if (updated == null || updated.trim().isEmpty) return;
    final trimmed = updated.trim();
    await widget.storage.setClientName(trimmed);
    widget.onClientNameChanged(trimmed);
    if (mounted) setState(() => _clientName = trimmed);
  }

  Future<void> _runBusy(String text, Future<void> Function() task) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyText = text;
    });
    try {
      await task();
    } catch (e) {
      _toast(e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyText = null;
        });
      }
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('连接设备'),
        actions: [
          IconButton(
            tooltip: '本机名称',
            icon: const Icon(Icons.edit_outlined, size: 20),
            onPressed: _editPhoneName,
          ),
        ],
      ),
      body: Stack(
        children: [
          RefreshIndicator(
            onRefresh: () async {
              await widget.discovery.sendProbeNow();
              await Future<void>.delayed(const Duration(milliseconds: 450));
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _busy ? null : _scanQr,
                        icon: const Icon(Icons.qr_code_scanner_rounded, size: 20),
                        label: const Text('扫码连接'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : _manualConnect,
                        icon: const Icon(Icons.lan_outlined, size: 19),
                        label: const Text('输入地址'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Text(
                      '附近设备',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => widget.discovery.sendProbeNow(),
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                      child: const Text('刷新'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_devices.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 36),
                      child: Column(
                        children: [
                          Icon(Icons.radar_rounded, size: 28, color: colors.onSurfaceVariant),
                          const SizedBox(height: 10),
                          Text(
                            '正在搜索同一局域网下的电脑…',
                            style: TextStyle(fontSize: 13.5, color: colors.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  ..._devices.map((device) => Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Card(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () => _connectDiscovered(device),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                              child: Row(
                                children: [
                                  Icon(Icons.laptop_mac_rounded, color: colors.primary, size: 22),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          device.deviceName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          device.host,
                                          style: TextStyle(fontSize: 12.5, color: colors.onSurfaceVariant),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Icon(
                                    device.requiresPasscode
                                        ? Icons.lock_outline_rounded
                                        : Icons.chevron_right_rounded,
                                    size: 18,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      )),
              ],
            ),
          ),
          if (_busy)
            Container(
              color: Colors.black.withValues(alpha: 0.28),
              child: Center(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(strokeWidth: 2.5),
                        const SizedBox(height: 12),
                        Text(_busyText ?? '连接中…', style: const TextStyle(fontSize: 14)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
