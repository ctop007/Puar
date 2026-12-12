import 'dart:async';

import 'package:flutter/material.dart';

import '../models/transfer_models.dart';
import '../services/discovery_service.dart';
import '../services/storage_service.dart';
import '../services/transfer_client.dart';
import 'scanner_page.dart';

/// 初次配对和重新授权都留在选中的电脑上。密码不对时只等用户重新输入，不重发旧密码。
Future<void> pairWithPrompt(
  BuildContext context, {
  required String deviceName,
  required bool requiresPasscode,
  required Future<void> Function(String?) submit,
}) async {
  String? error;
  while (true) {
    if (!context.mounted) return;
    String? code;
    if (requiresPasscode || error != null) {
      code = await _showPairPasscodeDialog(context, deviceName, error);
      if (code == null || !context.mounted) return;
    }
    try {
      await submit(code);
      return;
    } on TransferClientException catch (failure) {
      if (failure.statusCode != 401) rethrow;
      error = failure.message;
    }
  }
}

Future<String?> _showPairPasscodeDialog(BuildContext context, String deviceName, String? error) {
  String input = '';
  bool hidden = true;
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (context, update) {
        final valid = input.trim().isNotEmpty;
        void submit() {
          if (valid) Navigator.of(ctx).pop(input.trim());
        }

        return AlertDialog(
          scrollable: true,
          title: Text(deviceName, maxLines: 2, overflow: TextOverflow.ellipsis),
          content: TextField(
            autofocus: true,
            obscureText: hidden,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: '连接密码',
              errorText: error,
              errorMaxLines: 2,
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: hidden ? '显示密码' : '隐藏密码',
                onPressed: () => update(() => hidden = !hidden),
                icon: Icon(hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20),
              ),
            ),
            onChanged: (v) => update(() {
              input = v;
              error = null;
            }),
            onSubmitted: (_) => submit(),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
            FilledButton(onPressed: valid ? submit : null, child: const Text('连接')),
          ],
        );
      },
    ),
  );
}

/// 两个入口共用同一编辑框，保存失败时保留输入供重试。
Future<String?> editPhoneName(BuildContext context, String current, StorageService storage) {
  var input = current;
  var saving = false;
  String? error;
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (context, update) {
        final valid = !saving && input.trim().isNotEmpty && input.trim() != current;
        Future<void> save() async {
          if (!valid || saving) return;
          final value = input.trim();
          update(() => saving = true);
          try {
            await storage.setClientName(value);
            if (ctx.mounted && ModalRoute.of(ctx)?.isCurrent == true) Navigator.of(ctx).pop(value);
          } catch (_) {
            if (!context.mounted) return;
            update(() {
              saving = false;
              error = '名称保存失败，请重试';
            });
          }
        }

        return PopScope<String>(
          canPop: !saving,
          child: AlertDialog(
            title: const Text('本机名称'),
            scrollable: true,
            content: TextFormField(
              initialValue: current,
              readOnly: saving,
              maxLength: 40,
              autofocus: true,
              textInputAction: TextInputAction.done,
              onChanged: (value) => update(() {
                input = value;
                error = null;
              }),
              decoration: InputDecoration(
                hintText: '显示在电脑端的手机名称',
                errorText: error,
                errorMaxLines: 2,
                border: const OutlineInputBorder(),
              ),
              onFieldSubmitted: (_) => save(),
            ),
            actions: [
              TextButton(onPressed: saving ? null : () => Navigator.of(ctx).pop(), child: const Text('取消')),
              FilledButton(onPressed: valid ? save : null, child: Text(saving ? '保存中…' : '保存')),
            ],
          ),
        );
      },
    ),
  );
}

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
  TransferCancellation? _attempt;
  bool get _busy => _attempt != null;
  Timer? _searchTimer;
  bool _searchExpired = false;
  String? _busyText;
  String _manualAddress = '';

  @override
  void initState() {
    super.initState();
    _clientName = widget.clientName;
    _devices = widget.discovery.currentDevices;
    _sub = widget.discovery.devicesStream.listen((list) {
      if (!mounted) return;
      final lostLastDevice = _devices.isNotEmpty && list.isEmpty;
      setState(() => _devices = list);
      if (lostLastDevice) _startSearchTimeout();
    });
    _refreshNearby();
  }

  void _startSearchTimeout() {
    _searchTimer?.cancel();
    _searchExpired = false;
    if (_devices.isNotEmpty) return;
    _searchTimer = Timer(const Duration(seconds: 7), () {
      if (mounted && _devices.isEmpty) setState(() => _searchExpired = true);
    });
  }

  Future<void> _refreshNearby() async {
    if (_searchExpired) setState(() => _searchExpired = false);
    _startSearchTimeout();
    await widget.discovery.sendProbeNow();
  }

  @override
  void dispose() {
    _attempt?.cancel();
    _searchTimer?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _scanQr() async {
    final result = await Navigator.of(context)
        .push<ScanResult>(MaterialPageRoute(builder: (_) => const ScannerPage()));
    if (result == null || !mounted) return;
    final payload = result.payload;
    if (payload == null) {
      await _manualConnect();
      return;
    }

    await _runBusy('正在连接 ${payload.deviceName}…', (attempt) async {
      final paired = await widget.client.pairWithQr(
        payload: payload,
        clientId: widget.clientId,
        clientName: _clientName,
        cancellation: attempt,
      );
      if (attempt.cancelled || !mounted) return;
      await widget.storage.upsertSavedComputer(paired);
      if (mounted && !attempt.cancelled) Navigator.of(context).pop(paired);
    });
  }

  Future<void> _manualConnect() async {
    String input = _manualAddress;
    String? error;
    final address = await showDialog<ComputerAddress>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, update) {
          void submit() {
            final value = ComputerAddress.tryParse(input);
            if (value == null) {
              update(() => error = '请输入有效的电脑地址和端口');
            } else {
              Navigator.of(ctx).pop(value);
            }
          }

          return AlertDialog(
            scrollable: true,
            title: const Text('输入电脑地址'),
            content: TextFormField(
              initialValue: _manualAddress,
              autofocus: true,
              autocorrect: false,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                hintText: '192.168.1.105:52310',
                errorText: error,
                errorMaxLines: 2,
                border: const OutlineInputBorder(),
              ),
              onChanged: (text) => update(() {
                input = text;
                error = null;
              }),
              onFieldSubmitted: (_) => submit(),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
              FilledButton(onPressed: input.trim().isEmpty ? null : submit, child: const Text('下一步')),
            ],
          );
        },
      ),
    );
    if (address == null || !mounted) return;
    final host = address.host;
    final port = address.port;
    // 只在当前页面保留电脑地址，不存粘贴链接里的临时配对码。
    _manualAddress = host.contains(':') ? '[$host]:$port' : '$host:$port';
    ComputerPublicInfo? info;
    await _runBusy('正在连接 $host:$port…', (attempt) async {
      final reply = await widget.client.fetchInfo(host, port, cancellation: attempt);
      if (!attempt.cancelled) info = reply;
    });
    if (info == null || !mounted) return;

    await _pairByPasscode(
      deviceId: info!.deviceId,
      deviceName: info!.deviceName,
      hosts: [host],
      port: port,
      requiresPasscode: info!.requiresPasscode,
    );
  }

  Future<void> _connectDiscovered(DiscoveredComputer device) async {
    await _pairByPasscode(
      deviceId: device.deviceId,
      deviceName: device.deviceName,
      hosts: device.hosts,
      port: device.port,
      requiresPasscode: device.requiresPasscode,
    );
  }

  Future<void> _pairByPasscode({
    required String deviceId,
    required String deviceName,
    required List<String> hosts,
    required int port,
    required bool requiresPasscode,
  }) async {
    await pairWithPrompt(
      context,
      deviceName: deviceName,
      requiresPasscode: requiresPasscode,
      submit: (passcode) => _runBusy('正在配对 $deviceName…', (attempt) async {
        final paired = await widget.client.pairWithPasscode(
          hosts: hosts,
          port: port,
          passcode: passcode,
          expectedDeviceId: deviceId,
          clientId: widget.clientId,
          clientName: _clientName,
          cancellation: attempt,
        );
        if (attempt.cancelled || !mounted) return;
        await widget.storage.upsertSavedComputer(paired);
        if (mounted && !attempt.cancelled) Navigator.of(context).pop(paired);
      }, promptOnUnauthorized: true),
    );
  }

  Future<void> _editPhoneName() async {
    final updated = await editPhoneName(context, _clientName, widget.storage);
    if (updated == null || !mounted) return;
    widget.onClientNameChanged(updated);
    setState(() => _clientName = updated);
  }

  void _cancelConnection() {
    _attempt?.cancel();
    setState(() => _attempt = null);
  }

  Future<void> _runBusy(
    String text,
    Future<void> Function(TransferCancellation) task, {
    bool promptOnUnauthorized = false,
  }) async {
    if (_busy) return;
    final attempt = TransferCancellation();
    setState(() {
      _attempt = attempt;
      _busyText = text;
    });
    try {
      await task(attempt);
    } catch (e) {
      if (attempt.cancelled || !mounted) return;
      if (promptOnUnauthorized && e is TransferClientException && e.statusCode == 401) rethrow;
      _toast(e is TransferClientException ? e.message : '暂时无法连接，请重试');
    } finally {
      if (mounted && _attempt == attempt) {
        setState(() {
          _attempt = null;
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
            onPressed: _busy ? null : _editPhoneName,
          ),
        ],
      ),
      body: Stack(
        children: [
          RefreshIndicator(
            onRefresh: () async {
              await _refreshNearby();
              await Future<void>.delayed(const Duration(milliseconds: 450));
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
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
                      onPressed: _busy ? null : _refreshNearby,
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
                          Icon(
                            _searchExpired ? Icons.wifi_find_rounded : Icons.radar_rounded,
                            size: 28,
                            color: colors.onSurfaceVariant,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            _searchExpired ? '未发现电脑。请检查同一 Wi-Fi 和本地网络权限，或直接扫码连接。' : '正在查找同一网络里的电脑…',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 13.5, color: colors.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  ..._devices.map(
                    (device) => Padding(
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
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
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
                    ),
                  ),
              ],
            ),
          ),
          if (_busy) ConnectionProgress(text: _busyText ?? '连接中…', onCancel: _cancelConnection),
        ],
      ),
    );
  }
}

/// 返回键和屏幕上的取消按钮只结束本次尝试，保留当前页面和已选择的文件。
class ConnectionProgress extends StatelessWidget {
  const ConnectionProgress({super.key, required this.text, required this.onCancel});

  final String text;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => Positioned.fill(
    child: PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) onCancel();
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ModalBarrier(color: Color(0x47000000), dismissible: false),
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 308),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox.square(
                          dimension: 26,
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        ),
                        const SizedBox(height: 12),
                        Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center),
                        const SizedBox(height: 4),
                        TextButton(onPressed: onCancel, child: const Text('取消连接')),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
