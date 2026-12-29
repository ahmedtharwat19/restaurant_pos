class SnapshotData {
  SnapshotData(
      {this.tables = const [],
      this.menuItems = const [],
      this.categories = const [],
      this.modifierGroups = const [],
      this.modifierOptions = const [],
      this.menuItemModifierGroups = const [],
      this.openOrders = const [],
      this.paidOrders = const [],
      this.payments = const [],
      this.refunds = const [],
      this.expenses = const [],
      this.printers = const [],
      this.settings = const {},
      this.openShift});
  final List<Map<String, dynamic>> tables,
      menuItems,
      categories,
      modifierGroups,
      modifierOptions,
      menuItemModifierGroups,
      openOrders,
      paidOrders,
      payments,
      refunds,
      expenses,
      printers;
  final Map<String, dynamic> settings;
  final Map<String, dynamic>? openShift;

  static List<Map<String, dynamic>> _list(dynamic v) =>
      [for (final e in (v as List? ?? [])) Map<String, dynamic>.from(e as Map)];

  static SnapshotData fromJson(Map<String, dynamic> m) => SnapshotData(
        tables: _list(m['tables']),
        menuItems: _list(m['menuItems']),
        categories: _list(m['categories']),
        modifierGroups: _list(m['modifierGroups']),
        modifierOptions: _list(m['modifierOptions']),
        menuItemModifierGroups: _list(m['menuItemModifierGroups']),
        openOrders: _list(m['openOrders']),
        paidOrders: _list(m['paidOrders']),
        payments: _list(m['payments']),
        refunds: _list(m['refunds']),
        expenses: _list(m['expenses']),
        printers: _list(m['printers']),
        settings: m['settings'] is Map
            ? Map<String, dynamic>.from(m['settings'] as Map)
            : const {},
        openShift: m['openShift'] is Map
            ? Map<String, dynamic>.from(m['openShift'] as Map)
            : null,
      );
}
