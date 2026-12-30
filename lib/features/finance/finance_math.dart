import '../../core/db/app_database.dart';

/// Cash handed back to customers (overpayment on cash payments), in piasters.
/// Only the cash portion of an order's excess payment counts as change.
int cashChangeFor(
  List<Payment> pays,
  List<Order> orders,
  List<Payment> allPays,
) {
  final ordersById = {for (final o in orders) o.id: o};
  var change = 0;
  for (final o in ordersById.values) {
    final paid = allPays
        .where((p) => p.orderId == o.id)
        .fold<int>(0, (a, p) => a + p.amount);
    final excess = paid - o.total;
    if (excess <= 0) continue;
    final cashInRange = pays
        .where((p) => p.orderId == o.id && p.method == 'cash')
        .fold<int>(0, (a, p) => a + p.amount);
    change += excess < cashInRange ? excess : cashInRange;
  }
  return change;
}

/// Sales per payment method with customer change removed from cash.
Map<String, int> salesByMethod(List<Payment> pays, int cashChange) {
  var remaining = cashChange;
  final byMethod = <String, int>{};
  for (final p in pays) {
    var amt = p.amount;
    if (p.method == 'cash' && remaining > 0) {
      final take = amt < remaining ? amt : remaining;
      amt -= take;
      remaining -= take;
    }
    byMethod[p.method] = (byMethod[p.method] ?? 0) + amt;
  }
  return byMethod;
}

/// Net cash movement: withdrawals reduce drawer cash, deposits increase it.
int netCashDrops(List<CashDrop> drops) => drops.fold<int>(
    0, (a, d) => a + (d.type == 'pickup' ? -d.amount : d.amount));
