import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/widgets/app_brand.dart';
import '../auth/pin_screen.dart';
import 'connect_host_screen.dart';

/// First run on Host = Bootstrap (restaurant name + first Admin + PIN).
/// NO default user / PIN ever.
class SetupScreen extends StatelessWidget {
  const SetupScreen({super.key});

  IconData _iconFor(String roleId) {
    if (roleId == 'cashier_host') return Icons.point_of_sale;
    if (roleId == 'kds') return Icons.kitchen_outlined;
    if (roleId == 'waiter') return Icons.room_service_outlined;
    if (roleId == 'manager') return Icons.admin_panel_settings_outlined;
    return Icons.calculate_outlined;
  }

  String _descFor(String roleId) {
    if (roleId == 'cashier_host') return 'setup.desc_cashier_host'.tr();
    if (roleId == 'kds') return 'setup.desc_kds'.tr();
    if (roleId == 'waiter') return 'setup.desc_waiter'.tr();
    if (roleId == 'manager') return 'setup.desc_manager'.tr();
    return 'setup.desc_accountant'.tr();
  }

  @override
  Widget build(BuildContext context) {
    final roles = [
      {'id': 'cashier_host', 'name': 'setup.role_cashier_host'.tr()},
      {'id': 'kds', 'name': 'setup.role_kds'.tr()},
      {'id': 'waiter', 'name': 'setup.role_waiter'.tr()},
      {'id': 'manager', 'name': 'setup.role_manager'.tr()},
      {'id': 'accountant', 'name': 'setup.role_accountant'.tr()},
    ];
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                const SizedBox(height: 20),
                const Center(child: AppLogo(size: 72, showWordmark: true)),
                const SizedBox(height: 28),
                Text(
                  'setup.choose_role'.tr(),
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFF1A2B3C),
                      ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  'setup.init_hint'.tr(),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey.shade700),
                ),
                const SizedBox(height: 24),
                LayoutBuilder(builder: (context, c) {
                  final wide = c.maxWidth > 700;
                  final children = [
                    for (final r in roles)
                      Card(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () async {
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setString(
                                'device_role', r['id'] as String);
                            if (context.mounted) {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      (r['id'] as String) == 'cashier_host'
                                          ? const PinScreen()
                                          : const ConnectHostScreen(),
                                ),
                              );
                            }
                          },
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Row(
                              children: [
                                Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    color: AppBrand.primary
                                        .withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Icon(_iconFor(r['id'] as String),
                                      color: AppBrand.primary),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(r['name'] as String,
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 15)),
                                      const SizedBox(height: 4),
                                      Text(_descFor(r['id'] as String),
                                          style: TextStyle(
                                              fontSize: 12,
                                              color: Colors.grey.shade700)),
                                    ],
                                  ),
                                ),
                                const Icon(Icons.arrow_forward_ios,
                                    size: 16, color: Color(0xFF8A97A5)),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ];
                  if (!wide) {
                    return Column(
                      children: [
                        for (final w in children)
                          Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: w),
                      ],
                    );
                  }
                  return Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      for (final w in children)
                        SizedBox(width: (c.maxWidth - 12) / 2, child: w),
                    ],
                  );
                }),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEAF2F5),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline, color: AppBrand.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'setup.client_waiting'.tr(),
                          style: TextStyle(
                              color: Colors.grey.shade800, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                const BrandFooter(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
