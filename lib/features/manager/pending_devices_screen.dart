import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../bootstrap.dart';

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
      if (mounted) setState(() => _err = 'متاح على جهاز الكاشير فقط');
      return;
    }
    final items = await server.pendingDevices();
    if (mounted) setState(() => _items = items);
  }

  Future<void> _approve(Map<String, dynamic> d) async {
    try {
      await ref.read(hostServerProvider)!.approveDevice(
            d['id'] as String,
            const Uuid().v4(),
            pairingCode: d['pairingCode'] as String?,
          );
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('فشل الموافقة: $e')),
        );
      }
    }
  }

  Future<void> _revoke(Map<String, dynamic> d) async {
    try {
      await ref.read(hostServerProvider)!.revokeDevice(d['id'] as String);
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('فشل الرفض: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('أجهزة في الانتظار (${_items.length})')),
        body: _err != null
            ? Center(child: Text(_err!))
            : _items.isEmpty
                ? const Center(child: Text('لا توجد أجهزة في الانتظار'))
                : ListView(
                    children: [
                      for (final d in _items)
                        Card(
                          child: ListTile(
                            title: Text('${d['name']} (${d['role']})'),
                            subtitle: Text(
                              'كود: ${d['pairingCode'] ?? 'منتهي'} • ${d['connected'] == true ? 'متصل' : 'غير متصل'}',
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(
                                    Icons.check,
                                    color: Colors.green,
                                  ),
                                  tooltip: 'موافقة',
                                  onPressed: d['pairingCode'] == null
                                      ? null
                                      : () => _approve(d),
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.close,
                                    color: Colors.red,
                                  ),
                                  tooltip: 'رفض',
                                  onPressed: () => _revoke(d),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
      );
}
