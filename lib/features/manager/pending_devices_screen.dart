import 'dart:async';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../bootstrap.dart';
import '../../core/widgets/app_brand.dart';

class PendingDevicesScreen extends ConsumerStatefulWidget {
  const PendingDevicesScreen({super.key});
  @override
  ConsumerState<PendingDevicesScreen> createState() => _State();
}

class _State extends ConsumerState<PendingDevicesScreen> {
  List<Map<String, dynamic>> _items = [];
  StreamSubscription<void>? _sub;
  String? _err;
  @override
  void initState() {
    super.initState();
    _load();
    _sub = ref.read(hostServerProvider)?.deviceChanges.listen((_) => _load());
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final server = ref.read(hostServerProvider);
    if (server == null) {
      if (mounted) setState(() => _err = 'devices.host_only'.tr());
      return;
    }
    final items = await server.pendingDevices();
    if (mounted) setState(() => _items = items);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Row(children: [const AppLogo(size: 32), const SizedBox(width: 10), Text('devices.pending'.tr())])),
        body: _err != null
            ? Center(child: Text(_err!))
            : _items.isEmpty
                ? Center(child: Text('devices.none'.tr()))
                : ListView(children: [
                    for (final d in _items)
                      Card(
                        child: ListTile(
                          title: Text('${d['name']} (${d['role']})'),
                          subtitle: Text(
                              '${'devices.code'.tr()}: ${d['pairingCode'] ?? '—'} • '
                              '${d['connected'] == true ? 'devices.connected'.tr() : 'devices.disconnected'.tr()}'),
                          trailing:
                              Row(mainAxisSize: MainAxisSize.min, children: [
                            IconButton(
                              icon:
                                  const Icon(Icons.check, color: Colors.green),
                              tooltip: 'devices.approve'.tr(),
                              onPressed: d['pairingCode'] == null
                                  ? null
                                  : () async {
                                      try {
                                        await ref
                                            .read(hostServerProvider)!
                                            .approveDevice(d['id'] as String,
                                                const Uuid().v4(),
                                                pairingCode: d['pairingCode']
                                                    as String?);
                                        await _load();
                                      } on StateError catch (e) {
                                        if (mounted) {
                                          setState(() => _err = e.message.tr());
                                        }
                                      }
                                    },
                            ),
                            IconButton(
                              icon: const Icon(Icons.close, color: Colors.red),
                              tooltip: 'devices.reject'.tr(),
                              onPressed: () async {
                                await ref
                                    .read(hostServerProvider)!
                                    .revokeDevice(d['id'] as String);
                                await _load();
                              },
                            ),
                          ]),
                        ),
                      ),
                  ]),
      );
}
