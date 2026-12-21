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

  Future<void> seedModifierData() async {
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
    // Modifier group: size
    await db.into(db.modifierGroups).insert(ModifierGroupsCompanion(
      id: Value('grp-size'),
      name: Value('الحجم'),
      minSelection: Value(0),
      maxSelection: Value(1),
      isRequired: Value(true),
      isActive: Value(true),
      updatedAt: Value(DateTime.now()),
    ));
    await db.into(db.modifierOptions).insert(ModifierOptionsCompanion(
      id: Value('opt-small'),
      groupId: Value('grp-size'),
      name: Value('صغير'),
      priceAdjustment: Value(0),
      isDefault: Value(true),
      isActive: Value(true),
      sortOrder: Value(1),
    ));
    await db.into(db.modifierOptions).insert(ModifierOptionsCompanion(
      id: Value('opt-large'),
      groupId: Value('grp-size'),
      name: Value('كبير'),
      priceAdjustment: Value(300),
      isDefault: Value(false),
      isActive: Value(true),
      sortOrder: Value(2),
    ));
    // Link group to menu item
    await db.into(db.menuItemModifierGroups).insert(
      MenuItemModifierGroupsCompanion(
        menuItemId: Value('mi-burger'),
        modifierGroupId: Value('grp-size'),
      ),
    );
  }

  test('create modifier group and option', () async {
    await seedModifierData();
    final groups = await db.select(db.modifierGroups).get();
    expect(groups.length, 1);
    expect(groups.first.name, 'الحجم');
    expect(groups.first.isRequired, isTrue);

    final options = await db.select(db.modifierOptions).get();
    expect(options.length, 2);
    final large = options.firstWhere((o) => o.id == 'opt-large');
    expect(large.priceAdjustment, 300);
  });

  test('menu item linked to modifier group', () async {
    await seedModifierData();
    final links = await db.select(db.menuItemModifierGroups).get();
    expect(links.length, 1);
    expect(links.first.menuItemId, 'mi-burger');
    expect(links.first.modifierGroupId, 'grp-size');
  });

  test('create order with modifiers includes price adjustment', () async {
    await seedModifierData();
    final created = await server.handleLocalCommand({
      'requestId': 'req-order-mod',
      'userId': adminId,
      'type': Cmd.createOrder,
      'payload': {
        'id': 'ord-mod-1',
        'orderType': 'dine_in',
        'tableId': 'T01',
        'items': [
          {
            'id': 'it-mod-1',
            'menuItemId': 'mi-burger',
            'qty': 1,
            'costSnapshot': 0,
            'modifiers': [
              {
                'modifierOptionId': 'opt-large',
                'priceAdjustment': 300,
              },
            ],
          },
        ],
      },
    });
    expect(created['id'], 'ord-mod-1');
    final subtotal = created['subtotal'];
    expect(subtotal, 7800); // 7500 + 300 modifier
  });

  test('order item modifiers stored and retrievable', () async {
    await seedModifierData();
    await server.handleLocalCommand({
      'requestId': 'req-order-mod-2',
      'userId': adminId,
      'type': Cmd.createOrder,
      'payload': {
        'id': 'ord-mod-2',
        'orderType': 'dine_in',
        'tableId': 'T01',
        'items': [
          {
            'id': 'it-mod-2',
            'menuItemId': 'mi-burger',
            'qty': 2,
            'costSnapshot': 0,
            'modifiers': [
              {'modifierOptionId': 'opt-large', 'priceAdjustment': 300},
            ],
          },
        ],
      },
    });
    final mods = await db.select(db.orderItemModifiers).get();
    expect(mods.length, 1);
    expect(mods.first.priceAdjustment, 300);
    expect(mods.first.modifierOptionId, 'opt-large');
  });

  test('recalc includes modifier adjustment per qty', () async {
    await seedModifierData();
    await server.handleLocalCommand({
      'requestId': 'req-order-mod-3',
      'userId': adminId,
      'type': Cmd.createOrder,
      'payload': {
        'id': 'ord-mod-3',
        'orderType': 'dine_in',
        'tableId': 'T01',
        'items': [
          {
            'id': 'it-mod-3',
            'menuItemId': 'mi-burger',
            'qty': 2,
            'costSnapshot': 0,
            'modifiers': [
              {'modifierOptionId': 'opt-large', 'priceAdjustment': 300},
            ],
          },
        ],
      },
    });
    final order = await (db.select(db.orders)..where((t) => t.id.equals('ord-mod-3'))).getSingle();
    // 2 * (7500 + 300) = 15600
    expect(order.subtotal, 15600);
  });
}
