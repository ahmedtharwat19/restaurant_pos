import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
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
      k: TextEditingController()
  };
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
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
              receiptFooter: _c['footer']!.text)
          .save(ref.read(databaseProvider),
              ref.read(currentUserIdProvider) ?? 'unknown');
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('settings.saved'.tr())));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('${'settings.save_error'.tr()}: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // ignore: avoid_print
    print('[RESTAURANT_SETTINGS] build');
    return Scaffold(
        appBar: AppBar(title: Row(children: [const AppLogo(size: 32), const SizedBox(width: 10), Text('settings.title'.tr())])),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(padding: const EdgeInsets.all(24), children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('settings.restaurant_section'.tr(),
                            style: const TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        Text('settings.restaurant_section_hint'.tr(),
                            style: TextStyle(color: Colors.grey.shade700)),
                        const SizedBox(height: 18),
                        TextField(
                            controller: _c['name'],
                            decoration: InputDecoration(
                                labelText: 'settings.restaurant_name'.tr(),
                                prefixIcon:
                                    const Icon(Icons.storefront_outlined))),
                        const SizedBox(height: 12),
                        TextField(
                            controller: _c['address'],
                            decoration: InputDecoration(
                                labelText: 'settings.address'.tr(),
                                prefixIcon:
                                    const Icon(Icons.location_on_outlined))),
                        const SizedBox(height: 12),
                        TextField(
                            controller: _c['phone'],
                            decoration: InputDecoration(
                                labelText: 'settings.phone'.tr(),
                                prefixIcon: const Icon(Icons.phone_outlined))),
                        const SizedBox(height: 12),
                        TextField(
                            controller: _c['tax'],
                            decoration: InputDecoration(
                                labelText: 'settings.tax_number'.tr(),
                                prefixIcon:
                                    const Icon(Icons.receipt_long_outlined))),
                        const SizedBox(height: 12),
                        TextField(
                            controller: _c['footer'],
                            decoration: InputDecoration(
                                labelText: 'settings.receipt_footer'.tr(),
                                prefixIcon: const Icon(Icons.notes_outlined))),
                        const SizedBox(height: 18),
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: FilledButton.icon(
                              onPressed: _save,
                              icon: const Icon(Icons.save_outlined),
                              label: Text('common.save'.tr())),
                        ),
                      ]),
                ),
              ),
              const SizedBox(height: 12),
              const BrandFooter(),
            ]),
          ),
        ),
      );
}
}