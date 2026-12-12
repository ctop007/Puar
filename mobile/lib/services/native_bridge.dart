import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show ChangeNotifier, StringCharacters;

import '../models/transfer_models.dart';

/// 应用版本信息。
class AppVersionInfo {
  final String versionName;
  final int versionCode;

  const AppVersionInfo({required this.versionName, required this.versionCode});
}

/// 与原生平台交互的桥接层（Android Wi-Fi 广播锁、前台保活服务、应用内 APK 安装、设备型号名、系统分享接收）。
class NativeBridge {
  NativeBridge._();
  static final NativeBridge instance = NativeBridge._();

  static const MethodChannel _channel = MethodChannel('com.tiwei.puarDrop/native');
  final background = AndroidTransferService(_channel);
  final StreamController<List<PendingUploadFile>> _sharedController =
      StreamController<List<PendingUploadFile>>.broadcast();
  bool _initialized = false;

  Stream<List<PendingUploadFile>> get sharedFilesStream => _sharedController.stream;

  void ensureInitialized() {
    if (_initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onTransferServiceStopped') {
        background.interrupted(call.arguments as String? ?? 'system');
        return;
      }
      if (call.method == 'onSharedFiles' && call.arguments is List) {
        final parsed = await _parseSharedList(call.arguments as List);
        if (parsed.isNotEmpty) {
          _sharedController.add(parsed);
        }
      }
    });
  }

  Future<void> acquireMulticastLock() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('acquireMulticastLock');
    } catch (_) {}
  }

  Future<void> releaseMulticastLock() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('releaseMulticastLock');
    } catch (_) {}
  }

  Future<String> deviceDisplayName() async {
    try {
      final result = await _channel.invokeMethod<String>('deviceDisplayName');
      if (result != null && result.trim().isNotEmpty) {
        return result.trim();
      }
    } catch (_) {}
    if (Platform.isIOS) return 'iPhone';
    if (Platform.isAndroid) return 'Android 手机';
    return '我的手机';
  }

  /// 读取当前安装包版本名与构建号。
  Future<AppVersionInfo> getAppVersion() async {
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>('getAppVersion');
        if (raw != null) {
          final name = (raw['versionName']?.toString() ?? '').trim();
          final code = (raw['versionCode'] as num?)?.toInt() ?? 1;
          if (name.isNotEmpty) {
            return AppVersionInfo(versionName: name, versionCode: code);
          }
        }
      } catch (_) {}
    }
    return const AppVersionInfo(versionName: '1.8.0', versionCode: 21);
  }

  Future<void> beginTransfer() async {
    if (Platform.isAndroid) await background.begin();
  }

  Future<void> endTransfer() async {
    if (Platform.isAndroid) await background.end();
  }

  Future<void> updateTransferProgress({
    required bool incoming,
    required int progress,
    required double bytesPerSecond,
  }) async {
    if (!Platform.isAndroid) return;
    await background.update(incoming: incoming, progress: progress, bytesPerSecond: bytesPerSecond);
  }

  /// 只在用户点击后打开本应用的系统设置。
  Future<bool> openAppSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openAppSettings') == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 检查 Android 8+ 是否已授予“安装未知应用”权限。
  Future<bool> canInstallApk() async {
    if (!Platform.isAndroid) return false;
    try {
      final allowed = await _channel.invokeMethod<bool>('canInstallApk');
      return allowed == true;
    } catch (_) {
      return false;
    }
  }

  /// 跳转到系统“允许安装来自此来源的应用”设置页。
  Future<void> openInstallPermissionSettings() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('openInstallPermissionSettings');
  }

  /// 先校验安装包，等待界面确认用户仍在更新页后再打开系统安装器。
  Future<void> verifyApk(String apkPath) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('verifyApk', {'apkPath': apkPath});
  }

  /// 只安装当前界面刚完成校验的文件。
  Future<void> installApk(String apkPath) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('installApk', {'apkPath': apkPath});
  }

  /// 获取用于保存待安装更新 APK 的缓存目录。
  Future<String> getUpdateCacheDir() async {
    if (Platform.isAndroid) {
      try {
        final dir = await _channel.invokeMethod<String>('getUpdateCacheDir');
        if (dir != null && dir.isNotEmpty) return dir;
      } catch (_) {}
    }
    return Directory.systemTemp.path;
  }

  /// 为系统的重名编号预留空间，保留完整字符和常见扩展名。
  static String downloadFileName(String raw) {
    const limit = 240;
    final safe = raw.trim().replaceAll(RegExp(r'[/\\:\x00-\x1f]'), '_').replaceFirst(RegExp(r'^\.+'), '');
    if (safe.trim().isEmpty) return 'file';
    if (utf8.encode(safe).length <= limit) return safe;
    final dot = safe.lastIndexOf('.');
    final ext = dot > 0 && utf8.encode(safe.substring(dot)).length <= 41 ? safe.substring(dot) : '';
    var available = limit - utf8.encode(ext).length;
    final result = StringBuffer();
    for (final character in safe.substring(0, safe.length - ext.length).characters) {
      available -= utf8.encode(character).length;
      if (available < 0) break;
      result.write(character);
    }
    return (result.isEmpty ? 'file' : result.toString()) + ext;
  }

  /// Android 保存到 Download/PuarDrop，iOS 保存到「文件」中的应用文稿目录。
  Future<String> saveDownloadedFile({required String sourcePath, required String fileName}) async {
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        final result = await _channel.invokeMethod<String>('saveToDownloads', {
          'sourcePath': sourcePath,
          'fileName': downloadFileName(fileName),
        });
        if (result != null && result.trim().isNotEmpty) return result;
      }
      throw const FileSystemException('无法保存文件');
    } finally {
      final file = File(sourcePath);
      if (file.parent.path == Directory.systemTemp.path &&
          file.uri.pathSegments.last.startsWith('puar_in_') &&
          sourcePath.endsWith('.part')) {
        try {
          await file.delete();
        } on FileSystemException {
          // 系统已将临时文件移动至最终目录。
        }
      }
    }
  }

  /// 只清理由 Android 系统分享在应用缓存里产生的副本。
  Future<void> releaseShareCopy(String path) async {
    if (!Platform.isAndroid) return;
    final file = File(path);
    if (!file.parent.path.endsWith('/puar_shared') || !file.uri.pathSegments.last.startsWith('share_')) {
      return;
    }
    try {
      await file.delete();
    } on FileSystemException {
      // 缓存可能已被系统回收。
    }
  }

  /// 读取冷启动时通过系统「分享到 Puar 快传」传入的文件。
  Future<List<PendingUploadFile>> takePendingSharedFiles() async {
    if (!Platform.isAndroid) return const [];
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('takePendingSharedFiles');
      if (raw == null || raw.isEmpty) return const [];
      return await _parseSharedList(raw);
    } catch (_) {
      return const [];
    }
  }

  Future<List<PendingUploadFile>> _parseSharedList(List<dynamic> raw) async {
    final result = <PendingUploadFile>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final path = entry['path']?.toString() ?? '';
      final name = entry['name']?.toString() ?? '';
      if (path.isEmpty) continue;
      final file = File(path);
      try {
        final size = await file.length();
        result.add(
          PendingUploadFile(
            path: path,
            name: name.isEmpty ? file.uri.pathSegments.last : name,
            size: size,
            isShareCopy: true,
          ),
        );
      } on FileSystemException {
        // 系统可能清理某一份缓存，仍需处理同批其余文件。
      }
    }
    return result;
  }
}

/// 后台传输偏好、系统服务和进度通知是独立状态。拒绝通知不应中断传输。
class AndroidTransferService extends ChangeNotifier {
  AndroidTransferService(this._channel);

  final MethodChannel _channel;
  bool _enabled = false;
  bool _running = false;
  bool _starting = false;
  bool _notifications = false;
  bool _requesting = false;
  bool _asked = false;
  bool _settingsUnavailable = false;
  int _jobs = 0;
  int _generation = 0;
  int _refreshId = 0;
  String? _notice;

  bool get enabled => _enabled;
  bool get running => _running;
  bool get canNotify => _notifications;
  bool get requesting => _requesting;
  bool get settingsUnavailable => _settingsUnavailable;
  String? get notice => _notice;

  Future<void> setEnabled(bool value) async {
    if (_enabled == value) return;
    _enabled = value;
    _notice = null;
    notifyListeners();
    if (!value) {
      await _stop();
    } else if (_jobs > 0) {
      await _start();
    }
  }

  Future<void> begin() async {
    _jobs++;
    if (_enabled && _jobs == 1) await _start();
  }

  Future<void> end() async {
    if (_jobs == 0) return;
    _jobs--;
    if (_jobs == 0) await _stop();
  }

  Future<void> _start() async {
    final generation = ++_generation;
    _starting = true;
    _notice = null;
    notifyListeners();
    bool started = false;
    try {
      started =
          await _channel.invokeMethod<bool>('startForegroundService').timeout(const Duration(seconds: 5)) ==
          true;
    } catch (_) {
      // 系统拒绝启动或未及时响应时，继续在前台传输。
    }
    if (generation != _generation) return;
    if (!started) {
      await _stop();
      if (_jobs > 0 && _enabled && !_running && !_starting) {
        _notice = '后台传输暂不可用，请保持快传在前台';
        notifyListeners();
      }
      return;
    }
    ++_refreshId;
    _starting = false;
    _running = true;
    notifyListeners();
    // 不等待用户作答，文件队列立即开始。
    if (!_asked && !_notifications) unawaited(requestNotifications(explicit: false));
  }

  Future<void> _stop() async {
    if (!_running && !_starting) return;
    ++_generation;
    _starting = false;
    _running = false;
    notifyListeners();
    try {
      await _channel.invokeMethod<void>('stopForegroundService');
    } catch (_) {
      // 生命周期恢复时会再次核对服务状态。
    }
  }

  void interrupted(String reason) {
    ++_generation;
    _running = false;
    _starting = false;
    // 仅通知栏的明确关闭操作修改偏好，系统超时不影响下一次传输。
    if (reason == 'user') _enabled = false;
    _notice = _jobs == 0
        ? null
        : reason == 'timeout'
        ? '已达到系统后台时限，请保持快传在前台'
        : '后台传输已停止，请保持快传在前台';
    notifyListeners();
  }

  Future<void> refresh() async {
    final generation = _generation;
    final query = ++_refreshId;
    try {
      final state = await _channel.invokeMapMethod<String, bool>('getTransferServiceState');
      if (state == null || generation != _generation || query != _refreshId) return;
      _notifications = state['notifications'] == true;
      final active = state['running'] == true;
      if (_running && !active) {
        interrupted('system');
        return;
      }
      if (active && (!_enabled || _jobs == 0)) {
        _running = true;
        await _stop();
        return;
      }
      if (active && !_starting) {
        _running = true;
        _notice = null;
      }
      notifyListeners();
    } catch (_) {
      // 不因一次平台查询失败重置用户开关。
    }
  }

  Future<void> requestNotifications({required bool explicit}) async {
    if (_requesting) return;
    _asked = true;
    _requesting = true;
    _settingsUnavailable = false;
    notifyListeners();
    try {
      _notifications =
          await _channel.invokeMethod<bool>('requestNotificationPermission', {'explicit': explicit}) == true;
    } catch (_) {
      if (explicit) _settingsUnavailable = true;
    } finally {
      ++_refreshId;
      _requesting = false;
      notifyListeners();
    }
  }

  Future<void> update({required bool incoming, required int progress, required double bytesPerSecond}) async {
    if (!_running || !_notifications || _jobs == 0) return;
    try {
      await _channel.invokeMethod<void>('updateForegroundService', {
        'incoming': incoming,
        'progress': progress.clamp(0, 100),
        'speed': bytesPerSecond.isFinite && bytesPerSecond > 1
            ? SizeFormatter.formatSpeed(bytesPerSecond)
            : '',
      });
    } catch (_) {
      // 进度通知的失败与文件收发相互独立。
    }
  }
}

/// 每次分享只交给一个界面。在页面切换到传输页、监听尚未建立时，单订阅流会暂存事件。
class SharedFileInbox {
  final List<PendingUploadFile> pending = [];
  StreamController<List<PendingUploadFile>>? _current;

  void add(List<PendingUploadFile> files) {
    if (files.isEmpty) return;
    final current = _current;
    if (current == null) {
      pending.addAll(files);
    } else {
      current.add(files);
    }
  }

  Stream<List<PendingUploadFile>> open() {
    final current = StreamController<List<PendingUploadFile>>();
    _current = current;
    if (pending.isNotEmpty) {
      current.add(List.of(pending));
      pending.clear();
    }
    return current.stream;
  }

  void close() {
    _current?.close();
    _current = null;
  }

  void clear() {
    for (final file in pending.where((file) => file.isShareCopy)) {
      NativeBridge.instance.releaseShareCopy(file.path);
    }
    pending.clear();
  }
}
