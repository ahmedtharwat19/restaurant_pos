import 'dart:convert';

import 'package:drift/drift.dart' hide Column;
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../bootstrap.dart';
import '../../core/localization/entity_names.dart';
import '../../core/network/protocol.dart';
import '../../core/network/snapshot.dart';
import '../../core/network/ui_command.dart';
import '../../core/utils/money.dart';
import '../../core/utils/status_labels.dart';
import '../../core/utils/toast.dart';
import '../../core/widgets/app_brand.dart';
import '../../core/widgets/language_button.dart';
import '../../core/widgets/menu_item_image.dart';
import '../../core/widgets/session_actions.dart';
import '../manager/manager_screen.dart';
import '../manager/pending_devices_screen.dart';
import '../manager/restaurant_settings_screen.dart';
import 'proforma_dialog.dart';
import 'receipt_slide_dialog.dart';
import 'shift_screen.dart';
import 'tables_screen.dart';
import 'takeaway_handover_screen.dart';

class PosScreen extends ConsumerStatefulWidget {
  const PosScreen({super.key, this.tableId});
  final String? tableId;

  @override
  ConsumerState<PosScreen> createState() => _PosScreenState();
}

class _CartLine {
  _CartLine({
    required this.menuItemId,
    required this.name,
    required this.price,
    required this.taxRateBp,
    required this.costSnapshot,
    this.modifiers = const {},
    this.prepStation = 'kitchen',
  });

  final String menuItemId;
  final String name;
  final int price; // piasters
  final int taxRateBp;
  final int costSnapshot; // تكلفة المكونات لهذا العنصر وقت الإضافة (بالقرش)
  final Map<String, int> modifiers; // modifierOptionId -> priceAdjustment
  int qty = 1;
  String? notes;
  int sentQty = 0; // qty already sent to host for current order
  String? itemId; // server orderItem id once persisted
  String status = 'pending'; // live kitchen status of the sent line
  String prepStation; // kitchen | drinks | direct

  int get unsentQty => qty - sentQty;
  int get modifierAdjustment => modifiers.values.fold<int>(0, (s, a) => s + a);
  int get lineTotal => (price + modifierAdjustment) * qty;
  int get lineCost => costSnapshot * qty;
}

class _PosScreenState extends ConsumerState<PosScreen> {
  final _search = TextEditingController();
  final _customerLabel = TextEditingController();
  final _discountCtrl = TextEditingController(text: '0');
  String? _selectedCategoryId;
  String _orderType = 'dine_in';
  String? _selectedTableId;
  String? _selectedTableName;
  String? _activeOrderId;
  String? _activeOrderNo;
  String? _activeOrderStatus = 'open';
  String? _initialTableId;
  String _discountType = 'fixed';
  final List<_CartLine> _cart = [];
  bool _busy = false;
  String? _error;
  int _taxRateBp = 1400;
  int _servicePctBp = 0;
  bool _serviceTaxable = true;
  String _taxMode = 'inclusive';
  Map<String, dynamic>? _shift;
  bool _shiftLoading = false;
  String? _receiptPrinterId;
  ValueNotifier<Map<String, dynamic>?>? _liveSnap;
  Map<String, String> _stationByMenuItem = {};
  static const Set<String> _validStations = {'kitchen', 'drinks', 'direct'};

  Future<Map<String, String>> _loadPrepStations() async {
    final db = ref.read(databaseProvider);
    final cats = await (db.select(db.categories)).get();
    final items = await (db.select(db.menuItems)).get();
    final catMap = {for (final c in cats) c.id: c.prepStation};
    return {
      for (final i in items)
        i.id: (i.prepStation != null && _validStations.contains(i.prepStation))
            ? i.prepStation!
            : (_validStations.contains(catMap[i.categoryId])
                ? catMap[i.categoryId]!
                : 'kitchen'),
    };
  }


  @override
  void initState() {
    super.initState();
    _initialTableId = widget.tableId;
    _liveSnap = liveSnapshot(ref.read(wsClientProvider));
    _liveSnap?.addListener(_onLiveSnapshot);
    _loadSettings();
    _loadShift();
    _selectInitialTable();
  }

  @override
  void dispose() {
    _liveSnap?.removeListener(_onLiveSnapshot);
    _search.dispose();
    _customerLabel.dispose();
    _discountCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final db = ref.read(databaseProvider);
    Future<int> intSetting(String key, int fallback) async {
      final r = await (db.select(db.settings)..where((t) => t.key.equals(key)))
          .getSingleOrNull();
      if (r == null) return fallback;
      final v = jsonDecode(r.valueJson);
      return v is int ? v : int.tryParse('$v') ?? fallback;
    }

    Future<bool> boolSetting(String key, bool fallback) async {
      final r = await (db.select(db.settings)..where((t) => t.key.equals(key)))
          .getSingleOrNull();
      if (r == null) return fallback;
      final v = jsonDecode(r.valueJson);
      return v is bool ? v : fallback;
    }

    final tax = await intSetting('defaultTaxRate', 1400);
    final svc = await intSetting('servicePct', 0);
    final svcTaxable = await boolSetting('serviceTaxable', true);
    final taxMode = await (db.select(db.settings)
          ..where((t) => t.key.equals('taxMode')))
        .getSingleOrNull();
    final mode = taxMode == null
        ? 'inclusive'
        : (jsonDecode(taxMode.valueJson) as String? ?? 'inclusive');
    if (mounted) {
      setState(() {
        _taxRateBp = tax;
        _servicePctBp = svc;
        _serviceTaxable = svcTaxable;
        _taxMode = mode;
      });
    }
    final cpRow = await (db.select(db.settings)
          ..where((t) => t.key.equals('cashierPrinterId')))
        .getSingleOrNull();
    if (mounted && cpRow != null) {
      setState(
          () => _receiptPrinterId = jsonDecode(cpRow.valueJson) as String?);
    }
    _loadShift();
  }

  Future<void> _loadShift() async {
    if (_shiftLoading) return;
    final db = ref.read(databaseProvider);
    if (mounted) setState(() => _shiftLoading = true);
    try {
      final rows = await (db.select(db.shifts)
            ..where((t) => t.closedAt.isNull())
            ..orderBy([(t) => OrderingTerm.desc(t.openedAt)]))
          .get();
      Map<String, dynamic>? found;
      for (final sh in rows) {
        final opener = await (db.select(db.users)
              ..where((t) => t.id.equals(sh.cashierId)))
            .getSingleOrNull();
        if (opener?.role == 'manager') {
          found = {
            'id': sh.id,
            'openingCash': sh.openingCash,
            'openedAt': sh.openedAt,
          };
          break;
        }
      }
      if (mounted) {
        setState(() => _shift = found);
      }
    } finally {
      if (mounted) setState(() => _shiftLoading = false);
    }
  }

  Future<void> _selectInitialTable() async {
    if (_initialTableId == null || _selectedTableId != null) return;
    final db = ref.read(databaseProvider);
    final t = await (db.select(db.diningTables)
          ..where((t) => t.id.equals(_initialTableId!)))
        .getSingleOrNull();
    if (!mounted || t == null) return;
    setState(() {
      _selectedTableId = t.id;
      _selectedTableName = t.name;
      _orderType = 'dine_in';
    });
  }

  Future<void> _closeShift() async {
    if (_shift == null) return;
    final userId = ref.read(currentUserIdProvider);
    if (userId == null) return;
    final amountCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('shift.close_title'.tr()),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('pos.opening_cash_pos'
              .tr(namedArgs: {'0': Money.format(_shift!['openingCash'] as int)})),
          const SizedBox(height: 12),
          TextField(
            controller: amountCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'shift.actual_cash'.tr(),
              helperText: 'shift.actual_cash_hint'.tr(),
            ),
          ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('common.cancel'.tr())),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('shift.close_button'.tr()),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final actual = Money.parseOrNull(amountCtrl.text.trim());
    if (actual == null || actual < 0) {
      _showSnack('shift.enter_correct_amount'.tr());
      return;
    }
    setState(() => _busy = true);
    try {
      final res = await _sendCommand(Cmd.closeShift, {
        'shiftId': _shift!['id'] as String,
        'actualCash': actual,
      });
      if (res == null) return;
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('shift.shift_closed'.tr()),
            content: Text(
              'shift.shift_closed_detail'.tr(namedArgs: {
                'expected': Money.format(res['expectedCash'] as int),
                'actual': Money.format(res['actualCash'] as int),
                'difference': Money.format(res['difference'] as int),
              }),
            ),
            actions: [
              FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text('common.done'.tr())),
            ],
          ),
        );
      }
      await _loadShift();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  int get _subtotal => _cart.fold(0, (s, l) => s + l.lineTotal);
  int get _discount {
    if (_discountType == 'complimentary') return _subtotal;
    final v = Money.parseOrNull(_discountCtrl.text.trim()) ?? 0;
    if (v < 0) return 0;
    return v > _subtotal ? _subtotal : v;
  }

  int get _service => (_subtotal * _servicePctBp) ~/ 10000;
  int get _gross => _subtotal - _discount + _service;
  int get _tax {
    final taxableGross = _serviceTaxable ? _gross : _subtotal - _discount;
    if (_taxMode == 'exclusive') {
      return (taxableGross * _taxRateBp) ~/ 10000;
    }
    return taxableGross - ((taxableGross * 10000) ~/ (10000 + _taxRateBp));
  }

  int get _total => _taxMode == 'exclusive' ? _gross + _tax : _gross;
  bool get _hasUnsentItems => _cart.any((l) => l.unsentQty > 0);

  Future<int> _ingredientCostForMenuItem(String menuItemId) async {
    final db = ref.read(databaseProvider);
    final recipes = await (db.select(db.recipeItems)
          ..where((t) => t.menuItemId.equals(menuItemId)))
        .get();
    if (recipes.isEmpty) return 0;
    final ingredientIds = recipes.map((r) => r.ingredientId).toSet();
    final ingredients = await (db.select(db.ingredients)
          ..where((t) => t.id.isIn([...ingredientIds])))
        .get();
    final costById = {for (final ing in ingredients) ing.id: ing.costPerUnit};
    return recipes.fold<int>(0, (sum, r) {
      final unitCost = costById[r.ingredientId] ?? 0;
      return sum + int.parse((unitCost * r.qty).toString());
    });
  }

  void _addItem(MenuItem item) async {
    // check for modifier groups attached to this menu item
    final db = ref.read(databaseProvider);
    final groups = await (db.select(db.menuItemModifierGroups)
          ..where((t) => t.menuItemId.equals(item.id)))
        .get();
    Map<String, int> selectedMods = {};
    if (groups.isNotEmpty) {
      final result = await _showModifierDialog(item, groups, db);
      if (result == null) return; // user cancelled
      selectedMods = result;
    }
    if (_stationByMenuItem.isEmpty) {
      final stations = await _loadPrepStations();
      if (!mounted) return;
      _stationByMenuItem = stations;
    }
    if (_stationByMenuItem.isEmpty) {
      final stations = await _loadPrepStations();
      if (!mounted) return;
      _stationByMenuItem = stations;
    }
    setState(() {
      _error = null;
      final existing = _cart.where((l) =>
          l.menuItemId == item.id &&
          l.notes == null &&
          l.modifiers.length == selectedMods.length &&
          !l.modifiers.entries.any(
              (e) => !selectedMods.entries.contains(MapEntry(e.key, e.value))));
      if (existing.isNotEmpty) {
        existing.first.qty++;
      } else {
        _ingredientCostForMenuItem(item.id).then((cost) {
          if (!mounted) return;
          setState(() {
            final already = _cart.where((l) => l.menuItemId == item.id);
            if (already.isNotEmpty) {
              already.first.qty++;
            } else {
              _cart.add(_CartLine(
                menuItemId: item.id,
                name: item.name,
                price: item.price,
                taxRateBp: item.taxRate,
                costSnapshot: cost,
                modifiers: selectedMods,
                prepStation: _stationByMenuItem[item.id] ?? 'kitchen',
              ));
            }
          });
        });
      }
    });
  }

  Future<Map<String, int>?> _showModifierDialog(
      MenuItem item, List<MenuItemModifierGroup> groups, AppDatabase db) async {
    final selections = <String, int>{}; // modifierOptionId -> priceAdjustment
    for (final g in groups) {
      final mg = await (db.select(db.modifierGroups)
            ..where((t) => t.id.equals(g.modifierGroupId)))
          .getSingleOrNull();
      if (!mounted) return null;
      if (mg == null || !mg.isActive) continue;
      final options = await (db.select(db.modifierOptions)
            ..where((t) => t.groupId.equals(mg.id) & t.isActive.equals(true))
            ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]))
          .get();
      if (!mounted) return null;
      if (options.isEmpty) continue;
      final selected = <String>{}; // selected option IDs for this group
      for (final o in options) {
        if (o.isDefault) selected.add(o.id);
      }
      final maxSelect = mg.maxSelection > 0 ? mg.maxSelection : options.length;
      final minSelect = mg.isRequired
          ? (mg.minSelection > 0 ? mg.minSelection : 1)
          : mg.minSelection;
      final result = await showModalBottomSheet<Map<String, int>>(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModalState) => Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${mg.name} ${mg.isRequired ? 'pos.modifier_required'.tr() : 'pos.modifier_optional'.tr()}',
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                  const SizedBox(height: 12),
                  ...options.map((o) {
                    final isSel = selected.contains(o.id);
                    return ListTile(
                      leading: Checkbox(
                          value: isSel,
                          onChanged: isSel && selected.length <= minSelect
                              ? null
                              : (_) {
                                  setModalState(() {
                                    if (isSel) {
                                      selected.remove(o.id);
                                    } else {
                                      if (maxSelect == 1) {
                                        selected.clear();
                                      } else if (selected.length >= maxSelect) {
                                        return;
                                      }
                                      selected.add(o.id);
                                    }
                                  });
                                }),
                      title: Text(o.name),
                      subtitle: o.priceAdjustment != 0
                          ? Text(
                              'finance.amount_egp'.tr(namedArgs: {
                                'amount':
                                    '${o.priceAdjustment > 0 ? '+' : ''}${Money.format(o.priceAdjustment)}'
                              }),
                              style: const TextStyle(fontSize: 12),
                            )
                          : null,
                    );
                  }),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: Text('common.cancel'.tr())),
                      const SizedBox(width: 12),
                      FilledButton(
                        onPressed: selected.length < minSelect
                            ? null
                            : () {
                                for (final oid in selected) {
                                  final opt =
                                      options.firstWhere((o) => o.id == oid);
                                  selections[oid] = opt.priceAdjustment;
                                }
                                Navigator.pop(ctx, selections);
                              },
                        child: Text('common.ok'.tr()),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      if (!mounted) return null;
      if (result == null) return null; // user cancelled at any group
    }
    return selections;
  }

  void _inc(_CartLine line) => setState(() => line.qty++);

  void _dec(_CartLine line) {
    setState(() {
      if (line.qty > 1) {
        if (line.qty - 1 < line.sentQty) return;
        line.qty--;
      } else {
        if (line.sentQty > 0) return;
        _cart.remove(line);
      }
    });
  }

  void _removeLine(_CartLine line) {
    if (line.sentQty > 0) return;
    setState(() => _cart.remove(line));
  }

  Future<void> _editNotes(_CartLine line) async {
    final ctrl = TextEditingController(text: line.notes ?? '');
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('pos.note_label'.tr(namedArgs: {
          'itemName':
              itemDisplayName(line.menuItemId, line.name, ctx.locale.languageCode)
        })),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: 'pos.note_hint'.tr(),
            border: OutlineInputBorder(),
          ),
          maxLines: 2,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('common.cancel'.tr())),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: Text('common.save'.tr())),
        ],
      ),
    );
    ctrl.dispose();
    if (res != null) {
      setState(() => line.notes = res.isEmpty ? null : res);
    }
  }

  void _clearCart() {
    setState(() {
      _cart.clear();
      _activeOrderId = null;
      _activeOrderNo = null;
      _activeOrderStatus = 'open';
      _discountCtrl.text = '0';
      _error = null;
      _customerLabel.clear();
      _selectedTableId = null;
      _selectedTableName = null;
    });
  }

  Future<Map<String, dynamic>?> _sendCommand(
      String type, Map<String, dynamic> payload) async {
    final ws = ref.read(wsClientProvider);
    final userId = ref.read(currentUserIdProvider);
    if (ws == null || userId == null) {
      setState(() => _error = 'pos.shift_not_logged'.tr());
      return null;
    }
    final reqId = const Uuid().v4();
    final res = await ws.sendCommand(
      jsonEncode({
        'kind': 'command',
        'requestId': reqId,
        'userId': userId,
        'type': type,
        'payload': payload,
      }),
      reqId,
    );
    if (res is Map && res['error'] != null) {
      setState(() => _error = uiErrorText(res['error']));
      return null;
    }
    return Map<String, dynamic>.from(res as Map);
  }

  Future<void> _newOrder() async {
    // Send current order if has unsent items
    if (_cart.isNotEmpty && _hasUnsentItems) {
      await _sendOrder();
    }
    setState(() {
      _cart.clear();
      _activeOrderId = null;
      _activeOrderNo = null;
      _activeOrderStatus = null;
      _selectedTableId = null;
      _selectedTableName = null;
      _orderType = 'takeaway';
      _error = null;
    });
    _showSnack('pos.new_order_hint'.tr());
  }

  Future<void> _showOpenOrders() async {
    try {
      final res = await _sendCommand(Cmd.getOpenOrders, {});
      if (res == null) return;
      final orders = (res['orders'] as List?) ?? [];
      if (orders.isEmpty) {
        _showSnack('pos.no_open_orders'.tr());
        return;
      }
      if (!mounted) return;
      final db = ref.read(databaseProvider);
      final tableRows = await db.select(db.diningTables).get();
      final tableNames = {for (final t in tableRows) t.id: t.name};
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('pos.open_orders'.tr()),
          content: SizedBox(
            width: 400,
            height: 300,
            child: ListView.builder(
              itemCount: orders.length,
              itemBuilder: (ctx, i) {
                final lang = ctx.locale.languageCode;
                final o = orders[i] as Map<String, dynamic>;
                final items = (o['items'] as List?) ?? [];
                final tid = o['tableId']?.toString();
                final tableLabel = tid == null
                    ? null
                    : tableDisplayName(tid, tableNames[tid] ?? tid, lang);
                final itemLabels = [
                  for (final raw in items)
                    if (raw is Map)
                      itemDisplayName('${raw['menuItemId'] ?? ''}',
                          '${raw['name'] ?? ''}', lang),
                ].join(', ');
                final orderKind = tableLabel ??
                    (o['orderType'] == 'takeaway'
                        ? 'order.takeaway'.tr()
                        : 'order.dine_in'.tr());
                return ListTile(
                  title: Text('${o['orderNo']} — $orderKind',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('pos.open_order_subtitle'.tr(namedArgs: {
                        'count': '${items.length}',
                        'total': Money.format(o['total'] as int)
                      })),
                      if (itemLabels.isNotEmpty)
                        Text(itemLabels,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    ],
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _loadOpenOrder(o);
                  },
                );
              },
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('common.close'.tr())),
          ],
        ),
      );
    } catch (e) {
      _showSnack('pos.error_prefix'.tr(namedArgs: {'error': '$e'}));
    }
  }

  Future<void> _loadOpenOrder(Map<String, dynamic> o,
      {String? tableName}) async {
    final tableId = o['tableId'] as String?;
    var resolvedTableName = tableName;
    if (resolvedTableName == null && tableId != null) {
      final db = ref.read(databaseProvider);
      final tRow = await (db.select(db.diningTables)
            ..where((t) => t.id.equals(tableId)))
          .getSingleOrNull();
      resolvedTableName = tRow?.name;
    }
    final stations = await _loadPrepStations();
    if (!mounted) return;
    setState(() {
      _stationByMenuItem = stations;
      _cart.clear();
      _activeOrderId = o['id'] as String?;
      _activeOrderNo = o['orderNo'] as String?;
      _activeOrderStatus = (o['status'] as String?) ?? 'open';
      _selectedTableId = tableId;
      _selectedTableName = resolvedTableName;
      _orderType = o['orderType'] as String? ?? 'takeaway';
      final items = (o['items'] as List?) ?? [];
      for (final it in items) {
        final m = Map<String, dynamic>.from(it as Map);
        if (m['status'] == 'cancelled') continue;
        final line = _CartLine(
          menuItemId: m['menuItemId'] as String,
          name: m['name'] as String? ?? m['menuItemId'] as String,
          price: m['price'] as int,
          taxRateBp: m['taxRateBp'] as int? ?? 1400,
          costSnapshot: m['costSnapshot'] as int? ?? 0,
          prepStation: (m['prepStation'] as String?) ??
              stations[m['menuItemId']] ??
              'kitchen',
        );
        line.qty = m['qty'] as int;
        line.sentQty = m['sentQty'] as int? ?? m['qty'] as int;
        line.notes = m['notes'] as String?;
        line.itemId = m['id'] as String?;
        line.status = (m['status'] as String?) ?? 'pending';
        _cart.add(line);
      }
      _error = null;
    });
    _showSnack(
        'pos.order_loaded'.tr(namedArgs: {'orderNo': '${o['orderNo']}'}));
  }

  /// Keeps the open order's sent lines and their kitchen statuses in sync with
  /// live server snapshots (waiter additions / KDS ready & served updates)
  /// without touching unsent lines the cashier is currently building.
  void _onLiveSnapshot() {
    final v = _liveSnap?.value;
    if (v != null && mounted && v.containsKey('openShift')) {
      final serverShift = v['openShift'] is Map
          ? Map<String, dynamic>.from(v['openShift'] as Map)
          : null;
      if (serverShift?['id'] != _shift?['id']) {
        _loadShift();
      }
    }
    final oid = _activeOrderId;
    if (oid == null || v == null || !mounted) return;
    final snap = SnapshotData.fromJson(v);
    Map<String, dynamic>? match;
    for (final o in snap.openOrders) {
      if (o['id']?.toString() == oid) {
        match = o;
        break;
      }
    }
    if (match == null) return;
    final matchedOrder = match;
    final rawItems = [
      for (final e in (match['items'] as List? ?? const []))
        Map<String, dynamic>.from(e as Map),
    ].where((it) => it['status'] != 'cancelled').toList();

    setState(() {
      final knownIds = <String>{
        for (final l in _cart)
          if (l.itemId != null) l.itemId!,
      };
      final used = <int>{};
      for (final l in _cart) {
        if (l.sentQty <= 0) continue;
        Map<String, dynamic>? found;
        for (var i = 0; i < rawItems.length; i++) {
          if (used.contains(i)) continue;
          final it = rawItems[i];
          if (l.itemId != null && it['id']?.toString() == l.itemId) {
            found = it;
            used.add(i);
            break;
          }
          if (l.itemId == null && it['menuItemId'] == l.menuItemId) {
            found = it;
            used.add(i);
            break;
          }
        }
        if (found != null) {
          l.itemId ??= found['id']?.toString();
          l.status = (found['status'] as String?) ?? 'pending';
          if (!_hasUnsentItems) {
            l.qty = (found['qty'] as num?)?.toInt() ?? l.qty;
            l.sentQty = l.qty;
          }
        }
      }
      if (!_hasUnsentItems) {
        final serverIds = {
          for (final it in rawItems) it['id']?.toString(),
        };
        _cart.removeWhere((l) =>
            l.sentQty > 0 && l.itemId != null && !serverIds.contains(l.itemId));
      }
      if (!_hasUnsentItems) {
        for (final it in rawItems) {
          final id = it['id']?.toString();
          if (id != null && knownIds.contains(id)) continue;
          final alreadyByMenu = _cart.any((l) =>
              l.itemId == null &&
              l.menuItemId == it['menuItemId'] &&
              l.qty == it['qty']);
          if (alreadyByMenu) continue;
          final line = _CartLine(
            prepStation: (it['prepStation'] as String?) ??
                _stationByMenuItem['${it['menuItemId']}'] ??
                'kitchen',
            menuItemId: '${it['menuItemId']}',
            name: '${it['name']}',
            price: (it['price'] as num?)?.toInt() ?? 0,
            taxRateBp: (it['taxRateBp'] as num?)?.toInt() ?? 1400,
            costSnapshot: 0,
          );
          line.qty = (it['qty'] as num?)?.toInt() ?? 1;
          line.sentQty = line.qty;
          line.notes = it['notes'] as String?;
          line.itemId = id;
          line.status = (it['status'] as String?) ?? 'pending';
          _cart.add(line);
        }
      }
      final tid = matchedOrder['tableId']?.toString();
      if (tid != null) {
        for (final t in snap.tables) {
          if (t['id']?.toString() == tid) {
            _selectedTableName = '${t['name']}';
            break;
          }
        }
      }
    });
  }

  Future<void> _sendOrder() async {
    if (_shift == null) {
      _showSnack('shift.manager_shift_required'.tr());
      return;
    }
    if (_cart.isEmpty) {
      setState(() => _error = 'pos.add_items'.tr());
      return;
    }
    if (_orderType == 'dine_in' && _selectedTableId == null) {
      setState(() => _error = 'pos.select_table'.tr());
      return;
    }
    if (!_hasUnsentItems && _activeOrderId != null) {
      setState(() => _error = 'pos.no_new_items'.tr());
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_activeOrderId == null) {
        final items = _cart
            .map((l) => {
                  'id': const Uuid().v4(),
                  'menuItemId': l.menuItemId,
                  'qty': l.qty,
                  'notes': l.notes,
                  'costSnapshot': l.costSnapshot,
                  'modifiers': l.modifiers.entries
                      .map((e) => {
                            'modifierOptionId': e.key,
                            'priceAdjustment': e.value,
                          })
                      .toList(),
                })
            .toList();
        final res = await _sendCommand(Cmd.createOrder, {
          'id': const Uuid().v4(),
          'orderType': _orderType,
          'tableId': _orderType == 'dine_in' ? _selectedTableId : null,
          'customerLabel':
              _orderType == 'takeaway' && _customerLabel.text.trim().isNotEmpty
                  ? _customerLabel.text.trim()
                  : null,
          'items': items,
        });
        if (res == null) return;
        _applyOrderResponse(res, markAllSent: true);
        final sentStations = _cart.map((l) => l.prepStation).toSet();
        final msgKey =
            sentStations.isNotEmpty && sentStations.every((s) => s == 'direct')
                ? 'pos.order_sent_ready'
                : sentStations.contains('direct')
                    ? 'pos.order_sent_mixed'
                    : 'pos.order_sent';
        _showSnack(msgKey.tr(namedArgs: {'orderNo': _activeOrderNo ?? ''}));
      } else {
        final newItems = <Map<String, dynamic>>[];
        for (final l in _cart) {
          if (l.unsentQty > 0) {
            newItems.add({
              'id': const Uuid().v4(),
              'menuItemId': l.menuItemId,
              'qty': l.unsentQty,
              'notes': l.notes,
              'costSnapshot': l.costSnapshot,
              'modifiers': l.modifiers.entries
                  .map((e) => {
                        'modifierOptionId': e.key,
                        'priceAdjustment': e.value,
                      })
                  .toList(),
            });
          }
        }
        if (newItems.isEmpty) return;
        final res = await _sendCommand(Cmd.addItems, {
          'orderId': _activeOrderId,
          'items': newItems,
        });
        if (res == null) return;
        _applyOrderResponse(res, markAllSent: true);
        _showSnack('pos.items_added'.tr());
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _applyOrderResponse(Map<String, dynamic> res,
      {bool markAllSent = false}) {
    setState(() {
      _activeOrderId = res['id'] as String? ?? _activeOrderId;
      _activeOrderNo = res['orderNo'] as String? ?? _activeOrderNo;
      _activeOrderStatus = res['status'] as String? ?? _activeOrderStatus;
      if (markAllSent) {
        final rItems = [
          for (final e in (res['items'] as List? ?? const []))
            Map<String, dynamic>.from(e as Map),
        ];
        final used = <int>{};
        for (final l in _cart) {
          l.sentQty = l.qty;
          for (var i = 0; i < rItems.length; i++) {
            if (used.contains(i)) continue;
            if (rItems[i]['menuItemId'] == l.menuItemId) {
              l.itemId = rItems[i]['id']?.toString() ?? l.itemId;
              l.status = (rItems[i]['status'] as String?) ?? l.status;
              used.add(i);
              break;
            }
          }
        }
      }
    });
  }

  Future<void> _applyDiscount() async {
    if (_shift == null) {
      _showSnack('shift.manager_shift_required'.tr());
      return;
    }
    if (_activeOrderId == null) {
      setState(() => _error = 'pos.send_first'.tr());
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await _sendCommand(Cmd.applyDiscount, {
        'orderId': _activeOrderId,
        'discount': _discountType == 'complimentary' ? _subtotal : _discount,
        'discountType': _discountType,
      });
      if (res == null) return;
      _applyOrderResponse(res);
      _showSnack('pos.discount_applied'.tr());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _voidItem(_CartLine line) async {
    if (_shift == null) {
      _showSnack('shift.manager_shift_required'.tr());
      return;
    }
    if (line.itemId == null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('pos.void_item'.tr()),
        content: Text('pos.void_confirm'.tr(namedArgs: {
          'name': line.name,
        })),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('common.cancel'.tr())),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('pos.void'.tr()),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    setState(() => _busy = true);
    try {
      final res = await _sendCommand(Cmd.voidItem, {
        'itemId': line.itemId,
      });
      if (res == null) return;
      _applyOrderResponse(res);
      _showSnack('pos.item_voided'.tr());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelOrder() async {
    if (_shift == null) {
      _showSnack('shift.manager_shift_required'.tr());
      return;
    }
    if (_activeOrderId == null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('pos.cancel_order'.tr()),
        content: Text('pos.cancel_confirm'.tr(namedArgs: {
          'orderNo': _activeOrderNo ?? '',
        })),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('common.cancel'.tr())),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('pos.cancel'.tr()),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    setState(() => _busy = true);
    try {
      final res = await _sendCommand(Cmd.cancelOrder, {
        'orderId': _activeOrderId,
      });
      if (res == null) return;
      _applyOrderResponse(res);
      setState(() {
        _activeOrderId = null;
        _activeOrderNo = null;
        _activeOrderStatus = 'cancelled';
      });
      _showSnack('pos.order_cancelled'.tr());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _testPrint() async {
    if (_receiptPrinterId == null) {
      _showSnack('pos.no_receipt_printer'.tr());
      return;
    }
    final res = await _sendCommand(Cmd.testPrinter, {
      'id': _receiptPrinterId,
    });
    if (res == null) return;
    _showSnack('pos.test_print_sent'.tr());
  }

  Future<void> _payOrder() async {
    if (_shift == null) {
      _showSnack('shift.manager_shift_required'.tr());
      return;
    }
    if (_activeOrderId == null) {
      setState(() => _error = 'pos.pay_first'.tr());
      return;
    }
    if (_hasUnsentItems) {
      setState(() => _error = 'pos.unsent_items'.tr());
      return;
    }
    final payments = await showDialog<List<Map<String, dynamic>>>(
      context: context,
      builder: (ctx) => _PaymentDialog(total: _total),
    );
    if (payments == null || payments.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_discount > 0) {
        final discRes = await _sendCommand(Cmd.applyDiscount, {
          'orderId': _activeOrderId,
          'discount': _discount,
          'discountType': 'fixed',
        });
        if (discRes == null) return;
      }
      final res = await _sendCommand(Cmd.payOrder, {
        'orderId': _activeOrderId,
        'payments': payments
            .map((p) => {
                  'id': const Uuid().v4(),
                  'method': p['method'],
                  'amount': p['amount'],
                })
            .toList(),
      });
      if (res == null) return;
      final paid = payments.fold<int>(0, (a, p) => a + (p['amount'] as int));
      final change = (res['change'] as int?) ?? 0;
      if (mounted) {
        await ReceiptSlideDialog.show(
          context,
          total: Money.format(_total),
          paid: Money.format(paid),
          change: Money.format(change),
          orderId: _activeOrderId,
        );
      }
      _clearCart();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    AppToast.show(context, message: msg);
  }

  Future<void> _pickTable() async {
    final db = ref.read(databaseProvider);
    final tables = await (db.select(db.diningTables)
          ..orderBy([(t) => OrderingTerm.asc(t.name)]))
        .get();
    if (!mounted) return;
    final picked = await showDialog<DiningTable>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('pos.select_table'.tr()),
        content: SizedBox(
          width: 420,
          child: tables.isEmpty
              ? Text('pos.no_tables'.tr())
              : Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final t in tables)
                      ChoiceChip(
                        label: Text(
                          '${tableDisplayName(t.id, t.name, ctx.locale.languageCode)} (${_tableStatusAr(t.status)})',
                        ),
                        selected: t.id == _selectedTableId,
                        onSelected: (_) => Navigator.pop(ctx, t),
                      ),
                  ],
                ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('common.close'.tr())),
        ],
      ),
    );
    if (picked != null) {
      await _selectTableAndLoadOrder(picked.id, picked.name);
    }
  }

  Future<void> _selectTableAndLoadOrder(
      String tableId, String tableName) async {
    final res = await _sendCommand(Cmd.getOpenOrders, {});
    if (!mounted) return;
    Map<String, dynamic>? existing;
    for (final raw in (res?['orders'] as List? ?? const [])) {
      if (raw is Map && raw['tableId']?.toString() == tableId) {
        existing = Map<String, dynamic>.from(raw);
        break;
      }
    }
    final differentTarget = _activeOrderId != null &&
        (existing == null || existing['id'] != _activeOrderId);
    if (differentTarget && _hasUnsentItems) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('pos.select_table'.tr()),
          content: Text('pos.unsent_items'.tr()),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('common.cancel'.tr()),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('common.ok'.tr()),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    _orderType = 'dine_in';
    if (existing != null) {
      await _loadOpenOrder(existing, tableName: tableName);
    } else {
      setState(() {
        _cart.clear();
        _activeOrderId = null;
        _activeOrderNo = null;
        _activeOrderStatus = null;
        _discountCtrl.text = '0';
        _customerLabel.clear();
        _selectedTableId = tableId;
        _selectedTableName = tableName;
        _orderType = 'dine_in';
        _error = null;
      });
    }
  }

  Future<void> _showProforma() async {
    if (_activeOrderId == null) {
      AppToast.warning(context, 'proforma.no_order'.tr());
      return;
    }
    Map<String, dynamic>? order;
    final res = await _sendCommand(Cmd.getOpenOrders, {});
    for (final raw in (res?['orders'] as List? ?? const [])) {
      if (raw is Map && raw['id'] == _activeOrderId) {
        order = Map<String, dynamic>.from(raw);
        break;
      }
    }
    if (!mounted) return;
    order ??= {
      'id': _activeOrderId,
      'orderNo': _activeOrderNo,
      'orderType': _orderType,
      'tableId': _selectedTableId,
      'subtotal': _subtotal,
      'discount': _discount,
      'service': _service,
      'tax': _tax,
      'total': _total,
      'items': [
        for (final l in _cart)
          {
            'id': l.itemId,
            'menuItemId': l.menuItemId,
            'name': l.name,
            'price': l.price,
            'qty': l.qty,
            'notes': l.notes,
            'status': l.sentQty > 0 ? l.status : 'pending',
          },
      ],
    };
    await ProformaDialog.showForOrder(
      context,
      ref,
      order: order,
      tableName: _selectedTableName,
    );
  }

  Future<void> _showTableOpsBottomSheet() async {
    final db = ref.read(databaseProvider);
    final ws = ref.read(wsClientProvider);
    final userId = ref.read(currentUserIdProvider);
    if (ws == null || userId == null) {
      _showSnack('auth.login_first'.tr());
      return;
    }
    final tables = await (db.select(db.diningTables)
          ..orderBy([(t) => OrderingTerm.asc(t.name)]))
        .get();
    if (!mounted) return;
    final lang = context.locale.languageCode;
    final currentTableLabel = _selectedTableId == null
        ? ''
        : tableDisplayName(_selectedTableId!, _selectedTableName ?? '', lang);
    final result = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('pos.table_ops'.tr(),
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(Icons.change_circle),
              title: Text('pos.move_table'.tr()),
              onTap: () => Navigator.pop(ctx, 'move'),
            ),
            ListTile(
              leading: const Icon(Icons.merge),
              title: Text('pos.merge_table'.tr()),
              onTap: () => Navigator.pop(ctx, 'merge'),
            ),
            ListTile(
              leading: Icon(Icons.content_cut),
              title: Text('pos.split_bill'.tr()),
              onTap: () => Navigator.pop(ctx, 'split'),
            ),
            const SizedBox(height: 12),
            if (_selectedTableId != null)
              ListTile(
                leading: const Icon(Icons.check_circle),
                title: Text(
                    'pos.current_table'.tr(namedArgs: {'tableName': currentTableLabel})),
                onTap: () => Navigator.pop(ctx),
              ),
          ],
        ),
      ),
    );
    if (result == null) return;
    if (result == 'move') {
      if (!mounted) return;
      final picked = await showDialog<DiningTable>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('pos.move_to'.tr()),
          content: SizedBox(
            width: 420,
            child: tables.isEmpty
                ? Text('pos.no_tables_found'.tr())
                : Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final t in tables)
                        if (t.id != _selectedTableId)
                          ChoiceChip(
                            label: Text(
                              '${tableDisplayName(t.id, t.name, ctx.locale.languageCode)} (${_tableStatusAr(t.status)})',
                            ),
                            selected: false,
                            onSelected: (_) => Navigator.pop(ctx, t),
                          ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('common.cancel'.tr())),
          ],
        ),
      );
      if (picked != null) {
        final res = await _sendCommand(Cmd.moveTable, {
          'orderId': _activeOrderId,
          'fromTableId': _selectedTableId,
          'toTableId': picked.id,
        });
        if (res != null) {
          if (!mounted) return;
          setState(() {
            _selectedTableId = picked.id;
            _selectedTableName = picked.name;
          });
          _showSnack('pos.order_moved'.tr(namedArgs: {
            'tableName': tableDisplayName(
                picked.id, picked.name, context.locale.languageCode)
          }));
        }
      }
    } else if (result == 'merge') {
      if (!mounted) return;
      final picked = await showDialog<DiningTable>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('pos.merge_with'.tr()),
          content: SizedBox(
            width: 420,
            child: tables.isEmpty
                ? Text('pos.no_tables_found'.tr())
                : Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final t in tables)
                        if (t.id != _selectedTableId)
                          ChoiceChip(
                            label: Text(
                              '${tableDisplayName(t.id, t.name, ctx.locale.languageCode)} (${_tableStatusAr(t.status)})',
                            ),
                            selected: false,
                            onSelected: (_) => Navigator.pop(ctx, t),
                          ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('common.cancel'.tr())),
          ],
        ),
      );
      if (picked != null) {
        final res = await _sendCommand(Cmd.mergeTables, {
          'tableIds': [_selectedTableId!, picked.id],
        });
        if (res != null) {
          setState(() {
            _selectedTableName =
                tables.firstWhere((t) => t.id == _selectedTableId).name;
          });
          _showSnack('pos.tables_merged'.tr());
        }
      }
    } else if (result == 'split') {
      if (!mounted) return;
      final picked = await showDialog<DiningTable>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('pos.split_table'.tr()),
          content: SizedBox(
            width: 420,
            child: tables.isEmpty
                ? Text('pos.no_tables_found'.tr())
                : Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final t in tables)
                        if (t.id != _selectedTableId)
                          ChoiceChip(
                            label: Text(
                              '${tableDisplayName(t.id, t.name, ctx.locale.languageCode)} (${_tableStatusAr(t.status)})',
                            ),
                            selected: false,
                            onSelected: (_) => Navigator.pop(ctx, t),
                          ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('common.cancel'.tr())),
          ],
        ),
      );
      if (picked != null) {
        // show item selection dialog for split
        final itemIds = await _showSplitItemDialog();
        if (itemIds == null || itemIds.isEmpty) return;
        final res = await _sendCommand(Cmd.splitOrder, {
          'orderId': _activeOrderId,
          'newTableId': picked.id,
          'itemIds': itemIds,
        });
        if (res != null) {
          _showSnack('pos.bill_split'.tr());
        }
      }
    }
  }

  Future<List<String>?> _showSplitItemDialog() async {
    final selected = <String>{};
    final result = await showModalBottomSheet<List<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('pos.select_items_split'.tr(),
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 12),
              Expanded(
                child: ListView.builder(
                  itemCount: _cart.length,
                  itemBuilder: (context, i) {
                    final line = _cart[i];
                    final isSel =
                        line.itemId != null && selected.contains(line.itemId);
                    return CheckboxListTile(
                      title: Text(itemDisplayName(
                          line.menuItemId, line.name, ctx.locale.languageCode)),
                      subtitle: Text(
                          '×${line.qty} • ${'finance.amount_egp'.tr(namedArgs: {
                            'amount': Money.format(line.lineTotal)
                          })}'),
                      value: isSel,
                      enabled: line.itemId != null,
                      onChanged: line.itemId == null
                          ? null
                          : (_) => setModalState(() {
                              if (isSel) {
                                selected.remove(line.itemId);
                              } else {
                                selected.add(line.itemId!);
                              }
                            }),
                      controlAffinity: ListTileControlAffinity.leading,
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: Text('common.cancel'.tr())),
                  const SizedBox(width: 12),
                  FilledButton(
                    onPressed: selected.isEmpty
                        ? null
                        : () => Navigator.pop(ctx, selected.toList()),
                    child: Text('common.ok'.tr()),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    return result;
  }

  String _tableStatusAr(String s) => switch (s) {
        'available' => 'tables.available'.tr(),
        'occupied' => 'tables.occupied'.tr(),
        'reserved' => 'tables.reserved'.tr(),
        'cleaning' => 'tables.cleaning'.tr(),
        _ => s,
      };

  @override
  Widget build(BuildContext context) {
    // ignore: avoid_print
    print('[POS_SCREEN] build');
    final db = ref.watch(databaseProvider);

    return PopScope(
      canPop: true,
      child: Scaffold(
        backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
        appBar: AppBar(
          elevation: 0,
          backgroundColor: Theme.of(context).colorScheme.surface,
          surfaceTintColor: Theme.of(context).colorScheme.surface,
          titleSpacing: 16,
          title: Row(
            children: [
              const AppLogo(size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'pos.goto_pos'.tr(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 18,
                          color: Theme.of(context).colorScheme.onSurface),
                    ),
                    Text(
                      _activeOrderNo != null
                          ? '${'pos.order_no'.tr(namedArgs: {
                                  'orderNo': _activeOrderNo ?? ''
                                })} • ${statusAr(_activeOrderStatus ?? 'open')}'
                          : 'pos.new_order'.tr(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'pos.table_status'.tr(),
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const TablesScreen())),
              icon: const Icon(Icons.table_restaurant_outlined),
            ),
            TextButton.icon(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const TakeawayHandoverScreen()),
              ),
              icon: const Icon(Icons.takeout_dining_outlined),
              label: Text('handover.title'.tr()),
              style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.onSurface),
            ),
            IconButton(
              tooltip: 'pos.test_printer'.tr(),
              onPressed: _testPrint,
              icon: const Icon(Icons.print),
            ),
            IconButton(
              tooltip: 'pos.table_ops'.tr(),
              onPressed:
                  _activeOrderId == null ? null : _showTableOpsBottomSheet,
              icon: const Icon(Icons.swap_horiz),
            ),
            if (ref.watch(currentUserRoleProvider) == 'manager') ...[
              if (!_shiftLoading && _shift != null)
                IconButton(
                  tooltip: 'shift.close_shift'.tr(),
                  onPressed: _busy ? null : _closeShift,
                  icon: const Icon(Icons.lock_open, color: Color(0xFFB3261E)),
                )
              else
                IconButton(
                  tooltip: 'shift.open_shift'.tr(),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const ShiftScreen()),
                  ).then((_) {
                    if (mounted) _loadShift();
                  }),
                  icon: const Icon(Icons.access_time),
                ),
              IconButton(
                tooltip: 'manager.dashboard_title'.tr(),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ManagerScreen()),
                ).then((_) {
                  if (mounted) _loadShift();
                }),
                icon: const Icon(Icons.dashboard_outlined),
              ),
            ],
            if (ref.watch(currentUserRoleProvider) == 'manager')
              IconButton(
                tooltip: 'settings.title'.tr(),
                onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const RestaurantSettingsScreen())),
                icon: const Icon(Icons.settings_outlined),
              ),
            const LanguageMenuButton(),
            IconButton(
              tooltip: 'pos.devices'.tr(),
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const PendingDevicesScreen())),
              icon: const Icon(Icons.devices_outlined),
            ),
            const SessionActions(),
            const SizedBox(width: 4),
          ],
        ),
        body: Column(
          children: [
            if (_error != null)
              Material(
                color: const Color(0xFFFFECEC),
                child: Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Row(children: [
                    const Icon(Icons.error_outline,
                        color: Color(0xFFB3261E), size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(_error!,
                            style: const TextStyle(color: Color(0xFFB3261E)))),
                    IconButton(
                        onPressed: () => setState(() => _error = null),
                        icon: const Icon(Icons.close,
                            size: 18, color: Color(0xFFB3261E)))
                  ]),
                ),
              ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final cartWidth = constraints.maxWidth >= 1280
                        ? 400.0
                        : (constraints.maxWidth * 0.34)
                            .clamp(280.0, 380.0)
                            .toDouble();
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: Column(
                            children: [
                              buildTopFilters(db),
                              const SizedBox(height: 10),
                              buildCategoryBar(db),
                              const SizedBox(height: 10),
                              Expanded(child: buildMenuGrid(db)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: cartWidth,
                          child: buildCartPanel(),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget buildTopFilters(AppDatabase db) {
    final lang = context.locale.languageCode;
    final tableLabel = _selectedTableId == null
        ? null
        : tableDisplayName(_selectedTableId!, _selectedTableName ?? '', lang);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant)),
      child: LayoutBuilder(builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        final inputWidth = maxW < 260 ? maxW : 260.0;
        final tableBtnMaxW = (maxW - 8).clamp(120.0, 280.0).toDouble();
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SegmentedButton<String>(
              segments: [
                ButtonSegment(
                    value: 'dine_in',
                    label: Text('pos.dine_in'.tr(),
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    icon: Icon(Icons.table_restaurant_outlined)),
                ButtonSegment(
                    value: 'takeaway',
                    label: Text('pos.takeaway'.tr(),
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    icon: Icon(Icons.shopping_bag_outlined)),
              ],
              selected: {_orderType},
              onSelectionChanged: _activeOrderId != null
                  ? null
                  : (s) => setState(() {
                        _orderType = s.first;
                        _error = null;
                      }),
            ),
            if (_orderType == 'dine_in')
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: tableBtnMaxW),
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _pickTable,
                  icon: const Icon(Icons.event_seat_outlined),
                  label: Text(tableLabel ?? 'pos.table_not_selected'.tr(),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              )
            else
              SizedBox(
                width: inputWidth,
                child: TextField(
                  controller: _customerLabel,
                  enabled: _activeOrderId == null,
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: 'pos.customer_name'.tr(),
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                ),
              ),
            SizedBox(
              width: inputWidth,
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'pos.search_hint'.tr(),
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _search.clear();
                            setState(() {});
                          }),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                  filled: true,
                  fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                ),
              ),
            ),
          ],
        );
      }),
    );
  }

  Widget buildCategoryBar(AppDatabase db) {
    final lang = context.locale.languageCode;
    return SizedBox(
      height: 46,
      child: StreamBuilder<List<Category>>(
        stream: (db.select(db.categories)
              ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]))
            .watch(),
        builder: (context, snap) {
          final cats = snap.data ?? const <Category>[];
          return ListView(
            scrollDirection: Axis.horizontal,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: ChoiceChip(
                  label: Text('pos.all'.tr()),
                  selected: _selectedCategoryId == null,
                  onSelected: (_) => setState(() => _selectedCategoryId = null),
                ),
              ),
              for (final c in cats)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: ChoiceChip(
                    label: Text(categoryDisplayName(c.id, c.name, lang)),
                    selected: _selectedCategoryId == c.id,
                    onSelected: (_) =>
                        setState(() => _selectedCategoryId = c.id),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget buildMenuGrid(AppDatabase db) {
    final lang = context.locale.languageCode;
    final q = _search.text.trim().toLowerCase();
    return StreamBuilder<List<MenuItem>>(
      stream: (db.select(db.menuItems)
            ..where((t) => t.isAvailable.equals(true))
            ..orderBy([(t) => OrderingTerm.asc(t.name)]))
          .watch(),
      builder: (context, snap) {
        var items = snap.data ?? const <MenuItem>[];
        if (_selectedCategoryId != null) {
          items =
              items.where((i) => i.categoryId == _selectedCategoryId).toList();
        }
        if (q.isNotEmpty) {
          items = items
              .where((i) =>
                  i.name.toLowerCase().contains(q) ||
                  itemDisplayName(i.id, i.name, lang).toLowerCase().contains(q))
              .toList();
        }
        if (items.isEmpty) {
          return _EmptyState(
            icon: Icons.restaurant_menu_outlined,
            title: 'pos.no_items_title'.tr(),
            subtitle: q.isEmpty
                ? 'pos.no_items_sub_default'.tr()
                : 'pos.no_items_sub_search'.tr(),
          );
        }
        return GridView.builder(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 220,
            mainAxisExtent: 184,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
          ),
          itemCount: items.length,
          itemBuilder: (context, i) {
            final item = items[i];
            return _MenuItemCard(
              item: item,
              price: Money.format(item.price),
              onTap: () => _addItem(item),
            );
          },
        );
      },
    );
  }

  Widget buildCartPanel() {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        boxShadow: const [
          BoxShadow(
              color: Color(0x08000000), blurRadius: 12, offset: Offset(0, 4))
        ],
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
             decoration: BoxDecoration(
               border: Border(bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
             ),
            child: Row(
              children: [
                const Icon(Icons.receipt_long_outlined,
                    color: Color(0xFF1F4E5F)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('pos.current_order'.tr(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
                if (_cart.isNotEmpty)
                  TextButton.icon(
                    onPressed: _busy ? null : _clearCart,
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: Text('pos.clear_cart'.tr(),
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    style: TextButton.styleFrom(
                        foregroundColor: Colors.red.shade700),
                  ),
              ],
            ),
          ),
          if (_activeOrderId != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                  color: const Color(0xFFEAF6EE),
                  borderRadius: BorderRadius.circular(10)),
              child: Text(
                  'pos.order_open'
                      .tr(namedArgs: {'orderNo': _activeOrderNo ?? ''}),
                  style: const TextStyle(
                      color: Color(0xFF1E6F43),
                      fontSize: 12,
                      fontWeight: FontWeight.w600)),
            ),
          Expanded(
            child: _cart.isEmpty
                ? _EmptyState(
                    icon: Icons.shopping_cart_outlined,
                    title: 'pos.empty_cart_title'.tr(),
                    subtitle: 'pos.empty_cart_sub'.tr(),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: _cart.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) => buildCartLine(_cart[i]),
                  ),
          ),
          buildTotalsAndActions(),
        ],
      ),
    );
  }

  Widget buildCartLine(_CartLine line) {
    final locked = line.sentQty >= line.qty;
    final displayName = itemDisplayName(
        line.menuItemId, line.name, context.locale.languageCode);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                        child: Text(displayName,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style:
                                const TextStyle(fontWeight: FontWeight.w600))),
                    if (line.sentQty > 0)
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                              color: const Color(0xFFE8F1F4),
                              borderRadius: BorderRadius.circular(6)),
                          child: Text(itemStatusLabel(line.status),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 10,
                                  color: Color(0xFF1F4E5F),
                                  fontWeight: FontWeight.w700)),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text(
                        'finance.amount_egp'
                            .tr(namedArgs: {'amount': Money.format(line.price)}),
                        style: TextStyle(
                            fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: line.prepStation == 'direct'
                            ? const Color(0xFFE6F5EC)
                            : line.prepStation == 'drinks'
                                ? const Color(0xFFE3F2FD)
                                : const Color(0xFFFFF3E0),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        (line.prepStation == 'direct'
                                ? 'pos.station_direct'
                                : line.prepStation == 'drinks'
                                    ? 'pos.station_drinks'
                                    : 'pos.station_kitchen')
                            .tr(),
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: line.prepStation == 'direct'
                              ? const Color(0xFF2E7D32)
                              : line.prepStation == 'drinks'
                                  ? const Color(0xFF1565C0)
                                  : const Color(0xFFE65100),
                        ),
                      ),
                    ),
                  ],
                ),
                if (line.modifiers.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: line.modifiers.entries.map((e) {
                      final optName = e.value >= 0 ? '+' : '';
                      return Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                            color: const Color(0xFFF3E9F2),
                            borderRadius: BorderRadius.circular(6)),
                        child: Text(
                          'pos.price_adjustment'.tr(namedArgs: {
                            'sign': optName,
                            'amount': Money.format(e.value)
                          }),
                          style: const TextStyle(
                              fontSize: 10,
                              color: Color(0xFFAD1457),
                              fontWeight: FontWeight.w600),
                        ),
                      );
                    }).toList(),
                  ),
                ],
                if (line.notes != null && line.notes!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                        'pos.note_text'
                            .tr(namedArgs: {'note': line.notes ?? ''}),
                        style: TextStyle(
                            fontSize: 11, color: Colors.orange.shade800)),
                  ),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    InkWell(
                      onTap: () => _editNotes(line),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                            line.notes == null
                                ? 'pos.add_note'.tr()
                                : 'pos.edit_note'.tr(),
                            style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFF1F4E5F),
                                fontWeight: FontWeight.w600)),
                      ),
                    ),
                    if (line.sentQty == 0)
                      InkWell(
                        onTap: () => _removeLine(line),
                        child: Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: Text('pos.delete_line'.tr(),
                              style: TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFFB3261E),
                                  fontWeight: FontWeight.w600)),
                        ),
                      ),
                    if (line.sentQty > 0 && line.itemId != null)
                      InkWell(
                        onTap: () => _voidItem(line),
                        child: Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: Text('pos.void_line'.tr(),
                              style: TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFFB3261E),
                                  fontWeight: FontWeight.w600)),
                        ),
                      ),
                  ],
                )
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
              borderRadius: BorderRadius.circular(10),
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _QtyBtn(
                    icon: Icons.remove,
                    onTap: (!locked && (line.qty > line.sentQty))
                        ? () => _dec(line)
                        : null),
                SizedBox(
                    width: 28,
                    child: Text('${line.qty}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w700))),
                _QtyBtn(icon: Icons.add, onTap: () => _inc(line)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 64,
            child: Text(Money.format(line.lineTotal),
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  Widget buildTotalsAndActions() {
    return Container(
      padding: const EdgeInsets.all(14),
       decoration: BoxDecoration(
         color: Theme.of(context).colorScheme.surfaceContainerHighest,
         border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
         borderRadius: BorderRadius.vertical(bottom: Radius.circular(16)),
      ),
      child: Column(
        children: [
          totalRow('pos.subtotal'.tr(), Money.format(_subtotal)),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text('pos.discount'.tr(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 160,
                height: 36,
                child: DropdownButton<String>(
                  value: _discountType,
                  isDense: true,
                  isExpanded: true,
                  items: [
                    DropdownMenuItem(
                        value: 'fixed',
                        child: Text('pos.discount_fixed'.tr(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(
                        value: 'percent',
                        child: Text('pos.discount_percent'.tr(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(
                        value: 'complimentary',
                        child: Text('pos.discount_complimentary'.tr(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: _busy || _activeOrderId == null
                      ? null
                      : (v) {
                          if (v == null) return;
                          setState(() => _discountType = v);
                          if (v == 'complimentary') {
                            _discountCtrl.text = Money.format(_subtotal);
                          } else if (_discountType == 'complimentary') {
                            _discountCtrl.text = '0';
                          }
                        },
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 96,
                height: 36,
                child: TextField(
                  controller: _discountCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textAlign: TextAlign.center,
                  enabled: _discountType != 'complimentary',
                  decoration: const InputDecoration(
                      isDense: true,
                      border: OutlineInputBorder(),
                      hintText: '0.00',
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 4),
              TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 36),
                ),
                onPressed:
                    (_busy || _activeOrderId == null) ? null : _applyDiscount,
                child: Text('pos.apply'.tr(),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
          if (_service > 0)
            totalRow('pos.service'.tr(), Money.format(_service)),
          totalRow('pos.tax_included'.tr(), Money.format(_tax), muted: true),
          const Divider(height: 18),
          Row(
            children: [
              Expanded(
                  child: Text('pos.grand_total'.tr(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w800))),
              Flexible(
                child: Text(
                    'finance.amount_egp'
                        .tr(namedArgs: {'amount': Money.format(_total)}),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF1F4E5F))),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _newOrder,
                  icon: const Icon(Icons.add_circle_outline),
                  label: Text('pos.new_order'.tr(),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  style:
                      OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _showOpenOrders,
                  icon: const Icon(Icons.list_alt_outlined),
                  label: Text('pos.open_orders'.tr(),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  style:
                      OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: (_busy || _cart.isEmpty) ? null : _sendOrder,
                  icon: const Icon(Icons.send_outlined),
                  label: Text(
                      _activeOrderId == null
                          ? 'pos.send_order'.tr()
                          : 'pos.send_additions'.tr(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  style:
                      OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed:
                      (_busy || _activeOrderId == null) ? null : _payOrder,
                  icon: _busy
                       ? SizedBox(
                           width: 18,
                           height: 18,
                           child: CircularProgressIndicator(
                               strokeWidth: 2, color: Theme.of(context).colorScheme.surface))
                      : const Icon(Icons.payments_outlined),
                  label: Text('pos.pay'.tr(),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      backgroundColor: const Color(0xFF1F4E5F)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: (_busy || _activeOrderId == null) ? null : _cancelOrder,
              icon: const Icon(Icons.cancel_outlined),
              label: Text('pos.cancel_order'.tr(),
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 42),
                foregroundColor: const Color(0xFFB3261E),
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _showProforma,
              icon: const Icon(Icons.receipt_long_outlined),
              label: Text('proforma.button'.tr(),
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 42)),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'pos.prices_include_tax'.tr(),
            style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget totalRow(String label, String value, {bool muted = false}) {
    final style = TextStyle(
        color: muted ? Theme.of(context).colorScheme.onSurfaceVariant : Theme.of(context).colorScheme.onSurface,
        fontSize: muted ? 12 : 13);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(value, style: style.copyWith(fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  String statusAr(String s) => switch (s) {
        'open' => 'pos.order_status_open'.tr(),
        'paid' => 'pos.order_status_paid'.tr(),
        'cancelled' => 'pos.order_status_cancelled'.tr(),
        'preparing' => 'pos.order_status_preparing'.tr(),
        _ => s,
      };
}

class _MenuItemCard extends StatelessWidget {
  const _MenuItemCard(
      {required this.item, required this.price, required this.onTap});
  final MenuItem item;
  final String price;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Ink(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(10)),
              child: SizedBox(
                height: 80,
                width: double.infinity,
                child: MenuItemImage(
                  imageUrl: item.imageUrl,
                  fit: BoxFit.cover,
                  borderRadius: BorderRadius.zero,
                  iconSize: 32,
                ),
              ),
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      itemDisplayName(
                          item.id, item.name, context.locale.languageCode),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                       style: TextStyle(
                           fontWeight: FontWeight.w700,
                           fontSize: 14,
                           color: Theme.of(context).colorScheme.onSurface)),
                  const SizedBox(height: 6),
                  Text(price,
                      style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1F4E5F),
                          fontSize: 15)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QtyBtn extends StatelessWidget {
  const _QtyBtn({required this.icon, this.onTap});
  final IconData icon;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
          width: 32,
          height: 32,
          child: Icon(icon,
              size: 16,
              color: onTap == null
                  ? Theme.of(context).colorScheme.onSurfaceVariant
                  : const Color(0xFF1F4E5F))),
    );
  }
}

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({required this.total});
  final int total;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  late final List<_PayRow> _rows;

  @override
  void initState() {
    super.initState();
    _rows = [_PayRow(method: 'cash', amountPiasters: widget.total)];
  }

  int get _paid => _rows.fold(
      0, (a, r) => a + (Money.parseOrNull(r.controller.text.trim()) ?? 0));
  int get _remaining => widget.total - _paid;

  void _addRow() {
    final remaining = _remaining;
    setState(() {
      _rows.add(_PayRow(
        method: 'card',
        amountPiasters: remaining > 0 ? remaining : 0,
      ));
    });
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('pos.payment_title'.tr()),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
                'pos.total_required'
                    .tr(namedArgs: {'total': Money.format(widget.total)}),
                style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                    color: Color(0xFF1F4E5F))),
            const SizedBox(height: 12),
            ..._rows.asMap().entries.map((e) {
              final i = e.key;
              final row = e.value;
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    SizedBox(
                      width: 150,
                      child: DropdownButtonFormField<String>(
                        initialValue: row.method,
                        decoration: InputDecoration(
                            isDense: true,
                            labelText: 'pos.payment_method'.tr()),
                        items: [
                          DropdownMenuItem(
                              value: 'cash',
                              child: Text('accountant.cash'.tr())),
                          DropdownMenuItem(
                              value: 'card',
                              child: Text('accountant.card'.tr())),
                          DropdownMenuItem(
                              value: 'wallet',
                              child: Text('finance.z_wallet'.tr())),
                        ],
                        onChanged: (v) =>
                            setState(() => row.method = v ?? 'cash'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: row.controller,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: InputDecoration(
                          isDense: true,
                          labelText: 'pos.payment_amount'.tr(),
                          helperText: 'pos.payment_amount_hint'.tr(),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    if (_rows.length > 1)
                      IconButton(
                        icon: const Icon(Icons.remove_circle_outline,
                            color: Colors.red),
                        onPressed: () {
                          final removed = _rows.removeAt(i);
                          removed.controller.dispose();
                          setState(() {});
                        },
                      ),
                  ],
                ),
              );
            }),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: _addRow,
                icon: const Icon(Icons.add),
                label: Text('pos.add_payment_method'.tr()),
              ),
            ),
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _remaining > 0
                    ? const Color(0xFFFDECEA)
                    : _remaining < 0
                        ? const Color(0xFFE7F3EA)
                        : const Color(0xFFEFF2F5),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _remaining > 0
                      ? const Color(0xFFB3261E).withValues(alpha: 0.3)
                      : _remaining < 0
                          ? const Color(0xFF2E7D5B).withValues(alpha: 0.3)
                          : const Color(0xFFB9C4CE),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _remaining > 0
                        ? 'pos.remaining'.tr(
                            namedArgs: {'remaining': Money.format(_remaining)})
                        : _remaining < 0
                            ? 'pos.change_for_customer'.tr(namedArgs: {
                                'change': Money.format(-_remaining)
                              })
                            : 'pos.covered'.tr(),
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                      color: _remaining > 0
                          ? const Color(0xFFB3261E)
                          : _remaining < 0
                              ? const Color(0xFF2E7D5B)
                              : Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (_remaining < 0)
                    const Icon(
                      Icons.attach_money,
                      color: Color(0xFF2E7D5B),
                      size: 18,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('common.cancel'.tr())),
        FilledButton(
          onPressed: _paid <= 0
              ? null
              : () {
                  final result = <Map<String, dynamic>>[];
                  for (final r in _rows) {
                    final text = r.controller.text.trim();
                    if (text.isEmpty) continue;
                    final amount = Money.parseOrNull(text);
                    if (amount == null || amount <= 0) {
                      AppToast.error(context, 'pos.invalid_amount'.tr());
                      return;
                    }
                    result.add({'method': r.method, 'amount': amount});
                  }
                  if (result.isEmpty) return;
                  Navigator.pop(context, result);
                },
          child: Text('pos.confirm_payment'.tr()),
        ),
      ],
    );
  }
}

class _PayRow {
  _PayRow({required this.method, int amountPiasters = 0})
      : controller = TextEditingController(
            text: amountPiasters == 0 ? '' : Money.format(amountPiasters));

  String method;
  final TextEditingController controller;
}

class _EmptyState extends StatelessWidget {
  const _EmptyState(
      {required this.icon, required this.title, required this.subtitle});
  final IconData icon;
  final String title;
  final String subtitle;
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: Theme.of(context).colorScheme.onSurfaceVariant),
            const SizedBox(height: 10),
            Text(title,
                 style: TextStyle(
                     fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 4),
            Text(subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}
