import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bootstrap.dart';
import '../../core/license/license_service.dart';
import '../../core/widgets/app_brand.dart';
import '../finance/finance_screen.dart';
import '../pos/order_history_screen.dart';
import '../pos/pos_screen.dart';
import '../pos/shift_screen.dart';
import '../pos/tables_screen.dart';
import '../setup/recipe_screen.dart';
import '../staff/staff_screen.dart';
import 'backup_restore_screen.dart';
import 'central_sync_screen.dart';
import 'pending_devices_screen.dart';
import 'restaurant_settings_screen.dart';

class ManagerScreen extends ConsumerStatefulWidget {
  const ManagerScreen({super.key});

  @override
  ConsumerState<ManagerScreen> createState() => _ManagerScreenState();
}

class _ManagerScreenState extends ConsumerState<ManagerScreen> {
  Future<void> _showLicenseDialog() async {
    final db = ref.read(databaseProvider);
    final license = await LicenseService(db).getActiveLicense();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('manager.license_status'.tr()),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(license == null
                ? 'license_error_not_activated'.tr()
                : 'manager.license_active'.tr()),
            if (license != null) ...[
              const SizedBox(height: 12),
              Text('${'manager.license_plan'.tr()}: ${license.plan}'),
              Text(
                '${'manager.license_users'.tr()}: ${license.effectiveMaxUsers <= 0 ? 'manager.license_unlimited'.tr() : license.effectiveMaxUsers}',
              ),
              Text(
                '${'manager.license_devices'.tr()}: ${license.effectiveMaxDevices <= 0 ? 'manager.license_unlimited'.tr() : license.effectiveMaxDevices}',
              ),
              if (license.computedRemainingDays != null)
                Text(
                  '${'manager.license_remaining'.tr()}: ${license.computedRemainingDays}',
                ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('common.ok'.tr()),
          ),
        ],
      ),
    );
  }

  Future<void> _activateLicense() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['lic'],
    );
    if (result.isEmpty) return;
    final file = result.first;
    Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('license_error_invalid_code'.tr())),
        );
      }
      return;
    }

    final db = ref.read(databaseProvider);
    final activation = await LicenseService(db).activateFromBytes(bytes);
    if (!mounted) return;
    if (activation == 'ok') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('manager.license_activate_success'.tr())),
      );
      setState(() {});
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(activation.tr())),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // ignore: avoid_print
    print('[MANAGER_SCREEN] build');
    final themeMode = ref.watch(themeModeProvider);
    return Scaffold(
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Container(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(bottom: BorderSide(color: Color(0xFFE8ECEF))),
                ),
                child: Row(
                  children: [
                    const AppLogo(size: 48, showWordmark: true),
                    const Spacer(),
                    FilledButton.icon(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const PosScreen()),
                      ),
                      icon: const Icon(Icons.point_of_sale),
                      label: Text('manager.open_pos'.tr()),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.all(24),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'manager.dashboard_title'.tr(),
                      style:
                          Theme.of(context).textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: const Color(0xFF1A2B3C),
                              ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'manager.dashboard_subtitle'.tr(),
                      style: TextStyle(color: Colors.grey.shade700),
                    ),
                    const SizedBox(height: 20),
                    LayoutBuilder(builder: (context, c) {
                      final w = c.maxWidth;
                      final cross = w > 1100 ? 4 : (w > 700 ? 2 : 1);
                      final ratio = w > 700 ? 1.6 : 2.4;
                      return GridView.count(
                        crossAxisCount: cross,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        childAspectRatio: ratio,
                        children: [
                          _StatCard(
                            title: 'manager.pos_card_title'.tr(),
                            value: 'manager.pos_card_value'.tr(),
                            subtitle: 'manager.pos_card_subtitle'.tr(),
                            icon: Icons.point_of_sale,
                            color: const Color(0xFF1F4E5F),
                          ),
                          _StatCard(
                            title: 'manager.shift_card_title'.tr(),
                            value: 'manager.shift_card_value'.tr(),
                            subtitle: 'manager.shift_card_subtitle'.tr(),
                            icon: Icons.access_time,
                            color: const Color(0xFF2E7D5B),
                          ),
                          _StatCard(
                            title: 'manager.devices_card_title'.tr(),
                            value: 'manager.devices_card_value'.tr(),
                            subtitle: 'manager.devices_card_subtitle'.tr(),
                            icon: Icons.devices_outlined,
                            color: const Color(0xFF7A5A2E),
                          ),
                          _StatCard(
                            title: 'manager.settings_card_title'.tr(),
                            value: 'manager.settings_card_value'.tr(),
                            subtitle: 'manager.settings_card_subtitle'.tr(),
                            icon: Icons.settings_outlined,
                            color: const Color(0xFF5A4A8A),
                          ),
                          _StatCard(
                            title: 'manager.staff_card_title'.tr(),
                            value: 'manager.staff_card_value'.tr(),
                            subtitle: 'manager.staff_card_subtitle'.tr(),
                            icon: Icons.people_alt_outlined,
                            color: const Color(0xFF1D6A75),
                          ),
                          _StatCard(
                            title: 'manager.finance_card_title'.tr(),
                            value: 'manager.finance_card_value'.tr(),
                            subtitle: 'manager.finance_card_subtitle'.tr(),
                            icon: Icons.account_balance_wallet_outlined,
                            color: const Color(0xFFB26A00),
                          ),
                          _StatCard(
                            title: 'manager.costs_card_title'.tr(),
                            value: 'manager.costs_card_value'.tr(),
                            subtitle: 'manager.costs_card_subtitle'.tr(),
                            icon: Icons.restaurant_menu,
                            color: const Color(0xFF2E7D5B),
                          ),
                          _StatCard(
                            title: 'manager.tables_card_title'.tr(),
                            value: 'manager.tables_card_value'.tr(),
                            subtitle: 'manager.tables_card_subtitle'.tr(),
                            icon: Icons.table_restaurant_outlined,
                            color: const Color(0xFFB3261E),
                          ),
                        ],
                      );
                    }),
                    const SizedBox(height: 24),
                    Text('manager.quick_actions'.tr(),
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 12),
                    Card(
                      child: Column(
                        children: [
                          _ActionTile(
                            icon: Icons.point_of_sale,
                            title: 'manager.pos_card_title'.tr(),
                            subtitle: 'افتح شاشة الطلبات والكاشير',
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const PosScreen())),
                          ),
                          const Divider(height: 1),
                          _ActionTile(
                            icon: Icons.access_time,
                            title: 'manager.shifts'.tr(),
                            subtitle:
                                'فتح وردية جديدة أو إغلاق الوردية الحالية',
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const ShiftScreen())),
                          ),
                          const Divider(height: 1),
                          _ActionTile(
                            icon: Icons.devices_outlined,
                            title: 'manager.pending_devices'.tr(),
                            subtitle:
                                'مراجعة أجهزة الـ KDS/الويتر والموافقة عليها',
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) =>
                                        const PendingDevicesScreen())),
                          ),
                          const Divider(height: 1),
                          _ActionTile(
                            icon: Icons.storefront_outlined,
                            title: 'manager.restaurant_info'.tr(),
                            subtitle:
                                'اسم المطعم، العنوان، الهاتف، الضريبة، تذييل الفاتورة',
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) =>
                                        const RestaurantSettingsScreen())),
                          ),
                          const Divider(height: 1),
                          _ActionTile(
                            icon: Icons.people_alt_outlined,
                            title: 'manager.staff_card_title'.tr(),
                            subtitle: 'manager.staff_card_subtitle'.tr(),
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const StaffScreen())),
                          ),
                          const Divider(height: 1),
                          _ActionTile(
                            icon: Icons.account_balance_wallet_outlined,
                            title: 'manager.finance_card_title'.tr(),
                            subtitle: 'manager.finance_card_subtitle'.tr(),
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const FinanceScreen())),
                          ),
                          const Divider(height: 1),
                          _ActionTile(
                            icon: Icons.restaurant_menu,
                            title: 'manager.costs_card_title'.tr(),
                            subtitle:
                                'إدارة المكونات الخام ووصفات الأصناف وحساب الربحية',
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const RecipeScreen())),
                          ),
                          const Divider(height: 1),
                          _ActionTile(
                            icon: Icons.table_restaurant_outlined,
                            title: 'manager.tables_card_title'.tr(),
                            subtitle:
                                'متاحة / مشغولة / محجوزة / تنظيف بشكل مباشر',
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const TablesScreen())),
                          ),
                          const Divider(height: 1),
                          _ActionTile(
                            icon: Icons.history,
                            title: 'order_history.title'.tr(),
                            subtitle: 'order_history.subtitle'.tr(),
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) =>
                                        const OrderHistoryScreen())),
                          ),
                          const Divider(height: 1),
                          _ActionTile(
                            icon: Icons.cloud_sync_outlined,
                            title: 'central.title'.tr(),
                            subtitle: 'central.tile_subtitle'.tr(),
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => const CentralSyncScreen()),
                            ),
                          ),
                          const Divider(height: 1),
                          _ActionTile(
                            icon: Icons.backup_outlined,
                            title: 'manager.backup_restore_title'.tr(),
                            subtitle: 'manager.backup_restore_subtitle'.tr(),
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) =>
                                        const BackupRestoreScreen())),
                          ),
                          const Divider(height: 1),
                          _ActionTile(
                            icon: Icons.verified_outlined,
                            title: 'manager.activate_license_title'.tr(),
                            subtitle: 'manager.activate_license_subtitle'.tr(),
                            onTap: _activateLicense,
                          ),
                          const Divider(height: 1),
                          _ActionTile(
                            icon: Icons.info_outline,
                            title: 'manager.license_status'.tr(),
                            subtitle: 'manager.license_active'.tr(),
                            onTap: _showLicenseDialog,
                          ),
                          const Divider(height: 1),
                          _ActionTile(
                            icon: themeMode == ThemeMode.dark
                                ? Icons.light_mode
                                : Icons.dark_mode,
                            title: 'manager.dark_mode'.tr(),
                            subtitle: themeMode == ThemeMode.dark
                                ? 'manager.switch_to_light'.tr()
                                : 'manager.switch_to_dark'.tr(),
                            onTap: () async {
                              final next = themeMode == ThemeMode.dark
                                  ? ThemeMode.light
                                  : ThemeMode.dark;
                              await ref
                                  .read(themeModeProvider.notifier)
                                  .set(next);
                              if (mounted) setState(() {});
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: const Color(0xFFF3F6F8),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(Icons.insights_outlined,
                                  color: AppBrand.primary),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('manager.reports_analytics'.tr(),
                                      style: TextStyle(
                                          fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 4),
                                  Text(
                                    'manager.reports_desc'.tr(),
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey.shade700),
                                  ),
                                ],
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.only(left: 8),
                              child: FilledButton.tonal(
                                onPressed: () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                        builder: (_) => const FinanceScreen())),
                                child: Text('manager.open_finance'.tr()),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    const BrandFooter(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard(
      {required this.title,
      required this.value,
      required this.subtitle,
      required this.icon,
      required this.color});
  final String title;
  final String value;
  final String subtitle;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, color: color),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(title,
                      style:
                          TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                  const SizedBox(height: 2),
                  Text(value,
                      style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1A2B3C))),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(fontSize: 11, color: Colors.grey.shade600)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile(
      {required this.icon,
      required this.title,
      required this.subtitle,
      required this.onTap});
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      leading: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
            color: const Color(0xFFF2F6F8),
            borderRadius: BorderRadius.circular(10)),
        child: Icon(icon, color: AppBrand.primary),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle,
          style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
      trailing: const Icon(Icons.chevron_right, color: Color(0xFF8A97A5)),
      onTap: onTap,
    );
  }
}
