import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bootstrap.dart';
import '../../core/widgets/app_brand.dart';
import '../finance/finance_screen.dart';
import '../pos/pos_screen.dart';
import '../pos/shift_screen.dart';
import '../pos/tables_screen.dart';
import '../setup/recipe_screen.dart';
import '../staff/staff_screen.dart';
import 'pending_devices_screen.dart';
import 'restaurant_settings_screen.dart';

class ManagerScreen extends ConsumerStatefulWidget {
  const ManagerScreen({super.key});

  @override
  ConsumerState<ManagerScreen> createState() => _ManagerScreenState();
}

class _ManagerScreenState extends ConsumerState<ManagerScreen> {
  @override
  Widget build(BuildContext context) {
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
                      label: const Text('فتح نقطة البيع'),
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
                      'لوحة الإدارة',
                      style:
                          Theme.of(context).textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: const Color(0xFF1A2B3C),
                              ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'إدارة التشغيل اليومي والإعدادات والأجهزة من مكان واحد.',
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
                            title: 'نقطة البيع',
                            value: 'جاهزة',
                            subtitle: 'إنشاء الطلبات واستقبال الدفع',
                            icon: Icons.point_of_sale,
                            color: const Color(0xFF1F4E5F),
                          ),
                          _StatCard(
                            title: 'الوردية',
                            value: 'إدارة',
                            subtitle: 'فتح/إغلاق الوردية ومتابعة النقد',
                            icon: Icons.access_time,
                            color: const Color(0xFF2E7D5B),
                          ),
                          _StatCard(
                            title: 'الأجهزة',
                            value: 'مزامنة',
                            subtitle: 'موافقة الأجهزة ومراقبة الاتصال',
                            icon: Icons.devices_outlined,
                            color: const Color(0xFF7A5A2E),
                          ),
                          _StatCard(
                            title: 'الإعدادات',
                            value: 'المطعم',
                            subtitle: 'بيانات المطعم والفاتورة',
                            icon: Icons.settings_outlined,
                            color: const Color(0xFF5A4A8A),
                          ),
                          _StatCard(
                            title: 'الموظفون',
                            value: 'الصلاحيات',
                            subtitle: 'حسابات الكاشير والويتر والمطبخ',
                            icon: Icons.people_alt_outlined,
                            color: const Color(0xFF1D6A75),
                          ),
                          _StatCard(
                            title: 'المالية',
                            value: 'التقارير',
                            subtitle: 'مبيعات ومرتجعات ومصروفات',
                            icon: Icons.account_balance_wallet_outlined,
                            color: const Color(0xFFB26A00),
                          ),
                          _StatCard(
                            title: 'التكاليف والوصفات',
                            value: 'إدارة',
                            subtitle: 'مكونات الأصناف وربحية كل صنف',
                            icon: Icons.restaurant_menu,
                            color: const Color(0xFF2E7D5B),
                          ),
                          _StatCard(
                            title: 'الطاولات',
                            value: 'مباشر',
                            subtitle: 'حالة الطاولات والتحديث الفوري',
                            icon: Icons.table_restaurant_outlined,
                            color: const Color(0xFFB3261E),
                          ),
                        ],
                      );
                    }),
                    const SizedBox(height: 24),
                    Text('الإجراءات السريعة',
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
                            title: 'نقطة البيع',
                            subtitle: 'فتح شاشة الطلبات والكاشير',
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const PosScreen())),
                          ),
                          const Divider(height: 1),
                          _ActionTile(
                            icon: Icons.access_time,
                            title: 'الورديات',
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
                            title: 'الأجهزة المعلقة',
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
                            title: 'إعدادات المطعم',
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
                            title: 'الموظفون وحساباتهم',
                            subtitle: 'إضافة موظف، تعديل PIN، والصلاحيات',
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const StaffScreen())),
                          ),
                          const Divider(height: 1),
                          _ActionTile(
                            icon: Icons.account_balance_wallet_outlined,
                            title: 'المالية والتقارير',
                            subtitle:
                                'المبيعات، المرتجعات، المصروفات وحركات النقد',
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const FinanceScreen())),
                          ),
                          const Divider(height: 1),
                          _ActionTile(
                            icon: Icons.restaurant_menu,
                            title: 'التكاليف والوصفات',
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
                            title: 'حالة الطاولات',
                            subtitle:
                                'متاحة / مشغولة / محجوزة / تنظيف بشكل مباشر',
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const TablesScreen())),
                          ),
                          const Divider(height: 1),
                          _ActionTile(
                            icon: themeMode == ThemeMode.dark
                                ? Icons.light_mode
                                : Icons.dark_mode,
                            title: 'النمط الليلي',
                            subtitle:
                                themeMode == ThemeMode.dark
                                    ? 'التبديل إلى النمط الفاتح'
                                    : 'التبديل إلى النمط الليلي',
                            onTap: () async {
                              final next = themeMode == ThemeMode.dark
                                  ? ThemeMode.light
                                  : ThemeMode.dark;
                              await ref.read(themeModeProvider.notifier).set(next);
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
                                  const Text('التقارير والتحليلات',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 4),
                                  Text(
                                    'ملخص المبيعات والمرتجعات والمصروفات وحركات النقد متاح الآن في شاشة المالية.',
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
                                child: const Text('فتح المالية'),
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
