import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/transfer_models.dart';
import '../services/native_bridge.dart';
import '../services/transfer_client.dart';

/// 极简文件发送页面：中央展示传输队列，底部固定两个常用发送按钮，选中即自动流式上传。
class TransferPage extends StatefulWidget {
  const TransferPage({
    super.key,
    required this.computer,
    required this.clientName,
    required this.transferClient,
    this.initialFiles = const [],
  });

  final SavedComputer computer;
  final String clientName;
  final TransferClient transferClient;
  final List<PendingUploadFile> initialFiles;

  @override
  State<TransferPage> createState() => _TransferPageState();
}

class _TransferPageState extends State<TransferPage> {
  final ImagePicker _imagePicker = ImagePicker();
  final List<UploadTaskItem> _tasks = [];
  final Set<String> _seenIncomingIds = {};
  StreamSubscription<List<PendingUploadFile>>? _sharedSub;
  Timer? _outboxPollTimer;
  bool _pollingOutbox = false;
  bool _processingQueue = false;
  int _idSeed = 0;
  DateTime _lastNotifUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    _syncIdleNotification();
    if (widget.initialFiles.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _enqueueFiles(widget.initialFiles);
      });
    }
    _sharedSub = NativeBridge.instance.sharedFilesStream.listen((files) {
      if (mounted && files.isNotEmpty) {
        _enqueueFiles(files);
      }
    });
    _startOutboxPolling();
  }

  @override
  void dispose() {
    _outboxPollTimer?.cancel();
    _sharedSub?.cancel();
    NativeBridge.instance.updateForegroundService(
      title: 'Puar 快传运行中',
      content: '后台保持局域网连接，切后台也可正常收发文件',
    );
    super.dispose();
  }

  void _syncIdleNotification() {
    NativeBridge.instance.updateForegroundService(
      title: '已连接 ${widget.computer.deviceName}',
      content: '切后台也可正常收发文件，点击返回快传界面',
    );
  }

  void _syncProgressNotification(UploadTaskItem task, int doneBytes, double speed) {
    final now = DateTime.now();
    if (now.difference(_lastNotifUpdate).inMilliseconds < 400 && doneBytes < task.totalBytes) {
      return;
    }
    _lastNotifUpdate = now;
    final percent = task.totalBytes > 0 ? ((doneBytes / task.totalBytes) * 100).round().clamp(0, 100) : 0;
    final action = task.isIncoming ? '正在接收' : '正在发送';
    NativeBridge.instance.updateForegroundService(
      title: '$action ${task.fileName}',
      content: '$percent% · ${SizeFormatter.formatSpeed(speed)}',
      progress: percent,
      max: 100,
    );
  }

  void _startOutboxPolling() {
    _pollOutboxOnce();
    _outboxPollTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) {
      _pollOutboxOnce();
    });
  }

  Future<void> _pollOutboxOnce() async {
    if (_pollingOutbox || !mounted) return;
    _pollingOutbox = true;
    try {
      final items = await widget.transferClient.fetchOutbox(
        host: widget.computer.lastHost,
        port: widget.computer.port,
        token: widget.computer.token,
      );
      if (!mounted || items.isEmpty) return;
      final incomingNew = <IncomingComputerFile>[];
      for (final item in items) {
        if (_seenIncomingIds.add(item.id)) {
          incomingNew.add(item);
        }
      }
      if (incomingNew.isEmpty) return;
      setState(() {
        for (final item in incomingNew) {
          _idSeed += 1;
          final tempPath = '${Directory.systemTemp.path}/puar_in_${item.id}_${item.fileName.replaceAll(RegExp(r'[/\\]'), '_')}';
          _tasks.insert(
            0,
            UploadTaskItem(
              id: 'task_$_idSeed',
              filePath: tempPath,
              fileName: item.fileName,
              totalBytes: item.size,
              isIncoming: true,
              remoteId: item.id,
            ),
          );
        }
      });
      _processQueue();
    } catch (_) {
      // 网络短暂抖动时静默跳过，下个周期自动重试。
    } finally {
      _pollingOutbox = false;
    }
  }

  Future<void> _pickMedia() async {
    try {
      final picked = await _imagePicker.pickMultipleMedia();
      if (picked.isEmpty) return;
      final list = <PendingUploadFile>[];
      for (final xfile in picked) {
        final file = File(xfile.path);
        if (!await file.exists()) continue;
        final size = await file.length();
        final name = xfile.name.isNotEmpty ? xfile.name : file.uri.pathSegments.last;
        list.add(PendingUploadFile(path: xfile.path, name: name, size: size));
      }
      _enqueueFiles(list);
    } catch (e) {
      _toast('打开相册失败：$e');
    }
  }

  Future<void> _pickFiles() async {
    try {
      final picked = await FilePicker.pickFiles(type: FileType.any);
      if (picked.isEmpty) return;
      final list = <PendingUploadFile>[];
      for (final item in picked) {
        final path = item.path;
        if (path == null || path.isEmpty) continue;
        final file = File(path);
        if (!await file.exists()) continue;
        final size = await file.length();
        list.add(PendingUploadFile(path: path, name: item.name, size: size));
      }
      _enqueueFiles(list);
    } catch (e) {
      _toast('选择文件失败：$e');
    }
  }

  void _enqueueFiles(List<PendingUploadFile> files) {
    if (files.isEmpty) return;
    setState(() {
      for (final file in files) {
        _idSeed += 1;
        _tasks.insert(
          0,
          UploadTaskItem(
            id: 'task_$_idSeed',
            filePath: file.path,
            fileName: file.name,
            totalBytes: file.size,
          ),
        );
      }
    });
    _processQueue();
  }

  Future<void> _processQueue() async {
    if (_processingQueue) return;
    _processingQueue = true;
    try {
      while (mounted) {
        final nextIndex = _tasks.lastIndexWhere((item) => item.status == UploadStatus.queued);
        if (nextIndex < 0) break;
        final task = _tasks[nextIndex];
        setState(() {
          task.status = UploadStatus.uploading;
          task.sentBytes = 0;
          task.bytesPerSecond = 0;
          task.errorMessage = null;
        });

        try {
          if (task.isIncoming && task.remoteId != null) {
            await widget.transferClient.downloadOutboxFile(
              host: widget.computer.lastHost,
              port: widget.computer.port,
              token: widget.computer.token,
              itemId: task.remoteId!,
              destinationPath: task.filePath,
              onProgress: (received, speed) {
                _syncProgressNotification(task, received, speed);
                if (!mounted) return;
                setState(() {
                  task.sentBytes = received;
                  task.bytesPerSecond = speed;
                });
              },
            );
            final savedLocation = await NativeBridge.instance.saveDownloadedFile(
              sourcePath: task.filePath,
              fileName: task.fileName,
            );
            await widget.transferClient.ackOutboxItem(
              host: widget.computer.lastHost,
              port: widget.computer.port,
              token: widget.computer.token,
              itemId: task.remoteId!,
            );
            if (!mounted) return;
            setState(() {
              task.status = UploadStatus.completed;
              task.sentBytes = task.totalBytes;
              task.savedName = savedLocation;
            });
          } else {
            final savedName = await widget.transferClient.uploadFileStream(
              host: widget.computer.lastHost,
              port: widget.computer.port,
              token: widget.computer.token,
              filePath: task.filePath,
              fileName: task.fileName,
              clientName: widget.clientName,
              onProgress: (sent, speed) {
                _syncProgressNotification(task, sent, speed);
                if (!mounted) return;
                setState(() {
                  task.sentBytes = sent;
                  task.bytesPerSecond = speed;
                });
              },
            );
            if (!mounted) return;
            setState(() {
              task.status = UploadStatus.completed;
              task.sentBytes = task.totalBytes;
              task.savedName = savedName;
            });
          }
        } catch (e) {
          if (!mounted) return;
          setState(() {
            task.status = UploadStatus.failed;
            task.errorMessage = e.toString();
          });
        }
      }
    } finally {
      _processingQueue = false;
      _syncIdleNotification();
    }
  }

  void _retry(UploadTaskItem task) {
    setState(() {
      task.status = UploadStatus.queued;
      task.sentBytes = 0;
      task.bytesPerSecond = 0;
      task.errorMessage = null;
    });
    _processQueue();
  }

  void _clearCompleted() {
    setState(() {
      _tasks.removeWhere((item) => item.status == UploadStatus.completed);
    });
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  bool get _hasCompleted => _tasks.any((e) => e.status == UploadStatus.completed);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.computer.deviceName, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            Text(
              '保存至电脑「${widget.computer.saveDirName}」',
              style: TextStyle(fontSize: 11.5, color: colors.onSurfaceVariant, fontWeight: FontWeight.normal),
            ),
          ],
        ),
        actions: [
          if (_hasCompleted)
            TextButton(
              onPressed: _clearCompleted,
              child: const Text('清空'),
            ),
        ],
      ),
      body: _tasks.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 36),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.swap_vert_rounded, size: 32, color: colors.onSurfaceVariant),
                    const SizedBox(height: 12),
                    Text(
                      '选择文件发送给电脑，或等待电脑右键快传',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 14, color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              itemCount: _tasks.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) => _buildTaskRow(context, _tasks[index]),
            ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _pickMedia,
                  icon: const Icon(Icons.photo_library_outlined, size: 20),
                  label: const Text('相册 / 视频'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _pickFiles,
                  icon: const Icon(Icons.folder_open_outlined, size: 20),
                  label: const Text('文件'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTaskRow(BuildContext context, UploadTaskItem task) {
    final colors = Theme.of(context).colorScheme;
    final String detail;
    final Color detailColor;

    switch (task.status) {
      case UploadStatus.queued:
        detail = '${task.isIncoming ? '等待接收' : '等待发送'} · ${SizeFormatter.formatBytes(task.totalBytes)}';
        detailColor = colors.onSurfaceVariant;
      case UploadStatus.uploading:
        detail = '${task.isIncoming ? '接收中' : '发送中'} · ${SizeFormatter.formatBytes(task.sentBytes)} / ${SizeFormatter.formatBytes(task.totalBytes)} · ${SizeFormatter.formatSpeed(task.bytesPerSecond)}';
        detailColor = colors.primary;
      case UploadStatus.completed:
        detail = task.isIncoming
            ? '已存入${task.savedName ?? '下载'} · ${SizeFormatter.formatBytes(task.totalBytes)}'
            : '已发送 · ${SizeFormatter.formatBytes(task.totalBytes)}';
        detailColor = colors.primary;
      case UploadStatus.failed:
        detail = task.errorMessage ?? (task.isIncoming ? '接收失败' : '发送失败');
        detailColor = colors.error;
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  task.isIncoming ? Icons.download_rounded : _iconForName(task.fileName),
                  size: 20,
                  color: colors.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    task.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500),
                  ),
                ),
                if (task.status == UploadStatus.completed)
                  Icon(Icons.check_rounded, size: 18, color: colors.primary)
                else if (task.status == UploadStatus.failed)
                  TextButton(
                    onPressed: () => _retry(task),
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                    child: const Text('重试'),
                  ),
              ],
            ),
            if (task.status == UploadStatus.uploading || task.status == UploadStatus.queued) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: task.status == UploadStatus.queued ? null : task.progress,
                  minHeight: 4,
                ),
              ),
            ],
            const SizedBox(height: 6),
            Text(
              detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: detailColor),
            ),
          ],
        ),
      ),
    );
  }

  IconData _iconForName(String name) {
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    switch (ext) {
      case 'mp4':
      case 'mov':
      case 'm4v':
      case 'mkv':
      case 'webm':
      case '3gp':
        return Icons.movie_outlined;
      case 'jpg':
      case 'jpeg':
      case 'png':
      case 'heic':
      case 'gif':
      case 'webp':
        return Icons.image_outlined;
      default:
        return Icons.insert_drive_file_outlined;
    }
  }
}
