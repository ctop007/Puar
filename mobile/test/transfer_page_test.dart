import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:puar_drop/models/transfer_models.dart';
import 'package:puar_drop/pages/connect_device_page.dart';
import 'package:puar_drop/pages/home_page.dart';
import 'package:puar_drop/pages/transfer_page.dart';
import 'package:puar_drop/services/discovery_service.dart';
import 'package:puar_drop/services/storage_service.dart';
import 'package:puar_drop/services/transfer_client.dart';
import 'package:puar_drop/theme/puar_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _OfflineDiscovery extends DiscoveryService {
  @override
  Future<void> start() async {}
}

class _FakeComputer extends TransferClient {
  int disconnects = 0;

  @override
  Future<void> disconnect(SavedComputer computer) async {
    disconnects++;
  }

  int downloads = 0;
  int receipts = 0;
  int saves = 0;
  int polls = 0;
  bool saved = false;
  bool delivered = false;
  bool failSave = false;
  bool failReceipt = false;
  bool offline = false;
  bool revoked = false;
  bool failText = false;
  final texts = <String>[];
  Completer<void>? textResponse;
  Completer<void>? hold;
  TransferCancellation? running;
  String? destination;

  @override
  Future<void> sendText({
    required String host,
    required int port,
    required String token,
    required String text,
  }) async {
    texts.add(text);
    if (failText) throw const TransferClientException('电脑剪贴板暂不可用');
    if (textResponse != null) await textResponse!.future;
  }

  @override
  Future<SavedComputer> reconnect(
    SavedComputer previous,
    DiscoveredComputer? discovered, {
    String? clientName,
    TransferCancellation? cancellation,
  }) async {
    if (revoked) throw const TransferClientException('配对已失效', statusCode: 401);
    if (offline) throw const TransferClientException('断线', connectionLost: true);
    return previous;
  }

  @override
  Future<List<IncomingComputerFile>> fetchOutbox({
    String? expectedDeviceId,
    TransferCancellation? cancellation,
    required String host,
    required int port,
    required String token,
  }) async {
    polls++;
    if (revoked) throw const TransferClientException('配对已失效', statusCode: 401);
    if (offline) throw const TransferClientException('断线');
    return delivered ? [] : [IncomingComputerFile(id: 'test', fileName: '${'超长中文文件名' * 40}.pdf', size: 2048)];
  }

  @override
  Future<void> downloadOutboxFile({
    required String host,
    required int port,
    required String token,
    required String itemId,
    required String destinationPath,
    required void Function(int, double) onProgress,
    int? expectedSize,
    TransferCancellation? cancellation,
  }) async {
    downloads++;
    destination = destinationPath;
    running = cancellation;
    onProgress(1024, 5000);
    if (hold != null) await hold!.future;
    if (cancellation?.cancelled ?? false) throw const TransferClientException('已取消');
    onProgress(expectedSize!, 5400);
  }

  Future<String> save({required String sourcePath, required String fileName}) async {
    saves++;
    if (failSave) throw const TransferClientException('手机存储空间不足');
    saved = true;
    return '下载/PuarDrop';
  }

  @override
  Future<void> ackOutboxItem({
    required String host,
    required int port,
    required String token,
    required String itemId,
  }) async {
    receipts++;
    if (failReceipt) throw const TransferClientException('回执发送失败');
    delivered = true;
  }
}

class _DelayedInfo extends _FakeComputer {
  final requests = <(TransferCancellation, Completer<ComputerPublicInfo>)>[];

  @override
  Future<ComputerPublicInfo> fetchInfo(String host, int port, {TransferCancellation? cancellation}) {
    final response = Completer<ComputerPublicInfo>();
    requests.add((cancellation!, response));
    return response.future;
  }
}

class _ChangingAddressComputer extends _FakeComputer {
  final uploads = <(String, int, String?, bool, String)>[];
  final verifiedNewAddress = Completer<void>();
  @override
  Future<SavedComputer> reconnect(
    SavedComputer previous,
    DiscoveredComputer? discovered, {
    String? clientName,
    TransferCancellation? cancellation,
  }) async {
    await verifiedNewAddress.future;
    return previous.copyWith(lastHost: discovered!.host, port: discovered.port);
  }

  @override
  Future<String> uploadFileStream({
    required String host,
    required int port,
    required String token,
    required String filePath,
    required String fileName,
    required String clientName,
    required void Function(int, double) onProgress,
    TransferCancellation? cancellation,
    String? uploadId,
    int? expectedSize,
    bool retry = false,
  }) async {
    uploads.add((host, port, uploadId, retry, fileName));
    if (uploads.length == 1) throw const TransferClientException('发送中断', connectionLost: true);
    return fileName;
  }
}

Widget _app(Widget child, {bool dark = false, double scale = 1}) => MaterialApp(
  theme: dark ? PuarTheme.dark() : PuarTheme.light(),
  builder: (context, content) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: content!,
  ),
  home: child,
);

TransferPage _page(_FakeComputer client) => TransferPage(
  computer: SavedComputer(
    deviceId: 'test-mac',
    deviceName: '我的电脑' * 20,
    lastHost: '127.0.0.1',
    hosts: ['127.0.0.1'],
    port: 12345,
    token: 'test',
    saveDirName: '下载' * 30,
    lastConnectedAt: DateTime(2026),
  ),
  clientName: '测试手机',
  transferClient: client,
  saveFile: client.save,
);

void _smallDisplay(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 568);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('退出快传页面通知电脑断开当前手机', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final client = _FakeComputer();
    await tester.pumpWidget(MaterialApp(home: _page(client)));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(client.disconnects, 1);
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('小屏设置可改本机名称，空白不生效，返回后保留修改', (tester) async {
    _smallDisplay(tester);
    SharedPreferences.setMockInitialValues({
      'puar_drop.client_name': '我的手机',
      'puar_drop.client_id': 'local',
      'puar_drop.include_prerelease': '旧格式',
    });
    await tester.pumpWidget(
      _app(const HomePage(createDiscovery: _OfflineDiscovery.new), dark: true, scale: 1.35),
    );
    await tester.pumpAndSettle();
    expect(find.text('连接设备'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我的手机'));
    await tester.pumpAndSettle();
    final input = find.byType(TextFormField);
    await tester.enterText(input, '  ');
    await tester.pump();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, '保存')).onPressed, isNull);
    await tester.enterText(input, ' 工作室手机 ');
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('工作室手机'), findsOneWidget);
    expect(await StorageService().getClientName(), '工作室手机');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('连接设备'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('本机名称'));
    await tester.pumpAndSettle();
    expect(find.text('工作室手机'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('首页能直接找到移除入口，取消保留设备，确认后只清理所选电脑', (tester) async {
    _smallDisplay(tester);
    final saved = _page(_FakeComputer()).computer.copyWith(deviceName: '工作室 Mac');
    SharedPreferences.setMockInitialValues({
      'puar_drop.client_id': 'local',
      'puar_drop.client_name': '我的手机',
      'puar_drop.saved_computers': jsonEncode([
        saved.toJson(),
        {...saved.toJson(), 'deviceId': 'other', 'deviceName': '家里的 Mac', 'lastConnectedAt': '2025-01-01'},
      ]),
    });
    await tester.pumpWidget(_app(const HomePage(createDiscovery: _OfflineDiscovery.new), scale: 1.35));
    await tester.pumpAndSettle();
    for (final action in ['取消', '移除']) {
      expect(find.text('工作室 Mac'), findsOneWidget);
      await tester.tap(find.byTooltip('设备选项').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('移除设备'));
      await tester.pumpAndSettle();
      expect(find.textContaining('工作室 Mac').last, findsOneWidget);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }
    expect(find.text('工作室 Mac'), findsNothing);
    expect(find.text('家里的 Mac'), findsOneWidget);
    expect((await StorageService().loadSavedComputers()).single.deviceId, 'other');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('配对列表中单条损坏不影响其他电脑，再次保存不会丢失有效配对', () async {
    final saved = _page(_FakeComputer()).computer;
    final valid = saved.toJson();
    SharedPreferences.setMockInitialValues({
      'puar_drop.saved_computers': jsonEncode([
        {...valid, 'deviceId': 9},
        {...valid, 'port': '非法端口'},
        {...valid, 'token': []},
        {
          ...valid,
          'hosts': [null, {}, '127.0.0.1'],
        },
      ]),
    });
    final storage = StorageService();
    final loaded = (await storage.loadSavedComputers()).single;
    expect(loaded.toJson(), valid);
    await storage.upsertSavedComputer(loaded.copyWith(deviceName: '新名称'));
    expect((await storage.loadSavedComputers()).single.deviceName, '新名称');
  });

  testWidgets('电脑刚开启密码或输错密码时允许原地重试，每次必须由用户重新输入', (tester) async {
    _smallDisplay(tester);
    final sent = <String?>[];
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => pairWithPrompt(
              context,
              deviceName: '工作室电脑',
              requiresPasscode: false,
              submit: (passcode) async {
                sent.add(passcode);
                if (passcode != '正确') throw const TransferClientException('请检查连接密码', statusCode: 401);
              },
            ),
            child: const Text('开始配对'),
          ),
        ),
        scale: 1.3,
      ),
    );
    await tester.tap(find.text('开始配对'));
    await tester.pumpAndSettle();
    expect(sent, [null]);
    for (final input in ['错误', '正确']) {
      expect(find.text('请检查连接密码'), findsOneWidget);
      expect(find.text('工作室电脑'), findsOneWidget);
      expect(find.text('错误'), findsNothing);
      await tester.enterText(find.byType(TextField), input);
      await tester.pumpAndSettle();
      expect(find.text('请检查连接密码'), findsNothing);
      await tester.tap(find.text('连接'));
      await tester.pumpAndSettle();
    }
    expect(sent, [null, '错误', '正确']);
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('小屏文字发送保留格式，失败后可重试，关闭等待中的弹窗不会误退传输页', (tester) async {
    _smallDisplay(tester);
    final client = _FakeComputer()
      ..delivered = true
      ..failText = true;
    await tester.pumpWidget(_app(_page(client), dark: true, scale: 1.35));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('发送文字'));
    await tester.pumpAndSettle();
    final field = find.byType(TextFormField);
    await tester.enterText(field, '   ');
    await tester.pump();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, '发送并复制')).onPressed, isNull);
    const text = '  第一行\n第二行  ';
    await tester.enterText(field, text);
    await tester.pumpAndSettle();
    await tester.tap(find.text('发送并复制'));
    await tester.pumpAndSettle();
    expect(find.text('电脑剪贴板暂不可用'), findsOneWidget);
    expect(find.text(text), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('发送文字'));
    await tester.pumpAndSettle();
    expect(find.text(text), findsOneWidget);
    client.failText = false;
    client.textResponse = Completer<void>();
    await tester.tap(find.text('发送并复制'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, '发送中…')).onPressed, isNull);
    expect(find.text('已复制到电脑剪贴板'), findsNothing);
    await tester.tap(find.text('关闭'));
    await tester.pump();
    client.textResponse!.complete();
    await tester.pumpAndSettle();
    expect(find.text('已复制到电脑剪贴板'), findsOneWidget);
    expect(client.texts, [text, text]);
    await tester.tap(find.byTooltip('发送文字'));
    await tester.pumpAndSettle();
    expect(find.text(text), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('窄屏深色大字下回执失败，补发时不再下载也不覆盖文件', (tester) async {
    _smallDisplay(tester);
    final client = _FakeComputer()..failReceipt = true;
    await tester.pumpWidget(_app(_page(client), dark: true, scale: 1.6));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(client.saved, isTrue);
    expect(client.destination!.split('/').last.length, lessThan(64));
    expect(await StorageService().pendingReceipts('test-mac'), {'test'});
    expect(find.text('文件已保存，等待确认'), findsOneWidget);
    client.failReceipt = false;
    await tester.tap(find.text('补发确认'));
    await tester.pumpAndSettle();
    expect(client.receipts, 2);
    expect(client.downloads, 1);
    expect(client.saves, 1);
    expect(await StorageService().pendingReceipts('test-mac'), isEmpty);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('清除已完成'));
    await tester.pumpAndSettle();
    expect(find.text('选择文件发到电脑'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('离开后再进入传输页，对已保存文件只补发确认', (tester) async {
    final client = _FakeComputer()..failReceipt = true;
    await tester.pumpWidget(_app(_page(client)));
    await tester.pumpAndSettle();
    expect(client.receipts, 1);
    await tester.pumpWidget(const SizedBox());
    client.failReceipt = false;
    await tester.pumpWidget(_app(_page(client)));
    await tester.pumpAndSettle();
    expect(client.delivered, isTrue);
    expect(client.receipts, 2);
    expect(client.downloads, 1);
    expect(client.saves, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('保存失败不能签收，恢复后才能重试成功', (tester) async {
    final client = _FakeComputer()..failSave = true;
    await tester.pumpWidget(_app(_page(client)));
    await tester.pumpAndSettle();
    expect(client.receipts, 0);
    expect(find.text('手机存储空间不足'), findsOneWidget);
    client.failSave = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(client.receipts, 1);
    expect(client.saves, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('离线可重试，失效凭证会停止轮询并禁用发送', (tester) async {
    _smallDisplay(tester);
    final client = _FakeComputer()..offline = true;
    await tester.pumpWidget(_app(_page(client), scale: 1.4));
    await tester.pumpAndSettle();
    expect(find.textContaining('正在重连'), findsOneWidget);
    client.offline = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.textContaining('正在重连'), findsNothing);
    expect(client.saves, 1);
    client.revoked = true;
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.textContaining('配对已失效'), findsOneWidget);
    final count = client.polls;
    await tester.pump(const Duration(seconds: 6));
    expect(client.polls, count);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, '相册与视频')).onPressed, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('返回先确认，继续传输保持连接，结束后中止并忽略迟到回调', (tester) async {
    _smallDisplay(tester);
    final client = _FakeComputer()..hold = Completer();
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => _page(client))),
              child: const Text('开始'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('开始'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('结束传输？'), findsOneWidget);
    await tester.tap(find.text('继续传输'));
    await tester.pumpAndSettle();
    expect(client.running!.cancelled, isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('结束传输'));
    await tester.pumpAndSettle();
    expect(client.running!.cancelled, isTrue);
    client.hold!.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(client.receipts, 0);
    expect(client.saves, 0);
    expect(find.text('开始'), findsOneWidget);
  });

  testWidgets('上传中断先暂停队列，核实原电脑的新地址后续传，重试保留原任务编号', (tester) async {
    final client = _ChangingAddressComputer()..delivered = true;
    final page = TransferPage(
      computer: _page(client).computer,
      clientName: '手机',
      transferClient: client,
      initialFiles: const [
        PendingUploadFile(path: '/a', name: 'a.txt', size: 4),
        PendingUploadFile(path: '/b', name: 'b.txt', size: 4),
      ],
      findComputer: (id) => DiscoveredComputer(
        deviceId: id,
        deviceName: '新地址',
        host: '192.168.1.40',
        hosts: const [],
        port: 23456,
        requiresPasscode: true,
        lastSeenAt: DateTime.now(),
      ),
    );
    await tester.pumpWidget(_app(page));
    await tester.pumpAndSettle();
    expect(client.uploads.length, 1);
    expect(client.uploads.first.$5, 'a.txt');
    expect(find.textContaining('正在重连'), findsOneWidget);
    client.verifiedNewAddress.complete();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(client.uploads.length, 2);
    expect(client.uploads.last, ('192.168.1.40', 23456, client.uploads.last.$3, false, 'b.txt'));
    expect(client.uploads.last.$3, isNot(client.uploads.first.$3));
    expect((await StorageService().loadSavedComputers()).single.lastHost, '192.168.1.40');
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(client.uploads.last, ('192.168.1.40', 23456, client.uploads.first.$3, true, 'a.txt'));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('取消后再连接，旧请求不能盖掉新请求或打开密码框，返回键只取消连接', (tester) async {
    _smallDisplay(tester);
    final discovery = DiscoveryService();
    addTearDown(discovery.dispose);
    final client = _DelayedInfo();
    await tester.pumpWidget(
      _app(
        ConnectDevicePage(
          discovery: discovery,
          client: client,
          storage: StorageService(),
          clientId: 'one',
          clientName: '手机',
          onClientNameChanged: (_) {},
        ),
        dark: true,
        scale: 1.35,
      ),
    );
    Future<void> connect(String address) async {
      await tester.tap(find.text('输入地址'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), address);
      await tester.pump();
      await tester.tap(find.text('下一步'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('取消连接'), findsOneWidget);
      expect(find.textContaining('正在连接 $address'), findsOneWidget);
    }

    const info = ComputerPublicInfo(deviceId: 'test', deviceName: '慢电脑', requiresPasscode: true);
    await connect('192.168.1.3:18080');
    await tester.tap(find.text('取消连接'));
    await tester.pumpAndSettle();
    expect(client.requests.single.$1.cancelled, isTrue);
    await connect('192.168.1.4:18080');
    client.requests.first.$2.complete(info);
    await tester.pump();
    expect(find.textContaining('正在连接 192.168.1.4:18080'), findsOneWidget);
    expect(find.text('连接密码'), findsNothing);
    expect(client.requests.last.$1.cancelled, isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(client.requests.last.$1.cancelled, isTrue);
    client.requests.last.$2.complete(info);
    await tester.pumpAndSettle();
    expect(find.text('输入地址'), findsOneWidget);
    expect(find.text('连接密码'), findsNothing);
    expect(find.text('取消连接'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('窄屏输入错误端口，原内容保留并给出提示', (tester) async {
    _smallDisplay(tester);
    final discovery = DiscoveryService();
    addTearDown(discovery.dispose);
    await tester.pumpWidget(
      _app(
        ConnectDevicePage(
          discovery: discovery,
          client: _FakeComputer(),
          storage: StorageService(),
          clientId: 'one',
          clientName: '手机',
          onClientNameChanged: (_) {},
        ),
        scale: 1.4,
      ),
    );
    expect(find.textContaining('正在查找同一网络'), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
    expect(find.textContaining('未发现电脑'), findsOneWidget);
    await tester.tap(find.text('刷新'));
    await tester.pump();
    expect(find.textContaining('正在查找同一网络'), findsOneWidget);
    await tester.tap(find.text('输入地址'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '192.168.1.3:99999');
    await tester.pump();
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(find.textContaining('有效的电脑地址'), findsOneWidget);
    expect(find.text('192.168.1.3:99999'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
