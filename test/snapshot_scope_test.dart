import 'package:flutter_test/flutter_test.dart';

import 'package:restaurant_pos/core/network/snapshot_scope.dart';

void main() {
  final snapshot = {
    'tables': [],
    'menuItems': [],
    'openOrders': [],
    'paidOrders': [],
    'payments': [{'id': 'p1', 'amount': 1000}],
    'refunds': [{'id': 'r1', 'amount': 100}],
    'expenses': [{'id': 'e1', 'amount': 200}],
  };

  test('waiter and chef get no financial snapshot data', () {
    for (final role in ['waiter', 'chef', 'kds', null]) {
      final scoped = scopeSnapshot(Map.from(snapshot), role);
      expect(scoped['payments'], isEmpty);
      expect(scoped['refunds'], isEmpty);
      expect(scoped['expenses'], isEmpty);
    }
  });

  test('cashier gets payments only', () {
    final scoped = scopeSnapshot(Map.from(snapshot), 'cashier');
    expect(scoped['payments'], hasLength(1));
    expect(scoped['refunds'], isEmpty);
    expect(scoped['expenses'], isEmpty);
  });

  test('manager and accountant get full financial snapshot', () {
    for (final role in ['manager', 'accountant']) {
      final scoped = scopeSnapshot(Map.from(snapshot), role);
      expect(scoped['payments'], hasLength(1));
      expect(scoped['refunds'], hasLength(1));
      expect(scoped['expenses'], hasLength(1));
    }
  });
}
