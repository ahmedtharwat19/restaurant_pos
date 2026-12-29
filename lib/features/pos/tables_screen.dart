import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/localization/entity_names.dart';
import '../../core/network/protocol.dart';
import '../../core/network/snapshot.dart';
import '../../core/network/ui_command.dart';
import '../../core/session.dart';
import '../../core/utils/toast.dart';
import '../../core/widgets/app_brand.dart';
import '../../core/widgets/language_button.dart';
import '../../core/widgets/manager_nav_bar.dart';
import '../../core/widgets/session_actions.dart';
import 'tables_nav_web.dart' if (dart.library.io) 'tables_nav_native.dart';

/// Live table board driven by snapshots and host commands so it works on
/// native host, remote devices and web browsers alike. Managers can add and
/// edit tables directly from this screen.
class TablesScreen extends ConsumerStatefulWidget {
  const TablesScreen({super.key});

  @override
  ConsumerState<TablesScreen> createState() => _TablesScreenState();
}

class _TablesScreenState extends ConsumerState<TablesScreen> {
  static const _brand = Color(0xFF1F4E5F);

  SnapshotData _snap = SnapshotData();
  ValueNotifier<Map<String, dynamic>?>? _live;
  String _q = '';
  String? _area;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _live = liveSnapshot(ref.read(wsClientProvider));
    _live?.addListener(_onLive);
    _load();
  }

  @override
  void dispose() {
    _live?.removeListener(_onLive);
    super.dispose();
  }

  void _onLive() {
    final v = _live?.value;
    if (!mounted || v == null) return;
    setState(() => _snap = SnapshotData.fromJson(v));
  }

  Future<void> _load() async {
    final snap = await loadSnapshot(ref);
    if (!mounted) return;
    setState(() => _snap = snap);
  }

  Future<void> _setStatus(Map<String, dynamic> t, String status) async {
    final lang = context.locale.languageCode;
    final res = await sendUiCommand(ref, Cmd.setTableStatus, {
      'tableId': t['id'],
      'status': status,
    });
    if (!mounted) return;
    if (res['error'] != null) {
      AppToast.error(context, uiErrorText(res['error']));
      return;
    }
    AppToast.show(
      context,
      message: 'tables.change_status'.tr(namedArgs: {
        'tableName': tableDisplayName(
          '${t['id'] ?? ''}',
          '${t['name'] ?? ''}',
          lang,
        )
      }),
    );
  }

  Future<void> _openTableDialog([Map<String, dynamic>? existing]) async {
    if (_busy) return;
    final areas = <String>{
      for (final t in _snap.tables)
        if (t['area'] != null && '${t['area']}'.trim().isNotEmpty)
          '${t['area']}'.trim(),
    }.toList()
      ..sort();
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _TableFormDialog(existing: existing, areas: areas),
    );
    if (result == null || !mounted) return;

    setState(() => _busy = true);
    try {
      final payload = <String, dynamic>{
        'name': result['name'],
        'area': result['area'],
        'capacity': result['capacity'],
      };
      if (existing != null) payload['id'] = existing['id'];
      final res = await sendUiCommand(
        ref,
        existing == null ? Cmd.createTable : Cmd.updateTable,
        payload,
      );
      if (!mounted) return;
      if (res['error'] != null) {
        AppToast.error(context, uiErrorText(res['error']));
        return;
      }
      await _load();
      if (!mounted) return;
      AppToast.success(context, 'tables.saved'.tr());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.locale.languageCode;
    final canEdit = ref.watch(currentUserRoleProvider) == 'manager';
    final all = List<Map<String, dynamic>>.from(_snap.tables)
      ..sort((a, b) => tableDisplayName('${a['id']}', '${a['name']}', lang)
          .compareTo(tableDisplayName('${b['id']}', '${b['name']}', lang)));
    final areas = all
        .map((t) => t['area']?.toString())
        .whereType<String>()
        .where((a) => a.trim().isNotEmpty)
        .toSet()
        .toList()
      ..sort();

    var tables = all;
    if (_area != null) {
      tables = tables.where((t) => t['area'] == _area).toList();
    }
    if (_q.isNotEmpty) {
      tables = tables.where((t) {
        final raw = '${t['name']}'.toLowerCase();
        final localized =
            tableDisplayName('${t['id']}', '${t['name']}', lang).toLowerCase();
        return raw.contains(_q) || localized.contains(_q);
      }).toList();
    }

    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          const AppLogo(size: 32),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'tables.title'.tr(),
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
            ),
          ),
        ]),
        actions: [
          IconButton(
            tooltip: 'common.refresh'.tr(),
            icon: const Icon(Icons.refresh),
            onPressed: _busy ? null : _load,
          ),
          const LanguageMenuButton(),
          const SessionActions(),
          IconButton(
            tooltip: 'pos.goto_pos'.tr(),
            icon: const Icon(Icons.point_of_sale),
            onPressed: () => openPosFromTables(context),
          ),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: canEdit
          ? FloatingActionButton.extended(
              onPressed: _busy ? null : () => _openTableDialog(),
              icon: const Icon(Icons.add),
              label: Text('tables.add_table'.tr()),
            )
          : null,
      body: Column(
        children: [
          const ManagerNavBar(current: 'tables'),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    decoration: InputDecoration(
                      hintText: 'tables.search_table'.tr(),
                      prefixIcon: const Icon(Icons.search),
                    ),
                    onChanged: (v) =>
                        setState(() => _q = v.trim().toLowerCase()),
                  ),
                ),
                if (canEdit) ...[
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _openTableDialog(),
                    icon: const Icon(Icons.add, size: 20),
                    label: Text('tables.add_table'.tr()),
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: tables.isEmpty && areas.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.table_restaurant_outlined,
                            size: 56, color: Colors.grey),
                        const SizedBox(height: 12),
                        Text('tables.no_matching'.tr()),
                        if (canEdit) ...[
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: _busy ? null : () => _openTableDialog(),
                            icon: const Icon(Icons.add),
                            label: Text('tables.add_table'.tr()),
                          ),
                        ],
                      ],
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (areas.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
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
                      if (tables.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 32),
                          child: Center(child: Text('tables.no_matching'.tr())),
                        )
                      else
                        LayoutBuilder(builder: (context, c) {
                          final cross = c.maxWidth > 1100
                              ? 5
                              : (c.maxWidth > 700 ? 3 : 2);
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
                                  id: '${t['id']}',
                                  name: '${t['name']}',
                                  area: t['area']?.toString(),
                                  capacity:
                                      (t['capacity'] as num?)?.toInt() ?? 4,
                                  status: '${t['status'] ?? 'available'}',
                                  canEdit: canEdit,
                                  onEdit: () => _openTableDialog(t),
                                  onTap: () => _showStatusSheet(t),
                                ),
                            ],
                          );
                        }),
                      const SizedBox(height: 72),
                      const BrandFooter(),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _showStatusSheet(Map<String, dynamic> t) async {
    final lang = context.locale.languageCode;
    final curStatus = '${t['status'] ?? 'available'}';
    final canEdit = ref.read(currentUserRoleProvider) == 'manager';
    final status = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                  'tables.change_status'.tr(namedArgs: {
                    'tableName': tableDisplayName(
                      '${t['id'] ?? ''}',
                      '${t['name'] ?? ''}',
                      lang,
                    )
                  }),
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
                  trailing: curStatus == s
                      ? const Icon(Icons.check, color: Color(0xFF2E7D5B))
                      : null,
                  onTap: () => Navigator.pop(ctx, s),
                ),
              const Divider(),
              if (canEdit)
                ListTile(
                  leading: const Icon(Icons.edit_outlined, color: _brand),
                  title: Text('tables.edit_table'.tr()),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openTableDialog(t);
                  },
                ),
              FilledButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  openPosFromTables(context, tableId: t['id']?.toString());
                },
                icon: const Icon(Icons.point_of_sale),
                label: Text('tables.open_order'.tr()),
              ),
            ],
          ),
        ),
      ),
    );
    if (status != null && status != curStatus) {
      await _setStatus(t, status);
    }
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
  const _TableCard({
    required this.id,
    required this.name,
    required this.area,
    required this.capacity,
    required this.status,
    required this.canEdit,
    required this.onEdit,
    required this.onTap,
  });

  final String id;
  final String name;
  final String? area;
  final int capacity;
  final String status;
  final bool canEdit;
  final VoidCallback onEdit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      'available' => const Color(0xFF2E7D5B),
      'occupied' => const Color(0xFFB3261E),
      'reserved' => const Color(0xFFB26A00),
      'cleaning' => const Color(0xFF5A4A8A),
      _ => Colors.grey,
    };
    final label = switch (status) {
      'available' => 'tables.available'.tr(),
      'occupied' => 'tables.occupied'.tr(),
      'reserved' => 'tables.reserved'.tr(),
      'cleaning' => 'tables.cleaning'.tr(),
      _ => status,
    };
    final displayName = tableDisplayName(id, name, context.locale.languageCode);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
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
                  if (canEdit)
                    SizedBox(
                      width: 28,
                      height: 28,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        tooltip: 'tables.edit_table'.tr(),
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        onPressed: onEdit,
                      ),
                    ),
                ],
              ),
              const Spacer(),
              Text(displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 18)),
              const SizedBox(height: 4),
              Text(
                '${area ?? 'tables.without_area'.tr()} • $capacity ${'tables.seats'.tr()}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TableFormDialog extends StatefulWidget {
  const _TableFormDialog({required this.existing, required this.areas});

  final Map<String, dynamic>? existing;
  final List<String> areas;

  @override
  State<_TableFormDialog> createState() => _TableFormDialogState();
}

class _TableFormDialogState extends State<_TableFormDialog> {
  late final TextEditingController _name;
  late final TextEditingController _area;
  late final TextEditingController _capacity;
  String? _err;

  @override
  void initState() {
    super.initState();
    _name =
        TextEditingController(text: widget.existing?['name']?.toString() ?? '');
    _area =
        TextEditingController(text: widget.existing?['area']?.toString() ?? '');
    _capacity =
        TextEditingController(text: '${widget.existing?['capacity'] ?? 4}');
  }

  @override
  void dispose() {
    _name.dispose();
    _area.dispose();
    _capacity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null
          ? 'tables.add_table'.tr()
          : 'tables.edit_table'.tr()),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _name,
                autofocus: widget.existing == null,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: 'tables.table_name'.tr(),
                  hintText: 'T06',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _area,
                decoration: InputDecoration(
                  labelText: 'tables.area_label'.tr(),
                  hintText: 'tables.area_hint'.tr(),
                  border: const OutlineInputBorder(),
                ),
              ),
              if (widget.areas.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final a in widget.areas)
                      ActionChip(
                        label: Text(a),
                        onPressed: () => setState(() => _area.text = a),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _capacity,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'tables.capacity_label'.tr(),
                  border: const OutlineInputBorder(),
                ),
              ),
              if (_err != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_err!, style: const TextStyle(color: Colors.red)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('common.cancel'.tr()),
        ),
        FilledButton.icon(
          onPressed: () {
            final name = _name.text.trim();
            if (name.isEmpty) {
              setState(() => _err = 'tables.name_required'.tr());
              return;
            }
            final cap = int.tryParse(_capacity.text.trim());
            if (cap == null || cap < 1) {
              setState(() => _err = 'tables.capacity_error'.tr());
              return;
            }
            Navigator.pop(context, {
              'name': name,
              'area': _area.text.trim().isEmpty ? null : _area.text.trim(),
              'capacity': cap,
            });
          },
          icon: const Icon(Icons.check),
          label: Text('common.save'.tr()),
        ),
      ],
    );
  }
}
