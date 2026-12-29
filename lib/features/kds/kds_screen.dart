import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/localization/entity_names.dart';
import '../../core/network/protocol.dart';
import '../../core/network/snapshot.dart';
import '../../core/network/ui_command.dart';
import '../../core/session.dart';
import '../../core/utils/status_labels.dart';
import '../../core/utils/toast.dart';
import '../../core/widgets/app_brand.dart';
import '../../core/widgets/language_button.dart';
import '../../core/widgets/session_actions.dart';

class KdsScreen extends ConsumerStatefulWidget {
  const KdsScreen({super.key, this.initialStation = 'kitchen'});

  final String initialStation;

  @override
  ConsumerState<KdsScreen> createState() => _KdsState();
}

class _KdsState extends ConsumerState<KdsScreen> {
  SnapshotData _snap = SnapshotData();
  ValueNotifier<Map<String, dynamic>?>? _live;
  late String _station =
      widget.initialStation == 'drinks' ? 'drinks' : 'kitchen';
  bool _showServed = true;
  final Set<String> _busyItems = {};

  String _stationOf(Map<String, dynamic> item) {
    final s = '${item['prepStation'] ?? 'kitchen'}';
    return (s == 'drinks' || s == 'direct') ? s : 'kitchen';
  }

  int _stationBacklog(String station) {
    final orders = station == 'drinks'
        ? [..._snap.openOrders, ..._snap.paidOrders]
        : _snap.openOrders;
    var n = 0;
    for (final o in orders) {
      for (final raw in (o['items'] as List? ?? const [])) {
        if (raw is Map) {
          final it = Map<String, dynamic>.from(raw);
          if (_stationOf(it) == station &&
              (it['status'] == 'pending' || it['status'] == 'cooking')) {
            n++;
          }
        }
      }
    }
    return n;
  }

  @override
  void initState() {
    super.initState();
    _live = liveSnapshot(ref.read(wsClientProvider));
    _live?.addListener(_onLive);
    _load();
  }

  @override
  void didUpdateWidget(covariant KdsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialStation != widget.initialStation) {
      _station = widget.initialStation == 'drinks' ? 'drinks' : 'kitchen';
    }
  }

  void _onLive() {
    final v = _live?.value;
    if (!mounted || v == null) return;
    setState(() => _snap = SnapshotData.fromJson(v));
  }

  @override
  void dispose() {
    _live?.removeListener(_onLive);
    super.dispose();
  }

  Future<void> _load() async {
    final snap = await loadSnapshot(ref);
    if (mounted) setState(() => _snap = snap);
  }

  Future<void> _setStatus(String itemId, String status) async {
    if (ref.read(currentUserIdProvider) == null) return;
    setState(() => _busyItems.add(itemId));
    try {
      final res = await sendUiCommand(ref, Cmd.setItemStatus, {
        'itemId': itemId,
        'status': status,
      });
      if (res['error'] != null && mounted) {
        AppToast.error(context, uiErrorText(res['error']));
      } else if (mounted) {
        setState(() => _applyStatusLocal(itemId, status));
      }
      await _load();
    } finally {
      if (mounted) setState(() => _busyItems.remove(itemId));
    }
  }

  void _applyStatusLocal(String itemId, String status) {
    List<Map<String, dynamic>> patchList(List<Map<String, dynamic>> src) {
      final updated = <Map<String, dynamic>>[];
      for (final o in src) {
        final copy = Map<String, dynamic>.from(o);
        final items = <Map<String, dynamic>>[];
        for (final raw in (copy['items'] as List? ?? const [])) {
          final m = Map<String, dynamic>.from(raw as Map);
          if (m['id']?.toString() == itemId) m['status'] = status;
          items.add(m);
        }
        copy['items'] = items;
        updated.add(copy);
      }
      return updated;
    }

    _snap = SnapshotData(
      tables: _snap.tables,
      menuItems: _snap.menuItems,
      categories: _snap.categories,
      openOrders: patchList(_snap.openOrders),
      paidOrders: patchList(_snap.paidOrders),
      payments: _snap.payments,
      refunds: _snap.refunds,
      expenses: _snap.expenses,
      printers: _snap.printers,
      settings: _snap.settings,
      openShift: _snap.openShift,
    );
  }

  String _tableLabel(Map<String, dynamic> order) {
    final lang = context.locale.languageCode;
    final tid = order['tableId']?.toString();
    if (tid != null) {
      for (final t in _snap.tables) {
        if (t['id']?.toString() == tid) {
          return tableDisplayName(tid, '${t['name']}', lang);
        }
      }
      return tableDisplayName(tid, tid, lang);
    }
    return order['orderType'] == 'takeaway'
        ? 'order.takeaway'.tr()
        : 'order.dine_in'.tr();
  }

  List<Map<String, dynamic>> _stationOrders() {
    final source = _station == 'drinks'
        ? [..._snap.openOrders, ..._snap.paidOrders]
        : _snap.openOrders;
    final seen = <String>{};
    final result = <Map<String, dynamic>>[];
    for (final o in source) {
      final id = '${o['id']}';
      if (!seen.add(id)) continue;
      final items = <Map<String, dynamic>>[
        for (final raw in (o['items'] as List? ?? const []))
          if (raw is Map)
            if (Map<String, dynamic>.from(raw)['status'] != 'cancelled' &&
                !(_station == 'drinks' &&
                    Map<String, dynamic>.from(raw)['status'] == 'served') &&
                _stationOf(Map<String, dynamic>.from(raw)) == _station)
              Map<String, dynamic>.from(raw),
      ];
      if (items.isEmpty) continue;
      final copy = Map<String, dynamic>.from(o)..['items'] = items;
      result.add(copy);
    }
    result.sort((a, b) => (a['createdAt'] ?? '')
        .toString()
        .compareTo((b['createdAt'] ?? '').toString()));
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final active = _stationOrders();

    var servedCount = 0;
    for (final o in active) {
      for (final it in (o['items'] as List? ?? const [])) {
        if (it is Map && it['status'] == 'served') servedCount++;
      }
    }

    final columns = <_KdsColumn>[
      _KdsColumn('pending', 'kds.new'.tr(), Icons.fiber_new_outlined,
          const Color(0xFF1F4E5F)),
      _KdsColumn('cooking', 'kds.cooking'.tr(), Icons.outdoor_grill_outlined,
          const Color(0xFFB26A00)),
      _KdsColumn('ready', 'kds.ready'.tr(), Icons.check_circle_outline,
          const Color(0xFF2E7D5B)),
      if (_showServed && _station == 'kitchen')
        _KdsColumn('served', 'kds.served'.tr(), Icons.room_service_outlined,
            const Color(0xFF607D8B)),
    ];

    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F9),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Row(children: [
          const AppLogo(size: 32),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _station == 'drinks' ? 'kds.drinks_title'.tr() : 'kds.title'.tr(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ]),
        actions: [
          IconButton(
            tooltip: _showServed
                ? 'kds.hide_served'.tr()
                : 'kds.show_served'.tr(namedArgs: {'count': '$servedCount'}),
            onPressed: () => setState(() => _showServed = !_showServed),
            icon: Icon(_showServed
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'common.refresh'.tr(),
            onPressed: _load,
          ),
          const LanguageMenuButton(),
          const SessionActions(),
          const SizedBox(width: 6),
        ],
      ),
      body: Column(children: [
        _buildStationBar(),
        Expanded(
          child: LayoutBuilder(builder: (context, constraints) {
            final useGrid = constraints.maxWidth >= columns.length * 285;
            if (useGrid) {
              return Padding(
                padding: const EdgeInsets.all(10),
                child: Row(children: [
                  for (final col in columns)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        child: _buildColumn(col, active),
                      ),
                    ),
                ]),
              );
            }
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(10),
              child: Row(children: [
                for (final col in columns)
                  Container(
                    width: 300,
                    margin: const EdgeInsets.symmetric(horizontal: 5),
                    height: constraints.maxHeight - 20,
                    child: _buildColumn(col, active),
                  ),
              ]),
            );
          }),
        ),
      ]),
    );
  }

  Widget _buildStationBar() {
    return Material(
      color: Colors.white,
      child: Container(
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Color(0xFFE3E8EE))),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(children: [
          Expanded(
            child: _stationChip(
              'kitchen',
              Icons.restaurant_outlined,
              'kds.station_kitchen'.tr(),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _stationChip(
              'drinks',
              Icons.local_cafe_outlined,
              'kds.station_drinks'.tr(),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _stationChip(String value, IconData icon, String label) {
    final selected = _station == value;
    final count = _stationBacklog(value);
    final text = count > 0 ? '$label ($count)' : label;
    final iconWidget = Icon(icon, size: 18);
    if (selected) {
      return FilledButton.icon(
        onPressed: () {},
        icon: iconWidget,
        label: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        ),
      );
    }
    return OutlinedButton.icon(
      onPressed: () => setState(() => _station = value),
      icon: iconWidget,
      label: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
    );
  }

  Widget _buildColumn(_KdsColumn col, List<Map<String, dynamic>> orders) {
    final tickets = <Widget>[];
    for (final o in orders) {
      for (final raw in (o['items'] as List? ?? const [])) {
        final it = Map<String, dynamic>.from(raw as Map);
        if ((it['status'] ?? 'pending') == col.status) {
          tickets.add(_ticket(o, it, col.status));
        }
      }
    }
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE4E8EE)),
      ),
      child: Column(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            color: col.color.withValues(alpha: 0.08),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
          ),
          child: Row(children: [
            Icon(col.icon, color: col.color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(col.title,
                  style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: col.color)),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: col.color,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text('${tickets.length}',
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w700)),
            ),
          ]),
        ),
        Expanded(
          child: tickets.isEmpty
              ? Center(
                  child: Text('kds.empty_column'.tr(),
                      style: TextStyle(color: Colors.grey.shade500)))
              : ListView(padding: const EdgeInsets.all(8), children: tickets),
        ),
      ]),
    );
  }

  Widget _ticket(Map<String, dynamic> order, Map<String, dynamic> item,
      String columnStatus) {
    final lang = context.locale.languageCode;
    final itemId = '${item['id']}';
    final itemName = itemDisplayName(
      '${item['menuItemId'] ?? ''}',
      '${item['name'] ?? ''}',
      lang,
    );
    final isServed = columnStatus == 'served';
    return Card(
      elevation: 0,
      color: isServed ? const Color(0xFFF7F9FA) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
            color:
                isServed ? const Color(0xFFE1E6EB) : const Color(0xFFDCE3EA)),
      ),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(11),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(_tableLabel(order),
                  style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                      color: Color(0xFF1F4E5F))),
            ),
            Text('#${order['orderNo'] ?? ''}',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
          ]),
          const SizedBox(height: 2),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                  order['orderType'] == 'takeaway'
                      ? 'order.takeaway'.tr()
                      : 'order.dine_in'.tr(),
                  style: TextStyle(color: Colors.grey.shade600, fontSize: 11)),
              if (_station == 'drinks' || order['status'] == 'paid')
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: (order['status'] == 'paid'
                            ? const Color(0xFF2E7D5B)
                            : const Color(0xFFB26A00))
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    order['status'] == 'paid'
                        ? 'handover.paid'.tr()
                        : 'handover.unpaid'.tr(),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: order['status'] == 'paid'
                          ? const Color(0xFF2E7D5B)
                          : const Color(0xFFB26A00),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text('$itemName × ${item['qty']}',
              style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: isServed ? Colors.grey.shade600 : Colors.black87)),
          if (item['notes'] != null && '${item['notes']}'.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('* ${item['notes']}',
                  style:
                      TextStyle(color: const Color(0xFFB26A00), fontSize: 13)),
            ),
          const SizedBox(height: 10),
          if (columnStatus == 'pending')
            SizedBox(
                width: double.infinity,
                child: FilledButton(
                    onPressed: _busyItems.contains(itemId)
                        ? null
                        : () => _setStatus(itemId, 'cooking'),
                    child: Text('kds.start_cooking'.tr()))),
          if (columnStatus == 'pending' && _station == 'drinks')
            SizedBox(
                width: double.infinity,
                child: TextButton(
                    onPressed: _busyItems.contains(itemId)
                        ? null
                        : () => _setStatus(itemId, 'ready'),
                    child: Text('kds.mark_ready'.tr()))),
          if (columnStatus == 'cooking')
            SizedBox(
                width: double.infinity,
                child: FilledButton(
                    style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFB26A00)),
                    onPressed: _busyItems.contains(itemId)
                        ? null
                        : () => _setStatus(itemId, 'ready'),
                    child: Text('kds.mark_ready'.tr()))),
          if (columnStatus == 'ready')
            SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                    onPressed: _busyItems.contains(itemId)
                        ? null
                        : () => _setStatus(itemId, 'served'),
                    child: Text('kds.mark_served'.tr()))),
          if (isServed)
            Row(children: [
              const Icon(Icons.check_circle,
                  size: 18, color: Color(0xFF607D8B)),
              const SizedBox(width: 6),
              Text(itemStatusLabel('served'),
                  style: const TextStyle(
                      color: Color(0xFF607D8B), fontWeight: FontWeight.w700)),
            ]),
        ]),
      ),
    );
  }
}

class _KdsColumn {
  _KdsColumn(this.status, this.title, this.icon, this.color);
  final String status, title;
  final IconData icon;
  final Color color;
}
