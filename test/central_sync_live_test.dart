import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos/core/central/central_sync_config.dart';
import 'package:restaurant_pos/core/central/central_sync_service.dart';
import 'package:restaurant_pos/core/db/app_database.dart';

void main() {
  final url = Platform.environment['CENTER_URL'] ?? '';
  final code = Platform.environment['CENTER_BRANCH_CODE'] ?? '';
  final token = Platform.environment['CENTER_TOKEN'] ?? '';
  final configured = url.isNotEmpty && code.isNotEmpty && token.isNotEmpty;

  test('branch device pushes its snapshot to the central hub', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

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
      "VALUES ('restaurantName', '\"Live Test\"', "
      "${DateTime.utc(2026, 12, 21).millisecondsSinceEpoch}, 'u1')",
    );
    await db.customStatement(
      "INSERT INTO menu_items (id, category_id, name, price) "
      "VALUES ('m1', 'c1', 'Pizza', 4000)",
    );
    await db.customStatement(
      "INSERT INTO shifts (id, cashier_id, opened_at, opening_cash) "
      "VALUES ('s1', 'u1', '2026-12-21T08:00:00.000Z', 20000)",
    );
    await db.customStatement(
      "INSERT INTO orders "
      "(id, order_no, order_type, status, subtotal, discount, service, tax, total, "
      "created_at, updated_at) VALUES "
      "('o1', '20261221-0001', 'dine_in', 'paid', 12000, 0, 0, 0, 12000, "
      "'2026-12-21T09:00:00.000Z', '2026-12-21T09:05:00.000Z'), "
      "('o2', '20261221-0002', 'takeaway', 'open', 5000, 0, 0, 0, 5000, "
      "'2026-12-21T09:30:00.000Z', '2026-12-21T09:30:00.000Z')",
    );
    await db.customStatement(
      "INSERT INTO order_items "
      "(id, order_id, menu_item_id, name_snapshot, price_snapshot, tax_rate_snapshot, "
      "qty, cost_snapshot, status) VALUES "
      "('oi1', 'o1', 'm1', 'Pizza', 4000, 1400, 2, 1500, 'served'), "
      "('oi2', 'o1', 'm1', 'Pizza', 4000, 1400, 1, 500, 'served')",
    );
    await db.customStatement(
      "INSERT INTO payments "
      "(id, order_id, shift_id, method, amount, cashier_id, created_at) VALUES "
      "('p1', 'o1', 's1', 'cash', 12000, 'u1', "
      "'2026-12-21T09:10:00.000Z')",
    );
    await db.customStatement(
      "INSERT INTO refunds "
      "(id, order_id, payment_id, amount, method, reason, approved_by, shift_id, "
      "created_at) VALUES ('r1', 'o1', 'p1', 1000, 'cash', 'test', 'u1', 's1', "
      "'2026-12-21T09:20:00.000Z')",
    );
    await db.customStatement(
      "INSERT INTO expenses "
      "(id, shift_id, category, amount, description, recorded_by, status, created_at) "
      "VALUES ('e1', 's1', 'food', 500, 'test', 'u1', 'approved', "
      "'2026-12-21T09:25:00.000Z')",
    );

    final service = CentralSyncService(db);
    final config = CentralSyncConfig(
      baseUrl: url,
      branchCode: code,
      branchName: 'Live Test',
    );

    final first = await service.sync(config, token: token);
    expect(first.ok, isTrue, reason: first.message);
    expect(first.duplicate, isFalse);
    expect(first.counts['orders'], 2);

    final second = await service.sync(config, token: token);
    expect(second.ok, isTrue, reason: second.message);
    expect(second.duplicate, isTrue);
  }, skip: !configured);
}