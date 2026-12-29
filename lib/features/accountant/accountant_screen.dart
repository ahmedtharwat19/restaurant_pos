import 'dart:convert';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../core/session.dart';
import '../../core/network/protocol.dart';
import '../../core/network/snapshot.dart';
import '../../core/utils/money.dart';
import '../../core/utils/amount_in_words.dart';
import '../../core/utils/toast.dart';
import '../../core/widgets/app_brand.dart';
import '../../core/widgets/language_button.dart';
import '../../core/widgets/session_actions.dart';
import '../setup/recipe_entry.dart'
    if (dart.library.js_interop) '../setup/recipe_entry_web.dart';

class AccountantScreen extends ConsumerStatefulWidget {
  const AccountantScreen({super.key});
  @override
  ConsumerState<AccountantScreen> createState() => _AccState();
}

class _AccState extends ConsumerState<AccountantScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tab;
  SnapshotData _snap = SnapshotData();
  ValueNotifier<Map<String, dynamic>?>? _live;
  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 4, vsync: this);
    _live = liveSnapshot(ref.read(wsClientProvider));
    _live?.addListener(_onSnapshot);
    _load();
  }

  void _onSnapshot() {
    final v = _live?.value;
    if (!mounted || v == null) return;
    setState(() => _snap = SnapshotData.fromJson(v));
  }

  @override
  void dispose() {
    _live?.removeListener(_onSnapshot);
    _tab.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final snap = await loadSnapshot(ref);
    if (mounted) setState(() => _snap = snap);
  }

  @override
  Widget build(BuildContext context) {
    // ignore: avoid_print
    print('[ACCOUNTANT_SCREEN] build');
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          const AppLogo(size: 32),
          const SizedBox(width: 10),
          Text('accountant.title'.tr()),
        ]),
        actions: [
          IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'common.refresh'.tr(),
              onPressed: _load),
          const LanguageMenuButton(),
          const SessionActions(),
        ],
        bottom: TabBar(controller: _tab, tabs: [
          Tab(text: 'accountant.tab_summary'.tr()),
          Tab(text: 'accountant.tab_expenses'.tr()),
          Tab(text: 'accountant.tab_refunds'.tr()),
          Tab(text: 'accountant.tab_orders'.tr()),
        ]),
      ),
      body: TabBarView(controller: _tab, children: [
        _summaryTab(),
        _expensesTab(),
        _refundsTab(),
        _ordersTab(),
      ]),
    );
  }

  Widget _ordersTab() {
    final orders = <Map<String, dynamic>>[
      ..._snap.openOrders,
      ..._snap.paidOrders
    ];
    if (orders.isEmpty) {
      return Center(child: Text('accountant.no_orders'.tr()));
    }
    return ListView(children: [
      for (final o in orders)
        Card(
            child: ListTile(
          title: Text('${o['orderNo'] ?? o['id']} · ${o['status']}'),
          subtitle: Text(
              '${o['tableId'] ?? '—'} · ${(o['items'] as List? ?? []).length} '
              '${'waiter.items_count'.tr()} · ${Money.format(o['total'] as int)}'),
          trailing: o['status'] == 'open'
              ? Chip(
                  label: Text('accountant.status_open'.tr()),
                  visualDensity: VisualDensity.compact)
              : null,
        )),
    ]);
  }

  Widget _summaryTab() {
    final total =
        _snap.payments.fold<int>(0, (a, p) => a + (p['amount'] as int));
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(children: [
        Card(
          child: Column(
            children: [
              ListTile(
                title: Text('accountant.total_payments'.tr()),
                trailing: Text(Money.format(total)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('finance.amount_in_words_ar'.tr(
                        namedArgs: {'amount': AmountInWords.arabic(total)})),
                    Text('finance.amount_in_words_en'.tr(
                        namedArgs: {'amount': AmountInWords.english(total)})),
                  ],
                ),
              ),
            ],
          ),
        ),
        Card(
            child: ListTile(
                title: Text('accountant.payments_count'.tr()),
                trailing: Text('${_snap.payments.length}'))),
        const SizedBox(height: 16),
        Card(
          child: ListTile(
            leading:
                const Icon(Icons.restaurant_menu, color: Color(0xFF2E7D5B)),
            title: Text('accountant.costs_title'.tr()),
            subtitle: Text('accountant.costs_subtitle'.tr()),
            trailing: Icon(
              context.locale.languageCode.startsWith('ar')
                  ? Icons.chevron_left
                  : Icons.chevron_right,
            ),
            onTap: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const RecipeScreen())),
          ),
        ),
      ]),
    );
  }

  Widget _expensesTab() => _snap.expenses.isEmpty
      ? Center(child: Text('accountant.no_expenses'.tr()))
      : ListView(children: [
          for (final e in _snap.expenses)
            ListTile(
              title: Text('${e['category']}'),
              subtitle: Text(
                  '${e['description']} • ${'accountant.status_label'.tr()}: ${e['status']}'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(Money.format(e['amount'] as int)),
                  if (e['status'] == 'pending') ...[
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      onPressed: () => _approveExpense(e['id'] as String),
                      child: Text('common.ok'.tr()),
                    ),
                  ],
                ],
              ),
            ),
        ]);

  Widget _refundsTab() => Column(children: [
        Expanded(
          child: _snap.refunds.isEmpty
              ? Center(child: Text('accountant.no_refunds'.tr()))
              : ListView(children: [
                  for (final r in _snap.refunds)
                    ListTile(
                      title: Text(
                          '${'accountant.tab_refunds'.tr()} ${r['method']} — '
                          '${Money.format(r['amount'] as int)}'),
                      subtitle: Text('${r['reason'] ?? ''}'.isEmpty
                          ? '—'
                          : '${r['reason']}'),
                      trailing: Text('${r['createdAt'] ?? ''}'.length >= 16
                          ? '${r['createdAt']}'.substring(0, 16)
                          : ''),
                    ),
                ]),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton.icon(
            icon: const Icon(Icons.undo),
            label: Text('accountant.create_refund'.tr()),
            onPressed: _showRefundDialog,
          ),
        ),
      ]);

  Future<void> _showRefundDialog() async {
    final paidOrders = _snap.paidOrders;
    if (paidOrders.isEmpty) {
      AppToast.warning(context, 'accountant.no_paid_orders'.tr());
      return;
    }
    String? orderId = paidOrders.first['id'] as String;
    final paymentsForOrder = _snap.payments
        .where((p) => p['orderId'] == orderId)
        .toList();
    if (paymentsForOrder.isEmpty) {
      AppToast.warning(context, 'accountant.no_payments_for_order'.tr());
      return;
    }
    String? paymentId = paymentsForOrder.first['id'] as String;
    String method = paymentsForOrder.first['method'] as String? ?? 'cash';
    final amountCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('accountant.refund_title'.tr()),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButton<String>(
              value: orderId,
              isExpanded: true,
              items: [
                for (final o in paidOrders)
                  DropdownMenuItem(
                      value: o['id'] as String,
                      child: Text(
                          '#${o['orderNo']} — ${Money.format(o['total'] as int)}'))
              ],
              onChanged: (v) {
                if (v == null) return;
                final pays = _snap.payments
                    .where((p) => p['orderId'] == v)
                    .toList();
                setDialogState(() {
                  orderId = v;
                  if (pays.isNotEmpty) {
                    paymentId = pays.first['id'] as String;
                    method = pays.first['method'] as String? ?? 'cash';
                  }
                });
              },
            ),
            DropdownButton<String>(
              value: paymentId,
              isExpanded: true,
              items: paymentsForOrder
                  .where((p) => p['orderId'] == orderId)
                  .map((p) => DropdownMenuItem(
                      value: p['id'] as String,
                      child: Text(
                          '${p['method']} — ${Money.format(p['amount'] as int)}')))
                  .toList(),
              onChanged: (v) {
                if (v == null) return;
                setDialogState(() {
                  paymentId = v;
                  final p = paymentsForOrder
                      .firstWhere((x) => x['id'] == v);
                  method = p['method'] as String? ?? 'cash';
                });
              },
            ),
            TextField(
              controller: amountCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration:
                  InputDecoration(labelText: 'accountant.refund_amount'.tr()),
            ),
            TextField(
                controller: reasonCtrl,
                decoration: InputDecoration(
                    labelText: 'accountant.refund_reason'.tr())),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('common.cancel'.tr())),
            FilledButton(
              onPressed: () async {
                final amount = Money.parseOrNull(amountCtrl.text) ?? 0;
                if (amount <= 0 || orderId == null || paymentId == null) return;
                final ws = ref.read(wsClientProvider);
                final userId = ref.read(currentUserIdProvider);
                if (ws == null || userId == null) return;
                final req = const Uuid().v4();
                final res = await ws.sendCommand(
                    jsonEncode({
                      'kind': 'command',
                      'type': Cmd.createRefund,
                      'requestId': req,
                      'userId': userId,
                      'payload': {
                        'orderId': orderId,
                        'paymentId': paymentId,
                        'amount': amount,
                        'method': method,
                        'reason': reasonCtrl.text
                      }
                    }),
                    req);
                final ok = res is Map && res['error'] == null;
                if (ctx.mounted && ok) Navigator.pop(ctx);
                if (mounted) {
                  if (ok) {
                    AppToast.success(context, 'accountant.refund_success'.tr());
                  } else {
                    AppToast.error(context,
                        '${'accountant.refund_failed'.tr()}: ${res is Map ? res['error'] : ''}');
                  }
                  if (ok) await _load();
                }
              },
              child: Text('accountant.refund_execute'.tr()),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _approveExpense(String expenseId) async {
    final ws = ref.read(wsClientProvider);
    final userId = ref.read(currentUserIdProvider);
    if (ws == null || userId == null) return;
    final req = const Uuid().v4();
    final res = await ws.sendCommand(
      jsonEncode({
        'kind': 'command',
        'type': Cmd.approveExpense,
        'requestId': req,
        'userId': userId,
        'payload': {'id': expenseId},
      }),
      req,
    );
    final ok = res is Map && res['error'] == null;
    if (mounted) {
      if (ok) {
        AppToast.success(context, 'accountant.expense_approved'.tr());
      } else {
        AppToast.error(context,
            '${'accountant.expense_approve_failed'.tr()}: ${res is Map ? res['error'] : ''}');
      }
      if (ok) await _load();
    }
  }
}
