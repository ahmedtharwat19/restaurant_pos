import 'dart:convert';

import 'package:drift/drift.dart' hide Column;
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bootstrap.dart';
import '../../core/localization/entity_names.dart';
import '../../core/utils/money.dart';
import '../../core/utils/toast.dart';

class OrderHistoryScreen extends ConsumerStatefulWidget {
  const OrderHistoryScreen({super.key});

  @override
  ConsumerState<OrderHistoryScreen> createState() => _OrderHistoryScreenState();
}

class _OrderHistoryScreenState extends ConsumerState<OrderHistoryScreen> {
  List<Map<String, dynamic>> _orders = [];
  List<Map<String, dynamic>> _printers = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = ref.read(databaseProvider);
    final orders = await (db.select(db.orders)
          ..where((t) => t.status.isIn(['closed', 'paid']))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .get();
    final printers = await (db.select(db.printers)
          ..where((t) => t.isActive.equals(true)))
        .get();
    final tables = await db.select(db.diningTables).get();
    final tableNames = {for (final t in tables) t.id: t.name};
    final allItems = await db.select(db.orderItems).get();
    if (!mounted) return;
    setState(() {
      _orders = orders.map((o) {
        final items = [
          for (final it in allItems)
            if (it.orderId == o.id && it.status != 'cancelled')
              {
                'menuItemId': it.menuItemId,
                'name': it.nameSnapshot,
                'qty': it.qty,
              },
        ];
        return {
          'id': o.id,
          'orderNo': o.orderNo,
          'orderType': o.orderType,
          'tableId': o.tableId,
          'tableName': o.tableId == null ? null : tableNames[o.tableId],
          'total': o.total,
          'createdAt': o.createdAt,
          'status': o.status,
          'items': items,
        };
      }).toList();
      _printers = printers
          .map((p) => {
                'id': p.id,
                'name': p.name,
                'address': p.address,
              })
          .toList();
      _loading = false;
    });
  }

  Future<void> _reprint(String orderId) async {
    if (_printers.isEmpty) {
      AppToast.warning(context, 'order_history.no_printer'.tr());
      return;
    }
    final printSvc = ref.read(printServiceProvider);
    if (printSvc == null) {
      AppToast.error(context, 'order_history.print_service_unavailable'.tr());
      return;
    }
    final db = ref.read(databaseProvider);
    final cpRow = await (db.select(db.settings)
          ..where((t) => t.key.equals('cashierPrinterId')))
        .getSingleOrNull();
    String? cpId;
    if (cpRow != null) {
      try {
        cpId = jsonDecode(cpRow.valueJson) as String;
      } catch (_) {}
    }
    String? printerId;
    if (cpId != null && _printers.any((p) => p['id'] == cpId)) {
      printerId = cpId;
    } else if (_printers.length == 1) {
      printerId = _printers.first['id'] as String;
    } else {
      if (!mounted) return;
      printerId = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('order_history.select_printer'.tr()),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final p in _printers)
                ListTile(
                  title: Text(p['name'] as String),
                  subtitle: Text(p['address'] as String? ?? ''),
                  onTap: () => Navigator.pop(ctx, p['id'] as String),
                ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('common.cancel'.tr())),
          ],
        ),
      );
      if (printerId == null) return;
    }
    try {
      await printSvc.enqueueReceipt(orderId, printerId);
      if (!mounted) return;
      AppToast.success(context, 'order_history.reprint_queued'.tr());
    } catch (e) {
      if (!mounted) return;
      AppToast.error(context, '${'order_history.reprint_failed'.tr()}: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.locale.languageCode;
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(
          'order_history.title'.tr(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: _orders.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.receipt_long, size: 64, color: Colors.grey),
                  const SizedBox(height: 16),
                  Text('order_history.no_orders'.tr()),
                ],
              ),
            )
          : ListView.builder(
              itemCount: _orders.length,
              itemBuilder: (ctx, i) {
                final o = _orders[i];
                final total = Money.format(o['total'] as int);
                final created = (o['createdAt'] as DateTime);
                final table = o['tableId'] as String?;
                final tableLabel = table == null
                    ? null
                    : tableDisplayName(
                        table,
                        (o['tableName'] as String?) ?? '',
                        lang,
                      );
                final items = (o['items'] as List? ?? const []);
                return Card(
                  margin:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: ListTile(
                    leading: const Icon(Icons.receipt, color: Colors.blueGrey),
                    title: Text(
                      '${'order_history.order_no'.tr()}: ${o['orderNo']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    isThreeLine: true,
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${created.year}/${created.month.toString().padLeft(2, '0')}/${created.day.toString().padLeft(2, '0')} '
                          '${created.hour.toString().padLeft(2, '0')}:${created.minute.toString().padLeft(2, '0')}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        if (tableLabel != null && tableLabel.isNotEmpty)
                          Text(
                            '${'order_history.table'.tr()}: $tableLabel',
                            style: const TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w500),
                          ),
                        if (items.isNotEmpty)
                          Text(
                            [
                              for (final raw in items)
                                if (raw is Map)
                                  '${itemDisplayName('${raw['menuItemId'] ?? ''}', '${raw['name'] ?? ''}', lang)} × ${raw['qty'] ?? 1}',
                            ].join(', '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                        Text(
                          '${'order_history.total'.tr()}: ${'finance.amount_egp'.tr(namedArgs: {
                                'amount': total
                              })}',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            color: Color(0xFF163247),
                          ),
                        ),
                      ],
                    ),
                    trailing: IconButton(
                      tooltip: 'order_history.reprint'.tr(),
                      icon: const Icon(Icons.print, size: 20),
                      onPressed: () => _reprint(o['id'] as String),
                    ),
                  ),
                );
              },
            ),
    );
  }
}
