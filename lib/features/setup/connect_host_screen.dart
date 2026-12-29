import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../../bootstrap.dart';
import '../../core/network/ws_client.dart';
import '../../core/widgets/app_brand.dart';
import 'pairing_screen.dart';

class ConnectHostScreen extends ConsumerStatefulWidget {
  const ConnectHostScreen({super.key, this.targetRole});
  final String? targetRole;
  @override
  ConsumerState<ConnectHostScreen> createState() => _State();
}

class _State extends ConsumerState<ConnectHostScreen> {
  final _host = TextEditingController(), _name = TextEditingController();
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

  String _roleCode(String r) {
    if ([
      'kds',
      'cashier',
      'waiter',
      'manager',
      'accountant',
      'handover'
    ].contains(r)) {
      return r;
    }
    if (r.contains('KDS')) return 'kds';
    if (r == 'ويتر') return 'waiter';
    if (r == 'مدير') return 'manager';
    if (r == 'محاسب') return 'accountant';
    return 'cashier';
  }

  Future<void> _connect() async {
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
      await p.setString('host_address', _host.text.trim());
      await p.setString('device_name', _name.text.trim());
      final activeClient = ref.read(wsClientProvider);
      if (activeClient is! WsClient) {
        if (mounted) {
          setState(() => _err = 'connect.host_not_client'.tr());
        }
        return;
      }
      final client = activeClient;
      await client.connect(
          _host.text.trim(), 8080, deviceId, p.getString('device_token') ?? '',
          name: _name.text.trim().isEmpty ? 'device' : _name.text.trim(),
          role: _roleCode(p.getString('device_role') ?? ''));
      if (mounted) {
        Navigator.pushReplacement(
            context,
            MaterialPageRoute(
                builder: (_) => PairingScreen(
                    client: client, targetRole: widget.targetRole)));
      }
    } catch (e) {
      if (mounted) setState(() => _err = '${'connect.error'.tr()}: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          const AppLogo(size: 32),
          const SizedBox(width: 10),
          Text('connect.title'.tr()),
        ]),
      ),
      body: ListView(padding: const EdgeInsets.all(24), children: [
        TextField(
            controller: _host,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(labelText: 'connect.host_ip'.tr())),
        const SizedBox(height: 12),
        TextField(
            controller: _name,
            decoration: InputDecoration(labelText: 'connect.device_name'.tr())),
        const SizedBox(height: 20),
        FilledButton(
            onPressed: _busy ? null : _connect,
            child: Text(
                _busy ? 'connect.connecting'.tr() : 'connect.button'.tr())),
        if (_err != null)
          Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_err!,
                  style:
                      TextStyle(color: Theme.of(context).colorScheme.error))),
      ]),
    );
  }
}
