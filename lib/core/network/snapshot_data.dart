class SnapshotData {
  SnapshotData({this.tables = const [], this.menuItems = const [],
    this.openOrders = const [], this.paidOrders = const [],
    this.payments = const [], this.refunds = const [], this.expenses = const []});
  final List<Map<String, dynamic>> tables, menuItems, openOrders, paidOrders,
      payments, refunds, expenses;

  static List<Map<String, dynamic>> _list(dynamic v) =>
      [for (final e in (v as List? ?? [])) Map<String, dynamic>.from(e as Map)];

  static SnapshotData fromJson(Map<String, dynamic> m) => SnapshotData(
        tables: _list(m['tables']), menuItems: _list(m['menuItems']),
        openOrders: _list(m['openOrders']), paidOrders: _list(m['paidOrders']),
        payments: _list(m['payments']), refunds: _list(m['refunds']),
        expenses: _list(m['expenses']),
      );
}