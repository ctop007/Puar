import 'dart:convert';

/// 局域网快传协议常量（与电脑端 Puar 保持一致）。
abstract final class TransferProtocol {
  static const int version = 1;
  static const int defaultHttpPort = 52310;
  static const int discoveryUdpPort = 52311;
  static const String announceType = 'puar_drop_announce';
  static const String probeType = 'puar_drop_probe';
  static const String qrScheme = 'puardrop';
}

/// 通过局域网 UDP 嗅探到的在线电脑设备。
class DiscoveredComputer {
  final String deviceId;
  final String deviceName;
  final String host;
  final List<String> hosts;
  final int port;
  final bool requiresPasscode;
  final DateTime lastSeenAt;

  const DiscoveredComputer({
    required this.deviceId,
    required this.deviceName,
    required this.host,
    required this.hosts,
    required this.port,
    required this.requiresPasscode,
    required this.lastSeenAt,
  });

  /// 从 UDP 广播 JSON 与实际来源 IP 解析电脑设备信息。
  static DiscoveredComputer? fromPacket(Map<String, dynamic> json, String senderIp) {
    if (json['type'] != TransferProtocol.announceType) return null;
    final deviceId = (json['deviceId'] as String?)?.trim() ?? '';
    final deviceName = (json['deviceName'] as String?)?.trim() ?? '';
    final port = (json['port'] as num?)?.toInt() ?? 0;
    if (deviceId.isEmpty || port <= 0 || port > 65535) return null;

    final rawHosts = <String>[];
    if (senderIp.isNotEmpty && senderIp != '0.0.0.0') {
      rawHosts.add(senderIp);
    }
    final declaredHost = (json['host'] as String?)?.trim() ?? '';
    if (declaredHost.isNotEmpty && !rawHosts.contains(declaredHost)) {
      rawHosts.add(declaredHost);
    }
    final list = json['hosts'];
    if (list is List) {
      for (final item in list) {
        final ip = item.toString().trim();
        if (ip.isNotEmpty && !rawHosts.contains(ip)) {
          rawHosts.add(ip);
        }
      }
    }
    if (rawHosts.isEmpty) return null;

    return DiscoveredComputer(
      deviceId: deviceId,
      deviceName: deviceName.isEmpty ? 'Mac 电脑' : deviceName,
      host: rawHosts.first,
      hosts: rawHosts,
      port: port,
      requiresPasscode: json['requiresPasscode'] != false,
      lastSeenAt: DateTime.now(),
    );
  }
}

/// 本地持久化记住的已配对电脑设备，下次同局域网自动免密连接。
class SavedComputer {
  final String deviceId;
  final String deviceName;
  final String lastHost;
  final List<String> hosts;
  final int port;
  final String token;
  final String saveDirName;
  final DateTime lastConnectedAt;

  const SavedComputer({
    required this.deviceId,
    required this.deviceName,
    required this.lastHost,
    required this.hosts,
    required this.port,
    required this.token,
    this.saveDirName = '下载',
    required this.lastConnectedAt,
  });

  SavedComputer copyWith({
    String? deviceName,
    String? lastHost,
    List<String>? hosts,
    int? port,
    String? token,
    String? saveDirName,
    DateTime? lastConnectedAt,
  }) {
    return SavedComputer(
      deviceId: deviceId,
      deviceName: deviceName ?? this.deviceName,
      lastHost: lastHost ?? this.lastHost,
      hosts: hosts ?? this.hosts,
      port: port ?? this.port,
      token: token ?? this.token,
      saveDirName: saveDirName ?? this.saveDirName,
      lastConnectedAt: lastConnectedAt ?? this.lastConnectedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'deviceId': deviceId,
        'deviceName': deviceName,
        'lastHost': lastHost,
        'hosts': hosts,
        'port': port,
        'token': token,
        'saveDirName': saveDirName,
        'lastConnectedAt': lastConnectedAt.toIso8601String(),
      };

  static SavedComputer? fromJson(Map<String, dynamic> json) {
    final deviceId = (json['deviceId'] as String?)?.trim() ?? '';
    final token = (json['token'] as String?)?.trim() ?? '';
    final lastHost = (json['lastHost'] as String?)?.trim() ?? '';
    final port = (json['port'] as num?)?.toInt() ?? 0;
    if (deviceId.isEmpty || token.isEmpty || lastHost.isEmpty || port <= 0) {
      return null;
    }
    final hosts = <String>[];
    final rawHosts = json['hosts'];
    if (rawHosts is List) {
      for (final item in rawHosts) {
        final ip = item.toString().trim();
        if (ip.isNotEmpty && !hosts.contains(ip)) hosts.add(ip);
      }
    }
    if (!hosts.contains(lastHost)) hosts.insert(0, lastHost);
    return SavedComputer(
      deviceId: deviceId,
      deviceName: (json['deviceName'] as String?)?.trim().isNotEmpty == true
          ? (json['deviceName'] as String).trim()
          : 'Mac 电脑',
      lastHost: lastHost,
      hosts: hosts,
      port: port,
      token: token,
      saveDirName: (json['saveDirName'] as String?)?.trim().isNotEmpty == true
          ? (json['saveDirName'] as String).trim()
          : '下载',
      lastConnectedAt: DateTime.tryParse(json['lastConnectedAt']?.toString() ?? '') ?? DateTime.now(),
    );
  }
}

/// 扫描电脑端二维码解析出的配对参数。
class QrPairPayload {
  final String deviceId;
  final String deviceName;
  final List<String> hosts;
  final int port;
  final String qrCode;

  const QrPairPayload({
    required this.deviceId,
    required this.deviceName,
    required this.hosts,
    required this.port,
    required this.qrCode,
  });

  /// 解析 `puardrop://pair?...` 或统一网页版 `http(s)://<ip>:<port>/?...` 二维码内容。
  static QrPairPayload? tryParse(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null) return null;
    final isLegacyScheme = uri.scheme == TransferProtocol.qrScheme && uri.host == 'pair';
    final isWebScheme = (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty;
    if (!isLegacyScheme && !isWebScheme) {
      return null;
    }
    final id = uri.queryParameters['id']?.trim() ?? '';
    final name = uri.queryParameters['name']?.trim() ?? '';
    final hostsRaw = uri.queryParameters['hosts']?.trim() ?? '';
    final port = int.tryParse(uri.queryParameters['port'] ?? '') ?? (isWebScheme ? uri.port : 0);
    final code = uri.queryParameters['code']?.trim() ?? '';
    final hosts = hostsRaw
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (isWebScheme && uri.host.isNotEmpty && !hosts.contains(uri.host)) {
      hosts.insert(0, uri.host);
    }
    if (id.isEmpty || hosts.isEmpty || port <= 0 || port > 65535 || code.isEmpty) {
      return null;
    }
    return QrPairPayload(
      deviceId: id,
      deviceName: name.isEmpty ? 'Mac 电脑' : name,
      hosts: hosts,
      port: port,
      qrCode: code,
    );
  }
}

/// 从系统分享或文件选择器获得的待上传文件条目。
class PendingUploadFile {
  final String path;
  final String name;
  final int size;

  const PendingUploadFile({
    required this.path,
    required this.name,
    required this.size,
  });
}

/// 电脑端发往手机的待接收文件条目。
class IncomingComputerFile {
  final String id;
  final String fileName;
  final int size;

  const IncomingComputerFile({
    required this.id,
    required this.fileName,
    required this.size,
  });

  static IncomingComputerFile? fromJson(Map<String, dynamic> json) {
    final id = (json['id'] as String?)?.trim() ?? '';
    final name = (json['fileName'] as String?)?.trim() ?? '';
    final size = (json['size'] as num?)?.toInt() ?? 0;
    if (id.isEmpty || name.isEmpty) return null;
    return IncomingComputerFile(id: id, fileName: name, size: size);
  }
}

/// 上传或下载任务状态枚举。
enum UploadStatus { queued, uploading, completed, failed }

/// 单条双向文件传输队列状态。
class UploadTaskItem {
  final String id;
  final String filePath;
  final String fileName;
  final int totalBytes;
  final bool isIncoming;
  final String? remoteId;
  int sentBytes;
  double bytesPerSecond;
  UploadStatus status;
  String? savedName;
  String? errorMessage;

  UploadTaskItem({
    required this.id,
    required this.filePath,
    required this.fileName,
    required this.totalBytes,
    this.isIncoming = false,
    this.remoteId,
    this.sentBytes = 0,
    this.bytesPerSecond = 0,
    this.status = UploadStatus.queued,
    this.savedName,
    this.errorMessage,
  });

  double get progress {
    if (status == UploadStatus.completed) return 1.0;
    if (totalBytes <= 0) return 0.0;
    return (sentBytes / totalBytes).clamp(0.0, 1.0);
  }
}

/// 格式化字节大小与上传速率。
abstract final class SizeFormatter {
  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const units = ['KB', 'MB', 'GB', 'TB'];
    double value = bytes / 1024.0;
    int unitIndex = 0;
    while (value >= 1024 && unitIndex < units.length - 1) {
      value /= 1024.0;
      unitIndex++;
    }
    return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${units[unitIndex]}';
  }

  static String formatSpeed(double bytesPerSecond) {
    if (bytesPerSecond <= 1) return '准备中…';
    return '${formatBytes(bytesPerSecond.round())}/s';
  }

  static String encodeJson(Object value) => jsonEncode(value);
}
