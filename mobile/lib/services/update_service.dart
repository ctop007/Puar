import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// 校验大文件时不占用界面线程。
Future<String> _apkHash(String path) =>
    Isolate.run(() async => (await sha256.bind(File(path).openRead()).single).toString());

/// 语义化版本解析与比较工具（兼容 v1.8.0、1.8.0-beta.1、1.8.0+21 等格式）。
class SemanticVersion implements Comparable<SemanticVersion> {
  final int major;
  final int minor;
  final int patch;
  final List<String> prerelease;

  const SemanticVersion(this.major, this.minor, this.patch, [this.prerelease = const []]);

  static SemanticVersion? tryParse(String raw) {
    var cleaned = raw.trim();
    if (cleaned.startsWith('v') || cleaned.startsWith('V')) {
      cleaned = cleaned.substring(1);
    }
    if (!RegExp(
      r'^[0-9]+(?:\.[0-9]+){0,2}(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$',
    ).hasMatch(cleaned)) {
      return null;
    }
    final plusIdx = cleaned.indexOf('+');
    if (plusIdx >= 0) {
      cleaned = cleaned.substring(0, plusIdx);
    }
    final parts = cleaned.split('-');
    final coreStrings = parts.first.split('.');
    if (coreStrings.isEmpty || coreStrings.length > 3) return null;
    final nums = <int>[];
    for (final s in coreStrings) {
      final parsed = int.tryParse(s);
      if (parsed == null || parsed < 0) return null;
      nums.add(parsed);
    }
    final pre = parts.length > 1
        ? parts.sublist(1).join('-').split('.').where((e) => e.isNotEmpty).toList()
        : const <String>[];
    return SemanticVersion(nums[0], nums.length > 1 ? nums[1] : 0, nums.length > 2 ? nums[2] : 0, pre);
  }

  @override
  int compareTo(SemanticVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    if (prerelease.isEmpty && other.prerelease.isEmpty) return 0;
    if (prerelease.isEmpty) return 1;
    if (other.prerelease.isEmpty) return -1;
    final len = prerelease.length > other.prerelease.length ? prerelease.length : other.prerelease.length;
    for (var i = 0; i < len; i++) {
      if (i >= prerelease.length) return -1;
      if (i >= other.prerelease.length) return 1;
      final a = prerelease[i];
      final b = other.prerelease[i];
      if (a == b) continue;
      final an = int.tryParse(a);
      final bn = int.tryParse(b);
      if (an != null && bn != null) return an.compareTo(bn);
      if (an != null) return -1;
      if (bn != null) return 1;
      return a.compareTo(b);
    }
    return 0;
  }
}

/// GitHub Release 移动版更新信息。
class MobileReleaseInfo {
  final String tagName;
  final String version;
  final String title;
  final String notes;
  final String htmlUrl;
  final bool isPrerelease;
  final String? apkName;
  final String? apkDownloadUrl;
  final int apkSize;
  final String? apkSha256;

  const MobileReleaseInfo({
    required this.tagName,
    required this.version,
    required this.title,
    required this.notes,
    required this.htmlUrl,
    required this.isPrerelease,
    this.apkName,
    this.apkDownloadUrl,
    this.apkSize = 0,
    this.apkSha256,
  });
}

/// 首页和设置面板共享一次检查结果。旧的启动检查不能覆盖手动检查或新的版本偏好。
class MobileUpdateStatus extends ChangeNotifier {
  MobileUpdateStatus(this.service);

  final MobileUpdateService service;
  bool _includePrerelease = true;
  bool _checking = false;
  int _request = 0;
  MobileReleaseInfo? _available;
  String? _feedback;

  bool get includePrerelease => _includePrerelease;
  bool get checking => _checking;
  MobileReleaseInfo? get available => _available;
  String? get feedback => _feedback;

  set includePrerelease(bool enabled) {
    if (_includePrerelease == enabled) return;
    _request++;
    _includePrerelease = enabled;
    _checking = false;
    _available = null;
    _feedback = null;
    notifyListeners();
  }

  Future<MobileReleaseInfo?> check(String currentVersion, {bool silent = false}) async {
    if (_checking) return null;
    final request = ++_request;
    if (!silent) {
      _checking = true;
      _feedback = null;
      notifyListeners();
    }
    try {
      final found = await service.checkForUpdate(
        currentVersion: currentVersion,
        includePrerelease: _includePrerelease,
      );
      if (_request != request) return null;
      _available = found;
      if (!silent && found == null) _feedback = '当前已是最新版本';
      return found;
    } catch (error) {
      if (!silent && _request == request) {
        _feedback = error is IOException ? '请检查网络后重试' : error.toString().replaceFirst('Exception: ', '');
      }
      return null;
    } finally {
      if (_request == request) {
        _checking = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _request++;
    service.cancelDownload();
    super.dispose();
  }
}

/// 移动端应用内更新服务（对接 GitHub Releases 检查版本并流式下载 APK）。
class MobileUpdateService {
  MobileUpdateService({this.idleTimeout = const Duration(seconds: 30)});

  final Duration idleTimeout;
  static const String repositorySlug = 'ctop007/Puar';
  static final Uri releasesApiUri = Uri.parse(
    'https://api.github.com/repos/$repositorySlug/releases?per_page=10',
  );

  HttpClient? _activeDownloadClient;

  /// 检查是否有高于 [currentVersion] 的可用新版本。
  Future<MobileReleaseInfo?> checkForUpdate({
    required String currentVersion,
    bool includePrerelease = true,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await client.getUrl(releasesApiUri).timeout(const Duration(seconds: 12));
      request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      request.headers.set(HttpHeaders.userAgentHeader, 'PuarDrop/$currentVersion');
      final response = await request.close().timeout(const Duration(seconds: 12));
      final text = await utf8.decoder.bind(response).join().timeout(const Duration(seconds: 12));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 403) {
          throw Exception('GitHub 接口请求过于频繁，请稍后再试');
        }
        throw Exception('检查更新失败（状态码 ${response.statusCode}）');
      }

      final latest = selectLatestRelease(jsonBody: text, includePrerelease: includePrerelease);
      if (latest == null) return null;
      if (isVersionNewer(latest.version, currentVersion)) {
        return latest;
      }
      return null;
    } on TimeoutException {
      throw Exception('检查更新超时，请稍后重试');
    } on IOException {
      throw Exception('无法连接更新服务，请检查网络后重试');
    } on FormatException {
      throw Exception('未能读取版本信息，请稍后重试');
    } finally {
      client.close(force: true);
    }
  }

  static bool _matchesAsset(Uri uri, String name, String tag) {
    return uri.scheme == 'https' &&
        uri.host == 'github.com' &&
        uri.userInfo.isEmpty &&
        uri.port == 443 &&
        !uri.hasFragment &&
        !uri.hasQuery &&
        uri.pathSegments.length == 6 &&
        uri.pathSegments[0] == 'ctop007' &&
        uri.pathSegments[1] == 'Puar' &&
        uri.pathSegments[2] == 'releases' &&
        uri.pathSegments[3] == 'download' &&
        uri.pathSegments[4] == tag &&
        uri.pathSegments[5] == name &&
        !name.contains(RegExp(r'[/\\\x00-\x1f]')) &&
        name.toLowerCase().endsWith('.apk');
  }

  /// GitHub 会把附件重定向到下载域名。只跟随它的 HTTPS 链接，并限制重定向次数。
  Future<HttpClientResponse> _downloadResponse(HttpClient client, Uri url) async {
    for (var step = 0; step <= 5; step++) {
      final request = await client.getUrl(url).timeout(idleTimeout);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, 'PuarDrop-Updater');
      final response = await request.close().timeout(idleTimeout);
      if (!response.isRedirect) return response;
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (location == null) break;
      final next = url.resolve(location);
      if (next.scheme != 'https' ||
          next.port != 443 ||
          next.userInfo.isNotEmpty ||
          !(next.host == 'github.com' || next.host.endsWith('.githubusercontent.com'))) {
        break;
      }
      await response.drain<void>().timeout(idleTimeout);
      url = next;
    }
    throw Exception('安装包下载地址无效，请重新检查更新');
  }

  /// 每次尝试都独占临时目录，取消、失败或旧回调均不会覆盖已校验的文件。
  Future<File> downloadApk({
    required MobileReleaseInfo release,
    required String cacheDirPath,
    required void Function(int receivedBytes, int totalBytes, double bytesPerSecond) onProgress,
  }) async {
    final url = Uri.tryParse(release.apkDownloadUrl ?? '');
    final name = release.apkName;
    if (url == null || name == null || !_matchesAsset(url, name, release.tagName)) {
      throw Exception('找不到该版本的 Android 安装包');
    }
    cancelDownload();
    final client = HttpClient()..connectionTimeout = idleTimeout;
    _activeDownloadClient = client;
    Directory? staging;
    RandomAccessFile? handle;
    void ensureActive() {
      if (!identical(_activeDownloadClient, client)) throw Exception('下载已取消');
    }

    try {
      final response = await _downloadResponse(client, url);
      ensureActive();
      if (response.statusCode != HttpStatus.ok) {
        throw Exception('下载安装包失败（状态码 ${response.statusCode}）');
      }
      final declared = response.contentLength;
      final expected = release.apkSize > 0 ? release.apkSize : declared;
      if (expected < 4 || (declared >= 0 && declared != expected)) {
        throw Exception('安装包大小与发布信息不符，请重新检查更新');
      }
      final directory = await Directory('$cacheDirPath/updates').create(recursive: true);
      staging = await directory.createTemp('puar-');
      final part = File('${staging.path}/download.part');
      handle = await part.open(mode: FileMode.writeOnly);
      var received = 0;
      final watch = Stopwatch()..start();
      var lastReport = -100;
      double speed() => watch.elapsedMilliseconds > 50 ? received * 1000 / watch.elapsedMilliseconds : 0;
      await for (final chunk in response.timeout(idleTimeout)) {
        ensureActive();
        received += chunk.length;
        if (received > expected) throw Exception('安装包大小有变化，请重新检查更新');
        await handle.writeFrom(chunk);
        ensureActive();
        if (watch.elapsedMilliseconds - lastReport >= 100 && received < expected) {
          lastReport = watch.elapsedMilliseconds;
          onProgress(received, expected, speed());
        }
      }
      await handle.flush();
      await handle.close();
      handle = null;
      ensureActive();
      if (received != expected) throw Exception('安装包不完整，请重新下载');
      final header = await part.openRead(0, 4).expand((chunk) => chunk).toList();
      if (header.length != 4 || header[0] != 0x50 || header[1] != 0x4b || header[2] != 3 || header[3] != 4) {
        throw Exception('下载内容不是有效的 Android 安装包');
      }
      final hash = release.apkSha256;
      onProgress(received, expected, speed());
      ensureActive();
      if (hash != null && (await _apkHash(part.path)) != hash.toLowerCase()) {
        throw Exception('安装包校验失败，请重新下载');
      }
      ensureActive();
      final file = await part.rename('${directory.path}/$name');
      ensureActive();
      return file;
    } on TimeoutException {
      throw Exception('下载超时，请重试');
    } on FileSystemException {
      throw Exception('无法保存安装包，请检查手机存储空间');
    } on IOException {
      ensureActive();
      throw Exception('下载中断，请检查网络后重试');
    } finally {
      if (identical(_activeDownloadClient, client)) _activeDownloadClient = null;
      client.close(force: true);
      try {
        await handle?.close();
      } on FileSystemException {
        // 关闭失败时仍要清理临时文件。
      }
      try {
        await staging?.delete(recursive: true);
      } on FileSystemException {
        // 临时目录可能已被系统回收。
      }
    }
  }

  /// 取消正在进行的 APK 下载任务。
  void cancelDownload() {
    _activeDownloadClient?.close(force: true);
    _activeDownloadClient = null;
  }

  /// 比较候选版本是否高于当前版本。
  static bool isVersionNewer(String candidate, String current) {
    final next = SemanticVersion.tryParse(candidate);
    final cur = SemanticVersion.tryParse(current);
    if (next == null || cur == null) return false;
    return next.compareTo(cur) > 0;
  }

  /// 解析 GitHub Releases 列表并挑选最新可用版本与 APK 资产。
  static MobileReleaseInfo? selectLatestRelease({required String jsonBody, required bool includePrerelease}) {
    final decoded = jsonDecode(jsonBody);
    if (decoded is! List) throw const FormatException('无法读取版本列表');
    SemanticVersion? bestVersion;
    MobileReleaseInfo? bestRelease;

    for (final entry in decoded) {
      if (entry is! Map<String, dynamic>) continue;
      if (entry['draft'] == true) continue;
      if (entry['tag_name'] is! String) continue;
      final tag = (entry['tag_name'] as String).trim();
      final parsed = SemanticVersion.tryParse(tag);
      if (parsed == null) continue;
      final isPre = entry['prerelease'] == true || parsed.prerelease.isNotEmpty;
      if (isPre && !includePrerelease) continue;

      String? apkName;
      String? apkUrl;
      String? apkSha256;
      var apkSize = 0;
      final assets = entry['assets'];
      if (assets is List) {
        for (final asset in assets) {
          if (asset is! Map<String, dynamic>) continue;
          final name = asset['name'];
          final url = asset['browser_download_url'];
          if (name is! String || url is! String) continue;
          final uri = Uri.tryParse(url);
          if (uri == null || !_matchesAsset(uri, name, tag)) continue;
          final lower = name.toLowerCase();
          if (!lower.startsWith('puardrop-android-') && lower != 'app-release.apk') continue;
          if (lower.contains('debug') || (asset['state'] != null && asset['state'] != 'uploaded')) continue;
          final digest = asset['digest'];
          if (digest != null &&
              (digest is! String || !RegExp(r'^sha256:[a-fA-F0-9]{64}$').hasMatch(digest))) {
            continue;
          }
          if (asset['size'] is! int || (asset['size'] as int) < 4) continue;
          apkName = name;
          apkUrl = url;
          apkSize = asset['size'] as int;
          apkSha256 = (digest as String?)?.substring(7).toLowerCase();
          if (lower.startsWith('puardrop-android-')) break;
        }
      }
      // 仅发布桌面版时，不掩盖仍可安装的上一版 Android 更新。
      if (apkUrl == null) continue;

      final cleanVersion = tag.startsWith('v') || tag.startsWith('V') ? tag.substring(1) : tag;
      final nameText = entry['name'] is String ? (entry['name'] as String).trim() : '';
      final candidate = MobileReleaseInfo(
        tagName: tag,
        version: cleanVersion,
        title: nameText.isNotEmpty ? nameText : tag,
        notes: entry['body'] is String ? entry['body'] as String : '',
        htmlUrl: entry['html_url'] is String
            ? entry['html_url'] as String
            : 'https://github.com/$repositorySlug/releases',
        isPrerelease: isPre,
        apkName: apkName,
        apkDownloadUrl: apkUrl,
        apkSize: apkSize,
        apkSha256: apkSha256,
      );

      if (bestVersion == null || parsed.compareTo(bestVersion) > 0) {
        bestVersion = parsed;
        bestRelease = candidate;
      }
    }
    return bestRelease;
  }
}
