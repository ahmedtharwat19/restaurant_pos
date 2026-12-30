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
import '../manager/menu_items_screen.dart';
import '../manager/modifier_groups_screen.dart';
import '../manager/restaurant_settings_screen.dart';
import 'proforma_dialog.dart';
import 'tables_screen.dart';
import 'takeaway_handover_screen.dart';

/// Browser-friendly cashier screen: shows live open orders and item statuses
/// for every table plus takeaway orders, and prints a proforma bill.
/// Pure Dart / web-safe (never imports native DB, POS screen or host server).
class WebCashierScreen extends ConsumerStatefulWidget {
  const WebCashierScreen({super.key, String? tableId});

  @override
  ConsumerState<WebCashierScreen> createState() => _WebCashierScreenState();
}

class _WebCashierScreenState extends ConsumerState<WebCashierScreen> {
  static const _brand = Color(0xFF1F4E5F);

  SnapshotData _snap = SnapshotData();
  ValueNotifier<Map<String, dynamic>?>? _live;

  String? _selectedTableId;
  String? _selectedOrderId;
  bool _showAddPanel = false;
  final Map<String, int> _addCart = {};
  bool _sending = false;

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
    if (!mounted) return;
    setState(() {
      _snap = snap;
      // Keep selection valid if order was paid/closed elsewhere.
      if (_selectedOrderId != null &&
          !snap.openOrders
              .any((o) => o['id']?.toString() == _selectedOrderId)) {
        _selectedOrderId = null;
      }
    });
  }

  List<Map<String, dynamic>> get _openOrders => [
        for (final o in _snap.openOrders)
          if (o['status'] == 'open' || o['status'] == null) o,
      ];

  List<Map<String, dynamic>> get _takeawayOrders => [
        for (final o in _openOrders)
          if (o['orderType'] == 'takeaway' || o['tableId'] == null) o,
      ];

  Map<String, dynamic>? _openOrderForTable(String? tableId) {
    if (tableId == null) return null;
    final list = _openOrders
        .where((o) => o['tableId']?.toString() == tableId)
        .toList()
      ..sort((a, b) => (b['createdAt'] ?? '')
          .toString()
          .compareTo((a['createdAt'] ?? '').toString()));
    return list.isEmpty ? null : list.first;
  }

  Map<String, dynamic>? get _selectedOrder {
    if (_selectedOrderId != null) {
      for (final o in _openOrders) {
        if (o['id']?.toString() == _selectedOrderId) return o;
      }
    }
    return _openOrderForTable(_selectedTableId);
  }

  String? _tableName(String? id) {
    if (id == null) return null;
    for (final t in _snap.tables) {
      if (t['id']?.toString() == id) return '${t['name']}';
    }
    return id;
  }

  String? _tableDisplayLabel(String? id) {
    final raw = _tableName(id);
    if (id == null || raw == null) return null;
    return tableDisplayName(id, raw, context.locale.languageCode);
  }

  int _itemCount(Map<String, dynamic> o) {
    var n = 0;
    for (final raw in (o['items'] as List? ?? const [])) {
      if (raw is Map && raw['status'] != 'cancelled') {
        n += ((raw['qty'] as num?) ?? 1).toInt();
      }
    }
    return n;
  }

  void _selectTable(String id) {
    setState(() {
      _selectedTableId = id;
      _selectedOrderId = null;
      _addCart.clear();
    });
  }

  void _selectOrder(Map<String, dynamic> o) {
    setState(() {
      _selectedOrderId = o['id']?.toString();
      _selectedTableId = o['tableId']?.toString();
      _addCart.clear();
    });
  }

  Future<void> _printProforma(Map<String, dynamic> order) =>
      ProformaDialog.showForOrder(
        context,
        ref,
        order: order,
        tableName: _tableName(order['tableId']?.toString()),
      );

  bool get _hasManagerShift {
    final live = liveSnapshot(ref.read(wsClientProvider))?.value;
    if (live != null && live.containsKey('openShift')) {
      return live['openShift'] is Map;
    }
    return _snap.openShift != null;
  }

  Future<void> _sendAdditions() async {
    if (!_hasManagerShift) {
      AppToast.error(context, 'shift.manager_shift_required'.tr());
      return;
    }
    if (_sending || _addCart.isEmpty) return;
    final target = _selectedOrder;
    final tableId = _selectedTableId;
    if (target == null && tableId == null) return;
    final items = [
      for (final e in _addCart.entries)
        if (e.value > 0) {'menuItemId': e.key, 'qty': e.value},
    ].toList();
    if (items.isEmpty) return;
    setState(() => _sending = true);
    try {
      final res = target != null
          ? await sendUiCommand(ref, Cmd.addItems, {
              'orderId': target['id'],
              'items': items,
            })
          : await sendUiCommand(ref, Cmd.createOrder, {
              'orderType': tableId != null ? 'dine_in' : 'takeaway',
              if (tableId != null) 'tableId': tableId,
              'items': items,
            });
      if (!mounted) return;
      if (res['error'] != null) {
        AppToast.error(context, uiErrorText(res['error']));
      } else {
        setState(() {
          _addCart.clear();
          _showAddPanel = false;
          if (res['id'] != null) _selectedOrderId = res['id'].toString();
        });
        AppToast.success(context, 'waiter.order_sent'.tr());
        _load();
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Row(children: [
          const AppLogo(size: 32),
          const SizedBox(width: 10),
          Expanded(
            child: Text('cashier_live.title'.tr(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const CircleAvatar(radius: 4, backgroundColor: Color(0xFF2E7D5B)),
              const SizedBox(width: 6),
              Text('cashier_live.live_badge'.tr(),
                  style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF2E7D5B),
                      fontWeight: FontWeight.w700)),
            ]),
          ),
        ]),
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const TakeawayHandoverScreen())),
            icon: const Icon(Icons.takeout_dining_outlined),
            label: Text('handover.title'.tr()),
            style:
                TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.onSurface),
          ),
          if (ref.watch(currentUserRoleProvider) == 'manager') ...[
            IconButton(
              tooltip: 'settings.title'.tr(),
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const RestaurantSettingsScreen())),
            ),
            IconButton(
              tooltip: 'menu_mgmt.title'.tr(),
              icon: const Icon(Icons.restaurant_menu),
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const MenuItemsScreen())),
            ),
            IconButton(
              tooltip: 'tables.title'.tr(),
              icon: const Icon(Icons.table_restaurant_outlined),
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const TablesScreen())),
            ),
          ],
          IconButton(
            tooltip: 'common.refresh'.tr(),
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
          const LanguageMenuButton(),
          const SessionActions(),
          const SizedBox(width: 6),
        ],
      ),
      body: Column(children: [
        if (ref.watch(currentUserRoleProvider) == 'manager') _buildManagerBar(),
        Expanded(
          child: LayoutBuilder(builder: (context, cons) {
            if (cons.maxWidth >= 980) {
              return Row(children: [
                SizedBox(width: 280, child: _buildTablesPanel()),
                const VerticalDivider(width: 1, color: Color(0xFFE3E8EE)),
                Expanded(child: _buildOrderDetail()),
              ]);
            }
            if (_selectedTableId == null && _selectedOrderId == null) {
              return _buildTablesPanel();
            }
            return Column(children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: () => setState(() {
                    _selectedTableId = null;
                    _selectedOrderId = null;
                  }),
                  icon: const Icon(Icons.arrow_back, size: 18),
                  label: Text('cashier_live.tables'.tr()),
                ),
              ),
              Expanded(child: _buildOrderDetail()),
            ]);
          }),
        ),
      ]),
    );
  }

  Widget _buildManagerBar() => Container(
        width: double.infinity,
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('manager.manager_shortcuts'.tr(),
                style: const TextStyle(
                    fontWeight: FontWeight.w800, color: _brand, fontSize: 12)),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact),
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const RestaurantSettingsScreen())),
              icon: const Icon(Icons.settings_outlined, size: 18),
              label: Text('settings.title'.tr()),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact),
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const MenuItemsScreen())),
              icon: const Icon(Icons.restaurant_menu, size: 18),
              label: Text('menu_mgmt.title'.tr()),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact),
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const TablesScreen())),
              icon: const Icon(Icons.add_business_outlined, size: 18),
              label: Text('tables.add_table'.tr()),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact),
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute(
                      builder: (_) => const ModifierGroupsScreen())),
              icon: const Icon(Icons.tune, size: 18),
              label: Text('modifier.title'.tr()),
            ),
          ],
        ),
      );

  Widget _buildTablesPanel() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.all(14),
        child: Text('cashier_live.tables'.tr(),
            style: const TextStyle(
                fontSize: 16, fontWeight: FontWeight.w800, color: _brand)),
      ),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          children: [
            for (final t in _snap.tables) _tableTile(t),
            if (_takeawayOrders.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 14, 6, 8),
                child: Text('cashier_live.takeaway_orders'.tr(),
                    style: const TextStyle(
                        fontWeight: FontWeight.w800, color: _brand)),
              ),
              for (final o in _takeawayOrders) _takeawayTile(o),
            ],
          ],
        ),
      ),
    ]);
  }

  Widget _tableTile(Map<String, dynamic> t) {
    final id = t['id']?.toString() ?? '';
    final open = _openOrderForTable(id);
    final selected = _selectedTableId == id &&
        (_selectedOrderId == null || open?['id'] == _selectedOrderId);
    final status = t['status']?.toString();
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      color: selected ? Theme.of(context).colorScheme.surfaceContainerHighest : Theme.of(context).colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
            color: selected ? _brand : Theme.of(context).colorScheme.outlineVariant,
            width: selected ? 1.8 : 1),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        onTap: () => _selectTable(id),
        title: Text(
            tableDisplayName(id, '${t['name']}', context.locale.languageCode),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tableStatusLabel(status),
                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            if (open != null)
              Text(
                '${'cashier_live.items_count'.tr(namedArgs: {
                      'count': '${_itemCount(open)}'
                    })} • ${'finance.amount_egp'.tr(namedArgs: {
                      'amount':
                          Money.format(((open['total'] as num?) ?? 0).toInt())
                    })}',
                style: const TextStyle(
                    fontSize: 12, color: _brand, fontWeight: FontWeight.w700),
              ),
          ],
        ),
        trailing: open != null
            ? const Icon(Icons.receipt_long, color: _brand, size: 20)
            : null,
      ),
    );
  }

  Widget _takeawayTile(Map<String, dynamic> o) {
    final selected = _selectedOrderId == o['id']?.toString();
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      color: selected ? Theme.of(context).colorScheme.surfaceContainerHighest : Theme.of(context).colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: selected ? _brand : const Color(0xFFE1E6EC)),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        onTap: () => _selectOrder(o),
        title: Text(
            'cashier_live.order_no'
                .tr(namedArgs: {'orderNo': '${o['orderNo']}'}),
            style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(
            '${_itemCount(o)} • ${Money.format(((o['total'] as num?) ?? 0).toInt())}',
            style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        trailing:
            const Icon(Icons.shopping_bag_outlined, size: 18, color: _brand),
      ),
    );
  }

  Widget _buildOrderDetail() {
    final order = _selectedOrder;
    if (_selectedTableId == null && _selectedOrderId == null && order == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('cashier_live.select_table'.tr(),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ),
      );
    }

    final tableLabel =
        _tableDisplayLabel(order?['tableId']?.toString() ?? _selectedTableId) ??
            'order.takeaway'.tr();

    return Column(children: [
      Container(
        color: Theme.of(context).colorScheme.surface,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(children: [
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tableLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w900,
                      color: _brand)),
              if (order != null)
                Text(
                  '${'cashier_live.order_no'.tr(namedArgs: {
                        'orderNo': '${order['orderNo']}'
                      })} • ${order['orderType'] == 'takeaway' ? 'order.takeaway'.tr() : 'order.dine_in'.tr()}',
                  style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
            ]),
          ),
          OutlinedButton.icon(
            onPressed: (_selectedTableId != null || order != null)
                ? () => setState(() {
                      _showAddPanel = !_showAddPanel;
                      if (!_showAddPanel) _addCart.clear();
                    })
                : null,
            icon: Icon(_showAddPanel ? Icons.close : Icons.add_shopping_cart,
                size: 18),
            label: Text(_showAddPanel
                ? 'common.close'.tr()
                : 'cashier_live.add_items'.tr()),
          ),
        ]),
      ),
      Expanded(
        child: order == null
            ? Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.receipt_outlined,
                      size: 52, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  const SizedBox(height: 12),
                  Text('pos.no_open_orders'.tr(),
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                ]),
              )
            : _buildItemsAndTotals(order),
      ),
      if (_showAddPanel) _buildAddItemsBar(),
    ]);
  }

  Widget _buildItemsAndTotals(Map<String, dynamic> order) {
    final items = [
      for (final raw in (order['items'] as List? ?? const []))
        Map<String, dynamic>.from(raw as Map),
    ].where((i) => i['status'] != 'cancelled').toList();

    String money(num v) =>
        'finance.amount_egp'.tr(namedArgs: {'amount': Money.format(v.toInt())});

    final subtotal = (order['subtotal'] as num?)?.toInt() ??
        items.fold<int>(
            0,
            (s, i) =>
                s +
                ((i['price'] as num?) ?? 0).toInt() *
                    ((i['qty'] as num?) ?? 0).toInt());
    final discount = (order['discount'] as num?)?.toInt() ?? 0;
    final service = (order['service'] as num?)?.toInt() ?? 0;
    final tax = (order['tax'] as num?)?.toInt() ?? 0;
    final total = (order['total'] as num?)?.toInt() ?? subtotal;

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
          ),
          color: Theme.of(context).colorScheme.surface,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  const Expanded(
                      child: Text('',
                          style: TextStyle(fontWeight: FontWeight.w700))),
                  SizedBox(
                      width: 56,
                      child: Text('proforma.qty'.tr(),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Theme.of(context).colorScheme.onSurfaceVariant))),
                  SizedBox(
                      width: 92,
                      child: Text('proforma.total_col'.tr(),
                          textAlign: TextAlign.end,
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Theme.of(context).colorScheme.onSurfaceVariant))),
                  SizedBox(
                      width: 112,
                      child: Text(
                          'common.done'.tr() == 'common.done'
                              ? 'proforma.item'.tr()
                              : '',
                          textAlign: TextAlign.end,
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Theme.of(context).colorScheme.onSurfaceVariant))),
                ]),
              ),
              const Divider(height: 8),
              for (final i in items)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Row(children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                              itemDisplayName(
                                '${i['menuItemId'] ?? ''}',
                                '${i['name'] ?? ''}',
                                context.locale.languageCode,
                              ),
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
                          if (i['notes'] != null && '${i['notes']}'.isNotEmpty)
                            Text('* ${i['notes']}',
                                style: TextStyle(
                                    fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                          const SizedBox(height: 4),
                          _statusChip('${i['status'] ?? 'pending'}'),
                        ],
                      ),
                    ),
                    SizedBox(
                        width: 56,
                        child: Text('×${i['qty']}',
                            textAlign: TextAlign.center,
                            style:
                                const TextStyle(fontWeight: FontWeight.w700))),
                    SizedBox(
                        width: 92,
                        child: Text(
                            Money.format((((i['price'] as num?) ?? 0) *
                                    ((i['qty'] as num?) ?? 0))
                                .toInt()),
                            textAlign: TextAlign.end,
                            style:
                                const TextStyle(fontWeight: FontWeight.w700))),
                    const SizedBox(width: 112),
                  ]),
                ),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          elevation: 0,
          color: Theme.of(context).colorScheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(children: [
              _sumRow('pos.subtotal'.tr(), money(subtotal)),
              if (discount > 0)
                _sumRow('pos.discount'.tr(), '-${money(discount)}'),
              if (service > 0) _sumRow('pos.service'.tr(), money(service)),
              _sumRow('pos.tax_included'.tr(), money(tax)),
              const Divider(height: 20),
              Row(children: [
                Expanded(
                    child: Text('pos.grand_total'.tr(),
                        style: const TextStyle(
                            fontSize: 18, fontWeight: FontWeight.w900))),
                Text(money(total),
                    style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        color: _brand)),
              ]),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: _brand,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                  ),
                  onPressed: () => _printProforma(order),
                  icon: const Icon(Icons.print),
                  label: Text('proforma.button'.tr(),
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w800)),
                ),
              ),
            ]),
          ),
        ),
      ],
    );
  }

  Widget _sumRow(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(k)),
          Text(v, style: const TextStyle(fontWeight: FontWeight.w600)),
        ]),
      );

  Widget _statusChip(String status) {
    final color = switch (status) {
      'pending' => const Color(0xFF546E7A),
      'cooking' => const Color(0xFFB26A00),
      'ready' => const Color(0xFF2E7D5B),
      'served' => const Color(0xFF1F4E5F),
      'cancelled' => const Color(0xFFC62828),
      _ => Theme.of(context).colorScheme.onSurfaceVariant,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(itemStatusLabel(status),
          style: TextStyle(
              fontSize: 11, color: color, fontWeight: FontWeight.w700)),
    );
  }

  Widget _buildAddItemsBar() {
    final menu = [
      for (final m in _snap.menuItems)
        if (m['isAvailable'] != false) m,
    ];
    final count = _addCart.values.fold<int>(0, (a, b) => a + b);
    return Container(
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.38),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
      ),
      child: Column(children: [
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.all(10),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 220,
              mainAxisExtent: 54,
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
            ),
            itemCount: menu.length,
            itemBuilder: (_, i) {
              final m = menu[i];
              final id = m['id']?.toString() ?? '';
              final qty = _addCart[id] ?? 0;
              return InkWell(
                onTap: () => setState(() => _addCart[id] = qty + 1),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: qty > 0
                        ? Theme.of(context).colorScheme.surfaceContainerHighest
                        : Theme.of(context).colorScheme.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: qty > 0 ? _brand : Theme.of(context).colorScheme.outlineVariant),
                  ),
                  child: Row(children: [
                    MenuItemImage(
                      imageUrl: m['imageUrl']?.toString(),
                      width: 36,
                      height: 36,
                      iconSize: 18,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                          itemDisplayName(
                              id, '${m['name']}', context.locale.languageCode),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12)),
                    ),
                    if (qty > 0)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(start: 4),
                        child: Text('×$qty',
                            style: const TextStyle(
                                color: _brand, fontWeight: FontWeight.w800)),
                      ),
                  ]),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          child: Row(children: [
            Expanded(
                child: Text('${'waiter.new_items'.tr()}: $count',
                    style: const TextStyle(fontWeight: FontWeight.w700))),
            FilledButton(
              onPressed: _sending || count == 0 ? null : _sendAdditions,
              child: Text(_selectedOrder != null
                  ? 'pos.send_additions'.tr()
                  : 'pos.send_order'.tr()),
            ),
          ]),
        ),
      ]),
    );
  }
}
