import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/localization/entity_names.dart';
import '../../core/network/protocol.dart';
import '../../core/network/snapshot.dart';
import '../../core/network/ui_command.dart';
import '../../core/session.dart';
import '../../core/utils/money.dart';
import '../../core/utils/status_labels.dart';
import '../../core/utils/toast.dart';
import '../../core/widgets/app_brand.dart';
import '../../core/widgets/language_button.dart';
import '../../core/widgets/menu_item_image.dart';
import '../../core/widgets/session_actions.dart';
import '../pos/proforma_dialog.dart';
import '../pos/takeaway_handover_screen.dart';
import '../manager/modifier_groups_screen.dart';

class WaiterScreen extends ConsumerStatefulWidget {
  const WaiterScreen({super.key});
  @override
  ConsumerState<WaiterScreen> createState() => _WaiterState();
}

class _WaiterState extends ConsumerState<WaiterScreen> {
  SnapshotData _snap = SnapshotData();
  ValueNotifier<Map<String, dynamic>?>? _live;

  String? _tableId;
  bool _takeawayMode = false;
  String? _selectedTakeawayOrderId;
  String? _catFilter;
  bool _sending = false;

  /// Draft carts and notes kept per selected table/target so moving between
  /// tables never mixes one table's new items into another table's order.
  final Map<String, Map<String, int>> _carts = {};
  final Map<String, Map<String, String>> _notes = {};

  static const _brand = Color(0xFF1F4E5F);

  String get _selectionKey => _takeawayMode
      ? 'takeaway:${_selectedTakeawayOrderId ?? 'new'}'
      : (_tableId ?? 'none');

  Map<String, int> get _cart => _carts.putIfAbsent(_selectionKey, () => {});

  Map<String, String> get _notesForSel =>
      _notes.putIfAbsent(_selectionKey, () => {});

  @override
  void initState() {
    super.initState();
    _live = liveSnapshot(ref.read(wsClientProvider));
    _live?.addListener(_onLive);
    _load();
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

  List<Map<String, dynamic>> get _openOrders => [
        for (final o in _snap.openOrders)
          if (o['status'] == 'open' || o['status'] == null) o,
      ];

  Map<String, dynamic>? _openOrderForTable(String? tableId) {
    if (tableId == null) return null;
    final matches = _openOrders
        .where((o) => o['tableId']?.toString() == tableId)
        .toList()
      ..sort((a, b) => (b['createdAt'] ?? '')
          .toString()
          .compareTo((a['createdAt'] ?? '').toString()));
    return matches.isEmpty ? null : matches.first;
  }

  Map<String, dynamic>? get _currentOpenOrder {
    if (_takeawayMode) {
      final id = _selectedTakeawayOrderId;
      if (id == null) return null;
      for (final o in _openOrders) {
        if (o['id']?.toString() == id) return o;
      }
      return null;
    }
    return _openOrderForTable(_tableId);
  }

  List<Map<String, dynamic>> get _takeawayOpenOrders => [
        for (final o in _openOrders)
          if (o['orderType'] == 'takeaway' || o['tableId'] == null) o,
      ];

  List<Map<String, dynamic>> get _categories {
    final cats = _snap.categories.toList()
      ..sort((a, b) => ((a['sortOrder'] as num?) ?? 0)
          .compareTo((b['sortOrder'] as num?) ?? 0));
    if (cats.isNotEmpty) return cats;
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final m in _snap.menuItems) {
      final cid = m['categoryId']?.toString();
      if (cid != null && cid.isNotEmpty && seen.add(cid)) {
        out.add({'id': cid, 'name': cid, 'sortOrder': out.length});
      }
    }
    return out;
  }

  String? _tableName(String? id) {
    if (id == null) return null;
    for (final t in _snap.tables) {
      if (t['id']?.toString() == id) return '${t['name']}';
    }
    return id;
  }

  String? _tableDisplayName(String? id) {
    final raw = _tableName(id);
    if (id == null || raw == null) return null;
    return tableDisplayName(id, raw, context.locale.languageCode);
  }

  int _activeItemCount(Map<String, dynamic> order) {
    var n = 0;
    for (final raw in (order['items'] as List? ?? const [])) {
      if (raw is Map && raw['status'] != 'cancelled') {
        n += ((raw['qty'] as num?) ?? 1).toInt();
      }
    }
    return n;
  }

  void _selectTable(String id) {
    setState(() {
      _takeawayMode = false;
      _tableId = id;
      _selectedTakeawayOrderId = null;
    });
  }

  bool get _hasManagerShift {
    final live = liveSnapshot(ref.read(wsClientProvider))?.value;
    if (live != null && live.containsKey('openShift')) {
      return live['openShift'] is Map;
    }
    return _snap.openShift != null;
  }

  Future<void> _sendOrder() async {
    if (!_hasManagerShift) {
      AppToast.error(context, 'shift.manager_shift_required'.tr());
      return;
    }
    final cart = _cart;
    final entries = cart.entries.where((e) => e.value > 0).toList();
    if (entries.isEmpty || _sending) return;
    if (!_takeawayMode && _tableId == null) return;

    final existing = _currentOpenOrder;
    final items = [
      for (final e in entries)
        {
          'menuItemId': e.key,
          'qty': e.value,
          if ((_notesForSel[e.key] ?? '').isNotEmpty)
            'notes': _notesForSel[e.key],
        },
    ];

    setState(() => _sending = true);
    try {
      final Map<String, dynamic> res;
      if (existing != null) {
        res = await sendUiCommand(ref, Cmd.addItems, {
          'orderId': existing['id'],
          'items': items,
        });
      } else {
        final isTakeaway = _takeawayMode || _tableId == null;
        res = await sendUiCommand(ref, Cmd.createOrder, {
          'orderType': isTakeaway ? 'takeaway' : 'dine_in',
          if (!isTakeaway && _tableId != null) 'tableId': _tableId,
          'items': items,
        });
      }
      if (!mounted) return;
      if (res['error'] == null) {
        setState(() {
          _cart.clear();
          _notesForSel.clear();
          if (_takeawayMode) {
            if (res['id'] != null) {
              _selectedTakeawayOrderId = res['id'].toString();
            }
          }
          _mergeOrderLocal(res);
        });
        AppToast.success(context, 'waiter.order_sent'.tr());
        // Stay on the selected table so its items & statuses are immediately
        // visible; server snapshot also refreshes in the background.
        _load();
      } else {
        AppToast.error(context, uiErrorText(res['error']));
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, '${'waiter.order_failed'.tr()}: $e');
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _mergeOrderLocal(Map<String, dynamic> order) {
    if (order['id'] == null) return;
    final updated = <Map<String, dynamic>>[
      for (final o in _snap.openOrders)
        if (o['id']?.toString() != order['id']?.toString()) o,
    ];
    if (order['status'] == 'open' || order['status'] == null) {
      updated.insert(0, Map<String, dynamic>.from(order));
    }
    _snap = SnapshotData(
      tables: _snap.tables,
      menuItems: _snap.menuItems,
      categories: _snap.categories,
      openOrders: updated,
      paidOrders: _snap.paidOrders,
      payments: _snap.payments,
      refunds: _snap.refunds,
      expenses: _snap.expenses,
      printers: _snap.printers,
      settings: _snap.settings,
      openShift: _snap.openShift,
    );
  }

  Future<void> _markServed(String itemId) async {
    final res = await sendUiCommand(ref, Cmd.setItemStatus, {
      'itemId': itemId,
      'status': 'served',
    });
    if (!mounted) return;
    if (res['error'] != null) {
      AppToast.error(context, '${'common.failed'.tr()}: ${res['error']}');
    } else {
      setState(() {
        final updated = <Map<String, dynamic>>[];
        for (final o in _snap.openOrders) {
          final copy = Map<String, dynamic>.from(o);
          final items = <Map<String, dynamic>>[];
          for (final raw in (copy['items'] as List? ?? const [])) {
            final m = Map<String, dynamic>.from(raw as Map);
            if (m['id']?.toString() == itemId) m['status'] = 'served';
            items.add(m);
          }
          copy['items'] = items;
          updated.add(copy);
        }
        _snap = SnapshotData(
          tables: _snap.tables,
          menuItems: _snap.menuItems,
          categories: _snap.categories,
          openOrders: updated,
          paidOrders: _snap.paidOrders,
          payments: _snap.payments,
          refunds: _snap.refunds,
          expenses: _snap.expenses,
        );
      });
    }
    _load();
  }

  Future<void> _editNote(String menuItemId, String itemName) async {
    final ctrl = TextEditingController(text: _notesForSel[menuItemId] ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(itemName),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 3,
          decoration: InputDecoration(
            labelText: 'waiter.note'.tr(),
            hintText: 'waiter.note_hint'.tr(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('common.cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: Text('common.save'.tr()),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (result != null && mounted) {
      setState(() {
        if (result.isEmpty) {
          _notesForSel.remove(menuItemId);
        } else {
          _notesForSel[menuItemId] = result;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F9),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Row(children: [
          const AppLogo(size: 34),
          const SizedBox(width: 10),
          Expanded(
            child: Text('waiter.title'.tr(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ]),
        actions: [
          IconButton(
            tooltip: 'manager.takeaway_handover'.tr(),
            icon: const Icon(Icons.takeout_dining_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const TakeawayHandoverScreen()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'common.refresh'.tr(),
            onPressed: _load,
          ),
          const LanguageMenuButton(),
          const SessionActions(),
          if (ref.watch(currentUserRoleProvider) == 'manager')
            IconButton(
              tooltip: 'modifier.title'.tr(),
              icon: const Icon(Icons.tune),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const ModifierGroupsScreen())),
            ),
          const SizedBox(width: 6),
        ],
      ),
      body: LayoutBuilder(builder: (context, constraints) {
        if (constraints.maxWidth >= 1080) {
          return Row(children: [
            SizedBox(width: 258, child: _buildTablesRail()),
            const VerticalDivider(width: 1, color: Color(0xFFE3E8EE)),
            Expanded(child: _buildMenuPanel()),
            const VerticalDivider(width: 1, color: Color(0xFFE3E8EE)),
            SizedBox(width: 352, child: _buildOrderPanel()),
          ]);
        }
        return Column(children: [
          SizedBox(height: 120, child: _buildCompactTablesStrip()),
          Expanded(child: _buildMenuPanel()),
          _buildCompactBottomBar(context),
        ]);
      }),
    );
  }

  Widget _buildCompactBottomBar(BuildContext context) {
    final cartCount = _cart.values.fold<int>(0, (a, b) => a + b);
    final existing = _currentOpenOrder;
    return Material(
      color: Colors.white,
      elevation: 8,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(children: [
          Expanded(
            child: Text(
              existing != null
                  ? '${_selectedLabel()}\n${'proforma.order_no'.tr(namedArgs: {
                          'orderNo': '${existing['orderNo']}'
                        })}'
                  : _selectedLabel(),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          FilledButton.icon(
            onPressed: () {
              showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                backgroundColor: Colors.transparent,
                builder: (ctx) => SizedBox(
                  height: MediaQuery.sizeOf(ctx).height * 0.86,
                  child: ClipRRect(
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(18)),
                    child: _buildOrderPanel(),
                  ),
                ),
              );
            },
            icon: const Icon(Icons.shopping_basket_outlined, size: 20),
            label: Text(cartCount > 0
                ? '${'waiter.new_items'.tr()} ($cartCount)'
                : 'waiter.existing_items'.tr()),
          ),
        ]),
      ),
    );
  }

  String _selectedLabel() {
    if (_takeawayMode) return 'order.takeaway'.tr();
    final name = _tableDisplayName(_tableId);
    if (name != null) return name;
    return 'waiter.select_table_hint'.tr();
  }

  // ---------------------------------------------------------------------------
  // Tables rail & cards
  // ---------------------------------------------------------------------------

  Widget _buildTablesRail() {
    final takeawayOrders = _takeawayOpenOrders;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
        child: Text('waiter.tables'.tr(),
            style: const TextStyle(
                fontSize: 17, fontWeight: FontWeight.w800, color: _brand)),
      ),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          children: [
            _takeawayHeader(),
            for (final o in takeawayOrders) _takeawayOrderCard(o),
            const Divider(height: 20),
            for (final t in _snap.tables) _tableCard(t),
          ],
        ),
      ),
    ]);
  }

  Widget _buildCompactTablesStrip() {
    return ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      children: [
        SizedBox(width: 190, child: _takeawayHeader(compact: true)),
        for (final o in _takeawayOpenOrders)
          SizedBox(width: 185, child: _takeawayOrderCard(o)),
        for (final t in _snap.tables)
          SizedBox(width: 175, child: _tableCard(t)),
      ],
    );
  }

  Widget _takeawayHeader({bool compact = false}) {
    final selected = _takeawayMode && _selectedTakeawayOrderId == null;
    return Card(
      elevation: 0,
      color: selected ? const Color(0xFFE6F1F4) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
            color: selected ? _brand : const Color(0xFFE1E6EC),
            width: selected ? 1.8 : 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() {
          _takeawayMode = true;
          _tableId = null;
          _selectedTakeawayOrderId = null;
        }),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            const Icon(Icons.shopping_bag_outlined, color: _brand),
            const SizedBox(width: 8),
            Expanded(
              child: Text('order.takeaway'.tr(),
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
            const Icon(Icons.add, size: 18, color: _brand),
          ]),
        ),
      ),
    );
  }

  Widget _takeawayOrderCard(Map<String, dynamic> o) {
    final id = o['id']?.toString();
    final selected = _takeawayMode &&
        _selectedTakeawayOrderId != null &&
        _selectedTakeawayOrderId == id;
    final label =
        (o['customerLabel'] != null && '${o['customerLabel']}'.isNotEmpty)
            ? '${o['customerLabel']}'
            : '#${o['orderNo']}';
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      color: selected ? const Color(0xFFE6F1F4) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
            color: selected ? _brand : const Color(0xFFE1E6EC),
            width: selected ? 1.8 : 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() {
          _takeawayMode = true;
          _tableId = null;
          _selectedTakeawayOrderId = id;
        }),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label.startsWith('#') ? label : '${orderLabel(o)} • $label',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(
              '${'finance.amount_egp'.tr(namedArgs: {
                    'amount': Money.format(((o['total'] as num?) ?? 0).toInt())
                  })} • ${_activeItemCount(o)}',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
            ),
          ]),
        ),
      ),
    );
  }

  String orderLabel(Map<String, dynamic> o) => '#${o['orderNo'] ?? ''}';

  Color _tableStatusColor(String? status) => switch (status) {
        'available' => const Color(0xFF2E7D5B),
        'occupied' => const Color(0xFFB26A00),
        'reserved' => const Color(0xFF1565C0),
        'cleaning' => const Color(0xFF607D8B),
        _ => Colors.grey,
      };

  Widget _tableCard(Map<String, dynamic> t) {
    final id = t['id']?.toString() ?? '';
    final selected = !_takeawayMode && _tableId == id;
    final open = _openOrderForTable(id);
    final status = t['status']?.toString();
    final statusColor = _tableStatusColor(status);
    var readyCount = 0;
    if (open != null) {
      for (final it in (open['items'] as List? ?? const [])) {
        if (it is Map && it['status'] == 'ready') readyCount++;
      }
    }
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      color: selected ? const Color(0xFFE6F1F4) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
            color: selected ? _brand : const Color(0xFFE1E6EC),
            width: selected ? 2 : 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _selectTable(id),
        child: Padding(
          padding: const EdgeInsets.all(11),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text(
                    tableDisplayName(
                        id, '${t['name']}', context.locale.languageCode),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.w800, fontSize: 14)),
              ),
              Flexible(
                child: Container(
                  margin: const EdgeInsetsDirectional.only(start: 4),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(tableStatusLabel(status),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 10.5,
                          color: statusColor,
                          fontWeight: FontWeight.w700)),
                ),
              ),
            ]),
            if (open != null) ...[
              const SizedBox(height: 8),
              Row(children: [
                const Icon(Icons.receipt_outlined, size: 15, color: _brand),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '${'cashier_live.items_count'.tr(namedArgs: {
                          'count': '${_activeItemCount(open)}'
                        })} • ${Money.format(((open['total'] as num?) ?? 0).toInt())}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 11.5,
                        color: _brand,
                        fontWeight: FontWeight.w600),
                  ),
                ),
              ]),
              if (readyCount > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '${'order.status_ready'.tr()}: $readyCount',
                    style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF2E7D5B),
                        fontWeight: FontWeight.w700),
                  ),
                ),
            ],
          ]),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Menu
  // ---------------------------------------------------------------------------

  Widget _buildMenuPanel() {
    final cats = _categories;
    final items = [
      for (final m in _snap.menuItems)
        if (m['isAvailable'] != false &&
            (_catFilter == null || m['categoryId']?.toString() == _catFilter))
          m,
    ];

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (cats.isNotEmpty)
        SizedBox(
          height: 54,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 6),
                child: ChoiceChip(
                  label: Text('waiter.all_categories'.tr()),
                  selected: _catFilter == null,
                  onSelected: (_) => setState(() => _catFilter = null),
                ),
              ),
              for (final c in cats)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 6),
                  child: ChoiceChip(
                    label: Text(categoryDisplayName(
                      c['id']?.toString() ?? '',
                      '${c['name']}',
                      context.locale.languageCode,
                    )),
                    selected: _catFilter == c['id']?.toString(),
                    onSelected: (_) =>
                        setState(() => _catFilter = c['id']?.toString()),
                  ),
                ),
            ],
          ),
        ),
      Expanded(
        child: items.isEmpty
            ? Center(child: Text('waiter.no_data'.tr()))
            : LayoutBuilder(builder: (context, cons) {
                final cross = (cons.maxWidth / 178).floor().clamp(2, 6);
                return GridView.builder(
                  padding: const EdgeInsets.all(12),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cross,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 1.22,
                  ),
                  itemCount: items.length,
                  itemBuilder: (_, i) => _menuItemCard(items[i]),
                );
              }),
      ),
    ]);
  }

  void _changeQty(String menuItemId, int delta) {
    setState(() {
      final next = (_cart[menuItemId] ?? 0) + delta;
      if (next <= 0) {
        _cart.remove(menuItemId);
        _notesForSel.remove(menuItemId);
      } else {
        _cart[menuItemId] = next;
      }
    });
  }

  Widget _menuItemCard(Map<String, dynamic> m) {
    final id = m['id']?.toString() ?? '';
    final price = ((m['price'] as num?) ?? 0).toInt();
    final qty = _cart[id] ?? 0;
    return Card(
      elevation: 0,
      color: qty > 0 ? const Color(0xFFEFF7F9) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
            color: qty > 0 ? _brand : const Color(0xFFE3E8EE),
            width: qty > 0 ? 1.6 : 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _changeQty(id, 1),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                MenuItemImage(
                  imageUrl: m['imageUrl']?.toString(),
                  width: 30,
                  height: 30,
                  iconSize: 18,
                  borderRadius: BorderRadius.circular(8),
                ),
                const Spacer(),
                if (qty > 0)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(
                      color: _brand,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text('$qty',
                        style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 13)),
                  ),
              ]),
              const SizedBox(height: 8),
              Expanded(
                child: Text(
                    itemDisplayName(
                        id, '${m['name']}', context.locale.languageCode),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 13.5)),
              ),
              Row(children: [
                Expanded(
                  child: Text(Money.format(price),
                      style: const TextStyle(
                          color: _brand,
                          fontWeight: FontWeight.w800,
                          fontSize: 13)),
                ),
                if (qty > 0)
                  _miniStepperBtn(Icons.remove, () => _changeQty(id, -1)),
                if (qty > 0) const SizedBox(width: 2),
                _miniStepperBtn(Icons.add, () => _changeQty(id, 1),
                    filled: qty == 0),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Widget _miniStepperBtn(IconData icon, VoidCallback onTap,
      {bool filled = false}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          color: filled ? _brand : const Color(0xFFE6F1F4),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Icon(icon, size: 16, color: filled ? Colors.white : _brand),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Order panel: existing table items + live statuses + new cart lines
  // ---------------------------------------------------------------------------

  Widget _buildOrderPanel() {
    final existing = _currentOpenOrder;
    final cartEntries = _cart.entries.where((e) => e.value > 0).toList();
    final cartCount = cartEntries.fold<int>(0, (a, e) => a + e.value);
    var cartTotal = 0;
    final priceById = <String, int>{
      for (final m in _snap.menuItems)
        m['id']?.toString() ?? '': ((m['price'] as num?) ?? 0).toInt(),
    };
    final nameById = <String, String>{
      for (final m in _snap.menuItems)
        m['id']?.toString() ?? '': '${m['name']}',
    };
    for (final e in cartEntries) {
      cartTotal += (priceById[e.key] ?? 0) * e.value;
    }

    final targetTitle = _takeawayMode
        ? 'order.takeaway'.tr()
        : (_tableDisplayName(_tableId) ?? 'waiter.choose_table'.tr());
    final canSend =
        cartCount > 0 && !_sending && (_takeawayMode || _tableId != null);

    return Material(
      color: Colors.white,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Color(0xFFE8ECF1))),
          ),
          child: Row(children: [
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(targetTitle,
                        style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w900,
                            color: _brand)),
                    if (existing != null)
                      Text(
                        'pos.order_no'.tr(
                            namedArgs: {'orderNo': '${existing['orderNo']}'}),
                        style: TextStyle(
                            fontSize: 12, color: Colors.grey.shade700),
                      ),
                  ]),
            ),
          ]),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Row(children: [
                const Icon(Icons.table_restaurant_outlined,
                    size: 18, color: _brand),
                const SizedBox(width: 6),
                Text('waiter.existing_items'.tr(),
                    style: const TextStyle(
                        fontWeight: FontWeight.w800, color: _brand)),
              ]),
              const SizedBox(height: 8),
              if (existing != null)
                ..._buildExistingOrderLines(existing)
              else
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    _tableId != null || _takeawayMode
                        ? 'waiter.table_empty'.tr()
                        : 'waiter.select_table_hint'.tr(),
                    style:
                        TextStyle(color: Colors.grey.shade600, fontSize: 12.5),
                  ),
                ),
              const Divider(height: 26),
              Row(children: [
                const Icon(Icons.shopping_cart_outlined,
                    size: 18, color: _brand),
                const SizedBox(width: 6),
                Text('waiter.new_items'.tr(),
                    style: const TextStyle(
                        fontWeight: FontWeight.w800, color: _brand)),
              ]),
              const SizedBox(height: 8),
              if (cartEntries.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text('waiter.cart_empty'.tr(),
                      style: TextStyle(
                          color: Colors.grey.shade600, fontSize: 12.5)),
                )
              else
                for (final e in cartEntries)
                  _cartLineRow(e.key, e.value, nameById[e.key] ?? e.key,
                      priceById[e.key] ?? 0),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: const BoxDecoration(
            color: Color(0xFFFAFBFC),
            border: Border(top: BorderSide(color: Color(0xFFE8ECF1))),
          ),
          child: Column(children: [
            Row(children: [
              Expanded(
                  child: Text(
                      'pos.total'
                          .tr(namedArgs: {'total': Money.format(cartTotal)}),
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 15))),
            ]),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: _brand,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: canSend ? _sendOrder : null,
                icon: _sending
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.send, size: 18),
                label: Text(
                  existing != null
                      ? 'waiter.send_additions'
                          .tr(namedArgs: {'count': '$cartCount'})
                      : '${'waiter.send_order'.tr()} ($cartCount)',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ]),
        ),
      ]),
    );
  }

  List<Widget> _buildExistingOrderLines(Map<String, dynamic> order) {
    final items = [
      for (final raw in (order['items'] as List? ?? const []))
        Map<String, dynamic>.from(raw as Map),
    ].where((i) => i['status'] != 'cancelled').toList();

    return [
      if (items.isEmpty)
        Text('waiter.table_empty'.tr(),
            style: TextStyle(color: Colors.grey.shade600, fontSize: 12.5)),
      for (final i in items)
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFE8EDF2)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Expanded(
                  child: Text(
                      '${i['qty']} × ${itemDisplayName('${i['menuItemId'] ?? ''}', '${i['name'] ?? ''}', context.locale.languageCode)}',
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 13.5)),
                ),
                Text(
                    Money.format((((i['price'] as num?) ?? 0) *
                            ((i['qty'] as num?) ?? 0))
                        .toInt()),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ]),
              if (i['notes'] != null && '${i['notes']}'.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text('* ${i['notes']}',
                      style: TextStyle(
                          fontSize: 11.5, color: Colors.grey.shade700)),
                ),
              const SizedBox(height: 6),
              Row(children: [
                _itemStatusChip('${i['status'] ?? 'pending'}'),
                const Spacer(),
                if (i['status'] == 'ready')
                  TextButton.icon(
                    style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8)),
                    onPressed: () => _markServed('${i['id']}'),
                    icon: const Icon(Icons.check, size: 15),
                    label: Text('waiter.mark_served'.tr(),
                        style: const TextStyle(fontSize: 12)),
                  ),
              ]),
            ],
          ),
        ),
      if (items.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(
            'waiter.table_items_total'.tr(namedArgs: {
              'amount': Money.format(((order['total'] as num?) ?? 0).toInt()),
            }),
            style: const TextStyle(fontWeight: FontWeight.w800, color: _brand),
          ),
        ),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () => ProformaDialog.showForOrder(
              context,
              ref,
              order: order,
              tableName: _tableName(order['tableId']?.toString()),
            ),
            icon: const Icon(Icons.print_outlined, size: 18),
            label: Text('proforma.button'.tr()),
          ),
        ),
      ],
    ];
  }

  Widget _cartLineRow(String menuItemId, int qty, String name, int price) {
    final displayName =
        itemDisplayName(menuItemId, name, context.locale.languageCode);
    final note = _notesForSel[menuItemId] ?? '';
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: Colors.white,
        border: Border.all(color: const Color(0xFFE8EDF2)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
              child: Text(displayName,
                  style: const TextStyle(fontWeight: FontWeight.w600))),
          Text(Money.format(price * qty),
              style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
        if (note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(note,
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
          ),
        Row(children: [
          _miniStepperBtn(Icons.remove, () => _changeQty(menuItemId, -1)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text('$qty',
                style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
          _miniStepperBtn(Icons.add, () => _changeQty(menuItemId, 1),
              filled: true),
          const Spacer(),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'waiter.note'.tr(),
            icon: Icon(note.isEmpty ? Icons.note_add_outlined : Icons.note_alt,
                size: 18, color: _brand),
            onPressed: () => _editNote(menuItemId, displayName),
          ),
        ]),
      ]),
    );
  }

  Widget _itemStatusChip(String status) {
    final color = switch (status) {
      'pending' => const Color(0xFF546E7A),
      'cooking' => const Color(0xFFB26A00),
      'ready' => const Color(0xFF2E7D5B),
      'served' => const Color(0xFF1F4E5F),
      'cancelled' => const Color(0xFFC62828),
      _ => Colors.grey,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(itemStatusLabel(status),
          style: TextStyle(
              fontSize: 11, color: color, fontWeight: FontWeight.w700)),
    );
  }
}
