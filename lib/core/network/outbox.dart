import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Persistent Outbox: survives app kill / Wi-Fi drop. Removed only on Host ack.
class Outbox {
  static const _k = 'outbox_v1';
  Future<void> _op = Future.value();

  Future<T> _serialized<T>(Future<T> Function() fn) {
    final next = _op.then((_) => fn());
    _op = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<Map<String, String>> _load() async {
    final p = await SharedPreferences.getInstance();
    return Map<String, String>.from(jsonDecode(p.getString(_k) ?? '{}') as Map);
  }

  Future<void> _save(Map<String, String> m) async =>
      (await SharedPreferences.getInstance()).setString(_k, jsonEncode(m));

  Future<void> enqueue(String id, String msg) => _serialized(() async {
        final m = await _load();
        m[id] = msg;
        await _save(m);
      });

  Future<void> remove(String id) => _serialized(() async {
        final p = await SharedPreferences.getInstance();
        final m =
            Map<String, String>.from(jsonDecode(p.getString(_k) ?? '{}') as Map);
        m.remove(id);
        await p.setString(_k, jsonEncode(m));
        await p.remove('attempts_$id');
      });

  Future<void> flush(void Function(String) send) => _serialized(() async {
        final p = await SharedPreferences.getInstance();
        final m =
            Map<String, String>.from(jsonDecode(p.getString(_k) ?? '{}') as Map);
        for (final e in m.entries) {
          final k = 'attempts_${e.key}';
          final n = (p.getInt(k) ?? 0) + 1;
          await p.setInt(k, n);
          if (n <= 20) send(e.value);
        }
      });
}
