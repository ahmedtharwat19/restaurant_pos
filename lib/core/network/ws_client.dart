import 'dart:async';
import 'dart:convert';
import 'dart:developer' show log;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'outbox.dart';
import 'protocol.dart';

class WsClient {
  final ValueNotifier<Map<String, dynamic>?> snapshot = ValueNotifier(null);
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
  bool _repairMode = false;
  bool pendingApproval = false;

  final Map<String, Completer<Map<String, dynamic>>> _pending = {};
  final ValueNotifier<bool> authenticated = ValueNotifier(false);
  final ValueNotifier<String?> pairingCode = ValueNotifier(null);
  final ValueNotifier<DateTime?> pairingExpiry = ValueNotifier(null);
  final ValueNotifier<String?> pairingError = ValueNotifier(null);
  final ValueNotifier<bool> tokenRejected = ValueNotifier(false);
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
    pairingError.dispose();
    tokenRejected.dispose();
    snapshot.dispose();
  }

  Future<void> connect(
    String host,
    int port,
    String deviceId,
    String token, {
    String? name,
    String? role,
    bool repair = false,
  }) async {
    _reconnectTimer?.cancel();
    await _sub?.cancel();
    _sub = null;
    try {
      await _ch?.sink.close();
    } catch (_) {}
    _ch = null;

    _revoked = false;
    tokenRejected.value = false;
    _host = host;
    _port = port;
    _deviceId = deviceId;
    _token = token;
    if (repair) _repairMode = true;
    if (token.isNotEmpty && !repair) _repairMode = false;
    _name = name ?? _name;
    _role = role ?? _role;

    final ch = WebSocketChannel.connect(Uri.parse('ws://$host:$port/ws'));
    _ch = ch;
    try {
      await ch.ready;
    } catch (e) {
      if (identical(_ch, ch)) {
        _ch = null;
        _scheduleReconnect();
      }
      return;
    }
    if (_disposed || !identical(_ch, ch)) {
      try {
        await ch.sink.close();
      } catch (_) {}
      return;
    }

    ch.sink.add(jsonEncode({
      'kind': 'hello',
      'deviceId': deviceId,
      'token': _token ?? '',
      'lastEventId': lastEventId,
      'pairingCode': pairingCode.value,
      'name': _name,
      'role': _role,
      if (_repairMode) 'repair': true,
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

  Future<void> repairPairing() async {
    if (_host == null || _deviceId == null || _disposed) return;
    _reconnectTimer?.cancel();
    tokenRejected.value = false;
    pairingError.value = null;
    _retry = 0;
    _repairMode = true;
    await connect(_host!, _port, _deviceId!, '',
        name: _name, role: _role, repair: true);
  }

  Future<void> _onMessage(WebSocketChannel ch, String raw) async {
    if (_disposed || !identical(_ch, ch)) return;
    final m = jsonDecode(raw) as Map<String, dynamic>;
    if (m['kind'] == 'ping') {
      try {
        ch.sink.add(jsonEncode({'kind': 'pong'}));
      } catch (_) {}
      clockOffset = DateTime.parse(m['serverTime'] as String)
          .difference(DateTime.now().toUtc());
      return;
    }
    if (m['serverTime'] != null) {
      clockOffset = DateTime.parse(m['serverTime'] as String)
          .difference(DateTime.now().toUtc());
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
      if (m['error'] != 'login_required') {
        await outbox.remove(reqId);
      }
      final c = _pending.remove(reqId);
      if (c != null && !c.isCompleted) {
        c.complete({'error': m['error'] ?? 'unknown'});
      }
      return;
    }
    if (m['kind'] == 'token_rejected') {
      authenticated.value = false;
      pairingCode.value = null;
      pairingError.value = null;
      tokenRejected.value = true;
      _reconnectTimer?.cancel();
      return;
    }
    if (m['kind'] == 'pairing_error') {
      pairingError.value = m['error'] as String?;
      return;
    }
    if (m['type'] == 'DEVICE_REVOKED') {
      _token = null;
      _revoked = true;
      _repairMode = false;
      authenticated.value = false;
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('device_token');
      if (_deviceId != null) {
        await prefs.remove('device_token_$_deviceId');
      }
    }
    if (m['kind'] == 'pending') {
      pendingApproval = true;
      authenticated.value = false;
      tokenRejected.value = false;
      pairingError.value = null;
      pairingCode.value = m['pairingCode'] as String?;
      pairingExpiry.value = DateTime.now()
          .add(Duration(minutes: (m['expiresInMinutes'] as int?) ?? 5));
    }
    if (m['kind'] == 'approved') {
      final newToken = m['token'] as String;
      _token = newToken;
      _repairMode = false;
      _revoked = false;
      pendingApproval = false;
      tokenRejected.value = false;
      pairingError.value = null;
      pairingCode.value = null;
      pairingExpiry.value = null;
      authenticated.value = false;
      _retry = 0;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('device_token', newToken);
      if (_deviceId != null) {
        await prefs.setString('device_id', _deviceId!);
        await prefs.setString('device_token_$_deviceId', newToken);
      }
      try {
        await ch.sink.close();
      } catch (_) {}
      if (!_ctrl.isClosed) _ctrl.add(m);
      unawaited(
          Future<void>.delayed(const Duration(milliseconds: 250), () async {
        if (_disposed || _revoked || _host == null || _deviceId == null) return;
        try {
          await connect(_host!, _port, _deviceId!, _token ?? '',
              name: _name, role: _role);
        } catch (e) {
          log('ws post-approve reconnect failed', error: e);
          _scheduleReconnect();
        }
      }));
      return;
    }
    if (m['kind'] == 'welcome') {
      pendingApproval = false;
      pairingError.value = null;
      _repairMode = false;
      tokenRejected.value = false;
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
    if (_revoked ||
        _disposed ||
        tokenRejected.value ||
        _host == null ||
        _deviceId == null) {
      return;
    }
    _reconnectTimer?.cancel();
    _retry++;
    final seconds = _retry >= 6 ? 60 : (1 << (_retry - 1));
    _reconnectTimer = Timer(Duration(seconds: seconds), () async {
      if (_revoked || _disposed || tokenRejected.value) return;
      try {
        await connect(_host!, _port, _deviceId!, _token ?? '',
            name: _name, role: _role);
      } catch (e) {
        log('ws reconnect failed', error: e);
        _scheduleReconnect();
      }
    });
  }

  void logoutSession() {
    sendRaw(jsonEncode({'kind': 'logout'}));
  }

  void sendRaw(String msg) {
    try {
      _ch?.sink.add(msg);
    } catch (e) {
      log('ws sendRaw failed', error: e);
    }
  }

  Future<Map<String, dynamic>> sendCommand(String msg, String requestId) async {
    final isLogin =
        (jsonDecode(msg) as Map<String, dynamic>)['type'] == Cmd.login;
    if (!isLogin) await outbox.enqueue(requestId, msg);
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
