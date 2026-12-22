import 'dart:async';
import 'dart:convert';
import 'dart:developer' show log;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'outbox.dart';

class WsClient {
  final ValueNotifier<Map<String,dynamic>?> snapshot = ValueNotifier(null);
  WsClient(this.outbox);
  final Outbox outbox;

  WebSocketChannel? _ch;
  StreamSubscription<dynamic>? _sub;
  Timer? _reconnectTimer;
  Future<void> _msgQueue = Future.value();

  Duration clockOffset = Duration.zero;
  int lastEventId = 0;
  String? _host, _deviceId, _token;
  int _port = 8080;
  int _retry = 0;
  bool _revoked = false;
  bool _disposed = false;
  bool pendingApproval = false;

  final Map<String, Completer<Map<String, dynamic>>> _pending = {};
  final ValueNotifier<bool> authenticated = ValueNotifier(false);
  final ValueNotifier<String?> pairingCode = ValueNotifier(null);
  final ValueNotifier<DateTime?> pairingExpiry = ValueNotifier(null);
  String? _name, _role;
  final _ctrl = StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get events => _ctrl.stream;
  DateTime get serverNow => DateTime.now().add(clockOffset);

  Future<void> dispose() async {
    _disposed = true;
    _revoked = true;
    _reconnectTimer?.cancel();
    await _sub?.cancel();
    try {
      await _ch?.sink.close();
    } catch (_) {}
    for (final c in _pending.values) {
      if (!c.isCompleted) c.complete({'error': 'disposed'});
    }
    _pending.clear();
    await _ctrl.close();
    authenticated.dispose();
    pairingCode.dispose();
    pairingExpiry.dispose();
  }

  Future<void> connect(
    String host,
    int port,
    String deviceId,
    String token, {
    String? name,
    String? role,
  }) async {
    _reconnectTimer?.cancel();
    await _sub?.cancel();
    try {
      await _ch?.sink.close();
    } catch (_) {}

    _revoked = false;
    _host = host;
    _port = port;
    _deviceId = deviceId;
    _token = token;
    _name = name ?? _name;
    _role = role ?? _role;

    final ch = WebSocketChannel.connect(Uri.parse('ws://$host:$port/ws'));
    _ch = ch;
    await ch.ready;

    ch.sink.add(jsonEncode({
      'kind': 'hello',
      'deviceId': deviceId,
      'token': token,
      'lastEventId': lastEventId,
      'pairingCode': pairingCode.value,
      'name': _name,
      'role': _role,
    }));

    _sub = ch.stream.listen(
      (raw) {
        _msgQueue = _msgQueue
            .then((_) => _onMessage(ch, raw as String))
            .catchError((Object e, StackTrace st) {
          log('ws message error', error: e, stackTrace: st);
        });
      },
      onError: (Object e, StackTrace st) {
        log('ws stream error', error: e, stackTrace: st);
        if (identical(_ch, ch)) _scheduleReconnect();
      },
      onDone: () {
        if (identical(_ch, ch)) _scheduleReconnect();
      },
    );

    await outbox.flush(sendRaw);
  }

  Future<void> _onMessage(WebSocketChannel ch, String raw) async {
    if (_disposed || !identical(_ch, ch)) return;
    final m = jsonDecode(raw) as Map<String, dynamic>;
    if (m['kind'] == 'ping') {
      try {
        ch.sink.add(jsonEncode({'kind': 'pong'}));
      } catch (_) {}
      clockOffset =
          DateTime.parse(m['serverTime'] as String).difference(DateTime.now().toUtc());
      return;
    }
    if (m['serverTime'] != null) {
      clockOffset =
          DateTime.parse(m['serverTime'] as String).difference(DateTime.now().toUtc());
    }
    if (m['eventId'] is int) lastEventId = m['eventId'] as int;
    if (m['kind'] == 'ack') {
      final reqId = m['requestId'] as String;
      await outbox.remove(reqId);
      final c = _pending.remove(reqId);
      if (c != null && !c.isCompleted) {
        c.complete(Map<String, dynamic>.from((m['result'] as Map?) ?? {}));
      }
      return;
    }
    if (m['kind'] == 'error' && m['requestId'] != null) {
      final reqId = m['requestId'] as String;
      await outbox.remove(reqId);
      final c = _pending.remove(reqId);
      if (c != null && !c.isCompleted) {
        c.complete({'error': m['error'] ?? 'unknown'});
      }
      return;
    }
    if (m['type'] == 'DEVICE_REVOKED') {
      _token = null;
      _revoked = true;
      authenticated.value = false;
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('device_token');
    }
    if (m['kind'] == 'pending') {
      pendingApproval = true;
      authenticated.value = false;
      pairingCode.value = m['pairingCode'] as String?;
      pairingExpiry.value = DateTime.now()
          .add(Duration(minutes: (m['expiresInMinutes'] as int?) ?? 5));
    }
    if (m['kind'] == 'approved') {
      _token = m['token'] as String;
      pendingApproval = false;
      pairingCode.value = null;
      pairingExpiry.value = null;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('device_token', _token!);
      await prefs.setString('device_id', _deviceId!);
      try {
        await ch.sink.close();
      } catch (_) {}
      return;
    }
    if (m['kind'] == 'welcome') {
      pendingApproval = false;
      authenticated.value = true;
      pairingCode.value = null;
      pairingExpiry.value = null;
      _retry = 0;
    }
    if (m['kind'] == 'snapshot') {
      snapshot.value = Map<String, dynamic>.from(m);
    }
    if (!_ctrl.isClosed) _ctrl.add(m);
  }

  void _scheduleReconnect() {
    if (_revoked || _disposed || _host == null || _deviceId == null) return;
    _reconnectTimer?.cancel();
    _retry++;
    final seconds = _retry >= 6 ? 60 : (1 << _retry);
    _reconnectTimer = Timer(Duration(seconds: seconds), () async {
      if (_revoked || _disposed) return;
      try {
        await connect(_host!, _port, _deviceId!, _token ?? '');
      } catch (e) {
        log('ws reconnect failed', error: e);
        _scheduleReconnect();
      }
    });
  }

  void sendRaw(String msg) {
    try {
      _ch?.sink.add(msg);
    } catch (e) {
      log('ws sendRaw failed', error: e);
    }
  }

  Future<Map<String, dynamic>> sendCommand(String msg, String requestId) async {
    await outbox.enqueue(requestId, msg);
    final completer = Completer<Map<String, dynamic>>();
    _pending[requestId] = completer;
    sendRaw(msg);
    try {
      return await completer.future.timeout(
        const Duration(seconds: 15),
        onTimeout: () => {'error': 'timeout'},
      );
    } finally {
      _pending.remove(requestId);
    }
  }
}
