import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bootstrap.dart';
import '../../core/settings/restaurant_info.dart';
import '../../core/widgets/app_brand.dart';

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
            .showSnackBar(const SnackBar(content: Text('تم حفظ الإعدادات')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('تعذر الحفظ: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('إعدادات المطعم')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('بيانات المطعم والفاتورة',
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        Text('تظهر هذه البيانات على الإيصال المطبوع.',
                            style: TextStyle(color: Colors.grey.shade700)),
                        const SizedBox(height: 18),
                        TextField(
                          controller: _c['name'],
                          decoration: const InputDecoration(labelText: 'اسم المطعم', prefixIcon: Icon(Icons.storefront_outlined)),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _c['address'],
                          decoration: const InputDecoration(labelText: 'العنوان', prefixIcon: Icon(Icons.location_on_outlined)),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _c['phone'],
                          decoration: const InputDecoration(labelText: 'رقم الهاتف', prefixIcon: Icon(Icons.phone_outlined)),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _c['tax'],
                          decoration: const InputDecoration(labelText: 'الرقم الضريبي', prefixIcon: Icon(Icons.receipt_long_outlined)),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _c['footer'],
                          decoration: const InputDecoration(labelText: 'تذييل الفاتورة', prefixIcon: Icon(Icons.notes_outlined)),
                        ),
                        const SizedBox(height: 18),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save_outlined), label: const Text('حفظ')),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const BrandFooter(),
              ],
            ),
          ),
        ),
      );
}
