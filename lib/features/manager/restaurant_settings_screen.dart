import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bootstrap.dart';
import '../../core/settings/restaurant_info.dart';

class RestaurantSettingsScreen extends ConsumerStatefulWidget {
  const RestaurantSettingsScreen({super.key});

  @override
  ConsumerState<RestaurantSettingsScreen> createState() => _State();
}

class _State extends ConsumerState<RestaurantSettingsScreen> {
  final _c = {
    for (final k in ['name', 'address', 'phone', 'tax', 'footer'])
      k: TextEditingController(),
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final ctrl in _c.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final i = await RestaurantInfo.load(ref.read(databaseProvider));
    _c['name']!.text = i.name;
    _c['address']!.text = i.address;
    _c['phone']!.text = i.phone;
    _c['tax']!.text = i.taxNumber;
    _c['footer']!.text = i.receiptFooter;
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    try {
      await RestaurantInfo(
        name: _c['name']!.text,
        address: _c['address']!.text,
        phone: _c['phone']!.text,
        taxNumber: _c['tax']!.text,
        receiptFooter: _c['footer']!.text,
      ).save(
        ref.read(databaseProvider),
        ref.read(currentUserIdProvider) ?? 'unknown',
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('تم الحفظ')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('فشل الحفظ: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('بيانات المطعم')),
        body: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            TextField(
              controller: _c['name'],
              decoration: const InputDecoration(labelText: 'اسم المطعم'),
            ),
            TextField(
              controller: _c['address'],
              decoration: const InputDecoration(labelText: 'العنوان'),
            ),
            TextField(
              controller: _c['phone'],
              decoration: const InputDecoration(labelText: 'التليفون'),
            ),
            TextField(
              controller: _c['tax'],
              decoration: const InputDecoration(labelText: 'الرقم الضريبي'),
            ),
            TextField(
              controller: _c['footer'],
              decoration: const InputDecoration(labelText: 'تذييل الشيك'),
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: _save, child: const Text('حفظ')),
          ],
        ),
      );
}
