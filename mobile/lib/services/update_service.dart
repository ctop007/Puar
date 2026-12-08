import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 语义化版本解析与比较工具（兼容 v1.8.0、1.8.0-beta.1、1.8.0+21 等格式）。
class SemanticVersion implements Comparable<SemanticVersion> {
  final int major;
  final int minor;
  final int patch;
  final List<String> prerelease;

  const SemanticVersion(
    this.major,
    this.minor,
    this.patch, [
    this.prerelease = const [],
  ]);

  static SemanticVersion? tryParse(String raw) {
    var cleaned = raw.trim();
    if (cleaned.startsWith('v') || cleaned.startsWith('V')) {
      cleaned = cleaned.substring(1);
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
    return SemanticVersion(
      nums[0],
      nums.length > 1 ? nums[1] : 0,
      nums.length > 2 ? nums[2] : 0,
      pre,
    );
  }

  @override
  int compareTo(SemanticVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    if (prerelease.isEmpty && other.prerelease.isEmpty) return 0;
    if (prerelease.isEmpty) return 1;
    if (other.prerelease.isEmpty) return -1;
    final len = prerelease.length > other.prerelease.length
        ? prerelease.length
        : other.prerelease.length;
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
  });
}

/// 移动端应用内更新服务（对接 GitHub Releases 检查版本并流式下载 APK）。
class MobileUpdateService {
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

      final latest = selectLatestRelease(
        jsonBody: text,
        includePrerelease: includePrerelease,
      );
      if (latest == null) return null;
      if (isVersionNewer(latest.version, currentVersion)) {
        return latest;
      }
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// 流式下载更新 APK 到本地缓存目录，支持进度回调与中途取消。
  Future<File> downloadApk({
    required MobileReleaseInfo release,
    required String cacheDirPath,
    required void Function(int receivedBytes, int totalBytes, double bytesPerSecond) onProgress,
  }) async {
    final url = release.apkDownloadUrl;
    if (url == null || url.isEmpty) {
      throw Exception('该版本未附带 Android APK 安装包');
    }

    cancelDownload();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    _activeDownloadClient = client;

    final safeFileName = (release.apkName ?? 'PuarDrop-${release.version}.apk')
        .replaceAll(RegExp(r'[/\\:*?"<>|]'), '_');
    final targetFile = File('$cacheDirPath/$safeFileName');
    final tempFile = File('$cacheDirPath/$safeFileName.part');
    IOSink? sink;

    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.userAgentHeader, 'PuarDrop-Updater');
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('下载安装包失败（状态码 ${response.statusCode}）');
      }

      final total = response.contentLength > 0 ? response.contentLength : release.apkSize;
      await tempFile.parent.create(recursive: true);
      if (await tempFile.exists()) await tempFile.delete();
      sink = tempFile.openWrite();

      var received = 0;
      final startedAt = DateTime.now();
      var lastReport = DateTime.fromMillisecondsSinceEpoch(0);

      await for (final chunk in response) {
        sink.add(chunk);
        received += chunk.length;
        final now = DateTime.now();
        if (now.difference(lastReport).inMilliseconds >= 100) {
          lastReport = now;
          final elapsed = now.difference(startedAt).inMilliseconds / 1000.0;
          final speed = elapsed > 0.05 ? received / elapsed : 0.0;
          onProgress(received, total, speed);
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (await targetFile.exists()) await targetFile.delete();
      await tempFile.rename(targetFile.path);
      final elapsed = DateTime.now().difference(startedAt).inMilliseconds / 1000.0;
      onProgress(received, total > 0 ? total : received, elapsed > 0.05 ? received / elapsed : 0.0);
      return targetFile;
    } catch (e) {
      await sink?.close();
      if (await tempFile.exists()) await tempFile.delete();
      rethrow;
    } finally {
      if (identical(_activeDownloadClient, client)) {
        _activeDownloadClient = null;
      }
      client.close(force: true);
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
  static MobileReleaseInfo? selectLatestRelease({
    required String jsonBody,
    required bool includePrerelease,
  }) {
    final decoded = jsonDecode(jsonBody);
    if (decoded is! List) return null;
    SemanticVersion? bestVersion;
    MobileReleaseInfo? bestRelease;

    for (final entry in decoded) {
      if (entry is! Map<String, dynamic>) continue;
      if (entry['draft'] == true) continue;
      final isPre = entry['prerelease'] == true;
      if (isPre && !includePrerelease) continue;
      final tag = (entry['tag_name'] as String?)?.trim() ?? '';
      final parsed = SemanticVersion.tryParse(tag);
      if (parsed == null) continue;

      String? apkName;
      String? apkUrl;
      var apkSize = 0;
      final assets = entry['assets'];
      if (assets is List) {
        for (final asset in assets) {
          if (asset is! Map<String, dynamic>) continue;
          final name = (asset['name'] as String?) ?? '';
          final url = (asset['browser_download_url'] as String?) ?? '';
          if (name.toLowerCase().endsWith('.apk') && url.isNotEmpty) {
            apkName = name;
            apkUrl = url;
            apkSize = (asset['size'] as num?)?.toInt() ?? 0;
            break;
          }
        }
      }

      final cleanVersion = tag.startsWith('v') || tag.startsWith('V') ? tag.substring(1) : tag;
      final nameText = (entry['name'] as String?)?.trim();
      final candidate = MobileReleaseInfo(
        tagName: tag,
        version: cleanVersion,
        title: (nameText != null && nameText.isNotEmpty) ? nameText : tag,
        notes: (entry['body'] as String?) ?? '',
        htmlUrl: (entry['html_url'] as String?) ?? 'https://github.com/$repositorySlug/releases',
        isPrerelease: isPre,
        apkName: apkName,
        apkDownloadUrl: apkUrl,
        apkSize: apkSize,
      );

      if (bestVersion == null || parsed.compareTo(bestVersion) > 0) {
        bestVersion = parsed;
        bestRelease = candidate;
      }
    }
    return bestRelease;
  }
}
