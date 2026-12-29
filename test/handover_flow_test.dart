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
    Map<String, dynamic> payload,
  ) {
    server.bindLocalUser(userId);
    return server.handleLocalCommand({
      'requestId': 'req-ho-${++reqSeq}',
      'userId': userId,
      'type': type,
      'payload': payload,
    });
  }

  Future<void> expectError(String msg, Future<dynamic> future) {
    return expectLater(
      future,
      throwsA(isA<StateError>().having((e) => e.message, 'message', msg)),
    );
  }

  Future<String> openManagerShift() async {
    final sh = await call('admin-1', Cmd.openShift, {'openingCash': 5000});
    return '${sh['id']}';
  }

  Future<Map<String, dynamic>> createTakeaway(
    String id,
    List<Map<String, dynamic>> items, {
    String userId = 'cashier-1',
  }) {
    return call(userId, Cmd.createOrder, {
      'id': id,
      'orderType': 'takeaway',
      'customerLabel': 'Customer $id',
      'items': items,
    });
  }

  Future<Map<String, dynamic>> payOrder(String oid, String shiftId) async {
    final before = await (db.select(db.orders)..where((t) => t.id.equals(oid)))
        .getSingle();
    return call('cashier-1', Cmd.payOrder, {
      'orderId': oid,
      'shiftId': shiftId,
      'payments': [
        {'method': 'cash', 'amount': before.total},
      ],
    });
  }

  Future<List<OrderItem>> itemsOf(String oid) =>
      (db.select(db.orderItems)..where((t) => t.orderId.equals(oid))).get();

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    auth = AuthService(db);
    server = HostServer(db);
    await auth.bootstrap('PureSip Handover Test', 'admin-1', 'Manager', '1234');
    await _insertUser(db, auth, 'cashier-1', 'Bakr Cashier', 'cashier');
    await _insertUser(db, auth, 'handover-a', 'Sara', 'handover');
    await _insertUser(db, auth, 'handover-b', 'Omar', 'handover');
    await _insertUser(db, auth, 'accountant-1', 'Acc', 'accountant');
    await db
        .update(db.printers)
        .write(const PrintersCompanion(isActive: Value(false)));
    await db.delete(db.recipeItems).go();
  });

  tearDown(() async {
    await server.stop();
    await db.close();
  });

  test('RBAC, device binding and non-shift-gating for handover commands',
      () async {
    // No shift open: handover commands must NOT be blocked by the shift gate.
    expect((await server.buildSnapshot())['openShift'], isNull);

    await expectError('order not found',
        call('handover-a', Cmd.claimHandover, {'orderId': 'missing'}));
    await expectError('order not found',
        call('handover-a', Cmd.handoverOrder, {'orderId': 'missing'}));

    // Accountant role is forbidden on handover commands.
    await expectError(
        'forbidden', call('accountant-1', Cmd.claimHandover, {'orderId': 'x'}));
    await expectError(
        'forbidden', call('accountant-1', Cmd.handoverOrder, {'orderId': 'x'}));

    // Unbound non-manager rejected before permission/shift checks.
    server.unbindLocalUser();
    await expectError(
      'device_bound_user_mismatch',
      server.handleLocalCommand({
        'requestId': 'req-ho-unbound',
        'userId': 'handover-a',
        'type': Cmd.claimHandover,
        'payload': {'orderId': 'x'},
      }),
    );
  });

  test(
      'paid takeaway order stays in paidOrders unserved, keeps finance intact, records who handed over',
      () async {
    final shiftId = await openManagerShift();
    final created = await createTakeaway('ord-paid-ho', [
      {'id': 'line-kabsa', 'menuItemId': 'mi_kabsa', 'qty': 2},
      {'id': 'line-hohos', 'menuItemId': 'mk_hohos', 'qty': 1},
    ]);
    final oid = '${created['id']}';
    final total = created['total'] as int;

    await call('admin-1', Cmd.setItemStatus,
        {'itemId': 'line-kabsa', 'status': 'ready'});
    await payOrder(oid, shiftId);

    // Paying never marks items served automatically.
    var its = await itemsOf(oid);
    expect(its.every((i) => i.status != 'served'), isTrue);

    var snap = await server.buildSnapshot();
    final paidInSnap = (snap['paidOrders'] as List)
        .cast<Map<String, dynamic>>()
        .where((o) => o['id'] == oid)
        .toList();
    expect(paidInSnap, hasLength(1));
    expect(paidInSnap.first['status'], 'paid');
    expect(paidInSnap.first['handedOverAt'], isNull);

    // Close shift: physical handover must still work without an open shift.
    await call('admin-1', Cmd.closeShift,
        {'shiftId': shiftId, 'actualCash': 5000 + total});
    expect((await server.buildSnapshot())['openShift'], isNull);

    // Claim by A, exclusivity for B, release rules.
    final claimed =
        await call('handover-a', Cmd.claimHandover, {'orderId': oid});
    expect(claimed['claimedBy'], 'handover-a');
    expect(claimed['claimedByName'], 'Sara');

    await expectError('order already claimed',
        call('handover-b', Cmd.claimHandover, {'orderId': oid}));
    await expectError('order already claimed',
        call('handover-b', Cmd.handoverOrder, {'orderId': oid}));
    await expectError(
        'not order claimer',
        call('handover-b', Cmd.claimHandover,
            {'orderId': oid, 'release': true}));

    // Partial handover by A of the kabsa line only.
    final partial = await call('handover-a', Cmd.handoverOrder, {
      'orderId': oid,
      'itemIds': ['line-kabsa'],
    });
    expect(partial['status'], 'paid');
    expect(partial['total'], total);
    expect(partial['handedOverAt'], isNull);
    expect(partial['claimedBy'], 'handover-a');

    its = await itemsOf(oid);
    final kabsa = its.firstWhere((i) => i.id == 'line-kabsa');
    final hohos = its.firstWhere((i) => i.id == 'line-hohos');
    expect(kabsa.status, 'served');
    expect(kabsa.servedBy, 'handover-a');
    expect(kabsa.servedByName, 'Sara');
    expect(kabsa.servedAt, isNotNull);
    expect(hohos.status, 'ready'); // untouched

    // Takeover with force by B finishes remaining line.
    final done = await call('handover-b', Cmd.handoverOrder, {
      'orderId': oid,
      'force': true,
    });
    expect(done['status'], 'paid');
    expect(done['total'], total);
    expect(done['handedOverBy'], 'handover-b');
    expect(done['handedOverByName'], 'Omar');
    expect(done['handedOverAt'], isNotNull);
    expect(done['claimedBy'], isNull);

    its = await itemsOf(oid);
    expect(its.every((i) => i.status == 'served'), isTrue);
    expect(its.firstWhere((i) => i.id == 'line-hohos').servedByName, 'Omar');

    final orderRow = await (db.select(db.orders)
          ..where((t) => t.id.equals(oid)))
        .getSingle();
    expect(orderRow.status, 'paid');
    expect(orderRow.total, total);
    final payments = await (db.select(db.payments)
          ..where((t) => t.orderId.equals(oid)))
        .get();
    expect(payments, hasLength(1));
    expect(payments.single.amount, total);

    // Still present in paidOrders (accounting history) with handover metadata.
    snap = await server.buildSnapshot();
    final paidAfter = (snap['paidOrders'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((o) => o['id'] == oid);
    expect(paidAfter['handedOverByName'], 'Omar');
    expect(paidAfter['handedOverAt'], isNotNull);
  });

  test(
      'default handoverOrder serves only ready lines; allRemaining with allowNotReady serves rest',
      () async {
    final shiftId = await openManagerShift();
    final created = await createTakeaway('ord-partial', [
      {'id': 'p-kabsa', 'menuItemId': 'mi_kabsa', 'qty': 1},
      {'id': 'p-coffee', 'menuItemId': 'cf_turkish', 'qty': 2},
    ]);
    final oid = '${created['id']}';
    await call(
        'admin-1', Cmd.setItemStatus, {'itemId': 'p-kabsa', 'status': 'ready'});
    await call(
        'admin-1', Cmd.closeShift, {'shiftId': shiftId, 'actualCash': 5000});

    await call('handover-a', Cmd.handoverOrder, {'orderId': oid});
    var its = await itemsOf(oid);
    expect(its.firstWhere((i) => i.id == 'p-kabsa').status, 'served');
    expect(its.firstWhere((i) => i.id == 'p-coffee').status, 'pending');

    await expectError('no ready items to hand over',
        call('handover-a', Cmd.handoverOrder, {'orderId': oid}));

    final full = await call('handover-a', Cmd.handoverOrder, {
      'orderId': oid,
      'allRemaining': true,
      'allowNotReady': true,
    });
    expect(full['handedOverAt'], isNotNull);
    expect(full['handedOverByName'], 'Sara');
    its = await itemsOf(oid);
    expect(its.every((i) => i.status == 'served'), isTrue);
    expect(full['total'], created['total']);
  });

  test(
      'stale claims (>15 min) are claimable without force; non-takeaway and cancelled rejected',
      () async {
    final shiftId = await openManagerShift();
    final o1 = await createTakeaway('ord-stale', [
      {'id': 's-1', 'menuItemId': 'mk_hohos', 'qty': 1},
    ]);
    final oid = '${o1['id']}';
    await call('handover-a', Cmd.claimHandover, {'orderId': oid});

    await (db.update(db.orders)..where((t) => t.id.equals(oid))).write(
      OrdersCompanion(
        claimedAt: Value(DateTime.now().subtract(const Duration(minutes: 20))),
      ),
    );

    // B can claim stale order without force and release works for claimer.
    final c = await call('handover-b', Cmd.claimHandover, {'orderId': oid});
    expect(c['claimedBy'], 'handover-b');
    final rel = await call(
        'handover-b', Cmd.claimHandover, {'orderId': oid, 'release': true});
    expect(rel['claimedBy'], isNull);

    final dine = await call('cashier-1', Cmd.createOrder, {
      'id': 'ord-dine',
      'orderType': 'dine_in',
      'tableId': 'T01',
      'items': [
        {'id': 'd-1', 'menuItemId': 'mi_kabsa', 'qty': 1},
      ],
    });
    await expectError('not a takeaway order',
        call('handover-a', Cmd.claimHandover, {'orderId': dine['id']}));
    await expectError('not a takeaway order',
        call('handover-a', Cmd.handoverOrder, {'orderId': dine['id']}));

    await (db.update(db.orders)..where((t) => t.id.equals(oid))).write(
      const OrdersCompanion(status: Value('cancelled')),
    );
    await expectError('order is cancelled, cannot hand over',
        call('handover-a', Cmd.claimHandover, {'orderId': oid}));
    await expectError('order is cancelled, cannot hand over',
        call('handover-a', Cmd.handoverOrder, {'orderId': oid}));

    await call(
        'admin-1', Cmd.closeShift, {'shiftId': shiftId, 'actualCash': 5000});
  });

  test(
      'setItemStatus after payment: food only served; drinks can cook/ready/serve',
      () async {
    final shiftId = await openManagerShift();
    final created = await createTakeaway('ord-status-paid', [
      {'id': 'ps-kabsa', 'menuItemId': 'mi_kabsa', 'qty': 1},
      {'id': 'ps-coffee', 'menuItemId': 'cf_turkish', 'qty': 1},
    ]);
    final oid = '${created['id']}';
    await payOrder(oid, shiftId);

    await expectError(
        'order is paid, cannot modify',
        call('cashier-1', Cmd.setItemStatus,
            {'itemId': 'ps-kabsa', 'status': 'cooking'}));
    await expectError(
        'order is paid, cannot modify',
        call('cashier-1', Cmd.setItemStatus,
            {'itemId': 'ps-kabsa', 'status': 'cancelled'}));

    // Drinks bar can prepare and finish drinks even after payment.
    await call('cashier-1', Cmd.setItemStatus,
        {'itemId': 'ps-coffee', 'status': 'cooking'});
    await call('cashier-1', Cmd.setItemStatus,
        {'itemId': 'ps-coffee', 'status': 'ready'});
    await call('cashier-1', Cmd.setItemStatus,
        {'itemId': 'ps-coffee', 'status': 'served'});

    // Handover role cannot call setItemStatus directly (uses handoverOrder).
    await expectError(
        'forbidden',
        call('handover-a', Cmd.setItemStatus,
            {'itemId': 'ps-kabsa', 'status': 'served'}));

    await call('admin-1', Cmd.setItemStatus,
        {'itemId': 'ps-kabsa', 'status': 'served'});

    final row = await (db.select(db.orders)..where((t) => t.id.equals(oid)))
        .getSingle();
    expect(row.status, 'paid');
    expect(row.handedOverAt, isNotNull);
    expect(row.handedOverBy, 'admin-1');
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
