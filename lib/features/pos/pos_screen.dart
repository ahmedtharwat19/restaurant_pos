import 'dart:convert';

import 'package:drift/drift.dart' hide Column;
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../bootstrap.dart';
import '../../core/network/protocol.dart';
import '../../core/utils/money.dart';
import '../../core/utils/toast.dart';
import '../../core/widgets/app_brand.dart';
import '../manager/pending_devices_screen.dart';
import 'receipt_slide_dialog.dart';
import 'shift_screen.dart';
import 'tables_screen.dart';

class PosScreen extends ConsumerStatefulWidget {
  const PosScreen({super.key});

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
  final List<_CartLine> _cart = [];
  bool _busy = false;
  String? _error;
  int _taxRateBp = 1400;
  int _servicePctBp = 0;
  bool _serviceTaxable = true;
  Map<String, dynamic>? _shift;
  bool _shiftLoading = false;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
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
    if (mounted) {
      setState(() {
        _taxRateBp = tax;
        _servicePctBp = svc;
        _serviceTaxable = svcTaxable;
      });
    }
    _loadShift();
  }

  Future<void> _loadShift() async {
    final db = ref.read(databaseProvider);
    final userId = ref.read(currentUserIdProvider);
    if (userId == null) return;
    setState(() => _shiftLoading = true);
    final rows = await (db.select(db.shifts)
          ..where((t) => t.cashierId.equals(userId) & t.closedAt.isNull()))
        .get();
    if (mounted) {
      setState(() {
        _shift = rows.isEmpty
            ? null
            : {
                'id': rows.first.id,
                'openingCash': rows.first.openingCash,
                'openedAt': rows.first.openedAt,
              };
        _shiftLoading = false;
      });
    }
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
              .tr(args: [Money.format(_shift!['openingCash'] as int)])),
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
              'المتوقع: ${Money.format(res['expectedCash'] as int)} ج.م\n'
              'الفعلي: ${Money.format(res['actualCash'] as int)} ج.م\n'
              'الفرق: ${Money.format(res['difference'] as int)} ج.م',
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
    final v = Money.parseOrNull(_discountCtrl.text.trim()) ?? 0;
    if (v < 0) return 0;
    return v > _subtotal ? _subtotal : v;
  }

  int get _service => (_subtotal * _servicePctBp) ~/ 10000;
  int get _gross => _subtotal - _discount + _service;
  int get _tax {
    final taxableGross = _serviceTaxable ? _gross : _subtotal - _discount;
    return taxableGross - ((taxableGross * 10000) ~/ (10000 + _taxRateBp));
  }

  int get _total => _gross;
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
                    '${mg.name} ${mg.isRequired ? '(إجباري)' : '(اختياري)'}',
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                  const SizedBox(height: 12),
                  ...options.map((o) {
                    final isSel = selected.contains(o.id);
                    return ListTile(
                      leading: Checkbox(
                          value: isSel,
                          onChanged: mg.isRequired && selected.length <= 1
                              ? null
                              : (_) {
                                  setModalState(() {
                                    if (isSel) {
                                      selected.remove(o.id);
                                    } else {
                                      if (mg.maxSelection == 1) {
                                        selected.clear();
                                      }
                                      selected.add(o.id);
                                    }
                                  });
                                }),
                      title: Text(o.name),
                      subtitle: o.priceAdjustment != 0
                          ? Text(
                              '${o.priceAdjustment > 0 ? '+' : ''}${Money.format(o.priceAdjustment)} ج.م',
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
                        onPressed: () {
                          for (final oid in selected) {
                            final opt = options.firstWhere((o) => o.id == oid);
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
        title: Text('pos.note_label'.tr(args: [line.name])),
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
      setState(() => _error = 'لم يتم تسجيل الدخول أو الاتصال بالخادم');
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
      setState(() => _error = '${res['error']}');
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
    _showSnack('طلب جديد — أضف الأصناف');
  }

  Future<void> _showOpenOrders() async {
    try {
      final res = await _sendCommand(Cmd.getOpenOrders, {});
      if (res == null) return;
      final orders = (res['orders'] as List?) ?? [];
      if (orders.isEmpty) {
        _showSnack('لا توجد طلبات مفتوحة');
        return;
      }
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('الطلبات المفتوحة'),
          content: SizedBox(
            width: 400,
            height: 300,
            child: ListView.builder(
              itemCount: orders.length,
              itemBuilder: (ctx, i) {
                final o = orders[i] as Map<String, dynamic>;
                final items = (o['items'] as List?) ?? [];
                return ListTile(
                  title: Text('${o['orderNo']} — ${o['orderType']}'),
                  subtitle: Text(
                      '${items.length} أصناف — ${Money.format(o['total'] as int)}'),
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
                child: const Text('إغلاق')),
          ],
        ),
      );
    } catch (e) {
      _showSnack('خطأ: $e');
    }
  }

  void _loadOpenOrder(Map<String, dynamic> o) {
    setState(() {
      _cart.clear();
      _activeOrderId = o['id'] as String?;
      _activeOrderNo = o['orderNo'] as String?;
      _activeOrderStatus = 'open';
      _selectedTableId = o['tableId'] as String?;
      _orderType = o['orderType'] as String? ?? 'takeaway';
      final items = (o['items'] as List?) ?? [];
      for (final it in items) {
        final m = it as Map<String, dynamic>;
        final line = _CartLine(
          menuItemId: m['menuItemId'] as String,
          name: m['name'] as String? ?? m['menuItemId'] as String,
          price: m['price'] as int,
          taxRateBp: 1400,
          costSnapshot: m['costSnapshot'] as int? ?? 0,
        );
        line.qty = m['qty'] as int;
        line.sentQty = m['sentQty'] as int? ?? m['qty'] as int;
        line.notes = m['notes'] as String?;
        _cart.add(line);
      }
      _error = null;
    });
    _showSnack('تم تحميل الطلب ${o['orderNo']}');
  }
  Future<void> _sendOrder() async {
    if (_cart.isEmpty) {
      setState(() => _error = 'أضف أصنافًا إلى الطلب أولاً');
      return;
    }
    if (_orderType == 'dine_in' && _selectedTableId == null) {
      setState(() => _error = 'اختر الطاولة أولاً');
      return;
    }
    if (!_hasUnsentItems && _activeOrderId != null) {
      setState(() => _error = 'لا توجد أصناف جديدة للإرسال');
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
        _showSnack('تم إرسال الطلب ${_activeOrderNo ?? ''} إلى المطبخ');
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
        _showSnack('تمت إضافة الأصناف الجديدة للطلب');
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
        for (final l in _cart) {
          l.sentQty = l.qty;
        }
      }
    });
  }

  Future<void> _applyDiscount() async {
    if (_activeOrderId == null) {
      setState(() => _error = 'أرسل الطلب أولاً قبل تطبيق الخصم');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await _sendCommand(Cmd.applyDiscount, {
        'orderId': _activeOrderId,
        'discount': _discount,
        'discountType': 'fixed',
      });
      if (res == null) return;
      _applyOrderResponse(res);
      _showSnack('تم تطبيق الخصم');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _testPrint() async {
    final printSvc = ref.read(printServiceProvider);
    if (printSvc == null) {
      _showSnack('خدمة الطباعة غير متوفرة');
      return;
    }
    // Use a demo order for test print
    final db = ref.read(databaseProvider);
    final orders = await (db.select(db.orders)..limit(1)).get();
    if (orders.isEmpty) {
      _showSnack('لا توجد طلبات للطباعة التجريبية');
      return;
    }
    await printSvc.enqueueReceipt(orders.first.id, 'receipt_printer');
    _showSnack('تم إرسال اختبار الطباعة');
  }

  Future<void> _payOrder() async {
    if (_activeOrderId == null) {
      setState(() => _error = 'أرسل الطلب أولاً ثم قم بالدفع');
      return;
    }
    if (_hasUnsentItems) {
      setState(() => _error = 'يوجد أصناف غير مُرسلة. أرسلها قبل الدفع.');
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
      // ensure discount synced
      await _sendCommand(Cmd.applyDiscount, {
        'orderId': _activeOrderId,
        'discount': _discount,
        'discountType': 'fixed',
      });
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
        // enqueue itemized thermal receipt print
        final printSvc = ref.read(printServiceProvider);
        if (printSvc != null && _activeOrderId != null) {
          await printSvc.enqueueReceipt(_activeOrderId!, 'receipt_printer');
        }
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
                        label: Text('${t.name} (${_tableStatusAr(t.status)})'),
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
      setState(() {
        _selectedTableId = picked.id;
        _selectedTableName = picked.name;
      });
    }
  }

  Future<void> _showTableOpsBottomSheet() async {
    final db = ref.read(databaseProvider);
    final ws = ref.read(wsClientProvider);
    final userId = ref.read(currentUserIdProvider);
    if (ws == null || userId == null) {
      _showSnack('سجّل الدخول أولاً');
      return;
    }
    final tables = await (db.select(db.diningTables)
          ..orderBy([(t) => OrderingTerm.asc(t.name)]))
        .get();
    if (!mounted) return;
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
                    'pos.current_table'.tr(args: [_selectedTableName ?? ''])),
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
                            label:
                                Text('${t.name} (${_tableStatusAr(t.status)})'),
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
          setState(() {
            _selectedTableId = picked.id;
            _selectedTableName = picked.name;
          });
          _showSnack('تم نقل الطلب إلى ${picked.name}');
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
                            label:
                                Text('${t.name} (${_tableStatusAr(t.status)})'),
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
          _showSnack('تم دمج الطاولات');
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
                            label:
                                Text('${t.name} (${_tableStatusAr(t.status)})'),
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
          _showSnack('تم تقسيم الفاتورة إلى طلب جديد');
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
                    final isSel = selected.contains(line.menuItemId);
                    return CheckboxListTile(
                      title: Text(line.name),
                      subtitle: Text(
                          '×${line.qty} • ${Money.format(line.lineTotal)} ج.م'),
                      value: isSel,
                      onChanged: (_) => setModalState(() {
                        if (isSel) {
                          selected.remove(line.menuItemId);
                        } else {
                          selected.add(line.menuItemId);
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

    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        titleSpacing: 16,
        title: Row(
          children: [
            const AppLogo(size: 36),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'pos.goto_pos'.tr(),
                  style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 18,
                      color: Color(0xFF1A2B3C)),
                ),
                Text(
                  _activeOrderNo != null
                       ? 'طلب $_activeOrderNo • ${_statusAr(_activeOrderStatus ?? 'open')}'
                      : 'طلب جديد',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'حالة الطاولات',
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const TablesScreen())),
            icon: const Icon(Icons.table_restaurant_outlined),
          ),
          IconButton(
            tooltip: 'اختبار الطابعة',
            onPressed: _testPrint,
            icon: const Icon(Icons.print),
          ),
          IconButton(
            tooltip: 'عمليات الطاولات',
            onPressed: _activeOrderId == null ? null : _showTableOpsBottomSheet,
            icon: const Icon(Icons.swap_horiz),
          ),
          if (_shiftLoading)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (_shift != null)
            FilledButton.tonalIcon(
              onPressed: _busy ? null : _closeShift,
              icon: const Icon(Icons.lock_open, size: 18),
              label: Text('shift.close_shift'.tr()),
              style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFFDECEA),
                  foregroundColor: const Color(0xFFB3261E)),
            )
          else
            OutlinedButton.icon(
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const ShiftScreen())),
              icon: const Icon(Icons.access_time, size: 18),
              label: Text('shift.open_shift'.tr()),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: FilledButton.tonalIcon(
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const PendingDevicesScreen())),
              icon: const Icon(Icons.devices_outlined, size: 18),
              label: Text('pos.devices'.tr()),
            ),
          ),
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
          if (_shift != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF3E0),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFB26A00)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.access_time,
                      color: Color(0xFFB26A00), size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('shift.shift_open_status'.tr(),
                            style: TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 14)),
                        const SizedBox(height: 2),
                        Text(
                            'الافتتاحي: ${Money.format(_shift!['openingCash'] as int)} ج.م • فتحت في ${_shift!['openedAt']}',
                            style: TextStyle(
                                fontSize: 12, color: Colors.grey.shade700)),
                      ],
                    ),
                  ),
                  Text('shift.close_from_above'.tr(),
                      style: TextStyle(
                          fontSize: 11,
                          color: Color(0xFFB26A00),
                          fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // LEFT: menu
                  Expanded(
                    flex: 7,
                    child: Column(
                      children: [
                        _buildTopFilters(db),
                        const SizedBox(height: 10),
                        _buildCategoryBar(db),
                        const SizedBox(height: 10),
                        Expanded(child: _buildMenuGrid(db)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  // RIGHT: cart
                  SizedBox(
                    width: 420,
                    child: _buildCartPanel(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopFilters(AppDatabase db) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFE6E9EE))),
      child: Row(
        children: [
          SegmentedButton<String>(
            segments: [
              ButtonSegment(
                  value: 'dine_in',
                  label: Text('pos.dine_in'.tr()),
                  icon: Icon(Icons.table_restaurant_outlined)),
              ButtonSegment(
                  value: 'takeaway',
                  label: Text('pos.takeaway'.tr()),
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
          const SizedBox(width: 12),
          if (_orderType == 'dine_in')
            OutlinedButton.icon(
              onPressed: _activeOrderId == null ? _pickTable : null,
              icon: const Icon(Icons.event_seat_outlined),
              label: Text(_selectedTableName ?? 'اختر الطاولة'),
            )
          else
            SizedBox(
              width: 220,
              child: TextField(
                controller: _customerLabel,
                enabled: _activeOrderId == null,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'اسم العميل (اختياري)',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.person_outline),
                ),
              ),
            ),
          const Spacer(),
          SizedBox(
            width: 280,
            child: TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'بحث عن صنف...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _search.clear();
                          setState(() {});
                        }),
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                filled: true,
                fillColor: const Color(0xFFF8FAFB),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryBar(AppDatabase db) {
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
                    label: Text(c.name),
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

  Widget _buildMenuGrid(AppDatabase db) {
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
          items = items.where((i) => i.name.toLowerCase().contains(q)).toList();
        }
        if (items.isEmpty) {
          return _EmptyState(
            icon: Icons.restaurant_menu_outlined,
            title: 'لا توجد أصناف',
            subtitle: q.isEmpty
                ? 'أضف الأصناف من الإعدادات لبدء البيع'
                : 'لا توجد نتائج مطابقة للبحث',
          );
        }
        return GridView.builder(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 220,
            mainAxisExtent: 170,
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

  Widget _buildCartPanel() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE6E9EE)),
        boxShadow: const [
          BoxShadow(
              color: Color(0x08000000), blurRadius: 12, offset: Offset(0, 4))
        ],
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Color(0xFFECEFF3))),
            ),
            child: Row(
              children: [
                const Icon(Icons.receipt_long_outlined,
                    color: Color(0xFF1F4E5F)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('pos.current_order'.tr(),
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
                if (_cart.isNotEmpty)
                  TextButton.icon(
                    onPressed: _busy ? null : _clearCart,
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: Text('pos.clear_cart'.tr()),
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
                  'الطلب مفتوح: ${_activeOrderNo ?? ''} • يمكنك إضافة أصناف ثم الإرسال',
                  style: const TextStyle(
                      color: Color(0xFF1E6F43),
                      fontSize: 12,
                      fontWeight: FontWeight.w600)),
            ),
          Expanded(
            child: _cart.isEmpty
                ? const _EmptyState(
                    icon: Icons.shopping_cart_outlined,
                    title: 'السلة فارغة',
                    subtitle: 'اختر الأصناف من القائمة لإضافتها',
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: _cart.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) => _buildCartLine(_cart[i]),
                  ),
          ),
          _buildTotalsAndActions(),
        ],
      ),
    );
  }

  Widget _buildCartLine(_CartLine line) {
    final locked = line.sentQty >= line.qty;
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
                        child: Text(line.name,
                            style:
                                const TextStyle(fontWeight: FontWeight.w600))),
                    if (line.sentQty > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                            color: const Color(0xFFE8F1F4),
                            borderRadius: BorderRadius.circular(6)),
                        child: Text('pos.line_sent'.tr(),
                            style: TextStyle(
                                fontSize: 10, color: Color(0xFF1F4E5F))),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text('${Money.format(line.price)} ج.م',
                    style:
                        TextStyle(fontSize: 12, color: Colors.grey.shade600)),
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
                          'تعديل: $optName${Money.format(e.value)}',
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
                Row(
                  children: [
                    InkWell(
                      onTap: () => _editNotes(line),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                            line.notes == null ? '+ ملاحظة' : 'تعديل الملاحظة',
                            style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFF1F4E5F),
                                fontWeight: FontWeight.w600)),
                      ),
                    ),
                    if (line.sentQty == 0) ...[
                      const SizedBox(width: 12),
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
                    ]
                  ],
                )
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFFDDE3EA)),
              borderRadius: BorderRadius.circular(10),
              color: const Color(0xFFFAFBFC),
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
          const SizedBox(width: 10),
          SizedBox(
            width: 72,
            child: Text(Money.format(line.lineTotal),
                textAlign: TextAlign.end,
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  Widget _buildTotalsAndActions() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: const BoxDecoration(
        color: Color(0xFFFBFCFD),
        border: Border(top: BorderSide(color: Color(0xFFECEFF3))),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(16)),
      ),
      child: Column(
        children: [
          _totalRow('الإجمالي الفرعي', Money.format(_subtotal)),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text('${'pos.discount'.tr()} ج.م',
                    style: TextStyle(color: Color(0xFF5A6A7A))),
              ),
              SizedBox(
                width: 110,
                height: 36,
                child: TextField(
                  controller: _discountCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textAlign: TextAlign.center,
                  decoration: const InputDecoration(
                      isDense: true,
                      border: OutlineInputBorder(),
                      hintText: '0.00',
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 6),
              TextButton(
                onPressed:
                    (_busy || _activeOrderId == null) ? null : _applyDiscount,
                child: Text('pos.apply'.tr()),
              ),
            ],
          ),
          if (_service > 0) _totalRow('الخدمة', Money.format(_service)),
          _totalRow('الضريبة (مشمولة)', Money.format(_tax), muted: true),
          const Divider(height: 18),
          Row(
            children: [
              Expanded(
                  child: Text('pos.grand_total'.tr(),
                      style: TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w800))),
              Text(
                  'finance.amount_egp'
                      .tr(namedArgs: {'amount': Money.format(_total)}),
                  style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF1F4E5F))),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _newOrder,
                  icon: const Icon(Icons.add_circle_outline),
                  label: const Text('طلب جديد'),
                  style:
                      OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _showOpenOrders,
                  icon: const Icon(Icons.list_alt_outlined),
                  label: const Text('الطلبات المفتوحة'),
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
                  label: Text(_activeOrderId == null
                      ? 'إرسال للمطبخ'
                      : 'إرسال الإضافات'),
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
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.payments_outlined),
                  label: Text('pos.pay'.tr()),
                  style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      backgroundColor: const Color(0xFF1F4E5F)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'pos.prices_include_tax'.tr(),
            style: TextStyle(fontSize: 10, color: Color(0xFF7A8794)),
          ),
        ],
      ),
    );
  }

  Widget _totalRow(String label, String value, {bool muted = false}) {
    final style = TextStyle(
        color: muted ? const Color(0xFF7A8794) : const Color(0xFF334155),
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

  String _statusAr(String s) => switch (s) {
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
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFE3E8EE)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
              child: SizedBox(
                height: 80,
                width: double.infinity,
                child: item.imageUrl != null && item.imageUrl!.isNotEmpty
                    ? Image.asset(
                        item.imageUrl!,
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stackTrace) =>
                            const Icon(Icons.restaurant,
                                color: Color(0xFF1F4E5F), size: 32),
                      )
                    : const Icon(Icons.restaurant,
                        color: Color(0xFF1F4E5F), size: 32),
              ),
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: Color(0xFF1E2D3D))),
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
                  ? Colors.grey.shade400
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
            Text('pos.total_required'.tr(namedArgs: {'total': Money.format(widget.total)}),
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
              alignment: Alignment.centerLeft,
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
                        ? 'pos.remaining'.tr(namedArgs: {'remaining': Money.format(_remaining)})
                        : _remaining < 0
                            ? 'pos.change_for_customer'.tr(
                                namedArgs: {'change': Money.format(-_remaining)})
                            : 'pos.covered'.tr(),
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                      color: _remaining > 0
                          ? const Color(0xFFB3261E)
                          : _remaining < 0
                              ? const Color(0xFF2E7D5B)
                              : const Color(0xFF556274),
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
            Icon(icon, size: 48, color: Colors.grey.shade400),
            const SizedBox(height: 10),
            Text(title,
                style: const TextStyle(
                    fontWeight: FontWeight.w700, color: Color(0xFF556274))),
            const SizedBox(height: 4),
            Text(subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}
