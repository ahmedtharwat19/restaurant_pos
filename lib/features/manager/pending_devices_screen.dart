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
  List<Map<String, dynamic>> _approved = [];
  StreamSubscription<void>? _sub;
  String? _err;
  String? _actionErr;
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
    final approved = await server.approvedDevices();
    if (mounted) {
      setState(() {
        _items = items;
        _approved = approved;
      });
    }
  }

  Future<void> _revoke(String id, String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('devices.revoke'.tr()),
        content: Text('devices.revoke_confirm'.tr(namedArgs: {'name': name})),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('common.cancel'.tr())),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('devices.revoke'.tr())),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(hostServerProvider)!.revokeDevice(id);
      setState(() => _actionErr = null);
      await _load();
    } on StateError catch (e) {
      if (mounted) setState(() => _actionErr = e.message.tr());
    }
  }

  @override
  Widget build(BuildContext context) {
    // ignore: avoid_print
    print('[PENDING_DEVICES] build');
    return Scaffold(
      appBar: AppBar(
          title: Row(children: [
        const AppLogo(size: 32),
        const SizedBox(width: 10),
        Text('devices.pending'.tr())
      ])),
      body: _err != null
          ? Center(child: Text(_err!))
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                if (_actionErr != null)
                  Card(
                    color: Colors.red.shade50,
                    child: ListTile(
                      leading:
                          const Icon(Icons.error_outline, color: Colors.red),
                      title: Text(_actionErr!,
                          style: const TextStyle(color: Colors.red)),
                      trailing: IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() => _actionErr = null),
                      ),
                    ),
                  ),
                Text('devices.pending'.tr(),
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                if (_items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text('devices.none'.tr()),
                  )
                else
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
                            icon: const Icon(Icons.check, color: Colors.green),
                            tooltip: 'devices.approve'.tr(),
                            onPressed: d['pairingCode'] == null
                                ? null
                                : () async {
                                    try {
                                      await ref
                                          .read(hostServerProvider)!
                                          .approveDevice(d['id'] as String,
                                              const Uuid().v4(),
                                              pairingCode:
                                                  d['pairingCode'] as String?);
                                      setState(() => _actionErr = null);
                                      await _load();
                                    } on StateError catch (e) {
                                      if (mounted) {
                                        setState(
                                            () => _actionErr = e.message.tr());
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
                const SizedBox(height: 20),
                Text('devices.approved'.tr(),
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Text('devices.approved_hint'.tr(),
                    style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 8),
                for (final d in _approved)
                  Card(
                    child: ListTile(
                      title: Text('${d['name']} (${d['role']})'),
                      subtitle: Text(d['id'] as String),
                      trailing: IconButton(
                        icon: const Icon(Icons.link_off, color: Colors.orange),
                        tooltip: 'devices.revoke'.tr(),
                        onPressed: () =>
                            _revoke(d['id'] as String, d['name'] as String),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
