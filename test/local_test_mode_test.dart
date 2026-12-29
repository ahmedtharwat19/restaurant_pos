import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos/core/db/app_database.dart';
import 'package:restaurant_pos/core/license/license_model.dart';
import 'package:restaurant_pos/core/license/license_service.dart';
import 'package:restaurant_pos/core/license/local_test_mode.dart';

void main() {
  late AppDatabase db;
  late LicenseService license;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    license = LicenseService(db);
    LocalTestMode.enabledOverrideForTests = null;
  });

  tearDown(() {
    LocalTestMode.enabledOverrideForTests = null;
    db.close();
  });

  Future<void> writeDemoLicense() => db.customStatement(
        'INSERT OR REPLACE INTO license_table '
        '(id, license_json, activated_at, last_check_date, remaining_days, raw_code, integrity_seal) '
        'VALUES (1, ?, ?, ?, NULL, ?, ?)',
        [
          '{"customerName":"Trial","maxUsers":1,"maxDevices":1,"plan":"demo","features":[]}',
          '2026-01-01T00:00:00.000Z',
          '2026-01-01T00:00:00.000Z',
          'RAW',
          'seal',
        ],
      );

  Future<void> addUser(String id) => db.customStatement(
        "INSERT INTO users (id, name, role, pin_hash, updated_at, is_active) "
        "VALUES (?, 'User', 'cashier', 'hash', '2026-01-01T00:00:00Z', 1)",
        [id],
      );

  Future<void> addDevice(String id) => db.customStatement(
        "INSERT INTO devices (id, name, role, status) VALUES (?, 'Terminal', 'cashier', 'approved')",
        [id],
      );

  test('production demo limits stay 1/1 when QA mode is off', () async {
    LocalTestMode.enabledOverrideForTests = false;
    expect(
        LicenseService.displayedUserLimit(LicenseData(
          customerName: 'Trial',
          maxUsers: 1,
          maxDevices: 1,
          plan: 'demo',
        )),
        1);
    expect(LicenseService.isLocalTestMode, isFalse);

    await writeDemoLicense();
    await addUser('u1');
    await addDevice('d1');
    expect(
        license.ensureUserSlotAvailable(),
        throwsA(isA<StateError>()
            .having((e) => e.message, 'message', 'license_error_user_limit')));
    expect(
        license.ensureDeviceSlotAvailable(),
        throwsA(isA<StateError>().having(
            (e) => e.message, 'message', 'license_error_device_limit')));
  });

  test('QA mode raises user/device limits without changing the license',
      () async {
    LocalTestMode.enabledOverrideForTests = true;
    expect(LicenseService.isLocalTestMode, isTrue);
    expect(
        LicenseService.displayedUserLimit(LicenseData(
          customerName: 'Trial',
          maxUsers: 1,
          maxDevices: 1,
          plan: 'demo',
        )),
        LocalTestMode.maxUsers);
    expect(
        LicenseService.displayedDeviceLimit(LicenseData(
          customerName: 'Trial',
          maxUsers: 1,
          maxDevices: 1,
          plan: 'demo',
        )),
        LocalTestMode.maxDevices);

    await writeDemoLicense();
    for (var i = 1; i <= 4; i++) {
      await addUser('u$i');
      await addDevice('d$i');
    }
    await license.ensureUserSlotAvailable();
    await license.ensureDeviceSlotAvailable();
    final stored = await license.getActiveLicense();
    expect(stored!.maxUsers, 1);
    expect(stored.maxDevices, 1);
  });

  test('QA mode still caps at its own maximum', () async {
    LocalTestMode.enabledOverrideForTests = true;
    await writeDemoLicense();
    for (var i = 1; i <= LocalTestMode.maxUsers; i++) {
      await addUser('u$i');
    }
    expect(
        license.ensureUserSlotAvailable(),
        throwsA(isA<StateError>()
            .having((e) => e.message, 'message', 'license_error_user_limit')));
  });
}
