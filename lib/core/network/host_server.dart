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
  HostServer(this.db, {this.webRoot});
  final AppDatabase db;

  /// Optional override for the compiled web client directory (used in tests).
  final Directory? webRoot;

  HttpServer? _server;
  Timer? _pingTimer;
  Timer? _backupTimer;
  Timer? _printTimer;
  bool _retryingPrints = false;
  final Map<WebSocketChannel, ({String deviceId, String userId})> _authed =
      {}; // channel -> (deviceId, userId)
  final Map<WebSocketChannel, String> _authedRoles = {};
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
  final _printerAlerts = StreamController<Map<String, dynamic>>.broadcast();

  Stream<void> get deviceChanges => _deviceChanges.stream;
  Stream<Map<String, dynamic>> get printerAlerts => _printerAlerts.stream;
  int? get port => _server?.port;

  /// Fired with the latest unscoped snapshot after any command (local or
  /// remote) so the host's LocalClient mirrors remote changes live.
  void Function(Map<String, dynamic> snapshot)? onSnapshotBuilt;

  void _cleanupChannel(WebSocketChannel ch) {
    _authed.remove(ch);
    _authedRoles.remove(ch);
    _lastSeen.remove(ch);
    _pendingChannels.remove(ch);
    _queues.remove(ch);
    _syncSent.remove(ch);
    // Keep _deviceUser binding across transient socket disconnects so a
    // reconnecting device keeps its logged-in session without re-login.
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
        (req) => req.url.path == 'ws' ? ws(req) : serveWeb(req),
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
    _printTimer?.cancel();
    _printTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      unawaited(_retryPendingPrints());
    });
  }

  /// Serves the compiled Flutter web client from the same port so additional
  /// screens (KDS / waiter / accountant) can be opened as browser tabs on the
  /// host machine without starting a second web server.
  Future<Response> serveWeb(Request req) async {
    final root = await _webRoot();
    if (root == null) return Response.notFound('');

    // Shelf request URLs have no leading slash (e.g. '' for '/', 'ws' for '/ws').
    final raw = req.url.path;
    final trimmed = raw.startsWith('/') ? raw.substring(1) : raw;
    final rel = trimmed.isEmpty ? 'index.html' : p.normalize(trimmed);
    var file = File(p.join(root.path, rel));
    if (p.isAbsolute(rel) || !p.isWithin(root.path, file.path)) {
      return Response.forbidden('');
    }
    if (!await file.exists()) {
      // Flutter web uses a single-entry index.html for client-side routes.
      file = File(p.join(root.path, 'index.html'));
      if (!await file.exists()) return Response.notFound('');
    }
    final contentType = switch (p.extension(file.path).toLowerCase()) {
      '.html' => 'text/html; charset=utf-8',
      '.js' => 'application/javascript; charset=utf-8',
      '.css' => 'text/css; charset=utf-8',
      '.json' => 'application/json; charset=utf-8',
      '.svg' => 'image/svg+xml',
      '.png' => 'image/png',
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.ico' => 'image/x-icon',
      '.woff' => 'font/woff',
      '.woff2' => 'font/woff2',
      '.ttf' => 'font/ttf',
      '.txt' => 'text/plain; charset=utf-8',
      _ => 'application/octet-stream',
    };
    return Response.ok(await file.readAsBytes(), headers: {
      'content-type': contentType,
      'cache-control': 'no-cache',
    });
  }

  Future<Directory?> _webRoot() async {
    final exeDir = Directory(p.dirname(Platform.resolvedExecutable));
    final candidates = <Directory>[
      if (webRoot != null) webRoot!,
      Directory(p.join(Directory.current.path, 'build', 'web')),
      Directory(p.join(exeDir.path, 'web')),
    ];
    var dir = exeDir;
    for (var i = 0; i < 6; i++) {
      candidates.add(Directory(p.join(dir.path, 'web')));
      candidates.add(Directory(p.join(dir.path, 'build', 'web')));
      final parent = dir.parent;
      if (parent.path == dir.path) break;
      dir = parent;
    }
    for (final dir in candidates) {
      // Require a built bundle marker so a source `web/` folder is never served.
      if (await File(p.join(dir.path, 'index.html')).exists() &&
          await File(p.join(dir.path, 'flutter_bootstrap.js')).exists()) {
        return dir;
      }
    }
    return null;
  }

  Future<void> stop() async {
    _pingTimer?.cancel();
    _pingTimer = null;
    _backupTimer?.cancel();
    _backupTimer = null;
    _printTimer?.cancel();
    _printTimer = null;
    for (final ch in _lastSeen.keys.toList()) {
      try {
        await ch.sink.close();
      } catch (_) {}
      _cleanupChannel(ch);
    }
    onSnapshotBuilt = null;
    await _server?.close(force: true);
    _server = null;
    if (!_deviceChanges.isClosed) {
      await _deviceChanges.close();
    }
    if (!_printerAlerts.isClosed) {
      await _printerAlerts.close();
    }
  }

  void _startAutoBackup() {
    _backupTimer?.cancel();
    Timer(Duration(minutes: 1), () async {
      if (_server == null) return;
      try {
        await _autoBackup();
      } catch (e) {
        log('startup backup failed: $e');
      }
    });
    _backupTimer = Timer.periodic(const Duration(hours: 24), (_) async {
      try {
        await _autoBackup();
      } catch (e) {
        log('auto backup failed: $e');
      }
    });
  }

  Future<void> _retryPendingPrints() async {
    if (_retryingPrints || _server == null) return;
    _retryingPrints = true;
    try {
      final jobs = await (db.select(db.printQueue)
            ..where((t) =>
                t.status.equals('pending') & t.retries.isBiggerThanValue(0)))
          .get();
      if (jobs.isEmpty) return;
      final ps = PrintService(
        db,
        onFailed: (jobId, err) => _emitPrinterAlert(jobId, err),
      );
      for (final j in jobs) {
        await ps.processQueue(jobId: j.id);
      }
    } catch (e) {
      log('print retry failed: $e');
    } finally {
      _retryingPrints = false;
    }
  }

  void _emitPrinterAlert(String jobId, String err) => broadcast(jsonEncode({
        'kind': 'event',
        'type': Evt.printerAlert,
        'payload': {'jobId': jobId, 'error': err},
      }));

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
    String? reqId;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['requestId'] is String) {
        reqId = decoded['requestId'] as String;
      }
    } catch (_) {}
    try {
      await _handle(ch, raw);
    } catch (e, st) {
      log('host error', error: e, stackTrace: st);
      try {
        ch.sink.add(jsonEncode({
          'kind': 'error',
          if (reqId != null) 'requestId': reqId,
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
        Cmd.upsertPrinter || Cmd.testPrinter => Evt.printerUpdated,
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
        Cmd.moveTable => Evt.orderMoved,
        Cmd.mergeTables => Evt.tablesMerged,
        Cmd.splitOrder => Evt.orderSplit,
        Cmd.createModifierGroup ||
        Cmd.updateModifierGroup ||
        Cmd.deleteModifierGroup ||
        Cmd.linkModifierGroup ||
        Cmd.unlinkModifierGroup =>
          Evt.modifierGroupUpdated,
        Cmd.createModifierOption ||
        Cmd.updateModifierOption ||
        Cmd.deleteModifierOption =>
          Evt.modifierOptionUpdated,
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
    if (m['kind'] == 'logout') {
      _authed[ch] = (deviceId: deviceId, userId: '');
      _authedRoles[ch] = '';
      _deviceUser.remove(deviceId);
      return;
    }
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
    Map<String, dynamic>? result;
    try {
      result = await db.transaction(() async {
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
    } catch (e) {
      ch.sink.add(jsonEncode({
        'kind': 'error',
        'requestId': requestId,
        'error': _cleanErr(e),
      }));
      return;
    }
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
      eventType: _eventForCommand(type),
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
    _authedRoles[ch] = user.role;
    _deviceUser[deviceId] = user.id;
    ch.sink.add(jsonEncode({
      'kind': 'ack',
      'requestId': requestId,
      'result': {'id': user.id, 'name': user.name, 'role': user.role},
    }));
    final snap = scopeSnapshot(await buildSnapshot(), user.role);
    ch.sink.add(jsonEncode({'kind': 'snapshot', ...snap}));
  }

  Future<Map<String, dynamic>> _orderJson(
    Order o,
    List<OrderItem> items, [
    Map<String, String>? prepStations,
  ]) async {
    final itemIds = items.map((i) => i.id).toList();
    final allMods = itemIds.isEmpty
        ? <OrderItemModifier>[]
        : await (db.select(db.orderItemModifiers)
              ..where((t) => t.orderItemId.isIn(itemIds)))
            .get();
    final modsByItem = <String, List<OrderItemModifier>>{};
    for (final m in allMods) {
      modsByItem.putIfAbsent(m.orderItemId, () => []).add(m);
    }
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
      'updatedAt': o.updatedAt.toIso8601String(),
      'claimedBy': o.claimedBy,
      'claimedByName': o.claimedByName,
      'claimedAt': o.claimedAt?.toIso8601String(),
      'handedOverBy': o.handedOverBy,
      'handedOverByName': o.handedOverByName,
      'handedOverAt': o.handedOverAt?.toIso8601String(),
      'items': [
        for (final i in items)
          {
            'id': i.id,
            'menuItemId': i.menuItemId,
            'name': i.nameSnapshot,
            'price': i.priceSnapshot,
            'taxRateBp': i.taxRateSnapshot,
            'qty': i.qty,
            'notes': i.notes,
            'status': i.status,
            'servedBy': i.servedBy,
            'servedByName': i.servedByName,
            'servedAt': i.servedAt?.toIso8601String(),
            'prepStation': prepStations?[i.menuItemId] ?? 'kitchen',
            'modifiers': [
              for (final m in (modsByItem[i.id] ?? const []))
                {
                  'modifierOptionId': m.modifierOptionId,
                  'priceAdjustment': m.priceAdjustment,
                },
            ],
          },
      ],
    };
  }

  Future<Map<String, dynamic>> _fullOrder(String id) async {
    final o =
        await (db.select(db.orders)..where((t) => t.id.equals(id))).getSingle();
    final items = await (db.select(db.orderItems)
          ..where((t) => t.orderId.equals(id)))
        .get();
    return await _orderJson(o, items, await _itemPrepStations());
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
      if (i.status == 'cancelled') continue;
      subtotal += i.priceSnapshot * i.qty;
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

  Future<void> _releaseTableIfIdle(String? tableId) async {
    if (tableId == null || tableId.isEmpty) return;
    final open = await (db.select(db.orders)
          ..where((t) => t.tableId.equals(tableId) & t.status.equals('open')))
        .get();
    if (open.isNotEmpty) return;
    await (db.update(db.diningTables)..where((t) => t.id.equals(tableId)))
        .write(const DiningTablesCompanion(status: Value('available')));
  }

  Future<void> _deductIngredientsForOrder(String orderId) async {
    await db.transaction(() async {
      final items = await (db.select(db.orderItems)
            ..where((t) =>
                t.orderId.equals(orderId) & t.status.isNotIn(['cancelled'])))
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
    print(
        '[HOST_CMD] type=$type userId=$userId payload=${_safeLogPayload(pl)}');
    const shiftRequired = <String>{
      Cmd.createOrder,
      Cmd.addItems,
      Cmd.scanAddItem,
      Cmd.createExpense,
      Cmd.createRefund,
      Cmd.payOrder,
      Cmd.applyDiscount,
      Cmd.voidItem,
      Cmd.cancelOrder,
      Cmd.moveTable,
      Cmd.mergeTables,
      Cmd.splitOrder,
    };
    if (shiftRequired.contains(type)) {
      await _requireManagerShift();
    }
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
              await (db.update(db.diningTables)..where((t) => t.id.equals(tid)))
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
            final prepStations = await _itemPrepStations();
            final itemMaps = <Map<String, dynamic>>[];
            for (final i in items) {
              if (i.status == 'cancelled') continue;
              final mi = await (db.select(db.menuItems)
                    ..where((t) => t.id.equals(i.menuItemId)))
                  .getSingleOrNull();
              itemMaps.add({
                'id': i.id,
                'menuItemId': i.menuItemId,
                'name': i.nameSnapshot.isNotEmpty
                    ? i.nameSnapshot
                    : (mi?.name ?? i.menuItemId),
                'qty': i.qty,
                'sentQty': i.qty,
                'price': i.priceSnapshot,
                'taxRateBp': i.taxRateSnapshot,
                'costSnapshot': i.costSnapshot,
                'status': i.status,
                'notes': i.notes,
                'prepStation': prepStations[i.menuItemId] ?? 'kitchen',
              });
            }
            result.add({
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
          final ordRow = await (db.select(db.orders)
                ..where((t) => t.id.equals(item.orderId)))
              .getSingle();
          final st = pl['status'] as String;
          // After payment only physical handover (marking served) is allowed;
          // invoice totals, payments and order status are never modified here.
          if (ordRow.status != 'open') {
            var allowed = ordRow.status == 'paid' && st == 'served';
            if (!allowed && ordRow.status == 'paid') {
              if (st == 'ready' || st == 'cooking') {
                final stations = await _itemPrepStations();
                allowed = stations[item.menuItemId] == 'drinks';
              }
            }
            if (!allowed) {
              throw StateError('order is ${ordRow.status}, cannot modify');
            }
          }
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
          final now = DateTime.now();
          final actor = await (db.select(db.users)
                ..where((t) => t.id.equals(userId)))
              .getSingle();
          await (db.update(db.orderItems)..where((t) => t.id.equals(item.id)))
              .write(OrderItemsCompanion(
            status: Value(st),
            sentAt: st == 'cooking' ? Value(now) : const Value.absent(),
            readyAt: st == 'ready' ? Value(now) : const Value.absent(),
            servedBy: st == 'served' ? Value(userId) : const Value.absent(),
            servedByName:
                st == 'served' ? Value(actor.name) : const Value.absent(),
            servedAt: st == 'served' ? Value(now) : const Value.absent(),
          ));
          await _updateHandoverMeta(
            ordRow.id,
            userId: userId,
            userName: actor.name,
            now: now,
          );
          return _fullOrder(item.orderId);
        }
      case Cmd.claimHandover:
        {
          final oid = '${pl['orderId'] ?? ''}';
          final o = await (db.select(db.orders)..where((t) => t.id.equals(oid)))
              .getSingleOrNull();
          if (o == null) throw StateError('order not found');
          if (o.orderType != 'takeaway') {
            throw StateError('not a takeaway order');
          }
          if (o.status != 'open' && o.status != 'paid') {
            throw StateError('order is ${o.status}, cannot hand over');
          }
          final u = await (db.select(db.users)
                ..where((t) => t.id.equals(userId)))
              .getSingle();
          final now = DateTime.now();
          final release = pl['release'] == true || pl['claim'] == false;
          if (release) {
            if (o.claimedBy != userId && u.role != 'manager') {
              throw StateError('not order claimer');
            }
            await (db.update(db.orders)..where((t) => t.id.equals(oid))).write(
              OrdersCompanion(
                claimedBy: const Value(null),
                claimedByName: const Value(null),
                claimedAt: const Value(null),
                updatedAt: Value(now),
              ),
            );
            await _audit(
              action: 'handover_release',
              entityType: 'order',
              entityId: oid,
              userId: userId,
              userName: u.name,
              oldValues: {
                'claimedBy': o.claimedBy,
                'claimedByName': o.claimedByName,
              },
              newValues: const {'claimedBy': null},
            );
            return _fullOrder(oid);
          }
          final force = pl['force'] == true || u.role == 'manager';
          if (_hasOtherActiveClaim(o, userId) && !force) {
            throw StateError('order already claimed');
          }
          await (db.update(db.orders)..where((t) => t.id.equals(oid))).write(
            OrdersCompanion(
              claimedBy: Value(userId),
              claimedByName: Value(u.name),
              claimedAt: Value(now),
              updatedAt: Value(now),
            ),
          );
          await _audit(
            action: 'handover_claim',
            entityType: 'order',
            entityId: oid,
            userId: userId,
            userName: u.name,
            oldValues: {
              'claimedBy': o.claimedBy,
              'claimedByName': o.claimedByName,
            },
            newValues: {'claimedBy': userId, 'claimedByName': u.name},
          );
          return _fullOrder(oid);
        }
      case Cmd.handoverOrder:
        {
          final oid = '${pl['orderId'] ?? ''}';
          final o = await (db.select(db.orders)..where((t) => t.id.equals(oid)))
              .getSingleOrNull();
          if (o == null) throw StateError('order not found');
          if (o.orderType != 'takeaway') {
            throw StateError('not a takeaway order');
          }
          if (o.status != 'open' && o.status != 'paid') {
            throw StateError('order is ${o.status}, cannot hand over');
          }
          final u = await (db.select(db.users)
                ..where((t) => t.id.equals(userId)))
              .getSingle();
          final force = pl['force'] == true || u.role == 'manager';
          if (_hasOtherActiveClaim(o, userId) && !force) {
            throw StateError('order already claimed');
          }
          final allItems = await (db.select(db.orderItems)
                ..where((t) => t.orderId.equals(oid)))
              .get();
          final activeUnserved = allItems
              .where((i) => i.status != 'cancelled' && i.status != 'served')
              .toList();
          final rawIds = pl['itemIds'];
          final wantedIds =
              rawIds is List ? rawIds.map((e) => '$e').toSet() : null;
          final allRemaining = pl['allRemaining'] == true;
          final allowNotReady = pl['allowNotReady'] == true;
          final eligible = <OrderItem>[
            for (final i in activeUnserved)
              if (allRemaining ||
                  (wantedIds != null && wantedIds.contains(i.id)) ||
                  (wantedIds == null && i.status == 'ready'))
                if (i.status == 'ready' || allowNotReady) i,
          ];
          if (eligible.isEmpty) {
            throw StateError('no ready items to hand over');
          }
          final now = DateTime.now();
          for (final i in eligible) {
            await (db.update(db.orderItems)..where((t) => t.id.equals(i.id)))
                .write(OrderItemsCompanion(
              status: const Value('served'),
              servedBy: Value(userId),
              servedByName: Value(u.name),
              servedAt: Value(now),
            ));
          }
          await _updateHandoverMeta(
            oid,
            userId: userId,
            userName: u.name,
            now: now,
            claimToUser: true,
          );
          await _audit(
            action: 'handover_items',
            entityType: 'order',
            entityId: oid,
            userId: userId,
            userName: u.name,
            oldValues: {
              'servedStatuses': {
                for (final i in eligible) i.id: i.status,
              },
            },
            newValues: {
              'servedItemIds': [for (final i in eligible) i.id],
              'handedOverBy': u.name,
              'orderStatus': o.status,
            },
          );
          return _fullOrder(oid);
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
          if (disc != o.discount) {
            if (u.role != 'manager' && !u.canDiscount) {
              throw StateError('discount not allowed');
            }
          }
          // Always enforce the cashier discount limit, even when re-applying
          // an unchanged discount (e.g. during payment), so a cashier cannot
          // maintain a discount above their allowed limit.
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
          await _releaseTableIfIdle(o.tableId);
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
          await _releaseTableIfIdle(o.tableId);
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
          if (pl['name'] != null &&
              (pl['name'] is! String ||
                  (pl['name'] as String).trim().isEmpty)) {
            throw StateError('category and name required');
          }
          if (pl['cost'] != null &&
              (pl['cost'] is! int || (pl['cost'] as int) < 0)) {
            throw StateError('invalid cost');
          }
          if (pl['taxRate'] != null &&
              (pl['taxRate'] is! int ||
                  (pl['taxRate'] as int) < 0 ||
                  (pl['taxRate'] as int) > 10000)) {
            throw StateError('invalid tax rate');
          }
          if (pl['categoryId'] != null) {
            if (pl['categoryId'] is! String ||
                (pl['categoryId'] as String).trim().isEmpty) {
              throw StateError('category and name required');
            }
            final cat = await (db.select(db.categories)
                  ..where((t) => t.id.equals(pl['categoryId'] as String)))
                .getSingleOrNull();
            if (cat == null) throw StateError('category not found');
          }
          String? barcode;
          if (pl.containsKey('barcode')) {
            barcode = _trimOrNull(pl['barcode']);
            if (barcode != null) {
              final others = await (db.select(db.menuItems)
                    ..where((t) => t.barcode.equals(barcode!)))
                  .get();
              if (others.any((m) => m.id != mid)) {
                throw StateError('barcode already exists');
              }
            }
          }
          final imageUrl = pl.containsKey('imageUrl')
              ? _cleanImageUrl(pl['imageUrl'])
              : exists.imageUrl;
          await (db.update(db.menuItems)..where((t) => t.id.equals(mid))).write(
            MenuItemsCompanion(
              name: pl['name'] == null
                  ? const Value.absent()
                  : Value((pl['name'] as String).trim()),
              price: pl['price'] == null
                  ? const Value.absent()
                  : Value(pl['price'] as int),
              categoryId: pl['categoryId'] == null
                  ? const Value.absent()
                  : Value(pl['categoryId'] as String),
              barcode: pl.containsKey('barcode')
                  ? Value(barcode)
                  : const Value.absent(),
              imageUrl: pl.containsKey('imageUrl')
                  ? Value(imageUrl)
                  : const Value.absent(),
              cost: pl['cost'] == null
                  ? const Value.absent()
                  : Value(pl['cost'] as int),
              taxRate: pl['taxRate'] == null
                  ? const Value.absent()
                  : Value(pl['taxRate'] as int),
              isAvailable: pl['isAvailable'] == null
                  ? const Value.absent()
                  : Value(pl['isAvailable'] as bool),
              prepStation: pl.containsKey('prepStation')
                  ? Value(_cleanPrepStation(pl['prepStation']))
                  : const Value.absent(),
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
            'categoryId': mi.categoryId,
            'barcode': mi.barcode,
            'imageUrl': mi.imageUrl,
            'cost': mi.cost,
            'taxRate': mi.taxRate,
            'taxRateBp': mi.taxRate,
            'isAvailable': mi.isAvailable,
            'prepStation': mi.prepStation,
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
          final activeManager = await _activeManagerShift();
          if (activeManager != null) {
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
          final station = _cleanPrepStation(pl['prepStation']) ?? 'kitchen';
          await db.into(db.categories).insert(CategoriesCompanion.insert(
                id: id,
                name: name.trim(),
                sortOrder: Value(sort),
                printerId: Value(pl['printerId'] as String?),
                prepStation: Value(station),
              ));
          return {
            'id': id,
            'name': name.trim(),
            'sortOrder': sort,
            'printerId': pl['printerId'],
            'prepStation': station,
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
              printerId: pl.containsKey('printerId')
                  ? Value(_trimOrNull(pl['printerId']))
                  : const Value.absent(),
              prepStation: pl.containsKey('prepStation')
                  ? Value(_cleanPrepStation(pl['prepStation']) ?? 'kitchen')
                  : const Value.absent(),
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
            'prepStation': c.prepStation,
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
          if (tax < 0 || tax > 10000) {
            throw StateError('invalid tax rate');
          }
          final cost = (pl['cost'] as int?) ?? 0;
          if (cost < 0) throw StateError('invalid cost');
          final barcode = _trimOrNull(pl['barcode']);
          if (barcode != null) {
            final dup = await (db.select(db.menuItems)
                  ..where((t) => t.barcode.equals(barcode)))
                .get();
            if (dup.isNotEmpty) {
              throw StateError('barcode already exists');
            }
          }
          final imageUrl = _cleanImageUrl(pl['imageUrl']);
          await db.into(db.menuItems).insert(MenuItemsCompanion.insert(
                id: id,
                categoryId: categoryId,
                name: name.trim(),
                price: price,
                barcode: Value(barcode),
                imageUrl: Value(imageUrl),
                cost: Value(cost),
                taxRate: Value(tax),
                isAvailable: Value((pl['isAvailable'] as bool?) ?? true),
                prepStation: Value(_cleanPrepStation(pl['prepStation'])),
              ));
          return {
            'id': id,
            'name': name.trim(),
            'price': price,
            'categoryId': categoryId,
            'barcode': barcode,
            'imageUrl': imageUrl,
            'cost': cost,
            'taxRate': tax,
            'taxRateBp': tax,
            'isAvailable': pl['isAvailable'] ?? true,
            'prepStation': _cleanPrepStation(pl['prepStation']),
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
          final allTables = await db.select(db.diningTables).get();
          final lowerName = name.trim().toLowerCase();
          if (allTables.any((t) => t.name.toLowerCase() == lowerName)) {
            throw StateError('table already exists');
          }
          final area = _trimOrNull(pl['area']);
          await db.into(db.diningTables).insert(DiningTablesCompanion.insert(
                id: id,
                name: name.trim(),
                area: Value(area),
                capacity: Value(capacity),
                status: Value(status),
              ));
          return {
            'id': id,
            'name': name.trim(),
            'area': area,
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
          if (pl['name'] != null &&
              (pl['name'] is! String ||
                  (pl['name'] as String).trim().isEmpty)) {
            throw StateError('table name required');
          }
          if (pl['capacity'] != null &&
              (pl['capacity'] is! int || (pl['capacity'] as int) < 1)) {
            throw StateError('invalid capacity');
          }
          final nextName =
              pl['name'] == null ? exists.name : (pl['name'] as String).trim();
          if (nextName.toLowerCase() != exists.name.toLowerCase()) {
            final allTables = await db.select(db.diningTables).get();
            if (allTables.any((t) =>
                t.id != id && t.name.toLowerCase() == nextName.toLowerCase())) {
              throw StateError('table already exists');
            }
          }
          await (db.update(db.diningTables)..where((t) => t.id.equals(id)))
              .write(DiningTablesCompanion(
            name: pl['name'] == null ? const Value.absent() : Value(nextName),
            area: pl.containsKey('area')
                ? Value(_trimOrNull(pl['area']))
                : const Value.absent(),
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
      case Cmd.testPrinter:
        {
          final pid = pl['id'] as String?;
          if (pid == null || pid.trim().isEmpty) {
            throw StateError('printer not found');
          }
          final pr = await (db.select(db.printers)
                ..where((t) => t.id.equals(pid)))
              .getSingleOrNull();
          if (pr == null) throw StateError('printer not found');
          return {
            'id': pr.id,
            'testPrinter': true,
            'name': pr.name,
            'type': pr.type,
            'address': pr.address,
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
          await (db.update(db.orders)..where((t) => t.id.equals(oid))).write(
            OrdersCompanion(
              tableId: Value(toTableId),
              updatedAt: Value(DateTime.now()),
            ),
          );
          if (fromTableId != null &&
              fromTableId.isNotEmpty &&
              fromTableId != toTableId) {
            await _releaseTableIfIdle(fromTableId);
          }
          await (db.update(db.diningTables)
                ..where((t) => t.id.equals(toTableId)))
              .write(DiningTablesCompanion(status: Value('occupied')));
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
          final orderRefunds = await (db.select(db.refunds)
                ..where((t) => t.orderId.equals(orderId)))
              .get();
          final refundedOnOrder =
              orderRefunds.fold<int>(0, (a, r) => a + r.amount);
          if (amount > order.total - refundedOnOrder) {
            throw StateError('refund exceeds order total');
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
          final station = await _effectiveStationForItem(mi);
          await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
                id: itemId,
                orderId: orderId,
                menuItemId: mi.id,
                nameSnapshot: mi.name,
                priceSnapshot: mi.price,
                taxRateSnapshot: mi.taxRate,
                qty: qty,
                costSnapshot: Value(costSnapshot),
                status: Value(station == 'direct' ? 'ready' : 'pending'),
                readyAt: station == 'direct'
                    ? Value(DateTime.now())
                    : const Value.absent(),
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
          if (ing.currentStock < delta) {
            throw StateError(
                'insufficient_stock:${ing.name}:need_$delta:have_${ing.currentStock}');
          }
          final newStock = ing.currentStock - delta;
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
      case Cmd.printProforma:
        {
          final oid = pl['orderId'] as String?;
          if (oid == null || oid.isEmpty) throw StateError('order not found');
          final o = await (db.select(db.orders)..where((t) => t.id.equals(oid)))
              .getSingleOrNull();
          if (o == null) throw StateError('order not found');
          final printers = await (db.select(db.printers)
                ..where((t) => t.isActive.equals(true)))
              .get();
          final cpRow = await (db.select(db.settings)
                ..where((t) => t.key.equals('cashierPrinterId')))
              .getSingleOrNull();
          final configured =
              cpRow == null ? null : jsonDecode(cpRow.valueJson) as String?;
          String? printerId;
          if (configured != null && printers.any((pr) => pr.id == configured)) {
            printerId = configured;
          } else if (printers.isNotEmpty) {
            printerId = printers.first.id;
          }
          String? jobId;
          if (printerId != null) {
            jobId = const Uuid().v4();
            await db.into(db.printQueue).insert(PrintQueueCompanion.insert(
                  id: jobId,
                  orderId: Value(oid),
                  printerId: printerId,
                  kind: 'proforma',
                  payload: jsonEncode(const {'itemIds': <String>[]}),
                  status: 'pending',
                  createdAt: DateTime.now(),
                ));
          }
          final full = await _fullOrder(oid);
          full['proformaQueued'] = printerId != null;
          if (jobId != null) full['proformaJobId'] = jobId;
          return full;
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
      case Cmd.createModifierGroup:
        {
          final id = pl['id'] as String? ?? const Uuid().v4();
          final name = pl['name'] as String?;
          if (name == null || name.trim().isEmpty) {
            throw StateError('modifier group name required');
          }
          final min = (pl['minSelection'] as int?) ?? 0;
          final max = (pl['maxSelection'] as int?) ?? 0;
          final required = pl['isRequired'] == true;
          final active = pl['isActive'] != false;
          await db
              .into(db.modifierGroups)
              .insert(ModifierGroupsCompanion.insert(
                id: id,
                name: name.trim(),
                minSelection: Value(min),
                maxSelection: Value(max),
                isRequired: Value(required),
                isActive: Value(active),
                updatedAt: DateTime.now(),
              ));
          return {
            'id': id,
            'name': name.trim(),
            'minSelection': min,
            'maxSelection': max,
            'isRequired': required,
            'isActive': active,
          };
        }
      case Cmd.updateModifierGroup:
        {
          final id = pl['id'] as String?;
          if (id == null || id.isEmpty) {
            throw StateError('modifier group id required');
          }
          final exists = await (db.select(db.modifierGroups)
                ..where((t) => t.id.equals(id)))
              .getSingleOrNull();
          if (exists == null) throw StateError('modifier group not found');
          await (db.update(db.modifierGroups)..where((t) => t.id.equals(id)))
              .write(
            ModifierGroupsCompanion(
              name: pl['name'] == null
                  ? const Value.absent()
                  : Value((pl['name'] as String).trim()),
              minSelection: pl['minSelection'] == null
                  ? const Value.absent()
                  : Value(pl['minSelection'] as int),
              maxSelection: pl['maxSelection'] == null
                  ? const Value.absent()
                  : Value(pl['maxSelection'] as int),
              isRequired: pl['isRequired'] == null
                  ? const Value.absent()
                  : Value(pl['isRequired'] as bool),
              isActive: pl['isActive'] == null
                  ? const Value.absent()
                  : Value(pl['isActive'] as bool),
            ),
          );
          final g = await (db.select(db.modifierGroups)
                ..where((t) => t.id.equals(id)))
              .getSingle();
          return {
            'id': g.id,
            'name': g.name,
            'minSelection': g.minSelection,
            'maxSelection': g.maxSelection,
            'isRequired': g.isRequired,
            'isActive': g.isActive,
          };
        }
      case Cmd.deleteModifierGroup:
        {
          final id = pl['id'] as String?;
          if (id == null || id.isEmpty) {
            throw StateError('modifier group id required');
          }
          await (db.select(db.modifierGroups)..where((t) => t.id.equals(id)))
              .getSingleOrNull();
          // cascade: delete linked options and menu item links
          await (db.delete(db.menuItemModifierGroups)
                ..where((t) => t.modifierGroupId.equals(id)))
              .go();
          await (db.delete(db.modifierOptions)
                ..where((t) => t.groupId.equals(id)))
              .go();
          await (db.delete(db.modifierGroups)..where((t) => t.id.equals(id)))
              .go();
          return {'id': id, 'deleted': true};
        }
      case Cmd.createModifierOption:
        {
          final id = pl['id'] as String? ?? const Uuid().v4();
          final groupId = pl['groupId'] as String?;
          final name = pl['name'] as String?;
          if (groupId == null || name == null || name.trim().isEmpty) {
            throw StateError('group id and name required');
          }
          final exists = await (db.select(db.modifierGroups)
                ..where((t) => t.id.equals(groupId)))
              .getSingleOrNull();
          if (exists == null) throw StateError('modifier group not found');
          final priceAdj = (pl['priceAdjustment'] as int?) ?? 0;
          final isDefault = pl['isDefault'] == true;
          final active = pl['isActive'] != false;
          final sort = (pl['sortOrder'] as int?) ?? 0;
          await db
              .into(db.modifierOptions)
              .insert(ModifierOptionsCompanion.insert(
                id: id,
                groupId: groupId,
                name: name.trim(),
                priceAdjustment: Value(priceAdj),
                isDefault: Value(isDefault),
                isActive: Value(active),
                sortOrder: Value(sort),
              ));
          return {
            'id': id,
            'groupId': groupId,
            'name': name.trim(),
            'priceAdjustment': priceAdj,
            'isDefault': isDefault,
            'isActive': active,
            'sortOrder': sort,
          };
        }
      case Cmd.updateModifierOption:
        {
          final id = pl['id'] as String?;
          if (id == null || id.isEmpty) {
            throw StateError('modifier option id required');
          }
          final exists = await (db.select(db.modifierOptions)
                ..where((t) => t.id.equals(id)))
              .getSingleOrNull();
          if (exists == null) throw StateError('modifier option not found');
          await (db.update(db.modifierOptions)..where((t) => t.id.equals(id)))
              .write(
            ModifierOptionsCompanion(
              name: pl['name'] == null
                  ? const Value.absent()
                  : Value((pl['name'] as String).trim()),
              groupId: pl['groupId'] == null
                  ? const Value.absent()
                  : Value(pl['groupId'] as String),
              priceAdjustment: pl['priceAdjustment'] == null
                  ? const Value.absent()
                  : Value(pl['priceAdjustment'] as int),
              isDefault: pl['isDefault'] == null
                  ? const Value.absent()
                  : Value(pl['isDefault'] as bool),
              isActive: pl['isActive'] == null
                  ? const Value.absent()
                  : Value(pl['isActive'] as bool),
              sortOrder: pl['sortOrder'] == null
                  ? const Value.absent()
                  : Value(pl['sortOrder'] as int),
            ),
          );
          final o = await (db.select(db.modifierOptions)
                ..where((t) => t.id.equals(id)))
              .getSingle();
          return {
            'id': o.id,
            'groupId': o.groupId,
            'name': o.name,
            'priceAdjustment': o.priceAdjustment,
            'isDefault': o.isDefault,
            'isActive': o.isActive,
            'sortOrder': o.sortOrder,
          };
        }
      case Cmd.deleteModifierOption:
        {
          final id = pl['id'] as String?;
          if (id == null || id.isEmpty) {
            throw StateError('modifier option id required');
          }
          await (db.select(db.modifierOptions)..where((t) => t.id.equals(id)))
              .getSingleOrNull();
          await (db.delete(db.modifierOptions)..where((t) => t.id.equals(id)))
              .go();
          return {'id': id, 'deleted': true};
        }
      case Cmd.linkModifierGroup:
        {
          final menuItemId = pl['menuItemId'] as String?;
          final modifierGroupId = pl['modifierGroupId'] as String?;
          if (menuItemId == null || modifierGroupId == null) {
            throw StateError('menuItemId and modifierGroupId required');
          }
          final mi = await (db.select(db.menuItems)
                ..where((t) => t.id.equals(menuItemId)))
              .getSingleOrNull();
          if (mi == null) throw StateError('menu item not found');
          final g = await (db.select(db.modifierGroups)
                ..where((t) => t.id.equals(modifierGroupId)))
              .getSingleOrNull();
          if (g == null) throw StateError('modifier group not found');
          final existing = await (db.select(db.menuItemModifierGroups)
                ..where((t) =>
                    t.menuItemId.equals(menuItemId) &
                    t.modifierGroupId.equals(modifierGroupId)))
              .getSingleOrNull();
          if (existing != null) {
            return {
              'menuItemId': menuItemId,
              'modifierGroupId': modifierGroupId,
              'linked': false
            };
          }
          await db
              .into(db.menuItemModifierGroups)
              .insert(MenuItemModifierGroupsCompanion.insert(
                menuItemId: menuItemId,
                modifierGroupId: modifierGroupId,
              ));
          return {
            'menuItemId': menuItemId,
            'modifierGroupId': modifierGroupId,
            'linked': true
          };
        }
      case Cmd.unlinkModifierGroup:
        {
          final menuItemId = pl['menuItemId'] as String?;
          final modifierGroupId = pl['modifierGroupId'] as String?;
          if (menuItemId == null || modifierGroupId == null) {
            throw StateError('menuItemId and modifierGroupId required');
          }
          await (db.delete(db.menuItemModifierGroups)
                ..where((t) =>
                    t.menuItemId.equals(menuItemId) &
                    t.modifierGroupId.equals(modifierGroupId)))
              .go();
          return {
            'menuItemId': menuItemId,
            'modifierGroupId': modifierGroupId,
            'unlinked': true
          };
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

  static const _validPrepStations = {'kitchen', 'drinks', 'direct'};

  String? _cleanPrepStation(Object? raw) {
    if (raw == null) return null;
    final v = '$raw'.trim();
    if (v.isEmpty || v == 'inherit') return null;
    if (!_validPrepStations.contains(v)) {
      throw StateError('invalid prep station');
    }
    return v;
  }

  Future<String> _effectiveStationForItem(MenuItem mi) async {
    final own = mi.prepStation;
    if (own != null && _validPrepStations.contains(own)) return own;
    final cat = await (db.select(db.categories)
          ..where((t) => t.id.equals(mi.categoryId)))
        .getSingleOrNull();
    final cs = cat?.prepStation ?? 'kitchen';
    return _validPrepStations.contains(cs) ? cs : 'kitchen';
  }

  Future<Map<String, String>> _itemPrepStations() async {
    final cats = await db.select(db.categories).get();
    final catStation = {for (final c in cats) c.id: c.prepStation};
    final items = await db.select(db.menuItems).get();
    return {
      for (final i in items)
        i.id: (i.prepStation != null &&
                _validPrepStations.contains(i.prepStation))
            ? i.prepStation!
            : (catStation[i.categoryId] ?? 'kitchen'),
    };
  }

  static const _handoverClaimTtl = Duration(minutes: 15);

  bool _hasOtherActiveClaim(Order o, String userId) {
    final by = o.claimedBy;
    final at = o.claimedAt;
    if (by == null || by.isEmpty || by == userId || at == null) return false;
    return DateTime.now().difference(at) < _handoverClaimTtl;
  }

  /// Keeps handover completion metadata in sync after serving items:
  /// - all non-cancelled lines `served` -> stamps handedOverBy/At and clears claim
  /// - otherwise -> clears handedOverAt (still awaiting lines) and optionally
  ///   refreshes the claim for [userId] when [claimToUser] is true.
  Future<void> _updateHandoverMeta(
    String orderId, {
    required String userId,
    required String userName,
    required DateTime now,
    bool claimToUser = false,
  }) async {
    final items = await (db.select(db.orderItems)
          ..where((t) => t.orderId.equals(orderId)))
        .get();
    final active = items.where((i) => i.status != 'cancelled').toList();
    final allServed =
        active.isNotEmpty && active.every((i) => i.status == 'served');
    if (allServed) {
      await (db.update(db.orders)..where((t) => t.id.equals(orderId))).write(
        OrdersCompanion(
          handedOverBy: Value(userId),
          handedOverByName: Value(userName),
          handedOverAt: Value(now),
          claimedBy: const Value(null),
          claimedByName: const Value(null),
          claimedAt: const Value(null),
          updatedAt: Value(now),
        ),
      );
    } else {
      await (db.update(db.orders)..where((t) => t.id.equals(orderId))).write(
        OrdersCompanion(
          handedOverAt: const Value(null),
          claimedBy: claimToUser ? Value(userId) : const Value.absent(),
          claimedByName: claimToUser ? Value(userName) : const Value.absent(),
          claimedAt: claimToUser ? Value(now) : const Value.absent(),
          updatedAt: Value(now),
        ),
      );
    }
  }

  Future<void> _requireOpen(String oid) async {
    final o = await (db.select(db.orders)..where((t) => t.id.equals(oid)))
        .getSingle();
    if (o.status != 'open') {
      throw StateError('order is ${o.status}, cannot modify');
    }
  }

  Future<Shift?> _activeManagerShift() async {
    final open = await (db.select(db.shifts)
          ..where((t) => t.closedAt.isNull())
          ..orderBy([(t) => OrderingTerm.desc(t.openedAt)]))
        .get();
    for (final sh in open) {
      final opener = await (db.select(db.users)
            ..where((t) => t.id.equals(sh.cashierId)))
          .getSingleOrNull();
      if (opener?.role == 'manager') return sh;
    }
    return null;
  }

  Future<Shift> _requireManagerShift() async {
    final sh = await _activeManagerShift();
    if (sh == null) throw StateError('manager shift required');
    return sh;
  }

  Future<String> _resolveShift(dynamic shiftId, String userId) async {
    if (shiftId is String && shiftId.isNotEmpty) {
      final sh = await (db.select(db.shifts)
            ..where((t) => t.id.equals(shiftId)))
          .getSingleOrNull();
      if (sh == null || sh.closedAt != null) {
        throw StateError('no open shift');
      }
      final opener = await (db.select(db.users)
            ..where((t) => t.id.equals(sh.cashierId)))
          .getSingleOrNull();
      if (opener?.role != 'manager') {
        throw StateError('manager shift required');
      }
      return sh.id;
    }
    return (await _requireManagerShift()).id;
  }

  /// Expenses/refunds must be attached to the active manager-opened shift.
  Future<String> _resolveExpenseShift(dynamic shiftId, String userId) async {
    if (shiftId is String && shiftId.isNotEmpty) {
      final sh = await (db.select(db.shifts)
            ..where((t) => t.id.equals(shiftId)))
          .getSingleOrNull();
      if (sh == null) throw StateError('shift not found');
      if (sh.closedAt != null) throw StateError('no open shift');
      final opener = await (db.select(db.users)
            ..where((t) => t.id.equals(sh.cashierId)))
          .getSingleOrNull();
      if (opener?.role != 'manager') {
        throw StateError('manager shift required');
      }
      return sh.id;
    }
    return (await _requireManagerShift()).id;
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
      final station = await _effectiveStationForItem(mi);
      final now = DateTime.now();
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
            status: Value(station == 'direct' ? 'ready' : 'pending'),
            readyAt: station == 'direct' ? Value(now) : const Value.absent(),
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
              ..where((t) =>
                  t.menuItemId.equals(mi.id) &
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
      inserted.add({
        'id': itemId,
        'menuItemId': mi.id,
        'prepStation': station,
      });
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

  Future<void> _runTestPrint(Map<String, dynamic> result) async {
    final pid = result['id'] as String?;
    void reportOk(bool ok, String? err) {
      if (!_printerAlerts.isClosed) {
        _printerAlerts.add({
          'printerId': pid,
          'testPrint': true,
          'ok': ok,
          if (err != null) 'error': err,
        });
      }
      broadcast(jsonEncode({
        'kind': 'event',
        'type': Evt.printerAlert,
        'payload': {
          'printerId': pid,
          'testPrint': true,
          'ok': ok,
          if (err != null) 'error': err,
        },
      }));
    }

    try {
      if (pid == null) throw StateError('printer not found');
      final pr = await (db.select(db.printers)..where((t) => t.id.equals(pid)))
          .getSingleOrNull();
      if (pr == null) throw StateError('printer not found');
      if (pr.type != 'network') {
        throw StateError('only network printers support direct test print');
      }
      final address = (pr.address ?? '').trim();
      if (address.isEmpty) throw StateError('printer address missing');
      final parts = address.split(':');
      final host = parts.first.trim();
      if (host.isEmpty) throw StateError('printer host missing');
      final port =
          parts.length > 1 ? int.tryParse(parts[1].trim()) ?? 9100 : 9100;
      final bytes = <int>[
        0x1B, 0x40, // init
        0x1B, 0x61, 1, // center
        0x1B, 0x45, 1, // bold on
        ...utf8.encode('PureSip POS\n'),
        0x1B, 0x45, 0, // bold off
        ...utf8.encode('${pr.name}\n'),
        ...utf8.encode('${DateTime.now()}\n\n\n'),
        0x1D, 0x56, 0, // cut
      ];
      final socket =
          await Socket.connect(host, port, timeout: const Duration(seconds: 4));
      try {
        socket.add(bytes);
        await socket.flush();
      } finally {
        await socket.close();
      }
      reportOk(true, null);
    } catch (e) {
      reportOk(false, _cleanErr(e));
    }
  }

  Future<void> _enqueuePrints(String type, Map<String, dynamic> result) async {
    if (type == Cmd.testPrinter) {
      await _runTestPrint(result);
      return;
    }
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final printers = await (db.select(db.printers)
              ..where((t) => t.isActive.equals(true)))
            .get();
        if (printers.isEmpty || result['id'] == null) return;
        final ps = PrintService(db, onFailed: _emitPrinterAlert);
        if (type == Cmd.printProforma) {
          final jobId = result['proformaJobId'] as String?;
          if (jobId != null) await ps.processQueue(jobId: jobId);
          return;
        }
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
          final prepStations = await _itemPrepStations();
          for (final raw in (result['insertedItems'] as List?) ?? const []) {
            final it = Map<String, dynamic>.from(raw as Map);
            final mi = await (db.select(db.menuItems)
                  ..where((t) => t.id.equals(it['menuItemId'] as String)))
                .getSingle();
            final cat = await (db.select(db.categories)
                  ..where((t) => t.id.equals(mi.categoryId)))
                .getSingleOrNull();
            final station = prepStations[mi.id] ?? 'kitchen';
            String? targetPrinter;
            if (station == 'direct') {
              // Counter items (market, cigarettes, cold drinks) never print to
              // the kitchen — they are grabbed and handed over directly.
              continue;
            } else if (station == 'drinks') {
              // Hot drinks / fresh juices go to the barista screen; only print
              // a prep ticket if the category has an explicit bar printer.
              final barPrinter = cat?.printerId;
              if (barPrinter == null || barPrinter.isEmpty) continue;
              targetPrinter = barPrinter;
            } else {
              targetPrinter = cat?.printerId ?? kpId;
            }
            byPrinter
                .putIfAbsent(targetPrinter, () => [])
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

  /// Binds the user currently logged in on the host Windows terminal so
  /// non-manager host-local commands (cashier/waiter/kds) pass device binding.
  void bindLocalUser(String userId) {
    _deviceUser['host'] = userId;
  }

  void unbindLocalUser() {
    _deviceUser.remove('host');
  }

  Future<Map<String, dynamic>> handleLocalCommand(
    Map<String, dynamic> m,
  ) async {
    final type = m['type'] as String?;
    if (type == null) {
      throw StateError('bad_request');
    }
    final payloadMap = m['payload'] is Map
        ? Map<String, dynamic>.from(m['payload'] as Map)
        : <String, dynamic>{};
    if (type == Cmd.login) {
      final identifier = (payloadMap['identifier'] as String?)?.trim() ?? '';
      final pin = payloadMap['pin'] as String? ?? '';
      if (identifier.isEmpty || pin.isEmpty) {
        throw StateError('invalid_credentials');
      }
      final user = await _auth.loginByIdentifier(identifier, pin);
      if (user == null) throw StateError('invalid_credentials');
      _deviceUser['host'] = user.id;
      return {'id': user.id, 'name': user.name, 'role': user.role};
    }
    final userId = m['userId'] as String?;
    if (userId == null) {
      throw StateError('bad_request');
    }
    if (!await _permitted(userId, type)) throw StateError('forbidden');
    // local host commands are bound to deviceId 'host'
    if (!await _deviceBound('host', userId)) {
      throw StateError('device_bound_user_mismatch');
    }
    final payload = payloadMap;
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
    broadcast(Msg.event(_eventForCommand(type), evId!, entity),
        eventId: evId, eventType: _eventForCommand(type));
    unawaited(_pushSnapshot());
    unawaited(_enqueuePrints(type, entity));
    return entity;
  }

  Future<void> _registerPending(
    WebSocketChannel ch,
    String deviceId, {
    bool forceNewCode = false,
  }) async {
    _pendingChannels[ch] = deviceId;
    final now = DateTime.now();
    final existing = _pairingCodes[deviceId];
    late final String code;
    late final DateTime expiry;
    if (!forceNewCode && existing != null && now.isBefore(existing.expiry)) {
      code = existing.code;
      expiry = existing.expiry;
    } else {
      code = (100000 + Random.secure().nextInt(900000)).toString();
      expiry = now.add(const Duration(minutes: 5));
      _pairingCodes[deviceId] = (code: code, expiry: expiry);
      _pairingFailures.remove(deviceId);
    }
    final minutesLeft = expiry.difference(now).inMinutes + 1;
    ch.sink.add(jsonEncode({
      'kind': 'pending',
      'pairingCode': code,
      'expiresInMinutes': minutesLeft < 1 ? 1 : minutesLeft,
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
              'handover',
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
      // Explicit re-pair requested by user (token lost or rotated): keep the
      // approved DB row and token intact until approveDevice writes the new
      // token, so refresh / storage loss never wipes approved sessions.
      if (m['repair'] == true) {
        _tokenHandoff.remove(dev.id);
        _pairingCodes.remove(dev.id);
        await _registerPending(ch, dev.id);
        return;
      }
      // Never wipe an approved device's token just because a client connected
      // with an empty or stale token (e.g. cleared browser storage).
      try {
        ch.sink.add(jsonEncode({
          'kind': 'token_rejected',
          'reason': (m['token'] == null || m['token'] == '')
              ? 'empty_token'
              : 'bad_token',
        }));
        ch.sink.close();
      } catch (_) {}
      return;
    }
    await (db.update(db.devices)..where((t) => t.id.equals(dev.id)))
        .write(DevicesCompanion(lastSeenAt: Value(DateTime.now())));
    final lastEventId = (m['lastEventId'] as int?) ?? 0;
    _syncSent[ch] = lastEventId;
    _tokenHandoff.remove(dev.id);
    var restoredUserId = '';
    final boundUserId = _deviceUser[dev.id];
    if (boundUserId != null) {
      final bu = await (db.select(db.users)
            ..where((t) => t.id.equals(boundUserId)))
          .getSingleOrNull();
      if (bu != null && bu.isActive) restoredUserId = bu.id;
    }
    _authed[ch] = (deviceId: dev.id, userId: restoredUserId);
    _authedRoles[ch] = (await _roleForUser(restoredUserId)) ?? '';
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
    final role = _authedRoles[ch] ??
        (await _roleForUser(_authed[ch]?.userId ?? '')) ??
        '';
    if (role.isEmpty) {
      ch.sink.add(jsonEncode({
        'kind': 'sync_complete',
        'lastEventId': lastEventId,
      }));
      return;
    }
    _authedRoles[ch] = role;
    final sent = _syncSent[ch] ?? 0;
    final from =
        force ? lastEventId : (lastEventId > sent ? lastEventId : sent);
    final rows = await (db.select(db.events)
          ..where((t) => t.id.isBiggerThanValue(from))
          ..orderBy([(t) => OrderingTerm.asc(t.id)]))
        .get();
    var lastSent = from;
    for (final e in rows) {
      if (!_canSeeEvent(e.type, role)) continue;
      try {
        ch.sink.add(Msg.event(
          e.type,
          e.id,
          jsonDecode(e.payloadJson) as Map<String, dynamic>,
        ));
        lastSent = e.id;
      } catch (err) {
        log('sync skip ${e.id}', error: err);
      }
    }
    _syncSent[ch] = lastSent;
    ch.sink.add(jsonEncode({
      'kind': 'sync_complete',
      'lastEventId': lastSent,
    }));
    await _pushSnapshot();
  }

  static bool _canSeeEvent(String eventType, String? role) {
    if (eventType == Evt.refundCreated || eventType == Evt.expenseUpdated) {
      return role == 'manager' || role == 'accountant';
    }
    return true;
  }

  void broadcast(String msg, {int? eventId, String? eventType}) {
    final dead = <WebSocketChannel>[];
    for (final ch in _authed.keys.toList()) {
      final userId = _authed[ch]?.userId ?? '';
      if (userId.isEmpty ||
          (eventType != null &&
              !_canSeeEvent(eventType, _authedRoles[ch] ?? ''))) {
        continue;
      }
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
    final cats = await (db.select(db.categories)
          ..orderBy([(c) => OrderingTerm.asc(c.sortOrder)]))
        .get();
    final prepStations = await _itemPrepStations();
    final orders = await db.select(db.orders).get();
    Future<Map<String, dynamic>> full(Order o) async {
      final its = await (db.select(db.orderItems)
            ..where((t) => t.orderId.equals(o.id)))
          .get();
      return await _orderJson(o, its, prepStations);
    }

    final pays = await db.select(db.payments).get();
    final refs = await db.select(db.refunds).get();
    final exps = await db.select(db.expenses).get();
    final printers = await db.select(db.printers).get();
    final settingsRows = await db.select(db.settings).get();
    final settingsMap = <String, dynamic>{};
    for (final s in settingsRows) {
      if (!_publicSettingKeys.contains(s.key)) continue;
      try {
        settingsMap[s.key] = jsonDecode(s.valueJson);
      } catch (_) {}
    }
    final activeMgrShift = await _activeManagerShift();
    return {
      'openShift': activeMgrShift == null
          ? null
          : {
              'id': activeMgrShift.id,
              'openedAt': activeMgrShift.openedAt.toIso8601String(),
              'openedBy': activeMgrShift.cashierId,
              'openingCash': activeMgrShift.openingCash,
            },
      'tables': [
        for (final t in tables)
          {
            'id': t.id,
            'name': t.name,
            'status': t.status,
            'area': t.area,
            'capacity': t.capacity,
          },
      ],
      'menuItems': [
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
          },
      ],
      'categories': [
        for (final c in cats)
          {
            'id': c.id,
            'name': c.name,
            'sortOrder': c.sortOrder,
            'printerId': c.printerId,
            'prepStation': c.prepStation,
          },
      ],
      'modifierGroups': [
        for (final g in await db.select(db.modifierGroups).get())
          {
            'id': g.id,
            'name': g.name,
            'minSelection': g.minSelection,
            'maxSelection': g.maxSelection,
            'isRequired': g.isRequired,
            'isActive': g.isActive,
          },
      ],
      'modifierOptions': [
        for (final o in await db.select(db.modifierOptions).get())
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
      'menuItemModifierGroups': [
        for (final l in await db.select(db.menuItemModifierGroups).get())
          {
            'menuItemId': l.menuItemId,
            'modifierGroupId': l.modifierGroupId,
          },
      ],
      'printers': [
        for (final pr in printers)
          {
            'id': pr.id,
            'name': pr.name,
            'type': pr.type,
            'address': pr.address,
            'isActive': pr.isActive,
          },
      ],
      'settings': settingsMap,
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

  static const _publicSettingKeys = {
    'restaurantName',
    'restaurantAddress',
    'restaurantPhone',
    'taxNumber',
    'receiptFooter',
    'currency',
    'defaultTaxRate',
    'servicePct',
    'serviceTaxable',
    'cashierPrinterId',
    'kitchenPrinterId',
    'taxMode',
    'maxDiscountPctForCashier',
  };

  static String? _trimOrNull(Object? v) {
    if (v is! String) return null;
    final t = v.trim();
    return t.isEmpty ? null : t;
  }

  static String? _cleanImageUrl(Object? v) {
    final s = _trimOrNull(v);
    if (s == null) return null;
    if (s.length > 900000) throw StateError('invalid image');
    return s;
  }

  static Map<String, dynamic> _safeLogPayload(Map<String, dynamic> pl) {
    if (pl['imageUrl'] is String && (pl['imageUrl'] as String).length > 80) {
      final copy = Map<String, dynamic>.from(pl);
      copy['imageUrl'] = '<image ${(pl['imageUrl'] as String).length} chars>';
      return copy;
    }
    return pl;
  }

  static String _cleanErr(Object e) =>
      '$e'.replaceFirst('Bad state: ', '').trim();

  Future<String?> _roleForUser(String userId) async {
    if (userId.isEmpty) return null;
    final u = await (db.select(db.users)..where((t) => t.id.equals(userId)))
        .getSingleOrNull();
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
    try {
      onSnapshotBuilt?.call(snap);
    } catch (e) {
      log('onSnapshotBuilt listener failed', error: e);
    }
    final dead = <WebSocketChannel>[];
    for (final entry in _authed.entries.toList()) {
      final ch = entry.key;
      if (entry.value.userId.isEmpty) continue;
      final role = _authedRoles[ch] ?? await _roleForUser(entry.value.userId);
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
    final now = DateTime.now();
    final activePairingIds = _pairingCodes.entries
        .where((e) => now.isBefore(e.value.expiry))
        .map((e) => e.key)
        .toSet();
    final all = await db.select(db.devices).get();
    final rows = all
        .where((d) => d.status == 'pending' || activePairingIds.contains(d.id))
        .toList();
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

  void _notifyPairingError(String deviceId, String message) {
    final key = message == 'pairing code expired'
        ? 'error.pairing_expired'
        : message == 'invalid pairing code'
            ? 'error.pairing_invalid'
            : message == 'pairing code locked'
                ? 'error.pairing_locked'
                : message;
    for (final e in _pendingChannels.entries
        .where((e) => e.value == deviceId)
        .toList()) {
      try {
        e.key.sink.add(jsonEncode({'kind': 'pairing_error', 'error': key}));
      } catch (_) {}
    }
  }

  Future<List<Map<String, dynamic>>> approvedDevices() async {
    final rows = await (db.select(db.devices)
          ..where((t) => t.status.equals('approved')))
        .get();
    return [
      for (final d in rows)
        {
          'id': d.id,
          'name': d.name,
          'role': d.role,
          'lastSeenAt': d.lastSeenAt?.toIso8601String(),
        }
    ];
  }

  Future<void> approveDevice(
    String id,
    String token, {
    String? pairingCode,
  }) async {
    final pc = _pairingCodes[id];
    if (pc == null) {
      _notifyPairingError(id, 'no pending pairing');
      throw StateError('no pending pairing');
    }
    if (DateTime.now().isAfter(pc.expiry)) {
      _pairingCodes.remove(id);
      _notifyPairingError(id, 'pairing code expired');
      throw StateError('pairing code expired');
    }
    if (pairingCode != pc.code) {
      final fails = (_pairingFailures[id] ?? 0) + 1;
      _pairingFailures[id] = fails;
      if (fails >= 5) {
        _pairingCodes.remove(id);
        _pairingFailures.remove(id);
        _notifyPairingError(id, 'pairing code locked');
        throw StateError('pairing code locked');
      }
      _notifyPairingError(id, 'invalid pairing code');
      throw StateError('invalid pairing code');
    }
    _pairingFailures.remove(id);
    final existing = await (db.select(db.devices)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (existing == null || existing.status != 'approved') {
      try {
        await _license.ensureDeviceSlotAvailable();
      } on StateError catch (e) {
        _notifyPairingError(id, e.message);
        rethrow;
      }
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
    _deviceUser.remove(id);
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
    _deviceUser.remove(id);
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
      case Cmd.testPrinter:
        return u.role == 'cashier' || u.role == 'manager';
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
        return ['chef', 'kds', 'waiter', 'cashier', 'manager'].contains(u.role);
      case Cmd.claimHandover:
      case Cmd.handoverOrder:
        return ['cashier', 'manager', 'waiter', 'handover'].contains(u.role);
      case Cmd.printProforma:
        return ['waiter', 'cashier', 'manager', 'handover'].contains(u.role);
      case Cmd.applyDiscount:
        return u.role == 'manager' || (u.role == 'cashier' && u.canDiscount);
      case Cmd.payOrder:
      case Cmd.openDrawer:
        return ['cashier', 'manager'].contains(u.role);
      case Cmd.openShift:
      case Cmd.closeShift:
        return u.role == 'manager';
      case Cmd.lookupBarcode:
      case Cmd.scanAddItem:
        return ['waiter', 'cashier', 'manager'].contains(u.role);
      case Cmd.stockIn:
      case Cmd.stockOut:
        return ['manager', 'accountant'].contains(u.role);
      case Cmd.createModifierGroup:
      case Cmd.updateModifierGroup:
      case Cmd.deleteModifierGroup:
      case Cmd.createModifierOption:
      case Cmd.updateModifierOption:
      case Cmd.deleteModifierOption:
      case Cmd.linkModifierGroup:
      case Cmd.unlinkModifierGroup:
        return u.role == 'manager';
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
