import 'dart:async';

import 'package:flutter/material.dart';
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
      if (mounted) setState(() => _err = 'هذه الشاشة متاحة على جهاز الخادم فقط');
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
          SnackBar(content: Text('تعذر الاعتماد: $e')),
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
          SnackBar(content: Text('تعذر الرفض: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('الأجهزة بانتظار الموافقة (${_items.length})')),
        body: _err != null
            ? Center(child: Text(_err!))
            : _items.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.devices_outlined, size: 56, color: Color(0xFF8A97A5)),
                          const SizedBox(height: 12),
                          const Text('لا توجد أجهزة بانتظار الموافقة', style: TextStyle(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 6),
                          Text('عند اتصال جهاز جديد سيظهر هنا مع كود الربط.', style: TextStyle(color: Colors.grey.shade700)),
                          const SizedBox(height: 16),
                          const BrandFooter(),
                        ],
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      for (final d in _items)
                        Card(
                          margin: const EdgeInsets.only(bottom: 10),
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            leading: Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(color: const Color(0xFFF2F6F8), borderRadius: BorderRadius.circular(10)),
                              child: const Icon(Icons.devices_other_outlined, color: AppBrand.primary),
                            ),
                            title: Text('${d['name']} (${d['role']})', style: const TextStyle(fontWeight: FontWeight.w600)),
                            subtitle: Text(
                              'الكود: ${d['pairingCode'] ?? '—'} • ${d['connected'] == true ? 'متصل الآن' : 'غير متصل'}',
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton.filledTonal(
                                  icon: const Icon(Icons.check),
                                  tooltip: 'موافقة',
                                  onPressed: d['pairingCode'] == null ? null : () => _approve(d),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  icon: const Icon(Icons.close, color: Colors.red),
                                  tooltip: 'رفض/إلغاء',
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
