import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;

import '../../bootstrap.dart';
import '../../core/utils/amount_in_words.dart';
import '../../core/widgets/app_brand.dart';
import '../../core/utils/money.dart';
import '../../core/utils/toast.dart';
import 'finance_math.dart';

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
              ..where((t) =>
                  t.status.isIn(['served', 'ready', 'cooking', 'pending'])))
            .get();

    final cashChange = await _cashChangeFor(pays, db);
    final byMethod = salesByMethod(pays, cashChange);
    int grossSales = byMethod.values.fold<int>(0, (a, v) => a + v);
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
    final dropsTotal = netCashDrops(drops);

    final netSales = grossSales - refundsTotal;
    final grossProfit = netSales - cogs;
    final netProfit = grossProfit - expensesTotal;
    final orderIds = pays.map((p) => p.orderId).toSet();
    final avgTicket = paidOrders.isEmpty
        ? 0
        : paidOrders.fold<int>(0, (a, o) => a + o.total) ~/ paidOrders.length;

    // expense by category
    final expenseByCategory = catMap.entries
        .map((e) => {'category': e.key, 'amount': e.value})
        .toList()
      ..sort((a, b) => (b['amount'] as int).compareTo(a['amount'] as int));

    // top items by profit
    final itemStats = <String, Map<String, dynamic>>{};
    for (final it in orderItems) {
      final entry = itemStats.putIfAbsent(
          it.menuItemId,
          () => {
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
        salesByTableMap[o.tableId!] =
            (salesByTableMap[o.tableId!] ?? 0) + o.total;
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
    final prevStart = _rangeDays == 0
        ? DateTime(2000)
        : from.subtract(Duration(days: _rangeDays));
    final prevPays = await (db.select(db.payments)
          ..where((t) => t.createdAt.isBiggerOrEqualValue(prevStart))
          ..where((t) => t.createdAt
              .isSmallerThanValue(prevEnd.add(const Duration(days: 1)))))
        .get();
    final prevExps = await (db.select(db.expenses)
          ..where((t) => t.createdAt.isBiggerOrEqualValue(prevStart))
          ..where((t) => t.createdAt
              .isSmallerThanValue(prevEnd.add(const Duration(days: 1)))))
        .get();
    final prevChange = await _cashChangeFor(prevPays, db);
    final prevNetSales = prevPays.fold<int>(0, (a, p) => a + p.amount) -
        prevChange -
        await prevRefsTotal(prevStart, prevEnd, db);
    final prevExpenses = prevExps.fold<int>(0, (a, e) => a + e.amount);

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
        _prevNetProfit = prevNetSales - prevExpenses;

        // Z-Report today (from today's data already loaded)
        int zCash = byMethod['cash'] ?? 0;
        int zCard = byMethod['card'] ?? 0;
        int zWallet = byMethod['wallet'] ?? 0;
        int zRef = refs.fold<int>(0, (a, r) => a + r.amount);
        int zExp = exps.fold<int>(0, (a, e) => a + e.amount);
        int zDrop = dropsTotal;
        int zTax = paidOrders.fold<int>(0, (a, o) => a + o.tax);
        int zNet = zCash + zCard + zWallet - zRef;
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

  Future<int> _cashChangeFor(List<Payment> pays, AppDatabase db) async {
    final ids = pays.map((p) => p.orderId).toSet();
    if (ids.isEmpty) return 0;
    final ords = await (db.select(db.orders)..where((t) => t.id.isIn(ids))).get();
    final allPays = await (db.select(db.payments)
          ..where((t) => t.orderId.isIn(ids)))
        .get();
    return cashChangeFor(pays, ords, allPays);
  }

  String _dropLabel(String type) => switch (type) {
        'drop' => 'finance.movement_drop'.tr(),
        'pickup' => 'finance.movement_pickup'.tr(),
        _ => type,
      };

  String _dropSignedAmount(CashDrop d) =>
      '${d.type == 'pickup' ? '+' : '-'}${Money.format(d.amount)}';

  Future<int> prevRefsTotal(DateTime from, DateTime to, AppDatabase db) async {
    final refs = await (db.select(db.refunds)
          ..where((t) => t.createdAt.isBiggerOrEqualValue(from))
          ..where((t) =>
              t.createdAt.isSmallerThanValue(to.add(const Duration(days: 1)))))
        .get();
    return refs.fold<int>(0, (a, r) => a + r.amount);
  }

  Future<void> _addExpense() async {
    final db = ref.read(databaseProvider);
    final userId = ref.read(currentUserIdProvider);
    if (userId == null) {
      _snack('finance.login_required'.tr());
      return;
    }
    final shiftId = await _currentShiftId(db, userId);
    if (shiftId == null) {
      _snack('shift.manager_shift_required'.tr());
      return;
    }
    if (!mounted) return;
    final catCtrl = TextEditingController(text: 'finance.general_expense'.tr());
    final amountCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('finance.add_expense'.tr()),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                  controller: catCtrl,
                  decoration: InputDecoration(
                      labelText: 'finance.expense_category'.tr(),
                      prefixIcon: const Icon(Icons.category_outlined))),
              const SizedBox(height: 10),
              TextField(
                  controller: amountCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                      labelText: 'finance.expense_amount'.tr(),
                      helperText: 'finance.expense_amount_hint'.tr())),
              const SizedBox(height: 10),
              TextField(
                  controller: descCtrl,
                  decoration:
                      InputDecoration(labelText: 'finance.expense_note'.tr())),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('common.cancel'.tr())),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('common.save'.tr())),
        ],
      ),
    );
    if (ok != true) return;
    final amount = Money.parseOrNull(amountCtrl.text.trim());
    if (amount == null || amount <= 0) {
      _snack('finance.invalid_amount'.tr());
      return;
    }
    await db.into(db.expenses).insert(ExpensesCompanion.insert(
          id: const Uuid().v4(),
          shiftId: shiftId,
          category: catCtrl.text.trim().isEmpty
              ? 'finance.expense_category'.tr()
              : catCtrl.text.trim(),
          amount: amount,
          description: descCtrl.text.trim(),
          recordedBy: ref.read(currentUserIdProvider) ?? 'unknown',
          createdAt: DateTime.now(),
        ));
    _snack('finance.expense_saved'.tr());
    await _load();
  }

  Future<void> _addCashDrop() async {
    final db = ref.read(databaseProvider);
    final userId = ref.read(currentUserIdProvider);
    if (userId == null) {
      _snack('finance.login_required'.tr());
      return;
    }
    final shiftId = await _currentShiftId(db, userId);
    if (shiftId == null) {
      _snack('shift.manager_shift_required'.tr());
      return;
    }
    if (!mounted) return;
    String type = 'drop';
    final amountCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('finance.cash_movement'.tr()),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: type,
                decoration:
                    InputDecoration(labelText: 'finance.movement_type'.tr()),
                items: [
                  DropdownMenuItem(
                      value: 'drop',
                      child: Text('finance.movement_drop'.tr())),
                  DropdownMenuItem(
                      value: 'pickup',
                      child: Text('finance.movement_pickup'.tr())),
                ],
                onChanged: (v) => type = v ?? 'drop',
              ),
              const SizedBox(height: 10),
              TextField(
                  controller: amountCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                      labelText: 'finance.expense_amount'.tr(),
                      helperText: 'finance.expense_amount_hint'.tr())),
              const SizedBox(height: 10),
              TextField(
                  controller: reasonCtrl,
                  decoration:
                      InputDecoration(labelText: 'finance.reason'.tr())),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('common.cancel'.tr())),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('common.save'.tr())),
        ],
      ),
    );
    if (ok != true) return;
    final amount = Money.parseOrNull(amountCtrl.text.trim());
    if (amount == null || amount <= 0) {
      _snack('finance.invalid_amount'.tr());
      return;
    }
    await db.into(db.cashDrops).insert(CashDropsCompanion.insert(
          id: const Uuid().v4(),
          shiftId: shiftId,
          type: type,
          amount: amount,
          reason: reasonCtrl.text.trim(),
          userId: userId,
          createdAt: DateTime.now(),
        ));
    _snack('finance.movement_saved'.tr());
    await _load();
  }

  Future<String?> _currentShiftId(AppDatabase db, String userId) async {
    final rows = await (db.select(db.shifts)
          ..where((t) => t.closedAt.isNull())
          ..orderBy([(t) => drift.OrderingTerm.desc(t.openedAt)]))
        .get();
    for (final s in rows) {
      final u = await (db.select(db.users)
            ..where((t) => t.id.equals(s.cashierId)))
          .getSingleOrNull();
      if (u?.role == 'manager') return s.id;
    }
    return null;
  }

  void _snack(String msg) {
    if (!mounted) return;
    AppToast.show(context, message: msg);
  }

  @override
  Widget build(BuildContext context) {
    // ignore: avoid_print
    print('[FINANCE_SCREEN] build');
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          const AppLogo(size: 32),
          const SizedBox(width: 10),
          Text('finance.title'.tr()),
        ]),
        actions: [
          IconButton(
            tooltip: 'common.refresh'.tr(),
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: Row(
            children: [
              _tabButton(0, 'accountant.tab_summary'.tr()),
              _tabButton(1, 'finance.tab_income'.tr()),
              _tabButton(2, 'accountant.tab_expenses'.tr()),
              _tabButton(3, 'finance.tab_cashflow'.tr()),
              _tabButton(4, 'finance.tab_zreport'.tr()),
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
        segments: [
          ButtonSegment(value: 1, label: Text('finance.today'.tr())),
          ButtonSegment(value: 7, label: Text('finance.range_7_days'.tr())),
          ButtonSegment(value: 30, label: Text('finance.range_30_days'.tr())),
          ButtonSegment(value: 0, label: Text('finance.all_time'.tr())),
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
            Text(title,
                style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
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
              Expanded(
                  child: _kpiCard(
                      'finance.kpi_gross_sales'.tr(), Money.format(_grossSales),
                      color: const Color(0xFF1F4E5F))),
              const SizedBox(width: 10),
              Expanded(
                  child: _kpiCard(
                      'finance.kpi_net_sales'.tr(), Money.format(_netSales),
                      color: const Color(0xFF2E7D5B))),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                  child: _kpiCard('finance.kpi_cogs'.tr(), Money.format(_cogs),
                      color: const Color(0xFFB26A00))),
              const SizedBox(width: 10),
              Expanded(
                  child: _kpiCard('finance.kpi_gross_profit'.tr(),
                      Money.format(_grossProfit),
                      color: _grossProfit >= 0
                          ? const Color(0xFF2E7D5B)
                          : const Color(0xFFB3261E))),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                  child: _kpiCard(
                      'finance.kpi_expenses'.tr(), Money.format(_expensesTotal),
                      color: const Color(0xFF7A5A2E))),
              const SizedBox(width: 10),
              Expanded(
                  child: _kpiCard(
                      'finance.kpi_cash_drops'.tr(), Money.format(_dropsTotal),
                      color: const Color(0xFF7A5A2E))),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                  child: _kpiCard(
                      'finance.kpi_net_profit'.tr(), Money.format(_netProfit),
                      color: _netProfit >= 0
                          ? const Color(0xFF2E7D5B)
                          : const Color(0xFFB3261E))),
              const SizedBox(width: 10),
              Expanded(
                  child: _kpiCard('finance.kpi_profit_margin'.tr(),
                      '${profitMargin.toStringAsFixed(1)}%')),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                  child: _kpiCard('finance.kpi_orders'.tr(), '$_orderCount')),
              const SizedBox(width: 10),
              Expanded(
                  child: _kpiCard(
                      'finance.kpi_avg_ticket'.tr(), Money.format(_avgTicket))),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                  child: _kpiCard(
                      'finance.kpi_tax'.tr(), Money.format(_taxCollected),
                      color: const Color(0xFF5A4A8A))),
              const SizedBox(width: 10),
              Expanded(
                  child: _kpiCard(
                      'finance.kpi_refunds'.tr(), Money.format(_refundsTotal),
                      color:
                          _refundsTotal > 0 ? const Color(0xFFB3261E) : null)),
            ],
          ),
          const SizedBox(height: 16),
          Text('finance.period_comparison'.tr(),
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
                    _th('finance.period'.tr()),
                    _th('finance.this_period'.tr()),
                    _th('finance.previous'.tr()),
                    _th('finance.diff'.tr()),
                  ],
                ),
                TableRow(
                  children: [
                    _td('finance.kpi_net_sales'.tr()),
                    _td(Money.format(_netSales)),
                    _td(Money.format(_prevNetSales)),
                    _dw(_diffText(_netSales - _prevNetSales)),
                  ],
                ),
                TableRow(
                  children: [
                    _td('finance.kpi_expenses'.tr()),
                    _td(Money.format(_expensesTotal)),
                    _td(Money.format(_prevExpenses)),
                    _dw(_diffText(_expensesTotal - _prevExpenses)),
                  ],
                ),
                TableRow(
                  children: [
                    _td('finance.kpi_net_profit'.tr()),
                    _td(Money.format(_netProfit)),
                    _td(Money.format(_prevNetProfit)),
                    _dw(_diffText(_netProfit - _prevNetProfit)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text('finance.top_profitable_items'.tr(),
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Card(
            child: _topItems.isEmpty
                ? Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('common.no_data'.tr()))
                : Column(
                    children: [
                      for (final it in _topItems)
                        ListTile(
                          leading: CircleAvatar(
                            radius: 14,
                            backgroundColor: const Color(0xFFEAF2F5),
                            child: Text('${it['qty']}',
                                style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF1F4E5F))),
                          ),
                          title: Text('${it['name']}'),
                          subtitle: Text('finance.revenue_cost'.tr(namedArgs: {
                            'revenue': Money.format(it['revenue'] as int),
                            'cost': Money.format(it['cost'] as int)
                          })),
                          trailing: Text(Money.format(it['profit'] as int),
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF2E7D5B))),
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
          Text('finance.income_statement'.tr(),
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
                  _isRow(
                      'finance.gross_payments'.tr(), Money.format(_grossSales)),
                  _isRow('finance.minus_refunds'.tr(),
                      '-${Money.format(_refundsTotal)}'),
                  _isRow('finance.net_sales_eq'.tr(), Money.format(_netSales),
                      bold: true, color: const Color(0xFF1F4E5F)),
                  _isRow('finance.minus_cogs'.tr(), '-${Money.format(_cogs)}'),
                  _isRow('finance.gross_profit_eq'.tr(),
                      Money.format(_grossProfit),
                      bold: true),
                  _isRow('finance.minus_operating_expenses'.tr(),
                      '-${Money.format(_expensesTotal)}'),
                  _isRow('finance.minus_cash_drops_is'.tr(),
                      '-${Money.format(_dropsTotal)}'),
                  _isRow('finance.net_profit_eq'.tr(), Money.format(_netProfit),
                      bold: true,
                      color: _netProfit >= 0
                          ? const Color(0xFF2E7D5B)
                          : const Color(0xFFB3261E)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text('finance.sales_by_payment_method'.tr(),
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                for (final e
                    in _byMethod.entries.toList()
                      ..sort((a, b) => b.value.compareTo(a.value)))
                  ListTile(
                    title: Text(e.key),
                    trailing: Text('finance.amount_egp'
                        .tr(namedArgs: {'amount': Money.format(e.value)})),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text('finance.sales_by_table'.tr(),
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Card(
            child: _salesByTable.isEmpty
                ? Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('common.no_data'.tr()))
                : Column(
                    children: [
                      for (final t in _salesByTable.take(10))
                        ListTile(
                          leading: const Icon(Icons.table_restaurant_outlined,
                              color: Color(0xFF1F4E5F)),
                          title: Text('${t['tableName']}'),
                          trailing: Text(
                              'finance.amount_egp'.tr(namedArgs: {
                                'amount': Money.format(t['amount'] as int)
                              }),
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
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
                  label: Text('finance.add_expense'.tr()),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _addCashDrop,
                  icon: const Icon(Icons.money_off),
                  label: Text('finance.cash_movement'.tr()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text('finance.expenses_by_category'.tr(),
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Card(
            child: _expenseByCategory.isEmpty
                ? Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('accountant.no_expenses'.tr()))
                : Column(
                    children: [
                      for (final e in _expenseByCategory)
                        ListTile(
                          leading: const Icon(Icons.category_outlined,
                              color: Color(0xFFB26A00)),
                          title: Text('${e['category']}'),
                          trailing: Text(
                              'finance.amount_egp'.tr(namedArgs: {
                                'amount': Money.format(e['amount'] as int)
                              }),
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 16),
          Text('finance.expense_log'.tr(),
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Card(
            child: _expenseRows.isEmpty
                ? Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('accountant.no_expenses'.tr()))
                : ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _expenseRows.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final e = _expenseRows[i];
                      return ListTile(
                        title: Text(e.category),
                        subtitle:
                            Text('${e.description} • ${_fmt(e.createdAt)}'),
                        trailing: Text(Money.format(e.amount),
                            style:
                                const TextStyle(fontWeight: FontWeight.w700)),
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
          Text('finance.cash_flow'.tr(),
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
                  _isRow('finance.cash_in'.tr(), Money.format(_grossSales)),
                  _isRow('finance.minus_refunds'.tr(),
                      '-${Money.format(_refundsTotal)}'),
                  _isRow('finance.net_cash_from_sales'.tr(),
                      Money.format(_netSales),
                      bold: true, color: const Color(0xFF1F4E5F)),
                  _isRow('finance.minus_cash_expenses'.tr(),
                      '-${Money.format(_expensesTotal)}'),
                  _isRow('finance.minus_cash_drops_is'.tr(),
                      '-${Money.format(_dropsTotal)}'),
                  _isRow('finance.net_cash_flow'.tr(),
                      Money.format(_netSales - _expensesTotal - _dropsTotal),
                      bold: true,
                      color: (_netSales - _expensesTotal - _dropsTotal) >= 0
                          ? const Color(0xFF2E7D5B)
                          : const Color(0xFFB3261E)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text('finance.cash_movements'.tr(),
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Card(
            child: _dropRows.isEmpty
                ? Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('finance.no_cash_movements'.tr()))
                : ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _dropRows.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final d = _dropRows[i];
                      return ListTile(
                        leading: Icon(d.type == 'pickup'
                            ? Icons.attach_money_outlined
                            : Icons.money_off_csred_outlined),
                        title: Text(_dropLabel(d.type)),
                        subtitle: Text('${d.reason} • ${_fmt(d.createdAt)}'),
                        trailing: Text(
                            _dropSignedAmount(d),
                            style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: d.type == 'pickup'
                                    ? const Color(0xFF2E7D5B)
                                    : const Color(0xFFB3261E))),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 16),
          Text('finance.refunds_log'.tr(),
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Card(
            child: _refundRows.isEmpty
                ? Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('accountant.no_refunds'.tr()))
                : ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _refundRows.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final r = _refundRows[i];
                      return ListTile(
                        leading:
                            const Icon(Icons.undo, color: Color(0xFFB3261E)),
                        title: Text('${r.method} — ${r.reason}'),
                        subtitle: Text(_fmt(r.createdAt)),
                        trailing: Text(
                            'finance.negative_amount_egp'.tr(
                                namedArgs: {'amount': Money.format(r.amount)}),
                            style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFB3261E))),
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
    final netCash = _zCashSales - _zRefunds - _zCashDrops - _zExpenses;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('finance.z_report_date'.tr(namedArgs: {'date': dateStr}),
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
                  _isRow('finance.z_report_title'.tr(), dateStr),
                  _isRow('finance.z_orders'.tr(), '$_zOrderCount'),
                  const Divider(height: 16),
                  Text('finance.z_sales_by_method'.tr(),
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 14)),
                  const SizedBox(height: 8),
                  _isRow('accountant.cash'.tr(), Money.format(_zCashSales)),
                  _isRow('accountant.card'.tr(), Money.format(_zCardSales)),
                  _isRow('finance.z_wallet'.tr(), Money.format(_zWalletSales)),
                  _isRow('finance.z_total_sales'.tr(),
                      Money.format(_zCashSales + _zCardSales + _zWalletSales),
                      bold: true),
                  const SizedBox(height: 12),
                  _isRow('finance.z_minus_refunds'.tr(),
                      '-${Money.format(_zRefunds)}'),
                  _isRow('finance.kpi_net_sales'.tr(), Money.format(_zNet),
                      bold: true),
                  _isRow('finance.kpi_tax'.tr(), Money.format(_zTax)),
                  const Divider(height: 16),
                  Text('finance.z_shift_cash'.tr(),
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 14)),
                  const SizedBox(height: 8),
                  _isRow('finance.z_opening_cash'.tr(),
                      Money.format(_zOpeningCash)),
                  _isRow('finance.z_cash_drops'.tr(),
                      '-${Money.format(_zCashDrops)}'),
                  _isRow('finance.kpi_expenses'.tr(),
                      '-${Money.format(_zExpenses)}'),
                  _isRow('finance.z_expected_cash'.tr(),
                      Money.format(_zExpectedCash),
                      bold: true),
                  _isRow(
                      'finance.z_actual_cash'.tr(), Money.format(_zActualCash)),
                  _isRow('finance.diff'.tr(), Money.format(_zDifference),
                      bold: true,
                      color: _zDifference >= 0
                          ? const Color(0xFF2E7D5B)
                          : const Color(0xFFB3261E)),
                  const Divider(height: 16),
                  _isRow('finance.z_net_cash_daily'.tr(), Money.format(netCash),
                      bold: true,
                      color: netCash >= 0
                          ? const Color(0xFF2E7D5B)
                          : const Color(0xFFB3261E)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.picture_as_pdf),
                label: Text('finance.export_pdf'.tr()),
                onPressed: () async {
                  await _exportZReportPdf(dateStr, netCash);
                },
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.table_chart),
                label: Text('finance.export_csv'.tr()),
                onPressed: () async {
                  await _exportZReportCsv(dateStr, netCash);
                },
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.print),
                label: Text('finance.print_report'.tr()),
                onPressed: () {
                  final report = _zReportText(dateStr, netCash);
                  _showReportDialog(report);
                },
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.file_download),
                label: Text('finance.save_as_text'.tr()),
                onPressed: () async {
                  final report = _zReportText(dateStr, netCash);
                  await _saveZReportText(report);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _zReportText(String dateStr, int netCash) {
    final buf = StringBuffer();
    buf.writeln('finance.z_report_date'.tr(namedArgs: {'date': dateStr}));
    buf.writeln('=' * 40);
    buf.writeln('finance.z_orders_count'.tr(namedArgs: {'0': _zOrderCount.toString()}));
    buf.writeln('');
    buf.writeln('finance.z_sales_by_method'.tr());
    buf.writeln(
        '  ${'finance.payment_cash'.tr()} ${Money.format(_zCashSales)}');
    buf.writeln(
        '  ${'finance.payment_card'.tr()} ${Money.format(_zCardSales)}');
    buf.writeln(
        '  ${'finance.payment_wallet'.tr()} ${Money.format(_zWalletSales)}');
    buf.writeln(
        '  ${'finance.z_total_sales'.tr()}: ${Money.format(_zCashSales + _zCardSales + _zWalletSales)}');
    buf.writeln('');
    buf.writeln(
        '${'finance.z_minus_refunds'.tr()}: -${Money.format(_zRefunds)}');
    buf.writeln('${'finance.z_net_sales_label'.tr()} ${Money.format(_zNet)}');
    buf.writeln('${'finance.z_tax_collected'.tr()} ${Money.format(_zTax)}');
    buf.writeln('');
    buf.writeln('finance.z_shift_cash'.tr());
    buf.writeln(
        '  ${'finance.z_opening_cash'.tr()}: ${Money.format(_zOpeningCash)}');
    buf.writeln(
        '  ${'finance.z_cash_drops'.tr()}: -${Money.format(_zCashDrops)}');
    buf.writeln(
        '  ${'finance.z_minus_expenses'.tr()}: -${Money.format(_zExpenses)}');
    buf.writeln(
        '  ${'finance.z_expected_cash'.tr()}: ${Money.format(_zExpectedCash)}');
    buf.writeln(
        '  ${'finance.z_actual_cash'.tr()}: ${Money.format(_zActualCash)}');
    buf.writeln('  ${'finance.diff'.tr()}: ${Money.format(_zDifference)}');
    buf.writeln('');
    buf.writeln('${'finance.z_net_cash_daily'.tr()}: ${Money.format(netCash)}');
    buf.writeln('finance.amount_in_words_ar'
        .tr(namedArgs: {'amount': AmountInWords.arabic(netCash)}));
    buf.writeln('finance.amount_in_words_en'
        .tr(namedArgs: {'amount': AmountInWords.english(netCash)}));
    buf.writeln('');
    buf.writeln(' ${'finance.footer'.tr()}');
    return buf.toString();
  }

  void _showReportDialog(String report) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('finance.z_report_title'.tr()),
        content: SizedBox(
          width: 400,
          height: 400,
          child: SingleChildScrollView(
            child: Text(report,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('common.close'.tr())),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('common.done'.tr()),
          ),
        ],
      ),
    );
  }

  Future<void> _saveZReportText(String report) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final now = DateTime.now();
      final stamp = '${now.year}${now.month.toString().padLeft(2, '0')}'
          '${now.day.toString().padLeft(2, '0')}_'
          '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
      final file = File(p.join(dir.path, 'pos_z_report_$stamp.txt'));
      await file.writeAsString(report);
      if (mounted) {
        AppToast.success(
            context, 'finance.report_saved'.tr(namedArgs: {'path': file.path}));
      }
    } catch (e) {
      if (mounted) _snack('$e');
    }
  }

  String _csvCell(String? value) {
    final v = value ?? '';
    if (v.contains(',') ||
        v.contains('"') ||
        v.contains('\n') ||
        v.contains('\r')) {
      return '"${v.replaceAll('"', '""')}"';
    }
    return v;
  }

  String _egpCsv(int v) {
    final sign = v < 0 ? '-' : '';
    final a = v.abs();
    return '$sign${a ~/ 100}.${(a % 100).toString().padLeft(2, '0')}';
  }

  String _buildZReportCsv(String dateStr, int netCash) {
    final b = StringBuffer();
    void row(List<String> cells) => b.writeln(cells.map(_csvCell).join(','));

    row(['PureSip POS', 'finance.csv.z_report'.tr(), dateStr]);
    row(['finance.csv.orders'.tr(), _zOrderCount.toString()]);
    row([]);
    row([
      'finance.csv.section'.tr(),
      'finance.csv.label'.tr(),
      'finance.csv.amount_egp'.tr()
    ]);
    final sum = 'finance.csv.summary'.tr();
    row([
      sum,
      'finance.csv.gross_sales'.tr(),
      _egpCsv(_zCashSales + _zCardSales + _zWalletSales)
    ]);
    row([sum, 'finance.csv.refunds'.tr(), _egpCsv(-_zRefunds)]);
    row([sum, 'finance.csv.net_sales'.tr(), _egpCsv(_zNet)]);
    row([sum, 'finance.csv.tax_collected'.tr(), _egpCsv(_zTax)]);
    row([sum, 'finance.csv.opening_cash'.tr(), _egpCsv(_zOpeningCash)]);
    row([sum, 'finance.csv.cash_drops'.tr(), _egpCsv(-_zCashDrops)]);
    row([sum, 'finance.csv.expenses'.tr(), _egpCsv(-_zExpenses)]);
    row([sum, 'finance.csv.expected_cash'.tr(), _egpCsv(_zExpectedCash)]);
    row([sum, 'finance.csv.actual_cash'.tr(), _egpCsv(_zActualCash)]);
    row([sum, 'finance.csv.difference'.tr(), _egpCsv(_zDifference)]);
    row([sum, 'finance.csv.net_daily_cash'.tr(), _egpCsv(netCash)]);
    row([]);
    final byMethod = 'finance.z_sales_by_method'.tr();
    row([byMethod, 'finance.csv.label'.tr(), 'finance.csv.amount_egp'.tr()]);
    row([byMethod, 'accountant.cash'.tr(), _egpCsv(_zCashSales)]);
    row([byMethod, 'accountant.card'.tr(), _egpCsv(_zCardSales)]);
    row([byMethod, 'finance.z_wallet'.tr(), _egpCsv(_zWalletSales)]);
    row([]);
    if (_salesByTable.isNotEmpty) {
      final byTable = 'finance.sales_by_table'.tr();
      row([byTable, 'finance.csv.table'.tr(), 'finance.csv.amount_egp'.tr()]);
      for (final t in _salesByTable) {
        row([byTable, '${t['tableName']}', _egpCsv(t['amount'] as int)]);
      }
      row([]);
    }
    if (_topItems.isNotEmpty) {
      final top = 'finance.top_profitable_items'.tr();
      row([
        top,
        'finance.csv.item'.tr(),
        'finance.csv.qty'.tr(),
        'finance.csv.revenue_egp'.tr(),
        'finance.csv.cost_egp'.tr(),
        'finance.csv.profit_egp'.tr()
      ]);
      for (final it in _topItems) {
        row([
          top,
          '${it['name']}',
          '${it['qty']}',
          _egpCsv(it['revenue'] as int),
          _egpCsv(it['cost'] as int),
          _egpCsv(it['profit'] as int)
        ]);
      }
      row([]);
    }
    if (_expenseRows.isNotEmpty) {
      final exp = 'finance.expense_log'.tr();
      row([
        exp,
        'finance.csv.date'.tr(),
        'finance.expense_category'.tr(),
        'finance.csv.description'.tr(),
        'finance.csv.amount_egp'.tr()
      ]);
      for (final e in _expenseRows) {
        row([
          exp,
          e.createdAt.toLocal().toIso8601String(),
          e.category,
          e.description,
          _egpCsv(e.amount)
        ]);
      }
      row([]);
    }
    if (_dropRows.isNotEmpty) {
      final drops = 'finance.cash_movements'.tr();
      row([
        drops,
        'finance.csv.date'.tr(),
        'finance.movement_type'.tr(),
        'finance.reason'.tr(),
        'finance.csv.amount_egp'.tr()
      ]);
      for (final d in _dropRows) {
        row([
          drops,
          d.createdAt.toLocal().toIso8601String(),
          _dropLabel(d.type),
          d.reason,
          _egpCsv(d.type == 'pickup' ? -d.amount : d.amount)
        ]);
      }
      row([]);
    }
    if (_refundRows.isNotEmpty) {
      final ref = 'finance.refunds_log'.tr();
      row([
        ref,
        'finance.csv.date'.tr(),
        'finance.csv.order'.tr(),
        'finance.csv.method'.tr(),
        'finance.reason'.tr(),
        'finance.csv.amount_egp'.tr()
      ]);
      for (final r in _refundRows) {
        row([
          ref,
          r.createdAt.toLocal().toIso8601String(),
          r.orderId,
          r.method,
          r.reason,
          _egpCsv(r.amount)
        ]);
      }
    }
    return b.toString();
  }

  Future<void> _exportZReportCsv(String dateStr, int netCash) async {
    final csv = '\uFEFF${_buildZReportCsv(dateStr, netCash)}';
    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'Z_Report_$dateStr.csv'));
    await file.writeAsString(csv, encoding: utf8);
    if (!mounted) return;
    _snack('finance.csv_saved'.tr(namedArgs: {'path': file.path}));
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
            pw.Text('finance.z_report_date'.tr(namedArgs: {'date': dateStr}),
                style:
                    pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 8),
            pw.Text(
                'finance.z_orders_count'.tr(namedArgs: {'0': _zOrderCount.toString()})),
            pw.SizedBox(height: 16),
            pw.Text('finance.z_sales_by_method'.tr(),
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.Text(
                '  ${'finance.payment_cash'.tr()} ${Money.format(_zCashSales)}'),
            pw.Text(
                '  ${'finance.payment_card'.tr()} ${Money.format(_zCardSales)}'),
            pw.Text(
                '  ${'finance.payment_wallet'.tr()} ${Money.format(_zWalletSales)}'),
            pw.Text(
                '  ${'finance.z_total_sales'.tr()}: ${Money.format(_zCashSales + _zCardSales + _zWalletSales)}',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 8),
            pw.Text(
                '${'finance.z_minus_refunds'.tr()}: -${Money.format(_zRefunds)}'),
            pw.Text(
                '${'finance.z_net_sales_label'.tr()} ${Money.format(_zNet)}',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.Text(
                '${'finance.z_tax_collected'.tr()}: ${Money.format(_zTax)}'),
            pw.SizedBox(height: 16),
            pw.Text('finance.z_shift_cash'.tr(),
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.Text(
                '  ${'finance.z_opening_cash'.tr()}: ${Money.format(_zOpeningCash)}'),
            pw.Text(
                '${'finance.z_cash_drops'.tr()}: -${Money.format(_zCashDrops)}'),
            pw.Text(
                '${'finance.z_expenses'.tr()}: -${Money.format(_zExpenses)}'),
            pw.Text(
                '  ${'finance.z_expected_cash'.tr()}: ${Money.format(_zExpectedCash)}',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.Text(
                '  ${'finance.z_actual_cash'.tr()}: ${Money.format(_zActualCash)}'),
            pw.Text(
                '  ${'finance.z_net_cash_daily'.tr()}: ${Money.format(netCash)}',
                style: pw.TextStyle(
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColor.fromInt(
                        netCash >= 0 ? 0xFF2E7D5B : 0xFFB3261E))),
            pw.Text('finance.amount_in_words_ar'
                .tr(namedArgs: {'amount': AmountInWords.arabic(netCash)})),
            pw.Text('finance.amount_in_words_en'
                .tr(namedArgs: {'amount': AmountInWords.english(netCash)})),
            pw.SizedBox(height: 24),
            pw.Text('finance.footer'.tr(),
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
        title: Text('finance.report_exported'.tr()),
        content:
            Text('finance.report_saved'.tr(namedArgs: {'path': file.path})),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('common.done'.tr())),
        ],
      ),
    );
  }

  Widget _th(String text) {
    return Text(text,
        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12));
  }

  Widget _td(String text) {
    return Text(text,
        style: const TextStyle(fontSize: 12),
        maxLines: 1,
        overflow: TextOverflow.ellipsis);
  }

  Widget _dw(Widget child) {
    return child;
  }

  Widget _diffText(int diff) {
    if (diff == 0) return const Text('0');
    final prefix = diff >= 0 ? '+' : '-';
    return Text('$prefix${Money.format(diff.abs())}',
        style: TextStyle(
            color:
                diff >= 0 ? const Color(0xFF2E7D5B) : const Color(0xFFB3261E),
            fontWeight: FontWeight.w700));
  }

  Widget _isRow(String label, String value, {bool bold = false, Color? color}) {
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
