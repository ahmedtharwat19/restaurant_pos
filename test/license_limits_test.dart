import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos/core/db/app_database.dart';
import 'package:restaurant_pos/core/license/license_model.dart';
import 'package:restaurant_pos/core/license/license_service.dart';

void main() {
  late AppDatabase db;
  late LicenseService license;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    license = LicenseService(db);
  });

  tearDown(() => db.close());

  Future<void> writeLicense(LicenseData data) => db.customStatement(
        'INSERT OR REPLACE INTO license_table '
        '(id, license_json, activated_at, last_check_date, remaining_days, raw_code, integrity_seal) '
        'VALUES (1, ?, ?, ?, NULL, ?, ?)',
        [
          _json(data),
          data.issuedAt!.toIso8601String(),
          data.issuedAt!.toIso8601String(),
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

  test('no license means no quota check', () async {
    await addUser('u1');
    await addDevice('d1');
    await license.ensureUserSlotAvailable();
    await license.ensureDeviceSlotAvailable();
  });

  test('demo plan is capped at one user and one device', () async {
    final now = DateTime.utc(2026, 1, 1);
    await writeLicense(LicenseData(
      customerName: 'Trial',
      maxUsers: 5,
      maxDevices: 3,
      plan: 'demo',
      issuedAt: now,
      expiresAt: now.add(const Duration(days: 30)),
    ));
    await addUser('u1');
    await addDevice('d1');

    expect(
      license.ensureUserSlotAvailable(),
      throwsA(isA<StateError>().having(
        (e) => e.message,
        'message',
        'license_error_user_limit',
      )),
    );
    expect(
      license.ensureDeviceSlotAvailable(),
      throwsA(isA<StateError>().having(
        (e) => e.message,
        'message',
        'license_error_device_limit',
      )),
    );
  });

  test('paid plan enforces the issued limits and derives its features',
      () async {
    final now = DateTime.utc(2026, 1, 1);
    await writeLicense(LicenseData(
      customerName: 'Cafe',
      maxUsers: 2,
      maxDevices: 2,
      plan: 'monthly',
      issuedAt: now,
      expiresAt: now.add(const Duration(days: 30)),
    ));
    await addUser('u1');
    await addDevice('d1');

    await license.ensureUserSlotAvailable();
    await license.ensureDeviceSlotAvailable();
    expect(await license.hasFeature('multi_user'), isTrue);
    expect(await license.hasFeature('multi_device'), isTrue);

    await addUser('u2');
    await addDevice('d2');
    expect(license.ensureUserSlotAvailable(), throwsStateError);
    expect(license.ensureDeviceSlotAvailable(), throwsStateError);
  });
}

String _json(LicenseData data) => '{"customerName":"${data.customerName}",'
    '"maxUsers":${data.maxUsers},"maxDevices":${data.maxDevices},'
    '"plan":"${data.plan}","features":[],'
    '"issuedAt":"${data.issuedAt!.toIso8601String()}",'
    '"expiresAt":"${data.expiresAt!.toIso8601String()}","totalDays":30}';
