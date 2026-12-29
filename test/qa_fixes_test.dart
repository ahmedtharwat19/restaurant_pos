import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:restaurant_pos/core/auth/auth_service.dart';
import 'package:restaurant_pos/core/db/app_database.dart';
import 'package:restaurant_pos/core/network/host_server.dart';
import 'package:restaurant_pos/core/network/outbox.dart';
import 'package:restaurant_pos/core/network/protocol.dart';
import 'package:restaurant_pos/core/network/ws_client.dart';
import 'package:restaurant_pos/core/printing/receipt_builder.dart';
import 'package:restaurant_pos/core/settings/restaurant_info.dart';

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

Future<void> _insertApprovedDevice(
  AppDatabase db,
  String id,
  String role,
  String token,
) =>
    db.into(db.devices).insert(DevicesCompanion.insert(
          id: id,
          name: id,
          role: role,
          token: Value<String?>(token),
          status: 'approved',
        ));

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 8),
  String reason = 'condition not met',
}) async {
  final end = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(end)) fail('$reason (timeout)');
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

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
    await auth.bootstrap('PureSip QA', 'admin-1', 'Admin', '1234');
    await _insertUser(db, auth, 'waiter-1', 'Waiter', 'waiter');
    await _insertUser(db, auth, 'cashier-1', 'Cashier', 'cashier');
    await _insertUser(db, auth, 'kds-1', 'KDS', 'kds');
    // Keep background kitchen-ticket printing off real network IPs in tests;
    // specific tests re-enable a loopback TCP printer explicitly.
    await db
        .update(db.printers)
        .write(const PrintersCompanion(isActive: Value(false)));
  });

  tearDown(() async {
    await server.stop();
    await db.close();
  });

  test(
      'host local login binds user so waiter/cashier commands work and RBAC stays enforced',
      () async {
    final loginRes = await server.handleLocalCommand({
      'requestId': 'local-login-waiter',
      'type': Cmd.login,
      'payload': {'identifier': 'waiter-1', 'pin': '1234'},
    });
    expect(loginRes['id'], 'waiter-1');
    expect(loginRes['role'], 'waiter');

    await server.handleLocalCommand({
      'requestId': 'local-shift-1',
      'userId': 'admin-1',
      'type': Cmd.openShift,
      'payload': {'id': 'sh-1', 'openingCash': 5000},
    });

    final created = await server.handleLocalCommand({
      'requestId': 'local-ord-1',
      'userId': 'waiter-1',
      'type': Cmd.createOrder,
      'payload': {
        'orderType': 'dine_in',
        'tableId': 'T01',
        'items': [
          {'menuItemId': 'mi_shawarma', 'qty': 2},
          {'menuItemId': 'mi_cola', 'qty': 1},
        ],
      },
    });
    expect(created['id'], isNotNull);
    expect(created['status'], 'open');

    // Adding items to the same open order keeps it open and adds lines.
    final added = await server.handleLocalCommand({
      'requestId': 'local-add-1',
      'userId': 'waiter-1',
      'type': Cmd.addItems,
      'payload': {
        'orderId': created['id'],
        'items': [
          {'menuItemId': 'mi_fries', 'qty': 1},
        ],
      },
    });
    expect(added['status'], 'open');
    expect((added['items'] as List).length, 3);

    // Waiter still cannot pay (RBAC preserved).
    expect(
      () => server.handleLocalCommand({
        'requestId': 'local-pay-deny',
        'userId': 'waiter-1',
        'type': Cmd.payOrder,
        'payload': {'orderId': created['id'], 'payments': []},
      }),
      throwsStateError,
    );

    // Switch local user to cashier via bindLocalUser; proforma works without
    // any printer being reachable (and reports proformaQueued=false).
    await db
        .update(db.printers)
        .write(const PrintersCompanion(isActive: Value(false)));
    server.bindLocalUser('cashier-1');
    final openOrders = await server.handleLocalCommand({
      'requestId': 'local-open-1',
      'userId': 'cashier-1',
      'type': Cmd.getOpenOrders,
      'payload': const <String, dynamic>{},
    });
    expect(openOrders['orders'], isNotEmpty);
    final o0 = (openOrders['orders'] as List).first as Map;
    expect(o0['subtotal'], isA<int>());
    expect(o0.containsKey('tax'), isTrue);
    final firstItem = (o0['items'] as List).first as Map;
    expect(firstItem['status'], 'pending');
    expect(firstItem['name'], isNotNull);

    final proformaNoPrinter = await server.handleLocalCommand({
      'requestId': 'pf-noprinter',
      'userId': 'cashier-1',
      'type': Cmd.printProforma,
      'payload': {'orderId': created['id']},
    });
    expect(proformaNoPrinter['proformaQueued'], isFalse);
    expect(proformaNoPrinter['orderNo'], created['orderNo']);

    // Now bind a real loopback TCP printer and verify proforma bytes arrive.
    final received = <int>[];
    final socketDone = Completer<void>();
    final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async => srv.close());
    srv.listen((sock) {
      sock.listen((data) {
        received.addAll(data);
      }, onDone: () {
        if (!socketDone.isCompleted) socketDone.complete();
      });
    });
    final prRow = await (db.select(db.printers)..limit(1)).getSingle();
    await (db.update(db.printers)..where((t) => t.id.equals(prRow.id))).write(
      PrintersCompanion(
        isActive: const Value(true),
        type: const Value('network'),
        address: Value('127.0.0.1:${srv.port}'),
      ),
    );
    final pfSent = await server.handleLocalCommand({
      'requestId': 'pf-with-printer',
      'userId': 'cashier-1',
      'type': Cmd.printProforma,
      'payload': {'orderId': created['id']},
    });
    expect(pfSent['proformaQueued'], isTrue);
    await socketDone.future.timeout(const Duration(seconds: 5));
    await _waitUntil(
      () => received.isNotEmpty,
      reason: 'printer bytes received',
    );
    final text = utf8.decode(received, allowMalformed: true);
    expect(text, contains('PROFORMA'));
    expect(text.contains('Change'), isFalse);
    final jobs = await db.select(db.printQueue).get();
    expect(jobs.any((j) => j.kind == 'proforma' && j.status == 'done'), isTrue);
  });

  test(
      'approved device token is never wiped on bad/empty token and repair pairing rotates safely',
      () async {
    await _insertApprovedDevice(db, 'dev-stable', 'waiter', 'tok-good');
    await server.start(port: 0);
    final port = server.port!;

    // 1. Empty token connect must NOT touch DB token/status.
    final badClient = WsClient(Outbox());
    await badClient.connect('127.0.0.1', port, 'dev-stable', '',
        name: 'stable', role: 'waiter');
    await _waitUntil(() => badClient.tokenRejected.value,
        reason: 'tokenRejected should become true');
    final rowAfterReject = await (db.select(db.devices)
          ..where((t) => t.id.equals('dev-stable')))
        .getSingle();
    expect(rowAfterReject.status, 'approved');
    expect(rowAfterReject.token, 'tok-good');
    await badClient.dispose();

    // 2. Correct token authenticates.
    final client = WsClient(Outbox());
    addTearDown(client.dispose);
    await client.connect('127.0.0.1', port, 'dev-stable', 'tok-good',
        name: 'stable', role: 'waiter');
    await _waitUntil(() => client.authenticated.value);

    // 3. Explicit repair starts pairing without revoking/blanking DB token.
    await client.repairPairing();
    await _waitUntil(() => client.pairingCode.value != null,
        reason: 'pairing code should be issued');
    final code = client.pairingCode.value!;
    expect(code.length, 6);
    final midRow = await (db.select(db.devices)
          ..where((t) => t.id.equals('dev-stable')))
        .getSingle();
    expect(midRow.status, 'approved');
    expect(midRow.token, 'tok-good');
    final pending = await server.pendingDevices();
    expect(
        pending.any((p) => p['id'] == 'dev-stable' && p['pairingCode'] == code),
        isTrue);

    // 4. Approve from host -> client gets new token and reconnects authenticated.
    await server.approveDevice('dev-stable', 'tok-rotated', pairingCode: code);
    await _waitUntil(() => client.authenticated.value && code.isNotEmpty);
    await _waitUntil(() => !client.tokenRejected.value);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('device_token_dev-stable'), 'tok-rotated');
    final finalRow = await (db.select(db.devices)
          ..where((t) => t.id.equals('dev-stable')))
        .getSingle();
    expect(finalRow.token, 'tok-rotated');
    expect(finalRow.status, 'approved');
  });

  test(
      'getOpenOrders and snapshot expose live statuses/categories and session survives reconnect',
      () async {
    await _insertApprovedDevice(db, 'dev-waiter-live', 'waiter', 'tok-w');
    await server.start(port: 0);
    final port = server.port!;

    final snap = await server.buildSnapshot();
    expect((snap['categories'] as List), isNotEmpty);
    expect((snap['menuItems'] as List).first.containsKey('categoryId'), isTrue);

    final client = WsClient(Outbox());
    addTearDown(client.dispose);
    await client.connect('127.0.0.1', port, 'dev-waiter-live', 'tok-w',
        name: 'w', role: 'waiter');
    await _waitUntil(() => client.authenticated.value);
    final login = await client.sendCommand(
      Msg.command(Cmd.login, 'lg-w', '', '', {
        'identifier': 'waiter-1',
        'pin': '1234',
      }),
      'lg-w',
    );
    expect(login['error'], isNull);

    // Transactions require an open manager shift.
    final mgrShift = await server.handleLocalCommand({
      'requestId': 'qa-live-shift',
      'userId': 'admin-1',
      'type': Cmd.openShift,
      'payload': {'id': 'sh-live', 'openingCash': 0},
    });
    expect(mgrShift['id'], 'sh-live');

    final created = await client.sendCommand(
      Msg.command(Cmd.createOrder, 'ord-live-1', '', '', {
        'orderType': 'dine_in',
        'tableId': 'T01',
        'items': [
          {'menuItemId': 'mi_kabsa', 'qty': 1},
        ],
      }),
      'ord-live-1',
    );
    expect(created['error'], isNull);
    final oid = created['id'] as String;
    final itemId = (created['items'] as List).first['id'] as String;

    // Simulate brief socket drop by reconnecting with same token/deviceId.
    await client.connect('127.0.0.1', port, 'dev-waiter-live', 'tok-w',
        name: 'w', role: 'waiter');
    await _waitUntil(() => client.authenticated.value);

    // After reconnect, server restored bound user -> no login_required error.
    final openAfterReconnect = await client.sendCommand(
      Msg.command(Cmd.getOpenOrders, 'get-open-after-rec', '', '', const {}),
      'get-open-after-rec',
    );
    expect(openAfterReconnect['error'], isNull);
    final orders = openAfterReconnect['orders'] as List;
    expect(orders.any((o) => o['id'] == oid), isTrue);

    // KDS marks cooking -> ready -> served: order stays open and item stays visible.
    for (final st in ['cooking', 'ready', 'served']) {
      final stRes = await server.handleLocalCommand({
        'requestId': 'st-$st',
        'userId': 'admin-1',
        'type': Cmd.setItemStatus,
        'payload': {'itemId': itemId, 'status': st},
      });
      expect(stRes['error'], isNull);
    }
    await _waitUntil(() {
      final s = client.snapshot.value;
      if (s == null) return false;
      for (final o in (s['openOrders'] as List)) {
        if (o['id'] == oid) {
          for (final it in (o['items'] as List)) {
            if (it['id'] == itemId && it['status'] == 'served') return true;
          }
        }
      }
      return false;
    }, reason: 'open order keeps served item in pushed snapshot');
  });

  test(
      'ReceiptBuilder.proforma excludes cancelled items and has no payment rows',
      () {
    final b = ReceiptBuilder();
    final bytes = b.proforma(
      RestaurantInfo(name: 'Test Resto'),
      {
        'orderNo': '20261228-0009',
        'orderType': 'dine_in',
        'subtotal': 5300,
        'discount': 0,
        'service': 0,
        'tax': 653,
        'total': 5300,
        'items': [
          {
            'name': 'Shawarma Plate',
            'price': 4500,
            'qty': 1,
            'status': 'served'
          },
          {'name': 'Cola Zero', 'price': 800, 'qty': 1, 'status': 'ready'},
          {
            'name': 'Cancelled Soup',
            'price': 2000,
            'qty': 1,
            'status': 'cancelled'
          },
        ],
      },
      tableName: 'T05',
    );
    expect(bytes, isNotEmpty);
    final text = utf8.decode(bytes, allowMalformed: true);
    expect(text, contains('Shawarma Plate'));
    expect(text, contains('Cola Zero'));
    expect(text.contains('Cancelled Soup'), isFalse);
    expect(text, contains('T05'));
    expect(text.contains('Change'), isFalse);
  });
}
