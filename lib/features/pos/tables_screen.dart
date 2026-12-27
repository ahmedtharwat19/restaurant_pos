import 'dart:convert';

import 'package:drift/drift.dart' hide Column;
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../bootstrap.dart';
import '../../core/network/protocol.dart';
import '../../core/widgets/app_brand.dart';
import '../../core/utils/toast.dart';
import 'pos_screen.dart';

/// Live table board backed by Drift streams and host SET_TABLE_STATUS command.
class TablesScreen extends ConsumerStatefulWidget {
  const TablesScreen({super.key});

  @override
  ConsumerState<TablesScreen> createState() => _TablesScreenState();
}

class _TablesScreenState extends ConsumerState<TablesScreen> {
  String _q = '';
  String? _area;

  Future<void> _setStatus(DiningTable t, String status) async {
    final ws = ref.read(wsClientProvider);
    final userId = ref.read(currentUserIdProvider);
    if (ws == null || userId == null) {
      _snack('auth.login_first'.tr());
      return;
    }
    final req = const Uuid().v4();
    final res = await ws.sendCommand(
      jsonEncode({
        'kind': 'command',
        'requestId': req,
        'userId': userId,
        'type': Cmd.setTableStatus,
        'payload': {'tableId': t.id, 'status': status},
      }),
      req,
    );
    if (res is Map && res['error'] != null) {
      _snack('${res['error']}');
      return;
    }
    _snack('tables.change_status'.tr(args: [t.name]));
  }

  void _snack(String msg) {
    if (!mounted) return;
    AppToast.show(context, message: msg);
  }

  @override
  Widget build(BuildContext context) {
    // ignore: avoid_print
    print('[TABLES_SCREEN] build');
    final db = ref.watch(databaseProvider);
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          const AppLogo(size: 32),
          const SizedBox(width: 10),
          Text('tables.title'.tr()),
        ]),
        actions: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: FilledButton.icon(
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const PosScreen())),
              icon: const Icon(Icons.point_of_sale),
              label: Text('pos.goto_pos'.tr()),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    decoration: InputDecoration(
                      hintText: 'tables.search_table'.tr(),
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (v) =>
                        setState(() => _q = v.trim().toLowerCase()),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: StreamBuilder<List<DiningTable>>(
              stream: (db.select(db.diningTables)
                    ..orderBy([(t) => OrderingTerm.asc(t.name)]))
                  .watch(),
              builder: (context, snap) {
                var tables = snap.data ?? const <DiningTable>[];
                final areas = tables
                    .map((t) => t.area)
                    .whereType<String>()
                    .toSet()
                    .toList()
                  ..sort();
                if (_area != null) {
                  tables = tables.where((t) => t.area == _area).toList();
                }
                if (_q.isNotEmpty) {
                  tables = tables
                      .where((t) => t.name.toLowerCase().contains(_q))
                      .toList();
                }
                if (tables.isEmpty) {
                  return Center(child: Text('tables.no_matching'.tr()));
                }
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (areas.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Wrap(
                          spacing: 8,
                          children: [
                            ChoiceChip(
                              label: Text('tables.all_areas'.tr()),
                              selected: _area == null,
                              onSelected: (_) => setState(() => _area = null),
                            ),
                            for (final a in areas)
                              ChoiceChip(
                                label: Text(a),
                                selected: _area == a,
                                onSelected: (_) => setState(() => _area = a),
                              ),
                          ],
                        ),
                      ),
                    LayoutBuilder(builder: (context, c) {
                      final cross =
                          c.maxWidth > 1100 ? 5 : (c.maxWidth > 700 ? 3 : 2);
                      return GridView.count(
                        crossAxisCount: cross,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        childAspectRatio: 1.35,
                        children: [
                          for (final t in tables)
                            _TableCard(
                              table: t,
                              onTap: () => _showStatusSheet(t),
                            ),
                        ],
                      );
                    }),
                    const BrandFooter(),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showStatusSheet(DiningTable t) async {
    final status = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('tables.change_status'.tr(args: [t.name]),
                  style: Theme.of(ctx)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              for (final s in ['available', 'occupied', 'reserved', 'cleaning'])
                ListTile(
                  leading: CircleAvatar(
                      backgroundColor: _statusColor(s).withValues(alpha: 0.15),
                      child:
                          Icon(Icons.circle, color: _statusColor(s), size: 12)),
                  title: Text(_statusAr(s)),
                  trailing: t.status == s
                      ? const Icon(Icons.check, color: Color(0xFF2E7D5B))
                      : null,
                  onTap: () => Navigator.pop(ctx, s),
                ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  Navigator.push(context,
                      MaterialPageRoute(builder: (_) => const PosScreen()));
                },
                icon: const Icon(Icons.point_of_sale),
                label: Text('tables.open_order'.tr()),
              ),
            ],
          ),
        ),
      ),
    );
    if (status != null && status != t.status) await _setStatus(t, status);
  }

  Color _statusColor(String s) => switch (s) {
        'available' => const Color(0xFF2E7D5B),
        'occupied' => const Color(0xFFB3261E),
        'reserved' => const Color(0xFFB26A00),
        'cleaning' => const Color(0xFF5A4A8A),
        _ => Colors.grey,
      };
  String _statusAr(String s) => switch (s) {
        'available' => 'tables.available'.tr(),
        'occupied' => 'tables.occupied'.tr(),
        'reserved' => 'tables.reserved'.tr(),
        'cleaning' => 'tables.cleaning'.tr(),
        _ => s,
      };
}

class _TableCard extends StatelessWidget {
  const _TableCard({required this.table, required this.onTap});
  final DiningTable table;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = switch (table.status) {
      'available' => const Color(0xFF2E7D5B),
      'occupied' => const Color(0xFFB3261E),
      'reserved' => const Color(0xFFB26A00),
      'cleaning' => const Color(0xFF5A4A8A),
      _ => Colors.grey,
    };
    final label = switch (table.status) {
      'available' => 'tables.available'.tr(),
      'occupied' => 'tables.occupied'.tr(),
      'reserved' => 'tables.reserved'.tr(),
      'cleaning' => 'tables.cleaning'.tr(),
      _ => table.status,
    };
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.table_restaurant_outlined, color: color),
                  const Spacer(),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20)),
                    child: Text(label,
                        style: TextStyle(
                            color: color,
                            fontSize: 11,
                            fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
              const Spacer(),
              Text(table.name,
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 18)),
              const SizedBox(height: 4),
              Text(
                  '${table.area ?? 'tables.without_area'.tr()} • ${table.capacity} ${'tables.seats'.tr()}',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
            ],
          ),
        ),
      ),
    );
  }
}
