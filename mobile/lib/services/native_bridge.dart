import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../models/transfer_models.dart';

/// 应用版本信息。
class AppVersionInfo {
  final String versionName;
  final int versionCode;

  const AppVersionInfo({
    required this.versionName,
    required this.versionCode,
  });
}

/// 与原生平台交互的桥接层（Android Wi-Fi 广播锁、前台保活服务、应用内 APK 安装、设备型号名、系统分享接收）。
class NativeBridge {
  NativeBridge._();
  static final NativeBridge instance = NativeBridge._();

  static const MethodChannel _channel = MethodChannel('com.shoubian.puar_drop/native');
  final StreamController<List<PendingUploadFile>> _sharedController =
      StreamController<List<PendingUploadFile>>.broadcast();
  bool _initialized = false;

  Stream<List<PendingUploadFile>> get sharedFilesStream => _sharedController.stream;

  void ensureInitialized() {
    if (_initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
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
    if (Platform.isAndroid) {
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

  /// Android 13+ 请求通知权限（用于展示前台保活常驻通知）。
  Future<void> requestNotificationPermission() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('requestNotificationPermission');
    } catch (_) {}
  }

  /// 启动或刷新 Android 前台保活服务，保障切后台时正常收发文件。
  Future<bool> startForegroundService({
    String title = 'Puar 快传运行中',
    String content = '后台保持局域网连接，切后台也可正常收发文件',
    int progress = -1,
    int max = 100,
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('startForegroundService', {
        'title': title,
        'content': content,
        'progress': progress,
        'max': max,
      });
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  /// 仅在前台服务运行中时刷新通知文案与实时传输进度。
  Future<void> updateForegroundService({
    required String title,
    required String content,
    int progress = -1,
    int max = 100,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('updateForegroundService', {
        'title': title,
        'content': content,
        'progress': progress,
        'max': max,
      });
    } catch (_) {}
  }

  /// 停止 Android 前台保活服务并释放 Wi-Fi / 唤醒锁。
  Future<void> stopForegroundService() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('stopForegroundService');
    } catch (_) {}
  }

  /// 查询前台保活服务当前是否运行中。
  Future<bool> isForegroundServiceRunning() async {
    if (!Platform.isAndroid) return false;
    try {
      final running = await _channel.invokeMethod<bool>('isForegroundServiceRunning');
      return running == true;
    } catch (_) {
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
    try {
      await _channel.invokeMethod('openInstallPermissionSettings');
    } catch (_) {}
  }

  /// 调起系统 APK 安装器完成应用内覆盖升级。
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

  /// 将下载好的临时文件移入手机系统下载目录（Android 写入 Download/PuarDrop）。
  Future<String> saveDownloadedFile({
    required String sourcePath,
    required String fileName,
  }) async {
    if (Platform.isAndroid) {
      final result = await _channel.invokeMethod<String>('saveToDownloads', {
        'sourcePath': sourcePath,
        'fileName': fileName,
      });
      return result ?? '下载/PuarDrop';
    }
    return '应用目录';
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
      if (!await file.exists()) continue;
      final size = await file.length();
      result.add(PendingUploadFile(
        path: path,
        name: name.isEmpty ? file.uri.pathSegments.last : name,
        size: size,
      ));
    }
    return result;
  }
}
