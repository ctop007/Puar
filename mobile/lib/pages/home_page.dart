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

/// 极简首页：展示已连接过的电脑设备，右上角提供前台保活服务与应用内版本升级管理。
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final StorageService _storage = StorageService();
  final DiscoveryService _discovery = DiscoveryService();
  final TransferClient _client = TransferClient();
  final MobileUpdateService _updater = MobileUpdateService();

  String _clientId = '';
  String _clientName = '我的手机';
  String _appVersion = '1.8.0';
  bool _loaded = false;
  bool _foregroundKeepAlive = true;
  bool _includePrerelease = true;
  bool _checkingUpdate = false;
  MobileReleaseInfo? _availableRelease;

  List<SavedComputer> _saved = [];
  List<DiscoveredComputer> _discovered = [];
  List<PendingUploadFile> _pendingSharedFiles = [];
  bool _connecting = false;
  String? _connectingName;

  StreamSubscription<List<DiscoveredComputer>>? _discoverySub;
  StreamSubscription<List<PendingUploadFile>>? _sharedSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NativeBridge.instance.ensureInitialized();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    _clientId = await _storage.getClientId();
    _clientName = await _storage.getClientName();
    _saved = await _storage.loadSavedComputers();
    _foregroundKeepAlive = await _storage.getForegroundServiceEnabled();
    _includePrerelease = await _storage.getIncludePrerelease();
    final versionInfo = await NativeBridge.instance.getAppVersion();
    _appVersion = versionInfo.versionName;

    if (Platform.isAndroid && _foregroundKeepAlive) {
      await NativeBridge.instance.requestNotificationPermission();
      await NativeBridge.instance.startForegroundService(
        title: 'Puar 快传运行中',
        content: '后台保持局域网连接，切后台也可正常收发文件',
      );
    }

    final initialShared = await NativeBridge.instance.takePendingSharedFiles();
    if (initialShared.isNotEmpty) {
      _pendingSharedFiles = initialShared;
    }

    _discoverySub = _discovery.devicesStream.listen((devices) {
      if (!mounted) return;
      setState(() => _discovered = devices);
    });
    _sharedSub = NativeBridge.instance.sharedFilesStream.listen((files) {
      if (!mounted || files.isEmpty) return;
      setState(() => _pendingSharedFiles = [..._pendingSharedFiles, ...files]);
      _toast('已收到 ${files.length} 个待发送文件，请选择电脑');
    });

    await _discovery.start();
    if (mounted) setState(() => _loaded = true);

    // 启动后静默检查一次新版本，有新版本时在右上角显示提示红点。
    _checkUpdatesSilently();
  }

  Future<void> _checkUpdatesSilently() async {
    try {
      final release = await _updater.checkForUpdate(
        currentVersion: _appVersion,
        includePrerelease: _includePrerelease,
      );
      if (mounted && release != null) {
        setState(() => _availableRelease = release);
      }
    } catch (_) {
      // 静默检查失败不打扰用户。
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _discovery.start();
      _discovery.sendProbeNow();
    } else if (state == AppLifecycleState.paused) {
      // 仅在未开启前台保活服务时停止局域网嗅探；开启保活时切后台仍保持活跃收发。
      if (!Platform.isAndroid || !_foregroundKeepAlive) {
        _discovery.stop();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _discoverySub?.cancel();
    _sharedSub?.cancel();
    _discovery.dispose();
    _updater.cancelDownload();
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
    _saved = await _storage.loadSavedComputers();
    if (!mounted) return;
    setState(() {});
    if (paired != null) {
      _openTransfer(paired);
    }
  }

  /// 打开应用设置与版本更新面板。
  Future<void> _openSettingsSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final colors = Theme.of(context).colorScheme;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 4, 18, 22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text(
                          '设置与更新',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                        ),
                        const Spacer(),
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
                    if (Platform.isAndroid)
                      Card(
                        child: SwitchListTile(
                          value: _foregroundKeepAlive,
                          title: const Text('后台保活前台服务', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                          subtitle: const Text(
                            '运行时在通知栏保持常驻，切后台也能正常收发大文件',
                            style: TextStyle(fontSize: 12.5),
                          ),
                          onChanged: (enabled) async {
                            await _storage.setForegroundServiceEnabled(enabled);
                            if (enabled) {
                              await NativeBridge.instance.requestNotificationPermission();
                              await NativeBridge.instance.startForegroundService();
                            } else {
                              await NativeBridge.instance.stopForegroundService();
                            }
                            if (!mounted) return;
                            setState(() => _foregroundKeepAlive = enabled);
                            setSheetState(() {});
                          },
                        ),
                      ),
                    if (Platform.isAndroid) const SizedBox(height: 10),
                    Card(
                      child: Column(
                        children: [
                          SwitchListTile(
                            value: _includePrerelease,
                            title: const Text('接收预发布版本', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                            subtitle: const Text(
                              '检查更新时包含 GitHub Pre-release 测试版',
                              style: TextStyle(fontSize: 12.5),
                            ),
                            onChanged: (enabled) async {
                              await _storage.setIncludePrerelease(enabled);
                              if (!mounted) return;
                              setState(() => _includePrerelease = enabled);
                              setSheetState(() {});
                            },
                          ),
                          const Divider(height: 1),
                          ListTile(
                            leading: Icon(
                              _availableRelease != null ? Icons.system_update_rounded : Icons.refresh_rounded,
                              color: colors.primary,
                            ),
                            title: Text(
                              _availableRelease != null
                                  ? '发现新版本 ${_availableRelease!.tagName}'
                                  : '检查应用更新',
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                            ),
                            subtitle: Text(
                              _availableRelease != null
                                  ? '点击查看更新日志并一键下载安装'
                                  : '当前版本 v$_appVersion · 来自 GitHub Releases',
                              style: const TextStyle(fontSize: 12.5),
                            ),
                            trailing: _checkingUpdate
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.chevron_right_rounded),
                            onTap: _checkingUpdate
                                ? null
                                : () async {
                                    if (_availableRelease != null) {
                                      Navigator.of(ctx).pop();
                                      _showUpdateDialog(_availableRelease!);
                                      return;
                                    }
                                    setSheetState(() => _checkingUpdate = true);
                                    try {
                                      final found = await _updater.checkForUpdate(
                                        currentVersion: _appVersion,
                                        includePrerelease: _includePrerelease,
                                      );
                                      if (!mounted) return;
                                      setState(() => _availableRelease = found);
                                      if (found != null) {
                                        if (ctx.mounted) Navigator.of(ctx).pop();
                                        _showUpdateDialog(found);
                                      } else {
                                        _toast('当前已是最新版本 v$_appVersion');
                                      }
                                    } catch (e) {
                                      _toast(e.toString().replaceFirst('Exception: ', ''));
                                    } finally {
                                      if (mounted) {
                                        setState(() => _checkingUpdate = false);
                                        setSheetState(() {});
                                      }
                                    }
                                  },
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

  /// 应用内升级弹窗：展示更新日志、实时流式下载进度并调起 Android 系统安装器。
  Future<void> _showUpdateDialog(MobileReleaseInfo release) async {
    var downloading = false;
    var receivedBytes = 0;
    var totalBytes = release.apkSize;
    var speed = 0.0;
    String? errorText;
    File? downloadedApk;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final colors = Theme.of(context).colorScheme;
            final progress = totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : 0.0;

            Future<void> triggerInstall(File apkFile) async {
              final canInstall = await NativeBridge.instance.canInstallApk();
              if (!canInstall) {
                setDialogState(() {
                  errorText = '请先在系统设置中允许「Puar 快传」安装应用，授权后返回再点安装。';
                });
                await NativeBridge.instance.openInstallPermissionSettings();
                return;
              }
              try {
                await NativeBridge.instance.installApk(apkFile.path);
              } catch (e) {
                setDialogState(() => errorText = '调起安装器失败：$e');
              }
            }

            Future<void> startDownload() async {
              setDialogState(() {
                downloading = true;
                errorText = null;
                receivedBytes = 0;
              });
              try {
                final cacheDir = await NativeBridge.instance.getUpdateCacheDir();
                final file = await _updater.downloadApk(
                  release: release,
                  cacheDirPath: cacheDir,
                  onProgress: (rec, tot, spd) {
                    if (!ctx.mounted) return;
                    setDialogState(() {
                      receivedBytes = rec;
                      if (tot > 0) totalBytes = tot;
                      speed = spd;
                    });
                  },
                );
                if (!ctx.mounted) return;
                setDialogState(() {
                  downloading = false;
                  downloadedApk = file;
                });
                await triggerInstall(file);
              } catch (e) {
                if (!ctx.mounted) return;
                setDialogState(() {
                  downloading = false;
                  errorText = e.toString().replaceFirst('Exception: ', '');
                });
              }
            }

            return AlertDialog(
              title: Row(
                children: [
                  Expanded(
                    child: Text(
                      '发现新版本 ${release.tagName}',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (release.isPrerelease)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: colors.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '预发布',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: colors.primary),
                      ),
                    ),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (release.apkSize > 0)
                      Text(
                        '安装包大小：${SizeFormatter.formatBytes(release.apkSize)}',
                        style: TextStyle(fontSize: 12.5, color: colors.onSurfaceVariant),
                      ),
                    if (release.notes.trim().isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerHighest.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          release.notes.trim(),
                          style: const TextStyle(fontSize: 12.5, height: 1.45),
                          maxLines: 8,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    if (downloading) ...[
                      const SizedBox(height: 14),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: totalBytes > 0 ? progress : null,
                          minHeight: 6,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '正在下载 · ${SizeFormatter.formatBytes(receivedBytes)} / ${SizeFormatter.formatBytes(totalBytes)} · ${SizeFormatter.formatSpeed(speed)}',
                        style: TextStyle(fontSize: 12, color: colors.primary),
                      ),
                    ],
                    if (errorText != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        errorText!,
                        style: TextStyle(fontSize: 12.5, color: colors.error),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    if (downloading) _updater.cancelDownload();
                    Navigator.of(ctx).pop();
                  },
                  child: Text(downloading ? '取消下载' : '稍后再说'),
                ),
                if (downloadedApk != null)
                  FilledButton(
                    onPressed: () => triggerInstall(downloadedApk!),
                    child: const Text('立即安装'),
                  )
                else
                  FilledButton(
                    onPressed: (downloading || release.apkDownloadUrl == null) ? null : startDownload,
                    child: Text(release.apkDownloadUrl == null ? '暂无 APK 包' : '立即升级'),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  /// 点击已连接过的电脑：优先取局域网最新嗅探地址，验证凭证后直达传输页。
  Future<void> _connectSaved(SavedComputer saved) async {
    if (_connecting) return;
    final online = _onlineMatch(saved.deviceId);
    final candidateHosts = <String>[
      if (online != null) ...online.hosts,
      saved.lastHost,
      ...saved.hosts,
    ];
    final port = online?.port ?? saved.port;
    final targetName = online?.deviceName ?? saved.deviceName;

    setState(() {
      _connecting = true;
      _connectingName = targetName;
    });

    try {
      final host = await _client.findReachableHost(candidateHosts, port);
      final ping = await _client.ping(host: host, port: port, token: saved.token);
      final updated = saved.copyWith(
        deviceName: ping.deviceName,
        lastHost: host,
        hosts: <String>{host, ...candidateHosts}.toList(),
        port: port,
        saveDirName: ping.saveDirName,
        lastConnectedAt: DateTime.now(),
      );
      _saved = await _storage.upsertSavedComputer(updated);
      if (mounted) {
        setState(() {});
        _openTransfer(updated);
      }
    } on TransferClientException catch (e) {
      if (e.statusCode == 401 && mounted) {
        _toast('电脑端已移除此手机信任，请重新配对');
        await _reauthorizeSaved(saved, online);
      } else {
        _toast(e.message);
      }
    } catch (e) {
      _toast(e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _connecting = false;
          _connectingName = null;
        });
      }
    }
  }

  Future<void> _reauthorizeSaved(SavedComputer saved, DiscoveredComputer? online) async {
    final controller = TextEditingController();
    final passcode = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(online?.deviceName ?? saved.deviceName),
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

    try {
      final hosts = online?.hosts ?? saved.hosts;
      final port = online?.port ?? saved.port;
      final paired = await _client.pairWithPasscode(
        hosts: hosts,
        port: port,
        passcode: passcode,
        clientId: _clientId,
        clientName: _clientName,
      );
      _saved = await _storage.upsertSavedComputer(paired);
      if (mounted) {
        setState(() {});
        _openTransfer(paired);
      }
    } catch (e) {
      _toast(e.toString());
    }
  }

  Future<void> _confirmRemove(SavedComputer computer) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('移除设备'),
        content: Text('确定从首页移除「${computer.deviceName}」吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('移除')),
        ],
      ),
    );
    if (confirmed != true) return;
    _saved = await _storage.removeSavedComputer(computer.deviceId);
    if (mounted) setState(() {});
  }

  void _openTransfer(SavedComputer computer) {
    final shared = List<PendingUploadFile>.from(_pendingSharedFiles);
    if (shared.isNotEmpty) {
      setState(() => _pendingSharedFiles.clear());
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TransferPage(
          computer: computer,
          clientName: _clientName,
          transferClient: _client,
          initialFiles: shared,
        ),
      ),
    );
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
        leading: IconButton(
          tooltip: '连接设备',
          icon: const Icon(Icons.add_rounded, size: 26),
          onPressed: _connecting ? null : _openConnectPage,
        ),
        title: const Text('Puar 快传'),
        actions: [
          IconButton(
            tooltip: '设置与更新',
            onPressed: _openSettingsSheet,
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                const Icon(Icons.tune_rounded, size: 22),
                if (_availableRelease != null)
                  Positioned(
                    right: -2,
                    top: -2,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: colors.primary,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          if (!_loaded)
            const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          else if (_saved.isEmpty)
            _buildEmptyState(colors)
          else
            RefreshIndicator(
              onRefresh: () async {
                await _discovery.sendProbeNow();
                await Future<void>.delayed(const Duration(milliseconds: 400));
              },
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
                children: [
                  if (_availableRelease != null) _buildUpdateBanner(colors),
                  if (_pendingSharedFiles.isNotEmpty) _buildShareNotice(colors),
                  ..._saved.map((computer) => Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _buildDeviceCard(computer, _onlineMatch(computer.deviceId), colors),
                      )),
                ],
              ),
            ),
          if (_connecting)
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
                        Text('正在连接 ${_connectingName ?? ''}…', style: const TextStyle(fontSize: 14)),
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

  Widget _buildUpdateBanner(ColorScheme colors) {
    final release = _availableRelease!;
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
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '发现新版本 ${release.tagName}',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: colors.onSurface),
                      ),
                      Text(
                        '点击一键下载并安装升级',
                        style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
                      ),
                    ],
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
            const Text('暂无已连接设备', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(
              '连接电脑一次后会自动记录在这里',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 22),
            FilledButton(
              onPressed: _openConnectPage,
              child: const Text('去连接设备'),
            ),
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
      child: Text(
        '已收到 ${_pendingSharedFiles.length} 个文件，点击电脑立即发送',
        style: TextStyle(fontSize: 13, color: colors.onSurface, fontWeight: FontWeight.w500),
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
                  color: isOnline
                      ? colors.primary.withValues(alpha: 0.13)
                      : colors.surfaceContainerHighest,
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
                        Text(
                          isOnline ? '在线 · $host' : host,
                          style: TextStyle(fontSize: 12.5, color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 20, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}
