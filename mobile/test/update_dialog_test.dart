import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:puar_drop/pages/update_dialog.dart';
import 'package:puar_drop/services/native_bridge.dart';
import 'package:puar_drop/services/update_service.dart';
import 'package:puar_drop/theme/puar_theme.dart';

class _PendingUpdate extends MobileUpdateService {
  final result = Completer<File>();
  int downloads = 0;
  int cancellations = 0;

  @override
  Future<File> downloadApk({
    required MobileReleaseInfo release,
    required String cacheDirPath,
    required void Function(int, int, double) onProgress,
  }) {
    downloads++;
    onProgress(5, 10, 5000);
    return result.future;
  }

  @override
  void cancelDownload() => cancellations++;
}

class _UpdateHost implements NativeBridge {
  int installs = 0;
  bool allowed = true;
  int settings = 0;
  bool invalid = false;
  int verifications = 0;
  Completer<void>? verification;
  @override
  Future<String> getUpdateCacheDir() async => '/fixture';
  @override
  Future<bool> canInstallApk() async => allowed;
  @override
  Future<void> openInstallPermissionSettings() async {
    settings++;
  }

  @override
  Future<void> verifyApk(String apkPath) async {
    verifications++;
    await verification?.future;
    if (invalid) throw PlatformException(code: 'APK_INVALID', message: '签名不匹配');
  }

  @override
  Future<void> installApk(String apkPath) async {
    installs++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  Future<void> openDialog(WidgetTester tester, _PendingUpdate service, _UpdateHost host) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final release = MobileReleaseInfo(
      tagName: 'v2.0.0',
      version: '2.0.0',
      title: 'Puar 快传',
      notes: '改善手机和电脑之间的传输体验。' * 20,
      htmlUrl: '',
      isPrerelease: false,
      apkName: 'app-release.apk',
      apkSize: 10,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: PuarTheme.dark(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => AndroidUpdateDialog(release: release, updater: service, bridge: host),
            ),
            child: const Text('更新'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('更新'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载并安装'));
    await tester.pumpAndSettle();
    expect(find.text('取消下载'), findsOneWidget);
    expect(service.downloads, 1);
  }

  for (final back in [false, true]) {
    testWidgets('更新时${back ? "系统返回" : "取消下载"}，迟到的结果不再调起安装器', (tester) async {
      final service = _PendingUpdate();
      final host = _UpdateHost();
      await openDialog(tester, service, host);
      if (back) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.text('取消下载'));
      }
      service.result.complete(File('/fixture/app.apk'));
      await tester.pumpAndSettle();
      expect(service.cancellations, 1);
      expect(host.installs, 0);
      expect(find.text('更新'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('原生签名校验期间离开，完成后不再打开权限页或安装器', (tester) async {
    final service = _PendingUpdate();
    final host = _UpdateHost()..verification = Completer<void>();
    await openDialog(tester, service, host);
    service.result.complete(File('/fixture/app.apk'));
    await tester.pumpAndSettle();
    expect(host.verifications, 1);
    expect(find.text('准备安装…'), findsOneWidget);
    await tester.tap(find.text('稍后'));
    host.verification!.complete();
    await tester.pumpAndSettle();
    expect(host.installs, 0);
    expect(host.settings, 0);
    expect(find.text('更新'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('安装权限返回复用已下载文件，包校验失败后重新提供下载操作', (tester) async {
    final service = _PendingUpdate();
    final host = _UpdateHost()..allowed = false;
    await openDialog(tester, service, host);
    service.result.complete(File('/fixture/app.apk'));
    await tester.pumpAndSettle();
    expect(host.settings, 1);
    expect(host.installs, 0);
    host.allowed = true;
    host.invalid = true;
    await tester.tap(find.text('立即安装'));
    await tester.pumpAndSettle();
    expect(service.downloads, 1);
    expect(host.verifications, 2);
    expect(host.installs, 0);
    expect(find.text('签名不匹配'), findsOneWidget);
    expect(find.text('重新下载'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('校验和权限检查都通过时，只打开一次安装器', (tester) async {
    final service = _PendingUpdate();
    final host = _UpdateHost();
    await openDialog(tester, service, host);
    service.result.complete(File('/fixture/app.apk'));
    await tester.pumpAndSettle();
    expect(host.verifications, 1);
    expect(host.installs, 1);
    expect(host.settings, 0);
    expect(find.text('立即安装'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
