import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/manager/menu_items_screen.dart';
import '../../features/manager/restaurant_settings_screen.dart';
import '../../features/pos/tables_screen.dart';
import '../session.dart';

/// Shared cross-links between the three management screens (Settings, Tables,
/// Menu items). Only rendered for managers, and web-safe (no native imports).
class ManagerNavBar extends ConsumerWidget {
  const ManagerNavBar({super.key, required this.current});

  /// One of `settings`, `tables`, `menu`.
  final String current;

  void _open(BuildContext context, String target) {
    if (target == current) return;
    final Widget page = switch (target) {
      'tables' => const TablesScreen(),
      'menu' => const MenuItemsScreen(),
      _ => const RestaurantSettingsScreen(),
    };
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => page),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(currentUserRoleProvider);
    if (role != 'manager') return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _btn(context, 'settings', Icons.settings_outlined,
              'settings.title'.tr()),
          _btn(context, 'tables', Icons.table_restaurant_outlined,
              'tables.title'.tr()),
          _btn(context, 'menu', Icons.restaurant_menu, 'menu_mgmt.title'.tr()),
        ],
      ),
    );
  }

  Widget _btn(BuildContext context, String id, IconData icon, String label) {
    final active = id == current;
    final style = ButtonStyle(
      visualDensity: VisualDensity.compact,
      padding: WidgetStatePropertyAll(
          const EdgeInsets.symmetric(horizontal: 14, vertical: 10)),
    );
    if (active) {
      return FilledButton.tonalIcon(
        onPressed: () {},
        icon: Icon(icon, size: 18),
        label: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
        style: style,
      );
    }
    return OutlinedButton.icon(
      onPressed: () => _open(context, id),
      icon: Icon(icon, size: 18),
      label: Text(label),
      style: style,
    );
  }
}
