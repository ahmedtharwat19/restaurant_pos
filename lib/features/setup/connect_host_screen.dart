import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../bootstrap.dart';
import '../../core/network/ws_client.dart';
import 'pairing_screen.dart';

class ConnectHostScreen extends ConsumerStatefulWidget {
  const ConnectHostScreen({super.key});

  @override
  ConsumerState<ConnectHostScreen> createState() => _State();
}

class _State extends ConsumerState<ConnectHostScreen> {
  final _host = TextEditingController();
  final _name = TextEditingController();
  String? _err;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  @override
  void dispose() {
    _host.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final p = await SharedPreferences.getInstance();
    _host.text = p.getString('host_address') ?? '192.168.1.10';
    _name.text = p.getString('device_name') ?? '';
    if (mounted) setState(() {});
  }

  String _roleCode(String r) => r.contains('KDS')
      ? 'kds'
      : r == 'ويتر'
          ? 'waiter'
          : r == 'مدير'
              ? 'manager'
              : r == 'محاسب'
                  ? 'accountant'
                  : 'cashier';

  Future<void> _connect() async {
    final host = _host.text.trim();
    if (host.isEmpty) {
      setState(() => _err = 'أدخل عنوان الكاشير (IP)');
      return;
    }
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      final p = await SharedPreferences.getInstance();
      var deviceId = p.getString('device_id');
      if (deviceId == null) {
        deviceId = const Uuid().v4();
        await p.setString('device_id', deviceId);
      }
      final name = _name.text.trim();
      await p.setString('host_address', host);
      await p.setString('device_name', name);
      final client = ref.read(wsClientProvider) as WsClient;
      await client.connect(
        host,
        8080,
        deviceId,
        p.getString('device_token') ?? '',
        name: name.isEmpty ? 'device' : name,
        role: _roleCode(p.getString('device_role') ?? ''),
      );
      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => PairingScreen(client: client)),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _err = 'تعذر الاتصال بالكاشير: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('الاتصال بالكاشير')),
        body: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            TextField(
              controller: _host,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: 'عنوان الكاشير (IP)'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              decoration:
                  const InputDecoration(labelText: 'اسم الجهاز (مثال: ويتر 1)'),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _busy ? null : _connect,
              child: Text(_busy ? 'جار الاتصال...' : 'اتصال'),
            ),
            if (_err != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _err!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      );
}
