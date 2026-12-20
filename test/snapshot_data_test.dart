import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos/core/network/snapshot_data.dart';

void main() {
  test('fromJson parses all lists', () {
    final data = SnapshotData.fromJson({
      'tables': [{'id': 'T01', 'name': 'طاولة 1'}],
      'menuItems': [{'id': 'mi_1', 'name': 'شاورما'}],
      'openOrders': [{'id': 'ord-1', 'status': 'open'}],
      'paidOrders': [{'id': 'ord-2', 'status': 'paid'}],
      'payments': [{'orderId': 'ord-2', 'amount': 5700}],
      'refunds': [{'id': 'rf-1', 'amount': 100}],
      'expenses': [{'id': 'ex-1', 'amount': 500}],
    });

    expect(data.tables, [{'id': 'T01', 'name': 'طاولة 1'}]);
    expect(data.menuItems, [{'id': 'mi_1', 'name': 'شاورما'}]);
    expect(data.openOrders, [{'id': 'ord-1', 'status': 'open'}]);
    expect(data.paidOrders, [{'id': 'ord-2', 'status': 'paid'}]);
    expect(data.payments, [{'orderId': 'ord-2', 'amount': 5700}]);
    expect(data.refunds, [{'id': 'rf-1', 'amount': 100}]);
    expect(data.expenses, [{'id': 'ex-1', 'amount': 500}]);
  });

  test('fromJson handles missing/ null lists gracefully', () {
    final data = SnapshotData.fromJson({});
    expect(data.tables, isEmpty);
    expect(data.menuItems, isEmpty);
    expect(data.openOrders, isEmpty);
    expect(data.paidOrders, isEmpty);
    expect(data.payments, isEmpty);
    expect(data.refunds, isEmpty);
    expect(data.expenses, isEmpty);
  });

  test('fromJson coerce each element to Map<String, dynamic>', () {
    final data = SnapshotData.fromJson({
      'tables': [
        {'id': 'T01'},
        {'id': 'T02'},
      ],
    });
    expect(data.tables.length, 2);
    expect(data.tables[0]['id'], 'T01');
    expect(data.tables[1]['id'], 'T02');
  });
}
