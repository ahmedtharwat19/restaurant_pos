import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
// ignore: depend_on_referenced_packages
import 'package:device_info_plus_platform_interface/device_info_plus_platform_interface.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos/core/db/app_database.dart';
import 'package:restaurant_pos/core/license/license_service.dart';

void main() {
  late Directory mirrorDir;
  late AppDatabase db;
  late LicenseService service;

  setUpAll(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    DeviceInfoPlatform.instance = _FakeDeviceInfo();
    FlutterSecureStoragePlatform.instance = _FakeSecureStorage();
  });

  tearDownAll(() {
    debugDefaultTargetPlatformOverride = null;
  });

  setUp(() async {
    mirrorDir = await Directory.systemTemp.createTemp('puresip_demo_mirror_');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    service = LicenseService(db, mirrorDirProvider: () async => mirrorDir);
  });

  tearDown(() async {
    await db.close();
    if (await mirrorDir.exists()) await mirrorDir.delete(recursive: true);
  });

  File mirrorFile() => File(
      '${mirrorDir.path}${Platform.pathSeparator}.lic_mirror_restaurant_pos');

  test('local demo writes a sealed v2 mirror and blocks a second demo',
      () async {
    expect(await service.isDemoAvailable(), isTrue);
    expect(await service.activateLocalDemo(), 'ok');
    expect(await service.isDemoAvailable(), isFalse);
    expect(
        await service.activateLocalDemo(), 'license_error_demo_already_used');

    final content = (await mirrorFile().readAsString()).trim();
    expect(content, startsWith('demo_v2|'));
    final parts = content.split('|');
    expect(parts.length, 3);
    final fp = sha256
        .convert(utf8.encode(_FakeDeviceInfo.fingerprint))
        .toString()
        .substring(0, 24)
        .toUpperCase();
    final expected = Hmac(sha256, base64Decode(_FakeSecureStorage.keyB64))
        .convert(utf8.encode('demo_used|restaurant_pos|$fp|${parts[1]}'))
        .toString();
    expect(parts[2], expected);
  });

  test('fresh DB restores the original 30-day demo from the mirror', () async {
    expect(await service.activateLocalDemo(), 'ok');
    final originalActivation =
        (await mirrorFile().readAsString()).split('|')[1];
    await db.close();

    // New portable DB (e.g. after rebuilding/moving the Windows exe).
    db = AppDatabase.forTesting(NativeDatabase.memory());
    service = LicenseService(db, mirrorDirProvider: () async => mirrorDir);
    final result = await service.validate();

    expect(result.isValid, isTrue);
    expect(result.remainingDays, greaterThanOrEqualTo(28));
    expect(await service.isDemoAvailable(), isFalse);
    expect(
        await service.activateLocalDemo(), 'license_error_demo_already_used');

    final rows =
        await (db.select(db.licenseTable)..where((t) => t.id.equals(1))).get();
    expect(DateTime.parse(rows.single.activatedAt).toUtc(),
        DateTime.parse(originalActivation).toUtc());
  });

  test('tampered mirror does not grant or block the demo', () async {
    await mirrorFile().writeAsString('demo_v2|2026-01-01T00:00:00.000|bad');
    expect(await service.isDemoAvailable(), isTrue);
    final result = await service.validate();
    expect(result.isValid, isFalse);
  });
}

class _FakeSecureStorage extends FlutterSecureStoragePlatform {
  static final keyB64 = base64Encode(List<int>.generate(32, (i) => i + 1));
  final Map<String, String> _data = {'license_integrity_key_v2': keyB64};

  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) async =>
      _data[key];

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async =>
      _data[key] = value;

  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) async =>
      _data.containsKey(key);

  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) async =>
      _data.remove(key);

  @override
  Future<Map<String, String>> readAll({
    required Map<String, String> options,
  }) async =>
      Map<String, String>.from(_data);

  @override
  Future<void> deleteAll({required Map<String, String> options}) async =>
      _data.clear();
}

class _FakeDeviceInfo extends DeviceInfoPlatform {
  static const fingerprint = 'test-device-id|test-product-id|TEST-PC';

  @override
  Future<WindowsDeviceInfo> deviceInfo() async => WindowsDeviceInfo(
        computerName: 'TEST-PC',
        numberOfCores: 4,
        systemMemoryInMegabytes: 8192,
        userName: 'tester',
        majorVersion: 10,
        minorVersion: 0,
        buildNumber: 22631,
        platformId: 2,
        csdVersion: '',
        servicePackMajor: 0,
        servicePackMinor: 0,
        suitMask: 0,
        productType: 1,
        reserved: 0,
        buildLab: '',
        buildLabEx: '',
        digitalProductId: Uint8List(0),
        displayVersion: '',
        editionId: '',
        installDate: DateTime(2020),
        productId: 'test-product-id',
        productName: '',
        registeredOwner: '',
        releaseId: '',
        deviceId: 'test-device-id',
      );
}
