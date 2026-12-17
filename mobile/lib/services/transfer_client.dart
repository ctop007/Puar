import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/transfer_models.dart';

/// 局域网传输请求异常，包含适合直接展示给用户的中文错误原因。
class TransferClientException implements Exception {
  final String message;
  final int? statusCode;
  final bool connectionLost;

  const TransferClientException(this.message, {this.statusCode, this.connectionLost = false});

  @override
  String toString() => message;
}

/// 每次配对、重连或文件传输独占自己的取消状态，不影响并行的其他操作。
class TransferCancellation {
  HttpClient? _client;
  bool _cancelled = false;

  bool get cancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
    _client = null;
  }

  void throwIfCancelled() {
    if (_cancelled) throw const TransferClientException('已取消');
  }

  void _attach(HttpClient client) {
    throwIfCancelled();
    _client = client;
  }
}

/// 电脑端基础公开信息。
class ComputerPublicInfo {
  final String deviceId;
  final String deviceName;
  final bool requiresPasscode;

  const ComputerPublicInfo({
    required this.deviceId,
    required this.deviceName,
    required this.requiresPasscode,
  });
}

/// 电脑端 Ping 验证结果。
class PingResult {
  final String deviceId;
  final String deviceName;
  final String saveDirName;
  final String? editableClientName;

  const PingResult({
    required this.deviceId,
    required this.deviceName,
    required this.saveDirName,
    this.editableClientName,
  });
}

/// 基于 dart:io HttpClient 的高速流式局域网传输客户端。
class TransferClient {
  TransferClient({this.idleTimeout = const Duration(seconds: 60)});

  final Duration idleTimeout;

  /// 从候选 IP 列表中快速探测首个可达的电脑地址（适配多网卡或代理环境）。
  Future<String> findReachableHost(
    List<String> hosts,
    int port, {
    String? expectedDeviceId,
    TransferCancellation? cancellation,
  }) async {
    final candidates = <String>[];
    for (final h in hosts) {
      final trimmed = h.trim();
      if (trimmed.isNotEmpty && !candidates.contains(trimmed)) {
        candidates.add(trimmed);
      }
    }
    if (candidates.isEmpty) {
      throw const TransferClientException('没有可用的电脑局域网地址');
    }

    for (final host in candidates) {
      cancellation?.throwIfCancelled();
      try {
        // 地址可能因路由器重新分配而指向另一台电脑，发送配对信息前先核对设备。
        if (expectedDeviceId != null) {
          final info = await fetchInfo(host, port, cancellation: cancellation);
          if (info.deviceId == expectedDeviceId) return host;
          continue;
        }
        final socket = await Socket.connect(host, port, timeout: const Duration(milliseconds: 1200));
        socket.destroy();
        cancellation?.throwIfCancelled();
        return host;
      } catch (_) {
        cancellation?.throwIfCancelled();
      }
    }
    throw TransferClientException('无法连接到 ${candidates.first}:$port，请确认手机与电脑在同一局域网且已开启快传');
  }

  /// 获取电脑端公开信息（用于手动 IP 连接前检查是否需要密码）。
  Future<ComputerPublicInfo> fetchInfo(String host, int port, {TransferCancellation? cancellation}) async {
    final json = await _requestJson(
      method: 'GET',
      host: host,
      port: port,
      path: '/api/info',
      cancellation: cancellation,
      timeout: const Duration(seconds: 4),
    );
    final deviceId = (json['deviceId'] as String?)?.trim() ?? '';
    final deviceName = (json['deviceName'] as String?)?.trim() ?? 'Mac 电脑';
    if (deviceId.isEmpty) {
      throw const TransferClientException('目标设备不是有效的 Puar 快传服务');
    }
    return ComputerPublicInfo(
      deviceId: deviceId,
      deviceName: deviceName,
      requiresPasscode: json['requiresPasscode'] != false,
    );
  }

  /// 校验已保存的信任凭证是否有效。
  Future<PingResult> ping({
    required String host,
    required int port,
    required String token,
    TransferCancellation? cancellation,
  }) async {
    final json = await _requestJson(
      method: 'GET',
      host: host,
      port: port,
      path: '/api/ping',
      cancellation: cancellation,
      headers: {'Authorization': 'Bearer $token'},
      timeout: const Duration(seconds: 4),
    );
    return PingResult(
      deviceId: (json['deviceId'] as String?) ?? '',
      deviceName: (json['deviceName'] as String?) ?? 'Mac 电脑',
      saveDirName: (json['saveDirName'] as String?) ?? '下载',
      editableClientName: json['canRename'] == true ? json['clientName'] as String? : null,
    );
  }

  /// 路由器可能重新分配地址，电脑也可能改用新端口。先核对公开设备标识，再使用已保存的凭证。
  Future<SavedComputer> reconnect(
    SavedComputer previous,
    DiscoveredComputer? discovered, {
    String? clientName,
    TransferCancellation? cancellation,
  }) async {
    final nearby = discovered?.deviceId == previous.deviceId ? discovered : null;
    final candidates = <(String, int)>{
      if (nearby != null) ...[
        (nearby.host, nearby.port),
        for (final host in nearby.hosts) (host, nearby.port),
      ],
      (previous.lastHost, previous.port),
      for (final host in previous.hosts) (host, previous.port),
    };
    for (final (host, port) in candidates) {
      cancellation?.throwIfCancelled();
      if (host.isEmpty) continue;
      try {
        final info = await fetchInfo(host, port, cancellation: cancellation);
        if (info.deviceId != previous.deviceId) continue;
        final reply = await ping(host: host, port: port, token: previous.token, cancellation: cancellation);
        if (reply.deviceId != previous.deviceId) continue;
        // 旧版电脑没有改名接口。仅在核实身份且确有修改时同步，正常重连无需增加请求。
        final name = clientName?.trim() ?? '';
        if (reply.editableClientName != null && name.isNotEmpty && name != reply.editableClientName) {
          final renamed = await _requestJson(
            method: 'POST',
            host: host,
            port: port,
            path: '/api/device/name',
            cancellation: cancellation,
            headers: {'Authorization': 'Bearer ${previous.token}'},
            body: {'deviceId': previous.deviceId, 'clientName': name},
            timeout: const Duration(seconds: 4),
          );
          if (renamed['deviceId'] != previous.deviceId) continue;
        }
        return previous.copyWith(
          lastHost: host,
          port: port,
          deviceName: reply.deviceName,
          saveDirName: reply.saveDirName,
          hosts: {
            host,
            for (final address in candidates)
              if (address.$2 == port) address.$1,
          }.toList(),
          lastConnectedAt: DateTime.now(),
        );
      } on TransferClientException catch (e) {
        cancellation?.throwIfCancelled();
        if (e.statusCode == 401) rethrow;
      }
    }
    throw const TransferClientException('暂时找不到原电脑，请检查 Wi-Fi 和快传开关', connectionLost: true);
  }

  /// 使用二维码完成配对，换取长期免密凭证。
  Future<SavedComputer> pairWithQr({
    required QrPairPayload payload,
    required String clientId,
    required String clientName,
    TransferCancellation? cancellation,
  }) async {
    final reachableHost = await findReachableHost(
      payload.hosts,
      payload.port,
      expectedDeviceId: payload.deviceId,
      cancellation: cancellation,
    );
    final json = await _requestJson(
      method: 'POST',
      host: reachableHost,
      port: payload.port,
      path: '/api/pair',
      cancellation: cancellation,
      body: {'mode': 'qr', 'qrCode': payload.qrCode, 'clientId': clientId, 'clientName': clientName},
      timeout: const Duration(seconds: 6),
    );
    return _buildSavedComputer(json, reachableHost, payload.hosts, payload.port, payload.deviceId);
  }

  /// 使用电脑端设置的密码（或免密模式）完成配对并保存长期凭证。
  Future<SavedComputer> pairWithPasscode({
    required List<String> hosts,
    required int port,
    required String? passcode,
    String? expectedDeviceId,
    required String clientId,
    required String clientName,
    TransferCancellation? cancellation,
  }) async {
    final reachableHost = await findReachableHost(
      hosts,
      port,
      expectedDeviceId: expectedDeviceId,
      cancellation: cancellation,
    );
    final hasPasscode = passcode != null && passcode.trim().isNotEmpty;
    final json = await _requestJson(
      method: 'POST',
      host: reachableHost,
      port: port,
      path: '/api/pair',
      cancellation: cancellation,
      body: {
        'mode': hasPasscode ? 'passcode' : 'open',
        if (hasPasscode) 'passcode': passcode.trim(),
        'clientId': clientId,
        'clientName': clientName,
      },
      timeout: const Duration(seconds: 6),
    );
    return _buildSavedComputer(json, reachableHost, hosts, port, expectedDeviceId);
  }

  /// 以分块流式方式上传文件（支持 GB 级录屏视频，零整文件内存占用）。
  Future<String> uploadFileStream({
    required String host,
    required int port,
    required String token,
    required String filePath,
    required String fileName,
    required String clientName,
    required void Function(int sentBytes, double bytesPerSecond) onProgress,
    TransferCancellation? cancellation,
    String? uploadId,
    int? expectedSize,
    bool retry = false,
  }) async {
    final taskId = uploadId ?? TransferProtocol.newUploadId();
    if (retry && uploadId != null && expectedSize != null) {
      if (cancellation?.cancelled == true) throw const TransferClientException('已取消');
      try {
        final receipt = await _requestJson(
          method: 'GET',
          host: host,
          port: port,
          path: '/api/upload/receipt',
          headers: {
            'Authorization': 'Bearer $token',
            'X-Upload-ID': taskId,
            'X-File-Name': Uri.encodeComponent(fileName),
            'X-File-Size': expectedSize.toString(),
          },
        );
        if (receipt['received'] == true && receipt['bytes'] == expectedSize) {
          onProgress(expectedSize, 0);
          return (receipt['savedName'] as String?) ?? fileName;
        }
      } on TransferClientException catch (error) {
        if (error.statusCode != 404) rethrow; // 旧版电脑还没有回执查询接口。
      }
    }
    if (cancellation?.cancelled == true) throw const TransferClientException('已取消');
    final file = File(filePath);
    if (!await file.exists()) {
      throw const TransferClientException('本地文件不存在或已被移除');
    }
    final totalBytes = await file.length();
    if (expectedSize != null && totalBytes != expectedSize) {
      throw const TransferClientException('文件大小已变化，请重新选择');
    }
    final httpClient = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    Timer? idleTimer;
    bool timedOut = false;
    void resetIdleTimer() {
      idleTimer?.cancel();
      idleTimer = Timer(idleTimeout, () {
        timedOut = true;
        httpClient.close(force: true);
      });
    }

    try {
      cancellation?._attach(httpClient);
      resetIdleTimer();
      final uri = Uri(scheme: 'http', host: host, port: port, path: '/api/upload');
      final request = await httpClient.postUrl(uri);
      request.followRedirects = false;
      request.contentLength = totalBytes;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/octet-stream');
      request.headers.set('X-Upload-ID', taskId);
      request.headers.set('X-File-Name', Uri.encodeComponent(fileName));
      request.headers.set('X-File-Size', totalBytes.toString());
      request.headers.set('X-Device-Name', Uri.encodeComponent(clientName));

      int sent = 0;
      final startTime = DateTime.now();
      DateTime lastReport = DateTime.fromMillisecondsSinceEpoch(0);

      final progressStream = file.openRead().transform<List<int>>(
        StreamTransformer.fromHandlers(
          handleData: (chunk, sink) {
            sink.add(chunk);
            sent += chunk.length;
            final now = DateTime.now();
            if (now.difference(lastReport).inMilliseconds >= 100 || sent >= totalBytes) {
              resetIdleTimer();
              lastReport = now;
              final elapsedSec = now.difference(startTime).inMilliseconds / 1000.0;
              final speed = elapsedSec > 0.05 ? sent / elapsedSec : 0.0;
              onProgress(sent, speed);
            }
          },
        ),
      );

      await request.addStream(progressStream);
      resetIdleTimer();
      final response = await request.close().timeout(idleTimeout);
      final responseText = await utf8.decoder.bind(response).join().timeout(idleTimeout);
      final decoded = _tryDecodeMap(responseText);

      if (response.statusCode == 200 && decoded?['ok'] == true) {
        if (decoded?['bytes'] != null && decoded?['bytes'] != totalBytes) {
          throw const TransferClientException('电脑接收的文件大小不一致，请重试');
        }
        final elapsedSec = DateTime.now().difference(startTime).inMilliseconds / 1000.0;
        final finalSpeed = elapsedSec > 0.05 ? totalBytes / elapsedSec : 0.0;
        onProgress(totalBytes, finalSpeed);
        return (decoded?['savedName'] as String?) ?? fileName;
      }
      final error = (decoded?['error'] as String?) ?? '上传失败（状态码 ${response.statusCode}）';
      throw TransferClientException(error, statusCode: response.statusCode);
    } on TransferClientException {
      rethrow;
    } catch (e) {
      if (cancellation?.cancelled == true) throw const TransferClientException('已取消');
      if (timedOut || e is TimeoutException) {
        throw const TransferClientException('发送超时，请重试', connectionLost: true);
      }
      if (e is FileSystemException) throw const TransferClientException('无法读取文件，请重新选择');
      throw const TransferClientException('发送中断，请检查连接后重试', connectionLost: true);
    } finally {
      idleTimer?.cancel();
      cancellation?._client = null;
      httpClient.close(force: true);
    }
  }

  /// 仅发送用户主动输入的文本，不读取手机剪贴板。
  Future<void> sendText({
    required String host,
    required int port,
    required String token,
    required String text,
  }) async {
    if (text.trim().isEmpty) throw const TransferClientException('请输入要发送的文字');
    final body = {'text': text};
    if (utf8.encode(jsonEncode(body)).length > 64 * 1024) {
      throw const TransferClientException('文字过长，请分段发送');
    }
    await _requestJson(
      method: 'POST',
      host: host,
      port: port,
      path: '/api/text',
      headers: {'Authorization': 'Bearer $token'},
      body: body,
    );
  }

  Future<void> disconnect(SavedComputer computer) async {
    try {
      await _requestJson(
        method: 'POST',
        host: computer.lastHost,
        port: computer.port,
        path: '/api/disconnect',
        headers: {'Authorization': 'Bearer ${computer.token}'},
        timeout: const Duration(seconds: 2),
      );
    } catch (_) {
      // 旧版电脑和断网场景由心跳超时清理。
    }
  }

  /// 查询电脑端待发往手机的文件队列，同时向电脑上报手机当前在线。
  Future<List<IncomingComputerFile>> fetchOutbox({
    String? expectedDeviceId,
    TransferCancellation? cancellation,
    required String host,
    required int port,
    required String token,
  }) async {
    final json = await _requestJson(
      method: 'GET',
      host: host,
      port: port,
      path: '/api/outbox',
      cancellation: cancellation,
      headers: {'Authorization': 'Bearer $token'},
      timeout: const Duration(seconds: 4),
    );
    if (expectedDeviceId != null && json['deviceId'] != null && json['deviceId'] != expectedDeviceId) {
      throw const TransferClientException('电脑地址已变化，请重新连接', connectionLost: true);
    }
    final raw = json['items'];
    if (raw is! List) return const [];
    final items = <IncomingComputerFile>[];
    for (final entry in raw) {
      if (entry is Map<String, dynamic>) {
        final parsed = IncomingComputerFile.fromJson(entry);
        if (parsed != null) items.add(parsed);
      }
    }
    return items;
  }

  /// 流式下载电脑发来的文件到本地路径，避免大文件占满手机内存。
  Future<void> downloadOutboxFile({
    required String host,
    required int port,
    required String token,
    required String itemId,
    required String destinationPath,
    required void Function(int receivedBytes, double bytesPerSecond) onProgress,
    int? expectedSize,
    TransferCancellation? cancellation,
  }) async {
    final httpClient = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    final destFile = File(destinationPath);
    RandomAccessFile? handle;
    bool created = false;
    bool complete = false;
    try {
      cancellation?._attach(httpClient);
      final uri = Uri(
        scheme: 'http',
        host: host,
        port: port,
        path: '/api/outbox/download',
        queryParameters: {'id': itemId},
      );
      final request = await httpClient.getUrl(uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final response = await request.close().timeout(idleTimeout);
      if (response.statusCode != 200) {
        final bodyText = await utf8.decoder.bind(response).join().timeout(idleTimeout);
        final decoded = _tryDecodeMap(bodyText);
        final error = (decoded?['error'] as String?) ?? '下载失败（状态码 ${response.statusCode}）';
        throw TransferClientException(error, statusCode: response.statusCode);
      }

      final length = response.contentLength;
      if (expectedSize != null && length >= 0 && length != expectedSize) {
        throw const TransferClientException('电脑上的文件大小有变化，请重新发送');
      }
      final total = expectedSize ?? length;
      await destFile.parent.create(recursive: true);
      // 只有自己独占新建的临时文件才能写入和清理，重名与鉴权失败都不能影响已有文件。
      await destFile.create(exclusive: true);
      created = true;
      handle = await destFile.open(mode: FileMode.writeOnly);
      final watch = Stopwatch()..start();
      int received = 0;
      int lastReport = -100;
      double speed() => watch.elapsedMilliseconds > 50 ? received * 1000 / watch.elapsedMilliseconds : 0.0;
      await for (final chunk in response.timeout(idleTimeout)) {
        if (cancellation?.cancelled == true) throw const TransferClientException('已取消');
        if (total >= 0 && received + chunk.length > total) {
          throw const TransferClientException('文件大小不符，请重新发送');
        }
        // 等待磁盘写完再读取下一块，存储慢时也不会把大文件堆进内存。
        await handle.writeFrom(chunk);
        received += chunk.length;
        if (watch.elapsedMilliseconds - lastReport >= 100) {
          lastReport = watch.elapsedMilliseconds;
          onProgress(received, speed());
        }
      }
      if (total >= 0 && received != total) throw const TransferClientException('文件接收不完整，请重试');
      await handle.flush();
      await handle.close();
      handle = null;
      if (cancellation?.cancelled == true) throw const TransferClientException('已取消');
      onProgress(received, speed());
      complete = true;
    } on TransferClientException {
      rethrow;
    } on TimeoutException {
      throw const TransferClientException('接收超时，请重试', connectionLost: true);
    } on FileSystemException {
      throw const TransferClientException('无法写入文件，请检查存储空间');
    } catch (_) {
      if (cancellation?.cancelled == true) throw const TransferClientException('已取消');
      throw const TransferClientException('接收中断，请检查连接后重试', connectionLost: true);
    } finally {
      cancellation?._client = null;
      httpClient.close(force: true);
      try {
        await handle?.close();
      } on FileSystemException {
        // 关闭失败时仍需尝试清理不完整的临时文件。
      }
      if (created && !complete) {
        try {
          await destFile.delete();
        } on FileSystemException {
          // 文件已被系统清理。
        }
      }
    }
  }

  /// 向电脑端确认文件已成功接收并落盘。
  Future<void> ackOutboxItem({
    required String host,
    required int port,
    required String token,
    required String itemId,
  }) async {
    await _requestJson(
      method: 'POST',
      host: host,
      port: port,
      path: '/api/outbox/ack',
      headers: {'Authorization': 'Bearer $token'},
      body: {'id': itemId},
      timeout: const Duration(seconds: 4),
    );
  }

  SavedComputer _buildSavedComputer(
    Map<String, dynamic> json,
    String host,
    List<String> allHosts,
    int port,
    String? expectedDeviceId,
  ) {
    final token = (json['token'] as String?)?.trim() ?? '';
    final deviceId = (json['deviceId'] as String?)?.trim() ?? '';
    final deviceName = (json['deviceName'] as String?)?.trim() ?? 'Mac 电脑';
    final saveDirName = (json['saveDirName'] as String?)?.trim() ?? '下载';
    if (token.isEmpty || deviceId.isEmpty) {
      throw const TransferClientException('电脑端未返回有效配对凭证');
    }
    if (expectedDeviceId != null && deviceId != expectedDeviceId) {
      throw const TransferClientException('配对的电脑已变化，请重新扫码');
    }
    final mergedHosts = <String>[host];
    for (final item in allHosts) {
      if (item.isNotEmpty && !mergedHosts.contains(item)) {
        mergedHosts.add(item);
      }
    }
    return SavedComputer(
      deviceId: deviceId,
      deviceName: deviceName,
      lastHost: host,
      hosts: mergedHosts,
      port: port,
      token: token,
      saveDirName: saveDirName,
      lastConnectedAt: DateTime.now(),
    );
  }

  Future<Map<String, dynamic>> _requestJson({
    required String method,
    required String host,
    required int port,
    required String path,
    Map<String, String>? headers,
    Map<String, dynamic>? body,
    TransferCancellation? cancellation,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final httpClient = HttpClient()..connectionTimeout = timeout;
    try {
      cancellation?._attach(httpClient);
      final uri = Uri(scheme: 'http', host: host, port: port, path: path);
      final request = await httpClient.openUrl(method, uri).timeout(timeout);
      cancellation?.throwIfCancelled();
      request.followRedirects = false;
      headers?.forEach((k, v) => request.headers.set(k, v));
      if (body != null) {
        final encoded = utf8.encode(jsonEncode(body));
        request.headers.contentType = ContentType.json;
        request.contentLength = encoded.length;
        request.add(encoded);
      }
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join().timeout(timeout);
      cancellation?.throwIfCancelled();
      final decoded = _tryDecodeMap(text);
      if (response.statusCode == 200 && decoded != null && decoded['ok'] == true) {
        return decoded;
      }
      final error = (decoded?['error'] as String?) ?? '请求失败（状态码 ${response.statusCode}）';
      throw TransferClientException(error, statusCode: response.statusCode);
    } on TransferClientException {
      rethrow;
    } on TimeoutException {
      cancellation?.throwIfCancelled();
      throw const TransferClientException('连接超时，请确认与电脑在同一局域网', connectionLost: true);
    } on SocketException {
      cancellation?.throwIfCancelled();
      throw const TransferClientException('无法连接电脑，请检查 Wi-Fi 和快传开关', connectionLost: true);
    } on HttpException {
      cancellation?.throwIfCancelled();
      throw const TransferClientException('连接中断，请重试', connectionLost: true);
    } on FormatException {
      throw const TransferClientException('电脑返回的数据无效，请重新连接');
    } on StateError {
      cancellation?.throwIfCancelled();
      rethrow;
    } finally {
      if (identical(cancellation?._client, httpClient)) cancellation?._client = null;
      httpClient.close(force: true);
    }
  }

  Map<String, dynamic>? _tryDecodeMap(String text) {
    try {
      final value = jsonDecode(text);
      return value is Map<String, dynamic> ? value : null;
    } catch (_) {
      return null;
    }
  }
}
