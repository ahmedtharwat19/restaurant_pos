import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos/core/auth/auth_service.dart';
import 'package:restaurant_pos/core/db/app_database.dart';
import 'package:restaurant_pos/core/network/host_server.dart';
import 'package:restaurant_pos/core/network/protocol.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late AuthService auth;
  late HostServer server;
  var reqSeq = 0;

  Future<Map<String, dynamic>> call(
    String userId,
    String type,
    Map<String, dynamic> payload, {
    String? requestId,
  }) {
    if (userId != 'admin-1') {
      server.bindLocalUser(userId);
    }
    return server.handleLocalCommand({
      'requestId': requestId ?? 'req-gate-${++reqSeq}',
      'userId': userId,
      'type': type,
      'payload': payload,
    });
  }

  Future<void> expectBlockedWithoutManagerShift(
    String userId,
    String type, [
    Map<String, dynamic> payload = const {},
  ]) async {
    await expectLater(
      call(userId, type, payload),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'manager shift required',
        ),
      ),
      reason: '$type must be blocked until a manager opens a shift',
    );
  }

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    auth = AuthService(db);
    server = HostServer(db);
    await auth.bootstrap('PureSip Gate Test', 'admin-1', 'Manager', '1234');
    await _insertUser(db, auth, 'cashier-1', 'Cashier', 'cashier');
    await _insertUser(db, auth, 'waiter-1', 'Waiter', 'waiter');
    // Never print to real network IPs during unit tests.
    await db
        .update(db.printers)
        .write(const PrintersCompanion(isActive: Value(false)));
  });

  tearDown(() async {
    await server.stop();
    await db.close();
  });

  test('RBAC and device binding run before shift gate', () async {
    // Waiter cannot pay even though no manager shift exists.
    await expectLater(
      call('waiter-1', Cmd.payOrder, {'orderId': 'none', 'payments': []}),
      throwsA(
          isA<StateError>().having((e) => e.message, 'message', 'forbidden')),
    );
    // Cashier cannot open or close shifts (manager-only RBAC).
    await expectLater(
      call('cashier-1', Cmd.openShift, {'openingCash': 0}),
      throwsA(
          isA<StateError>().having((e) => e.message, 'message', 'forbidden')),
    );
    await expectLater(
      call('cashier-1', Cmd.closeShift, {'shiftId': 'x', 'actualCash': 0}),
      throwsA(
          isA<StateError>().having((e) => e.message, 'message', 'forbidden')),
    );
    // Unbound user is rejected by device binding before shift gate.
    server.unbindLocalUser();
    await expectLater(
      server.handleLocalCommand({
        'requestId': 'gate-unbound',
        'userId': 'cashier-1',
        'type': Cmd.createOrder,
        'payload': const {},
      }),
      throwsA(isA<StateError>()
          .having((e) => e.message, 'message', 'device_bound_user_mismatch')),
    );
  });

  test('all 12 gated commands require an open manager shift', () async {
    const gated = [
      Cmd.createOrder,
      Cmd.addItems,
      Cmd.scanAddItem,
      Cmd.createExpense,
      Cmd.createRefund,
      Cmd.payOrder,
      Cmd.applyDiscount,
      Cmd.voidItem,
      Cmd.cancelOrder,
      Cmd.moveTable,
      Cmd.mergeTables,
      Cmd.splitOrder,
    ];
    expect(gated, hasLength(12));
    for (final cmd in gated) {
      await expectBlockedWithoutManagerShift('admin-1', cmd);
    }

    // Role-permitted non-manager commands also hit the gate.
    await expectBlockedWithoutManagerShift('cashier-1', Cmd.payOrder, const {
      'orderId': 'x',
      'payments': [
        {'method': 'cash', 'amount': 100}
      ],
    });
    await expectBlockedWithoutManagerShift('waiter-1', Cmd.createOrder, const {
      'orderType': 'takeaway',
      'items': [
        {'menuItemId': 'mi_cola', 'qty': 1}
      ],
    });
    await expectBlockedWithoutManagerShift(
        'waiter-1', Cmd.scanAddItem, const {'barcode': '6221090000010'});
  });

  test('non-transaction commands are not blocked by missing shift', () async {
    // Seeded market item barcode works for lookup without any open shift.
    final item = await (db.select(db.menuItems)
          ..where((t) => t.id.equals('mk_hohos')))
        .getSingle();
    expect(item.barcode, isNotNull);
    final looked =
        await call('cashier-1', Cmd.lookupBarcode, {'barcode': item.barcode!});
    expect(looked['id'], 'mk_hohos');
    final openOrders = await call('waiter-1', Cmd.getOpenOrders, const {});
    expect(openOrders['orders'], isA<List>());
    final snap = await server.buildSnapshot();
    expect(snap['openShift'], isNull);
  });

  test('cashier-opened shift never unlocks transactions', () async {
    await db.into(db.shifts).insert(ShiftsCompanion.insert(
          id: 'sh-cashier-manual',
          cashierId: 'cashier-1',
          openedAt: DateTime.now(),
          openingCash: 0,
        ));
    final snap = await server.buildSnapshot();
    expect(snap['openShift'], isNull);

    await expectBlockedWithoutManagerShift('cashier-1', Cmd.createOrder, const {
      'orderType': 'takeaway',
      'shiftId': 'sh-cashier-manual',
      'items': [
        {'menuItemId': 'mi_cola', 'qty': 1}
      ],
    });
    // Explicit cashier shift id is also rejected once a manager shift opens.
    await call(
        'admin-1', Cmd.openShift, {'id': 'sh-mgr-real', 'openingCash': 0});
    await expectBlockedWithoutManagerShift(
        'cashier-1', Cmd.createExpense, const {
      'amount': 100,
      'category': 'general',
      'shiftId': 'sh-cashier-manual',
    });
  });

  test('manager shift lifecycle gates, idempotency and snapshot openShift',
      () async {
    final opened = await call(
        'admin-1', Cmd.openShift, {'id': 'sh-mgr', 'openingCash': 5000},
        requestId: 'open-mgr-1');
    expect(opened['id'], 'sh-mgr');

    // Snapshot exposes the open manager shift.
    var snap = await server.buildSnapshot();
    expect(snap['openShift'], isNotNull);
    expect((snap['openShift'] as Map)['id'], 'sh-mgr');
    expect((snap['openShift'] as Map)['openedBy'], 'admin-1');

    // Same requestId replays cached result even while a shift is open.
    final replay = await call(
        'admin-1', Cmd.openShift, {'id': 'sh-mgr', 'openingCash': 5000},
        requestId: 'open-mgr-1');
    expect(replay['id'], 'sh-mgr');

    // New requestId while manager shift is already open is rejected.
    await expectLater(
      call('admin-1', Cmd.openShift, {'openingCash': 0},
          requestId: 'open-mgr-2'),
      throwsA(isA<StateError>()),
    );

    // Bound cashier can create and pay an order into the manager shift.
    final order = await call('cashier-1', Cmd.createOrder, const {
      'id': 'ord-gate-1',
      'orderType': 'takeaway',
      'customerLabel': 'Guest',
      'items': [
        {'menuItemId': 'mi_cola', 'qty': 1}
      ],
    });
    final total = order['total'] as int;
    expect(total, greaterThan(0));
    final paid = await call('cashier-1', Cmd.payOrder, {
      'orderId': 'ord-gate-1',
      'payments': [
        {'method': 'cash', 'amount': total}
      ],
    });
    expect(paid['status'], 'paid');
    final payRow = await (db.select(db.payments)
          ..where((t) => t.orderId.equals('ord-gate-1')))
        .getSingle();
    expect(payRow.shiftId, 'sh-mgr');
    expect(payRow.cashierId, 'cashier-1');

    // Bound waiter can create orders under the manager shift.
    final waiterOrder = await call('waiter-1', Cmd.createOrder, const {
      'orderType': 'takeaway',
      'items': [
        {'menuItemId': 'mi_fries', 'qty': 1}
      ],
    });
    expect(waiterOrder['id'], isNotNull);

    // Expense validation still runs, and explicit cashier shift is rejected.
    await expectLater(
      call(
          'cashier-1', Cmd.createExpense, {'amount': 0, 'category': 'general'}),
      throwsA(isA<StateError>()
          .having((e) => e.message, 'message', 'invalid expense amount')),
    );
    await expectLater(
      call('cashier-1', Cmd.createExpense, {
        'amount': 100,
        'category': 'general',
        'shiftId': 'sh-cashier-missing',
      }),
      throwsA(isA<StateError>()),
    );
    final exp = await call(
        'cashier-1', Cmd.createExpense, {'amount': 250, 'category': 'general'});
    expect(exp['shiftId'], 'sh-mgr');

    // Legacy Cmd.refund is still not handled by _applyCommand (default deny).
    await expectLater(
      call('admin-1', Cmd.refund, const {'orderId': 'ord-gate-1'}),
      throwsA(isA<StateError>()),
    );

    // Manager closes shift -> transactions blocked again and openShift null.
    final closed = await call('admin-1', Cmd.closeShift,
        {'shiftId': 'sh-mgr', 'actualCash': total + 5000 - 250});
    expect(closed['closedAt'], isNotNull);
    snap = await server.buildSnapshot();
    expect(snap['openShift'], isNull);

    await expectBlockedWithoutManagerShift('cashier-1', Cmd.createOrder, const {
      'orderType': 'takeaway',
      'items': [
        {'menuItemId': 'mi_cola', 'qty': 1}
      ],
    });
    await expectBlockedWithoutManagerShift('waiter-1', Cmd.createOrder, const {
      'orderType': 'takeaway',
      'items': [
        {'menuItemId': 'mi_cola', 'qty': 1}
      ],
    });
  });
}

Future<void> _insertUser(
  AppDatabase db,
  AuthService auth,
  String id,
  String name,
  String role,
) async {
  await db.into(db.users).insert(UsersCompanion.insert(
        id: id,
        name: name,
        role: role,
        pinHash: await auth.hashPin(id, '1234'),
        pinSalt: Value(id),
        updatedAt: DateTime.now(),
      ));
}
