import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos/core/central/central_sync_config.dart';
import 'package:restaurant_pos/core/central/central_sync_service.dart';
import 'package:restaurant_pos/core/db/app_database.dart';

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.customStatement(
      "INSERT INTO users "
      "(id, name, role, pin_hash, can_discount, can_void, can_open_drawer, "
      "pin_salt, is_active, failed_attempts, locked_until, updated_at) "
      "VALUES ('u1', 'Ahmed', 'manager', 'secret-hash', 0, 0, 0, 'salt', 1, 0, "
      "NULL, ${DateTime.utc(2026, 12, 21).millisecondsSinceEpoch})",
    );
    await db.customStatement(
      "INSERT INTO devices (id, name, role, token, status, last_seen_at) "
      "VALUES ('d1', 'Terminal', 'cashier', 'secret-token', 'approved', NULL)",
    );
    await db.customStatement(
      "INSERT INTO settings (key, value_json, updated_at, updated_by) "
      "VALUES ('restaurantName', '\"Smoke Restaurant\"', "
      "${DateTime.utc(2026, 12, 21).millisecondsSinceEpoch}, 'u1')",
    );
  });

  tearDown(() => db.close());

  test('central export excludes secrets and internal tables', () async {
    final service = CentralSyncService(db);
    final payload = await service.buildPayload(
      const CentralSyncConfig(
        baseUrl: 'https://center.example.com',
        branchCode: 'FR-001',
        branchName: 'Test Branch',
      ),
    );

    expect(payload['schemaVersion'], 7);
    expect(payload['branch']['restaurantName'], 'Smoke Restaurant');
    final users = payload['tables']['users'] as List;
    expect(users, isNotEmpty);
    expect(users.first.containsKey('pin_hash'), isFalse);
    expect(users.first.containsKey('pin_salt'), isFalse);
    expect(users.first['name'], 'Ahmed');

    final devices = payload['tables']['devices'] as List;
    expect(devices.first.containsKey('token'), isFalse);

    expect(payload['tables'].containsKey('license_table'), isFalse);
    expect(payload['tables'].containsKey('processed_requests'), isFalse);
    expect(payload['tables'].containsKey('print_queue'), isFalse);
  });
}
