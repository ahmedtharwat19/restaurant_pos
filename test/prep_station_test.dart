import 'dart:convert';
import 'dart:io';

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
      'requestId': 'req-st-${++reqSeq}',
      'userId': userId,
      'type': type,
      'payload': payload,
    });
  }

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    auth = AuthService(db);
    server = HostServer(db);
    await auth.bootstrap('PureSip Station Test', 'admin-1', 'Manager', '1234');
    await db.into(db.users).insert(UsersCompanion.insert(
          id: 'cashier-1',
          name: 'Cashier One',
          role: 'cashier',
          pinHash: await auth.hashPin('cashier-1', '1234'),
          pinSalt: const Value('cashier-1'),
          updatedAt: DateTime.now(),
        ));
    // Use a non-network printer type marked active so enqueueKitchen records
    // printQueue rows (with exact itemIds) without opening any network socket.
    await db.update(db.printers).write(const PrintersCompanion(
          isActive: Value(true),
          type: Value('usb_test_noop'),
        ));
    await db.delete(db.recipeItems).go();
  });

  tearDown(() async {
    await server.stop();
    await db.close();
  });

  Future<Set<String>> kitchenPrintedIds(String orderId) async {
    // Allow unawaited _enqueuePrints microtasks to finish enqueueing jobs.
    await Future<void>.delayed(const Duration(milliseconds: 150));
    final jobs = (await (db.select(db.printQueue)
              ..where((t) => t.orderId.equals(orderId)))
            .get())
        .where((j) => j.kind == 'kitchen');
    final ids = <String>{};
    for (final j in jobs) {
      final map = jsonDecode(j.payload) as Map<String, dynamic>;
      for (final e in (map['itemIds'] as List? ?? const [])) {
        ids.add('$e');
      }
    }
    return ids;
  }

  test('schema is version 9 with prepStation and handover columns', () async {
    expect(db.schemaVersion, 9);
    final cols = await db.customSelect('PRAGMA table_info(categories)').get();
    expect(cols.map((r) => r.data['name']).toSet(), contains('prep_station'));
    final itemCols =
        await db.customSelect('PRAGMA table_info(menu_items)').get();
    expect(itemCols.map((r) => r.data['name']).toSet(),
        containsAll(<String>['prep_station', 'image_url']));
    final orderCols = await db.customSelect('PRAGMA table_info(orders)').get();
    expect(
      orderCols.map((r) => r.data['name']).toSet(),
      containsAll(<String>[
        'claimed_by',
        'claimed_by_name',
        'claimed_at',
        'handed_over_by',
        'handed_over_by_name',
        'handed_over_at',
      ]),
    );
    final oiCols =
        await db.customSelect('PRAGMA table_info(order_items)').get();
    expect(
      oiCols.map((r) => r.data['name']).toSet(),
      containsAll(<String>['served_by', 'served_by_name', 'served_at']),
    );
  });

  test(
      'categories and items are routed to kitchen, drinks bar, or direct counter',
      () async {
    final cats = await db.select(db.categories).get();
    final byId = {for (final c in cats) c.id: c.prepStation};
    expect(byId['cat_food'], 'kitchen');
    expect(byId['cat_hot_meals'], 'kitchen');
    expect(byId['cat_salads'], 'kitchen');
    expect(byId['cat_drinks'], 'direct');
    expect(byId['cat_market'], 'direct');
    expect(byId['cat_cigarettes'], 'direct');
    expect(byId['cat_coffee'], 'drinks');
    expect(byId['cat_juices'], 'drinks');

    final sh = await call('admin-1', Cmd.openShift, {'openingCash': 1000});
    final order = await call('admin-1', Cmd.createOrder, {
      'id': 'ord-stations',
      'orderType': 'takeaway',
      'items': [
        {'id': 'l-food', 'menuItemId': 'mi_kabsa', 'qty': 1},
        {'id': 'l-hohos', 'menuItemId': 'mk_hohos', 'qty': 2},
        {'id': 'l-cig', 'menuItemId': 'mk_marlboro_red', 'qty': 1},
        {'id': 'l-water', 'menuItemId': 'mk_water', 'qty': 1},
        {'id': 'l-coffee', 'menuItemId': 'cf_turkish', 'qty': 1},
        {'id': 'l-juice', 'menuItemId': 'mk_orange_juice', 'qty': 1},
        {'id': 'l-beyti', 'menuItemId': 'mk_beyti_juice', 'qty': 1},
      ],
    });
    await call(
        'admin-1', Cmd.closeShift, {'shiftId': sh['id'], 'actualCash': 1000});

    final inserted = {
      for (final e in (order['items'] as List).cast<Map>())
        e['id'] as String: Map<String, dynamic>.from(e),
    };
    expect(inserted['l-food']!['status'], 'pending');
    expect(inserted['l-food']!['prepStation'], 'kitchen');

    // Direct counter items are ready immediately — never sent to kitchen queue.
    for (final id in ['l-hohos', 'l-cig', 'l-water', 'l-beyti']) {
      expect(inserted[id]!['status'], 'ready', reason: '$id should be ready');
      expect(inserted[id]!['prepStation'], 'direct', reason: id);
      final row = await (db.select(db.orderItems)
            ..where((t) => t.id.equals(id)))
          .getSingle();
      expect(row.readyAt, isNotNull);
    }

    // Coffee and fresh juice go to drinks bar (pending until barista prepares).
    expect(inserted['l-coffee']!['status'], 'pending');
    expect(inserted['l-coffee']!['prepStation'], 'drinks');
    expect(inserted['l-juice']!['status'], 'pending');
    expect(inserted['l-juice']!['prepStation'], 'drinks');

    // Only kitchen items were routed to kitchen printers.
    final printed = await kitchenPrintedIds('ord-stations');
    expect(printed, {'l-food'});

    // An order with ONLY snacks, cigarettes and cold water prints nothing.
    await call('admin-1', Cmd.openShift, {'openingCash': 1000});
    final counterOnly = await call('cashier-1', Cmd.createOrder, {
      'id': 'ord-direct-only',
      'orderType': 'takeaway',
      'items': [
        {'id': 'd-hohos', 'menuItemId': 'mk_hohos', 'qty': 1},
        {'id': 'd-cig', 'menuItemId': 'mk_cleopatra_gold', 'qty': 1},
        {'id': 'd-water', 'menuItemId': 'mk_water', 'qty': 2},
      ],
    });
    expect((counterOnly['items'] as List).every((e) => e['status'] == 'ready'),
        isTrue);
    expect(await kitchenPrintedIds('ord-direct-only'), isEmpty);

    // Barcode scanAddItem also marks direct items ready and skips kitchen print.
    final hohosRow = await (db.select(db.menuItems)
          ..where((t) => t.id.equals('mk_hohos')))
        .getSingle();
    final scan = await call('cashier-1', Cmd.scanAddItem, {
      'barcode': hohosRow.barcode,
      'orderId': 'ord-direct-only',
      'qty': 1,
    });
    final scanItems = (scan['items'] as List).cast<Map>();
    expect(scanItems, hasLength(4));
    final scanned = scanItems.lastWhere(
        (e) => e['menuItemId'] == 'mk_hohos' && e['id'] != 'd-hohos');
    expect(scanned['status'], 'ready');
    expect(await kitchenPrintedIds('ord-direct-only'), isEmpty);
  });

  test('category and item prepStation CRUD + inheritance + validation',
      () async {
    final createdCat = await call('admin-1', Cmd.createCategory, {
      'id': 'cat-bakery',
      'name': 'Bakery',
      'sortOrder': 20,
      'prepStation': 'direct',
    });
    expect(createdCat['prepStation'], 'direct');

    final item = await call('admin-1', Cmd.createMenuItem, {
      'id': 'it-croissant',
      'categoryId': 'cat-bakery',
      'name': 'Croissant',
      'price': 2000,
      'prepStation': 'inherit',
    });
    expect(item['prepStation'], isNull);

    // Item inherits category direct -> starts ready.
    final sh = await call('admin-1', Cmd.openShift, {'openingCash': 0});
    var ord = await call('admin-1', Cmd.createOrder, {
      'id': 'ord-inherit',
      'orderType': 'takeaway',
      'items': [
        {'id': 'cr-1', 'menuItemId': 'it-croissant', 'qty': 1},
      ],
    });
    expect((ord['items'] as List).first['status'], 'ready');

    // Override item to kitchen -> next order line starts pending & kitchen.
    await call('admin-1', Cmd.updateMenuItem, {
      'id': 'it-croissant',
      'prepStation': 'kitchen',
    });
    ord = await call('admin-1', Cmd.createOrder, {
      'id': 'ord-override',
      'orderType': 'takeaway',
      'items': [
        {'id': 'cr-2', 'menuItemId': 'it-croissant', 'qty': 1},
      ],
    });
    expect((ord['items'] as List).first['status'], 'pending');
    expect((ord['items'] as List).first['prepStation'], 'kitchen');

    // Invalid station rejected.
    var threw = false;
    try {
      await call('admin-1', Cmd.updateCategory, {
        'id': 'cat-bakery',
        'prepStation': 'outerspace',
      });
    } catch (e) {
      threw = e.toString().contains('invalid prep station');
    }
    expect(threw, isTrue);
    await call(
        'admin-1', Cmd.closeShift, {'shiftId': sh['id'], 'actualCash': 0});
  });

  test(
      'migrates a real v8 live database copy to v9 and backfills prep stations',
      () async {
    final livePath = 'build/windows/x64/runner/Debug/resturant_databse.sqlite';
    final liveFile = File(livePath);
    if (!liveFile.existsSync()) return; // skip when live build DB not present

    final tmpDir = Directory.systemTemp.createTempSync('puresip_mig_v9_');
    addTearDown(() {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });
    final copy = File('${tmpDir.path}/copy.sqlite');
    liveFile.copySync(copy.path);

    final migratedDb = AppDatabase.forTesting(NativeDatabase(copy));
    try {
      final ver =
          await migratedDb.customSelect('PRAGMA user_version').getSingle();
      expect(ver.data['user_version'], 9);

      final cats = await migratedDb.select(migratedDb.categories).get();
      final map = {for (final c in cats) c.id: c.prepStation};
      // Live v8 DB has base categories only; market/coffee/juice categories are
      // seeded afterwards. Validate whatever is present on the copied DB.
      expect(map['cat_drinks'], 'direct');
      expect(map['cat_food'] ?? 'kitchen', 'kitchen');
      if (map.containsKey('cat_market')) expect(map['cat_market'], 'direct');
      if (map.containsKey('cat_cigarettes')) {
        expect(map['cat_cigarettes'], 'direct');
      }
      if (map.containsKey('cat_coffee')) expect(map['cat_coffee'], 'drinks');
      if (map.containsKey('cat_juices')) expect(map['cat_juices'], 'drinks');
      for (final c in cats) {
        if (c.id == 'cat_drinks') expect(c.printerId, isNull);
      }

      // Existing rows have null handover fields without errors.
      final orders = await migratedDb.select(migratedDb.orders).get();
      for (final o in orders) {
        expect(o.claimedBy, isNull);
        expect(o.handedOverAt, isNull);
      }
    } finally {
      await migratedDb.close();
    }
  });
}
