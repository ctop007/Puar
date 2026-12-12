import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/transfer_models.dart';
import 'native_bridge.dart';

/// 本地持久化服务：保存本机唯一标识、设备名称以及已信任的电脑列表。
class StorageService {
  static const _keyClientId = 'puar_drop.client_id';
  static const _keyClientName = 'puar_drop.client_name';
  static const _keySavedComputers = 'puar_drop.saved_computers';
  static const _keyForegroundService = 'puar_drop.foreground_service';
  static const _keyReceipts = 'puar_drop.pending_receipts.';
  static const _keyIncludePrerelease = 'puar_drop.include_prerelease';

  SharedPreferences? _prefs;

  Future<SharedPreferences> _instance() async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  Future<String> getClientId() async {
    final prefs = await _instance();
    final existing = prefs.get(_keyClientId);
    if (existing is String && existing.isNotEmpty) return existing;
    final created = _randomId();
    await prefs.setString(_keyClientId, created);
    return created;
  }

  Future<String> getClientName() async {
    final prefs = await _instance();
    final existing = prefs.get(_keyClientName);
    if (existing is String && existing.trim().isNotEmpty) return existing.trim();
    final nativeName = await NativeBridge.instance.deviceDisplayName();
    await prefs.setString(_keyClientName, nativeName);
    return nativeName;
  }

  Future<void> setClientName(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _instance();
    if (!await prefs.setString(_keyClientName, trimmed)) throw StateError('名称保存失败');
  }

  /// 是否在软件运行时开启 Android 前台保活服务（默认开启）。
  Future<bool> getForegroundServiceEnabled() async {
    final prefs = await _instance();
    final enabled = prefs.get(_keyForegroundService);
    return enabled is bool ? enabled : true;
  }

  Future<void> setForegroundServiceEnabled(bool enabled) async {
    final prefs = await _instance();
    if (!await prefs.setBool(_keyForegroundService, enabled)) throw StateError('后台传输设置保存失败');
  }

  /// 检查更新时是否包含 GitHub Pre-release 预发布版本（默认开启）。
  Future<bool> getIncludePrerelease() async {
    final prefs = await _instance();
    final include = prefs.get(_keyIncludePrerelease);
    return include is bool ? include : true;
  }

  Future<void> setIncludePrerelease(bool include) async {
    final prefs = await _instance();
    if (!await prefs.setBool(_keyIncludePrerelease, include)) throw StateError('版本设置保存失败');
  }

  /// 只记已保存但未完成签收的编号，避免网络断开后重新下载同一份文件。
  Future<Set<String>> pendingReceipts(String deviceId) async {
    final prefs = await _instance();
    return prefs.getStringList('$_keyReceipts$deviceId')?.toSet() ?? <String>{};
  }

  Future<void> setPendingReceipts(String deviceId, Set<String> pending) async {
    final prefs = await _instance();
    final key = '$_keyReceipts$deviceId';
    if (pending.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setStringList(key, pending.toList());
    }
  }

  Future<List<SavedComputer>> loadSavedComputers() async {
    final prefs = await _instance();
    final raw = prefs.get(_keySavedComputers);
    if (raw is! String || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final list = <SavedComputer>[];
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          final parsed = SavedComputer.fromJson(item);
          if (parsed != null) list.add(parsed);
        }
      }
      list.sort((a, b) => b.lastConnectedAt.compareTo(a.lastConnectedAt));
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<List<SavedComputer>> upsertSavedComputer(SavedComputer computer) async {
    final list = await loadSavedComputers();
    list.removeWhere((item) => item.deviceId == computer.deviceId);
    list.insert(0, computer);
    await _saveList(list);
    return list;
  }

  Future<List<SavedComputer>> removeSavedComputer(String deviceId) async {
    final list = await loadSavedComputers();
    list.removeWhere((item) => item.deviceId == deviceId);
    await setPendingReceipts(deviceId, {});
    await _saveList(list);
    return list;
  }

  Future<void> _saveList(List<SavedComputer> list) async {
    final prefs = await _instance();
    final encoded = jsonEncode(list.map((e) => e.toJson()).toList());
    await prefs.setString(_keySavedComputers, encoded);
  }

  String _randomId() {
    final rand = Random.secure();
    final bytes = List<int>.generate(12, (_) => rand.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}
