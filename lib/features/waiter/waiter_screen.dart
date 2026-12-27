import 'dart:convert';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../core/session.dart';
import '../../core/network/protocol.dart';
import '../../core/network/snapshot.dart';
import '../../core/utils/money.dart';
import '../../core/utils/toast.dart';
import '../../core/widgets/app_brand.dart';

class WaiterScreen extends ConsumerStatefulWidget {
  const WaiterScreen({super.key});
  @override
  ConsumerState<WaiterScreen> createState() => _WaiterState();
}

class _WaiterState extends ConsumerState<WaiterScreen> {
  String? _tableId;
  final Map<String, int> _cart = {};
  List<Map<String, dynamic>> _tables = [], _items = [];
  ValueNotifier<Map<String, dynamic>?>? _live;

  @override
  void initState() {
    super.initState();
    _live = liveSnapshot(ref.read(wsClientProvider));
    _live?.addListener(_onSnapshot);
    _load();
  }

  void _onSnapshot() {
    final v = _live?.value;
    if (!mounted || v == null) return;
    final snap = SnapshotData.fromJson(v);
    setState(() {
      _tables = snap.tables;
      _items = snap.menuItems.where((i) => i['isAvailable'] != false).toList();
    });
  }

  @override
  void dispose() {
    _live?.removeListener(_onSnapshot);
    super.dispose();
  }

  Future<void> _load() async {
    final snap = await loadSnapshot(ref);
    if (mounted) {
      setState(() {
        _tables = snap.tables;
        _items =
            snap.menuItems.where((i) => i['isAvailable'] != false).toList();
      });
    }
  }

  Future<void> _sendOrder() async {
    if (_tableId == null || _cart.isEmpty) return;
    final ws = ref.read(wsClientProvider);
    final userId = ref.read(currentUserIdProvider);
    if (ws == null || userId == null) return;
    final req = const Uuid().v4();
    final res = await ws.sendCommand(
        jsonEncode({
          'kind': 'command',
          'type': Cmd.createOrder,
          'requestId': req,
          'userId': userId,
          'payload': {
            'orderType': 'dine_in',
            'tableId': _tableId,
            'items': [
              for (final e in _cart.entries.where((e) => e.value > 0))
                {'menuItemId': e.key, 'qty': e.value}
            ]
          }
        }),
        req);
                final ok = res is Map && res['error'] == null;
                if (mounted) {
                  if (ok) {
                    AppToast.success(context, 'waiter.order_sent'.tr());
                  } else {
                    AppToast.error(
                        context,
                        '${'waiter.order_failed'.tr()}: ${res is Map ? res['error'] : ''}');
                  }
                  if (ok) {
        setState(() {
          _cart.clear();
          _tableId = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // ignore: avoid_print
    print('[WAITER_SCREEN] build');
    final totalItems = _cart.values.fold<int>(0, (a, b) => a + b);
    return Scaffold(
      appBar: AppBar(
          title: Row(children: [
            const AppLogo(size: 32),
            const SizedBox(width: 10),
            Text('waiter.title'.tr()),
          ]),
          actions: [
            IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: 'common.refresh'.tr(),
                onPressed: _load),
          ]),
      body: _tables.isEmpty || _items.isEmpty
          ? Center(child: Text('waiter.no_data'.tr()))
          : Column(children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: DropdownButtonFormField<String>(
                  initialValue: _tableId,
                  decoration:
                      InputDecoration(labelText: 'waiter.choose_table'.tr()),
                  items: [
                    for (final t in _tables)
                      DropdownMenuItem(
                          value: t['id'] as String,
                          child: Text('${t['name']} (${t['status']})'))
                  ],
                  onChanged: (v) => setState(() => _tableId = v),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: _items.length,
                  itemBuilder: (_, i) {
                    final it = _items[i];
                    final id = it['id'] as String;
                    final qty = _cart[id] ?? 0;
                    return ListTile(
                      title: Text(it['name'] as String),
                      subtitle: Text(Money.format(it['price'] as int)),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                            icon: const Icon(Icons.remove),
                            onPressed: qty == 0
                                ? null
                                : () => setState(() => _cart[id] = qty - 1)),
                        Text('$qty'),
                        IconButton(
                            icon: const Icon(Icons.add),
                            onPressed: () =>
                                setState(() => _cart[id] = qty + 1)),
                      ]),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: FilledButton(
                  onPressed:
                      totalItems == 0 || _tableId == null ? null : _sendOrder,
                  child: Text('${'waiter.send_order'.tr()} '
                      '($totalItems ${'waiter.items_count'.tr()})'),
                ),
              ),
            ]),
    );
  }
}
