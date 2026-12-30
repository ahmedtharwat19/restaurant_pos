import 'dart:convert';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../bootstrap.dart';
import '../../core/network/protocol.dart';
import '../../core/utils/money.dart';
import '../../core/utils/toast.dart';
import '../../core/widgets/app_brand.dart';

/// شاشة إدارة المخزون: عرض المكونات، مستويات المخزون، إضافة/صرف مخزون.
class StockScreen extends ConsumerStatefulWidget {
  const StockScreen({super.key});

  @override
  ConsumerState<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends ConsumerState<StockScreen> {
  bool _loading = true;
  List<Map<String, dynamic>> _ingredients = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = ref.read(databaseProvider);
    final rows = await (db.select(db.ingredients)
          ..orderBy([(t) => OrderingTerm.asc(t.name)]))
        .get();
    if (!mounted) return;
    setState(() {
      _ingredients = [
        for (final r in rows)
          {
            'id': r.id,
            'name': r.name,
            'unit': r.unit,
            'costPerUnit': r.costPerUnit,
            'currentStock': r.currentStock,
            'minStock': r.minStock,
            'isActive': r.isActive,
          }
      ];
      _loading = false;
    });
  }

  Future<void> _adjustStock(
      String ingredientId, int currentStock, int delta, String type) async {
    final ws = ref.read(wsClientProvider);
    final userId = ref.read(currentUserIdProvider);
    if (ws == null || userId == null) return;
    final typeCmd = type == 'in' ? Cmd.stockIn : Cmd.stockOut;
    final reqId = const Uuid().v4();
    final res = await ws.sendCommand(
      jsonEncode({
        'kind': 'command',
        'requestId': reqId,
        'userId': userId,
        'type': typeCmd,
        'payload': {
          'ingredientId': ingredientId,
          'delta': delta,
          'reason': type == 'in' ? 'stock.add'.tr() : 'stock.deduct'.tr(),
        },
      }),
      reqId,
    );
    if (!mounted) return;
    if (res is Map && res['error'] == null) {
      _showSnack(type == 'in' ? 'stock.added'.tr() : 'stock.deducted'.tr());
      await _load();
    } else {
      _showSnack(
          res is Map ? '${res['error']}' : 'stock.operation_failed'.tr());
    }
  }

  void _showAdjustDialog(Map<String, dynamic> ing) {
    final ctrl = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('stock.edit_stock'.tr(namedArgs: {'name': '${ing['name']}'})),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('stock.current_stock'
                .tr(namedArgs: {'0': ing['currentStock'], '1': ing['unit']})),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'stock.quantity'.tr(),
                hintText: 'stock.quantity_hint'.tr(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('common.cancel'.tr())),
          FilledButton.tonal(
            onPressed: () {
              final d = int.tryParse(ctrl.text.trim()) ?? 0;
              if (d <= 0) return;
              Navigator.pop(ctx);
              _adjustStock(
                  ing['id'] as String, ing['currentStock'] as int, d, 'in');
            },
            child: Text('stock.add'.tr()),
          ),
          FilledButton(
            onPressed: () {
              final d = int.tryParse(ctrl.text.trim()) ?? 0;
              if (d <= 0) return;
              Navigator.pop(ctx);
              _adjustStock(
                  ing['id'] as String, ing['currentStock'] as int, d, 'out');
            },
            child: Text('stock.deduct'.tr()),
          ),
        ],
      ),
    );
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    AppToast.show(context, message: msg);
  }

  bool _isLowStock(Map<String, dynamic> ing) =>
      (ing['currentStock'] as int) <= (ing['minStock'] as int);

  @override
  Widget build(BuildContext context) {
    // ignore: avoid_print
    print('[STOCK_SCREEN] build');
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          const AppLogo(size: 32),
          const SizedBox(width: 10),
          Text('stock.title'.tr()),
        ]),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _ingredients.isEmpty
              ? Center(child: Text('stock.no_ingredients'.tr()))
              : Column(
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      color: const Color(0xFFFFF3E0),
                      child: Text(
                        'stock.low_stock_warning'.tr(),
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFFB26A00)),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    Expanded(
                      child: ListView.builder(
                        itemCount: _ingredients.length,
                        itemBuilder: (context, i) {
                          final ing = _ingredients[i];
                          final low = _isLowStock(ing);
                          return Card(
                            margin: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 4),
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: low
                                    ? const Color(0xFFFDECEA)
                                    : const Color(0xFFEAF2F5),
                                child: Text(
                                  '${ing['currentStock']}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: low
                                        ? const Color(0xFFB3261E)
                                        : const Color(0xFF1F4E5F),
                                  ),
                                ),
                              ),
                              title: Text(
                                '${ing['name']}',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: low ? const Color(0xFFB3261E) : null,
                                ),
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('stock.unit_cost'.tr(namedArgs: {
                                    'unit': ing['unit'],
                                    'cost':
                                        Money.format(ing['costPerUnit'] as int)
                                  })),
                                  if (low)
                                    Text(
                                      'stock.low_stock_alert'.tr(),
                                      style: TextStyle(
                                          fontSize: 11,
                                          color: Color(0xFFB3261E),
                                          fontWeight: FontWeight.w600),
                                    ),
                                ],
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.add_circle_outline,
                                        color: Color(0xFF2E7D5B)),
                                    onPressed: () => _showAdjustDialog(ing),
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                        Icons.remove_circle_outline,
                                        color: Color(0xFFB3261E)),
                                    onPressed: () => _showAdjustDialog(ing),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
    );
  }
}
