import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:restaurant_pos/core/auth/auth_service.dart';
import 'package:restaurant_pos/core/db/app_database.dart';
import 'package:restaurant_pos/core/network/host_server.dart';
import 'package:restaurant_pos/core/network/outbox.dart';
import 'package:restaurant_pos/core/network/protocol.dart';
import 'package:restaurant_pos/core/network/snapshot.dart';
import 'package:restaurant_pos/core/network/ws_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late AuthService auth;
  late HostServer server;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    auth = AuthService(db);
    server = HostServer(db);
    await auth.bootstrap('PureSip Test', 'admin-1', 'Admin', '1234');
    await _insertUser(db, auth, 'cashier-1', 'Cashier', 'cashier');
    await _insertUser(db, auth, 'accountant-1', 'Accountant', 'accountant');
    await _insertUser(db, auth, 'kds-1', 'KDS', 'kds');
    await _insertDevice(
        db, 'dev-cashier', 'Cashier Device', 'cashier', 'cashier-token');
    await _insertDevice(db, 'dev-accountant', 'Accountant Device', 'accountant',
        'accountant-token');
    await _insertDevice(db, 'dev-kds', 'KDS Device', 'kds', 'kds-token');
  });

  tearDown(() async {
    await server.stop();
    await db.close();
  });

  test('new order and payment reach KDS and accountant over WebSocket',
      () async {
    await server.start(port: 0);
    addTearDown(server.stop);
    final port = server.port!;

    final cashier = WsClient(Outbox());
    final kds = WsClient(Outbox());
    final accountant = WsClient(Outbox());
    addTearDown(() async {
      await cashier.dispose();
      await kds.dispose();
      await accountant.dispose();
    });

    await cashier.connect('127.0.0.1', port, 'dev-cashier', 'cashier-token',
        name: 'Cashier', role: 'cashier');
    await kds.connect('127.0.0.1', port, 'dev-kds', 'kds-token',
        name: 'KDS', role: 'kds');
    await accountant.connect(
        '127.0.0.1', port, 'dev-accountant', 'accountant-token',
        name: 'Accountant', role: 'accountant');

    await _waitUntil(() =>
        cashier.authenticated.value &&
        kds.authenticated.value &&
        accountant.authenticated.value);

    // A device must authenticate with its PIN before any command is accepted.
    await _login(cashier, 'cashier-1');
    await _login(kds, 'kds-1');
    await _login(accountant, 'accountant-1');

    final kdsOrder = kds.events
        .firstWhere((m) => m['type'] == Evt.orderCreated,
            orElse: () => fail('KDS did not receive ORDER_CREATED'))
        .timeout(const Duration(seconds: 5));
    final accountantOrder = accountant.events
        .firstWhere((m) => m['type'] == Evt.orderCreated,
            orElse: () => fail('Accountant did not receive ORDER_CREATED'))
        .timeout(const Duration(seconds: 5));

    // Cashiers are no longer allowed to open shifts (RBAC manager-only).
    final cashierShift = await cashier.sendCommand(
      Msg.command(Cmd.openShift, 'req-shift-cashier', 'dev-cashier',
          'cashier-1', {'id': 'sh-cashier', 'openingCash': 10000}),
      'req-shift-cashier',
    );
    expect(cashierShift['error'], 'forbidden');

    // Transactions are rejected before a manager opens a shift.
    final earlyOrder = await cashier.sendCommand(
      Msg.command(
          Cmd.createOrder, 'req-ord-early', 'dev-cashier', 'cashier-1', {
        'orderType': 'takeaway',
        'items': [
          {'menuItemId': 'mi_cola', 'qty': 1},
        ],
      }),
      'req-ord-early',
    );
    expect(earlyOrder['error'], isNotNull);

    // Manager opens the shift; cashier can now transact into it.
    final shift = await server.handleLocalCommand({
      'requestId': 'req-shift-1',
      'userId': 'admin-1',
      'type': Cmd.openShift,
      'payload': {'id': 'sh-1', 'openingCash': 10000},
    });
    expect(shift['id'], 'sh-1');

    final order = await cashier.sendCommand(
      Msg.command(Cmd.createOrder, 'req-ord-1', 'dev-cashier', 'cashier-1', {
        'id': 'ord-test-1',
        'orderType': 'dine_in',
        'tableId': 'T01',
        'items': [
          {'menuItemId': 'mi_shawarma', 'qty': 1},
          {'menuItemId': 'mi_fries', 'qty': 1},
        ],
      }),
      'req-ord-1',
    );
    expect(order['error'], isNull, reason: 'create order: ${order['error']}');
    expect(order['total'], 5700);

    final kdsEvent = await kdsOrder;
    expect(kdsEvent['type'], Evt.orderCreated);
    expect(kdsEvent['payload']['id'], 'ord-test-1');
    expect((kdsEvent['payload']['items'] as List).length, 2);

    final accountantEvent = await accountantOrder;
    expect(accountantEvent['type'], Evt.orderCreated);
    expect(accountantEvent['payload']['id'], 'ord-test-1');

    // Host pushes a snapshot after each command; the accountant must see the
    // open order without a manual refresh.
    await _waitUntil(() {
      final v = accountant.snapshot.value;
      return v != null &&
          (v['openOrders'] as List).any((o) => o['id'] == 'ord-test-1');
    });
    expect(
        SnapshotData.fromJson(accountant.snapshot.value!)
            .openOrders
            .single['id'],
        'ord-test-1');

    // Payment must also reach the accountant's paid-orders/refunds view.
    final kdsPayment = kds.events
        .firstWhere((m) => m['type'] == Evt.paymentCompleted,
            orElse: () => fail('KDS did not receive PAYMENT_COMPLETED'))
        .timeout(const Duration(seconds: 5));
    final paid = await cashier.sendCommand(
      Msg.command(Cmd.payOrder, 'req-pay-1', 'dev-cashier', 'cashier-1', {
        'orderId': 'ord-test-1',
        'shiftId': 'sh-1',
        'payments': [
          {'method': 'cash', 'amount': 5700},
        ],
      }),
      'req-pay-1',
    );
    expect(paid['error'], isNull, reason: 'pay: ${paid['error']}');
    expect(paid['status'], 'paid');

    expect((await kdsPayment)['payload']['id'], 'ord-test-1');

    await _waitUntil(() {
      final v = accountant.snapshot.value;
      return v != null &&
          (v['payments'] as List).any(
              (p) => p['orderId'] == 'ord-test-1' && p['amount'] == 5700) &&
          (v['paidOrders'] as List).any((o) => o['id'] == 'ord-test-1');
    });
    final afterPay = SnapshotData.fromJson(accountant.snapshot.value!);
    expect(afterPay.payments.single['amount'], 5700);
    expect(afterPay.paidOrders.single['id'], 'ord-test-1');
    expect(afterPay.openOrders, isEmpty);
    // The waiter-facing tables/menu are part of the same pushed snapshot.
    expect(afterPay.tables.map((t) => t['id']).toSet(), contains('T01'));
    expect(
      afterPay.menuItems.map((i) => i['id']).toSet(),
      containsAll(['mi_shawarma', 'mi_fries']),
    );
  });

  test('forged userId cannot escalate a device session', () async {
    await server.start(port: 0);
    final port = server.port!;
    final client = WsClient(Outbox());
    addTearDown(() async {
      await client.dispose();
    });
    await client.connect('127.0.0.1', port, 'dev-cashier', 'cashier-token',
        name: 'Cashier', role: 'cashier');
    await _waitUntil(() => client.authenticated.value);
    await _login(client, 'cashier-1');

    // Claiming an admin id in the payload must not grant admin rights.
    final forged = await client.sendCommand(
      Msg.command(Cmd.createCategory, 'req-forged', 'dev-cashier', 'admin-1',
          {'id': 'cat-forged', 'name': 'محاولة'}),
      'req-forged',
    );
    expect(forged['error'], 'forbidden');

    // Switching identity requires proving the manager PIN to the server.
    final loginId = 'login-admin';
    final adminLogin = await client.sendCommand(
      Msg.command(Cmd.login, loginId, '', '', {
        'identifier': 'admin-1',
        'pin': '1234',
      }),
      loginId,
    );
    expect(adminLogin['error'], isNull, reason: '${adminLogin['error']}');
    final created = await client.sendCommand(
      Msg.command(Cmd.createCategory, 'req-admin-cat', 'dev-cashier',
          'cashier-1', {'id': 'cat-ok', 'name': 'مشروبات'}),
      'req-admin-cat',
    );
    expect(created['error'], isNull, reason: '${created['error']}');
  });
}

Future<void> _login(WsClient client, String identifier) async {
  final reqId = 'login-$identifier';
  final res = await client.sendCommand(
    Msg.command(Cmd.login, reqId, '', '', {
      'identifier': identifier,
      'pin': '1234',
    }),
    reqId,
  );
  expect(res['error'], isNull, reason: 'login $identifier: ${res['error']}');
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

Future<void> _insertDevice(
  AppDatabase db,
  String id,
  String name,
  String role,
  String token,
) =>
    db.into(db.devices).insert(DevicesCompanion.insert(
          id: id,
          name: name,
          role: role,
          token: Value<String?>(token),
          status: 'approved',
        ));

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final end = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(end)) {
      fail('condition not met within ${timeout.inSeconds}s');
    }
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}
