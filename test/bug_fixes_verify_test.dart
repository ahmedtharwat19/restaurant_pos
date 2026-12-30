import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos/core/auth/auth_service.dart';
import 'package:restaurant_pos/core/db/app_database.dart';
import 'package:restaurant_pos/core/network/host_server.dart';
import 'package:restaurant_pos/core/network/protocol.dart';
import 'package:restaurant_pos/core/printing/receipt_builder.dart';
import 'package:restaurant_pos/core/printing/thermal_codepage.dart';
import 'package:restaurant_pos/core/settings/restaurant_info.dart';
import 'package:restaurant_pos/features/finance/finance_math.dart';

void main() {
  group('finance math (change and cash drops)', () {
    test('cash change is excluded from cash sales and gross sales', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db.into(db.orders).insert(OrdersCompanion.insert(
            id: 'o1',
            orderNo: 'O-1',
            orderType: const Value('takeaway'),
            status: 'paid',
            subtotal: const Value(5000),
            tax: const Value(0),
            total: const Value(5000),
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          ));
      await db.into(db.payments).insert(PaymentsCompanion.insert(
            id: 'p1',
            orderId: 'o1',
            shiftId: 'sh-1',
            cashierId: 'admin-1',
            method: 'cash',
            amount: 5500,
            createdAt: DateTime.now(),
          ));
      await db.into(db.payments).insert(PaymentsCompanion.insert(
            id: 'p2',
            orderId: 'o1',
            shiftId: 'sh-1',
            cashierId: 'admin-1',
            method: 'card',
            amount: 1000,
            createdAt: DateTime.now(),
          ));
      final pays = await (db.select(db.payments)).get();
      final ords = await (db.select(db.orders)).get();
      final change = cashChangeFor(pays, ords, pays);
      expect(change, 1500);
      final byMethod = salesByMethod(pays, change);
      expect(byMethod['cash'], 4000);
      expect(byMethod['card'], 1000);
      expect(byMethod.values.fold<int>(0, (a, v) => a + v), 5000);
    });

    test('drops and pickups net correctly', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db.into(db.cashDrops).insert(CashDropsCompanion.insert(
            id: 'd1',
            shiftId: 's1',
            type: 'drop',
            amount: 300,
            reason: 'withdrawal',
            userId: 'admin-1',
            createdAt: DateTime.now(),
          ));
      await db.into(db.cashDrops).insert(CashDropsCompanion.insert(
            id: 'd2',
            shiftId: 's1',
            type: 'pickup',
            amount: 200,
            reason: 'deposit',
            userId: 'admin-1',
            createdAt: DateTime.now(),
          ));
      final drops = await (db.select(db.cashDrops)).get();
      expect(netCashDrops(drops), 100);
    });
  });

  group('thermal receipt encoding', () {
    test('CP1256 emits code page switch and single-byte Arabic', () {
      final bytes = ReceiptBuilder(codePage: 'CP1256').receipt(
        RestaurantInfo(name: 'شاورما', currency: 'EGP'),
        {
          'orderNo': 1,
          'orderType': 'takeaway',
          'subtotal': 1000,
          'tax': 0,
          'total': 1000,
          'items': [
            {
              'name': 'شاورما',
              'price': 1000,
              'qty': 1,
              'modifiers': [
                {'name': 'كبير', 'priceAdjustment': 300},
              ],
            },
          ],
        },
      );
      expect(bytes.take(3), [0x1B, 0x40, 0x1B]);
      expect(bytes.sublist(2, 5), [0x1B, 0x74, 50]);
      expect(encodeThermal('شاورما', 'CP1256'), [212, 199, 230, 209, 227, 199]);
      expect(encodeThermal('شاورما', 'CP1256').length, 6);
    });

    test('modifier lines and adjusted amounts appear in UTF-8 receipt', () {
      final text = utf8.decode(ReceiptBuilder().receipt(
        RestaurantInfo(name: 'Test', currency: 'EGP'),
        {
          'orderNo': 7,
          'orderType': 'takeaway',
          'subtotal': 1300,
          'tax': 0,
          'total': 1300,
          'items': [
            {
              'name': 'Burger',
              'price': 1000,
              'qty': 1,
              'modifiers': [
                {'name': 'Large', 'priceAdjustment': 300},
              ],
            },
          ],
        },
      ));
      expect(text, contains('1 x Burger'));
      expect(text, contains('+ Large (+3.00)'));
      expect(text, contains('13.00'));
    });
  });

  group('host server fixes', () {
    late AppDatabase db;
    late AuthService auth;
    late HostServer server;
    const adminId = 'admin-1';

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      auth = AuthService(db);
      server = HostServer(db);
      await auth.bootstrap('Test Restaurant', adminId, 'Owner', '1234');
      await server.handleLocalCommand({
        'requestId': 'shift',
        'userId': adminId,
        'type': Cmd.openShift,
        'payload': {'id': 'sh-1', 'openingCash': 10000},
      });
    });

    tearDown(() async {
      await server.stop();
      await db.close();
    });

    Future<void> seedTableAndItem() async {
      await server.handleLocalCommand({
        'requestId': 'tbl',
        'userId': adminId,
        'type': Cmd.createTable,
        'payload': {'id': 'T10', 'name': 'T10', 'capacity': 4},
      });
      await server.handleLocalCommand({
        'requestId': 'cat',
        'userId': adminId,
        'type': Cmd.createCategory,
        'payload': {'id': 'cat-1', 'name': 'Food'},
      });
      await server.handleLocalCommand({
        'requestId': 'item',
        'userId': adminId,
        'type': Cmd.createMenuItem,
        'payload': {
          'id': 'mi-1',
          'categoryId': 'cat-1',
          'name': 'Burger',
          'price': 4000,
          'taxRate': 0,
          'isAvailable': true,
        },
      });
    }

    Future<void> createOrder(String id, String tableId, {int qty = 1}) async {
      await server.handleLocalCommand({
        'requestId': 'order-$id',
        'userId': adminId,
        'type': Cmd.createOrder,
        'payload': {
          'id': id,
          'orderType': 'dine_in',
          'tableId': tableId,
          'items': [
            {'id': '$id-line', 'menuItemId': 'mi-1', 'qty': qty},
          ],
        },
      });
    }

    test('cancelOrder releases the table', () async {
      await seedTableAndItem();
      await createOrder('ord-cancel', 'T10');
      await server.handleLocalCommand({
        'requestId': 'cancel',
        'userId': adminId,
        'type': Cmd.cancelOrder,
        'payload': {'orderId': 'ord-cancel'},
      });
      final t = await (db.select(db.diningTables)
            ..where((t) => t.id.equals('T10')))
          .getSingle();
      expect(t.status, 'available');
    });

    test('payOrder releases table only when no other open order remains',
        () async {
      await seedTableAndItem();
      await createOrder('ord-a', 'T10');
      await createOrder('ord-b', 'T10');
      await server.handleLocalCommand({
        'requestId': 'pay-a',
        'userId': adminId,
        'type': Cmd.payOrder,
        'payload': {
          'orderId': 'ord-a',
          'payments': [
            {'method': 'cash', 'amount': 4000},
          ],
        },
      });
      var t = await (db.select(db.diningTables)
            ..where((t) => t.id.equals('T10')))
          .getSingle();
      expect(t.status, 'occupied');
      await server.handleLocalCommand({
        'requestId': 'pay-b',
        'userId': adminId,
        'type': Cmd.payOrder,
        'payload': {
          'orderId': 'ord-b',
          'payments': [
            {'method': 'cash', 'amount': 4000},
          ],
        },
      });
      t = await (db.select(db.diningTables)
            ..where((t) => t.id.equals('T10')))
          .getSingle();
      expect(t.status, 'available');
    });

    test('createRefund caps cumulative refunds by order total', () async {
      await seedTableAndItem();
      await server.handleLocalCommand({
        'requestId': 'ord-r',
        'userId': adminId,
        'type': Cmd.createOrder,
        'payload': {
          'id': 'ord-r',
          'orderType': 'takeaway',
          'items': [
            {'id': 'r-line', 'menuItemId': 'mi-1', 'qty': 1},
          ],
        },
      });
      await server.handleLocalCommand({
        'requestId': 'pay-r',
        'userId': adminId,
        'type': Cmd.payOrder,
        'payload': {
          'orderId': 'ord-r',
          'payments': [
            {'id': 'pay-1', 'method': 'cash', 'amount': 4500},
          ],
        },
      });
      await server.handleLocalCommand({
        'requestId': 'refund-1',
        'userId': adminId,
        'type': Cmd.createRefund,
        'payload': {
          'id': 'rf-1',
          'orderId': 'ord-r',
          'paymentId': 'pay-1',
          'amount': 3000,
          'reason': 'test',
        },
      });
      expect(
        () => server.handleLocalCommand({
          'requestId': 'refund-2',
          'userId': adminId,
          'type': Cmd.createRefund,
          'payload': {
            'id': 'rf-2',
            'orderId': 'ord-r',
            'paymentId': 'pay-1',
            'amount': 1500,
            'reason': 'test',
          },
        }),
        throwsA(isA<StateError>().having(
          (e) => e.toString(),
          'message',
          contains('refund exceeds order total'),
        )),
      );
    });

    test('stockOut rejects exceeding available stock without clamping',
        () async {
      await db.into(db.ingredients).insert(IngredientsCompanion.insert(
            id: 'ing-test',
            name: 'Flour',
            currentStock: const Value(100),
            minStock: const Value(10),
            isActive: const Value(true),
            updatedAt: DateTime.now(),
          ));
      expect(
        () => server.handleLocalCommand({
          'requestId': 'stock-out-bad',
          'userId': adminId,
          'type': Cmd.stockOut,
          'payload': {'ingredientId': 'ing-test', 'delta': 150},
        }),
        throwsA(isA<StateError>().having(
          (e) => e.toString(),
          'message',
          contains('insufficient_stock:'),
        )),
      );
      final ing = await (db.select(db.ingredients)
            ..where((t) => t.id.equals('ing-test')))
          .getSingle();
      expect(ing.currentStock, 100);
    });
  });
}
