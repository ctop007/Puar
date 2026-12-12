import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:puar_drop/services/update_service.dart';

const _name = 'PuarDrop-Android-v2.0.0.apk';
const _url = 'https://github.com/ctop007/Puar/releases/download/v2.0.0/$_name';
const _payload = [0x50, 0x4b, 3, 4, 5, 6, 7, 8, 9, 10];

MobileReleaseInfo _release({int? length, String? hash}) => MobileReleaseInfo(
  tagName: 'v2.0.0',
  version: '2.0.0',
  title: 'Puar 快传',
  notes: '改善手机和电脑之间的传输体验。' * 20,
  htmlUrl: '',
  isPrerelease: false,
  apkName: _name,
  apkDownloadUrl: _url,
  apkSize: length ?? _payload.length,
  apkSha256: hash ?? sha256.convert(_payload).toString(),
);

/// 记录请求地址，并让真实 HTTP 客户端只连接本机测试服务。
class _Requests extends HttpOverrides {
  _Requests(this.port, this.requests);
  final int port;
  final List<Uri> requests;
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _LoopbackClient(super.createHttpClient(context), port, requests);
}

class _LoopbackClient implements HttpClient {
  _LoopbackClient(this.inner, this.port, this.requests);
  final HttpClient inner;
  final int port;
  final List<Uri> requests;

  @override
  set connectionTimeout(Duration? timeout) => inner.connectionTimeout = timeout;
  @override
  Future<HttpClientRequest> getUrl(Uri url) {
    requests.add(url);
    return inner.getUrl(Uri.parse('http://127.0.0.1:$port/file'));
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DeferredReleases extends MobileUpdateService {
  final requests = <(bool, Completer<MobileReleaseInfo?>)>[];

  @override
  Future<MobileReleaseInfo?> checkForUpdate({required String currentVersion, bool includePrerelease = true}) {
    final response = Completer<MobileReleaseInfo?>();
    requests.add((includePrerelease, response));
    return response.future;
  }
}

void main() {
  test('关闭预发布时立即移除提示，旧的启动检查也不能重新提示', () async {
    final service = _DeferredReleases();
    final status = MobileUpdateStatus(service);
    addTearDown(status.dispose);
    const beta = MobileReleaseInfo(
      tagName: 'v2.0.0-beta',
      version: '2.0.0-beta',
      title: '预发布',
      notes: '',
      htmlUrl: '',
      isPrerelease: true,
    );
    final initial = status.check('1.0.0', silent: true);
    service.requests.single.$2.complete(beta);
    await initial;
    expect(status.available, beta);
    final stale = status.check('1.0.0', silent: true);
    status.includePrerelease = false;
    expect(status.available, isNull);
    service.requests.last.$2.complete(beta);
    expect(await stale, isNull);
    expect(status.available, isNull);
    final manual = status.check('1.0.0');
    expect(service.requests.last.$1, isFalse);
    service.requests.last.$2.complete(_release());
    expect(await manual, status.available);
    expect(status.available?.tagName, 'v2.0.0');
  });

  test('手动检查优先于迟到的启动检查，失败和离开页面后均释放状态', () async {
    final service = _DeferredReleases();
    final status = MobileUpdateStatus(service);
    final startup = status.check('1.0.0', silent: true);
    final manual = status.check('1.0.0');
    expect(status.checking, isTrue);
    expect(await status.check('1.0.0'), isNull);
    expect(service.requests.length, 2);
    final release = _release();
    service.requests.last.$2.complete(release);
    expect(await manual, release);
    service.requests.first.$2.complete(null);
    await startup;
    expect(status.available, release);
    expect(status.checking, isFalse);
    final failed = status.check('1.0.0');
    service.requests.last.$2.completeError(const SocketException('offline'));
    expect(await failed, isNull);
    expect(status.feedback, '请检查网络后重试');
    expect(status.checking, isFalse);
    final retry = status.check('1.0.0');
    expect(status.feedback, isNull);
    service.requests.last.$2.complete(null);
    await retry;
    expect(status.feedback, '当前已是最新版本');
    final leaving = status.check('1.0.0');
    status.dispose();
    service.requests.last.$2.complete(release);
    expect(await leaving, isNull);
  });

  test('错误响应不能被当作当前已是最新版本', () {
    expect(
      () => MobileUpdateService.selectLatestRelease(jsonBody: '{}', includePrerelease: true),
      throwsFormatException,
    );
  });

  test('更新只提示能安装的 Android 版本，忽略桌面包、草稿、错版本、测试包与异常摘要', () {
    final digest = sha256.convert(_payload);
    Map<String, dynamic> entry(String tag, {String? filename, String? url, String? hash}) {
      final name = filename ?? 'PuarDrop-Android-$tag.apk';
      return {
        'tag_name': tag,
        'assets': [
          {
            'name': 'unrelated.apk',
            'size': 10,
            'browser_download_url': 'https://github.com/ctop007/Puar/releases/download/$tag/unrelated.apk',
          },
          {
            'name': name,
            'size': 10,
            'digest': hash ?? 'sha256:$digest',
            'browser_download_url': url ?? 'https://github.com/ctop007/Puar/releases/download/$tag/$name',
          },
        ],
      };
    }

    final json = jsonEncode([
      entry('v9.0.0', filename: 'Puar-macOS.zip'),
      entry('v8.0.0', filename: 'PuarDrop-Android-debug.apk'),
      entry('v7.0.0', url: 'https://example.org/$_name'),
      entry('v6.0.0', hash: 'sha256:invalid'),
      entry('v5.0.0', url: _url),
      {...entry('v4.0.0'), 'draft': true},
      entry('v3.0.0-beta.2'),
      entry('v2.0.0'),
    ]);
    final selected = MobileUpdateService.selectLatestRelease(jsonBody: json, includePrerelease: false);
    expect(selected?.apkDownloadUrl, _url);
    expect(selected?.apkSha256, digest.toString());
    expect(
      MobileUpdateService.selectLatestRelease(jsonBody: json, includePrerelease: true)?.tagName,
      'v3.0.0-beta.2',
    );
    for (final version in ['1.0.1-', '0x100.0.0', '9.2.3-.test', '3.0.1+']) {
      expect(SemanticVersion.tryParse(version), isNull);
    }
  });

  group('本地更新下载', () {
    late Directory root;
    late HttpServer server;
    late MobileUpdateService service;
    late List<Uri> requests;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('puar-test-');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      service = MobileUpdateService();
      requests = [];
    });
    tearDown(() async {
      await server.close(force: true);
      await root.delete(recursive: true);
    });
    Future<File> download({MobileReleaseInfo? release, void Function(int, int, double)? progress}) {
      return HttpOverrides.runWithHttpOverrides(
        () => service.downloadApk(
          release: release ?? _release(),
          cacheDirPath: root.path,
          onProgress: progress ?? (_, _, _) {},
        ),
        _Requests(server.port, requests),
      );
    }

    test('跟随发布附件，并在大小和摘要一致时交付完整文件', () async {
      server.listen((request) async {
        if (requests.length == 1) {
          request.response.statusCode = HttpStatus.found;
          request.response.headers.set('location', 'https://release-assets.githubusercontent.com/test');
        } else {
          request.response.add(_payload);
        }
        await request.response.close();
      });
      final file = await download();
      expect(await file.readAsBytes(), _payload);
      expect(requests.map((u) => u.host), ['github.com', 'release-assets.githubusercontent.com']);
      expect(await file.parent.list().length, 1);
    });

    test('非下载域名的重定向不能继续访问', () async {
      server.listen((request) {
        request.response.statusCode = 302;
        request.response.headers.set('location', 'https://example.org/test');
        request.response.close();
      });
      await expectLater(download(), throwsA(predicate((e) => e.toString().contains('地址无效'))));
      expect(requests.length, 1);
      expect(await root.list().isEmpty, isTrue);
    });

    test('截断、超长、伪装包、摘要不一致均保留旧文件，可再次下载', () async {
      final old = File('${root.path}/updates/$_name');
      await old.parent.create();
      await old.writeAsString('original');
      var attempt = 0;
      server.listen((request) {
        attempt++;
        request.response.add(attempt == 3 ? List.filled(_payload.length, 0) : _payload);
        request.response.close();
      });
      for (final release in [
        _release(length: 11),
        _release(length: 9),
        _release(),
        _release(hash: 'a' * 64),
      ]) {
        await expectLater(download(release: release), throwsA(isA<Exception>()));
        expect(await old.readAsString(), 'original');
        expect(await old.parent.list().length, 1);
      }
      expect(await (await download()).readAsBytes(), _payload);
    });

    test('取消清理独立临时目录，旧回调不影响紧接着的重试', () async {
      server.listen((request) async {
        request.response.add(_payload);
        await request.response.close();
      });
      late Future<File> second;
      await expectLater(
        download(
          progress: (_, _, _) {
            second = download();
          },
        ),
        throwsA(predicate((e) => e.toString().contains('取消'))),
      );
      final file = await second;
      expect(await file.readAsBytes(), _payload);
      expect(await file.parent.list().length, 1);
    });

    test('下载卡住时会超时，并释放缓存', () async {
      service = MobileUpdateService(idleTimeout: const Duration(milliseconds: 150));
      server.listen((request) async {
        request.response.add(_payload.take(4).toList());
        await request.response.flush();
      });
      await expectLater(download(), throwsA(predicate((e) => e.toString().contains('超时'))));
      expect(await root.list(recursive: true).where((f) => f is File).isEmpty, isTrue);
    });
  });
}
