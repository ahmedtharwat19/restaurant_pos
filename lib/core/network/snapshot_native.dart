import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../bootstrap.dart';
import 'ws_client.dart';

/// Data a client screen needs at startup. On a client it comes from the
/// host snapshot sent after hello; on the host it comes from the local DB.
class SnapshotData {
  SnapshotData({this.tables = const [], this.menuItems = const [],
    this.openOrders = const [], this.paidOrders = const [],
    this.payments = const [], this.refunds = const [], this.expenses = const []});
  final List<Map<String, dynamic>> tables, menuItems, openOrders, paidOrders,
      payments, refunds, expenses;

  static List<Map<String, dynamic>> _list(dynamic v) =>
      [for (final e in (v as List? ?? [])) Map<String, dynamic>.from(e as Map)];

  static SnapshotData fromJson(Map<String, dynamic> m) => SnapshotData(
        tables: _list(m['tables']), menuItems: _list(m['menuItems']),
        openOrders: _list(m['openOrders']), paidOrders: _list(m['paidOrders']),
        payments: _list(m['payments']), refunds: _list(m['refunds']),
        expenses: _list(m['expenses']),
      );
}

/// The live snapshot surface shared by WebSocket clients and the host's local
/// client. Screens listen to this and rebuild their state on every push.
ValueNotifier<Map<String, dynamic>?>? liveSnapshot(dynamic client) {
  if (client is WsClient) return client.snapshot;
  if (client is LocalClient) return client.snapshot;
  return null;
}

Future<SnapshotData> loadSnapshot(dynamic ref) async {
  final ws = ref.read(wsClientProvider);
  if (ws is WsClient) {
    final v = ws.snapshot.value;
    if (v != null) return SnapshotData.fromJson(v);
    // A client has no synced local DB: wait for the snapshot the host pushes
    // on connect instead of rendering empty/stale local rows.
    final completer = Completer<SnapshotData>();
    void listen() {
      final v = ws.snapshot.value;
      if (v == null) return;
      ws.snapshot.removeListener(listen);
      if (!completer.isCompleted) completer.complete(SnapshotData.fromJson(v));
    }
    ws.snapshot.addListener(listen);
    final timer = Timer(const Duration(seconds: 3), () {
      ws.snapshot.removeListener(listen);
      if (!completer.isCompleted) completer.complete(SnapshotData());
    });
    try {
      return await completer.future;
    } finally {
      timer.cancel();
      ws.snapshot.removeListener(listen);
    }
  }
  // Host: local DB is the source of truth.
  final db = ref.read(databaseProvider);
  final tables = await db.select(db.diningTables).get();
  final items = await db.select(db.menuItems).get();
  final orders = await db.select(db.orders).get();
  Future<Map<String, dynamic>> full(dynamic o) async {
    final its = await (db.select(db.orderItems)..where((t) => t.orderId.equals(o.id))).get();
    return {'id': o.id, 'orderNo': o.orderNo, 'orderType': o.orderType,
      'tableId': o.tableId, 'customerLabel': o.customerLabel, 'status': o.status,
      'total': o.total, 'createdAt': o.createdAt.toIso8601String(),
      'items': [for (final i in its)
        {'id': i.id, 'name': i.nameSnapshot, 'price': i.priceSnapshot,
         'qty': i.qty, 'notes': i.notes, 'status': i.status}]};
  }
  final pays = await db.select(db.payments).get();
  final refs = await db.select(db.refunds).get();
  final exps = await db.select(db.expenses).get();
  return SnapshotData(
    tables: [for (final t in tables) {'id': t.id, 'name': t.name, 'status': t.status}],
    menuItems: [for (final i in items)
      {'id': i.id, 'name': i.name, 'price': i.price, 'isAvailable': i.isAvailable}],
    openOrders: [for (final o in orders.where((o) => o.status == 'open')) await full(o)],
    paidOrders: [for (final o in orders.where((o) => o.status == 'paid')) await full(o)],
    payments: [for (final p in pays)
      {'id': p.id, 'orderId': p.orderId, 'method': p.method, 'amount': p.amount}],
    refunds: [for (final r in refs)
      {'id': r.id, 'orderId': r.orderId, 'method': r.method, 'amount': r.amount,
       'reason': r.reason, 'createdAt': r.createdAt.toIso8601String()}],
    expenses: [for (final e in exps)
      {'id': e.id, 'category': e.category, 'amount': e.amount, 'description': e.description}],
  );
}