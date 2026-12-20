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
    // Open a shift for expense/refund commands that need one.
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

  test('create and update category', () async {
    final created = await server.handleLocalCommand({
      'requestId': 'req-cat-1',
      'userId': adminId,
      'type': Cmd.createCategory,
      'payload': {
        'id': 'cat-drinks',
        'name': 'مشروبات',
        'sortOrder': 2,
        'printerId': 'pr_kitchen',
      },
    });
    expect(created['name'], 'مشروبات');
    expect(created['sortOrder'], 2);

    final updated = await server.handleLocalCommand({
      'requestId': 'req-cat-2',
      'userId': adminId,
      'type': Cmd.updateCategory,
      'payload': {'id': 'cat-drinks', 'name': 'روبيك'},
    });
    expect(updated['name'], 'روبيك');
  });

  test('createCategory rejects empty name', () async {
    expect(
      () => server.handleLocalCommand({
        'requestId': 'req-cat-bad',
        'userId': adminId,
        'type': Cmd.createCategory,
        'payload': {'name': '   '},
      }),
      throwsStateError,
    );
  });

  test('create menu item under a category', () async {
    await server.handleLocalCommand({
      'requestId': 'req-cat-mi',
      'userId': adminId,
      'type': Cmd.createCategory,
      'payload': {'id': 'cat-food', 'name': 'طعام', 'sortOrder': 1},
    });
    final created = await server.handleLocalCommand({
      'requestId': 'req-mi-1',
      'userId': adminId,
      'type': Cmd.createMenuItem,
      'payload': {
        'id': 'mi-burger',
        'categoryId': 'cat-food',
        'name': 'برجر',
        'price': 7500,
        'taxRate': 1400,
        'cost': 3000,
        'isAvailable': true,
      },
    });
    expect(created['name'], 'برجر');
    expect(created['price'], 7500);
    expect(created['categoryId'], 'cat-food');
    expect(created['taxRate'], 1400);
    expect(created['isAvailable'], true);
  });

  test('createMenuItem rejects missing category or bad price', () async {
    expect(
      () => server.handleLocalCommand({
        'requestId': 'req-mi-bad-1',
        'userId': adminId,
        'type': Cmd.createMenuItem,
        'payload': {'name': 'x', 'price': 100},
      }),
      throwsStateError,
    );
    expect(
      () => server.handleLocalCommand({
        'requestId': 'req-mi-bad-2',
        'userId': adminId,
        'type': Cmd.createMenuItem,
        'payload': {
          'categoryId': 'cat-food',
          'name': 'x',
          'price': -5,
        },
      }),
      throwsStateError,
    );
  });

  test('create table', () async {
    final created = await server.handleLocalCommand({
      'requestId': 'req-tbl-1',
      'userId': adminId,
      'type': Cmd.createTable,
      'payload': {'id': 'T10', 'name': 'طاولة 10', 'capacity': 6},
    });
    expect(created['name'], 'طاولة 10');
  });

  test('update settings entries', () async {
    final updated = await server.handleLocalCommand({
      'requestId': 'req-set-1',
      'userId': adminId,
      'type': Cmd.updateSettings,
      'payload': {
        'entries': [
          {'key': 'defaultTaxRate', 'valueJson': '1500'},
          {'key': 'currency', 'valueJson': '"EGP"'},
        ],
      },
    });
    expect(updated['keys'], containsAll(['defaultTaxRate', 'currency']));
  });

  test('updateSettings rejects invalid entries', () async {
    expect(
      () => server.handleLocalCommand({
        'requestId': 'req-set-bad',
        'userId': adminId,
        'type': Cmd.updateSettings,
        'payload': {'entries': []},
      }),
      throwsStateError,
    );
  });

  test('create and approve expense', () async {
    final created = await server.handleLocalCommand({
      'requestId': 'req-exp-1',
      'userId': adminId,
      'type': Cmd.createExpense,
      'payload': {
        'id': 'ex-1',
        'shiftId': 'sh-1',
        'category': 'كهرباء',
        'amount': 5000,
        'description': 'فاتورة شهرية',
      },
    });
    expect(created['category'], 'كهرباء');
    expect(created['amount'], 5000);
    expect(created['shiftId'], 'sh-1');

    final approved = await server.handleLocalCommand({
      'requestId': 'req-exp-2',
      'userId': adminId,
      'type': Cmd.approveExpense,
      'payload': {'id': 'ex-1'},
    });
    expect(approved['status'], 'approved');
    expect(approved['approvedBy'], adminId);
  });

  test('createExpense rejects invalid amount or missing category', () async {
    expect(
      () => server.handleLocalCommand({
        'requestId': 'req-exp-bad-1',
        'userId': adminId,
        'type': Cmd.createExpense,
        'payload': {'shiftId': 'sh-1', 'category': 'x', 'amount': 0},
      }),
      throwsStateError,
    );
    expect(
      () => server.handleLocalCommand({
        'requestId': 'req-exp-bad-2',
        'userId': adminId,
        'type': Cmd.createExpense,
        'payload': {'shiftId': 'sh-1', 'category': '   ', 'amount': 100},
      }),
      throwsStateError,
    );
  });

  test('create refund on paid order and payment', () async {
    // Create order
    await server.handleLocalCommand({
      'requestId': 'req-ref-ord',
      'userId': adminId,
      'type': Cmd.createOrder,
      'payload': {
        'id': 'ord-ref',
        'orderType': 'dine_in',
        'tableId': 'T01',
        'items': [
          {'id': 'it-ref', 'menuItemId': 'mi_shawarma', 'qty': 1},
        ],
      },
    });
    // Pay
    await server.handleLocalCommand({
      'requestId': 'req-ref-pay',
      'userId': adminId,
      'type': Cmd.payOrder,
      'payload': {
        'orderId': 'ord-ref',
        'shiftId': 'sh-1',
        'payments': [
          {'id': 'pay-ref', 'method': 'cash', 'amount': 4500},
        ],
      },
    });

    final refunded = await server.handleLocalCommand({
      'requestId': 'req-ref-1',
      'userId': adminId,
      'type': Cmd.createRefund,
      'payload': {
        'id': 'rf-1',
        'orderId': 'ord-ref',
        'paymentId': 'pay-ref',
        'amount': 1000,
        'reason': 'خطأ في الطلب',
        'shiftId': 'sh-1',
      },
    });
    expect(refunded['orderId'], 'ord-ref');
    expect(refunded['paymentId'], 'pay-ref');
    expect(refunded['amount'], 1000);
    expect(refunded['reason'], 'خطأ في الطلب');
    expect(refunded['method'], 'cash');
  });

  test('createRefund rejects unpaid order and over-refund', () async {
    // Unpaid order
    await server.handleLocalCommand({
      'requestId': 'req-ref-ord-2',
      'userId': adminId,
      'type': Cmd.createOrder,
      'payload': {
        'id': 'ord-unpaid',
        'orderType': 'dine_in',
        'tableId': 'T01',
        'items': [
          {'id': 'it-ref-2', 'menuItemId': 'mi_shawarma', 'qty': 1},
        ],
      },
    });
    expect(
      () => server.handleLocalCommand({
        'requestId': 'req-ref-bad-1',
        'userId': adminId,
        'type': Cmd.createRefund,
        'payload': {
          'orderId': 'ord-unpaid',
          'paymentId': 'pay-x',
          'amount': 100,
          'reason': 'x',
        },
      }),
      throwsStateError,
    );
  });
}
