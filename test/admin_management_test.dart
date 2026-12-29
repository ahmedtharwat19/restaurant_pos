import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos/core/auth/auth_service.dart';
import 'package:restaurant_pos/core/db/app_database.dart';
import 'package:restaurant_pos/core/network/host_server.dart';
import 'package:restaurant_pos/core/network/protocol.dart';

Future<void> _insertUser(
  AppDatabase db,
  AuthService auth,
  String id,
  String role,
) async {
  await db.into(db.users).insert(UsersCompanion.insert(
        id: id,
        name: id,
        role: role,
        pinHash: await auth.hashPin(id, '1234'),
        pinSalt: Value(id),
        updatedAt: DateTime.now(),
      ));
}

void main() {
  late AppDatabase db;
  late HostServer server;
  const adminId = 'mgr-1';

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final auth = AuthService(db);
    server = HostServer(db);
    await auth.bootstrap('مطعم الاختبار', adminId, 'المدير', '1234');
    await _insertUser(db, auth, 'waiter-1', 'waiter');
    await _insertUser(db, auth, 'cashier-1', 'cashier');
  });

  tearDown(() async {
    await server.stop();
    await db.close();
  });

  var seq = 0;
  Future<Map<String, dynamic>> call(
    String type,
    Map<String, dynamic> payload, {
    String userId = adminId,
  }) {
    seq++;
    return server.handleLocalCommand({
      'requestId': 'req-admin-mgmt-$seq',
      'userId': userId,
      'type': type,
      'payload': payload,
    });
  }

  test(
      'createTable & updateTable manage area/capacity and expose them in snapshot',
      () async {
    final created = await call(Cmd.createTable, {
      'id': 'tbl-9',
      'name': 'T09',
      'area': 'السطح',
      'capacity': 6,
    });
    expect(created['id'], 'tbl-9');
    expect(created['area'], 'السطح');
    expect(created['capacity'], 6);

    // Duplicate name (case-insensitive) is rejected.
    expect(
      () => call(Cmd.createTable, {'name': 't09'}),
      throwsStateError,
    );
    expect(
      () => call(Cmd.createTable, {'name': 'T10', 'capacity': 0}),
      throwsStateError,
    );

    var snap = await server.buildSnapshot();
    final row = (snap['tables'] as List)
        .cast<Map>()
        .firstWhere((t) => t['id'] == 'tbl-9');
    expect(row['area'], 'السطح');
    expect(row['capacity'], 6);

    // Explicit null area clears it; name & capacity update.
    final updated = await call(Cmd.updateTable, {
      'id': 'tbl-9',
      'name': 'Terrace 9',
      'area': null,
      'capacity': 8,
    });
    expect(updated['name'], 'Terrace 9');

    final tRow = await (db.select(db.diningTables)
          ..where((t) => t.id.equals('tbl-9')))
        .getSingle();
    expect(tRow.area, isNull);
    expect(tRow.capacity, 8);

    // Partial update without area key leaves area untouched.
    await call(Cmd.updateTable, {'id': 'tbl-9', 'area': 'جلسات خارجية'});
    await call(Cmd.updateTable, {'id': 'tbl-9', 'capacity': 10});
    final again = await (db.select(db.diningTables)
          ..where((t) => t.id.equals('tbl-9')))
        .getSingle();
    expect(again.area, 'جلسات خارجية');
    expect(again.capacity, 10);
  });

  test(
      'createMenuItem & updateMenuItem save image, barcode, cost, tax, category',
      () async {
    await call(Cmd.createCategory, {
      'id': 'cat-1',
      'name': 'مشروبات',
      'printerId': null,
    });
    await call(Cmd.createCategory, {'id': 'cat-2', 'name': 'حلويات'});

    const dataUri = 'data:image/png;base64,iVBORw0KGgo=';
    final created = await call(Cmd.createMenuItem, {
      'id': 'mi-1',
      'categoryId': 'cat-1',
      'name': 'عصير مانجو',
      'price': 5500,
      'cost': 2000,
      'taxRate': 1400,
      'barcode': '  6221001  ',
      'imageUrl': dataUri,
      'isAvailable': true,
    });
    expect(created['imageUrl'], dataUri);
    expect(created['barcode'], '6221001');
    expect(created['taxRate'], 1400);

    // Duplicate barcode rejected.
    expect(
      () => call(Cmd.createMenuItem, {
        'categoryId': 'cat-1',
        'name': 'نسخة',
        'price': 1000,
        'barcode': '6221001',
      }),
      throwsStateError,
    );

    // Category with printerId set & cleared via explicit key.
    await call(Cmd.updateCategory, {'id': 'cat-1', 'printerId': 'pr-x'});
    var snap = await server.buildSnapshot();
    var cat1 = (snap['categories'] as List)
        .cast<Map>()
        .firstWhere((c) => c['id'] == 'cat-1');
    expect(cat1['printerId'], 'pr-x');
    await call(Cmd.updateCategory, {'id': 'cat-1', 'printerId': null});
    snap = await server.buildSnapshot();
    cat1 = (snap['categories'] as List)
        .cast<Map>()
        .firstWhere((c) => c['id'] == 'cat-1');
    expect(cat1['printerId'], isNull);

    snap = await server.buildSnapshot();
    final mi = (snap['menuItems'] as List)
        .cast<Map>()
        .firstWhere((m) => m['id'] == 'mi-1');
    expect(mi['imageUrl'], dataUri);
    expect(mi['barcode'], '6221001');
    expect(mi['cost'], 2000);
    expect(mi['taxRate'], 1400);

    // Full edit: move category, clear barcode & image, change price/tax/cost.
    final upd = await call(Cmd.updateMenuItem, {
      'id': 'mi-1',
      'categoryId': 'cat-2',
      'name': 'تشيز كيك مانجو',
      'price': 7500,
      'cost': 3200,
      'taxRate': 1000,
      'barcode': null,
      'imageUrl': null,
      'isAvailable': false,
    });
    expect(upd['categoryId'], 'cat-2');
    expect(upd['barcode'], isNull);
    expect(upd['imageUrl'], isNull);
    expect(upd['taxRate'], 1000);

    final miRow = await (db.select(db.menuItems)
          ..where((t) => t.id.equals('mi-1')))
        .getSingle();
    expect(miRow.name, 'تشيز كيك مانجو');
    expect(miRow.price, 7500);
    expect(miRow.cost, 3200);
    expect(miRow.categoryId, 'cat-2');
    expect(miRow.barcode, isNull);
    expect(miRow.imageUrl, isNull);
    expect(miRow.isAvailable, false);

    expect(
      () => call(Cmd.updateMenuItem, {'id': 'mi-1', 'taxRate': 15000}),
      throwsStateError,
    );
    expect(
      () => call(Cmd.updateMenuItem, {'id': 'mi-1', 'categoryId': 'missing'}),
      throwsStateError,
    );
  });

  test('upsertPrinter + updateSettings appear in snapshot printers & settings',
      () async {
    final pr = await call(Cmd.upsertPrinter, {
      'name': 'طابعة كاشير رئيسية',
      'type': 'network',
      'address': '192.168.1.50:9100',
      'isActive': true,
    });
    final pid = pr['id'] as String;
    expect(pid, isNotEmpty);

    await call(Cmd.updateSettings, {
      'entries': [
        {'key': 'cashierPrinterId', 'valueJson': '"$pid"'},
        {'key': 'kitchenPrinterId', 'valueJson': '"$pid"'},
        {'key': 'restaurantName', 'valueJson': '"مطعم بيرسب"'},
        {'key': 'defaultTaxRate', 'valueJson': '1400'},
        {'key': 'servicePct', 'valueJson': '1200'},
        {'key': 'serviceTaxable', 'valueJson': 'false'},
      ],
    });

    final snap = await server.buildSnapshot();
    final printers = (snap['printers'] as List).cast<Map>();
    expect(
        printers
            .any((p) => p['id'] == pid && p['address'] == '192.168.1.50:9100'),
        isTrue);
    final settings = snap['settings'] as Map<String, dynamic>;
    expect(settings['cashierPrinterId'], pid);
    expect(settings['kitchenPrinterId'], pid);
    expect(settings['restaurantName'], 'مطعم بيرسب');
    expect(settings['defaultTaxRate'], 1400);
    expect(settings['servicePct'], 1200);
    expect(settings['serviceTaxable'], false);
    // License/demo internals must never leak through snapshot settings.
    expect(settings.containsKey('demo_used'), isFalse);
  });

  test(
      'testPrinter validates target without blocking on socket & RBAC enforced',
      () async {
    final pr = await call(Cmd.upsertPrinter, {
      'id': 'pr-test',
      'name': 'طابعة كاشير',
      'type': 'network',
      'address': '127.0.0.1:1',
      'isActive': true,
    });
    expect(pr['id'], 'pr-test');

    // Cashier can trigger a test print; returns quickly with printer info.
    final cashierTest = await server.handleLocalCommand({
      'requestId': 'req-cashier-login',
      'type': Cmd.login,
      'payload': {'identifier': 'cashier-1', 'pin': '1234'},
    });
    expect(cashierTest['id'], 'cashier-1');
    final tp =
        await call(Cmd.testPrinter, {'id': 'pr-test'}, userId: 'cashier-1');
    expect(tp['testPrinter'], isTrue);
    expect(tp['id'], 'pr-test');

    // Switch local binding to waiter -> forbidden on admin commands & payOrder.
    await server.handleLocalCommand({
      'requestId': 'req-waiter-login',
      'type': Cmd.login,
      'payload': {'identifier': 'waiter-1', 'pin': '1234'},
    });
    for (final entry in [
      (Cmd.createTable, {'name': 'TX'}),
      (Cmd.updateTable, {'id': 'pr-test', 'name': 'X'}),
      (Cmd.createMenuItem, {'categoryId': 'x', 'name': 'x', 'price': 1}),
      (Cmd.updateMenuItem, {'id': 'x', 'price': 1}),
      (Cmd.upsertPrinter, {'name': 'x', 'type': 'network'}),
      (
        Cmd.updateSettings,
        {
          'entries': [
            {'key': 'restaurantName', 'valueJson': '"x"'}
          ]
        }
      ),
      (Cmd.testPrinter, {'id': 'pr-test'}),
      (Cmd.payOrder, {'orderId': 'x', 'payments': []}),
      ('UNKNOWN_CMD_XYZ', <String, dynamic>{}),
    ]) {
      expect(
        () => call(entry.$1, entry.$2, userId: 'waiter-1'),
        throwsStateError,
        reason: 'waiter must be forbidden from ${entry.$1}',
      );
    }
  });
}
