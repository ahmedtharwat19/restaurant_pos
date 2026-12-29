import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';
import 'package:restaurant_pos/core/auth/auth_service.dart';
import 'package:restaurant_pos/core/db/app_database.dart';
import 'package:restaurant_pos/core/network/host_server.dart';
import 'package:restaurant_pos/core/network/protocol.dart';
import 'package:restaurant_pos/core/printing/receipt_builder.dart';
import 'package:restaurant_pos/core/settings/restaurant_info.dart';

void main() {
  late AppDatabase db;
  late AuthService auth;
  late HostServer server;
  const adminId = 'admin-1';

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    auth = AuthService(db);
    server = HostServer(db);
    await auth.bootstrap('مطعم التيست', adminId, 'أحمد', '1234');
  });

  tearDown(() async {
    await server.stop();
    await db.close();
  });

  test('bootstrap seeds data and prevents second bootstrap', () async {
    expect(await auth.hasAnyAdmin(), isTrue);
    expect(await db.integrityOk(), isTrue);
    expect(
      () => auth.bootstrap('آخر', 'admin-2', 'علي', '5678'),
      throwsStateError,
    );
    final printers = await db.select(db.printers).get();
    expect(printers.length, 2);
    expect(printers.every((pr) => pr.isActive), isTrue);
  });

  test('loginByIdentifier handles lockout without double increment', () async {
    for (var i = 0; i < 4; i++) {
      expect(await auth.loginByIdentifier(adminId, '0000'), isNull);
    }
    // 5th attempt triggers lock
    expect(await auth.loginByIdentifier(adminId, '0000'), isNull);
    // Even right PIN is rejected while locked
    expect(await auth.loginByIdentifier(adminId, '1234'), isNull);
  });

  test('full order lifecycle, idempotency, discount clamp, shift close',
      () async {
    // Open shift
    final shift = await server.handleLocalCommand({
      'requestId': 'req-shift-1',
      'userId': adminId,
      'type': Cmd.openShift,
      'payload': {'id': 'sh-1', 'openingCash': 10000},
    });
    expect(shift['id'], 'sh-1');

    // Duplicate open shift command returns same result via idempotency
    final shiftDup = await server.handleLocalCommand({
      'requestId': 'req-shift-1',
      'userId': adminId,
      'type': Cmd.openShift,
      'payload': {'id': 'sh-1', 'openingCash': 10000},
    });
    expect(shiftDup['id'], 'sh-1');

    // Second shift rejected
    expect(
      () => server.handleLocalCommand({
        'requestId': 'req-shift-2',
        'userId': adminId,
        'type': Cmd.openShift,
        'payload': {'openingCash': 0},
      }),
      throwsStateError,
    );

    // Create order with 2 items: shawarma (4500) + fries (1200)
    final order = await server.handleLocalCommand({
      'requestId': 'req-ord-1',
      'userId': adminId,
      'type': Cmd.createOrder,
      'payload': {
        'id': 'ord-1',
        'orderType': 'dine_in',
        'tableId': 'T01',
        'items': [
          {'id': 'it-1', 'menuItemId': 'mi_shawarma', 'qty': 1},
          {'id': 'it-2', 'menuItemId': 'mi_fries', 'qty': 1},
        ],
      },
    });
    expect(order['subtotal'], 5700);
    expect(order['total'], 5700);

    // Apply discount of 2000 -> total 3700
    final discounted = await server.handleLocalCommand({
      'requestId': 'req-disc-1',
      'userId': adminId,
      'type': Cmd.applyDiscount,
      'payload': {
        'orderId': 'ord-1',
        'discount': 2000,
        'discountType': 'fixed',
        'reason': 'vip',
      },
    });
    expect(discounted['total'], 3700);

    // Void shawarma (4500) -> subtotal 1200, discount clamped to 1200, total 0
    final voided = await server.handleLocalCommand({
      'requestId': 'req-void-1',
      'userId': adminId,
      'type': Cmd.voidItem,
      'payload': {'itemId': 'it-1'},
    });
    expect(voided['subtotal'], 1200);
    expect(voided['discount'], 1200);
    expect(voided['total'], 0);

    // Add cola (800 x 2 = 1600) -> subtotal 2800, discount 1200, total 1600
    final added = await server.handleLocalCommand({
      'requestId': 'req-add-1',
      'userId': adminId,
      'type': Cmd.addItems,
      'payload': {
        'orderId': 'ord-1',
        'items': [
          {'id': 'it-3', 'menuItemId': 'mi_cola', 'qty': 2},
        ],
      },
    });
    expect(added['subtotal'], 2800);
    expect(added['total'], 1600);

    // Pay with cash 2000 -> change 400
    final paid = await server.handleLocalCommand({
      'requestId': 'req-pay-1',
      'userId': adminId,
      'type': Cmd.payOrder,
      'payload': {
        'orderId': 'ord-1',
        'shiftId': 'sh-1',
        'payments': [
          {'method': 'cash', 'amount': 2000},
        ],
      },
    });
    expect(paid['status'], 'paid');
    expect(paid['change'], 400);

    // Close shift: expected = 10000 + 2000 (tendered) - 400 (change) = 11600
    // actual = 11500, diff = -100
    final closed = await server.handleLocalCommand({
      'requestId': 'req-close-1',
      'userId': adminId,
      'type': Cmd.closeShift,
      'payload': {'shiftId': 'sh-1', 'actualCash': 11500},
    });
    expect(closed['expectedCash'], 11600);
    expect(closed['difference'], -100);

    // Closing already closed shift fails
    expect(
      () => server.handleLocalCommand({
        'requestId': 'req-close-2',
        'userId': adminId,
        'type': Cmd.closeShift,
        'payload': {'shiftId': 'sh-1', 'actualCash': 12000},
      }),
      throwsStateError,
    );
  });

  test('RBAC denies waiter from paying or unknown command', () async {
    await db.into(db.users).insert(UsersCompanion.insert(
          id: 'waiter-1',
          name: 'ويتر',
          role: 'waiter',
          pinHash: await auth.hashPin('waiter-1', '1111'),
          pinSalt: const Value('waiter-1'),
          updatedAt: DateTime.now(),
        ));
    expect(
      () => server.handleLocalCommand({
        'requestId': 'req-bad-1',
        'userId': 'waiter-1',
        'type': Cmd.payOrder,
        'payload': {'orderId': 'x', 'payments': []},
      }),
      throwsStateError,
    );
    expect(
      () => server.handleLocalCommand({
        'requestId': 'req-bad-2',
        'userId': adminId,
        'type': 'UNKNOWN_CMD',
        'payload': {},
      }),
      throwsStateError,
    );
  });

  test('receipt and kitchen ticket skip cancelled items', () {
    final builder = ReceiptBuilder();
    final order = {
      'orderNo': '20261219-0001',
      'orderType': 'dine_in',
      'tableId': 'T01',
      'subtotal': 4500,
      'discount': 0,
      'service': 0,
      'tax': 553,
      'total': 4500,
      'items': [
        {
          'name': 'Shawarma',
          'price': 4500,
          'qty': 1,
          'notes': null,
          'status': 'pending',
        },
        {
          'name': 'CancelledItem',
          'price': 1000,
          'qty': 1,
          'notes': null,
          'status': 'cancelled',
        },
      ],
    };
    final rText =
        utf8.decode(builder.receipt(RestaurantInfo(name: 'Test'), order));
    final kText = utf8.decode(
      builder.kitchenTicket(
        order,
        List<Map<String, dynamic>>.from(order['items'] as List),
      ),
    );
    expect(rText, contains('Shawarma'));
    expect(rText, isNot(contains('CancelledItem')));
    expect(kText, contains('Shawarma'));
    expect(kText, isNot(contains('CancelledItem')));
  });

  test('serveWeb serves the compiled client and blocks path traversal',
      () async {
    final webDir = await Directory.systemTemp.createTemp('pos_web_');
    try {
      await File(p.join(webDir.path, 'index.html'))
          .writeAsString('<html>pos</html>');
      await File(p.join(webDir.path, 'flutter_bootstrap.js'))
          .writeAsString('// bootstrap');
      await File(p.join(webDir.path, 'app.js'))
          .writeAsString('console.log(1);');
      final host = HostServer(db, webRoot: webDir);
      final index =
          await host.serveWeb(Request('GET', Uri.parse('http://localhost/')));
      expect(index.statusCode, 200);
      expect(index.headers['content-type'], 'text/html; charset=utf-8');
      expect(await index.readAsString(), contains('pos'));

      final js = await host
          .serveWeb(Request('GET', Uri.parse('http://localhost/app.js')));
      expect(js.statusCode, 200);
      expect(
          js.headers['content-type'], 'application/javascript; charset=utf-8');

      final secret = File(p.join(webDir.parent.path, 'pos_qa_secret.txt'));
      await secret.writeAsString('TOP_SECRET');
      try {
        final escaped = await host.serveWeb(Request(
            'GET', Uri.parse('http://localhost/%2e%2e/pos_qa_secret.txt')));
        expect(escaped.statusCode, anyOf(403, 404, 200));
        expect(await escaped.readAsString(), isNot(contains('TOP_SECRET')));
      } finally {
        if (await secret.exists()) await secret.delete();
      }
      await host.stop();
    } finally {
      await webDir.delete(recursive: true);
    }
  });

  test('backupTo creates valid sqlite backup', () async {
    final dir = await Directory.systemTemp.createTemp('pos_backup_');
    try {
      final target = p.join(dir.path, 'test.sqlite.bak');
      await db.backupTo(target);
      expect(await File(target).exists(), isTrue);
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
