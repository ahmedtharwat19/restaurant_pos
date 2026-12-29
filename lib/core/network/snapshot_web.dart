import 'dart:async';

import 'package:flutter/foundation.dart';

import '../session.dart';
import 'protocol.dart';
import 'snapshot_data.dart';
import 'ws_client.dart';

export 'snapshot_data.dart';

ValueNotifier<Map<String, dynamic>?>? liveSnapshot(dynamic client) {
  return client is WsClient ? client.snapshot : null;
}

/// Stream of direct test-print outcomes (`{ok: bool, error?: String}`).
Stream<Map<String, dynamic>>? testPrintEvents(dynamic client) {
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
  if (ws is! WsClient) return SnapshotData();
  final v = ws.snapshot.value;
  if (v != null) return SnapshotData.fromJson(v);
  final completer = Completer<SnapshotData>();
  void listen() {
    final value = ws.snapshot.value;
    if (value == null) {
      return;
    }
    ws.snapshot.removeListener(listen);
    if (!completer.isCompleted) {
      completer.complete(SnapshotData.fromJson(value));
    }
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
