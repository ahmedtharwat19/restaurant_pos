import 'dart:async';
import 'dart:convert';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../core/session.dart';
import '../../core/network/protocol.dart';
import '../../core/network/snapshot.dart';
import '../../core/network/ws_client.dart';
import '../../core/widgets/app_brand.dart';

class KdsScreen extends ConsumerStatefulWidget {
  const KdsScreen({super.key});
  @override
  ConsumerState<KdsScreen> createState() => _KdsState();
}

class _KdsState extends ConsumerState<KdsScreen> {
  final Map<String, Map<String, dynamic>> _orders = {};
  StreamSubscription? _sub;
  @override
  void initState() {
    super.initState();
    _seed();
    final ws = ref.read(wsClientProvider);
    if (ws is WsClient) {
      _sub = ws.events.listen((m) {
        if (m['kind'] == 'snapshot') {
          _seed();
          return;
        }
        if (m['kind'] == 'event' &&
            (m['type'] == Evt.orderCreated ||
                m['type'] == Evt.orderUpdated ||
                m['type'] == Evt.paymentCompleted)) {
          final p = Map<String, dynamic>.from(m['payload'] ?? {});
          if (p['id'] != null) {
            if (p['status'] == 'open') {
              _orders[p['id'] as String] = p;
            } else {
              _orders.remove(p['id']);
            }
            if (mounted) setState(() {});
          }
        }
      });
    }
  }

  Future<void> _seed() async {
    final snap = await loadSnapshot(ref);
    _orders
      ..clear()
      ..addEntries(snap.openOrders.map((o) => MapEntry(o['id'] as String, o)));
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _setStatus(String itemId, String status) async {
    final ws = ref.read(wsClientProvider);
    final userId = ref.read(currentUserIdProvider);
    if (ws == null || userId == null) return;
    final req = const Uuid().v4();
    final res = await ws.sendCommand(
        jsonEncode({
          'kind': 'command',
          'type': Cmd.setItemStatus,
          'requestId': req,
          'userId': userId,
          'payload': {'itemId': itemId, 'status': status}
        }),
        req);
    if (res is Map && res['error'] != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${'common.failed'.tr()}: ${res['error']}')));
    }
    if (ref.read(wsClientProvider) is! WsClient) {
      await _seed(); // host: refresh locally
    }
  }

  @override
  Widget build(BuildContext context) {
    // ignore: avoid_print
    print('[KDS_SCREEN] build');
    final active = _orders.values.toList()
      ..sort((a, b) => (a['createdAt'] ?? '')
          .toString()
          .compareTo((b['createdAt'] ?? '').toString()));
    final columns = [
      (
        'kds.new',
        Icons.fiber_new_outlined,
        const Color(0xFF1F4E5F),
        (Map i) => i['status'] == 'pending'
      ),
      (
        'kds.cooking',
        Icons.outdoor_grill_outlined,
        const Color(0xFFB26A00),
        (Map i) => i['status'] == 'cooking'
      ),
      (
        'kds.ready',
        Icons.check_circle_outline,
        const Color(0xFF2E7D5B),
        (Map i) => i['status'] == 'ready'
      ),
    ];
    return Scaffold(
      appBar: AppBar(
          title: Row(children: [
            const AppLogo(size: 32),
            const SizedBox(width: 10),
            Text('kds.title'.tr()),
          ]),
          actions: [
            IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: 'common.refresh'.tr(),
                onPressed: _seed),
          ]),
      body: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          for (final col in columns)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Container(
                  decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE6E9EE))),
                  child: Column(children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: const BoxDecoration(
                          border: Border(
                              bottom: BorderSide(color: Color(0xFFECEFF3)))),
                      child: Row(children: [
                        Icon(col.$2, color: col.$3),
                        const SizedBox(width: 8),
                        Text(col.$1.tr(),
                            style: const TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w700)),
                      ]),
                    ),
                    Expanded(
                      child:
                          ListView(padding: const EdgeInsets.all(8), children: [
                        for (final o in active)
                          for (final it in (o['items'] as List? ?? []))
                            if (col.$4(Map<String, dynamic>.from(it)))
                              _ticket(o, Map<String, dynamic>.from(it), col.$1),
                      ]),
                    ),
                  ]),
                ),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _ticket(
      Map<String, dynamic> order, Map<String, dynamic> item, String columnKey) {
    final itemId = item['id'] as String;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text('#${order['orderNo'] ?? ''}',
                style: const TextStyle(fontWeight: FontWeight.w700)),
            const Spacer(),
            Text(
                order['orderType'] == 'takeaway'
                    ? 'order.takeaway'.tr()
                    : 'order.dine_in'.tr(),
                style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
          ]),
          const SizedBox(height: 4),
          Text('${item['name']} × ${item['qty']}',
              style:
                  const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          if (item['notes'] != null && '${item['notes']}'.isNotEmpty)
            Text('* ${item['notes']}',
                style: TextStyle(color: Colors.grey.shade700)),
          const SizedBox(height: 8),
          if (columnKey == 'kds.new')
            SizedBox(
                width: double.infinity,
                child: FilledButton.tonal(
                    onPressed: () => _setStatus(itemId, 'cooking'),
                    child: Text('kds.start_cooking'.tr()))),
          if (columnKey == 'kds.cooking')
            SizedBox(
                width: double.infinity,
                child: FilledButton(
                    onPressed: () => _setStatus(itemId, 'ready'),
                    child: Text('kds.mark_ready'.tr()))),
          if (columnKey == 'kds.ready')
            SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                    onPressed: () => _setStatus(itemId, 'served'),
                    child: Text('kds.mark_served'.tr()))),
        ]),
      ),
    );
  }
}
