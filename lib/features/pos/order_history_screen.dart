import 'package:drift/drift.dart' hide Column;
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bootstrap.dart';
import '../../core/utils/money.dart';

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
          ..where((t) => t.type.equals('network')))
        .get();
    if (!mounted) return;
    setState(() {
      _orders = orders.map((o) => {
        'id': o.id,
        'orderNo': o.orderNo,
        'orderType': o.orderType,
        'tableId': o.tableId,
        'total': o.total,
        'createdAt': o.createdAt,
        'status': o.status,
      }).toList();
      _printers = printers.map((p) => {
        'id': p.id,
        'name': p.name,
        'address': p.address,
      }).toList();
      _loading = false;
    });
  }

  Future<void> _reprint(String orderId) async {
    if (_printers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('order_history.no_printer'.tr())),
      );
      return;
    }
    final printerId = _printers.first['id'] as String;
    final printSvc = ref.read(printServiceProvider);
    if (printSvc == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('order_history.print_service_unavailable'.tr())),
      );
      return;
    }
    try {
      await printSvc.enqueueReceipt(orderId, printerId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('order_history.reprint_queued'.tr())),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${'order_history.reprint_failed'.tr()}: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text('order_history.title'.tr()),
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
                return Card(
                  margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: ListTile(
                    leading: const Icon(Icons.receipt, color: Colors.blueGrey),
                    title: Text('${'order_history.order_no'.tr()}: ${o['orderNo']}'),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${created.year}/${created.month.toString().padLeft(2, '0')}/${created.day.toString().padLeft(2, '0')} '
                          '${created.hour.toString().padLeft(2, '0')}:${created.minute.toString().padLeft(2, '0')}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        if (table != null)
                          Text(
                            '${'order_history.table'.tr()}: $table',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                          ),
                        Text(
                          '${'order_history.total'.tr()}: $total EGP',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            color: Color(0xFF163247),
                          ),
                        ),
                      ],
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton.icon(
                          icon: const Icon(Icons.print, size: 18),
                          label: Text('order_history.reprint'.tr()),
                          onPressed: () => _reprint(o['id'] as String),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}
