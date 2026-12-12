import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../models/transfer_models.dart';
import '../services/discovery_service.dart';
import '../services/native_bridge.dart';
import '../services/storage_service.dart';
import '../services/transfer_client.dart';
import '../services/update_service.dart';
import 'connect_device_page.dart';
import 'transfer_page.dart';
import 'update_dialog.dart';

class BackgroundTransferSettings extends StatelessWidget {
  const BackgroundTransferSettings({super.key, required this.service});

  final AndroidTransferService service;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) => Card(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SwitchListTile(
              value: service.enabled,
              title: const Text('允许后台传输', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              subtitle: service.running ? const Text('后台服务运行中') : null,
              onChanged: service.setEnabled,
            ),
            if (service.enabled && !service.canNotify) ...[
              const Divider(height: 1),
              ListTile(
                title: Text(
                  service.settingsUnavailable ? '请在系统设置中打开快传通知' : '传输进度通知已关闭',
                  style: const TextStyle(fontSize: 14),
                ),
                trailing: TextButton(
                  onPressed: service.requesting ? null : () => service.requestNotifications(explicit: true),
                  child: const Text('开启'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 展示已配对的电脑，以及后台传输与应用更新设置。
class HomePage extends StatefulWidget {
  const HomePage({super.key, this.createDiscovery = DiscoveryService.new});

  final DiscoveryService Function() createDiscovery;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final StorageService _storage = StorageService();
  late final DiscoveryService _discovery = widget.createDiscovery();
  final TransferClient _client = TransferClient();
  final _updates = MobileUpdateStatus(MobileUpdateService());
  final AndroidTransferService _background = NativeBridge.instance.background;

  String _clientId = '';
  String _clientName = '我的手机';
  String _appVersion = '1.8.0';
  bool _loaded = false;
  bool _backgroundPreference = false;
  String? _backgroundNotice;
  bool _startupFailed = false;

  List<SavedComputer> _saved = [];
  List<DiscoveredComputer> _discovered = [];
  final SharedFileInbox _inbox = SharedFileInbox();
  bool _transferring = false;
  TransferCancellation? _attempt;
  bool get _connecting => _attempt != null;
  String? _connectingName;

  StreamSubscription<List<DiscoveredComputer>>? _discoverySub;
  StreamSubscription<List<PendingUploadFile>>? _sharedSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NativeBridge.instance.ensureInitialized();
    _sharedSub = NativeBridge.instance.sharedFilesStream.listen((files) {
      if (!mounted || files.isEmpty) return;
      _inbox.add(files);
      if (!_transferring) setState(() {});
    });
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    if (_startupFailed) setState(() => _startupFailed = false);
    try {
      _clientId = await _storage.getClientId();
      _clientName = await _storage.getClientName();
      _saved = await _storage.loadSavedComputers();
      if (Platform.isAndroid) _backgroundPreference = await _storage.getForegroundServiceEnabled();
      final includePrerelease = await _storage.getIncludePrerelease();
      final versionInfo = await NativeBridge.instance.getAppVersion();
      if (!mounted) return;
      _appVersion = versionInfo.versionName;
      _updates.includePrerelease = includePrerelease;
      _updates.addListener(_updatesChanged);
    } catch (_) {
      if (mounted) setState(() => _startupFailed = true);
      return;
    }

    if (Platform.isAndroid) {
      await _background.setEnabled(_backgroundPreference);
      if (!mounted) return;
      _background.addListener(_backgroundChanged);
      unawaited(_background.refresh());
    }

    final initialShared = await NativeBridge.instance.takePendingSharedFiles();
    if (!mounted) return;
    _inbox.add(initialShared);

    _discoverySub = _discovery.devicesStream.listen((devices) {
      if (!mounted) return;
      setState(() => _discovered = devices);
    });
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused || _background.running) {
      unawaited(_discovery.start());
    }
    if (!mounted) return;
    setState(() => _loaded = true);

    // 启动后静默检查一次新版本，有新版本时在右上角显示提示红点。
    if (Platform.isAndroid) unawaited(_updates.check(_appVersion, silent: true));
  }

  void _backgroundChanged() {
    if (!mounted) return;
    if (_backgroundPreference != _background.enabled) {
      _backgroundPreference = _background.enabled;
      unawaited(_saveBackgroundPreference(_backgroundPreference));
    }
    if (_backgroundNotice != _background.notice) {
      _backgroundNotice = _background.notice;
      if (_backgroundNotice != null && _transferring) _toast(_backgroundNotice!);
    }
    if (!_background.running && WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused) {
      _discovery.stop();
    }
  }

  Future<void> _saveBackgroundPreference(bool enabled) async {
    try {
      await _storage.setForegroundServiceEnabled(enabled);
    } catch (_) {
      _toast('本次设置已生效，重启后可能需要重新设置');
    }
  }

  void _updatesChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _changeReleaseChannel(bool enabled) async {
    _updates.includePrerelease = enabled;
    try {
      await _storage.setIncludePrerelease(enabled);
    } catch (_) {
      _toast('本次设置已生效，重启后可能需要重新设置');
    }
  }

  Future<void> _checkUpdateFromSettings(BuildContext sheet) async {
    final found = _updates.available ?? await _updates.check(_appVersion);
    if (found == null || !mounted || !sheet.mounted || ModalRoute.of(sheet)?.isCurrent != true) return;
    Navigator.of(sheet).pop();
    await _showUpdateDialog(found);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (Platform.isAndroid) unawaited(_background.refresh());
      _discovery.start();
      _discovery.sendProbeNow();
    } else if (state == AppLifecycleState.paused) {
      // 空闲时释放发现服务持有的组播锁，真实传输期间保留断线重连能力。
      if (!Platform.isAndroid || !_background.running) {
        _discovery.stop();
      }
    }
  }

  @override
  void dispose() {
    _attempt?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _background.removeListener(_backgroundChanged);
    _discoverySub?.cancel();
    _sharedSub?.cancel();
    _inbox.close();
    _inbox.clear();
    _discovery.dispose();
    _updates.dispose();
    super.dispose();
  }

  DiscoveredComputer? _onlineMatch(String deviceId) {
    for (final item in _discovered) {
      if (item.deviceId == deviceId) return item;
    }
    return null;
  }

  /// 进入二级「连接设备」页；配对成功后刷新缓存列表并直接打开传输页。
  Future<void> _openConnectPage() async {
    final paired = await Navigator.of(context).push<SavedComputer>(
      MaterialPageRoute(
        builder: (_) => ConnectDevicePage(
          discovery: _discovery,
          client: _client,
          storage: _storage,
          clientId: _clientId,
          clientName: _clientName,
          onClientNameChanged: (name) => _clientName = name,
        ),
      ),
    );
    if (!mounted) return;
    try {
      final latest = await _storage.loadSavedComputers();
      if (!mounted) return;
      setState(() => _saved = latest);
    } catch (_) {
      _toast('暂时无法刷新设备列表');
    }
    if (paired != null) {
      _openTransfer(paired);
    }
  }

  /// 打开应用设置与版本更新面板。
  Future<void> _openSettingsSheet() async {
    if (Platform.isAndroid) unawaited(_background.refresh());
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        return ListenableBuilder(
          listenable: _updates,
          builder: (context, _) {
            final colors = Theme.of(context).colorScheme;
            return SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 4, 18, 22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            Platform.isAndroid ? '设置与更新' : '快传设置',
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: colors.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'v$_appVersion',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: colors.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    StatefulBuilder(
                      builder: (tile, refresh) => Card(
                        child: ListTile(
                          leading: Icon(Icons.phone_iphone_rounded, color: colors.primary),
                          title: Text(_clientName, maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: const Icon(Icons.edit_outlined, size: 19, semanticLabel: '本机名称'),
                          onTap: () async {
                            final name = await editPhoneName(tile, _clientName, _storage);
                            if (!mounted || name == null) return;
                            _clientName = name;
                            if (tile.mounted) refresh(() {});
                          },
                        ),
                      ),
                    ),
                    if (Platform.isAndroid) const SizedBox(height: 10),
                    if (Platform.isAndroid) BackgroundTransferSettings(service: _background),
                    if (Platform.isAndroid) const SizedBox(height: 10),
                    if (Platform.isAndroid)
                      Card(
                        child: Column(
                          children: [
                            SwitchListTile(
                              value: _updates.includePrerelease,
                              title: const Text(
                                '接收预发布版本',
                                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                              ),
                              onChanged: _updates.checking ? null : _changeReleaseChannel,
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: Icon(
                                _updates.available != null
                                    ? Icons.system_update_rounded
                                    : Icons.refresh_rounded,
                                color: colors.primary,
                              ),
                              title: Text(
                                _updates.available != null
                                    ? '发现新版本 ${_updates.available!.tagName}'
                                    : '检查应用更新',
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                              ),
                              subtitle: _updates.feedback == null
                                  ? null
                                  : Semantics(liveRegion: true, child: Text(_updates.feedback!)),
                              trailing: _updates.checking
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Icon(Icons.chevron_right_rounded),
                              onTap: _updates.checking ? null : () => _checkUpdateFromSettings(ctx),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _showUpdateDialog(MobileReleaseInfo release) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        AndroidUpdateDialog(release: release, updater: _updates.service, bridge: NativeBridge.instance),
  );

  void _cancelConnection() {
    _attempt?.cancel();
    setState(() => _attempt = null);
  }

  /// 优先尝试电脑的最新地址，核对已保存的设备身份后进入传输页。
  Future<void> _connectSaved(SavedComputer saved) async {
    if (_connecting) return;
    final attempt = TransferCancellation();
    final online = _onlineMatch(saved.deviceId);
    final targetName = online?.deviceName ?? saved.deviceName;

    setState(() {
      _attempt = attempt;
      _connectingName = targetName;
    });

    try {
      final updated = await _client.reconnect(saved, online, clientName: _clientName, cancellation: attempt);
      if (attempt.cancelled || !mounted) return;
      final savedDevices = await _storage.upsertSavedComputer(updated);
      if (mounted && !attempt.cancelled) {
        setState(() => _saved = savedDevices);
        _openTransfer(updated);
      }
    } on TransferClientException catch (e) {
      if (attempt.cancelled || !mounted) return;
      if (e.statusCode == 401 && mounted) {
        _toast('电脑端已移除此手机信任，请重新配对');
        await _reauthorizeSaved(saved, online, attempt);
      } else {
        _toast(e.message);
      }
    } catch (e) {
      if (!attempt.cancelled) _toast(e.toString());
    } finally {
      if (mounted && _attempt == attempt) {
        setState(() {
          _attempt = null;
          _connectingName = null;
        });
      }
    }
  }

  Future<void> _reauthorizeSaved(
    SavedComputer saved,
    DiscoveredComputer? online,
    TransferCancellation attempt,
  ) async {
    try {
      await pairWithPrompt(
        context,
        deviceName: online?.deviceName ?? saved.deviceName,
        requiresPasscode: online?.requiresPasscode != false,
        submit: (passcode) async {
          if (attempt.cancelled || !mounted) return;
          final paired = await _client.pairWithPasscode(
            hosts: online != null ? [online.host, ...online.hosts] : [saved.lastHost, ...saved.hosts],
            port: online?.port ?? saved.port,
            passcode: passcode,
            expectedDeviceId: saved.deviceId,
            clientId: _clientId,
            clientName: _clientName,
            cancellation: attempt,
          );
          if (attempt.cancelled || !mounted) return;
          final savedDevices = await _storage.upsertSavedComputer(paired);
          if (mounted && !attempt.cancelled) {
            setState(() => _saved = savedDevices);
            _openTransfer(paired);
          }
        },
      );
    } catch (e) {
      if (!attempt.cancelled) _toast(e is TransferClientException ? e.message : '暂时无法保存配对，请重试');
    }
  }

  Future<void> _confirmRemove(SavedComputer computer) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('移除设备'),
        scrollable: true,
        content: Text('确定从首页移除「${computer.deviceName}」吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('移除')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final remaining = await _storage.removeSavedComputer(computer.deviceId);
      if (mounted) setState(() => _saved = remaining);
    } catch (_) {
      _toast('未能移除设备，请重试');
    }
  }

  Future<void> _openTransfer(SavedComputer computer) async {
    if (_transferring || !mounted) return;
    final stream = _inbox.open();
    setState(() => _transferring = true);
    try {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => TransferPage(
            computer: computer,
            clientName: _clientName,
            transferClient: _client,
            findComputer: _onlineMatch,
            storage: _storage,
            sharedFiles: stream,
          ),
        ),
      );
    } finally {
      _inbox.close();
      if (mounted) setState(() => _transferring = false);
    }
    // 传输中电脑可能更换了 IP 或端口，返回时使用已验证的新地址。
    if (!mounted) return;
    try {
      final latest = await _storage.loadSavedComputers();
      if (mounted && !_transferring) setState(() => _saved = latest);
    } catch (_) {
      // 保留当前列表，后续连接仍会校验实际地址。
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
        leading: _saved.isEmpty
            ? null
            : IconButton(
                tooltip: '连接设备',
                icon: const Icon(Icons.add_rounded, size: 26),
                onPressed: !_loaded || _connecting ? null : _openConnectPage,
              ),
        title: const Text('Puar 快传'),
        actions: [
          IconButton(
            tooltip: Platform.isAndroid ? '设置与更新' : '快传设置',
            onPressed: !_loaded || _connecting ? null : _openSettingsSheet,
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                const Icon(Icons.tune_rounded, size: 22),
                if (_updates.available != null)
                  Positioned(
                    right: -2,
                    top: -2,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: colors.primary, shape: BoxShape.circle),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          if (_startupFailed)
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('暂时无法读取本机设置', textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton.tonal(onPressed: _bootstrap, child: const Text('重试')),
                  ],
                ),
              ),
            )
          else if (!_loaded)
            const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          else if (_saved.isEmpty)
            CustomScrollView(
              slivers: [
                if (_inbox.pending.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: _buildShareNotice(colors),
                    ),
                  ),
                SliverFillRemaining(hasScrollBody: false, child: _buildEmptyState(colors)),
              ],
            )
          else
            RefreshIndicator(
              onRefresh: () async {
                await _discovery.sendProbeNow();
                await Future<void>.delayed(const Duration(milliseconds: 400));
              },
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
                children: [
                  if (_updates.available != null) _buildUpdateBanner(colors),
                  if (_inbox.pending.isNotEmpty) _buildShareNotice(colors),
                  ..._saved.map(
                    (computer) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _buildDeviceCard(computer, _onlineMatch(computer.deviceId), colors),
                    ),
                  ),
                ],
              ),
            ),
          if (_connecting)
            ConnectionProgress(text: '正在连接 ${_connectingName ?? ''}…', onCancel: _cancelConnection),
        ],
      ),
    );
  }

  Widget _buildUpdateBanner(ColorScheme colors) {
    final release = _updates.available!;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        color: colors.primary.withValues(alpha: 0.10),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _showUpdateDialog(release),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(Icons.system_update_rounded, color: colors.primary, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '发现新版本 ${release.tagName}',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: colors.onSurface),
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: colors.primary, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 首页无历史设备时的极简缺省页，点击直接跳转二级「连接设备」页。
  Widget _buildEmptyState(ColorScheme colors) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(Icons.devices_rounded, size: 32, color: colors.primary),
            ),
            const SizedBox(height: 18),
            const Text('连接你的电脑', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(
              '打开 Mac 上的「局域网快传」',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 22),
            FilledButton(onPressed: _openConnectPage, child: const Text('连接设备')),
          ],
        ),
      ),
    );
  }

  Widget _buildShareNotice(ColorScheme colors) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.file_present_rounded, color: colors.primary, size: 21),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _inbox.pending.length == 1
                  ? '待发送 · ${_inbox.pending.first.name}'
                  : '待发送 ${_inbox.pending.length} 个文件',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: colors.onSurface, fontWeight: FontWeight.w500),
            ),
          ),
          IconButton(
            tooltip: '取消分享',
            onPressed: () => setState(_inbox.clear),
            icon: const Icon(Icons.close_rounded, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _buildDeviceCard(SavedComputer computer, DiscoveredComputer? online, ColorScheme colors) {
    final isOnline = online != null;
    final name = online?.deviceName ?? computer.deviceName;
    final host = online?.host ?? computer.lastHost;

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _connectSaved(computer),
        onLongPress: () => _confirmRemove(computer),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: isOnline ? colors.primary.withValues(alpha: 0.13) : colors.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.laptop_mac_rounded,
                  size: 23,
                  color: isOnline ? colors.primary : colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: isOnline ? colors.primary : colors.outlineVariant,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            isOnline ? '在线 · $host' : host,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, color: colors.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              PopupMenuButton<bool>(
                tooltip: '设备选项',
                icon: const Icon(Icons.more_horiz_rounded),
                onSelected: (remove) => remove ? _confirmRemove(computer) : _connectSaved(computer),
                itemBuilder: (_) => [
                  const PopupMenuItem(value: false, child: Text('连接电脑')),
                  PopupMenuItem(
                    value: true,
                    child: Text('移除设备', style: TextStyle(color: colors.error)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
