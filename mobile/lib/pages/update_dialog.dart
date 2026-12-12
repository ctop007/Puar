import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/transfer_models.dart';
import '../services/native_bridge.dart';
import '../services/update_service.dart';

/// 下载和安装使用独立状态。离开弹窗后，即便异步操作完成也不再安装或弹出授权页。
class AndroidUpdateDialog extends StatefulWidget {
  const AndroidUpdateDialog({super.key, required this.release, required this.updater, required this.bridge});

  final MobileReleaseInfo release;
  final MobileUpdateService updater;
  final NativeBridge bridge;

  @override
  State<AndroidUpdateDialog> createState() => _AndroidUpdateDialogState();
}

class _AndroidUpdateDialogState extends State<AndroidUpdateDialog> {
  bool _leaving = false;
  bool _downloading = false;
  bool _installing = false;
  int _received = 0;
  late int _total = widget.release.apkSize;
  double _speed = 0;
  String? _error;
  File? _download;

  bool get _active => mounted && !_leaving;

  void _leave() {
    if (_leaving) return;
    _leaving = true;
    if (_downloading) widget.updater.cancelDownload();
  }

  @override
  void dispose() {
    _leave();
    super.dispose();
  }

  Future<void> _install() async {
    if (!_active || _installing || _download == null) return;
    setState(() {
      _installing = true;
      _error = null;
    });
    try {
      final path = _download!.path;
      await widget.bridge.verifyApk(path);
      if (!_active) return;
      final canInstall = await widget.bridge.canInstallApk();
      if (!_active) return;
      if (!canInstall) {
        setState(() => _error = '允许 Puar 快传安装应用后，返回这里点「立即安装」。');
        await widget.bridge.openInstallPermissionSettings();
        return;
      }
      await widget.bridge.installApk(path);
    } on PlatformException catch (error) {
      if (!_active) return;
      setState(() {
        if (error.code == 'APK_INVALID') _download = null;
        _error = error.message ?? '无法打开系统安装器，请重试';
      });
    } catch (_) {
      if (_active) setState(() => _error = '无法打开系统安装器，请重试');
    } finally {
      if (_active) setState(() => _installing = false);
    }
  }

  Future<void> _start() async {
    if (!_active || _downloading || _installing) return;
    if (_download != null) return _install();
    setState(() {
      _downloading = true;
      _error = null;
      _received = 0;
      _speed = 0;
    });
    try {
      final directory = await widget.bridge.getUpdateCacheDir();
      if (!_active) return;
      final file = await widget.updater.downloadApk(
        release: widget.release,
        cacheDirPath: directory,
        onProgress: (received, total, speed) {
          if (!_active) return;
          setState(() {
            _received = received;
            _total = total;
            _speed = speed;
          });
        },
      );
      if (!_active) return;
      setState(() {
        _downloading = false;
        _download = file;
      });
      await _install();
    } catch (error) {
      if (!_active) return;
      setState(() {
        _downloading = false;
        _error = error.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final release = widget.release;
    final progress = _total > 0 ? (_received / _total).clamp(0.0, 1.0) : null;
    return PopScope<void>(
      onPopInvokedWithResult: (popped, _) {
        if (popped) _leave();
      },
      child: AlertDialog(
        scrollable: true,
        title: Text(
          '${release.isPrerelease ? '预发布版本' : '发现新版本'} ${release.tagName}',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!_downloading && release.apkSize > 0)
              Text(
                'Android · ${SizeFormatter.formatBytes(release.apkSize)}',
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
              ),
            if (_downloading) ...[
              LinearProgressIndicator(value: progress, minHeight: 6, borderRadius: BorderRadius.circular(4)),
              const SizedBox(height: 8),
              Text(
                progress == 1
                    ? '正在校验安装包…'
                    : '${SizeFormatter.formatBytes(_received)} / ${SizeFormatter.formatBytes(_total)} · ${SizeFormatter.formatSpeed(_speed)}',
                style: TextStyle(fontSize: 13, color: colors.primary),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(_error!, style: TextStyle(color: colors.error)),
              ),
            ],
            if (release.notes.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(release.notes.trim(), style: const TextStyle(fontSize: 14, height: 1.5)),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              _leave();
              Navigator.of(context).pop();
            },
            child: Text(_downloading ? '取消下载' : '稍后'),
          ),
          if (!_downloading)
            FilledButton(
              onPressed: _installing ? null : _start,
              child: Text(
                _installing
                    ? '准备安装…'
                    : _download != null
                    ? '立即安装'
                    : _error != null
                    ? '重新下载'
                    : '下载并安装',
              ),
            ),
        ],
      ),
    );
  }
}
