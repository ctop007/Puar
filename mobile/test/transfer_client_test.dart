import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:puar_drop/models/transfer_models.dart';
import 'package:puar_drop/services/transfer_client.dart';
import 'package:puar_drop/services/update_service.dart';

void main() {
  test('解析电脑端生成的扫码配对 URI', () {
    const uri =
        'puardrop://pair?v=1&id=mac-01&name=%E5%85%AC%E5%8F%B8%20Mac&hosts=192.168.1.20,10.0.0.2&port=52310&code=abc123';
    final parsed = QrPairPayload.tryParse(uri);
    expect(parsed, isNotNull);
    expect(parsed!.deviceId, 'mac-01');
    expect(parsed.deviceName, '公司 Mac');
    expect(parsed.hosts, ['192.168.1.20', '10.0.0.2']);
    expect(parsed.port, 52310);
    expect(parsed.qrCode, 'abc123');

    expect(QrPairPayload.tryParse('https://example.com'), isNull);

    const webQr =
        'http://192.168.1.20:52310/?v=1&id=mac-01&name=%E5%85%AC%E5%8F%B8%20Mac&hosts=192.168.1.20,10.0.0.2&port=52310&code=abc123';
    final parsedWeb = QrPairPayload.tryParse(webQr);
    expect(parsedWeb, isNotNull);
    expect(parsedWeb!.deviceId, 'mac-01');
    expect(parsedWeb.hosts.first, '192.168.1.20');
    expect(parsedWeb.port, 52310);
    expect(parsedWeb.qrCode, 'abc123');
  });

  test('版本比较与 GitHub Release APK 筛选逻辑', () {
    expect(MobileUpdateService.isVersionNewer('1.8.0', '1.7.0'), isTrue);
    expect(MobileUpdateService.isVersionNewer('1.8.0', '1.8.0-beta.1'), isTrue);
    expect(MobileUpdateService.isVersionNewer('1.8.0-beta.2', '1.8.0-beta.1'), isTrue);
    expect(MobileUpdateService.isVersionNewer('1.8.0-beta.1', '1.8.0'), isFalse);

    final body = jsonEncode([
      {
        'tag_name': 'v1.8.0-beta.1',
        'name': 'Puar v1.8.0-beta.1',
        'body': '新增前台保活与应用内升级',
        'html_url': 'https://github.com/ctop007/Puar/releases/tag/v1.8.0-beta.1',
        'draft': false,
        'prerelease': true,
        'assets': [
          {
            'name': 'PuarDrop-Android-v1.8.0-beta.1.apk',
            'browser_download_url':
                'https://github.com/ctop007/Puar/releases/download/v1.8.0-beta.1/PuarDrop-Android-v1.8.0-beta.1.apk',
            'size': 20480000,
          },
        ],
      },
    ]);

    final picked = MobileUpdateService.selectLatestRelease(jsonBody: body, includePrerelease: true);
    expect(picked, isNotNull);
    expect(picked!.tagName, 'v1.8.0-beta.1');
    expect(picked.apkName, 'PuarDrop-Android-v1.8.0-beta.1.apk');
    expect(picked.apkSize, 20480000);
    expect(MobileUpdateService.selectLatestRelease(jsonBody: body, includePrerelease: false), isNull);
  });

  test('解析 UDP 局域网广播载荷', () {
    final device = DiscoveredComputer.fromPacket({
      'type': TransferProtocol.announceType,
      'v': 1,
      'deviceId': 'mac-home',
      'deviceName': '家里 Mac',
      'host': '192.168.31.18',
      'hosts': ['192.168.31.18'],
      'port': 52310,
      'requiresPasscode': true,
    }, '192.168.31.18');

    expect(device, isNotNull);
    expect(device!.deviceId, 'mac-home');
    expect(device.deviceName, '家里 Mac');
    expect(device.host, '192.168.31.18');
    expect(device.requiresPasscode, isTrue);
  });

  test('客户端密码配对、Token 鉴权与流式文件上传完整闭环', () async {
    final tempDir = await Directory.systemTemp.createTemp('puar_drop_test_');
    final sampleFile = File('${tempDir.path}/录屏演示.mp4');
    final payloadBytes = List<int>.generate(512 * 1024, (i) => (i * 17 + 3) & 0xFF);
    await sampleFile.writeAsBytes(payloadBytes);

    List<int>? uploadedBytes;
    String? uploadedFileName;

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (request.method == 'POST' && request.uri.path == '/api/pair') {
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map<String, dynamic>;
        if (body['passcode'] == '654321') {
          request.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'ok': true,
              'token': 'tok-valid-1',
              'deviceId': 'mac-sim',
              'deviceName': '模拟 Mac',
              'saveDirName': 'Downloads',
            }));
        } else {
          request.response
            ..statusCode = 401
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'ok': false, 'error': '连接密码不正确'}));
        }
        await request.response.close();
        return;
      }

      if (request.method == 'POST' && request.uri.path == '/api/upload') {
        expect(request.headers.value(HttpHeaders.authorizationHeader), 'Bearer tok-valid-1');
        uploadedFileName = Uri.decodeComponent(request.headers.value('x-file-name') ?? '');
        final chunks = <int>[];
        await for (final data in request) {
          chunks.addAll(data);
        }
        uploadedBytes = chunks;
        request.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'ok': true, 'savedName': uploadedFileName, 'bytes': chunks.length}));
        await request.response.close();
        return;
      }

      request.response.statusCode = 404;
      await request.response.close();
    });

    try {
      final client = TransferClient();
      await expectLater(
        () => client.pairWithPasscode(
          hosts: const ['127.0.0.1'],
          port: server.port,
          passcode: '000000',
          clientId: 'phone-a',
          clientName: '测试机',
        ),
        throwsA(isA<TransferClientException>()),
      );

      final saved = await client.pairWithPasscode(
        hosts: const ['127.0.0.1'],
        port: server.port,
        passcode: '654321',
        clientId: 'phone-a',
        clientName: '测试机',
      );
      expect(saved.token, 'tok-valid-1');
      expect(saved.deviceName, '模拟 Mac');

      int lastSent = 0;
      final savedName = await client.uploadFileStream(
        host: saved.lastHost,
        port: saved.port,
        token: saved.token,
        filePath: sampleFile.path,
        fileName: '录屏演示.mp4',
        clientName: '测试机',
        onProgress: (sent, _) => lastSent = sent,
      );

      expect(savedName, '录屏演示.mp4');
      expect(lastSent, payloadBytes.length);
      expect(uploadedFileName, '录屏演示.mp4');
      expect(uploadedBytes, payloadBytes);
    } finally {
      await server.close(force: true);
      await tempDir.delete(recursive: true);
    }
  });

  test('手机端拉取电脑发来的待传文件、流式下载并签收', () async {
    final tempDir = await Directory.systemTemp.createTemp('puar_drop_in_');
    final fileBytes = List<int>.generate(256 * 1024, (i) => (i * 29 + 11) & 0xFF);
    bool acked = false;

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      expect(request.headers.value(HttpHeaders.authorizationHeader), 'Bearer tok-in');
      if (request.method == 'GET' && request.uri.path == '/api/outbox') {
        request.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'ok': true,
            'items': acked
                ? []
                : [
                    {'id': 'item-1', 'fileName': '设计稿.png', 'size': fileBytes.length},
                  ],
          }));
        await request.response.close();
        return;
      }
      if (request.method == 'GET' && request.uri.path == '/api/outbox/download') {
        expect(request.uri.queryParameters['id'], 'item-1');
        request.response
          ..statusCode = 200
          ..contentLength = fileBytes.length
          ..add(fileBytes);
        await request.response.close();
        return;
      }
      if (request.method == 'POST' && request.uri.path == '/api/outbox/ack') {
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map<String, dynamic>;
        expect(body['id'], 'item-1');
        acked = true;
        request.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'ok': true}));
        await request.response.close();
        return;
      }
      request.response.statusCode = 404;
      await request.response.close();
    });

    try {
      final client = TransferClient();
      final pending = await client.fetchOutbox(host: '127.0.0.1', port: server.port, token: 'tok-in');
      expect(pending.length, 1);
      expect(pending.first.fileName, '设计稿.png');

      final destPath = '${tempDir.path}/设计稿.png';
      int received = 0;
      await client.downloadOutboxFile(
        host: '127.0.0.1',
        port: server.port,
        token: 'tok-in',
        itemId: pending.first.id,
        destinationPath: destPath,
        onProgress: (bytes, _) => received = bytes,
      );
      expect(received, fileBytes.length);
      expect(await File(destPath).readAsBytes(), fileBytes);

      await client.ackOutboxItem(host: '127.0.0.1', port: server.port, token: 'tok-in', itemId: pending.first.id);
      expect(acked, isTrue);
    } finally {
      await server.close(force: true);
      await tempDir.delete(recursive: true);
    }
  });
}
