import 'dart:async';
import 'dart:convert';
import 'dart:developer' show log;
import 'dart:io';
import 'dart:math' show Random;

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../auth/auth_service.dart';
import '../db/app_database.dart';
import '../license/license_service.dart';
import '../printing/print_service.dart';
import 'protocol.dart';
import 'snapshot_scope.dart';

class HostServer {
  HostServer(this.db);
  final AppDatabase db;

  HttpServer? _server;
  Timer? _pingTimer;
  Timer? _backupTimer;
  final Map<WebSocketChannel, ({String deviceId, String userId})> _authed =
      {}; // channel -> (deviceId, userId)
  final Map<String, String> _deviceUser =
      {}; // deviceId -> userId bound at login
  final Map<WebSocketChannel, DateTime> _lastSeen = {};
  final Map<WebSocketChannel, Future<void>> _queues = {};
  final Map<WebSocketChannel, String> _pendingChannels = {};
  final Map<WebSocketChannel, int> _syncSent = {};
  final Map<String, ({String code, DateTime expiry})> _pairingCodes = {};
  final Map<String, ({String token, String code, DateTime expiry})>
      _tokenHandoff = {};
  final Map<String, int> _pairingFailures = {};
  late final AuthService _auth = AuthService(db);
  late final LicenseService _license = LicenseService(db);
  final _deviceChanges = StreamController<void>.broadcast();

  Stream<void> get deviceChanges => _deviceChanges.stream;
  int? get port => _server?.port;

  void _cleanupChannel(WebSocketChannel ch) {
    final info = _authed.remove(ch);
    _lastSeen.remove(ch);
    _pendingChannels.remove(ch);
    _queues.remove(ch);
    _syncSent.remove(ch);
    if (info != null) {
      // remove deviceUser binding only if no other channel is bound to this device
      if (!_authed.values.any((v) => v.deviceId == info.deviceId)) {
        _deviceUser.remove(info.deviceId);
      }
    }
  }

  Future<void> start({int port = 8080}) async {
    final ws = webSocketHandler((WebSocketChannel ch, _) {
      _lastSeen[ch] = DateTime.now();
      ch.stream.listen(
        (raw) {
          _queues[ch] = (_queues[ch] ?? Future.value())
              .then((_) => _onMessage(ch, raw as String));
        },
        onError: (Object e, StackTrace st) {
          log('ws client error', error: e, stackTrace: st);
          _cleanupChannel(ch);
        },
        onDone: () => _cleanupChannel(ch),
      );
    });
    _server = await io.serve(
      Pipeline().addHandler(
        (req) => req.url.path == 'ws' ? ws(req) : Response.notFound(''),
      ),
      '0.0.0.0',
      port,
    );
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      final now = DateTime.now();
      _pairingCodes.removeWhere((_, v) => now.isAfter(v.expiry));
      _tokenHandoff.removeWhere((_, v) => now.isAfter(v.expiry));
      for (final e in _lastSeen.entries.toList()) {
        if (now.difference(e.value).inSeconds > 30) {
          try {
            e.key.sink.close();
          } catch (_) {}
          _cleanupChannel(e.key);
        } else {
          try {
            e.key.sink.add(jsonEncode({
              'kind': 'ping',
              'serverTime': now.toUtc().toIso8601String(),
            }));
          } catch (_) {
            _cleanupChannel(e.key);
          }
        }
      }
    });
    _startAutoBackup();
  }

  Future<void> stop() async {
    _pingTimer?.cancel();
    _pingTimer = null;
    _backupTimer?.cancel();
    _backupTimer = null;
    for (final ch in _lastSeen.keys.toList()) {
      try {
        await ch.sink.close();
      } catch (_) {}
      _cleanupChannel(ch);
    }
    await _server?.close(force: true);
    _server = null;
    if (!_deviceChanges.isClosed) {
      await _deviceChanges.close();
    }
  }

  void _startAutoBackup() {
    _backupTimer?.cancel();
    // نسخ احتياطي كل 24 ساعة، أول نسخة بعد دقيقة من التشغيل للتأكد من جاهزية القرص
    _backupTimer = Timer.periodic(const Duration(hours: 24), (_) async {
      try {
        await _autoBackup();
      } catch (e) {
        log('auto backup failed: $e');
      }
    });
  }

  Future<void> _autoBackup() async {
    final dir = await getApplicationDocumentsDirectory();
    final backupDir = Directory(p.join(dir.path, 'backups'));
    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
    }
    final now = DateTime.now();
    final fileName =
        'pos_backup_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}.sqlite.bak';
    final target = p.join(backupDir.path, fileName);
    await db.backupTo(target);
    log('auto backup created: $target');
  }

  Future<void> _onMessage(WebSocketChannel ch, String raw) async {
    try {
      await _handle(ch, raw);
    } catch (e, st) {
      log('host error', error: e, stackTrace: st);
      try {
        ch.sink.add(jsonEncode({
          'kind': 'error',
          'error': 'internal',
          'message': '$e',
        }));
      } catch (_) {}
    }
  }

  String _eventForCommand(String t) => switch (t) {
        Cmd.createOrder => Evt.orderCreated,
        Cmd.payOrder => Evt.paymentCompleted,
        Cmd.openShift || Cmd.closeShift => Evt.shiftUpdated,
        Cmd.createRefund => Evt.refundCreated,
        Cmd.createExpense || Cmd.approveExpense => Evt.expenseUpdated,
        Cmd.updateSettings => Evt.settingsUpdated,
        Cmd.upsertPrinter => Evt.printerUpdated,
        Cmd.updateMenuItem ||
        Cmd.createMenuItem ||
        Cmd.createCategory ||
        Cmd.updateCategory =>
          Evt.menuUpdated,
        Cmd.setTableStatus ||
        Cmd.createTable ||
        Cmd.updateTable =>
          Evt.tableUpdated,
        Cmd.devicePairApprove => Evt.devicePaired,
        Cmd.deviceRevoke => Evt.deviceRevoked,
        Cmd.stockIn || Cmd.stockOut => Evt.stockUpdated,
        _ => Evt.orderUpdated,
      };

  Future<void> _handle(WebSocketChannel ch, String raw) async {
    _lastSeen[ch] = DateTime.now();
    final m = jsonDecode(raw) as Map<String, dynamic>;
    if (m['kind'] == 'hello') return _hello(ch, m);
    if (m['kind'] == 'pong') return;
    final authInfo = _authed[ch];
    if (authInfo == null) {
      if (_pendingChannels.containsKey(ch)) return;
      try {
        ch.sink.close();
      } catch (_) {}
      return;
    }
    final deviceId = authInfo.deviceId;
    final requestId = m['requestId'] as String?;
    final type = m['type'] as String?;
    if (requestId == null || type == null) {
      ch.sink.add(jsonEncode({'kind': 'error', 'error': 'bad_request'}));
      return;
    }
    final payload = m['payload'] is Map
        ? Map<String, dynamic>.from(m['payload'] as Map)
        : <String, dynamic>{};
    // Identity comes only from a server-verified PIN login. The userId field
    // on a command is deliberately ignored: it is client-controlled.
    if (type == Cmd.login) {
      await _login(ch, requestId, payload);
      return;
    }
    final userId = authInfo.userId;
    if (userId.isEmpty) {
      ch.sink.add(jsonEncode({
        'kind': 'error',
        'requestId': requestId,
        'error': 'login_required',
      }));
      return;
    }
    if (!await _permitted(userId, type)) {
      ch.sink.add(jsonEncode({
        'kind': 'error',
        'requestId': requestId,
        'error': 'forbidden',
      }));
      return;
    }
    if (!await _deviceBound(deviceId, userId)) {
      ch.sink.add(jsonEncode({
        'kind': 'error',
        'requestId': requestId,
        'error': 'device_bound_user_mismatch',
      }));
      return;
    }
    if (type == Cmd.sync) {
      return _sync(
        ch,
        (payload['lastEventId'] as int?) ?? 0,
        force: true,
      );
    }
    Map<String, dynamic> entity = payload;
    String entityId = '${payload['id'] ?? payload['orderId'] ?? ''}';
    int? capturedEventId;
    final result = await db.transaction(() async {
      final existing = await (db.select(db.processedRequests)
            ..where((t) => t.requestId.equals(requestId)))
          .getSingleOrNull();
      if (existing != null) return null;
      await db.into(db.processedRequests).insert(
            ProcessedRequestsCompanion.insert(
              requestId: requestId,
              deviceId: deviceId,
              type: type,
              resultJson: '{}',
              processedAt: DateTime.now(),
            ),
            mode: InsertMode.insertOrIgnore,
          );
      entity = await _applyCommand(type, payload, userId);
      entityId = '${entity['id'] ?? entityId}';
      await (db.update(db.processedRequests)
            ..where((t) => t.requestId.equals(requestId)))
          .write(ProcessedRequestsCompanion(
        resultJson: Value(jsonEncode(entity)),
      ));
      capturedEventId = await db.into(db.events).insert(
            EventsCompanion.insert(
              type: _eventForCommand(type),
              entityId: entityId,
              payloadJson: jsonEncode(entity),
              deviceId: Value(deviceId),
              userId: Value(userId),
              createdAt: DateTime.now().toUtc(),
            ),
          );
      return entity;
    });
    if (result == null) {
      final dup = await (db.select(db.processedRequests)
            ..where((t) => t.requestId.equals(requestId)))
          .getSingle();
      ch.sink.add(jsonEncode({
        'kind': 'ack',
        'requestId': requestId,
        'duplicate': true,
        'result': jsonDecode(dup.resultJson),
      }));
      return;
    }
    broadcast(
      Msg.event(_eventForCommand(type), capturedEventId!, result),
      eventId: capturedEventId,
    );
    ch.sink.add(jsonEncode({
      'kind': 'ack',
      'requestId': requestId,
      'result': result,
    }));
    unawaited(_pushSnapshot());
    unawaited(_enqueuePrints(type, result));
  }

  Future<void> _login(
    WebSocketChannel ch,
    String requestId,
    Map<String, dynamic> payload,
  ) async {
    final identifier = (payload['identifier'] as String?)?.trim() ?? '';
    final pin = payload['pin'] as String? ?? '';
    if (identifier.isEmpty || pin.isEmpty) {
      ch.sink.add(jsonEncode({
        'kind': 'error',
        'requestId': requestId,
        'error': 'invalid_credentials',
      }));
      return;
    }
    final user = await _auth.loginByIdentifier(identifier, pin);
    if (user == null) {
      ch.sink.add(jsonEncode({
        'kind': 'error',
        'requestId': requestId,
        'error': 'invalid_credentials',
      }));
      return;
    }
    // No ProcessedRequests record: never persist a payload containing a PIN.
    final deviceId = _authed[ch]!.deviceId;
    _authed[ch] = (deviceId: deviceId, userId: user.id);
    _deviceUser[deviceId] = user.id;
    ch.sink.add(jsonEncode({
      'kind': 'ack',
      'requestId': requestId,
      'result': {'id': user.id, 'name': user.name, 'role': user.role},
    }));
  }

  Map<String, dynamic> _orderJson(Order o, List<OrderItem> items) => {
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
        'updatedAt': o.updatedAt.toIso8601String(),
        'items': items
            .map((i) => {
                  'id': i.id,
                  'menuItemId': i.menuItemId,
                  'name': i.nameSnapshot,
                  'price': i.priceSnapshot,
                  'taxRateBp': i.taxRateSnapshot,
                  'qty': i.qty,
                  'notes': i.notes,
                  'status': i.status,
                })
            .toList(),
      };

  Future<Map<String, dynamic>> _fullOrder(String id) async {
    final o =
        await (db.select(db.orders)..where((t) => t.id.equals(id))).getSingle();
    final items = await (db.select(db.orderItems)
          ..where((t) => t.orderId.equals(id)))
        .get();
    return _orderJson(o, items);
  }

  Future<int> _settingInt(String key, int fallback) async {
    final r = await (db.select(db.settings)..where((t) => t.key.equals(key)))
        .getSingleOrNull();
    if (r == null) return fallback;
    final v = jsonDecode(r.valueJson);
    return v is int ? v : int.tryParse('$v') ?? fallback;
  }

  Future<bool> _settingBool(String key, bool fallback) async {
    final r = await (db.select(db.settings)..where((t) => t.key.equals(key)))
        .getSingleOrNull();
    if (r == null) return fallback;
    final v = jsonDecode(r.valueJson);
    return v is bool ? v : fallback;
  }

  Future<String> _settingString(String key, String fallback) async {
    final r = await (db.select(db.settings)..where((t) => t.key.equals(key)))
        .getSingleOrNull();
    if (r == null) return fallback;
    final v = jsonDecode(r.valueJson);
    return v is String ? v : fallback;
  }

  Future<void> _recalc(String orderId) async {
    final items = await (db.select(db.orderItems)
          ..where((t) => t.orderId.equals(orderId)))
        .get();
    var subtotal = 0;
    for (final i in items) {
      if (i.status != 'cancelled') subtotal += i.priceSnapshot * i.qty;
      // modifier price adjustments (per qty)
      final mods = await (db.select(db.orderItemModifiers)
            ..where((t) => t.orderItemId.equals(i.id)))
          .get();
      for (final m in mods) {
        subtotal += m.priceAdjustment * i.qty;
      }
    }
    final o = await (db.select(db.orders)..where((t) => t.id.equals(orderId)))
        .getSingle();
    final effectiveDiscount = o.discount > subtotal ? subtotal : o.discount;
    final taxRateBp = await _settingInt('defaultTaxRate', 1400);
    final servicePctBp = await _settingInt('servicePct', 0);
    final serviceTaxable = await _settingBool('serviceTaxable', true);
    final service = (subtotal * servicePctBp) ~/ 10000;
    final gross = subtotal - effectiveDiscount + service;
    final taxableGross = serviceTaxable ? gross : subtotal - effectiveDiscount;
    final taxMode = await _settingString('taxMode', 'inclusive');
    final exclusive = taxMode == 'exclusive';
    final tax = exclusive
        ? (taxableGross * taxRateBp) ~/ 10000
        : taxableGross - ((taxableGross * 10000) ~/ (10000 + taxRateBp));
    final total = exclusive ? gross + tax : gross;
    await (db.update(db.orders)..where((t) => t.id.equals(orderId))).write(
      OrdersCompanion(
        subtotal: Value(subtotal),
        discount: Value(effectiveDiscount),
        service: Value(service),
        tax: Value(tax),
        total: Value(total),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// Deduct ingredients from inventory based on recipe items (BOM) for all
  /// non-cancelled order items in the given order. Includes modifier qty impact
  /// (modifiers apply per unit of the item).
  /// Runs inside a transaction so concurrent cashiers cannot over-sell stock.
  /// Throws [StateError] if any ingredient has insufficient stock.
  Future<void> _deductIngredientsForOrder(String orderId) async {
    await db.transaction(() async {
      final items = await (db.select(db.orderItems)
            ..where(
                (t) => t.orderId.equals(orderId) & t.status.equals('pending')))
        .get();
      if (items.isEmpty) return;
      for (final item in items) {
        final recipes = await (db.select(db.recipeItems)
              ..where((t) => t.menuItemId.equals(item.menuItemId)))
            .get();
        for (final recipe in recipes) {
          final totalQty = recipe.qty * item.qty;
          final ing = await (db.select(db.ingredients)
                ..where((t) => t.id.equals(recipe.ingredientId)))
            .getSingleOrNull();
          if (ing == null) continue;
          if (ing.currentStock < totalQty) {
            throw StateError(
                'insufficient_stock:${ing.name}:need_$totalQty:have_${ing.currentStock}');
          }
          await (db.update(db.ingredients)
                ..where((t) => t.id.equals(recipe.ingredientId)))
            .write(IngredientsCompanion(
              currentStock: Value(ing.currentStock - totalQty),
            ));
        }
      }
    });
  }

  Future<Map<String, dynamic>> _applyCommand(
    String type,
    Map<String, dynamic> pl,
    String userId,
   ) async {
    // ignore: avoid_print
    print('[HOST_CMD] type=$type userId=$userId payload=$pl');
    switch (type) {
      case Cmd.createOrder:
        {
          final id = pl['id'] as String? ?? const Uuid().v4();
          final now = DateTime.now();
          final oType = (pl['orderType'] as String?) ?? 'dine_in';
          if (!['dine_in', 'takeaway'].contains(oType)) {
            throw StateError('invalid orderType');
          }
          final creator = await (db.select(db.users)
                ..where((t) => t.id.equals(userId)))
              .getSingle();
          final creatorRole = creator.role;
          await db.into(db.orders).insert(OrdersCompanion.insert(
                id: id,
                orderNo: await _nextOrderNo(),
                orderType: Value(oType),
                tableId: Value(
                  oType == 'dine_in' ? pl['tableId'] as String? : null,
                ),
                customerLabel: Value(
                  oType == 'takeaway' ? pl['customerLabel'] as String? : null,
                ),
                waiterId: Value(creatorRole == 'waiter' ? userId : null),
                cashierId: Value(
                  ['cashier', 'manager'].contains(creatorRole) ? userId : null,
                ),
                status: 'open',
                createdAt: now,
                updatedAt: now,
              ));
          final ins =
              await _insertItems(id, (pl['items'] as List?) ?? const []);
          await _recalc(id);
          final au = await (db.select(db.users)
                ..where((t) => t.id.equals(userId)))
              .getSingleOrNull();
          await _audit(
            action: 'create_order',
            entityType: 'order',
            entityId: id,
            userId: userId,
            userName: au?.name,
            oldValues: null,
            newValues: {
              'orderType': oType,
              'tableId': pl['tableId'],
              'itemsCount': ((pl['items'] as List?) ?? []).length,
              'waiterId': creatorRole == 'waiter' ? userId : null,
              'cashierId':
                  ['cashier', 'manager'].contains(creatorRole) ? userId : null
            },
          );
          final f = await _fullOrder(id);
          f['insertedItems'] = ins;
          // dining table becomes occupied when a dine_in order is opened
          if (oType == 'dine_in') {
            final tid = pl['tableId'] as String?;
            if (tid != null && tid.isNotEmpty) {
              await (db.update(db.diningTables)
                    ..where((t) => t.id.equals(tid)))
                  .write(DiningTablesCompanion(
                    status: const Value('occupied'),
                  ));
            }
          }
          return f;
        }
       case Cmd.addItems:
         {
           final oid = pl['orderId'] as String;
           await _requireOpen(oid);
           final ins =
               await _insertItems(oid, (pl['items'] as List?) ?? const []);
           await _recalc(oid);
           final f = await _fullOrder(oid);
           f['insertedItems'] = ins;
           return f;
         }
       case Cmd.getOpenOrders:
         {
           final orders = await (db.select(db.orders)
                 ..where((t) => t.status.equals('open'))
                 ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
               .get();
           final result = <Map<String, dynamic>>[];
           for (final o in orders) {
             final items = await (db.select(db.orderItems)
                   ..where((t) => t.orderId.equals(o.id)))
                 .get();
             final itemMaps = <Map<String, dynamic>>[];
             for (final i in items) {
               if (i.status == 'cancelled') continue;
               final mi = await (db.select(db.menuItems)
                     ..where((t) => t.id.equals(i.menuItemId)))
                   .getSingleOrNull();
               itemMaps.add({
                 'id': i.id,
                 'menuItemId': i.menuItemId,
                 'name': mi?.name ?? i.menuItemId,
                 'qty': i.qty,
                 'sentQty': i.qty,
                 'price': i.priceSnapshot,
                 'costSnapshot': i.costSnapshot,
                 'notes': i.notes,
               });
             }
             result.add({
               'id': o.id,
               'orderNo': o.orderNo,
               'orderType': o.orderType,
               'tableId': o.tableId,
               'total': o.total,
               'items': itemMaps,
             });
           }
           return {'orders': result};
         }
      case Cmd.voidItem:
        {
          final item = await _item(pl['itemId'] as String);
          await _requireOpen(item.orderId);
          final vu = await (db.select(db.users)
                ..where((t) => t.id.equals(userId)))
              .getSingle();
          if (item.status != 'pending' && vu.role != 'manager') {
            throw StateError('printed item void: manager only');
          }
          if (vu.role != 'manager' && !vu.canVoid) {
            throw StateError('void not allowed');
          }
          await (db.update(db.orderItems)..where((t) => t.id.equals(item.id)))
              .write(const OrderItemsCompanion(status: Value('cancelled')));
          await _recalc(item.orderId);
          await _audit(
            action: 'void_item',
            entityType: 'item',
            entityId: item.id,
            userId: userId,
            userName: vu.name,
            oldValues: {'status': item.status, 'orderId': item.orderId},
            newValues: {'status': 'cancelled', 'orderId': item.orderId},
          );
          return _fullOrder(item.orderId);
        }
      case Cmd.setItemStatus:
        {
          final item = await _item(pl['itemId'] as String);
          await _requireOpen(item.orderId);
          final st = pl['status'] as String;
          if (!['pending', 'cooking', 'ready', 'served', 'cancelled']
              .contains(st)) {
            throw StateError('invalid item status');
          }
          // enforce forward-only state machine:
          // pending → cooking → ready → served (cancelled is terminal from pending)
          const order = {'pending': 0, 'cooking': 1, 'ready': 2, 'served': 3};
          final cur = order[item.status];
          final nxt = order[st];
          if (cur != null && nxt != null && nxt < cur) {
            throw StateError('invalid status transition ${item.status} → $st');
          }
          if (st == 'cancelled' && item.status != 'pending') {
            throw StateError('can only cancel pending items');
          }
          await (db.update(db.orderItems)..where((t) => t.id.equals(item.id)))
              .write(OrderItemsCompanion(
            status: Value(st),
            sentAt:
                st == 'cooking' ? Value(DateTime.now()) : const Value.absent(),
            readyAt:
                st == 'ready' ? Value(DateTime.now()) : const Value.absent(),
          ));
          return _fullOrder(item.orderId);
        }
      case Cmd.applyDiscount:
        {
          final oid = pl['orderId'] as String;
          await _requireOpen(oid);
          final o = await (db.select(db.orders)..where((t) => t.id.equals(oid)))
              .getSingle();
          final u = await (db.select(db.users)
                ..where((t) => t.id.equals(userId)))
              .getSingle();
          final type = _discountType(pl['discountType']);
          final raw = pl['discount'];
          if (raw is! int || raw < 0) {
            throw StateError('invalid discount');
          }
          // 'percent' is expressed in basis points and converted to an amount
          // here so a client can never send a precomputed discount it chose.
          final disc = type == 'percent'
              ? (raw > 10000
                  ? throw StateError('invalid discount')
                  : (o.subtotal * raw) ~/ 10000)
              : raw;
          if (disc > o.subtotal) {
            throw StateError('invalid discount');
          }
          if (u.role != 'manager' && !u.canDiscount) {
            throw StateError('discount not allowed');
          }
          if (u.role == 'cashier') {
            final maxBp = await _settingInt('maxDiscountPctForCashier', 0);
            if (disc * 10000 > o.subtotal * maxBp) {
              throw StateError('discount exceeds cashier limit');
            }
          }
          await (db.update(db.orders)..where((t) => t.id.equals(oid))).write(
            OrdersCompanion(
              discount: Value(disc),
              discountType: Value(type),
              discountReason: Value(pl['reason'] as String?),
              discountApprovedBy: Value(userId),
            ),
          );
          await _recalc(oid);
          await _audit(
            action: 'discount',
            entityType: 'order',
            entityId: oid,
            userId: userId,
            userName: u.name,
            oldValues: {
              'discount': o.discount,
              'discountType': o.discountType,
              'discountReason': o.discountReason
            },
            newValues: {
              'discount': disc,
              'discountType': type,
              'discountReason': pl['reason']
            },
          );
          return _fullOrder(oid);
        }
      case Cmd.cancelOrder:
        {
          final oid = pl['orderId'] as String;
          final o = await (db.select(db.orders)..where((t) => t.id.equals(oid)))
              .getSingle();
          if (o.status == 'paid') {
            throw StateError('paid order cannot cancel, use refund');
          }
          if (o.status == 'cancelled') {
            throw StateError('order already cancelled');
          }
          await (db.update(db.orders)..where((t) => t.id.equals(oid))).write(
            OrdersCompanion(
              status: const Value('cancelled'),
              closedAt: Value(DateTime.now()),
              updatedAt: Value(DateTime.now()),
            ),
          );
          return _fullOrder(oid);
        }
      case Cmd.payOrder:
        {
          final oid = pl['orderId'] as String;
          final o = await (db.select(db.orders)..where((t) => t.id.equals(oid)))
              .getSingle();
          if (o.status != 'open') {
            throw StateError('order is ${o.status}, cannot pay');
          }
          if (pl['payments'] == null || pl['payments'] is! List) {
            throw StateError('payments required');
          }
          final pays = (pl['payments'] as List)
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          var paid = 0;
          for (final pay in pays) {
            final amt = pay['amount'];
            final method = pay['method'];
            if (amt is! int || amt <= 0) {
              throw StateError('invalid payment amount');
            }
            if (method is! String || method.trim().isEmpty) {
              throw StateError('invalid payment method');
            }
            paid += amt;
          }
          if (paid < o.total) {
            throw StateError('underpayment paid=$paid total=${o.total}');
          }
          final shiftId = await _resolveShift(pl['shiftId'], userId);
          // deduct ingredients from inventory based on recipes (BOM) BEFORE
          // recording payments — throws if insufficient stock, so nothing is committed
          await _deductIngredientsForOrder(oid);
          for (final pay in pays) {
            await db.into(db.payments).insert(PaymentsCompanion.insert(
                  id: (pay['id'] as String?) ?? const Uuid().v4(),
                  orderId: oid,
                  shiftId: shiftId,
                  method: pay['method'] as String,
                  amount: pay['amount'] as int,
                  cashierId: userId,
                  createdAt: DateTime.now(),
                ));
          }
          await (db.update(db.orders)..where((t) => t.id.equals(oid))).write(
            OrdersCompanion(
              status: const Value('paid'),
              closedAt: Value(DateTime.now()),
              updatedAt: Value(DateTime.now()),
            ),
          );
          final full = await _fullOrder(oid);
          full['change'] = paid - o.total;
          // dining table becomes available again after payment
          final tableId = o.tableId;
          if (tableId != null && tableId.isNotEmpty) {
            await (db.update(db.diningTables)
                  ..where((t) => t.id.equals(tableId)))
              .write(DiningTablesCompanion(
                status: const Value('available'),
              ));
          }
          return full;
        }
      case Cmd.setTableStatus:
        {
          final tid = pl['tableId'] as String;
          final st = pl['status'] as String?;
          if (st == null ||
              !['available', 'occupied', 'reserved', 'cleaning'].contains(st)) {
            throw StateError('invalid table status');
          }
          final exists = await (db.select(db.diningTables)
                ..where((t) => t.id.equals(tid)))
              .getSingleOrNull();
          if (exists == null) throw StateError('table not found');
          await (db.update(db.diningTables)..where((t) => t.id.equals(tid)))
              .write(DiningTablesCompanion(status: Value(st)));
          final t = await (db.select(db.diningTables)
                ..where((t) => t.id.equals(tid)))
              .getSingle();
          return {
            'id': t.id,
            'name': t.name,
            'status': t.status,
            'capacity': t.capacity,
          };
        }
      case Cmd.updateMenuItem:
        {
          final mid = pl['id'] as String;
          final exists = await (db.select(db.menuItems)
                ..where((t) => t.id.equals(mid)))
              .getSingleOrNull();
          if (exists == null) throw StateError('menu item not found');
          if (pl['price'] != null &&
              (pl['price'] is! int || (pl['price'] as int) < 0)) {
            throw StateError('invalid price');
          }
          await (db.update(db.menuItems)..where((t) => t.id.equals(mid))).write(
            MenuItemsCompanion(
              name: pl['name'] == null
                  ? const Value.absent()
                  : Value(pl['name'] as String),
              price: pl['price'] == null
                  ? const Value.absent()
                  : Value(pl['price'] as int),
              isAvailable: pl['isAvailable'] == null
                  ? const Value.absent()
                  : Value(pl['isAvailable'] as bool),
            ),
          );
          final mi = await (db.select(db.menuItems)
                ..where((t) => t.id.equals(mid)))
              .getSingle();
          final au = await (db.select(db.users)
                ..where((t) => t.id.equals(userId)))
              .getSingleOrNull();
          await _audit(
            action: 'price_change',
            entityType: 'menu_item',
            entityId: mid,
            userId: userId,
            userName: au?.name,
            oldValues: {
              'name': exists.name,
              'price': exists.price,
              'isAvailable': exists.isAvailable,
              'taxRate': exists.taxRate
            },
            newValues: {
              'name': pl['name'] ?? exists.name,
              'price': pl['price'] ?? exists.price,
              'isAvailable': pl['isAvailable'] ?? exists.isAvailable,
              'taxRate': pl['taxRate'] ?? exists.taxRate
            },
          );
          return {
            'id': mi.id,
            'name': mi.name,
            'price': mi.price,
            'taxRateBp': mi.taxRate,
            'isAvailable': mi.isAvailable,
          };
        }
      case Cmd.openShift:
        {
          final existing = await (db.select(db.shifts)
                ..where(
                    (t) => t.cashierId.equals(userId) & t.closedAt.isNull()))
              .get();
          if (existing.isNotEmpty) {
            throw StateError('cashier already has open shift');
          }
          final openingCash = (pl['openingCash'] as int?) ?? 0;
          if (openingCash < 0) throw StateError('invalid opening cash');
          final id = pl['id'] as String? ?? const Uuid().v4();
          await db.into(db.shifts).insert(ShiftsCompanion.insert(
                id: id,
                cashierId: userId,
                openedAt: DateTime.now(),
                openingCash: openingCash,
              ));
          return _shiftJson(id);
        }
      case Cmd.closeShift:
        {
          final id = pl['shiftId'] as String;
          final sh = await (db.select(db.shifts)..where((t) => t.id.equals(id)))
              .getSingle();
          if (sh.closedAt != null) throw StateError('shift already closed');
          final u = await (db.select(db.users)
                ..where((t) => t.id.equals(userId)))
              .getSingle();
          if (sh.cashierId != userId && u.role != 'manager') {
            throw StateError('cannot close another cashier shift');
          }
          final actual = pl['actualCash'];
          if (actual is! int || actual < 0) {
            throw StateError('invalid actual cash');
          }
          final pays = await (db.select(db.payments)
                ..where((t) => t.shiftId.equals(id)))
              .get();
          final refs = await (db.select(db.refunds)
                ..where((t) => t.shiftId.equals(id)))
              .get();
          final exps = await (db.select(db.expenses)
                ..where((t) => t.shiftId.equals(id)))
              .get();
          final drops = await (db.select(db.cashDrops)
                ..where((t) => t.shiftId.equals(id)))
              .get();
          int sum(Iterable<dynamic> xs, String m) => xs
              .where((x) => x.method == m)
              .fold<int>(0, (a, x) => a + (x.amount as int));
          // Subtract cash change returned to customers (receipts keep tendered amount)
          var cashChangeGiven = 0;
          final orderIds = pays.map((p) => p.orderId).toSet();
          for (final oid in orderIds) {
            final ord = await (db.select(db.orders)
                  ..where((t) => t.id.equals(oid)))
                .getSingleOrNull();
            if (ord == null) continue;
            final ordPays = await (db.select(db.payments)
                  ..where((t) => t.orderId.equals(oid)))
                .get();
            final ordPaid = ordPays.fold(0, (a, x) => a + x.amount);
            if (ordPaid > ord.total) {
              final change = ordPaid - ord.total;
              final shiftCash = pays
                  .where((x) => x.orderId == oid && x.method == 'cash')
                  .fold(0, (a, x) => a + x.amount);
              cashChangeGiven += change < shiftCash ? change : shiftCash;
            }
          }
          final expected = sh.openingCash +
              sum(pays, 'cash') -
              cashChangeGiven -
              sum(refs, 'cash') -
              exps.fold(0, (a, x) => a + x.amount) -
              drops
                  .where((d) => d.type == 'drop')
                  .fold(0, (a, d) => a + d.amount) +
              drops
                  .where((d) => d.type == 'pickup')
                  .fold(0, (a, d) => a + d.amount);
          final expectedInt = expected.toInt();
          await (db.update(db.shifts)..where((t) => t.id.equals(id))).write(
            ShiftsCompanion(
              closedAt: Value(DateTime.now()),
              expectedCash: Value(expectedInt),
              actualCash: Value(actual),
              difference: Value(actual - expectedInt),
            ),
          );
          final au = await (db.select(db.users)
                ..where((t) => t.id.equals(userId)))
              .getSingleOrNull();
          await _audit(
            action: 'close_shift',
            entityType: 'shift',
            entityId: id,
            userId: userId,
            userName: au?.name,
            oldValues: {
              'openingCash': sh.openingCash,
              'closedAt': sh.closedAt?.toIso8601String()
            },
            newValues: {
              'expectedCash': expectedInt,
              'actualCash': actual,
              'difference': actual - expectedInt
            },
          );
          return _shiftJson(id);
        }
      case Cmd.createCategory:
        {
          final id = pl['id'] as String? ?? const Uuid().v4();
          final name = pl['name'] as String?;
          if (name == null || name.trim().isEmpty) {
            throw StateError('category name required');
          }
          final sort = (pl['sortOrder'] as int?) ?? 0;
          await db.into(db.categories).insert(CategoriesCompanion.insert(
                id: id,
                name: name.trim(),
                sortOrder: Value(sort),
                printerId: Value(pl['printerId'] as String?),
              ));
          return {
            'id': id,
            'name': name.trim(),
            'sortOrder': sort,
            'printerId': pl['printerId'],
          };
        }
      case Cmd.updateCategory:
        {
          final id = pl['id'] as String;
          final exists = await (db.select(db.categories)
                ..where((t) => t.id.equals(id)))
              .getSingleOrNull();
          if (exists == null) throw StateError('category not found');
          await (db.update(db.categories)..where((t) => t.id.equals(id))).write(
            CategoriesCompanion(
              name: pl['name'] == null
                  ? const Value.absent()
                  : Value(pl['name'] as String),
              sortOrder: pl['sortOrder'] == null
                  ? const Value.absent()
                  : Value(pl['sortOrder'] as int),
              printerId: pl['printerId'] == null
                  ? const Value.absent()
                  : Value(pl['printerId'] as String?),
            ),
          );
          final c = await (db.select(db.categories)
                ..where((t) => t.id.equals(id)))
              .getSingle();
          return {
            'id': c.id,
            'name': c.name,
            'sortOrder': c.sortOrder,
            'printerId': c.printerId,
          };
        }
      case Cmd.createMenuItem:
        {
          final id = pl['id'] as String? ?? const Uuid().v4();
          final categoryId = pl['categoryId'] as String?;
          final name = pl['name'] as String?;
          final price = pl['price'];
          if (categoryId == null || name == null || name.trim().isEmpty) {
            throw StateError('category and name required');
          }
          if (price is! int || price < 0) throw StateError('invalid price');
          final cat = await (db.select(db.categories)
                ..where((t) => t.id.equals(categoryId)))
              .getSingleOrNull();
          if (cat == null) throw StateError('category not found');
          final tax = (pl['taxRate'] as int?) ?? 1400;
          if (tax < 0 || tax > 10000) throw StateError('invalid tax rate');
          await db.into(db.menuItems).insert(MenuItemsCompanion.insert(
                id: id,
                categoryId: categoryId,
                name: name.trim(),
                price: price,
                cost: Value((pl['cost'] as int?) ?? 0),
                taxRate: Value(tax),
                isAvailable: Value((pl['isAvailable'] as bool?) ?? true),
              ));
          return {
            'id': id,
            'name': name.trim(),
            'price': price,
            'categoryId': categoryId,
            'taxRate': tax,
            'isAvailable': pl['isAvailable'] ?? true,
          };
        }
      case Cmd.createTable:
        {
          final id = pl['id'] as String? ?? const Uuid().v4();
          final name = pl['name'] as String?;
          if (name == null || name.trim().isEmpty) {
            throw StateError('table name required');
          }
          final capacity = (pl['capacity'] as int?) ?? 4;
          if (capacity < 1) throw StateError('invalid capacity');
          final status = (pl['status'] as String?) ?? 'available';
          if (!['available', 'occupied', 'reserved', 'cleaning']
              .contains(status)) {
            throw StateError('invalid table status');
          }
          await db.into(db.diningTables).insert(DiningTablesCompanion.insert(
                id: id,
                name: name.trim(),
                area: Value(pl['area'] as String?),
                capacity: Value(capacity),
                status: Value(status),
              ));
          return {
            'id': id,
            'name': name.trim(),
            'area': pl['area'],
            'capacity': capacity,
            'status': status,
          };
        }
      case Cmd.updateTable:
        {
          final id = pl['id'] as String;
          final exists = await (db.select(db.diningTables)
                ..where((t) => t.id.equals(id)))
              .getSingleOrNull();
          if (exists == null) throw StateError('table not found');
          await (db.update(db.diningTables)..where((t) => t.id.equals(id)))
              .write(DiningTablesCompanion(
            name: pl['name'] == null
                ? const Value.absent()
                : Value(pl['name'] as String),
            area: pl['area'] == null
                ? const Value.absent()
                : Value(pl['area'] as String?),
            capacity: pl['capacity'] == null
                ? const Value.absent()
                : Value(pl['capacity'] as int),
          ));
          final t = await (db.select(db.diningTables)
                ..where((t) => t.id.equals(id)))
              .getSingle();
          return {
            'id': t.id,
            'name': t.name,
            'area': t.area,
            'capacity': t.capacity,
            'status': t.status,
          };
        }
      case Cmd.upsertPrinter:
        {
          final id = pl['id'] as String? ?? const Uuid().v4();
          final name = pl['name'] as String?;
          final type = pl['type'] as String?;
          if (name == null || name.trim().isEmpty) {
            throw StateError('printer name required');
          }
          if (type == null || !['network', 'usb', 'bluetooth'].contains(type)) {
            throw StateError('invalid printer type');
          }
          final companion = PrintersCompanion(
            name: Value(name.trim()),
            type: Value(type),
            address: pl['address'] == null
                ? const Value.absent()
                : Value(pl['address'] as String?),
            ownerDeviceId: pl['ownerDeviceId'] == null
                ? const Value.absent()
                : Value(pl['ownerDeviceId'] as String),
            isActive: pl['isActive'] == null
                ? const Value.absent()
                : Value(pl['isActive'] as bool),
          );
          final exists = await (db.select(db.printers)
                ..where((t) => t.id.equals(id)))
              .getSingleOrNull();
          if (exists == null) {
            await db.into(db.printers).insert(PrintersCompanion.insert(
                  id: id,
                  name: name.trim(),
                  type: type,
                  address: Value(pl['address'] as String?),
                  ownerDeviceId: (pl['ownerDeviceId'] as String?) ?? 'host',
                  isActive: Value((pl['isActive'] as bool?) ?? true),
                ));
          } else {
            await (db.update(db.printers)..where((t) => t.id.equals(id)))
                .write(companion);
          }
          final p = await (db.select(db.printers)
                ..where((t) => t.id.equals(id)))
              .getSingle();
          return {
            'id': p.id,
            'name': p.name,
            'type': p.type,
            'address': p.address,
            'isActive': p.isActive,
          };
        }
      case Cmd.updateSettings:
        {
          final entries = pl['entries'];
          if (entries is! List || entries.isEmpty) {
            throw StateError('settings entries required');
          }
          final written = <String>[];
          for (final raw in entries) {
            final e = Map<String, dynamic>.from(raw as Map);
            final key = e['key'] as String?;
            final valueJson = e['valueJson'] as String?;
            if (key == null || key.trim().isEmpty || valueJson == null) {
              throw StateError('invalid setting entry');
            }
            jsonDecode(valueJson); // validate JSON
            await db.into(db.settings).insert(
                  SettingsCompanion.insert(
                    key: key.trim(),
                    valueJson: valueJson,
                    updatedAt: DateTime.now(),
                    updatedBy: Value(userId),
                  ),
                  mode: InsertMode.insertOrReplace,
                );
            written.add(key.trim());
          }
          final au = await (db.select(db.users)
                ..where((t) => t.id.equals(userId)))
              .getSingleOrNull();
          await _audit(
            action: 'settings_update',
            entityType: 'setting',
            entityId: null,
            userId: userId,
            userName: au?.name,
            oldValues: null,
            newValues: {'keys': written},
          );
          return {'id': 'settings', 'keys': written};
        }
      case Cmd.moveTable:
        {
          final oid = pl['orderId'] as String?;
          final fromTableId = pl['fromTableId'] as String?;
          final toTableId = pl['toTableId'] as String?;
          if (oid == null || toTableId == null || toTableId.isEmpty) {
            throw StateError('orderId and toTableId required');
          }
          await _requireOpen(oid);
          final toTable = await (db.select(db.diningTables)
                ..where((t) => t.id.equals(toTableId)))
              .getSingleOrNull();
          if (toTable == null) throw StateError('target table not found');
          if (fromTableId != null && fromTableId.isNotEmpty) {
            await (db.update(db.diningTables)
                  ..where((t) => t.id.equals(fromTableId)))
                .write(DiningTablesCompanion(status: Value('available')));
          }
          await (db.update(db.diningTables)
                ..where((t) => t.id.equals(toTableId)))
              .write(DiningTablesCompanion(status: Value('occupied')));
          await (db.update(db.orders)..where((t) => t.id.equals(oid))).write(
            OrdersCompanion(
              tableId: Value(toTableId),
              updatedAt: Value(DateTime.now()),
            ),
          );
          await _audit(
            action: 'move_table',
            entityType: 'order',
            entityId: oid,
            userId: userId,
            userName: (await (db.select(db.users)
                      ..where((t) => t.id.equals(userId)))
                    .getSingleOrNull())
                ?.name,
            oldValues: {'tableId': fromTableId},
            newValues: {'tableId': toTableId},
          );
          return await _fullOrder(oid);
        }
      case Cmd.mergeTables:
        {
          final tableIds =
              (pl['tableIds'] as List?)?.map((e) => e as String).toList() ??
                  const <String>[];
          if (tableIds.length < 2) {
            throw StateError('need at least 2 tables to merge');
          }
          final primaryTableId = tableIds.first;
          final primaryTable = await (db.select(db.diningTables)
                ..where((t) => t.id.equals(primaryTableId)))
              .getSingleOrNull();
          if (primaryTable == null) throw StateError('primary table not found');
          // collect all open orders on the other tables
          final mergedOrderIds = <String>[];
          for (final tid in tableIds.skip(1)) {
            final openOrders = await (db.select(db.orders)
                  ..where(
                      (t) => t.tableId.equals(tid) & t.status.equals('open')))
                .get();
            for (final ord in openOrders) {
              await (db.update(db.orders)..where((t) => t.id.equals(ord.id)))
                  .write(
                OrdersCompanion(
                  tableId: Value(primaryTableId),
                  updatedAt: Value(DateTime.now()),
                ),
              );
              mergedOrderIds.add(ord.id);
            }
            await (db.update(db.diningTables)..where((t) => t.id.equals(tid)))
                .write(DiningTablesCompanion(status: Value('available')));
          }
          await (db.update(db.diningTables)
                ..where((t) => t.id.equals(primaryTableId)))
              .write(DiningTablesCompanion(status: Value('occupied')));
          await _audit(
            action: 'merge_tables',
            entityType: 'table',
            entityId: primaryTableId,
            userId: userId,
            userName: (await (db.select(db.users)
                      ..where((t) => t.id.equals(userId)))
                    .getSingleOrNull())
                ?.name,
            oldValues: {'tableIds': tableIds},
            newValues: {
              'primaryTableId': primaryTableId,
              'mergedOrderIds': mergedOrderIds
            },
          );
          return {
            'id': primaryTableId,
            'mergedOrderIds': mergedOrderIds,
          };
        }
      case Cmd.splitOrder:
        {
          final oid = pl['orderId'] as String?;
          final newTableId = pl['newTableId'] as String?;
          final itemIds =
              (pl['itemIds'] as List?)?.map((e) => e as String).toList() ??
                  const <String>[];
          if (oid == null || itemIds.isEmpty) {
            throw StateError('orderId and itemIds required');
          }
          await _requireOpen(oid);
          final o = await (db.select(db.orders)..where((t) => t.id.equals(oid)))
              .getSingle();
          final newOrderId = const Uuid().v4();
          final now = DateTime.now();
          await db.into(db.orders).insert(OrdersCompanion.insert(
                id: newOrderId,
                orderNo: await _nextOrderNo(),
                orderType: Value(o.orderType),
                tableId: Value(newTableId ?? o.tableId),
                customerLabel: Value(o.customerLabel),
                waiterId: Value(o.waiterId),
                cashierId: Value(o.cashierId),
                status: 'open',
                createdAt: now,
                updatedAt: now,
              ));
          // move selected items to the new order
          for (final iid in itemIds) {
            final it = await _item(iid);
            if (it.orderId != oid) continue;
            await (db.update(db.orderItems)..where((t) => t.id.equals(iid)))
                .write(
              OrderItemsCompanion(orderId: Value(newOrderId)),
            );
          }
          await _recalc(oid);
          await _recalc(newOrderId);
          if (newTableId != null && newTableId.isNotEmpty) {
            await (db.update(db.diningTables)
                  ..where((t) => t.id.equals(newTableId)))
                .write(DiningTablesCompanion(status: Value('occupied')));
          }
          await _audit(
            action: 'split_order',
            entityType: 'order',
            entityId: oid,
            userId: userId,
            userName: (await (db.select(db.users)
                      ..where((t) => t.id.equals(userId)))
                    .getSingleOrNull())
                ?.name,
            oldValues: {
              'orderId': oid,
              'itemCount': (await (db.select(db.orderItems)
                        ..where((t) => t.orderId.equals(oid)))
                      .get())
                  .length
            },
            newValues: {
              'newOrderId': newOrderId,
              'movedItemIds': itemIds,
              'newTableId': newTableId
            },
          );
          return {
            'id': newOrderId,
            'orderNo': (await (db.select(db.orders)
                      ..where((t) => t.id.equals(newOrderId)))
                    .getSingle())
                .orderNo,
            'movedItemIds': itemIds,
          };
        }
      case Cmd.createExpense:
        {
          final amount = pl['amount'];
          if (amount is! int || amount <= 0) {
            throw StateError('invalid expense amount');
          }
          final category = pl['category'] as String?;
          if (category == null || category.trim().isEmpty) {
            throw StateError('expense category required');
          }
          final shiftId = await _resolveExpenseShift(pl['shiftId'], userId);
          final id = pl['id'] as String? ?? const Uuid().v4();
          await db.into(db.expenses).insert(ExpensesCompanion.insert(
                id: id,
                shiftId: shiftId,
                category: category.trim(),
                amount: amount,
                description: (pl['description'] as String?) ?? '',
                recordedBy: userId,
                createdAt: DateTime.now(),
              ));
          final e = await (db.select(db.expenses)
                ..where((t) => t.id.equals(id)))
              .getSingle();
          return {
            'id': e.id,
            'shiftId': e.shiftId,
            'category': e.category,
            'amount': e.amount,
            'status': e.status,
          };
        }
      case Cmd.approveExpense:
        {
          final id = pl['id'] as String;
          final e = await (db.select(db.expenses)
                ..where((t) => t.id.equals(id)))
              .getSingleOrNull();
          if (e == null) throw StateError('expense not found');
          if (e.status == 'approved') {
            throw StateError('expense already approved');
          }
          await (db.update(db.expenses)..where((t) => t.id.equals(id))).write(
            ExpensesCompanion(
              status: const Value('approved'),
              approvedBy: Value(userId),
            ),
          );
          final updated = await (db.select(db.expenses)
                ..where((t) => t.id.equals(id)))
              .getSingle();
          return {
            'id': updated.id,
            'status': updated.status,
            'approvedBy': updated.approvedBy,
          };
        }
      case Cmd.createRefund:
        {
          final orderId = pl['orderId'] as String;
          final paymentId = pl['paymentId'] as String;
          final amount = pl['amount'];
          final reason = pl['reason'] as String?;
          if (amount is! int || amount <= 0) {
            throw StateError('invalid refund amount');
          }
          if (reason == null || reason.trim().isEmpty) {
            throw StateError('refund reason required');
          }
          final order = await (db.select(db.orders)
                ..where((t) => t.id.equals(orderId)))
              .getSingleOrNull();
          if (order == null || order.status != 'paid') {
            throw StateError('order is not paid');
          }
          final pay = await (db.select(db.payments)
                ..where((t) => t.id.equals(paymentId)))
              .getSingleOrNull();
          if (pay == null || pay.orderId != orderId) {
            throw StateError('payment not found for order');
          }
          final refunded = await (db.select(db.refunds)
                ..where((t) => t.paymentId.equals(paymentId)))
              .get();
          final already = refunded.fold<int>(0, (a, r) => a + r.amount);
          if (amount > pay.amount - already) {
            throw StateError('refund exceeds remaining payment amount');
          }
          final shiftId = await _resolveExpenseShift(pl['shiftId'], userId);
          final id = pl['id'] as String? ?? const Uuid().v4();
          await db.into(db.refunds).insert(RefundsCompanion.insert(
                id: id,
                orderId: orderId,
                paymentId: paymentId,
                amount: amount,
                method: pay.method,
                reason: reason.trim(),
                approvedBy: userId,
                shiftId: shiftId,
                createdAt: DateTime.now(),
              ));
          final au = await (db.select(db.users)
                ..where((t) => t.id.equals(userId)))
              .getSingleOrNull();
          await _audit(
            action: 'refund',
            entityType: 'order',
            entityId: orderId,
            userId: userId,
            userName: au?.name,
            oldValues: null,
            newValues: {
              'paymentId': paymentId,
              'amount': amount,
              'method': pay.method,
              'reason': reason.trim(),
              'shiftId': shiftId
            },
          );
          return {
            'id': id,
            'orderId': orderId,
            'paymentId': paymentId,
            'amount': amount,
            'method': pay.method,
            'reason': reason.trim(),
          };
        }
      case Cmd.lookupBarcode:
        {
          final barcode = pl['barcode'] as String?;
          if (barcode == null || barcode.trim().isEmpty) {
            throw StateError('barcode required');
          }
          final mi = await (db.select(db.menuItems)
                ..where((t) => t.barcode.equals(barcode.trim())))
              .getSingleOrNull();
          if (mi == null) throw StateError('item not found for barcode');
          return {
            'id': mi.id,
            'name': mi.name,
            'price': mi.price,
            'categoryId': mi.categoryId,
            'barcode': mi.barcode,
            'isAvailable': mi.isAvailable,
            'taxRate': mi.taxRate,
            'cost': mi.cost,
          };
        }
      case Cmd.scanAddItem:
        {
          final barcode = pl['barcode'] as String?;
          if (barcode == null || barcode.trim().isEmpty) {
            throw StateError('barcode required');
          }
          final qty = (pl['qty'] as int?) ?? 1;
          if (qty <= 0) throw StateError('invalid qty');
          final mi = await (db.select(db.menuItems)
                ..where((t) => t.barcode.equals(barcode.trim())))
              .getSingleOrNull();
          if (mi == null) throw StateError('item not found for barcode');
          if (!mi.isAvailable) throw StateError('item not available');
          final orderId = pl['orderId'] as String?;
          if (orderId == null || orderId.isEmpty) {
            throw StateError('orderId required');
          }
          await _requireOpen(orderId);
          final costSnapshot = mi.cost;
          final itemId = const Uuid().v4();
          await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
                id: itemId,
                orderId: orderId,
                menuItemId: mi.id,
                nameSnapshot: mi.name,
                priceSnapshot: mi.price,
                taxRateSnapshot: mi.taxRate,
                qty: qty,
                costSnapshot: Value(costSnapshot),
              ));
          await _recalc(orderId);
          await _audit(
            action: 'scan_add_item',
            entityType: 'order',
            entityId: orderId,
            userId: userId,
            userName: (await (db.select(db.users)
                      ..where((t) => t.id.equals(userId)))
                    .getSingleOrNull())
                ?.name,
            oldValues: null,
            newValues: {
              'barcode': barcode.trim(),
              'menuItemId': mi.id,
              'qty': qty
            },
          );
          return await _fullOrder(orderId);
        }
      case Cmd.stockIn:
        {
          final ingredientId = pl['ingredientId'] as String?;
          if (ingredientId == null || ingredientId.isEmpty) {
            throw StateError('ingredientId required');
          }
          final delta = pl['delta'];
          if (delta is! int || delta <= 0) {
            throw StateError('invalid stock delta');
          }
          final reason = pl['reason'] as String? ?? 'stock_in';
          final ing = await (db.select(db.ingredients)
                ..where((t) => t.id.equals(ingredientId)))
              .getSingleOrNull();
          if (ing == null) throw StateError('ingredient not found');
          await (db.update(db.ingredients)
                ..where((t) => t.id.equals(ingredientId)))
              .write(IngredientsCompanion(
            currentStock: Value(ing.currentStock + delta),
            updatedAt: Value(DateTime.now()),
          ));
          await _audit(
            action: 'stock_in',
            entityType: 'ingredient',
            entityId: ingredientId,
            userId: userId,
            userName: (await (db.select(db.users)
                      ..where((t) => t.id.equals(userId)))
                    .getSingleOrNull())
                ?.name,
            oldValues: {'currentStock': ing.currentStock},
            newValues: {
              'currentStock': ing.currentStock + delta,
              'reason': reason
            },
          );
          return {
            'id': ingredientId,
            'currentStock': ing.currentStock + delta,
            'action': 'stock_in',
          };
        }
      case Cmd.stockOut:
        {
          final ingredientId = pl['ingredientId'] as String?;
          if (ingredientId == null || ingredientId.isEmpty) {
            throw StateError('ingredientId required');
          }
          final delta = pl['delta'];
          if (delta is! int || delta <= 0) {
            throw StateError('invalid stock delta');
          }
          final reason = pl['reason'] as String? ?? 'stock_out';
          final ing = await (db.select(db.ingredients)
                ..where((t) => t.id.equals(ingredientId)))
              .getSingleOrNull();
          if (ing == null) throw StateError('ingredient not found');
          final newStock =
              (ing.currentStock - delta) < 0 ? 0 : (ing.currentStock - delta);
          await (db.update(db.ingredients)
                ..where((t) => t.id.equals(ingredientId)))
              .write(IngredientsCompanion(
            currentStock: Value(newStock),
            updatedAt: Value(DateTime.now()),
          ));
          await _audit(
            action: 'stock_out',
            entityType: 'ingredient',
            entityId: ingredientId,
            userId: userId,
            userName: (await (db.select(db.users)
                      ..where((t) => t.id.equals(userId)))
                    .getSingleOrNull())
                ?.name,
            oldValues: {'currentStock': ing.currentStock},
            newValues: {'currentStock': newStock, 'reason': reason},
          );
          return {
            'id': ingredientId,
            'currentStock': newStock,
            'action': 'stock_out',
          };
        }
      case Cmd.openDrawer:
        {
          // no-op command; just signals the cash drawer to open via event
          await _audit(
            action: 'open_drawer',
            entityType: 'cash_drawer',
            entityId: null,
            userId: userId,
            userName: (await (db.select(db.users)
                      ..where((t) => t.id.equals(userId)))
                    .getSingleOrNull())
                ?.name,
            oldValues: null,
            newValues: {'openedAt': DateTime.now().toIso8601String()},
          );
          return {'opened': true};
        }
      case Cmd.devicePairApprove:
        {
          final did = pl['deviceId'] as String;
          // The token is always server-generated; clients cannot choose it.
          await approveDevice(
            did,
            const Uuid().v4(),
            pairingCode: pl['pairingCode'] as String?,
          );
          final d = await (db.select(db.devices)
                ..where((t) => t.id.equals(did)))
              .getSingle();
          return {
            'id': d.id,
            'name': d.name,
            'role': d.role,
            'status': d.status,
          };
        }
      case Cmd.deviceRevoke:
        {
          final did = pl['deviceId'] as String;
          await revokeDevice(did);
          return {'id': did, 'status': 'revoked'};
        }
      // Cmd.refund (legacy) removed — use Cmd.createRefund which validates
      // paymentId and prevents over-refunding.
      default:
        throw StateError('unknown command $type');
    }
  }

  String? _discountType(dynamic v) {
    if (v == null) return null;
    if (!['percent', 'fixed', 'complimentary'].contains(v)) {
      throw StateError('invalid discountType');
    }
    return v as String;
  }

  Future<void> _requireOpen(String oid) async {
    final o = await (db.select(db.orders)..where((t) => t.id.equals(oid)))
        .getSingle();
    if (o.status != 'open') {
      throw StateError('order is ${o.status}, cannot modify');
    }
  }

  Future<String> _resolveShift(dynamic shiftId, String userId) async {
    if (shiftId is String && shiftId.isNotEmpty) {
      final sh = await (db.select(db.shifts)
            ..where((t) => t.id.equals(shiftId)))
          .getSingleOrNull();
      if (sh == null || sh.closedAt != null) {
        throw StateError('no open shift');
      }
      return sh.id;
    }
    final open = await (db.select(db.shifts)
          ..where((t) => t.cashierId.equals(userId) & t.closedAt.isNull()))
        .get();
    if (open.isEmpty) throw StateError('no open shift for cashier');
    return open.first.id;
  }

  /// Expenses/refunds may be recorded by a manager/accountant who has no open
  /// cashier shift, so fall back to any currently open shift.
  Future<String> _resolveExpenseShift(dynamic shiftId, String userId) async {
    if (shiftId is String && shiftId.isNotEmpty) {
      final sh = await (db.select(db.shifts)
            ..where((t) => t.id.equals(shiftId)))
          .getSingleOrNull();
      if (sh == null) throw StateError('shift not found');
      return sh.id;
    }
    final own = await (db.select(db.shifts)
          ..where((t) => t.cashierId.equals(userId) & t.closedAt.isNull()))
        .get();
    if (own.isNotEmpty) return own.first.id;
    final any = await (db.select(db.shifts)
          ..where((t) => t.closedAt.isNull())
          ..limit(1))
        .get();
    if (any.isNotEmpty) return any.first.id;
    throw StateError('no open shift');
  }

  Future<void> _audit({
    required String action,
    required String entityType,
    String? entityId,
    required String userId,
    String? userName,
    Map<String, dynamic>? oldValues,
    Map<String, dynamic>? newValues,
  }) async {
    await db.into(db.auditLogs).insert(AuditLogsCompanion.insert(
          id: const Uuid().v4(),
          action: action,
          entityType: entityType,
          entityId: Value(entityId),
          userId: userId,
          userName: Value(userName),
          oldValues: oldValues == null
              ? const Value.absent()
              : Value(jsonEncode(oldValues)),
          newValues: newValues == null
              ? const Value.absent()
              : Value(jsonEncode(newValues)),
          createdAt: DateTime.now(),
        ));
  }

  Future<OrderItem> _item(String id) =>
      (db.select(db.orderItems)..where((t) => t.id.equals(id))).getSingle();

  Future<List<Map<String, dynamic>>> _insertItems(
    String oid,
    List<dynamic> rawItems,
  ) async {
    final inserted = <Map<String, dynamic>>[];
    for (final raw in rawItems) {
      final it = Map<String, dynamic>.from(raw as Map);
      final qty = it['qty'];
      if (qty is! int || qty <= 0) throw StateError('invalid qty');
      final mi = await (db.select(db.menuItems)
            ..where((t) => t.id.equals(it['menuItemId'] as String)))
          .getSingle();
      final itemId = (it['id'] as String?) ?? const Uuid().v4();
      final costSnapshot = Value((it['costSnapshot'] as int?) ?? 0);
      await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
            id: itemId,
            orderId: oid,
            menuItemId: mi.id,
            nameSnapshot: mi.name,
            priceSnapshot: mi.price,
            taxRateSnapshot: mi.taxRate,
            qty: qty,
            costSnapshot: costSnapshot,
            notes: Value(it['notes'] as String?),
          ));
      // insert selected modifiers with their price adjustment at time of order
      final mods = (it['modifiers'] as List?) ?? const [];
      for (final m in mods) {
        final mo = Map<String, dynamic>.from(m as Map);
        final optId = mo['modifierOptionId'] as String?;
        if (optId == null || optId.isEmpty) continue;
        final opt = await (db.select(db.modifierOptions)
              ..where((t) => t.id.equals(optId)))
            .getSingleOrNull();
        if (opt == null || !opt.isActive) {
          throw StateError('invalid modifier option');
        }
        final linked = await (db.select(db.menuItemModifierGroups)
              ..where((t) => t.menuItemId.equals(mi.id) &
                  t.modifierGroupId.equals(opt.groupId)))
            .getSingleOrNull();
        if (linked == null) {
          throw StateError('modifier option not allowed for item');
        }
        // Price always comes from the database; the client-supplied value is
        // ignored so it cannot reduce the order total.
        await db
            .into(db.orderItemModifiers)
            .insert(OrderItemModifiersCompanion.insert(
              id: const Uuid().v4(),
              orderItemId: itemId,
              modifierOptionId: optId,
              priceAdjustment: Value(opt.priceAdjustment),
            ));
      }
      inserted.add({'id': itemId, 'menuItemId': mi.id});
    }
    return inserted;
  }

  Future<String> _nextOrderNo() async {
    final now = DateTime.now();
    final prefix =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    final rows = await (db.select(db.orders)
          ..where((t) => t.orderNo.like('$prefix-%')))
        .get();
    var maxSeq = 0;
    for (final r in rows) {
      final n = int.tryParse(r.orderNo.split('-').last) ?? 0;
      if (n > maxSeq) maxSeq = n;
    }
    return db.nextOrderNo(maxSeq + 1);
  }

  Future<Map<String, dynamic>> _shiftJson(String id) async {
    final sh =
        await (db.select(db.shifts)..where((t) => t.id.equals(id))).getSingle();
    return {
      'id': sh.id,
      'cashierId': sh.cashierId,
      'openingCash': sh.openingCash,
      'expectedCash': sh.expectedCash,
      'actualCash': sh.actualCash,
      'difference': sh.difference,
      'openedAt': sh.openedAt.toIso8601String(),
      'closedAt': sh.closedAt?.toIso8601String(),
    };
  }

  Future<void> _enqueuePrints(String type, Map<String, dynamic> result) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final printers = await (db.select(db.printers)
              ..where((t) => t.isActive.equals(true)))
            .get();
        if (printers.isEmpty || result['id'] == null) return;
        final ps = PrintService(
          db,
          onFailed: (jobId, err) => broadcast(jsonEncode({
            'kind': 'event',
            'type': Evt.printerAlert,
            'payload': {'jobId': jobId, 'error': err},
          })),
        );
        if (type == Cmd.payOrder) {
          final cpRow = await (db.select(db.settings)
                ..where((t) => t.key.equals('cashierPrinterId')))
              .getSingleOrNull();
          final cpId = cpRow == null
              ? printers.first.id
              : jsonDecode(cpRow.valueJson) as String;
          await ps.enqueueReceipt(result['id'] as String, cpId);
        }
        if (type == Cmd.createOrder || type == Cmd.addItems) {
          final byPrinter = <String, List<String>>{};
          final kpRow = await (db.select(db.settings)
                ..where((t) => t.key.equals('kitchenPrinterId')))
              .getSingleOrNull();
          final kpId = kpRow == null
              ? printers.last.id
              : jsonDecode(kpRow.valueJson) as String;
          for (final raw in (result['insertedItems'] as List?) ?? const []) {
            final it = Map<String, dynamic>.from(raw as Map);
            final mi = await (db.select(db.menuItems)
                  ..where((t) => t.id.equals(it['menuItemId'] as String)))
                .getSingle();
            final cat = await (db.select(db.categories)
                  ..where((t) => t.id.equals(mi.categoryId)))
                .getSingleOrNull();
            byPrinter
                .putIfAbsent(cat?.printerId ?? kpId, () => [])
                .add(it['id'] as String);
          }
          for (final e in byPrinter.entries) {
            await ps.enqueueKitchen(
              result['id'] as String,
              e.key,
              itemIds: e.value,
            );
          }
        }
        return;
      } catch (e) {
        log('print enqueue attempt $attempt failed', error: e);
        if (attempt == 2) {
          broadcast(jsonEncode({
            'kind': 'event',
            'type': Evt.printerAlert,
            'payload': {'error': '$e'},
          }));
        }
      }
    }
  }

  Future<Map<String, dynamic>> handleLocalCommand(
    Map<String, dynamic> m,
  ) async {
    final userId = m['userId'] as String?;
    final type = m['type'] as String?;
    if (userId == null || type == null) {
      throw StateError('bad_request');
    }
    if (!await _permitted(userId, type)) throw StateError('forbidden');
    // local host commands are bound to deviceId 'host'
    if (!await _deviceBound('host', userId)) {
      throw StateError('device_bound_user_mismatch');
    }
    final payload = m['payload'] is Map
        ? Map<String, dynamic>.from(m['payload'] as Map)
        : <String, dynamic>{};
    final requestId = m['requestId'] as String? ?? const Uuid().v4();
    final prev = await (db.select(db.processedRequests)
          ..where((t) => t.requestId.equals(requestId)))
        .getSingleOrNull();
    if (prev != null) {
      return jsonDecode(prev.resultJson) as Map<String, dynamic>;
    }
    int? evId;
    late Map<String, dynamic> entity;
    var duplicate = false;
    await db.transaction(() async {
      final existing = await (db.select(db.processedRequests)
            ..where((t) => t.requestId.equals(requestId)))
          .getSingleOrNull();
      if (existing != null) {
        entity = jsonDecode(existing.resultJson) as Map<String, dynamic>;
        duplicate = true;
        return;
      }
      await db.into(db.processedRequests).insert(
            ProcessedRequestsCompanion.insert(
              requestId: requestId,
              deviceId: 'host',
              type: type,
              resultJson: '{}',
              processedAt: DateTime.now(),
            ),
            mode: InsertMode.insertOrIgnore,
          );
      entity = await _applyCommand(type, payload, userId);
      await (db.update(db.processedRequests)
            ..where((t) => t.requestId.equals(requestId)))
          .write(ProcessedRequestsCompanion(
        resultJson: Value(jsonEncode(entity)),
      ));
      evId = await db.into(db.events).insert(
            EventsCompanion.insert(
              type: _eventForCommand(type),
              entityId: '${entity['id'] ?? ''}',
              payloadJson: jsonEncode(entity),
              deviceId: const Value('host'),
              userId: Value(userId),
              createdAt: DateTime.now().toUtc(),
            ),
          );
    });
    if (duplicate) return entity;
    broadcast(Msg.event(_eventForCommand(type), evId!, entity), eventId: evId);
    unawaited(_enqueuePrints(type, entity));
    return entity;
  }

  Future<void> _registerPending(WebSocketChannel ch, String deviceId) async {
    await (db.update(db.devices)..where((t) => t.id.equals(deviceId))).write(
      const DevicesCompanion(status: Value('pending'), token: Value(null)),
    );
    _pendingChannels.removeWhere((_, id) => id == deviceId);
    _pendingChannels[ch] = deviceId;
    final code = (100000 + Random.secure().nextInt(900000)).toString();
    _pairingCodes[deviceId] = (
      code: code,
      expiry: DateTime.now().add(const Duration(minutes: 5)),
    );
    _pairingFailures.remove(deviceId);
    ch.sink.add(jsonEncode({
      'kind': 'pending',
      'pairingCode': code,
      'expiresInMinutes': 5,
    }));
    if (!_deviceChanges.isClosed) _deviceChanges.add(null);
  }

  Future<void> _hello(WebSocketChannel ch, Map<String, dynamic> m) async {
    final deviceId = m['deviceId'];
    if (deviceId is! String || deviceId.trim().isEmpty) {
      ch.sink.add(jsonEncode({'kind': 'error', 'error': 'bad_device_id'}));
      try {
        ch.sink.close();
      } catch (_) {}
      return;
    }
    final dev = await (db.select(db.devices)
          ..where((t) => t.id.equals(deviceId)))
        .getSingleOrNull();
    if (dev == null) {
      final role = m['role'];
      await db.into(db.devices).insert(DevicesCompanion.insert(
            id: deviceId,
            name: (m['name'] as String?) ?? 'device',
            role: [
              'waiter',
              'chef',
              'cashier',
              'manager',
              'accountant',
              'kds',
            ].contains(role)
                ? role as String
                : 'waiter',
            status: 'pending',
          ));
      await _registerPending(ch, deviceId);
      return;
    }
    if (dev.status == 'pending') {
      await _registerPending(ch, dev.id);
      return;
    }
    if (dev.status == 'revoked') {
      try {
        ch.sink.add(jsonEncode({
          'kind': 'event',
          'type': Evt.deviceRevoked,
          'payload': {'id': dev.id},
        }));
      } catch (_) {}
      try {
        ch.sink.close();
      } catch (_) {}
      return;
    }
    if (dev.token != m['token']) {
      final h = _tokenHandoff[dev.id];
      if (h != null &&
          !DateTime.now().isAfter(h.expiry) &&
          m['pairingCode'] == h.code) {
        _tokenHandoff.remove(dev.id);
        ch.sink.add(jsonEncode({'kind': 'approved', 'token': h.token}));
        return;
      }
      if (m['token'] == null || m['token'] == '') {
        _tokenHandoff.remove(dev.id);
        await _registerPending(ch, dev.id);
        return;
      }
      try {
        ch.sink.close();
      } catch (_) {}
      return;
    }
    await (db.update(db.devices)..where((t) => t.id.equals(dev.id)))
        .write(DevicesCompanion(lastSeenAt: Value(DateTime.now())));
    final lastEventId = (m['lastEventId'] as int?) ?? 0;
    _syncSent[ch] = lastEventId;
    _tokenHandoff.remove(dev.id);
    _authed[ch] = (deviceId: dev.id, userId: '');
    ch.sink.add(jsonEncode({
      'kind': 'welcome',
      'serverTime': DateTime.now().toUtc().toIso8601String(),
    }));
    await _sync(ch, lastEventId);
  }

  Future<void> _sync(
    WebSocketChannel ch,
    int lastEventId, {
    bool force = false,
  }) async {
    final sent = _syncSent[ch] ?? 0;
    final from =
        force ? lastEventId : (lastEventId > sent ? lastEventId : sent);
    final rows = await (db.select(db.events)
          ..where((t) => t.id.isBiggerThanValue(from))
          ..orderBy([(t) => OrderingTerm.asc(t.id)]))
        .get();
    for (final e in rows) {
      try {
        ch.sink.add(Msg.event(
          e.type,
          e.id,
          jsonDecode(e.payloadJson) as Map<String, dynamic>,
        ));
      } catch (err) {
        log('sync skip ${e.id}', error: err);
      }
    }
    if (rows.isNotEmpty) _syncSent[ch] = rows.last.id;
    ch.sink.add(jsonEncode({
      'kind': 'sync_complete',
      'lastEventId': rows.isEmpty ? from : rows.last.id,
    }));
    await _pushSnapshot();
  }

  void broadcast(String msg, {int? eventId}) {
    final dead = <WebSocketChannel>[];
    for (final ch in _authed.keys.toList()) {
      try {
        ch.sink.add(msg);
        if (eventId != null) _syncSent[ch] = eventId;
      } catch (_) {
        dead.add(ch);
      }
    }
    for (final ch in dead) {
      _cleanupChannel(ch);
    }
  }

  Future<Map<String, dynamic>> buildSnapshot() async {
    final tables = await db.select(db.diningTables).get();
    final items = await db.select(db.menuItems).get();
    final orders = await db.select(db.orders).get();
    Future<Map<String, dynamic>> full(Order o) async {
      final its = await (db.select(db.orderItems)
            ..where((t) => t.orderId.equals(o.id)))
          .get();
      return _orderJson(o, its);
    }

    final pays = await db.select(db.payments).get();
    final refs = await db.select(db.refunds).get();
    final exps = await db.select(db.expenses).get();
    return {
      'tables': [
        for (final t in tables)
          {'id': t.id, 'name': t.name, 'status': t.status},
      ],
      'menuItems': [
        for (final i in items)
          {
            'id': i.id,
            'name': i.name,
            'price': i.price,
            'isAvailable': i.isAvailable
          },
      ],
      'openOrders': [
        for (final o in orders.where((o) => o.status == 'open')) await full(o),
      ],
      'paidOrders': [
        for (final o in orders.where((o) => o.status == 'paid')) await full(o),
      ],
      'payments': [
        for (final p in pays)
          {
            'id': p.id,
            'orderId': p.orderId,
            'method': p.method,
            'amount': p.amount
          },
      ],
      'refunds': [
        for (final r in refs)
          {
            'id': r.id,
            'orderId': r.orderId,
            'method': r.method,
            'amount': r.amount,
            'reason': r.reason,
            'createdAt': r.createdAt.toIso8601String(),
          },
      ],
      'expenses': [
        for (final e in exps)
          {
            'id': e.id,
            'category': e.category,
            'amount': e.amount,
            'description': e.description
          },
      ],
    };
  }

  Future<String?> _roleForUser(String userId) async {
    if (userId.isEmpty) return null;
    final u = await (db.select(db.users)..where((t) => t.id.equals(userId))).getSingleOrNull();
    return u?.role;
  }

  Future<void> _pushSnapshot() async {
    final Map<String, dynamic> snap;
    try {
      snap = await buildSnapshot();
    } catch (e, st) {
      log('snapshot failed', error: e, stackTrace: st);
      return;
    }
    final dead = <WebSocketChannel>[];
    for (final entry in _authed.entries) {
      final ch = entry.key;
      final role = await _roleForUser(entry.value.userId);
      final scoped = scopeSnapshot(snap, role);
      try {
        ch.sink.add(jsonEncode({'kind': 'snapshot', ...scoped}));
      } catch (_) {
        dead.add(ch);
      }
    }
    for (final ch in dead) {
      _cleanupChannel(ch);
    }
  }

  Future<List<Map<String, dynamic>>> pendingDevices() async {
    final rows = await (db.select(db.devices)
          ..where((t) => t.status.equals('pending')))
        .get();
    return [
      for (final d in rows)
        {
          'id': d.id,
          'name': d.name,
          'role': d.role,
          'pairingCode': _pairingCodes[d.id]?.code,
          'expiresAt': _pairingCodes[d.id]?.expiry.toIso8601String(),
          'connected': _pendingChannels.values.contains(d.id),
        }
    ];
  }

  Future<void> approveDevice(
    String id,
    String token, {
    String? pairingCode,
  }) async {
    final pc = _pairingCodes[id];
    if (pc == null) throw StateError('no pending pairing');
    if (DateTime.now().isAfter(pc.expiry)) {
      _pairingCodes.remove(id);
      throw StateError('pairing code expired');
    }
    if (pairingCode != pc.code) {
      final fails = (_pairingFailures[id] ?? 0) + 1;
      _pairingFailures[id] = fails;
      if (fails >= 5) {
        _pairingCodes.remove(id);
        _pairingFailures.remove(id);
        throw StateError('pairing code locked');
      }
      throw StateError('invalid pairing code');
    }
    _pairingFailures.remove(id);
    final existing =
        await (db.select(db.devices)..where((t) => t.id.equals(id)))
            .getSingleOrNull();
    if (existing == null || existing.status != 'approved') {
      await _license.ensureDeviceSlotAvailable();
    }
    await (db.update(db.devices)..where((t) => t.id.equals(id))).write(
      DevicesCompanion(status: const Value('approved'), token: Value(token)),
    );
    _pairingCodes.remove(id);
    if (!_deviceChanges.isClosed) _deviceChanges.add(null);
    _tokenHandoff[id] = (
      token: token,
      code: pc.code,
      expiry: DateTime.now().add(const Duration(minutes: 5)),
    );
    for (final e
        in _pendingChannels.entries.where((e) => e.value == id).toList()) {
      try {
        e.key.sink.add(jsonEncode({'kind': 'approved', 'token': token}));
      } catch (_) {}
      _pendingChannels.remove(e.key);
    }
  }

  Future<void> revokeDevice(String id) async {
    _pairingCodes.remove(id);
    _tokenHandoff.remove(id);
    _pendingChannels.removeWhere((_, v) => v == id);
    final evId = await db.into(db.events).insert(
          EventsCompanion.insert(
            type: Evt.deviceRevoked,
            entityId: id,
            payloadJson: jsonEncode({'id': id, 'status': 'revoked'}),
            deviceId: const Value('host'),
            createdAt: DateTime.now().toUtc(),
          ),
        );
    await (db.update(db.devices)..where((t) => t.id.equals(id))).write(
      const DevicesCompanion(status: Value('revoked'), token: Value(null)),
    );
    broadcast(
      Msg.event(Evt.deviceRevoked, evId, {'id': id, 'status': 'revoked'}),
      eventId: evId,
    );
    if (!_deviceChanges.isClosed) _deviceChanges.add(null);
    for (final e
        in _authed.entries.where((e) => e.value.deviceId == id).toList()) {
      try {
        e.key.sink.close();
      } catch (_) {}
      _cleanupChannel(e.key);
    }
  }

  Future<bool> _permitted(String userId, String type) async {
    final u = await (db.select(db.users)..where((t) => t.id.equals(userId)))
        .getSingleOrNull();
    if (u == null || !u.isActive) return false;
    // manager can act on behalf of any device; others are bound to their device
    // check device binding: the userId must be the one bound to the calling device
    // (we check this in _handle via _deviceUser, but also enforce here)
    switch (type) {
      case Cmd.cancelOrder:
        return u.role == 'manager';
      case Cmd.voidItem:
        return u.role == 'manager' || (u.role == 'cashier' && u.canVoid);
      case Cmd.createRefund:
      case Cmd.approveExpense:
        return u.role == 'manager' || u.role == 'accountant';
      case Cmd.createExpense:
        return ['cashier', 'manager', 'accountant'].contains(u.role);
      case Cmd.createCategory:
      case Cmd.updateCategory:
      case Cmd.createMenuItem:
      case Cmd.updateMenuItem:
      case Cmd.createTable:
      case Cmd.updateTable:
      case Cmd.upsertPrinter:
      case Cmd.updateSettings:
        return u.role == 'manager';
      case Cmd.devicePairApprove:
      case Cmd.deviceRevoke:
        return u.role == 'cashier' || u.role == 'manager';
      case Cmd.refund:
        return ['manager', 'accountant'].contains(u.role);
      case Cmd.createOrder:
      case Cmd.addItems:
      case Cmd.setTableStatus:
        return ['waiter', 'cashier', 'manager'].contains(u.role);
      case Cmd.moveTable:
      case Cmd.mergeTables:
      case Cmd.splitOrder:
        return ['manager'].contains(u.role);
      case Cmd.setItemStatus:
        return ['chef', 'kds', 'cashier', 'manager'].contains(u.role);
      case Cmd.applyDiscount:
        return u.role == 'manager' || (u.role == 'cashier' && u.canDiscount);
      case Cmd.payOrder:
      case Cmd.openShift:
      case Cmd.closeShift:
      case Cmd.openDrawer:
        return ['cashier', 'manager'].contains(u.role);
      case Cmd.lookupBarcode:
      case Cmd.scanAddItem:
        return ['waiter', 'cashier', 'manager'].contains(u.role);
      case Cmd.stockIn:
      case Cmd.stockOut:
        return ['manager', 'accountant'].contains(u.role);
       case Cmd.sync:
       case Cmd.getOpenOrders:
         return true;
      default:
        return false; // default DENY
    }
  }

  /// Verify that the userId is bound to the device making the request.
  /// Managers are exempt (they can act from any device).
  Future<bool> _deviceBound(String deviceId, String userId) async {
    final u = await (db.select(db.users)..where((t) => t.id.equals(userId)))
        .getSingleOrNull();
    if (u == null || !u.isActive) return false;
    if (u.role == 'manager') return true;
    final bound = _deviceUser[deviceId];
    return bound != null && bound == userId;
  }
}
