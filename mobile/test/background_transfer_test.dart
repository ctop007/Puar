import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:puar_drop/pages/home_page.dart';
import 'package:puar_drop/services/native_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/transfer-background');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late AndroidTransferService service;
  late List<MethodCall> calls;
  bool notifications = false;
  bool running = false;
  bool failStart = false;
  bool failNotificationSettings = false;
  Completer<bool>? start;
  Completer<bool>? permission;
  Completer<Map<String, bool>>? pendingState;

  List<String> methods() => calls.map((call) => call.method).toList();

  setUp(() {
    calls = [];
    service = AndroidTransferService(channel);
    notifications = false;
    running = false;
    failStart = false;
    failNotificationSettings = false;
    start = null;
    permission = null;
    pendingState = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'getTransferServiceState':
          if (pendingState != null) return pendingState!.future;
          return {'running': running, 'notifications': notifications};
        case 'startForegroundService':
          if (failStart) throw PlatformException(code: 'START_DENIED');
          if (start != null) return start!.future;
          running = true;
          return true;
        case 'stopForegroundService':
          running = false;
          return true;
        case 'requestNotificationPermission':
          if (failNotificationSettings) throw PlatformException(code: 'NOTIFICATION_SETTINGS');
          if (permission != null) return permission!.future;
          return notifications;
        case 'updateForegroundService':
          return true;
        default:
          fail('意外请求 ${call.method}');
      }
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    service.dispose();
  });

  test('允许后台传输只记录偏好，空闲时不启动、不申请通知权限', () async {
    await service.setEnabled(true);
    await service.refresh();
    await service.update(incoming: false, progress: 20, bytesPerSecond: 1024);
    await service.end();
    expect(service.enabled, isTrue);
    expect(service.running, isFalse);
    expect(methods(), ['getTransferServiceState']);
    await service.setEnabled(false);
    await service.begin();
    await service.end();
    expect(methods(), ['getTransferServiceState']);
  });

  test('重叠队列共用一个服务，最后一项结束后停止，进度不传文件名或电脑名', () async {
    notifications = true;
    await service.refresh();
    await service.setEnabled(true);
    await service.begin();
    await service.begin();
    await service.end();
    expect(service.running, isTrue);
    await service.update(incoming: true, progress: 130, bytesPerSecond: 2048);
    expect(calls.last.arguments, {'incoming': true, 'progress': 100, 'speed': '2.0 KB/s'});
    await service.end();
    await service.update(incoming: true, progress: 99, bytesPerSecond: 0);
    expect(methods(), [
      'getTransferServiceState',
      'startForegroundService',
      'updateForegroundService',
      'stopForegroundService',
    ]);
    expect(service.running, isFalse);
    expect(service.enabled, isTrue);
  });

  test('通知权限弹窗不阻塞文件传输，拒绝后保留后台服务且不反复弹窗', () async {
    permission = Completer<bool>();
    await service.setEnabled(true);
    await service.begin();
    expect(service.running, isTrue);
    expect(service.requesting, isTrue);
    expect(calls.last.arguments, {'explicit': false});
    permission!.complete(false);
    await Future<void>.delayed(Duration.zero);
    expect(service.canNotify, isFalse);
    expect(service.requesting, isFalse);
    expect(service.running, isTrue);
    await service.update(incoming: true, progress: 50, bytesPerSecond: 1024);
    await service.end();
    await service.begin();
    expect(methods().where((method) => method == 'requestNotificationPermission'), hasLength(1));
    expect(methods(), isNot(contains('updateForegroundService')));
    permission = null;
    notifications = true;
    await service.requestNotifications(explicit: true);
    expect(calls.last.arguments, {'explicit': true});
    expect(service.canNotify, isTrue);
    await service.end();
  });

  test('通知栏主动关闭后，迟到的进度和下一批任务不会重新启动服务', () async {
    notifications = true;
    await service.refresh();
    await service.setEnabled(true);
    await service.begin();
    running = false;
    service.interrupted('user');
    await service.update(incoming: false, progress: 50, bytesPerSecond: 1234);
    await service.end();
    await service.begin();
    expect(service.running, isFalse);
    expect(service.enabled, isFalse);
    expect(methods(), ['getTransferServiceState', 'startForegroundService']);
    await service.setEnabled(true);
    expect(service.running, isTrue);
    await service.end();
  });

  test('系统超时只停止当前服务，前台恢复能识别系统回收，下一批可再启动', () async {
    notifications = true;
    await service.refresh();
    await service.setEnabled(true);
    await service.begin();
    running = false;
    service.interrupted('timeout');
    expect(service.running, isFalse);
    expect(service.enabled, isTrue);
    expect(service.notice, contains('时限'));
    await service.end();
    await service.begin();
    expect(service.running, isTrue);
    expect(service.notice, isNull);
    running = false;
    await service.refresh();
    expect(service.running, isFalse);
    expect(service.enabled, isTrue);
    expect(service.notice, contains('已停止'));
    await service.end();
  });

  test('系统拒绝启动时可继续前台传输，后续任务仍能恢复', () async {
    failStart = true;
    notifications = true;
    await service.refresh();
    await service.setEnabled(true);
    await service.begin();
    expect(service.running, isFalse);
    expect(service.notice, contains('前台'));
    await service.end();
    failStart = false;
    await service.begin();
    expect(service.running, isTrue);
    expect(service.notice, isNull);
    await service.end();
  });

  test('关闭期间迟到的启动回执不会把服务状态改回运行中', () async {
    start = Completer<bool>();
    await service.setEnabled(true);
    final pending = service.begin();
    await service.setEnabled(false);
    start!.complete(true);
    await pending;
    await service.end();
    expect(service.enabled, isFalse);
    expect(service.running, isFalse);
    expect(methods(), ['startForegroundService', 'stopForegroundService']);
  });

  test('恢复应用发现没有任务的残留服务时主动释放', () async {
    running = true;
    await service.setEnabled(true);
    await service.refresh();
    expect(service.running, isFalse);
    expect(running, isFalse);
    expect(methods(), ['getTransferServiceState', 'stopForegroundService']);
  });

  test('旧状态查询晚于权限授权返回时保留用户最新选择', () async {
    pendingState = Completer<Map<String, bool>>();
    final pending = service.refresh();
    notifications = true;
    await service.requestNotifications(explicit: true);
    pendingState!.complete({'running': false, 'notifications': false});
    await pending;
    expect(service.canNotify, isTrue);
    pendingState = null;
    notifications = false;
    await service.refresh();
    expect(service.canNotify, isFalse);
  });

  test('系统未提供通知设置入口时可恢复，传输开关不受影响', () async {
    await service.setEnabled(true);
    failNotificationSettings = true;
    await service.requestNotifications(explicit: true);
    expect(service.settingsUnavailable, isTrue);
    expect(service.enabled, isTrue);
    expect(service.requesting, isFalse);
    failNotificationSettings = false;
    notifications = true;
    await service.requestNotifications(explicit: true);
    expect(service.settingsUnavailable, isFalse);
    expect(service.canNotify, isTrue);
  });

  testWidgets('原生服务迟迟没有启动回执时释放等待并保留前台传输', (tester) async {
    start = Completer<bool>();
    await service.setEnabled(true);
    final pending = service.begin();
    await tester.pump(const Duration(seconds: 6));
    await pending;
    expect(service.running, isFalse);
    expect(service.notice, contains('前台'));
    expect(methods(), ['startForegroundService', 'stopForegroundService']);
    start!.complete(true);
    await tester.pump();
    expect(service.running, isFalse);
    await service.end();
  });

  testWidgets('窄屏大字设置只在授权关闭时提供开启入口，通知栏关闭后同步开关', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: BackgroundTransferSettings(service: service),
            ),
          ),
        ),
      ),
    );
    expect(find.text('开启'), findsNothing);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(find.text('开启'), findsOneWidget);
    expect(find.text('后台服务运行中'), findsNothing);
    notifications = true;
    await tester.tap(find.text('开启'));
    await tester.pumpAndSettle();
    expect(calls.single.arguments, {'explicit': true});
    expect(find.text('开启'), findsNothing);
    await service.begin();
    await tester.pumpAndSettle();
    expect(find.text('后台服务运行中'), findsOneWidget);
    service.interrupted('user');
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);
    expect(find.text('后台服务运行中'), findsNothing);
    expect(tester.takeException(), isNull);
    await service.end();
  });
}
