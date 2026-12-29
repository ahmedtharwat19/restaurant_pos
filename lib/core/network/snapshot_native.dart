import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../bootstrap.dart';
import 'protocol.dart';
import 'snapshot_data.dart';
import 'ws_client.dart';

export 'snapshot_data.dart';

/// The live snapshot surface shared by WebSocket clients and the host's local
/// client. Screens listen to this and rebuild their state on every push.
ValueNotifier<Map<String, dynamic>?>? liveSnapshot(dynamic client) {
  if (client is WsClient) return client.snapshot;
  if (client is LocalClient) return client.snapshot;
  return null;
}

/// Stream of direct test-print outcomes (`{ok: bool, error?: String}`).
Stream<Map<String, dynamic>>? testPrintEvents(dynamic client) {
  if (client is LocalClient) return client.server.printerAlerts;
  if (client is WsClient) {
    return client.events
        .where((m) => m['kind'] == 'event' && m['type'] == Evt.printerAlert)
        .map((m) => m['payload'] is Map
            ? Map<String, dynamic>.from(m['payload'] as Map)
            : <String, dynamic>{});
  }
  return null;
}

Future<SnapshotData> loadSnapshot(dynamic ref) async {
  final ws = ref.read(wsClientProvider);
  final live = liveSnapshot(ws);
  if (live != null) {
    final v = live.value;
    if (v != null) return SnapshotData.fromJson(v);
    // Wait for the snapshot the host pushes/builds on connect so both remote
    // clients and the host's LocalClient render complete live data.
    final completer = Completer<SnapshotData>();
    void listen() {
      final v = live.value;
      if (v == null) return;
      live.removeListener(listen);
      if (!completer.isCompleted) completer.complete(SnapshotData.fromJson(v));
    }

    live.addListener(listen);
    final timer = Timer(const Duration(seconds: 3), () {
      live.removeListener(listen);
      if (!completer.isCompleted) completer.complete(SnapshotData());
    });
    try {
      final res = await completer.future;
      if (res.tables.isNotEmpty ||
          res.menuItems.isNotEmpty ||
          res.categories.isNotEmpty ||
          ws is! LocalClient) {
        return res;
      }
      final built = await ws.server.buildSnapshot();
      return SnapshotData.fromJson(built);
    } finally {
      timer.cancel();
      live.removeListener(listen);
    }
  }
  // Host: local DB is the source of truth.
  final db = ref.read(databaseProvider);
  final tables = await db.select(db.diningTables).get();
  final items = await db.select(db.menuItems).get();
  final cats = await db.select(db.categories).get();
  final orders = await db.select(db.orders).get();
  final catStation = {for (final c in cats) c.id: c.prepStation};
  final itemById = {for (final i in items) i.id: i};
  String stationOf(dynamic menuItemId) {
    final mi = itemById[menuItemId];
    if (mi == null) return 'kitchen';
    return mi.prepStation ?? catStation[mi.categoryId] ?? 'kitchen';
  }

  Future<Map<String, dynamic>> full(dynamic o) async {
    final its = await (db.select(db.orderItems)
          ..where((t) => t.orderId.equals(o.id)))
        .get();
    return {
      'id': o.id,
      'orderNo': o.orderNo,
      'orderType': o.orderType,
      'tableId': o.tableId,
      'customerLabel': o.customerLabel,
      'status': o.status,
      'subtotal': o.subtotal,
      'discount': o.discount,
      'service': o.service,
      'tax': o.tax,
      'total': o.total,
      'createdAt': o.createdAt.toIso8601String(),
      'claimedBy': o.claimedBy,
      'claimedByName': o.claimedByName,
      'claimedAt': o.claimedAt?.toIso8601String(),
      'handedOverBy': o.handedOverBy,
      'handedOverByName': o.handedOverByName,
      'handedOverAt': o.handedOverAt?.toIso8601String(),
      'items': [
        for (final i in its)
          {
            'id': i.id,
            'menuItemId': i.menuItemId,
            'name': i.nameSnapshot,
            'price': i.priceSnapshot,
            'taxRateBp': i.taxRateSnapshot,
            'costSnapshot': i.costSnapshot,
            'sentQty': i.qty,
            'qty': i.qty,
            'notes': i.notes,
            'status': i.status,
            'servedBy': i.servedBy,
            'servedByName': i.servedByName,
            'servedAt': i.servedAt?.toIso8601String(),
            'prepStation': stationOf(i.menuItemId),
          }
      ]
    };
  }

  final pays = await db.select(db.payments).get();
  final refs = await db.select(db.refunds).get();
  final exps = await db.select(db.expenses).get();
    final printers = await db.select(db.printers).get();
    final modifierGroups = await db.select(db.modifierGroups).get();
    final modifierOptions = await db.select(db.modifierOptions).get();
    final menuItemModifierGroups = await db.select(db.menuItemModifierGroups).get();
    final openShifts =
      await (db.select(db.shifts)..where((t) => t.closedAt.isNull())).get();
  Map<String, dynamic>? openShift;
  for (final sh in openShifts) {
    final opener = await (db.select(db.users)
          ..where((t) => t.id.equals(sh.cashierId)))
        .getSingleOrNull();
    if (opener?.role == 'manager') {
      openShift = {
        'id': sh.id,
        'openedAt': sh.openedAt.toIso8601String(),
        'openedBy': sh.cashierId,
        'openingCash': sh.openingCash,
      };
      break;
    }
  }
  final settingsRows = await db.select(db.settings).get();
  final settingsMap = <String, dynamic>{};
  for (final row in settingsRows) {
    try {
      settingsMap[row.key] = jsonDecode(row.valueJson);
    } catch (_) {}
  }
  return SnapshotData(
    settings: settingsMap,
    openShift: openShift,
    tables: [
      for (final t in tables)
        {
          'id': t.id,
          'name': t.name,
          'status': t.status,
          'area': t.area,
          'capacity': t.capacity,
        }
    ],
    menuItems: [
      for (final i in items)
        {
          'id': i.id,
          'categoryId': i.categoryId,
          'name': i.name,
          'price': i.price,
          'imageUrl': i.imageUrl,
          'barcode': i.barcode,
          'cost': i.cost,
          'taxRate': i.taxRate,
          'isAvailable': i.isAvailable,
          'prepStation': i.prepStation,
        }
    ],
    categories: [
      for (final c in cats)
        {
          'id': c.id,
          'name': c.name,
          'sortOrder': c.sortOrder,
          'printerId': c.printerId,
          'prepStation': c.prepStation,
        }
    ],
    printers: [
      for (final p in printers)
        {
          'id': p.id,
          'name': p.name,
          'type': p.type,
          'address': p.address,
          'isActive': p.isActive,
        },
    ],
    modifierGroups: [
      for (final g in modifierGroups)
        {
          'id': g.id,
          'name': g.name,
          'minSelection': g.minSelection,
          'maxSelection': g.maxSelection,
          'isRequired': g.isRequired,
          'isActive': g.isActive,
        },
    ],
    modifierOptions: [
      for (final o in modifierOptions)
        {
          'id': o.id,
          'groupId': o.groupId,
          'name': o.name,
          'priceAdjustment': o.priceAdjustment,
          'isDefault': o.isDefault,
          'isActive': o.isActive,
          'sortOrder': o.sortOrder,
        },
    ],
    menuItemModifierGroups: [
      for (final l in menuItemModifierGroups)
        {
          'menuItemId': l.menuItemId,
          'modifierGroupId': l.modifierGroupId,
        },
    ],
    openOrders: [
      for (final o in orders.where((o) => o.status == 'open')) await full(o)
    ],
    paidOrders: [
      for (final o in orders.where((o) => o.status == 'paid')) await full(o)
    ],
    payments: [
      for (final p in pays)
        {
          'id': p.id,
          'orderId': p.orderId,
          'method': p.method,
          'amount': p.amount
        }
    ],
    refunds: [
      for (final r in refs)
        {
          'id': r.id,
          'orderId': r.orderId,
          'method': r.method,
          'amount': r.amount,
          'reason': r.reason,
          'createdAt': r.createdAt.toIso8601String()
        }
    ],
    expenses: [
      for (final e in exps)
        {
          'id': e.id,
          'category': e.category,
          'amount': e.amount,
          'description': e.description
        }
    ],
  );
}
