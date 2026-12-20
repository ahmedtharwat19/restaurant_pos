import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../bootstrap.dart';
import '../../core/utils/money.dart';
import '../../core/widgets/app_brand.dart';

/// Financial overview: sales, refunds, expenses, cash drops and shift totals.
class FinanceScreen extends ConsumerStatefulWidget {
  const FinanceScreen({super.key});

  @override
  ConsumerState<FinanceScreen> createState() => _FinanceScreenState();
}

class _FinanceScreenState extends ConsumerState<FinanceScreen> {
  int _rangeDays = 1; // 1 = today, 7, 30, 0 = all
  bool _loading = true;
  int _sales = 0;
  int _orders = 0;
  int _refunds = 0;
  int _expenses = 0;
  int _drops = 0;
  final Map<String, int> _byMethod = {};
  List<Refund> _refundRows = [];
  List<Expense> _expenseRows = [];
  List<CashDrop> _dropRows = [];
  // deeper reports
  List<Map<String, dynamic>> _topItems = [];
  int _avgTicket = 0;
  int _totalTax = 0;
  List<Map<String, dynamic>> _salesByTable = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  DateTime get _from {
    final now = DateTime.now();
    if (_rangeDays == 0) return DateTime(2000);
    final start = DateTime(now.year, now.month, now.day);
    return start.subtract(Duration(days: _rangeDays - 1));
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final db = ref.read(databaseProvider);
    final from = _from;
    final pays = await (db.select(db.payments)
          ..where((t) => t.createdAt.isBiggerOrEqualValue(from)))
        .get();
    final refs = await (db.select(db.refunds)
          ..where((t) => t.createdAt.isBiggerOrEqualValue(from))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .get();
    final exps = await (db.select(db.expenses)
          ..where((t) => t.createdAt.isBiggerOrEqualValue(from))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .get();
    final drops = await (db.select(db.cashDrops)
          ..where((t) => t.createdAt.isBiggerOrEqualValue(from))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .get();
    final orderIds = pays.map((p) => p.orderId).toSet();
    final byMethod = <String, int>{};
    for (final p in pays) {
      byMethod[p.method] = (byMethod[p.method] ?? 0) + p.amount;
    }
    // --- deeper reports ---
    // paid orders in range for tax, avg ticket, sales by table, item profit
    final paidOrders = await (db.select(db.orders)
          ..where((t) => t.createdAt.isBiggerOrEqualValue(from))
          ..where((t) => t.status.equals('paid'))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .get();
    final totalTax = paidOrders.fold<int>(0, (a, o) => a + o.tax);
    final avgTicket = paidOrders.isEmpty ? 0 : paidOrders.fold<int>(0, (a, o) => a + o.total) ~/ paidOrders.length;
    // sales by table
    final salesByTable = <String, int>{};
    for (final o in paidOrders) {
      if (o.tableId != null && o.tableId!.isNotEmpty) {
        salesByTable[o.tableId!] = (salesByTable[o.tableId!] ?? 0) + o.total;
      }
    }
    // table names
    final tableRows = await (db.select(db.diningTables)).get();
    final tableNames = {for (final t in tableRows) t.id: t.name};
    final salesByTableList = salesByTable.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    // item profitability
    final paidOrderIdSet = paidOrders.map((o) => o.id).toSet();
    final orderItems = await (db.select(db.orderItems)
          ..where((t) => t.orderId.isIn([...paidOrderIdSet]))
          ..where((t) => t.status.equals('served') | t.status.equals('ready') | t.status.equals('cooking') | t.status.equals('pending')))
        .get();
    // menu item costs
    final menuItemIds = orderItems.map((i) => i.menuItemId).toSet();
    final menuItems = await (db.select(db.menuItems)
          ..where((t) => t.id.isIn([...menuItemIds])))
        .get();
    final menuCost = {for (final m in menuItems) m.id: m.cost};
    final itemStats = <String, Map<String, dynamic>>{};
    for (final it in orderItems) {
      final cost = menuCost[it.menuItemId] ?? 0;
      final entry = itemStats.putIfAbsent(it.menuItemId, () => {
        'menuItemId': it.menuItemId,
        'name': it.nameSnapshot,
        'qty': 0,
        'revenue': 0,
        'cost': 0,
        'profit': 0,
      });
      entry['qty'] = (entry['qty'] as int) + it.qty;
      entry['revenue'] = (entry['revenue'] as int) + it.priceSnapshot * it.qty;
      entry['cost'] = (entry['cost'] as int) + cost * it.qty;
      entry['profit'] = (entry['revenue'] as int) - (entry['cost'] as int);
    }
    final topItems = itemStats.values.toList()
      ..sort((a, b) => (b['profit'] as int).compareTo(a['profit'] as int));
    final topItemsLimited = topItems.take(10).toList();
    if (mounted) {
      setState(() {
        _sales = pays.fold(0, (a, p) => a + p.amount);
        _orders = orderIds.length;
        _refunds = refs.fold(0, (a, r) => a + r.amount);
        _expenses = exps.fold(0, (a, e) => a + e.amount);
        _drops = drops.fold(0, (a, d) => a + d.amount);
        _byMethod
          ..clear()
          ..addAll(byMethod);
        _refundRows = refs;
        _expenseRows = exps;
        _dropRows = drops;
        // deeper reports
        _topItems = topItemsLimited;
        _avgTicket = avgTicket;
        _totalTax = totalTax;
        _salesByTable = salesByTableList.map((e) {
          return {
            'tableId': e.key,
            'tableName': tableNames[e.key] ?? e.key,
            'amount': e.value,
          };
        }).toList();
        _loading = false;
      });
    }
  }

  Future<String?> _currentShiftId(AppDatabase db, String userId) async {
    final rows =
        await (db.select(db.shifts)
              ..where((t) => t.cashierId.equals(userId) & t.closedAt.isNull())
              ..orderBy([(t) => OrderingTerm.desc(t.openedAt)])).get();
    return rows.isEmpty ? null : rows.first.id;
  }

  Future<void> _addExpense() async {
    final db = ref.read(databaseProvider);
    final userId = ref.read(currentUserIdProvider);
    if (userId == null) {
      _snack('سجل دخول أولًا');
      return;
    }
    final shiftId = await _currentShiftId(db, userId);
    if (shiftId == null) {
      _snack('افتح وردية أولاً لتسجيل المصروفات');
      return;
    }
    if (!mounted) return;
    final catCtrl = TextEditingController(text: 'مصروف عام');
    final amountCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إضافة مصروف'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                  controller: catCtrl,
                  decoration: const InputDecoration(
                      labelText: 'البند',
                      prefixIcon: Icon(Icons.category_outlined))),
              const SizedBox(height: 10),
              TextField(
                  controller: amountCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'المبلغ (بالقرش)',
                      helperText: 'مثال: 5000 = 50.00 ج.م')),
              const SizedBox(height: 10),
              TextField(
                  controller: descCtrl,
                  decoration:
                      const InputDecoration(labelText: 'ملاحظة (اختياري)')),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('حفظ')),
        ],
      ),
    );
    if (ok != true) return;
    final amount = int.tryParse(amountCtrl.text.trim());
    if (amount == null || amount <= 0) {
      _snack('أدخل مبلغًا صحيحًا');
      return;
    }
    await db.into(db.expenses).insert(ExpensesCompanion.insert(
          id: const Uuid().v4(),
          shiftId: shiftId,
          category:
              catCtrl.text.trim().isEmpty ? 'مصروف عام' : catCtrl.text.trim(),
          amount: amount,
          description: descCtrl.text.trim(),
          recordedBy: ref.read(currentUserIdProvider) ?? 'unknown',
          createdAt: DateTime.now(),
        ));
    _snack('تم تسجيل المصروف');
    await _load();
  }

  Future<void> _addCashDrop() async {
    final db = ref.read(databaseProvider);
    final userId = ref.read(currentUserIdProvider);
    if (userId == null) {
      _snack('سجل دخول أولًا');
      return;
    }
    final shiftId = await _currentShiftId(db, userId);
    if (shiftId == null) {
      _snack('افتح وردية أولاً لتسجيل حركة النقد');
      return;
    }
    if (!mounted) return;
    final typeCtrl = TextEditingController(text: 'سحب من الدرج');
    final amountCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حركة نقدية'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                  controller: typeCtrl,
                  decoration: const InputDecoration(labelText: 'النوع')),
              const SizedBox(height: 10),
              TextField(
                  controller: amountCtrl,
                  keyboardType: TextInputType.number,
                  decoration:
                      const InputDecoration(labelText: 'المبلغ (بالقرش)')),
              const SizedBox(height: 10),
              TextField(
                  controller: reasonCtrl,
                  decoration: const InputDecoration(labelText: 'السبب')),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('حفظ')),
        ],
      ),
    );
    if (ok != true) return;
    final amount = int.tryParse(amountCtrl.text.trim());
    if (amount == null || amount <= 0) {
      _snack('أدخل مبلغًا صحيحًا');
      return;
    }
    await db.into(db.cashDrops).insert(CashDropsCompanion.insert(
          id: const Uuid().v4(),
          shiftId: shiftId,
          type: typeCtrl.text.trim().isEmpty ? 'drop' : typeCtrl.text.trim(),
          amount: amount,
          reason: reasonCtrl.text.trim(),
          userId: ref.read(currentUserIdProvider) ?? 'unknown',
          createdAt: DateTime.now(),
        ));
    _snack('تم تسجيل الحركة');
    await _load();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final net = _sales - _refunds - _expenses;
    return Scaffold(
      appBar: AppBar(
        title: const Text('المالية والتقارير'),
        actions: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: DropdownButton<int>(
              value: _rangeDays,
              onChanged: (v) {
                if (v == null) return;
                setState(() => _rangeDays = v);
                _load();
              },
              items: const [
                DropdownMenuItem(value: 1, child: Text('اليوم')),
                DropdownMenuItem(value: 7, child: Text('آخر 7 أيام')),
                DropdownMenuItem(value: 30, child: Text('آخر 30 يوم')),
                DropdownMenuItem(value: 0, child: Text('كل الفترات')),
              ],
            ),
          ),
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                LayoutBuilder(builder: (context, c) {
                  final cross =
                      c.maxWidth > 1000 ? 4 : (c.maxWidth > 600 ? 2 : 1);
                  return GridView.count(
                    crossAxisCount: cross,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 1.7,
                    children: [
                      _KpiCard(
                          title: 'المبيعات',
                          value: Money.format(_sales),
                          sub: '$_orders طلب',
                          icon: Icons.point_of_sale,
                          color: const Color(0xFF1F4E5F)),
                      _KpiCard(
                          title: 'مرتجعات',
                          value: Money.format(_refunds),
                          sub: '${_refundRows.length} عملية',
                          icon: Icons.undo_outlined,
                          color: const Color(0xFFB3261E)),
                      _KpiCard(
                          title: 'مصروفات',
                          value: Money.format(_expenses),
                          sub: '${_expenseRows.length} عملية',
                          icon: Icons.receipt_long_outlined,
                          color: const Color(0xFFB26A00)),
                      _KpiCard(
                          title: 'الصافي',
                          value: Money.format(net),
                          sub: 'بعد المرتجعات والمصروفات',
                          icon: Icons.account_balance_wallet_outlined,
                          color: const Color(0xFF2E7D5B)),
                    ],
                  );
                }),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                        child: FilledButton.tonalIcon(
                            onPressed: _addExpense,
                            icon: const Icon(Icons.add),
                            label: const Text('مصروف'))),
                    const SizedBox(width: 10),
                    Expanded(
                        child: FilledButton.tonalIcon(
                            onPressed: _addCashDrop,
                            icon: const Icon(Icons.money_off_csred_outlined),
                            label: const Text('حركة نقد'))),
                  ],
                ),
                const SizedBox(height: 16),
                Text('المبيعات حسب طريقة الدفع',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Card(
                  child: _byMethod.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(20),
                          child: Text('لا توجد بيانات للفترة المحددة'))
                      : Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            children: [
                              for (final e in _byMethod.entries)
                                Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 6),
                                  child: Row(
                                    children: [
                                      Icon(_methodIcon(e.key),
                                          size: 18, color: AppBrand.primary),
                                      const SizedBox(width: 8),
                                      Expanded(child: Text(_methodAr(e.key))),
                                      Text('${Money.format(e.value)} ج.م',
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w700)),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                ),
                const SizedBox(height: 16),
                Text('آخر المرتجعات',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Card(
                  child: _refundRows.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(20),
                          child: Text('لا توجد مرتجعات'))
                      : Column(
                          children: [
                            for (final r in _refundRows.take(10))
                              ListTile(
                                leading: const Icon(Icons.undo_outlined,
                                    color: Color(0xFFB3261E)),
                                title: Text(
                                    '${Money.format(r.amount)} ج.م • ${_methodAr(r.method)}'),
                                subtitle:
                                    Text('${r.reason} • ${_fmt(r.createdAt)}'),
                              ),
                          ],
                        ),
                ),
                const SizedBox(height: 16),
                Text('آخر المصروفات',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Card(
                  child: _expenseRows.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(20),
                          child: Text('لا توجد مصروفات'))
                      : Column(
                          children: [
                            for (final e in _expenseRows.take(10))
                              ListTile(
                                leading: const Icon(Icons.receipt_long_outlined,
                                    color: Color(0xFFB26A00)),
                                title: Text(
                                    '${Money.format(e.amount)} ج.م • ${e.category}'),
                                subtitle: Text(
                                    '${e.description} • ${_fmt(e.createdAt)}'),
                              ),
                          ],
                        ),
                ),
                const SizedBox(height: 16),
                Text('حركات النقد (${Money.format(_drops)} ج.م)',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Card(
                  child: _dropRows.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(20),
                          child: Text('لا توجد حركات نقدية'))
                      : Column(
                          children: [
                            for (final d in _dropRows.take(10))
                              ListTile(
                                leading:
                                    const Icon(Icons.money_off_csred_outlined),
                                title: Text(
                                    '${Money.format(d.amount)} ج.م • ${d.type}'),
                                subtitle:
                                    Text('${d.reason} • ${_fmt(d.createdAt)}'),
                              ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 16),
                // ---------- deeper reports ----------
                Text('تقارير متقدمة',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                LayoutBuilder(builder: (context, c) {
                  final cross = c.maxWidth > 1000 ? 3 : (c.maxWidth > 600 ? 2 : 1);
                  return GridView.count(
                    crossAxisCount: cross,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 1.6,
                    children: [
                      _KpiCard(
                          title: 'متوسط التذكرة',
                          value: Money.format(_avgTicket),
                          sub: '${_orders > 0 ? _orders : 0} طلب',
                          icon: Icons.attach_money,
                          color: const Color(0xFF1F4E5F)),
                      _KpiCard(
                          title: 'الضريبة المحصلة',
                          value: Money.format(_totalTax),
                          sub: 'على المبيعات المدفوعة',
                          icon: Icons.receipt_outlined,
                          color: const Color(0xFFB26A00)),
                      _KpiCard(
                          title: 'ربح الأصناف (الأعلى)',
                          value: Money.format(_topItems.isEmpty ? 0 : _topItems.fold(0, (a, e) => a + (e['profit'] as int))),
                          sub: '${_topItems.length} صنف',
                          icon: Icons.trending_up,
                          color: const Color(0xFF2E7D5B)),
                    ],
                  );
                }),
                const SizedBox(height: 16),
                if (_topItems.isNotEmpty) ...[
                  Text('الأكثر ربحية',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        for (final it in _topItems.take(8))
                          ListTile(
                            leading: CircleAvatar(
                              radius: 14,
                              backgroundColor: const Color(0xFFEAF2F5),
                              child: Text('${it['qty']}',
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF1F4E5F))),
                            ),
                            title: Text('${it['name']}'),
                            subtitle: Text(
                                'إيراد ${Money.format(it['revenue'] as int)} • تكلفة ${Money.format(it['cost'] as int)}'),
                            trailing: Text(
                                Money.format(it['profit'] as int),
                                style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF2E7D5B))),
                          ),
                      ],
                    ),
                  ),
                ],
                if (_salesByTable.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text('مبيعات حسب الطاولة',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        for (final t in _salesByTable.take(8))
                          ListTile(
                            leading: const Icon(Icons.table_restaurant_outlined,
                                color: Color(0xFF1F4E5F)),
                            title: Text('${t['tableName']}'),
                            trailing: Text('${Money.format(t['amount'] as int)} ج.م',
                                style: const TextStyle(fontWeight: FontWeight.w700)),
                          ),
                      ],
                    ),
                  ),
                ],
                const BrandFooter(),
              ],
            ),
    );
  }

  String _methodAr(String m) => switch (m) {
        'cash' => 'نقدي',
        'card' => 'بطاقة',
        'wallet' => 'محفظة',
        _ => m,
      };
  IconData _methodIcon(String m) => switch (m) {
        'cash' => Icons.payments_outlined,
        'card' => Icons.credit_card,
        'wallet' => Icons.account_balance_wallet_outlined,
        _ => Icons.payment_outlined,
      };
  String _fmt(DateTime d) {
    final l = d.toLocal();
    return '${l.year}-${l.month.toString().padLeft(2, '0')}-${l.day.toString().padLeft(2, '0')} ${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  }
}

class _KpiCard extends StatelessWidget {
  const _KpiCard(
      {required this.title,
      required this.value,
      required this.sub,
      required this.icon,
      required this.color});
  final String title;
  final String value;
  final String sub;
  final IconData icon;
  final Color color;
  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style:
                          TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                  const SizedBox(height: 2),
                  Text('$value ج.م',
                      style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1A2B3C))),
                  const SizedBox(height: 2),
                  Text(sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(fontSize: 11, color: Colors.grey.shade600)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
