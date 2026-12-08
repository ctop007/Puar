import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/transfer_models.dart';

/// 局域网传输请求异常，包含适合直接展示给用户的中文错误原因。
class TransferClientException implements Exception {
  final String message;
  final int? statusCode;

  const TransferClientException(this.message, {this.statusCode});

  @override
  String toString() => message;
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

  const PingResult({
    required this.deviceId,
    required this.deviceName,
    required this.saveDirName,
  });
}

/// 基于 dart:io HttpClient 的高速流式局域网传输客户端。
class TransferClient {
  /// 从候选 IP 列表中快速探测首个可达的电脑地址（适配多网卡或代理环境）。
  Future<String> findReachableHost(List<String> hosts, int port) async {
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
      try {
        final socket = await Socket.connect(
          host,
          port,
          timeout: const Duration(milliseconds: 1200),
        );
        socket.destroy();
        return host;
      } catch (_) {}
    }
    throw TransferClientException('无法连接到 ${candidates.first}:$port，请确认手机与电脑在同一局域网且已开启快传');
  }

  /// 获取电脑端公开信息（用于手动 IP 连接前检查是否需要密码）。
  Future<ComputerPublicInfo> fetchInfo(String host, int port) async {
    final json = await _requestJson(
      method: 'GET',
      host: host,
      port: port,
      path: '/api/info',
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
  }) async {
    final json = await _requestJson(
      method: 'GET',
      host: host,
      port: port,
      path: '/api/ping',
      headers: {'Authorization': 'Bearer $token'},
      timeout: const Duration(seconds: 4),
    );
    return PingResult(
      deviceId: (json['deviceId'] as String?) ?? '',
      deviceName: (json['deviceName'] as String?) ?? 'Mac 电脑',
      saveDirName: (json['saveDirName'] as String?) ?? '下载',
    );
  }

  /// 使用二维码完成配对，换取长期免密凭证。
  Future<SavedComputer> pairWithQr({
    required QrPairPayload payload,
    required String clientId,
    required String clientName,
  }) async {
    final reachableHost = await findReachableHost(payload.hosts, payload.port);
    final json = await _requestJson(
      method: 'POST',
      host: reachableHost,
      port: payload.port,
      path: '/api/pair',
      body: {
        'mode': 'qr',
        'qrCode': payload.qrCode,
        'clientId': clientId,
        'clientName': clientName,
      },
      timeout: const Duration(seconds: 6),
    );
    return _buildSavedComputer(json, reachableHost, payload.hosts, payload.port);
  }

  /// 使用电脑端设置的密码（或免密模式）完成配对并保存长期凭证。
  Future<SavedComputer> pairWithPasscode({
    required List<String> hosts,
    required int port,
    required String? passcode,
    required String clientId,
    required String clientName,
  }) async {
    final reachableHost = await findReachableHost(hosts, port);
    final hasPasscode = passcode != null && passcode.trim().isNotEmpty;
    final json = await _requestJson(
      method: 'POST',
      host: reachableHost,
      port: port,
      path: '/api/pair',
      body: {
        'mode': hasPasscode ? 'passcode' : 'open',
        if (hasPasscode) 'passcode': passcode.trim(),
        'clientId': clientId,
        'clientName': clientName,
      },
      timeout: const Duration(seconds: 6),
    );
    return _buildSavedComputer(json, reachableHost, hosts, port);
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
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw const TransferClientException('本地文件不存在或已被移除');
    }
    final totalBytes = await file.length();
    final httpClient = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final uri = Uri(scheme: 'http', host: host, port: port, path: '/api/upload');
      final request = await httpClient.postUrl(uri);
      request.contentLength = totalBytes;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/octet-stream');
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
              lastReport = now;
              final elapsedSec = now.difference(startTime).inMilliseconds / 1000.0;
              final speed = elapsedSec > 0.05 ? sent / elapsedSec : 0.0;
              onProgress(sent, speed);
            }
          },
        ),
      );

      await request.addStream(progressStream);
      final response = await request.close();
      final responseText = await utf8.decoder.bind(response).join();
      final decoded = _tryDecodeMap(responseText);

      if (response.statusCode == 200 && decoded?['ok'] == true) {
        final elapsedSec = DateTime.now().difference(startTime).inMilliseconds / 1000.0;
        final finalSpeed = elapsedSec > 0.05 ? totalBytes / elapsedSec : 0.0;
        onProgress(totalBytes, finalSpeed);
        return (decoded?['savedName'] as String?) ?? fileName;
      }
      final error = (decoded?['error'] as String?) ?? '上传失败（状态码 ${response.statusCode}）';
      throw TransferClientException(error, statusCode: response.statusCode);
    } on TransferClientException {
      rethrow;
    } on SocketException catch (e) {
      throw TransferClientException('网络连接中断：${e.message}');
    } catch (e) {
      throw TransferClientException('上传失败：$e');
    } finally {
      httpClient.close(force: true);
    }
  }

  /// 查询电脑端待发往手机的文件队列，同时向电脑上报手机当前在线。
  Future<List<IncomingComputerFile>> fetchOutbox({
    required String host,
    required int port,
    required String token,
  }) async {
    final json = await _requestJson(
      method: 'GET',
      host: host,
      port: port,
      path: '/api/outbox',
      headers: {'Authorization': 'Bearer $token'},
      timeout: const Duration(seconds: 4),
    );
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
  }) async {
    final httpClient = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    IOSink? sink;
    final destFile = File(destinationPath);
    try {
      final uri = Uri(
        scheme: 'http',
        host: host,
        port: port,
        path: '/api/outbox/download',
        queryParameters: {'id': itemId},
      );
      final request = await httpClient.getUrl(uri);
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final response = await request.close();
      if (response.statusCode != 200) {
        final bodyText = await utf8.decoder.bind(response).join();
        final decoded = _tryDecodeMap(bodyText);
        final error = (decoded?['error'] as String?) ?? '下载失败（状态码 ${response.statusCode}）';
        throw TransferClientException(error, statusCode: response.statusCode);
      }

      await destFile.parent.create(recursive: true);
      sink = destFile.openWrite();

      int received = 0;
      final startTime = DateTime.now();
      DateTime lastReport = DateTime.fromMillisecondsSinceEpoch(0);

      await for (final chunk in response) {
        sink.add(chunk);
        received += chunk.length;
        final now = DateTime.now();
        if (now.difference(lastReport).inMilliseconds >= 100) {
          lastReport = now;
          final elapsedSec = now.difference(startTime).inMilliseconds / 1000.0;
          final speed = elapsedSec > 0.05 ? received / elapsedSec : 0.0;
          onProgress(received, speed);
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;

      final elapsedSec = DateTime.now().difference(startTime).inMilliseconds / 1000.0;
      final finalSpeed = elapsedSec > 0.05 ? received / elapsedSec : 0.0;
      onProgress(received, finalSpeed);
    } catch (e) {
      await sink?.close();
      if (await destFile.exists()) {
        await destFile.delete();
      }
      if (e is TransferClientException) rethrow;
      throw TransferClientException('接收失败：$e');
    } finally {
      httpClient.close(force: true);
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
  ) {
    final token = (json['token'] as String?)?.trim() ?? '';
    final deviceId = (json['deviceId'] as String?)?.trim() ?? '';
    final deviceName = (json['deviceName'] as String?)?.trim() ?? 'Mac 电脑';
    final saveDirName = (json['saveDirName'] as String?)?.trim() ?? '下载';
    if (token.isEmpty || deviceId.isEmpty) {
      throw const TransferClientException('电脑端未返回有效配对凭证');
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
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final httpClient = HttpClient()..connectionTimeout = timeout;
    try {
      final uri = Uri(scheme: 'http', host: host, port: port, path: path);
      final request = await httpClient.openUrl(method, uri).timeout(timeout);
      headers?.forEach((k, v) => request.headers.set(k, v));
      if (body != null) {
        final encoded = utf8.encode(jsonEncode(body));
        request.headers.contentType = ContentType.json;
        request.contentLength = encoded.length;
        request.add(encoded);
      }
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join().timeout(timeout);
      final decoded = _tryDecodeMap(text);
      if (response.statusCode == 200 && decoded != null && decoded['ok'] == true) {
        return decoded;
      }
      final error = (decoded?['error'] as String?) ?? '请求失败（状态码 ${response.statusCode}）';
      throw TransferClientException(error, statusCode: response.statusCode);
    } on TransferClientException {
      rethrow;
    } on TimeoutException {
      throw const TransferClientException('连接超时，请确认与电脑在同一局域网');
    } on SocketException catch (e) {
      throw TransferClientException('无法连接电脑：${e.message}');
    } finally {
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
