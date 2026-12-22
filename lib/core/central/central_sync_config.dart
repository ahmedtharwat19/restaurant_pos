import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CentralSyncConfig {
  const CentralSyncConfig({
    this.baseUrl = '',
    this.branchCode = '',
    this.branchName = '',
    this.autoSync = false,
    this.intervalMinutes = 5,
  });

  final String baseUrl;
  final String branchCode;
  final String branchName;
  final bool autoSync;
  final int intervalMinutes;

  static const _storage = FlutterSecureStorage();

  CentralSyncConfig copyWith({
    String? baseUrl,
    String? branchCode,
    String? branchName,
    bool? autoSync,
    int? intervalMinutes,
  }) {
    return CentralSyncConfig(
      baseUrl: baseUrl ?? this.baseUrl,
      branchCode: branchCode ?? this.branchCode,
      branchName: branchName ?? this.branchName,
      autoSync: autoSync ?? this.autoSync,
      intervalMinutes: intervalMinutes ?? this.intervalMinutes,
    );
  }

  static String normalizeUrl(String value) {
    return value.trim().replaceAll(RegExp(r'/+$'), '');
  }

  static Future<CentralSyncConfig> load() async {
    final prefs = await SharedPreferences.getInstance();
    return CentralSyncConfig(
      baseUrl: prefs.getString('central_url') ?? '',
      branchCode: prefs.getString('central_branch_code') ?? '',
      branchName: prefs.getString('central_branch_name') ?? '',
      autoSync: prefs.getBool('central_auto_sync') ?? false,
      intervalMinutes: prefs.getInt('central_interval_minutes') ?? 5,
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('central_url', baseUrl);
    await prefs.setString('central_branch_code', branchCode);
    await prefs.setString('central_branch_name', branchName);
    await prefs.setBool('central_auto_sync', autoSync);
    await prefs.setInt('central_interval_minutes', intervalMinutes);
  }

  static Future<String?> readToken() =>
      _storage.read(key: 'central_token_v1');

  static Future<void> writeToken(String token) =>
      _storage.write(key: 'central_token_v1', value: token);

  static Future<void> clearToken() =>
      _storage.delete(key: 'central_token_v1');
}