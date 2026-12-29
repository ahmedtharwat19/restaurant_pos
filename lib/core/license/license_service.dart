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
import 'local_test_mode.dart';

class LicenseService {
  final AppDatabase db;

  /// يسمح للاختبارات بعزل ملف مرآة الديمو عن مستندات المستخدم الحقيقية.
  final Future<Directory> Function()? mirrorDirProvider;

  LicenseService(this.db, {this.mirrorDirProvider});

  static LicenseService? _instance;
  static LicenseService get instance => _instance!;
  static set instance(LicenseService value) => _instance = value;

  static const String _publicKeyBase64 =
      '2YvaBI0PQnulucFLW_XitiK8ALBLBEghvmDPrXF9iXU=';

  static const String _localDemoMarker = 'LOCAL_DEMO_V1';
  static const int _localDemoDays = 30;
  static const String _demoAppNamespace = 'restaurant_pos';
  static const String _demoMirrorV2Prefix = 'demo_v2|';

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

  /// [licenseJson] يُضمَن في الختم حتى لا يمكن رفع الحدود أو تعديل الصلاحيات
  /// بتعديل ملف قاعدة البيانات مباشرة. تمرير null يُنتج الختم القديم، ويُقبل
  /// فقط أثناء الترقية ثم يُعاد كتابته بالصيغة الجديدة.
  Future<String> _computeSeal({
    required String rawCode,
    required String activationDate,
    required String lastCheckDate,
    required int? remainingDays,
    required String deviceFingerprint,
    String? licenseJson,
  }) async {
    final key = await _integrityKey();
    final base =
        '$rawCode|$activationDate|$lastCheckDate|$remainingDays|$deviceFingerprint';
    final payload = licenseJson == null ? base : '$base|$licenseJson';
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

    final licenseJson = jsonEncode(license.toJson());
    final seal = await _computeSeal(
      rawCode: _localDemoMarker,
      activationDate: nowIso,
      lastCheckDate: nowIso,
      remainingDays: _localDemoDays,
      deviceFingerprint: fingerprint,
      licenseJson: licenseJson,
    );

    await db.customStatement(
      'INSERT OR REPLACE INTO license_table '
      '(id, license_json, activated_at, last_check_date, remaining_days, raw_code, integrity_seal) '
      'VALUES (?, ?, ?, ?, ?, ?, ?)',
      [
        1,
        licenseJson,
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
    await _writeDemoMirror(activatedAt: now);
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

    final features =
        (decoded['features'] as List?)?.map((e) => e.toString()).toList();
    final license = LicenseData(
      customerName: decoded['customerName'] as String,
      maxUsers: decoded['maxUsers'] as int,
      maxDevices: decoded['maxDevices'] as int,
      plan: plan,
      features: features ?? const <String>[],
      issuedAt: issuedAt,
      expiresAt: expiresAt,
      totalDays: (issuedAt != null && expiresAt != null)
          ? expiresAt.difference(issuedAt).inDays
          : null,
    );

    final nowIso = now.toIso8601String();
    final remaining = expiresAt?.difference(now).inDays;
    final licenseJson = jsonEncode(license.toJson());

    final seal = await _computeSeal(
      rawCode: rawCodeText,
      activationDate: nowIso,
      lastCheckDate: nowIso,
      remainingDays: remaining,
      deviceFingerprint: currentFingerprint,
      licenseJson: licenseJson,
    );

    await db.customStatement(
      'INSERT OR REPLACE INTO license_table '
      '(id, license_json, activated_at, last_check_date, remaining_days, raw_code, integrity_seal) '
      'VALUES (?, ?, ?, ?, ?, ?, ?)',
      [
        1,
        licenseJson,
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
    if (plan == 'demo') await _writeDemoMirror(activatedAt: issuedAt ?? now);
    return 'ok';
  }

  Future<LicenseCheckResult> validate() async {
    await _restoreDemoFromMirrorIfNeeded();
    final now = DateTime.now();
    final fingerprint = await DeviceFingerprint.get();

    final activated = await (db.select(db.activatedDeviceTable)
          ..where((t) => t.deviceFingerprint.equals(fingerprint))
          ..limit(1))
        .get();
    if (activated.isEmpty) {
      return const LicenseCheckResult(false, 'license_error_not_activated');
    }

    final rows = await (db.select(db.licenseTable)
          ..where((t) => t.id.equals(1))
          ..limit(1))
        .get();
    if (rows.isEmpty) {
      return const LicenseCheckResult(false, 'license_error_not_activated');
    }

    final row = rows.first;
    final rawCode = row.rawCode;
    final storedSeal = row.integritySeal;

    // الختم الجديد يغطي بيانات الترخيص أيضًا. الختم القديم يُقبل لمرة واحدة
    // ثم يُعاد كتابته بالصيغة الجديدة حتى لا تُقفل التراخيص المُفعّلة قديمًا.
    final currentSeal = await _computeSeal(
      rawCode: rawCode,
      activationDate: row.activatedAt,
      lastCheckDate: row.lastCheckDate,
      remainingDays: row.remainingDays,
      deviceFingerprint: fingerprint,
      licenseJson: row.licenseJson,
    );
    final legacySeal = await _computeSeal(
      rawCode: rawCode,
      activationDate: row.activatedAt,
      lastCheckDate: row.lastCheckDate,
      remainingDays: row.remainingDays,
      deviceFingerprint: fingerprint,
    );
    if (storedSeal != currentSeal && storedSeal != legacySeal) {
      return const LicenseCheckResult(false, 'license_error_data_tampered');
    }

    final lastCheck = DateTime.tryParse(row.lastCheckDate);
    if (isClockRolledBack(now, lastCheck)) {
      return const LicenseCheckResult(false, 'license_error_clock_changed');
    }

    late final LicenseData license;
    if (rawCode == _localDemoMarker) {
      // الديمو بياناته ثابتة؛ تُستعاد من تاريخ التفعيل المُختوم بدل الثقة
      // بـ license_json القابل للتعديل محليًا.
      final issuedAt = DateTime.tryParse(row.activatedAt);
      if (issuedAt == null) {
        return const LicenseCheckResult(false, 'license_error_data_tampered');
      }
      license = LicenseData(
        customerName: 'Trial',
        maxUsers: 1,
        maxDevices: 1,
        plan: 'demo',
        issuedAt: issuedAt,
        expiresAt: issuedAt.add(const Duration(days: _localDemoDays)),
        totalDays: _localDemoDays,
      );
    } else {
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
      final issuedAt = decoded['issuedAt'] as DateTime?;
      if (issuedAt != null &&
          now.isBefore(issuedAt.subtract(_clockSkewTolerance))) {
        return const LicenseCheckResult(false, 'license_error_clock_changed');
      }
      license = LicenseData(
        customerName: decoded['customerName'] as String,
        maxUsers: decoded['maxUsers'] as int,
        maxDevices: decoded['maxDevices'] as int,
        plan: decoded['plan'] as String? ?? 'custom',
        features:
            (decoded['features'] as List?)?.map((e) => e.toString()).toList() ??
                const <String>[],
        issuedAt: issuedAt,
        expiresAt: decoded['expiresAt'] as DateTime?,
      );
    }

    final expiresAt = license.expiresAt;
    if (expiresAt != null && now.isAfter(expiresAt)) {
      return const LicenseCheckResult(false, 'license_error_expired');
    }

    final remaining = expiresAt?.difference(now).inDays;
    final canonicalJson = jsonEncode(license.toJson());
    await _updateLastCheck(
      db: db,
      rawCode: rawCode,
      row: row,
      fingerprint: fingerprint,
      remaining: remaining,
      now: now,
      licenseJson: canonicalJson,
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
    required String licenseJson,
  }) async {
    final nowIso = now.toIso8601String();
    final newSeal = await _computeSeal(
      rawCode: rawCode,
      activationDate: row.activatedAt,
      lastCheckDate: nowIso,
      remainingDays: remaining,
      deviceFingerprint: fingerprint,
      licenseJson: licenseJson,
    );
    await db.customStatement(
      'UPDATE license_table SET license_json = ?, last_check_date = ?, remaining_days = ?, integrity_seal = ? WHERE id = 1',
      [licenseJson, nowIso, remaining, newSeal],
    );
  }

  Future<LicenseData?> getActiveLicense() async {
    final rows = await (db.select(db.licenseTable)
          ..where((t) => t.id.equals(1))
          ..limit(1))
        .get();
    if (rows.isEmpty) return null;
    return LicenseData.fromJson(
      jsonDecode(rows.first.licenseJson) as Map<String, dynamic>,
    );
  }

  Future<bool> hasFeature(String feature) async =>
      (await getActiveLicense())?.hasFeature(feature) ?? false;

  /// تُستدعى قبل إضافة مستخدم. غياب الترخيص يعني عدم وجود قيد (حالة الاختبار
  /// أو قبل التفعيل)، لكن التطبيق نفسه محجوز خلف LicenseGate.
  Future<void> ensureUserSlotAvailable() async {
    final license = await getActiveLicense();
    if (license == null) return;
    final limit = LocalTestMode.userLimit(license.effectiveMaxUsers);
    if (limit <= 0) return;
    final rows = await db
        .customSelect('SELECT COUNT(*) AS c FROM users WHERE is_active = 1')
        .get();
    final count = (rows.first.data['c'] as num?)?.toInt() ?? 0;
    if (count >= limit) throw StateError('license_error_user_limit');
  }

  /// تُستدعى قبل اعتماد جهاز جديد. الأجهزة المعتمدة فقط تُحتسب.
  Future<void> ensureDeviceSlotAvailable() async {
    final license = await getActiveLicense();
    if (license == null) return;
    final limit = LocalTestMode.deviceLimit(license.effectiveMaxDevices);
    if (limit <= 0) return;
    final rows = await db
        .customSelect(
            "SELECT COUNT(*) AS c FROM devices WHERE status = 'approved'")
        .get();
    final count = (rows.first.data['c'] as num?)?.toInt() ?? 0;
    if (count >= limit) throw StateError('license_error_device_limit');
  }

  /// Limits shown in the manager dashboard; raised only in local QA mode.
  static int displayedUserLimit(LicenseData? license) =>
      LocalTestMode.userLimit(license?.effectiveMaxUsers);

  static int displayedDeviceLimit(LicenseData? license) =>
      LocalTestMode.deviceLimit(license?.effectiveMaxDevices);

  static bool get isLocalTestMode => LocalTestMode.isEnabled;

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
      // Namespaced per app so a demo used by another PureSip app (e.g. payroll)
      // does not block POS demo on the same machine.
      return File(
          '${dir.path}${Platform.pathSeparator}.lic_mirror_$_demoAppNamespace');
    } catch (_) {
      return null;
    }
  }

  Future<String> _demoMirrorSeal({String? activatedAt}) async {
    final fp = await DeviceFingerprint.get();
    const base = 'demo_used|$_demoAppNamespace';
    final payload =
        activatedAt == null ? '$base|$fp' : '$base|$fp|$activatedAt';
    return Hmac(sha256, await _integrityKey())
        .convert(utf8.encode(payload))
        .toString();
  }

  /// يُقرأ ملف منع تكرار الديمو (خاص بكل تطبيق). يُرجع تاريخ التفعيل إذا كان
  /// الختم صحيحًا: النسخة v2 تحمل التاريخ مختومًا، والنسخة القديمة v1 تعتمد
  /// على تاريخ تعديل الملف ويتم ترقيتها لـ v2 عند أول استعادة.
  Future<DateTime?> _demoMirrorActivation() async {
    try {
      final f = await _demoMirrorFile();
      if (f == null || !await f.exists()) return null;
      final content = (await f.readAsString()).trim();
      if (content.startsWith(_demoMirrorV2Prefix)) {
        final parts = content.split('|');
        if (parts.length != 3) return null;
        final activatedAt = DateTime.tryParse(parts[1]);
        if (activatedAt == null) return null;
        return parts[2] == await _demoMirrorSeal(activatedAt: parts[1])
            ? activatedAt.toUtc()
            : null;
      }
      if (content == await _demoMirrorSeal()) {
        return (await f.stat()).modified.toUtc();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> _demoMirrorExists() async =>
      await _demoMirrorActivation() != null;

  Future<void> _writeDemoMirror({DateTime? activatedAt}) async {
    try {
      final f = await _demoMirrorFile();
      if (f == null) return;
      final iso = activatedAt?.toIso8601String();
      final value = iso == null
          ? await _demoMirrorSeal()
          : '$_demoMirrorV2Prefix$iso|'
              '${await _demoMirrorSeal(activatedAt: iso)}';
      await f.writeAsString(value, flush: true);
    } catch (_) {
      // best-effort mirror; DB remains source of truth
    }
  }

  /// قاعدة البيانات على ويندوز portable (جنب الـ exe)، فإعادة البناء أو نقل
  /// النسخة بتعمل قاعدة جديدة فاضية. المرآة المختومة بتستعيد نفس الديمو
  /// بمدته الأصلية من غير ما تسمح بتفعيل ديمو تاني على نفس الجهاز.
  Future<void> _restoreDemoFromMirrorIfNeeded() async {
    final activatedAt = await _demoMirrorActivation();
    if (activatedAt == null) return;
    final now = DateTime.now();
    final expiresAt = activatedAt.add(const Duration(days: _localDemoDays));
    if (now.isBefore(activatedAt.subtract(_clockSkewTolerance)) ||
        !now.isBefore(expiresAt)) {
      return;
    }

    final activated =
        await (db.select(db.activatedDeviceTable)..limit(1)).get();
    final licenseRows = await (db.select(db.licenseTable)
          ..where((t) => t.id.equals(1))
          ..limit(1))
        .get();
    if (activated.isNotEmpty || licenseRows.isNotEmpty) return;

    final fingerprint = await DeviceFingerprint.get();
    final activatedIso = activatedAt.toIso8601String();
    final nowIso = now.toIso8601String();
    final license = LicenseData(
      customerName: 'Trial',
      maxUsers: 1,
      maxDevices: 1,
      plan: 'demo',
      issuedAt: activatedAt,
      expiresAt: expiresAt,
      totalDays: _localDemoDays,
    );
    final licenseJson = jsonEncode(license.toJson());
    final remaining = expiresAt.difference(now).inDays;
    final seal = await _computeSeal(
      rawCode: _localDemoMarker,
      activationDate: activatedIso,
      lastCheckDate: nowIso,
      remainingDays: remaining,
      deviceFingerprint: fingerprint,
      licenseJson: licenseJson,
    );
    await db.customStatement(
      'INSERT OR REPLACE INTO license_table '
      '(id, license_json, activated_at, last_check_date, remaining_days, raw_code, integrity_seal) '
      'VALUES (?, ?, ?, ?, ?, ?, ?)',
      [
        1,
        licenseJson,
        activatedIso,
        nowIso,
        remaining,
        _localDemoMarker,
        seal,
      ],
    );
    await db.customStatement(
      'INSERT OR REPLACE INTO activated_device_table '
      '(device_fingerprint, slot_number, activated_at) VALUES (?, ?, ?)',
      [fingerprint, 0, activatedIso],
    );
    await db.customStatement(
      'INSERT OR REPLACE INTO app_meta_table (key, value) VALUES (?, ?)',
      ['demo_used', 'true'],
    );
    await _writeDemoMirror(activatedAt: activatedAt);
  }

  Future<Directory> _getSupportDir() async {
    final override = await mirrorDirProvider?.call();
    return override ?? await getApplicationDocumentsDirectory();
  }

  /// أغلق قاعدة بيانات الترخيص عند إنهاء التطبيق لتجنب تضارب الملفات على Windows.
  Future<void> close() async {
    await db.close();
  }
}
