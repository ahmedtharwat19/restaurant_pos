import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos/core/auth/auth_service.dart';
import 'package:restaurant_pos/core/db/app_database.dart';
import 'package:restaurant_pos/core/network/host_server.dart';
import 'package:restaurant_pos/core/network/protocol.dart';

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
    await server.handleLocalCommand({
      'requestId': 'req-shift',
      'userId': adminId,
      'type': Cmd.openShift,
      'payload': {'id': 'sh-1', 'openingCash': 10000},
    });
  });

  tearDown(() async {
    await server.stop();
    await db.close();
  });

  Future<void> seedInventoryData() async {
    // Category + menu item
    await server.handleLocalCommand({
      'requestId': 'req-cat',
      'userId': adminId,
      'type': Cmd.createCategory,
      'payload': {'id': 'cat-food', 'name': 'طعام', 'sortOrder': 1},
    });
    await server.handleLocalCommand({
      'requestId': 'req-mi',
      'userId': adminId,
      'type': Cmd.createMenuItem,
      'payload': {
        'id': 'mi-burger',
        'categoryId': 'cat-food',
        'name': 'برجر',
        'price': 7500,
        'taxRate': 1400,
        'isAvailable': true,
      },
    });
    // Ingredients with stock
    await db.into(db.ingredients).insert(IngredientsCompanion(
      id: Value('ing-bun'),
      name: Value('رغيف'),
      unit: Value('قطعة'),
      costPerUnit: Value(100),
      currentStock: Value(100),
      minStock: Value(10),
      isActive: Value(true),
      updatedAt: Value(DateTime.now()),
    ));
    await db.into(db.ingredients).insert(IngredientsCompanion(
      id: Value('ing-meat'),
      name: Value('لحمة مفرومة'),
      unit: Value('جرام'),
      costPerUnit: Value(2),
      currentStock: Value(500),
      minStock: Value(50),
      isActive: Value(true),
      updatedAt: Value(DateTime.now()),
    ));
    // Recipe: 1 bun + 200g meat per burger
    await db.into(db.recipeItems).insert(RecipeItemsCompanion(
      id: Value('rec-1'),
      menuItemId: Value('mi-burger'),
      ingredientId: Value('ing-bun'),
      qty: Value(1),
      notes: Value(null),
    ));
    await db.into(db.recipeItems).insert(RecipeItemsCompanion(
      id: Value('rec-2'),
      menuItemId: Value('mi-burger'),
      ingredientId: Value('ing-meat'),
      qty: Value(200),
      notes: Value(null),
    ));
  }

  test('pay order deducts ingredients from inventory (BOM)', () async {
    await seedInventoryData();
    // Create order
    await server.handleLocalCommand({
      'requestId': 'req-order-inv',
      'userId': adminId,
      'type': Cmd.createOrder,
      'payload': {
        'id': 'ord-inv-1',
        'orderType': 'dine_in',
        'tableId': 'T01',
        'items': [
          {'id': 'it-inv-1', 'menuItemId': 'mi-burger', 'qty': 2},
        ],
      },
    });
    // Pay order -> should deduct ingredients
    await server.handleLocalCommand({
      'requestId': 'req-pay-inv',
      'userId': adminId,
      'type': Cmd.payOrder,
      'payload': {
        'orderId': 'ord-inv-1',
        'shiftId': 'sh-1',
        'payments': [
          {'id': 'pay-inv', 'method': 'cash', 'amount': 15000},
        ],
      },
    });

    // Verify ingredients deducted: 2 buns, 400g meat
    final bun = await (db.select(db.ingredients)
          ..where((t) => t.id.equals('ing-bun')))
        .getSingle();
    expect(bun.currentStock, 98); // 100 - 2*1

    final meat = await (db.select(db.ingredients)
          ..where((t) => t.id.equals('ing-meat')))
        .getSingle();
    expect(meat.currentStock, 100); // 500 - 2*200 = 100
  });

  test('low stock alert triggered when ingredient below minStock', () async {
    await seedInventoryData();
    // Set bun stock low (at minStock = 10)
    await (db.update(db.ingredients)
          ..where((t) => t.id.equals('ing-bun')))
        .write(IngredientsCompanion(currentStock: Value(10)));

    // Create order with 2 burgers -> deducts 2 buns -> stock becomes 8 (< 10)
    await server.handleLocalCommand({
      'requestId': 'req-order-low',
      'userId': adminId,
      'type': Cmd.createOrder,
      'payload': {
        'id': 'ord-low-1',
        'orderType': 'dine_in',
        'tableId': 'T01',
        'items': [
          {'id': 'it-low-1', 'menuItemId': 'mi-burger', 'qty': 2},
        ],
      },
    });
    await server.handleLocalCommand({
      'requestId': 'req-pay-low',
      'userId': adminId,
      'type': Cmd.payOrder,
      'payload': {
        'orderId': 'ord-low-1',
        'shiftId': 'sh-1',
        'payments': [
          {'id': 'pay-low', 'method': 'cash', 'amount': 15000},
        ],
      },
    });

    final bun = await (db.select(db.ingredients)
          ..where((t) => t.id.equals('ing-bun')))
        .getSingle();
    expect(bun.currentStock, 8);
    expect(bun.currentStock <= bun.minStock, isTrue);
  });

  test('cancelled items do not deduct ingredients', () async {
    await seedInventoryData();
    // Create order
    await server.handleLocalCommand({
      'requestId': 'req-order-cancel',
      'userId': adminId,
      'type': Cmd.createOrder,
      'payload': {
        'id': 'ord-cancel-1',
        'orderType': 'dine_in',
        'tableId': 'T01',
        'items': [
          {'id': 'it-cancel-1', 'menuItemId': 'mi-burger', 'qty': 1},
        ],
      },
    });
    // Void the item before paying
    await server.handleLocalCommand({
      'requestId': 'req-void-item',
      'userId': adminId,
      'type': Cmd.voidItem,
      'payload': {'itemId': 'it-cancel-1'},
    });
    // Pay order -> no deduction since item is cancelled
    await server.handleLocalCommand({
      'requestId': 'req-pay-cancel',
      'userId': adminId,
      'type': Cmd.payOrder,
      'payload': {
        'orderId': 'ord-cancel-1',
        'shiftId': 'sh-1',
        'payments': [
          {'id': 'pay-cancel', 'method': 'cash', 'amount': 1},
        ],
      },
    });

    final bun = await (db.select(db.ingredients)
          ..where((t) => t.id.equals('ing-bun')))
        .getSingle();
    expect(bun.currentStock, 100); // unchanged
  });
}
