import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../db/app_database.dart';
import '../settings/restaurant_info.dart';
import 'receipt_builder.dart';

/// Print queue: every job persisted, retried, never lost silently.
/// Network printer = raw TCP 9100. USB/Bluetooth = owner device prints.
class PrintService {
  PrintService(this.db, {this.onFailed});
  final AppDatabase db;
  final void Function(String jobId, String error)? onFailed;

  Future<void> enqueueReceipt(String orderId, String printerId) async =>
      _enqueue(orderId, printerId, 'receipt');

  Future<void> enqueueProforma(String orderId, String printerId) async =>
      _enqueue(orderId, printerId, 'proforma');

  Future<void> enqueueKitchen(
    String orderId,
    String printerId, {
    List<String> itemIds = const [],
  }) async =>
      _enqueue(orderId, printerId, 'kitchen', itemIds: itemIds);

  Future<void> _enqueue(
    String? orderId,
    String printerId,
    String kind, {
    List<String> itemIds = const [],
  }) async {
    final jobId = const Uuid().v4();
    await db.into(db.printQueue).insert(PrintQueueCompanion.insert(
          id: jobId,
          orderId: Value(orderId),
          printerId: printerId,
          kind: kind,
          payload: jsonEncode({'itemIds': itemIds}),
          status: 'pending',
          createdAt: DateTime.now(),
        ));
    await processQueue(jobId: jobId);
  }

  Future<void> processQueue({String? jobId}) async {
    final jobs = await (db.select(db.printQueue)
          ..where((t) => jobId == null
              ? t.status.equals('pending')
              : t.status.equals('pending') & t.id.equals(jobId)))
        .get();
    for (final job in jobs) {
      try {
        final printer = await (db.select(db.printers)
              ..where((t) => t.id.equals(job.printerId)))
            .getSingle();
        final bytes = await _build(job);
        if (printer.type == 'network') {
          final address = (printer.address ?? '').trim();
          if (address.isEmpty) throw StateError('printer address missing');
          final parts = address.split(':');
          final host = parts.first.trim();
          if (host.isEmpty) throw StateError('printer host missing');
          final port = parts.length > 1 ? int.tryParse(parts[1].trim()) : 9100;
          if (port == null || port <= 0 || port > 65535) {
            throw StateError('invalid printer port');
          }
          final socket = await Socket.connect(
            host,
            port,
            timeout: const Duration(seconds: 5),
          );
          try {
            socket.add(bytes);
            await socket.flush();
          } finally {
            await socket.close();
          }
        } else {
          throw StateError(
            'printer type ${printer.type} handled by owner device ${printer.ownerDeviceId}',
          );
        }
        await (db.update(db.printQueue)..where((t) => t.id.equals(job.id)))
            .write(const PrintQueueCompanion(status: Value('done')));
      } catch (e) {
        final nextRetries = job.retries + 1;
        await (db.update(db.printQueue)..where((t) => t.id.equals(job.id)))
            .write(
          PrintQueueCompanion(
            status: Value(job.retries >= 3 ? 'failed' : 'pending'),
            retries: Value(nextRetries),
          ),
        );
        if (job.retries >= 3) onFailed?.call(job.id, '$e');
      }
    }
  }

  Future<List<int>> _build(PrintQueueData job) async {
    final info = await RestaurantInfo.load(db);
    if (job.orderId == null) {
      throw StateError('print job ${job.kind} without order not supported yet');
    }
    final o = await (db.select(db.orders)
          ..where((t) => t.id.equals(job.orderId!)))
        .getSingle();
    var items = await (db.select(db.orderItems)
          ..where((t) => t.orderId.equals(o.id)))
        .get();
    if (job.kind == 'kitchen') {
      final decoded = jsonDecode(job.payload) as Map<String, dynamic>;
      final ids = (decoded['itemIds'] as List?)?.cast<String>() ?? const [];
      if (ids.isNotEmpty) {
        items = items.where((i) => ids.contains(i.id)).toList();
      }
    }
    final itemIds = items.map((i) => i.id).toList();
    final modRows = await (db.select(db.orderItemModifiers)
          ..where((t) => t.orderItemId.isIn(itemIds)))
        .get();
    final optionIds = modRows.map((m) => m.modifierOptionId).toSet();
    final optionNames = optionIds.isEmpty
        ? <String, String>{}
        : {
            for (final opt in await (db.select(db.modifierOptions)
                  ..where((t) => t.id.isIn(optionIds)))
                .get())
              opt.id: opt.name,
          };
    String? tableName;
    if (o.tableId != null) {
      final tRow = await (db.select(db.diningTables)
            ..where((t) => t.id.equals(o.tableId!)))
          .getSingleOrNull();
      tableName = tRow?.name;
    }
    final order = <String, dynamic>{
      'orderNo': o.orderNo,
      'orderType': o.orderType,
      'tableId': o.tableId,
      'customerLabel': o.customerLabel,
      'createdAt': o.createdAt.toIso8601String(),
      'subtotal': o.subtotal,
      'discount': o.discount,
      'service': o.service,
      'tax': o.tax,
      'total': o.total,
      'items': items
          .map((i) => {
                'name': i.nameSnapshot,
                'price': i.priceSnapshot,
                'qty': i.qty,
                'notes': i.notes,
                'status': i.status,
                'modifiers': [
                  for (final m in modRows.where((m) => m.orderItemId == i.id))
                    {
                      'name': optionNames[m.modifierOptionId] ?? '',
                      'priceAdjustment': m.priceAdjustment,
                    },
                ],
              })
          .toList(),
    };
    final cpRow = await (db.select(db.settings)
          ..where((t) => t.key.equals('thermalArabicCodePage')))
        .getSingleOrNull();
    String codePage = 'CP1256';
    if (cpRow != null) {
      try {
        final saved = jsonDecode(cpRow.valueJson);
        if (saved is String && (saved == 'CP1256' || saved == 'utf8')) {
          codePage = saved;
        }
      } catch (_) {}
    }
    final b = ReceiptBuilder(codePage: codePage);
    if (job.kind == 'proforma') {
      return b.proforma(info, order, tableName: tableName);
    }
    final pays = await (db.select(db.payments)
          ..where((t) => t.orderId.equals(o.id)))
        .get();
    final paid = pays.fold(0, (a, x) => a + x.amount);
    if (paid > o.total) order['change'] = paid - o.total;
    return job.kind == 'kitchen'
        ? b.kitchenTicket(
            order,
            List<Map<String, dynamic>>.from(order['items'] as List),
          )
        : b.receipt(
            info,
            order,
            payments: pays
                .map((x) => {'method': x.method, 'amount': x.amount})
                .toList(),
          );
  }
}
