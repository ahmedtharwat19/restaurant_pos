import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;

import '../../bootstrap.dart';
import '../../core/utils/money.dart';
import '../../core/widgets/app_brand.dart';

/// Financial overview: sales, refunds, expenses, cash drops, shift totals,
/// income statement, cash-flow breakdown, expense categories, and period
/// comparison. Only local/financial data — no customer PII.
class FinanceScreen extends ConsumerStatefulWidget {
  const FinanceScreen({super.key});

  @override
  ConsumerState<FinanceScreen> createState() => _FinanceScreenState();
}

class _FinanceScreenState extends ConsumerState<FinanceScreen> {
  int _tab = 0; // 0=ملخص, 1=دخل, 2=مصروفات, 3=تدفق نقدي, 4=تقرير Z
  int _rangeDays = 1; // 1 = today, 7, 30, 0 = all
  bool _loading = true;

  int _grossSales = 0; // sum of payments
  int _refundsTotal = 0;
  int _netSales = 0;
  int _cogs = 0; // cost of goods sold (from costSnapshot)
  int _grossProfit = 0;
  int _expensesTotal = 0;
  int _netProfit = 0;
  int _dropsTotal = 0;
  int _taxCollected = 0;
  int _orderCount = 0;
  int _avgTicket = 0;
  final Map<String, int> _byMethod = {}; // method -> amount
  List<Map<String, dynamic>> _expenseByCategory = [];
  List<Map<String, dynamic>> _topItems = [];
  List<Map<String, dynamic>> _salesByTable = [];
  List<Refund> _refundRows = [];
  List<Expense> _expenseRows = [];
  List<CashDrop> _dropRows = [];
  // period comparison snapshots
  int _prevNetSales = 0;
  int _prevExpenses = 0;
  int _prevNetProfit = 0;
  // Z-Report today
  int _zCashSales = 0;
  int _zCardSales = 0;
  int _zWalletSales = 0;
  int _zRefunds = 0;
  int _zNet = 0;
  int _zTax = 0;
  int _zExpenses = 0;
  int _zCashDrops = 0;
  int _zOpeningCash = 0;
  int _zExpectedCash = 0;
  int _zActualCash = 0;
  int _zDifference = 0;
  int _zOrderCount = 0;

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
    final end = DateTime.now().add(const Duration(days: 1));

    // payments (cash inflows)
    final pays = await (db.select(db.payments)
          ..where((t) => t.createdAt.isBiggerOrEqualValue(from))
          ..where((t) => t.createdAt.isSmallerThanValue(end)))
        .get();
    // refunds
    final refs = await (db.select(db.refunds)
          ..where((t) => t.createdAt.isBiggerOrEqualValue(from))
          ..where((t) => t.createdAt.isSmallerThanValue(end)))
        .get();
    // expenses
    final exps = await (db.select(db.expenses)
          ..where((t) => t.createdAt.isBiggerOrEqualValue(from))
          ..where((t) => t.createdAt.isSmallerThanValue(end)))
        .get();
    // cash drops (outflows)
    final drops = await (db.select(db.cashDrops)
          ..where((t) => t.createdAt.isBiggerOrEqualValue(from))
          ..where((t) => t.createdAt.isSmallerThanValue(end)))
        .get();

    // paid orders in range (for COGS, tax, avg ticket, table sales)
    final paidOrders = await (db.select(db.orders)
          ..where((t) => t.createdAt.isBiggerOrEqualValue(from))
          ..where((t) => t.createdAt.isSmallerThanValue(end))
          ..where((t) => t.status.equals('paid')))
        .get();
    final paidOrderIdSet = paidOrders.map((o) => o.id).toSet();

    // order items (COGS uses frozen costSnapshot)
    final orderItems = paidOrderIdSet.isEmpty
        ? <OrderItem>[]
        : await (db.select(db.orderItems)
              ..where((t) => t.orderId.isIn(paidOrderIdSet))
              ..where((t) => t.status.isIn(['served', 'ready', 'cooking', 'pending'])))
            .get();

    // aggregate
    int grossSales = 0;
    final byMethod = <String, int>{};
    for (final p in pays) {
      grossSales += p.amount;
      byMethod[p.method] = (byMethod[p.method] ?? 0) + p.amount;
    }
    int refundsTotal = 0;
    for (final r in refs) {
      refundsTotal += r.amount;
    }
    int cogs = 0;
    for (final it in orderItems) {
      cogs += it.costSnapshot * it.qty;
    }
    int taxCollected = 0;
    for (final o in paidOrders) {
      taxCollected += o.tax;
    }
    int expensesTotal = 0;
    final catMap = <String, int>{};
    for (final e in exps) {
      expensesTotal += e.amount;
      catMap[e.category] = (catMap[e.category] ?? 0) + e.amount;
    }
    int dropsTotal = 0;
    for (final d in drops) {
      dropsTotal += d.amount;
    }

    final netSales = grossSales - refundsTotal;
    final grossProfit = netSales - cogs;
    final netProfit = grossProfit - expensesTotal - dropsTotal;
    final orderIds = pays.map((p) => p.orderId).toSet();
    final avgTicket =
        paidOrders.isEmpty ? 0 : paidOrders.fold<int>(0, (a, o) => a + o.total) ~/ paidOrders.length;

    // expense by category
    final expenseByCategory = catMap.entries
        .map((e) => {'category': e.key, 'amount': e.value})
        .toList()
      ..sort((a, b) => (b['amount'] as int).compareTo(a['amount'] as int));

    // top items by profit
    final itemStats = <String, Map<String, dynamic>>{};
    for (final it in orderItems) {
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
      entry['cost'] = (entry['cost'] as int) + it.costSnapshot * it.qty;
      entry['profit'] = (entry['revenue'] as int) - (entry['cost'] as int);
    }
    final topItems = itemStats.values.toList()
      ..sort((a, b) => (b['profit'] as int).compareTo(a['profit'] as int));
    final topItemsLimited = topItems.take(10).toList();

    // sales by table
    final salesByTableMap = <String, int>{};
    for (final o in paidOrders) {
      if (o.tableId != null && o.tableId!.isNotEmpty) {
        salesByTableMap[o.tableId!] = (salesByTableMap[o.tableId!] ?? 0) + o.total;
      }
    }
    final tableRows = await (db.select(db.diningTables)).get();
    final tableNames = {for (final t in tableRows) t.id: t.name};
    final salesByTableList = salesByTableMap.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final salesByTableListMapped = salesByTableList.map((e) {
      return {
        'tableId': e.key,
        'tableName': tableNames[e.key] ?? e.key,
        'amount': e.value,
      };
    }).toList();

    // previous-period comparison (day before range vs range)
    final prevEnd = from.subtract(const Duration(days: 1));
    final prevStart =
        _rangeDays == 0 ? DateTime(2000) : from.subtract(Duration(days: _rangeDays));
    final prevPays = await (db.select(db.payments)
          ..where((t) => t.createdAt.isBiggerOrEqualValue(prevStart))
          ..where((t) => t.createdAt.isSmallerThanValue(prevEnd.add(const Duration(days: 1)))))
        .get();
    final prevExps = await (db.select(db.expenses)
          ..where((t) => t.createdAt.isBiggerOrEqualValue(prevStart))
          ..where((t) => t.createdAt.isSmallerThanValue(prevEnd.add(const Duration(days: 1)))))
        .get();
    final prevDrops = await (db.select(db.cashDrops)
          ..where((t) => t.createdAt.isBiggerOrEqualValue(prevStart))
          ..where((t) => t.createdAt.isSmallerThanValue(prevEnd.add(const Duration(days: 1)))))
        .get();
    final prevNetSales =
        prevPays.fold<int>(0, (a, p) => a + p.amount) -
            await prevRefsTotal(prevStart, prevEnd, db);
    final prevExpenses = prevExps.fold<int>(0, (a, e) => a + e.amount);
    final prevDropsTotal = prevDrops.fold<int>(0, (a, d) => a + d.amount);

    // Shift info for expected/actual cash (computed before setState to avoid await inside setState)
    final userId = ref.read(currentUserIdProvider);
    int zOpening = 0, zExpected = 0, zActual = 0, zDiff = 0;
    if (userId != null) {
      final shiftRows = await (db.select(db.shifts)
            ..where((t) => t.cashierId.equals(userId))
            ..orderBy([(t) => drift.OrderingTerm.desc(t.openedAt)]))
        .get();
      if (shiftRows.isNotEmpty) {
        final sh = shiftRows.first;
        zOpening = sh.openingCash;
        zExpected = sh.expectedCash ?? 0;
        zActual = sh.actualCash ?? 0;
        zDiff = (sh.actualCash ?? 0) - (sh.expectedCash ?? 0);
      }
    }

    if (mounted) {
      setState(() {
        _grossSales = grossSales;
        _refundsTotal = refundsTotal;
        _netSales = netSales;
        _cogs = cogs;
        _grossProfit = grossProfit;
        _expensesTotal = expensesTotal;
        _netProfit = netProfit;
        _dropsTotal = dropsTotal;
        _taxCollected = taxCollected;
        _orderCount = orderIds.length;
        _avgTicket = avgTicket;
        _byMethod
          ..clear()
          ..addAll(byMethod);
        _expenseByCategory = expenseByCategory;
        _topItems = topItemsLimited;
        _salesByTable = salesByTableListMapped;
        _refundRows = refs;
        _expenseRows = exps;
        _dropRows = drops;
        _prevNetSales = prevNetSales;
        _prevExpenses = prevExpenses;
        _prevNetProfit = prevNetSales - prevExpenses - prevDropsTotal; // rough

        // Z-Report today (from today's data already loaded)
        int zCash = 0, zCard = 0, zWallet = 0;
        for (final p in pays) {
          if (p.method == 'cash') {
            zCash += p.amount;
          } else if (p.method == 'card') {
            zCard += p.amount;
          } else if (p.method == 'wallet') {
            zWallet += p.amount;
          }
        }
        int zRef = refs.fold<int>(0, (a, r) => a + r.amount);
        int zExp = exps.fold<int>(0, (a, e) => a + e.amount);
        int zDrop = drops.where((d) => d.type == 'drop').fold<int>(0, (a, d) => a + d.amount);
        int zTax = paidOrders.fold<int>(0, (a, o) => a + o.tax);
        int zNet = grossSales - zRef;
        int zOrderCount = orderIds.length;

        _zCashSales = zCash;
        _zCardSales = zCard;
        _zWalletSales = zWallet;
        _zRefunds = zRef;
        _zNet = zNet;
        _zTax = zTax;
        _zExpenses = zExp;
        _zCashDrops = zDrop;
        _zOpeningCash = zOpening;
        _zExpectedCash = zExpected;
        _zActualCash = zActual;
        _zDifference = zDiff;
        _zOrderCount = zOrderCount;

        _loading = false;
      });
    }
  }

  Future<int> prevRefsTotal(DateTime from, DateTime to, AppDatabase db) async {
    final refs = await (db.select(db.refunds)
          ..where((t) => t.createdAt.isBiggerOrEqualValue(from))
          ..where((t) => t.createdAt.isSmallerThanValue(to.add(const Duration(days: 1)))))
        .get();
    return refs.fold<int>(0, (a, r) => a + r.amount);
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
                  decoration: const InputDecoration(labelText: 'ملاحظة (اختياري)')),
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
          category: catCtrl.text.trim().isEmpty ? 'مصروف عام' : catCtrl.text.trim(),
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
                  decoration: const InputDecoration(labelText: 'المبلغ (بالقرش)')),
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
          userId: userId,
          createdAt: DateTime.now(),
        ));
    _snack('تم تسجيل الحركة');
    await _load();
  }

  Future<String?> _currentShiftId(AppDatabase db, String userId) async {
    final rows =
        await (db.select(db.shifts)
              ..where((t) => t.cashierId.equals(userId) & t.closedAt.isNull())
              ..orderBy([(t) => drift.OrderingTerm.desc(t.openedAt)])).get();
    return rows.isEmpty ? null : rows.first.id;
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('المالية والقوائم المالية'),
        actions: [
          IconButton(
            tooltip: 'تحديث',
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: Row(
            children: [
              _tabButton(0, 'ملخص'),
              _tabButton(1, 'قائمة الدخل'),
              _tabButton(2, 'المصروفات'),
              _tabButton(3, 'تدفق النقدي'),
              _tabButton(4, 'تقرير Z'),
              const Spacer(),
              _rangeChip(),
            ],
          ),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : IndexedStack(
              index: _tab,
              children: [
                _summaryTab(),
                _incomeStatementTab(),
                _expensesTab(),
                _cashFlowTab(),
                _zReportTab(),
              ],
            ),
    );
  }

  Widget _tabButton(int index, String label) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: TextButton(
        onPressed: () => setState(() => _tab = index),
        style: TextButton.styleFrom(
          textStyle: TextStyle(
            fontWeight: _tab == index ? FontWeight.w800 : FontWeight.w600,
            color: _tab == index ? AppBrand.primary : Colors.grey.shade700,
          ),
        ),
        child: Text(label),
      ),
    );
  }

  Widget _rangeChip() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: SegmentedButton<int>(
        segments: const [
          ButtonSegment(value: 1, label: Text('اليوم')),
          ButtonSegment(value: 7, label: Text('7 أيام')),
          ButtonSegment(value: 30, label: Text('30 يوم')),
          ButtonSegment(value: 0, label: Text('كل الوقت')),
        ],
        selected: {_rangeDays},
        onSelectionChanged: (s) {
          setState(() => _rangeDays = s.first);
          _load();
        },
      ),
    );
  }

  Widget _kpiCard(String title, String value, {Color? color}) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
            const SizedBox(height: 4),
            Text(
              value,
              style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: color ?? const Color(0xFF1A2B3C)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _summaryTab() {
    final profitMargin = _netSales == 0 ? 0.0 : (_netProfit / _netSales * 100);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: _kpiCard('الإيرادات الإجمالية', Money.format(_grossSales),
                  color: const Color(0xFF1F4E5F))),
              const SizedBox(width: 10),
              Expanded(child: _kpiCard('صافي المبيعات', Money.format(_netSales),
                  color: const Color(0xFF2E7D5B))),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _kpiCard('تكلفة البضاعة (COGS)', Money.format(_cogs),
                  color: const Color(0xFFB26A00))),
              const SizedBox(width: 10),
              Expanded(child: _kpiCard('الربح الإجمالي', Money.format(_grossProfit),
                  color: _grossProfit >= 0
                      ? const Color(0xFF2E7D5B)
                      : const Color(0xFFB3261E))),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _kpiCard('المصروفات', Money.format(_expensesTotal),
                  color: const Color(0xFF7A5A2E))),
              const SizedBox(width: 10),
              Expanded(child: _kpiCard('حركات النقد (سحب)', Money.format(_dropsTotal),
                  color: const Color(0xFF7A5A2E))),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _kpiCard('الربح الصافي', Money.format(_netProfit),
                  color: _netProfit >= 0
                      ? const Color(0xFF2E7D5B)
                      : const Color(0xFFB3261E))),
              const SizedBox(width: 10),
              Expanded(child: _kpiCard('هامش الربح', '${profitMargin.toStringAsFixed(1)}%')),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _kpiCard('الطلبات', '$_orderCount')),
              const SizedBox(width: 10),
              Expanded(child: _kpiCard('متوسط التذكرة', Money.format(_avgTicket))),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _kpiCard('الضريبة المحصلة', Money.format(_taxCollected),
                  color: const Color(0xFF5A4A8A))),
              const SizedBox(width: 10),
              Expanded(child: _kpiCard('المردودات', Money.format(_refundsTotal),
                  color: _refundsTotal > 0 ? const Color(0xFFB3261E) : null)),
            ],
          ),
          const SizedBox(height: 16),
          Text('مقارنة الفترات',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Card(
            child: Table(
              columnWidths: const {
                0: FlexColumnWidth(2),
                1: FlexColumnWidth(1),
                2: FlexColumnWidth(1),
                3: FlexColumnWidth(1),
              },
              children: [
                TableRow(
                  children: [
                    _th('الفترة'),
                    _th('هذه الفترة'),
                    _th('السابق'),
                    _th('الفرق'),
                  ],
                ),
                TableRow(
                  children: [
                    _td('صافي المبيعات'),
                    _td(Money.format(_netSales)),
                    _td(Money.format(_prevNetSales)),
                    _dw(_diffText(_netSales - _prevNetSales)),
                  ],
                ),
                TableRow(
                  children: [
                    _td('المصروفات'),
                    _td(Money.format(_expensesTotal)),
                    _td(Money.format(_prevExpenses)),
                    _dw(_diffText(_expensesTotal - _prevExpenses)),
                  ],
                ),
                TableRow(
                  children: [
                    _td('الربح الصافي'),
                    _td(Money.format(_netProfit)),
                    _td(Money.format(_prevNetProfit)),
                    _dw(_diffText(_netProfit - _prevNetProfit)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text('أفضل الأصناف ربحية',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Card(
            child: _topItems.isEmpty
                ? const Padding(padding: EdgeInsets.all(16), child: Text('لا توجد بيانات'))
                : Column(
                    children: [
                      for (final it in _topItems)
                        ListTile(
                          leading: CircleAvatar(
                            radius: 14,
                            backgroundColor: const Color(0xFFEAF2F5),
                            child: Text('${it['qty']}',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF1F4E5F))),
                          ),
                          title: Text('${it['name']}'),
                          subtitle: Text('إيراد ${Money.format(it['revenue'] as int)} • تكلفة ${Money.format(it['cost'] as int)}'),
                          trailing: Text(Money.format(it['profit'] as int),
                              style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF2E7D5B))),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _incomeStatementTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('قائمة الدخل (Income Statement)',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  _isRow('الإيرادات الإجمالية (المدفوعات)', Money.format(_grossSales)),
                  _isRow('(-) المردودات', '-${Money.format(_refundsTotal)}'),
                  _isRow('= صافي المبيعات', Money.format(_netSales),
                      bold: true, color: const Color(0xFF1F4E5F)),
                  _isRow('(-) تكلفة البضاعة المباعة', '-${Money.format(_cogs)}'),
                  _isRow('= الربح الإجمالي', Money.format(_grossProfit),
                      bold: true),
                  _isRow('(-) المصروفات التشغيلية', '-${Money.format(_expensesTotal)}'),
                  _isRow('(-) حركات النقد (سحب)', '-${Money.format(_dropsTotal)}'),
                  _isRow('= الربح الصافي', Money.format(_netProfit),
                      bold: true,
                      color: _netProfit >= 0 ? const Color(0xFF2E7D5B) : const Color(0xFFB3261E)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text('تحليل المبيعات حسب طريقة الدفع',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                for (final e in _byMethod.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
                  ListTile(
                    title: Text(e.key),
                    subtitle: Text('${e.value} قرش'),
                    trailing: Text('${Money.format(e.value)} ج.م'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text('المبيعات حسب الطاولة',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Card(
            child: _salesByTable.isEmpty
                ? const Padding(padding: EdgeInsets.all(16), child: Text('لا توجد بيانات'))
                : Column(
                    children: [
                      for (final t in _salesByTable.take(10))
                        ListTile(
                          leading: const Icon(Icons.table_restaurant_outlined, color: Color(0xFF1F4E5F)),
                          title: Text('${t['tableName']}'),
                          trailing: Text('${Money.format(t['amount'] as int)} ج.م',
                              style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _expensesTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _addExpense,
                  icon: const Icon(Icons.add),
                  label: const Text('إضافة مصروف'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _addCashDrop,
                  icon: const Icon(Icons.money_off),
                  label: const Text('حركة نقدية'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text('المصروفات حسب الفئة',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Card(
            child: _expenseByCategory.isEmpty
                ? const Padding(padding: EdgeInsets.all(16), child: Text('لا توجد مصروفات'))
                : Column(
                    children: [
                      for (final e in _expenseByCategory)
                        ListTile(
                          leading: const Icon(Icons.category_outlined, color: Color(0xFFB26A00)),
                          title: Text('${e['category']}'),
                          trailing: Text('${Money.format(e['amount'] as int)} ج.م',
                              style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 16),
          Text('سجل المصروفات',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Card(
            child: _expenseRows.isEmpty
                ? const Padding(padding: EdgeInsets.all(16), child: Text('لا توجد مصروفات'))
                : ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _expenseRows.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final e = _expenseRows[i];
                      return ListTile(
                        title: Text(e.category),
                        subtitle: Text('${e.description} • ${_fmt(e.createdAt)}'),
                        trailing: Text(Money.format(e.amount),
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _cashFlowTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('قائمة التدفقات النقدية (Cash Flow)',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  _isRow('النقد الداخل (المبيعات)', Money.format(_grossSales)),
                  _isRow('(-) المردودات', '-${Money.format(_refundsTotal)}'),
                  _isRow('صافي النقد من المبيعات', Money.format(_netSales),
                      bold: true, color: const Color(0xFF1F4E5F)),
                  _isRow('(-) المصروفات النقدية', '-${Money.format(_expensesTotal)}'),
                  _isRow('(-) حركات النقد (سحب)', '-${Money.format(_dropsTotal)}'),
                  _isRow('= صافي التدفق النقدي', Money.format(_netSales - _expensesTotal - _dropsTotal),
                      bold: true,
                      color: (_netSales - _expensesTotal - _dropsTotal) >= 0
                          ? const Color(0xFF2E7D5B)
                          : const Color(0xFFB3261E)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text('سجل حركات النقد',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Card(
            child: _dropRows.isEmpty
                ? const Padding(padding: EdgeInsets.all(16), child: Text('لا توجد حركات نقدية'))
                : ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _dropRows.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final d = _dropRows[i];
                      return ListTile(
                        leading: const Icon(Icons.money_off_csred_outlined),
                        title: Text(d.type),
                        subtitle: Text('${d.reason} • ${_fmt(d.createdAt)}'),
                        trailing: Text('-${Money.format(d.amount)} ج.م',
                            style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFFB3261E))),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 16),
          Text('سجل المردودات',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Card(
            child: _refundRows.isEmpty
                ? const Padding(padding: EdgeInsets.all(16), child: Text('لا توجد مردودات'))
                : ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _refundRows.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final r = _refundRows[i];
                      return ListTile(
                        leading: const Icon(Icons.undo, color: Color(0xFFB3261E)),
                        title: Text('${r.method} — ${r.reason}'),
                        subtitle: Text(_fmt(r.createdAt)),
                        trailing: Text('-${Money.format(r.amount)} ج.م',
                            style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFFB3261E))),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _zReportTab() {
    final now = DateTime.now();
    final dateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final netCash = _zCashSales - _zRefunds - _zCashDrops;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('تقرير Z اليومي — $dateStr',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _isRow('التاريخ', dateStr),
                  _isRow('عدد الطلبات', '$_zOrderCount'),
                  const Divider(height: 16),
                  Text('المبيعات حسب طريقة الدفع',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  const SizedBox(height: 8),
                  _isRow('نقدي', Money.format(_zCashSales)),
                  _isRow('بطاقة', Money.format(_zCardSales)),
                  _isRow('محفظة', Money.format(_zWalletSales)),
                  _isRow('إجمالي المبيعات', Money.format(_zCashSales + _zCardSales + _zWalletSales),
                      bold: true),
                  const SizedBox(height: 12),
                  _isRow('(-) المردودات', '-${Money.format(_zRefunds)}'),
                  _isRow('صافي المبيعات', Money.format(_zNet), bold: true),
                  _isRow('الضريبة المحصلة', Money.format(_zTax)),
                  const Divider(height: 16),
                  Text('الصندوق والورديات',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  const SizedBox(height: 8),
                  _isRow('الرصيد الافتتاحي', Money.format(_zOpeningCash)),
                  _isRow('(-) السحب من الصندوق', '-${Money.format(_zCashDrops)}'),
                  _isRow('(-) المصروفات', '-${Money.format(_zExpenses)}'),
                  _isRow('الصندوق المتوقع', Money.format(_zExpectedCash),
                      bold: true),
                  _isRow('الصندوق الفعلي', Money.format(_zActualCash)),
                  _isRow('الفرق', Money.format(_zDifference),
                      bold: true,
                      color: _zDifference >= 0
                          ? const Color(0xFF2E7D5B)
                          : const Color(0xFFB3261E)),
                  const Divider(height: 16),
                  _isRow('= صافي النقد اليومي', Money.format(netCash),
                      bold: true,
                      color: netCash >= 0
                          ? const Color(0xFF2E7D5B)
                          : const Color(0xFFB3261E)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.picture_as_pdf),
                  label: const Text('تصدير PDF'),
                  onPressed: () async {
                    await _exportZReportPdf(dateStr, netCash);
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.print),
                  label: const Text('طباعة التقرير'),
                  onPressed: () {
                    final report = _zReportText(dateStr, netCash);
                    _showReportDialog(report);
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.file_download),
                  label: const Text('حفظ كنص'),
                  onPressed: () {
                    final report = _zReportText(dateStr, netCash);
                    _showReportDialog(report);
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _zReportText(String dateStr, int netCash) {
    final buf = StringBuffer();
    buf.writeln('تقرير Z اليومي — $dateStr');
    buf.writeln('=' * 40);
    buf.writeln('عدد الطلبات: $_zOrderCount');
    buf.writeln('');
    buf.writeln('المبيعات حسب طريقة الدفع:');
    buf.writeln('  نقدي: ${Money.format(_zCashSales)}');
    buf.writeln('  بطاقة: ${Money.format(_zCardSales)}');
    buf.writeln('  محفظة: ${Money.format(_zWalletSales)}');
    buf.writeln('  إجمالي المبيعات: ${Money.format(_zCashSales + _zCardSales + _zWalletSales)}');
    buf.writeln('');
    buf.writeln('(-) المردودات: -${Money.format(_zRefunds)}');
    buf.writeln('صافي المبيعات: ${Money.format(_zNet)}');
    buf.writeln('الضريبة المحصلة: ${Money.format(_zTax)}');
    buf.writeln('');
    buf.writeln('الصندوق والورديات:');
    buf.writeln('  الرصيد الافتتاحي: ${Money.format(_zOpeningCash)}');
    buf.writeln('  (-) السحب من الصندوق: -${Money.format(_zCashDrops)}');
    buf.writeln('  (-) المصروفات: -${Money.format(_zExpenses)}');
    buf.writeln('  الصندوق المتوقع: ${Money.format(_zExpectedCash)}');
    buf.writeln('  الصندوق الفعلي: ${Money.format(_zActualCash)}');
    buf.writeln('  الفرق: ${Money.format(_zDifference)}');
    buf.writeln('');
    buf.writeln('= صافي النقد اليومي: ${Money.format(netCash)}');
    buf.writeln('');
    buf.writeln(' PureSip POS - جميع الحقوق محفوظة');
    return buf.toString();
  }

  void _showReportDialog(String report) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تقرير Z اليومي'),
        content: SizedBox(
          width: 400,
          height: 400,
          child: SingleChildScrollView(
            child: Text(report, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('تم'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportZReportPdf(String dateStr, int netCash) async {
    final pdf = pw.Document();
    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: pw.EdgeInsets.all(24),
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text('تقرير Z اليومي — $dateStr',
                style: pw.TextStyle(
                    fontSize: 18, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 8),
            pw.Text('عدد الطلبات: $_zOrderCount'),
            pw.SizedBox(height: 16),
            pw.Text('المبيعات حسب طريقة الدفع:',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.Text('  نقدي: ${Money.format(_zCashSales)}'),
            pw.Text('  بطاقة: ${Money.format(_zCardSales)}'),
            pw.Text('  محفظة: ${Money.format(_zWalletSales)}'),
            pw.Text('  إجمالي المبيعات: ${Money.format(_zCashSales + _zCardSales + _zWalletSales)}',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 8),
            pw.Text('(-) المردودات: -${Money.format(_zRefunds)}'),
            pw.Text('صافي المبيعات: ${Money.format(_zNet)}',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.Text('الضريبة المحصلة: ${Money.format(_zTax)}'),
            pw.SizedBox(height: 16),
            pw.Text('الصندوق والورديات:',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.Text('  الرصيد الافتتاحي: ${Money.format(_zOpeningCash)}'),
            pw.Text('  (-) السحب من الصندوق: -${Money.format(_zCashDrops)}'),
            pw.Text('  (-) المصروفات: -${Money.format(_zExpenses)}'),
            pw.Text('  الصندوق المتوقع: ${Money.format(_zExpectedCash)}',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.Text('  الصندوق الفعلي: ${Money.format(_zActualCash)}'),
            pw.Text('  الفرق: ${Money.format(_zDifference)}',
                style: pw.TextStyle(
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColor.fromInt(
                        _zDifference >= 0 ? 0xFF2E7D5B : 0xFFB3261E))),
            pw.SizedBox(height: 16),
            pw.Text('= صافي النقد اليومي: ${Money.format(netCash)}',
                style: pw.TextStyle(
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColor.fromInt(
                        netCash >= 0 ? 0xFF2E7D5B : 0xFFB3261E))),
            pw.SizedBox(height: 24),
            pw.Text('PureSip POS - جميع الحقوق محفوظة',
                style: pw.TextStyle(fontSize: 10, color: PdfColors.grey)),
          ],
        ),
      ),
    );

    final dir = await getApplicationDocumentsDirectory();
    final fileName = 'Z_Report_$dateStr.pdf';
    final file = File(p.join(dir.path, fileName));
    await file.writeAsBytes(await pdf.save());
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تم تصدير التقرير'),
        content: Text('تم حفظ التقرير في:\n${file.path}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('تم')),
        ],
      ),
    );
  }

  Widget _th(String text) {
    return Expanded(
      child: Text(text,
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
    );
  }

  Widget _td(String text) {
    return Expanded(
      child: Text(text,
          style: const TextStyle(fontSize: 12),
          maxLines: 1,
          overflow: TextOverflow.ellipsis),
    );
  }

  Widget _dw(Widget child) {
    return Expanded(child: child);
  }

  Widget _diffText(int diff) {
    if (diff == 0) return const Text('0');
    final prefix = diff >= 0 ? '+' : '-';
    return Text('$prefix${Money.format(diff.abs())}',
        style: TextStyle(
            color: diff >= 0 ? const Color(0xFF2E7D5B) : const Color(0xFFB3261E),
            fontWeight: FontWeight.w700));
  }

  Widget _isRow(String label, String value,
      {bool bold = false, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(label,
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: bold ? FontWeight.w800 : FontWeight.w500)),
          ),
          Text(value,
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                  color: color ?? const Color(0xFF1A2B3C))),
        ],
      ),
    );
  }

  String _fmt(DateTime d) {
    final local = d.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')} '
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }
}
