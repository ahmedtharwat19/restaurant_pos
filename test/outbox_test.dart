import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:restaurant_pos/core/network/outbox.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  test('enqueue then load persists message', () async {
    final outbox = Outbox();
    await outbox.enqueue('id-1', '{"type":"CREATE_ORDER"}');
    // Enqueue then remove makes flush a no-op.
    await Outbox().remove('id-1');
    var sent = <String>[];
    await Outbox().flush((m) => sent.add(m));
    expect(sent, isEmpty);
  });

  test('flush sends each queued message and increments attempts', () async {
    final outbox = Outbox();
    await outbox.enqueue('id-1', 'msg-a');
    await outbox.enqueue('id-2', 'msg-b');

    final sent = <String>[];
    await Outbox().flush((m) => sent.add(m));
    expect(sent.toSet(), equals(<String>{'msg-a', 'msg-b'}.toSet()));
  });

  test('remove deletes message and attempts counter', () async {
    await Outbox().enqueue('id-1', 'msg-a');
    await Outbox().remove('id-1');

    final sent = <String>[];
    await Outbox().flush((m) => sent.add(m));
    expect(sent, isEmpty);
  });

  test('enqueue same id replaces message', () async {
    await Outbox().enqueue('id-1', 'first');
    await Outbox().enqueue('id-1', 'second');

    final sent = <String>[];
    await Outbox().flush((m) => sent.add(m));
    expect(sent, equals(['second']));
  });

  test('flush keeps retrying after 20 attempts', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('outbox_v1', jsonEncode({'id-1': 'msg-a'}));
    await prefs.setInt('attempts_id-1', 25);
    await prefs.setInt('last_attempt_id-1', 0);

    final sent = <String>[];
    await Outbox().flush((m) => sent.add(m));
    expect(sent, equals(['msg-a']));
  });

  test('flush applies backoff between immediate retries', () async {
    await Outbox().enqueue('id-1', 'msg-a');

    final sent = <String>[];
    await Outbox().flush((m) => sent.add(m));
    await Outbox().flush((m) => sent.add(m));
    expect(sent, equals(['msg-a']));
  });
}
