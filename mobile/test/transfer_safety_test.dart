import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:puar_drop/models/transfer_models.dart';
import 'package:puar_drop/services/native_bridge.dart';
import 'package:puar_drop/services/transfer_client.dart';

void main() {
  test('手机收件时限制文件名的 UTF-8 字节数，保留扩展名和完整表情', () {
    const emoji = '👩🏽‍💻';
    final long = NativeBridge.downloadFileName('报告${emoji * 100}.pdf');
    expect(utf8.encode(long).length, lessThanOrEqualTo(240));
    expect(long.startsWith('报告'), isTrue);
    expect(long.endsWith('$emoji.pdf'), isTrue);
    expect(NativeBridge.downloadFileName('..'), 'file');
    expect(NativeBridge.downloadFileName('照片.jpg'), '照片.jpg');
    expect(NativeBridge.downloadFileName('../.文件/\u0000'), isNot(contains('/')));
  });

  test('可粘贴完整网页地址，错误端口不静默连接到默认端口', () {
    expect(ComputerAddress.tryParse('192.168.1.1')?.port, TransferProtocol.defaultHttpPort);
    expect(ComputerAddress.tryParse('http://mac.local:54555/?v=1&code=demo')?.port, 54555);
    expect(ComputerAddress.tryParse(' 192.168.1.12:52311/ ')?.host, '192.168.1.12');
    expect(ComputerAddress.tryParse('[::1]:52310')?.host, '::1');
    expect(ComputerAddress.tryParse('http://127.0.0.1:80/')?.port, 80);
    for (final input in [
      '',
      'http://',
      ':52310',
      'host:0',
      'host:65536',
      'host:bogus',
      'host:',
      'a b',
      'http://user@host',
    ]) {
      expect(ComputerAddress.tryParse(input), isNull, reason: input);
    }
  });

  test('系统分享在冷启动、导航过渡、传输和返回首页时只转交一次', () async {
    final inbox = SharedFileInbox();
    List<PendingUploadFile> entry(int index) => [
      PendingUploadFile(path: '/unused', name: '文件$index', size: index),
    ];
    inbox.add(entry(1));
    final transfer = inbox.open();
    inbox.add(entry(2));
    final received = transfer.expand((files) => files).map((file) => file.name).toList();
    inbox.add(entry(3));
    inbox.close();
    inbox.add(entry(4));
    expect(await received, ['文件1', '文件2', '文件3']);
    expect(inbox.pending.single.name, '文件4');
    inbox.clear();
    expect(inbox.pending, isEmpty);
  });

  group('本机回环传输', () {
    late Directory temp;
    late HttpServer server;
    late TransferClient client;
    late File dest;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('puar_download_');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      client = TransferClient();
      dest = File('${temp.path}/target.part');
    });
    tearDown(() async {
      await server.close(force: true);
      await temp.delete(recursive: true);
    });

    Future<void> download({
      int size = 3,
      TransferCancellation? cancellation,
      void Function(int, double)? progress,
    }) => client.downloadOutboxFile(
      host: '127.0.0.1',
      port: server.port,
      token: 'test',
      itemId: 'example',
      destinationPath: dest.path,
      expectedSize: size,
      cancellation: cancellation,
      onProgress: progress ?? (_, _) {},
    );

    test('文字只发送一次，空白和超过 64 KiB 的 JSON 在发出前就被拦截', () async {
      const text = '  测试🍎\n第二行  ';
      final received = <Object?>[];
      server.listen((request) async {
        expect(request.method, 'POST');
        expect(request.uri.path, '/api/text');
        expect(request.headers.value(HttpHeaders.authorizationHeader), 'Bearer test');
        received.add(jsonDecode(await utf8.decoder.bind(request).join()));
        request.response
          ..write('{"ok":true}')
          ..close();
      });
      Future<void> send(String value) =>
          client.sendText(host: '127.0.0.1', port: server.port, token: 'test', text: value);
      await expectLater(send(' \n '), throwsA(isA<TransferClientException>()));
      await expectLater(send('测' * 22000), throwsA(isA<TransferClientException>()));
      await send(text);
      expect(received, [
        {'text': text},
      ]);
    });

    test('401、404 和目标重名都不删改已有文件', () async {
      await dest.writeAsString('original');
      final codes = [401, 404, 200].iterator;
      server.listen((request) {
        expect(codes.moveNext(), isTrue);
        request.response
          ..statusCode = codes.current
          ..write(codes.current == 200 ? 'abc' : '{"ok":false}')
          ..close();
      });
      for (int i = 0; i < 3; i++) {
        await expectLater(download(), throwsA(isA<TransferClientException>()));
        expect(await dest.readAsString(), 'original');
      }
    });

    test('响应长度或实际收件字节不对，不保留半截文件', () async {
      int count = 0;
      server.listen((request) {
        if (count++ == 0) request.response.contentLength = 2;
        request.response
          ..add([1, 2])
          ..close();
      });
      for (int i = 0; i < 2; i++) {
        await expectLater(download(), throwsA(isA<TransferClientException>()));
        expect(await dest.exists(), isFalse);
      }
    });

    test('网络无进展时超时，清理自己创建的临时文件', () async {
      client = TransferClient(idleTimeout: const Duration(milliseconds: 320));
      final progress = Completer<void>();
      server.listen((request) async {
        request.response.bufferOutput = false;
        request.response.contentLength = 3;
        request.response.add([1]);
        await request.response.flush();
      });
      await expectLater(
        download(progress: (_, _) => progress.complete()),
        throwsA(isA<TransferClientException>().having((e) => e.message, 'message', contains('超时'))),
      );
      expect(progress.isCompleted, isTrue);
      expect(await dest.exists(), isFalse);
    });

    test('取消传输不会继续等待下一块或残留临时文件', () async {
      final control = TransferCancellation();
      server.listen((request) async {
        request.response.bufferOutput = false;
        request.response.contentLength = 3;
        request.response.add([1]);
        await request.response.flush();
      });
      await expectLater(
        download(
          cancellation: control,
          progress: (_, _) => control.cancel(),
        ).timeout(const Duration(seconds: 3)),
        throwsA(isA<TransferClientException>().having((e) => e.message, 'message', '已取消')),
      );
      expect(await dest.exists(), isFalse);
    });

    test('公开信息与配对响应来自不同电脑时拒绝保存凭证', () async {
      server.listen((request) async {
        await request.drain<void>();
        request.response
          ..write(
            jsonEncode({
              'ok': true,
              'deviceId': request.uri.path == '/api/info' ? 'first' : 'other',
              'token': 'different',
            }),
          )
          ..close();
      });
      await expectLater(
        client.pairWithPasscode(
          hosts: ['127.0.0.1'],
          port: server.port,
          expectedDeviceId: 'first',
          passcode: 'test',
          clientId: 'test',
          clientName: 'test',
        ),
        throwsA(isA<TransferClientException>().having((e) => e.message, '说明', contains('电脑已变化'))),
      );
    });

    test('文件已在电脑保存时只查回执，本地副本被移除也能补确认', () async {
      final requests = <String>[];
      final id = TransferProtocol.newUploadId();
      expect(id, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
      server.listen((request) {
        requests.add(request.uri.path);
        expect(request.headers.value('X-Upload-ID'), id);
        expect(request.headers.value('X-File-Size'), '3');
        expect(request.headers.value('X-File-Name'), Uri.encodeComponent('文.txt'));
        request.response
          ..write(jsonEncode({'ok': true, 'received': true, 'bytes': 3, 'savedName': '文 (1).txt'}))
          ..close();
      });
      final name = await client.uploadFileStream(
        host: '127.0.0.1',
        port: server.port,
        token: 'test',
        filePath: dest.path,
        fileName: '文.txt',
        clientName: '手机',
        retry: true,
        uploadId: id,
        expectedSize: 3,
        onProgress: (_, _) {},
      );
      expect(name, '文 (1).txt');
      expect(requests, ['/api/upload/receipt']);
    });

    test('旧版电脑不支持回执查询时再次发送原任务，已变化的文件停止发送', () async {
      final requests = <String>[];
      final id = TransferProtocol.newUploadId();
      await dest.writeAsString('abc');
      server.listen((request) async {
        requests.add(request.uri.path);
        expect(request.headers.value('X-Upload-ID'), id);
        if (request.uri.path.endsWith('receipt')) {
          request.response.statusCode = 404;
        } else {
          expect(await utf8.decoder.bind(request).join(), 'abc');
          request.response.write('{"ok":true,"bytes":3}');
        }
        await request.response.close();
      });
      Future<String> send() => client.uploadFileStream(
        host: '127.0.0.1',
        port: server.port,
        token: 'test',
        filePath: dest.path,
        fileName: 'a.txt',
        clientName: '手机',
        retry: true,
        uploadId: id,
        expectedSize: 3,
        onProgress: (_, _) {},
      );
      expect(await send(), 'a.txt');
      await dest.writeAsString('changed');
      await expectLater(send(), throwsA(isA<TransferClientException>()));
      expect(requests, ['/api/upload/receipt', '/api/upload', '/api/upload/receipt']);
    });

    test('只向支持改名且已验证的电脑同步手机名称，正常重连和旧版均不多发请求', () async {
      final previous = SavedComputer(
        deviceId: 'mac',
        deviceName: 'old',
        lastHost: '127.0.0.1',
        hosts: const [],
        port: server.port,
        token: 'test',
        lastConnectedAt: DateTime(2026),
      );
      var canRename = false;
      var name = '原手机';
      final names = <String>[];
      server.listen((request) async {
        final body = <String, Object>{'ok': true, 'deviceId': 'mac', 'deviceName': '工作室 Mac'};
        if (request.uri.path == '/api/info') {
          expect(request.headers.value(HttpHeaders.authorizationHeader), isNull);
        } else {
          expect(request.headers.value(HttpHeaders.authorizationHeader), 'Bearer test');
          if (request.uri.path == '/api/ping') {
            if (canRename) body['canRename'] = true;
          } else {
            expect(request.method, 'POST');
            expect(request.uri.path, '/api/device/name');
            final data = jsonDecode(await utf8.decoder.bind(request).join());
            expect(data['deviceId'], 'mac');
            name = data['clientName'] as String;
            names.add(name);
          }
          body['clientName'] = name;
        }
        request.response.add(utf8.encode(jsonEncode(body)));
        await request.response.close();
      });
      final old = await client.reconnect(previous, null, clientName: '新手机');
      expect(old.deviceName, '工作室 Mac');
      expect(names, isEmpty);
      canRename = true;
      await client.reconnect(previous, null, clientName: '新手机');
      await client.reconnect(previous, null, clientName: '新手机');
      expect(names, ['新手机']);
    });

    test('取消正在等待的配对后不再发送密码，下一次请求独立完成', () async {
      final paths = <String>[];
      final started = Completer<void>();
      final finish = Completer<void>();
      server.listen((request) async {
        paths.add(request.uri.path);
        if (!started.isCompleted) {
          started.complete();
          await finish.future;
        }
        request.response
          ..write('{"ok":true,"deviceId":"mac"}')
          ..close();
      });
      final attempt = TransferCancellation();
      final pairing = client.pairWithPasscode(
        hosts: ['127.0.0.1', 'localhost'],
        port: server.port,
        expectedDeviceId: 'mac',
        clientId: 'phone',
        clientName: '手机',
        passcode: '123456',
        cancellation: attempt,
      );
      await started.future;
      attempt.cancel();
      try {
        await expectLater(
          pairing.timeout(const Duration(seconds: 1)),
          throwsA(predicate((e) => e.toString().contains('已取消'))),
        );
        final current = await client.fetchInfo(
          '127.0.0.1',
          server.port,
          cancellation: TransferCancellation(),
        );
        expect(current.deviceId, 'mac');
        expect(paths, ['/api/info', '/api/info']);
      } finally {
        finish.complete();
      }
    });

    test('重连时先识别电脑，旧地址指向另一台电脑时不向它发送凭证', () async {
      final paths = <String>[];
      final previous = SavedComputer(
        deviceId: 'mac',
        deviceName: 'old',
        lastHost: '127.0.0.1',
        hosts: const [],
        port: server.port,
        token: 'test',
        lastConnectedAt: DateTime(2026),
      );
      server.listen((request) {
        paths.add(request.uri.path);
        expect(request.headers.value(HttpHeaders.authorizationHeader), isNull);
        request.response
          ..write('{"ok":true,"deviceId":"other"}')
          ..close();
      });
      await expectLater(client.reconnect(previous, null), throwsA(isA<TransferClientException>()));
      expect(paths, ['/api/info']);
    });

    test('相同地址上的电脑已更换，连接前识别设备不匹配', () async {
      final paths = <String>[];
      server.listen((request) {
        paths.add(request.uri.path);
        request.response
          ..write('{"ok":true,"deviceId":"new-device"}')
          ..close();
      });
      await expectLater(
        client.pairWithPasscode(
          hosts: ['127.0.0.1'],
          port: server.port,
          expectedDeviceId: 'original-device',
          passcode: 'test',
          clientId: 'test',
          clientName: 'test',
        ),
        throwsA(isA<TransferClientException>()),
      );
      expect(paths, ['/api/info']);
    });
  });
}
