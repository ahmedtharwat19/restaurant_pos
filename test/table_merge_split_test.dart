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

  Future<void> seedTablesAndOrder() async {
    // Create tables
    await server.handleLocalCommand({
      'requestId': 'req-t1',
      'userId': adminId,
      'type': Cmd.createTable,
      'payload': {'id': 'T10', 'name': 'طاولة 10', 'capacity': 4},
    });
    await server.handleLocalCommand({
      'requestId': 'req-t2',
      'userId': adminId,
      'type': Cmd.createTable,
      'payload': {'id': 'T11', 'name': 'طاولة 11', 'capacity': 4},
    });
    await server.handleLocalCommand({
      'requestId': 'req-t3',
      'userId': adminId,
      'type': Cmd.createTable,
      'payload': {'id': 'T12', 'name': 'طاولة 12', 'capacity': 4},
    });
    // Create category + menu item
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
    // Create order on table T10
    await server.handleLocalCommand({
      'requestId': 'req-order-1',
      'userId': adminId,
      'type': Cmd.createOrder,
      'payload': {
        'id': 'ord-merge-1',
        'orderType': 'dine_in',
        'tableId': 'T10',
        'items': [
          {'id': 'it-1', 'menuItemId': 'mi-burger', 'qty': 2},
        ],
      },
    });
  }

  test('moveTable moves order to another table', () async {
    await seedTablesAndOrder();
    // Set T10 occupied
    await server.handleLocalCommand({
      'requestId': 'req-t10-occ',
      'userId': adminId,
      'type': Cmd.setTableStatus,
      'payload': {'tableId': 'T10', 'status': 'occupied'},
    });

    final result = await server.handleLocalCommand({
      'requestId': 'req-move',
      'userId': adminId,
      'type': Cmd.moveTable,
      'payload': {
        'orderId': 'ord-merge-1',
        'fromTableId': 'T10',
        'toTableId': 'T11',
      },
    });
    expect(result['tableId'], 'T11');

    // Verify order moved
    final order = await (db.select(db.orders)
          ..where((t) => t.id.equals('ord-merge-1')))
        .getSingle();
    expect(order.tableId, 'T11');

    // Verify T10 available again, T11 occupied
    final t10 = await (db.select(db.diningTables)
          ..where((t) => t.id.equals('T10')))
        .getSingle();
    final t11 = await (db.select(db.diningTables)
          ..where((t) => t.id.equals('T11')))
        .getSingle();
    expect(t10.status, 'available');
    expect(t11.status, 'occupied');
  });

  test('moveTable rejects invalid target table', () async {
    await seedTablesAndOrder();
    expect(
      () => server.handleLocalCommand({
        'requestId': 'req-move-bad',
        'userId': adminId,
        'type': Cmd.moveTable,
        'payload': {
          'orderId': 'ord-merge-1',
          'fromTableId': 'T10',
          'toTableId': 'T99',
        },
      }),
      throwsStateError,
    );
  });

  test('mergeTables combines orders from multiple tables', () async {
    await seedTablesAndOrder();
    // Set tables occupied
    await server.handleLocalCommand({
      'requestId': 'req-t10-occ',
      'userId': adminId,
      'type': Cmd.setTableStatus,
      'payload': {'tableId': 'T10', 'status': 'occupied'},
    });
    await server.handleLocalCommand({
      'requestId': 'req-t11-occ',
      'userId': adminId,
      'type': Cmd.setTableStatus,
      'payload': {'tableId': 'T11', 'status': 'occupied'},
    });

    // Create second order on T11
    await server.handleLocalCommand({
      'requestId': 'req-order-2',
      'userId': adminId,
      'type': Cmd.createOrder,
      'payload': {
        'id': 'ord-merge-2',
        'orderType': 'dine_in',
        'tableId': 'T11',
        'items': [
          {'id': 'it-2', 'menuItemId': 'mi-burger', 'qty': 1},
        ],
      },
    });

    final result = await server.handleLocalCommand({
      'requestId': 'req-merge',
      'userId': adminId,
      'type': Cmd.mergeTables,
      'payload': {'tableIds': ['T10', 'T11']},
    });
    expect(result['id'], 'T10');
    expect(result['mergedOrderIds'], contains('ord-merge-2'));

    // Verify both orders now on T10
    final o1 = await (db.select(db.orders)
          ..where((t) => t.id.equals('ord-merge-1')))
        .getSingle();
    final o2 = await (db.select(db.orders)
          ..where((t) => t.id.equals('ord-merge-2')))
        .getSingle();
    expect(o1.tableId, 'T10');
    expect(o2.tableId, 'T10');

    // Verify T11 available again
    final t11 = await (db.select(db.diningTables)
          ..where((t) => t.id.equals('T11')))
        .getSingle();
    expect(t11.status, 'available');
  });

  test('mergeTables rejects fewer than 2 tables', () async {
    await seedTablesAndOrder();
    expect(
      () => server.handleLocalCommand({
        'requestId': 'req-merge-bad',
        'userId': adminId,
        'type': Cmd.mergeTables,
        'payload': {'tableIds': ['T10']},
      }),
      throwsStateError,
    );
  });

  test('splitOrder moves selected items to new order', () async {
    await seedTablesAndOrder();
    await server.handleLocalCommand({
      'requestId': 'req-t10-occ',
      'userId': adminId,
      'type': Cmd.setTableStatus,
      'payload': {'tableId': 'T10', 'status': 'occupied'},
    });
    // Order with 2 items on T10
    await server.handleLocalCommand({
      'requestId': 'req-order-split',
      'userId': adminId,
      'type': Cmd.createOrder,
      'payload': {
        'id': 'ord-split-1',
        'orderType': 'dine_in',
        'tableId': 'T10',
        'items': [
          {'id': 'it-split-1', 'menuItemId': 'mi-burger', 'qty': 2},
          {'id': 'it-split-2', 'menuItemId': 'mi-burger', 'qty': 1},
        ],
      },
    });

    final result = await server.handleLocalCommand({
      'requestId': 'req-split',
      'userId': adminId,
      'type': Cmd.splitOrder,
      'payload': {
        'orderId': 'ord-split-1',
        'newTableId': 'T11',
        'itemIds': ['it-split-2'],
      },
    });
    expect(result['movedItemIds'], contains('it-split-2'));

    // Verify new order exists on T11
    final newOrder = await (db.select(db.orders)
          ..where((t) => t.id.equals(result['id'])))
        .getSingle();
    expect(newOrder.tableId, 'T11');
    expect(newOrder.status, 'open');

    // Verify moved item is now on new order
    final movedItem = await (db.select(db.orderItems)
          ..where((t) => t.id.equals('it-split-2')))
        .getSingle();
    expect(movedItem.orderId, newOrder.id);

    // Verify T11 occupied
    final t11 = await (db.select(db.diningTables)
          ..where((t) => t.id.equals('T11')))
        .getSingle();
    expect(t11.status, 'occupied');
  });

  test('splitOrder rejects missing items', () async {
    await seedTablesAndOrder();
    expect(
      () => server.handleLocalCommand({
        'requestId': 'req-split-bad',
        'userId': adminId,
        'type': Cmd.splitOrder,
        'payload': {
          'orderId': 'ord-merge-1',
          'newTableId': 'T11',
          'itemIds': [],
        },
      }),
      throwsStateError,
    );
  });
}
