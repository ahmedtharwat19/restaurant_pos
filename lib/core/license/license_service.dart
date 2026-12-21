import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../db/app_database.dart';
import 'device_fingerprint.dart';
import 'license_crypto.dart';
import 'license_model.dart';

class LicenseService {
  final AppDatabase db;

  LicenseService(this.db);

  static LicenseService? _instance;
  static LicenseService get instance => _instance!;
  static set instance(LicenseService value) => _instance = value;

  static const String _publicKeyBase64 =
      '2YvaBI0PQnulucFLW_XitiK8ALBLBEghvmDPrXF9iXU=';

  static const String _localDemoMarker = 'LOCAL_DEMO_V1';
  static const int _localDemoDays = 30;

  static const Duration _clockSkewTolerance = Duration(minutes: 10);

  static bool isClockRolledBack(DateTime now, DateTime? lastCheck) {
    if (lastCheck == null) return false;
    return now.isBefore(lastCheck.subtract(_clockSkewTolerance));
  }

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(),
  );
  static const String _integrityKeyName = 'license_integrity_key_v2';

  Future<List<int>>? _integrityKeyFuture;

  Future<List<int>> _integrityKey() {
    return _integrityKeyFuture ??= _loadOrCreateIntegrityKey();
  }

  Future<List<int>> _loadOrCreateIntegrityKey() async {
    final existing = await _storage.read(key: _integrityKeyName);
    if (existing != null && existing.isNotEmpty) {
      return base64Decode(existing);
    }
    final rnd = Random.secure();
    final key = List<int>.generate(32, (_) => rnd.nextInt(256));
    await _storage.write(key: _integrityKeyName, value: base64Encode(key));
    final verify = await _storage.read(key: _integrityKeyName);
    if (verify == null || verify.isEmpty) {
      throw StateError('license_integrity_key_persistence_failed');
    }
    return key;
  }

  Future<String> _computeSeal({
    required String rawCode,
    required String activationDate,
    required String lastCheckDate,
    required int? remainingDays,
    required String deviceFingerprint,
  }) async {
    final key = await _integrityKey();
    final payload =
        '$rawCode|$activationDate|$lastCheckDate|$remainingDays|$deviceFingerprint';
    return Hmac(sha256, key).convert(utf8.encode(payload)).toString();
  }

  Future<String> activateFromBytes(List<int> licenseFileBytes) async {
    final decoded = await LicenseCrypto.verifyAndDecode(
      licenseFileBytes: licenseFileBytes,
      publicKeyBase64Url: _publicKeyBase64,
    );
    if (decoded == null) return 'license_error_invalid_code';
    return _activateWithDecoded(
      decoded: decoded,
      rawCodeText: base64Url.encode(licenseFileBytes),
    );
  }

  Future<String> activate(String pastedCode) async {
    try {
      final bytes = base64Url.decode(pastedCode.trim());
      return await activateFromBytes(bytes);
    } catch (_) {
      return 'license_error_invalid_code';
    }
  }

  Future<bool> isDemoAvailable() async {
    final used = await _getMeta('demo_used');
    return used != 'true';
  }

  Future<String> activateLocalDemo() async {
    if (await _getMeta('demo_used') == 'true') {
      return 'license_error_demo_already_used';
    }

    final fingerprint = await DeviceFingerprint.get();
    final now = DateTime.now();
    final expiresAt = now.add(const Duration(days: _localDemoDays));
    final nowIso = now.toIso8601String();

    final license = LicenseData(
      customerName: 'Trial',
      maxUsers: 1,
      maxDevices: 1,
      plan: 'demo',
      issuedAt: now,
      expiresAt: expiresAt,
      totalDays: _localDemoDays,
    );

    final seal = await _computeSeal(
      rawCode: _localDemoMarker,
      activationDate: nowIso,
      lastCheckDate: nowIso,
      remainingDays: _localDemoDays,
      deviceFingerprint: fingerprint,
    );

    await db.customStatement(
      'INSERT OR REPLACE INTO license_table '
      '(id, license_json, activated_at, last_check_date, remaining_days, raw_code, integrity_seal) '
      'VALUES (?, ?, ?, ?, ?, ?, ?)',
      [
        1,
        jsonEncode(license.toJson()),
        nowIso,
        nowIso,
        _localDemoDays,
        _localDemoMarker,
        seal,
      ],
    );
    await db.customStatement(
      'INSERT OR REPLACE INTO activated_device_table '
      '(device_fingerprint, slot_number, activated_at) VALUES (?, ?, ?)',
      [fingerprint, 0, nowIso],
    );
    await db.customStatement(
      'INSERT OR REPLACE INTO app_meta_table (key, value) VALUES (?, ?)',
      ['demo_used', 'true'],
    );
    await _writeDemoMirror();
    return 'ok';
  }

  Future<String> _activateWithDecoded({
    required Map<String, dynamic> decoded,
    required String rawCodeText,
  }) async {
    final currentFingerprint = await DeviceFingerprint.get();
    final storedHash = decoded['deviceFingerprintHash'] as List<int>;
    if (!LicenseCrypto.fingerprintMatches(currentFingerprint, storedHash)) {
      return 'license_error_device_mismatch';
    }

    final plan = decoded['plan'] as String? ?? 'custom';
    if (plan == 'demo' && await _getMeta('demo_used') == 'true') {
      return 'license_error_demo_already_used';
    }

    final issuedAt = decoded['issuedAt'] as DateTime?;
    final expiresAt = decoded['expiresAt'] as DateTime?;
    final now = DateTime.now();
    if (issuedAt != null &&
        now.isBefore(issuedAt.subtract(_clockSkewTolerance))) {
      return 'license_error_clock_changed';
    }
    if (expiresAt != null && now.isAfter(expiresAt)) {
      return 'license_error_expired';
    }

    final license = LicenseData(
      customerName: decoded['customerName'] as String,
      maxUsers: decoded['maxUsers'] as int,
      maxDevices: decoded['maxDevices'] as int,
      plan: plan,
      issuedAt: issuedAt,
      expiresAt: expiresAt,
      totalDays: (issuedAt != null && expiresAt != null)
        ? expiresAt.difference(issuedAt).inDays
        : null,
    );

    final nowIso = now.toIso8601String();
    final remaining = expiresAt?.difference(now).inDays;

    final seal = await _computeSeal(
      rawCode: rawCodeText,
      activationDate: nowIso,
      lastCheckDate: nowIso,
      remainingDays: remaining,
      deviceFingerprint: currentFingerprint,
    );

    await db.customStatement(
      'INSERT OR REPLACE INTO license_table '
      '(id, license_json, activated_at, last_check_date, remaining_days, raw_code, integrity_seal) '
      'VALUES (?, ?, ?, ?, ?, ?, ?)',
      [
        1,
        jsonEncode(license.toJson()),
        nowIso,
        nowIso,
        remaining,
        rawCodeText,
        seal,
      ],
    );
    await db.customStatement(
      'INSERT OR REPLACE INTO activated_device_table '
      '(device_fingerprint, slot_number, activated_at) VALUES (?, ?, ?)',
      [currentFingerprint, decoded['slotNumber'] ?? 0, nowIso],
    );
    if (plan == 'demo') {
      await db.customStatement(
        'INSERT OR REPLACE INTO app_meta_table (key, value) VALUES (?, ?)',
        ['demo_used', 'true'],
      );
    }
    if (plan == 'demo') await _writeDemoMirror();
    return 'ok';
  }

  Future<LicenseCheckResult> validate() async {
    final now = DateTime.now();
    final fingerprint = await DeviceFingerprint.get();

    final activated = await (db.select(db.activatedDeviceTable)
          ..where((t) => t.deviceFingerprint.equals(fingerprint))
          ..limit(1))
        .get();
    if (activated.isEmpty) {
      return const LicenseCheckResult(false, 'license_error_not_activated');
    }

    final rows = await (db.select(db.licenseTable)..where((t) => t.id.equals(1))..limit(1)).get();
    if (rows.isEmpty) {
      return const LicenseCheckResult(false, 'license_error_not_activated');
    }

    final row = rows.first;
    final rawCode = row.rawCode;
    final storedSeal = row.integritySeal;

    final expectedSeal = await _computeSeal(
      rawCode: rawCode,
      activationDate: row.activatedAt,
      lastCheckDate: row.lastCheckDate,
      remainingDays: row.remainingDays,
      deviceFingerprint: fingerprint,
    );
    if (expectedSeal != storedSeal) {
      return const LicenseCheckResult(false, 'license_error_data_tampered');
    }

    final lastCheck = DateTime.tryParse(row.lastCheckDate);
    if (isClockRolledBack(now, lastCheck)) {
      return const LicenseCheckResult(false, 'license_error_clock_changed');
    }

    if (rawCode == _localDemoMarker) {
      final licenseData = LicenseData.fromJson(
        jsonDecode(row.licenseJson) as Map<String, dynamic>,
      );
      final expiresAt = licenseData.expiresAt;
      if (expiresAt == null) {
        return const LicenseCheckResult(false, 'license_error_data_tampered');
      }
      if (now.isAfter(expiresAt)) {
        return const LicenseCheckResult(false, 'license_error_expired');
      }
      final remaining = expiresAt.difference(now).inDays;
      await _updateLastCheck(
        db: db,
        rawCode: rawCode,
        row: row,
        fingerprint: fingerprint,
        remaining: remaining,
        now: now,
      );
      return LicenseCheckResult(true, 'ok', remainingDays: remaining);
    }

    Map<String, dynamic>? decoded;
    try {
      decoded = await LicenseCrypto.verifyAndDecode(
        licenseFileBytes: base64Url.decode(rawCode),
        publicKeyBase64Url: _publicKeyBase64,
      );
    } catch (_) {
      decoded = null;
    }
    if (decoded == null) {
      return const LicenseCheckResult(false, 'license_error_data_tampered');
    }

    final expiresAt = decoded['expiresAt'] as DateTime?;
    if (expiresAt != null && now.isAfter(expiresAt)) {
      return const LicenseCheckResult(false, 'license_error_expired');
    }

    final remaining = expiresAt?.difference(now).inDays;
    await _updateLastCheck(
      db: db,
      rawCode: rawCode,
      row: row,
      fingerprint: fingerprint,
      remaining: remaining,
      now: now,
    );
    return LicenseCheckResult(true, 'ok', remainingDays: remaining);
  }

  Future<void> _updateLastCheck({
    required AppDatabase db,
    required String rawCode,
    required dynamic row,
    required String fingerprint,
    required int? remaining,
    required DateTime now,
  }) async {
    final nowIso = now.toIso8601String();
    final newSeal = await _computeSeal(
      rawCode: rawCode,
      activationDate: row.activatedAt,
      lastCheckDate: nowIso,
      remainingDays: remaining,
      deviceFingerprint: fingerprint,
    );
    await db.customStatement(
      'UPDATE license_table SET last_check_date = ?, remaining_days = ?, integrity_seal = ? WHERE id = 1',
      [nowIso, remaining, newSeal],
    );
  }

  Future<LicenseData?> getActiveLicense() async {
    final rows = await (db.select(db.licenseTable)..where((t) => t.id.equals(1))..limit(1)).get();
    if (rows.isEmpty) return null;
    return LicenseData.fromJson(
      jsonDecode(rows.first.licenseJson) as Map<String, dynamic>,
    );
  }

  Future<int?> getRemainingDaysDisplay() async {
    final license = await getActiveLicense();
    return license?.computedRemainingDays;
  }

  Future<String> currentDeviceFingerprint() => DeviceFingerprint.get();

  Future<Map<String, dynamic>?> verifyLicenseBytes(List<int> bytes) {
    return LicenseCrypto.verifyAndDecode(
      licenseFileBytes: bytes,
      publicKeyBase64Url: _publicKeyBase64,
    );
  }

  Future<String?> _getMeta(String key) async {
    final rows = await (db.select(db.appMetaTable)
          ..where((t) => t.key.equals(key))
          ..limit(1))
        .get();
    final value = rows.isEmpty ? null : rows.first.value;
    if (key == 'demo_used' && value != 'true' && await _demoMirrorExists()) {
      return 'true';
    }
    return value;
  }

  Future<File?> _demoMirrorFile() async {
    if (kIsWeb) return null;
    try {
      final dir = await _getSupportDir();
      return File('${dir.path}${Platform.pathSeparator}.lic_mirror');
    } catch (_) {
      return null;
    }
  }

  Future<String> _demoMirrorSeal() async {
    final fp = await DeviceFingerprint.get();
    final key = await _integrityKey();
    return Hmac(sha256, key).convert(utf8.encode('demo_used|$fp')).toString();
  }

  Future<bool> _demoMirrorExists() async {
    try {
      final f = await _demoMirrorFile();
      if (f == null || !await f.exists()) return false;
      return (await f.readAsString()).trim() == await _demoMirrorSeal();
    } catch (_) {
      return false;
    }
  }

  Future<void> _writeDemoMirror() async {
    try {
      final f = await _demoMirrorFile();
      if (f == null) return;
      await f.writeAsString(await _demoMirrorSeal(), flush: true);
    } catch (_) {
      // best-effort mirror; DB remains source of truth
    }
  }

  Future<Directory> _getSupportDir() async {
    return await getApplicationDocumentsDirectory();
  }

  /// أغلق قاعدة بيانات الترخيص عند إنهاء التطبيق لتجنب تضارب الملفات على Windows.
  Future<void> close() async {
    await db.close();
  }
}
