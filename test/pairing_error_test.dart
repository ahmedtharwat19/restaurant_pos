import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:restaurant_pos/core/db/app_database.dart';
import 'package:restaurant_pos/core/network/host_server.dart';

void main() {
  test(
      'pairing errors reach the pending device and approved devices can be revoked',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final server = HostServer(db);
    await server.start(port: 0);
    final ch =
        WebSocketChannel.connect(Uri.parse('ws://127.0.0.1:${server.port}/ws'));
    final messages = <Map<String, dynamic>>[];
    final sub = ch.stream.listen((raw) {
      messages.add(jsonDecode(raw as String) as Map<String, dynamic>);
    });
    Future<void> waitFor(String kind) async {
      for (var i = 0; i < 50; i++) {
        final found = messages.where((m) => m['kind'] == kind).toList();
        if (found.isNotEmpty) return;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      fail('did not receive $kind: $messages');
    }

    try {
      ch.sink.add(jsonEncode({
        'kind': 'hello',
        'deviceId': 'pair-test-device',
        'token': '',
        'name': 'Test Device',
        'role': 'waiter',
      }));
      await waitFor('pending');
      final code = messages
          .firstWhere((m) => m['kind'] == 'pending')['pairingCode'] as String;
      expect(code, matches(r'^\d{6}$'));

      await expectLater(
        server.approveDevice('pair-test-device', 'tok-1',
            pairingCode: '000000'),
        throwsStateError,
      );
      await waitFor('pairing_error');
      expect(
        messages.firstWhere((m) => m['kind'] == 'pairing_error')['error'],
        'error.pairing_invalid',
      );

      await server.approveDevice('pair-test-device', 'tok-1',
          pairingCode: code);
      await waitFor('approved');
      expect(
        (await server.approvedDevices()).map((d) => d['id']),
        contains('pair-test-device'),
      );

      await server.revokeDevice('pair-test-device');
      expect(
        (await server.approvedDevices()).map((d) => d['id']),
        isNot(contains('pair-test-device')),
      );
    } finally {
      await sub.cancel();
      await ch.sink.close();
      await server.stop();
      await db.close();
    }
  });
}
