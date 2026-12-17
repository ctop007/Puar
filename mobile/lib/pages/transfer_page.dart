import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/transfer_models.dart';
import '../services/native_bridge.dart';
import '../services/storage_service.dart';
import '../services/transfer_client.dart';

/// 极简文件发送页面：中央展示传输队列，底部固定两个常用发送按钮，选中即自动流式上传。
class TransferPage extends StatefulWidget {
  const TransferPage({
    super.key,
    required this.computer,
    required this.clientName,
    required this.transferClient,
    this.findComputer,
    this.initialFiles = const [],
    this.sharedFiles,
    this.saveFile,
    this.storage,
  });

  final SavedComputer computer;
  final DiscoveredComputer? Function(String deviceId)? findComputer;
  final String clientName;
  final TransferClient transferClient;
  final List<PendingUploadFile> initialFiles;
  final Stream<List<PendingUploadFile>>? sharedFiles;
  final Future<String> Function({required String sourcePath, required String fileName})? saveFile;
  final StorageService? storage;

  @override
  State<TransferPage> createState() => _TransferPageState();
}

class _TransferPageState extends State<TransferPage> {
  final ImagePicker _imagePicker = ImagePicker();
  final List<UploadTaskItem> _tasks = [];
  final Set<String> _seenIncomingIds = {};
  final Set<String> _pendingReceipts = {};
  late final StorageService _storage = widget.storage ?? StorageService();
  late SavedComputer _computer = widget.computer;
  int _connectionVersion = 0;
  final _lookup = TransferCancellation();
  TransferCancellation? _transfer;
  bool _offline = false;
  bool _revoked = false;
  bool _leaving = false;
  bool _showingExit = false;
  bool _selecting = false;
  bool _sendingText = false;
  String _textDraft = '';
  bool _saving = false;
  bool _checkedReceipts = false;
  bool get _active => mounted && !_leaving;
  bool get _hasWork =>
      _tasks.any((t) => t.status == UploadStatus.uploading || t.status == UploadStatus.queued);
  bool get _needsExitConfirmation =>
      _hasWork ||
      _textDraft.trim().isNotEmpty ||
      _tasks.any((t) => t.status == UploadStatus.failed && !t.isIncoming && t.isShareCopy);
  StreamSubscription<List<PendingUploadFile>>? _sharedSub;
  Timer? _outboxPollTimer;
  bool _pollingOutbox = false;
  bool _processingQueue = false;
  int _idSeed = 0;
  DateTime _lastNotifUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    // 首页已接管系统分享事件，只订阅为当前会话建立的单一队列。
    _sharedSub = widget.sharedFiles?.listen(_enqueueFiles);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_active) return;
      _enqueueFiles(widget.initialFiles);
      _startOutboxPolling();
    });
  }

  @override
  void dispose() {
    _leaving = true;
    _lookup.cancel();
    _outboxPollTimer?.cancel();
    if (!_revoked && !_offline) unawaited(widget.transferClient.disconnect(_computer));
    _sharedSub?.cancel();
    _transfer?.cancel();
    for (final task in _tasks.where((e) => e.isShareCopy && e.status != UploadStatus.completed)) {
      NativeBridge.instance.releaseShareCopy(task.filePath);
    }
    super.dispose();
  }

  void _syncProgressNotification(UploadTaskItem task, int doneBytes, double speed) {
    final now = DateTime.now();
    if (now.difference(_lastNotifUpdate).inMilliseconds < 400 && doneBytes < task.totalBytes) {
      return;
    }
    _lastNotifUpdate = now;
    final percent = task.totalBytes > 0 ? ((doneBytes / task.totalBytes) * 100).round().clamp(0, 100) : 0;
    NativeBridge.instance.updateTransferProgress(
      incoming: task.isIncoming,
      progress: percent,
      bytesPerSecond: speed,
    );
  }

  Future<void> _startOutboxPolling() async {
    try {
      _pendingReceipts.addAll(await _storage.pendingReceipts(_computer.deviceId));
    } catch (_) {
      // 本地设置暂时不可读时仍可在本次连接内补发确认。
    }
    if (!_active || _revoked) return;
    _outboxPollTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) => _pollOutboxOnce());
    await _pollOutboxOnce();
  }

  Future<void> _persistReceipts() async {
    try {
      await _storage.setPendingReceipts(_computer.deviceId, _pendingReceipts);
    } catch (_) {
      // 无法写入偏好时不能把已经保存的文件重新下载。
    }
  }

  void _connectionFailed(Object error, {bool verified = false}) {
    if (!_active || _revoked) return;
    // 地址被重新分配后，另一台电脑也会返回未授权。核实原设备仍在这个地址后才结束会话。
    final revoked = error is TransferClientException && error.statusCode == 401 && verified;
    _connectionVersion++;
    if (revoked) {
      _outboxPollTimer?.cancel();
      _transfer?.cancel();
    }
    if (_offline && !revoked) return;
    setState(() {
      _offline = true;
      _revoked = revoked;
    });
  }

  Future<void> _pollOutboxOnce() async {
    if (_pollingOutbox || !_active || _revoked) return;
    _pollingOutbox = true;
    final version = _connectionVersion;
    final reconnecting = _offline;
    try {
      final target = reconnecting
          ? await widget.transferClient.reconnect(
              _computer,
              widget.findComputer?.call(_computer.deviceId),
              clientName: widget.clientName,
              cancellation: _lookup,
            )
          : _computer;
      if (!_active || version != _connectionVersion) return;
      final items = await widget.transferClient.fetchOutbox(
        host: target.lastHost,
        port: target.port,
        token: target.token,
        expectedDeviceId: target.deviceId,
        cancellation: _lookup,
      );
      if (!_active || _revoked || version != _connectionVersion) return;
      if (reconnecting) {
        setState(() {
          _computer = target;
          _offline = false;
        });
        try {
          await _storage.upsertSavedComputer(target);
        } catch (_) {
          // 地址保存失败不影响已经恢复的本次传输。
        }
        if (!_active || version != _connectionVersion) return;
      }
      if (!_checkedReceipts) {
        _checkedReceipts = true;
        final previousCount = _pendingReceipts.length;
        _pendingReceipts.retainAll(items.map((item) => item.id));
        if (_pendingReceipts.length != previousCount) await _persistReceipts();
        if (!_active) return;
      }
      final incoming = items.where((item) => _seenIncomingIds.add(item.id)).toList();
      if (incoming.isNotEmpty) {
        setState(() {
          for (final item in incoming) {
            _idSeed++;
            // 临时路径与远端提供的编号、文件名无关，长中文名称也能接收。
            final temp = 'puar_in_${DateTime.now().microsecondsSinceEpoch}_$_idSeed.part';
            _tasks.insert(
              0,
              UploadTaskItem(
                id: 'task_$_idSeed',
                filePath: '${Directory.systemTemp.path}/$temp',
                fileName: item.fileName,
                totalBytes: item.size,
                isIncoming: true,
                remoteId: item.id,
                savedName: _pendingReceipts.contains(item.id) ? '本机' : null,
              ),
            );
          }
        });
      }
      if (_hasWork) _processQueue();
    } catch (e) {
      if (version == _connectionVersion) _connectionFailed(e, verified: reconnecting);
    } finally {
      _pollingOutbox = false;
    }
  }

  Future<void> _openTextDialog() async {
    if (!_active || _offline || _sendingText) return;
    String? error;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialog, update) {
          Future<void> send() async {
            if (_sendingText || _textDraft.trim().isEmpty || !_active) return;
            if (_offline) {
              update(() => error = _revoked ? '配对已失效，请重新连接' : '连接已断开，请稍后重试');
              return;
            }
            final computer = _computer;
            final route = ModalRoute.of(dialog);
            setState(() => _sendingText = true);
            update(() => error = null);
            try {
              await widget.transferClient.sendText(
                host: computer.lastHost,
                port: computer.port,
                token: computer.token,
                text: _textDraft,
              );
              if (!_active) return;
              _textDraft = '';
              if (dialog.mounted && route?.isCurrent == true) Navigator.of(dialog).pop();
              _toast('已复制到电脑剪贴板');
            } catch (e) {
              if (!_active) return;
              if (e is TransferClientException && (e.statusCode == 401 || e.connectionLost)) {
                _connectionFailed(e);
                if (dialog.mounted && route?.isCurrent == true) Navigator.of(dialog).pop();
                _toast('连接中断，文字已保留');
                return;
              }
              error = e is TransferClientException ? e.message : '文字发送失败，请重试';
              if (!dialog.mounted || route?.isCurrent != true) _toast(error!);
            } finally {
              _sendingText = false;
              if (dialog.mounted) update(() {});
              if (_active) setState(() {});
            }
          }

          return AlertDialog(
            scrollable: true,
            title: const Text('发送到电脑剪贴板'),
            content: TextFormField(
              initialValue: _textDraft,
              autofocus: true,
              readOnly: _sendingText,
              minLines: 3,
              maxLines: 6,
              decoration: InputDecoration(
                hintText: '输入或粘贴文字',
                border: const OutlineInputBorder(),
                errorText: error,
                errorMaxLines: 3,
              ),
              onChanged: (value) => update(() {
                _textDraft = value;
                error = null;
              }),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(_sendingText ? '关闭' : '取消')),
              FilledButton(
                onPressed: _sendingText || _textDraft.trim().isEmpty ? null : send,
                child: Text(_sendingText ? '发送中…' : '发送并复制'),
              ),
            ],
          );
        },
      ),
    );
    if (_active) setState(() {});
  }

  Future<void> _pickMedia() async {
    if (_selecting || _revoked) return;
    setState(() => _selecting = true);
    try {
      final picked = await _imagePicker.pickMultipleMedia();
      if (!_active || picked.isEmpty) return;
      final list = <PendingUploadFile>[];
      for (final xfile in picked) {
        final file = File(xfile.path);
        if (!await file.exists()) continue;
        final size = await file.length();
        final name = xfile.name.isNotEmpty ? xfile.name : file.uri.pathSegments.last;
        list.add(PendingUploadFile(path: xfile.path, name: name, size: size));
      }
      if (list.length < picked.length) _toast('部分照片或视频无法读取，请重新选择');
      _enqueueFiles(list);
    } catch (_) {
      _toast('无法打开相册，请检查相册访问权限');
    } finally {
      if (_active) setState(() => _selecting = false);
    }
  }

  Future<void> _pickFiles() async {
    if (_selecting || _revoked) return;
    setState(() => _selecting = true);
    try {
      final picked = await FilePicker.pickFiles(type: FileType.any);
      if (!_active || picked.isEmpty) return;
      final list = <PendingUploadFile>[];
      for (final item in picked) {
        final path = item.path;
        if (path == null || path.isEmpty) continue;
        final file = File(path);
        if (!await file.exists()) continue;
        final size = await file.length();
        list.add(PendingUploadFile(path: path, name: item.name, size: size));
      }
      if (list.length < picked.length) _toast('部分文件无法读取，请重新选择');
      _enqueueFiles(list);
    } catch (_) {
      _toast('无法读取文件，请重新选择');
    } finally {
      if (_active) setState(() => _selecting = false);
    }
  }

  void _enqueueFiles(List<PendingUploadFile> files) {
    if (!_active || files.isEmpty) return;
    setState(() {
      for (final file in files) {
        _tasks.insert(
          0,
          UploadTaskItem(
            id: TransferProtocol.newUploadId(),
            filePath: file.path,
            fileName: file.name,
            totalBytes: file.size,
            isShareCopy: file.isShareCopy,
          ),
        );
      }
    });
    _processQueue();
  }

  Future<void> _processQueue() async {
    if (_processingQueue || !_active || _offline) return;
    _processingQueue = true;
    try {
      await NativeBridge.instance.beginTransfer();
      while (_active && !_offline) {
        final nextIndex = _tasks.lastIndexWhere((item) => item.status == UploadStatus.queued);
        if (nextIndex < 0) break;
        final task = _tasks[nextIndex];
        final cancellation = TransferCancellation();
        _transfer = cancellation;
        setState(() {
          task.status = UploadStatus.uploading;
          task.sentBytes = task.savedName == null ? 0 : task.totalBytes;
          task.bytesPerSecond = 0;
          task.errorMessage = null;
        });
        void progress(int bytes, double speed) {
          if (!_active || cancellation.cancelled) return;
          _syncProgressNotification(task, bytes, speed);
          setState(() {
            task.sentBytes = bytes;
            task.bytesPerSecond = speed;
          });
        }

        try {
          if (task.isIncoming) {
            await _receive(task, cancellation, progress);
          } else {
            final retry = task.attempted;
            task.attempted = true;
            task.savedName = await widget.transferClient.uploadFileStream(
              uploadId: task.id,
              expectedSize: task.totalBytes,
              retry: retry,
              host: _computer.lastHost,
              port: _computer.port,
              token: _computer.token,
              filePath: task.filePath,
              fileName: task.fileName,
              clientName: widget.clientName,
              onProgress: progress,
              cancellation: cancellation,
            );
            if (task.isShareCopy) NativeBridge.instance.releaseShareCopy(task.filePath);
          }
          if (!_active) return;
          setState(() {
            task.status = UploadStatus.completed;
            task.sentBytes = task.totalBytes;
          });
        } catch (e) {
          if (!_active) return;
          if (!cancellation.cancelled &&
              e is TransferClientException &&
              (e.statusCode == 401 || e.connectionLost)) {
            _connectionFailed(e);
          }
          setState(() {
            task.status = UploadStatus.failed;
            task.errorMessage = _transferError(task, cancellation, e);
          });
        } finally {
          _transfer = null;
        }
      }
    } finally {
      _processingQueue = false;
      await NativeBridge.instance.endTransfer();
    }
  }

  String _transferError(UploadTaskItem task, TransferCancellation cancellation, Object error) {
    if (task.isIncoming && task.savedName != null) return '文件已保存，等待确认';
    if (_revoked) return '配对已失效，请重新连接';
    if (cancellation.cancelled) return '已取消';
    if (error is TransferClientException) return error.message;
    return task.isIncoming ? '保存失败，请检查存储空间' : '文件发送失败，请重试';
  }

  Future<void> _receive(
    UploadTaskItem task,
    TransferCancellation cancellation,
    void Function(int, double) progress,
  ) async {
    final id = task.remoteId!;
    final computer = _computer;
    if (task.savedName == null) {
      await widget.transferClient.downloadOutboxFile(
        host: computer.lastHost,
        port: computer.port,
        token: computer.token,
        itemId: id,
        destinationPath: task.filePath,
        expectedSize: task.totalBytes,
        onProgress: progress,
        cancellation: cancellation,
      );
      if (!_active || cancellation.cancelled) {
        try {
          await File(task.filePath).delete();
        } on FileSystemException {
          // 系统可能已移除此临时文件。
        }
        throw const TransferClientException('已取消');
      }
      setState(() => _saving = true);
      try {
        final save = widget.saveFile ?? NativeBridge.instance.saveDownloadedFile;
        task.savedName = await save(sourcePath: task.filePath, fileName: task.fileName);
        _pendingReceipts.add(id);
        await _persistReceipts();
      } finally {
        _saving = false;
        if (_active) setState(() {});
      }
    }

    // 只有系统确实保存成功后才能签收。确认丢失时，重试仅发送回执。
    if (!_active || _revoked) throw const TransferClientException('等待确认');
    await widget.transferClient.ackOutboxItem(
      host: _computer.lastHost,
      port: _computer.port,
      token: _computer.token,
      itemId: id,
    );
    _pendingReceipts.remove(id);
    await _persistReceipts();
  }

  void _cancelTask(UploadTaskItem task) {
    if (task.status == UploadStatus.uploading) {
      _transfer?.cancel();
    } else {
      if (task.isShareCopy) NativeBridge.instance.releaseShareCopy(task.filePath);
      setState(() => _tasks.remove(task));
    }
  }

  Future<void> _requestExit() async {
    if (_showingExit || !_active) return;
    if (_saving) {
      _toast('正在保存文件，请稍候');
      return;
    }
    _showingExit = true;
    final hasText = _textDraft.trim().isNotEmpty;
    final leave =
        !_needsExitConfirmation ||
        await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: Text(_hasWork ? '结束传输？' : '离开快传？'),
                content: Text(
                  [
                    if (_hasWork) '离开会取消正在传输和排队的文件。',
                    if (!_hasWork && _tasks.any((t) => t.isShareCopy && t.status == UploadStatus.failed))
                      '尚未发出的分享文件将从队列移除。',
                    if (hasText) '尚未发送的文字会丢失。',
                  ].join(),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: Text(_hasWork ? '继续传输' : '留下'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: Text(
                      _hasWork ? '结束传输' : '离开',
                      style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                    ),
                  ),
                ],
              ),
            ) ==
            true;
    _showingExit = false;
    if (!mounted || _leaving || !leave || _saving) return;
    _leaving = true;
    _lookup.cancel();
    _transfer?.cancel();
    Navigator.of(context).pop();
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
    if (!_active) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  bool get _hasCompleted => _tasks.any((e) => e.status == UploadStatus.completed);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = !_selecting && !_revoked;
    final ordered = [
      for (final status in [
        UploadStatus.uploading,
        UploadStatus.queued,
        UploadStatus.failed,
        UploadStatus.completed,
      ])
        ...((status == UploadStatus.queued ? _tasks.reversed : _tasks).where(
          (item) => item.status == status,
        )),
    ];
    return PopScope(
      canPop: !_needsExitConfirmation,
      onPopInvokedWithResult: (popped, _) {
        if (popped) {
          _leaving = true;
          _lookup.cancel();
          _transfer?.cancel();
        } else {
          _requestExit();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          toolbarHeight: MediaQuery.textScalerOf(context).scale(16) > 22 ? 82 : 60,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _computer.deviceName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
              Text(
                '保存至电脑「${_computer.saveDirName}」',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.normal,
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: '发送文字',
              icon: const Icon(Icons.text_snippet_outlined),
              onPressed: _offline || _sendingText ? null : _openTextDialog,
            ),
            if (_hasCompleted)
              IconButton(
                tooltip: '清除已完成',
                onPressed: _clearCompleted,
                icon: const Icon(Icons.playlist_remove_rounded),
              ),
          ],
        ),
        body: SafeArea(
          bottom: false,
          child: CustomScrollView(
            slivers: [
              if (_offline)
                SliverToBoxAdapter(
                  child: Container(
                    margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    padding: const EdgeInsets.only(left: 14, right: 6),
                    decoration: BoxDecoration(
                      color: colors.errorContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.wifi_off_rounded, size: 18, color: colors.onErrorContainer),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _revoked ? '配对已失效，请重新连接' : '连接中断，正在重连…',
                            style: TextStyle(fontSize: 13, color: colors.onErrorContainer),
                          ),
                        ),
                        TextButton(
                          onPressed: _revoked ? _requestExit : _pollOutboxOnce,
                          child: Text(
                            _revoked ? '返回' : '重试',
                            style: TextStyle(color: colors.onErrorContainer),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (ordered.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 22),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 64,
                            height: 64,
                            decoration: BoxDecoration(
                              color: colors.primary.withValues(alpha: 0.11),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Icon(Icons.swap_vert_rounded, size: 32, color: colors.primary),
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            '选择文件发到电脑',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '电脑发来的文件会自动保存',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  sliver: SliverList.separated(
                    itemCount: ordered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) => _buildTaskRow(context, ordered[index]),
                  ),
                ),
            ],
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
            child: Row(
              children: [
                Expanded(
                  flex: 6,
                  child: FilledButton.icon(
                    onPressed: enabled ? _pickMedia : null,
                    icon: const Icon(Icons.photo_library_outlined, size: 20),
                    label: const Text('相册与视频', textAlign: TextAlign.center),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 5,
                  child: OutlinedButton.icon(
                    onPressed: enabled ? _pickFiles : null,
                    icon: const Icon(Icons.folder_open_outlined, size: 20),
                    label: const Text('文件'),
                  ),
                ),
              ],
            ),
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
        detail = task.savedName != null
            ? '已保存，正在确认…'
            : _saving
            ? '正在保存…'
            : '${task.isIncoming ? '接收中' : '发送中'} · ${SizeFormatter.formatBytes(task.sentBytes)} / ${SizeFormatter.formatBytes(task.totalBytes)} · ${SizeFormatter.formatSpeed(task.bytesPerSecond)}';
        detailColor = colors.primary;
      case UploadStatus.completed:
        detail = task.isIncoming
            ? '已存入${task.savedName ?? '下载'} · ${SizeFormatter.formatBytes(task.totalBytes)}'
            : task.savedName != null && task.savedName != task.fileName
            ? '电脑已另存为 ${task.savedName}'
            : '已发送 · ${SizeFormatter.formatBytes(task.totalBytes)}';
        detailColor = colors.primary;
      case UploadStatus.failed:
        detail = task.errorMessage ?? (task.isIncoming ? '接收失败' : '发送失败');
        detailColor = colors.error;
    }

    return Card(
      key: ValueKey(task.id),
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
                  child: Tooltip(
                    message: task.fileName,
                    child: Text(
                      task.fileName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500),
                    ),
                  ),
                ),
                if (task.status == UploadStatus.completed)
                  Icon(Icons.check_rounded, size: 18, color: colors.primary)
                else if (task.status == UploadStatus.failed && !_revoked)
                  TextButton(
                    onPressed: () => _retry(task),
                    child: Text(task.savedName != null ? '补发确认' : '重试'),
                  )
                else if (task.savedName == null && !(task.status == UploadStatus.uploading && _saving))
                  IconButton(
                    tooltip: task.status == UploadStatus.queued ? '移除' : '取消传输',
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () => _cancelTask(task),
                  ),
              ],
            ),
            if (task.status == UploadStatus.uploading && task.savedName == null) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(value: _saving ? null : task.progress, minHeight: 4),
              ),
            ],
            const SizedBox(height: 6),
            Text(
              detail,
              maxLines: 3,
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
