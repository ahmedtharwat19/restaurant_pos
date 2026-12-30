import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bootstrap.dart';
import '../../core/license/license_model.dart';
import '../../core/license/license_service.dart';
import '../../core/utils/money.dart';
import '../../core/utils/toast.dart';
import '../../core/widgets/app_brand.dart';
import '../../core/widgets/language_button.dart';
import '../../core/widgets/session_actions.dart';
import '../accountant/audit_log_screen.dart';
import '../finance/finance_screen.dart';
import '../kds/kds_screen.dart';
import '../pos/mobile_scanner_screen.dart';
import '../pos/order_history_screen.dart';
import '../pos/print_queue_screen.dart';
import '../pos/pos_screen.dart';
import '../pos/shift_screen.dart';
import '../pos/tables_screen.dart';
import '../pos/takeaway_handover_screen.dart';
import '../setup/recipe_screen.dart';
import '../setup/stock_screen.dart';
import '../staff/staff_screen.dart';
import 'backup_restore_screen.dart';
import 'central_sync_screen.dart';
import 'menu_items_screen.dart';
import 'modifier_groups_screen.dart';
import 'pending_devices_screen.dart';
import 'restaurant_settings_screen.dart';

class ManagerScreen extends ConsumerStatefulWidget {
  const ManagerScreen({super.key});

  @override
  ConsumerState<ManagerScreen> createState() => _ManagerScreenState();
}

class _ManagerScreenState extends ConsumerState<ManagerScreen> {
  bool _loadingKpis = true;
  int _netSales = 0;
  int _openOrdersCount = 0;
  int _occupiedTables = 0;
  int _totalTables = 0;
  bool _managerShiftOpen = false;
  int _pendingDevicesCount = 0;
  LicenseData? _activeLicense;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadKpis();
    });
  }

  Future<void> _loadKpis() async {
    try {
      final db = ref.read(databaseProvider);
      final now = DateTime.now();
      final todayStart = DateTime(now.year, now.month, now.day);

      final pays = await (db.select(db.payments)
            ..where((t) => t.createdAt.isBiggerOrEqualValue(todayStart)))
          .get();
      final refunds = await (db.select(db.refunds)
            ..where((t) => t.createdAt.isBiggerOrEqualValue(todayStart)))
          .get();
      final gross = pays.fold<int>(0, (sum, p) => sum + p.amount);
      final refunded = refunds.fold<int>(0, (sum, r) => sum + r.amount);

      final openOrders = await (db.select(db.orders)
            ..where((t) => t.status.equals('open')))
          .get();

      final tables = await db.select(db.diningTables).get();
      final occupiedTables =
          tables.where((t) => t.status != 'available').length;

      final openShifts = await (db.select(db.shifts)
            ..where((t) => t.closedAt.isNull())
            ..orderBy([(t) => drift.OrderingTerm.desc(t.openedAt)]))
          .get();
      var managerShiftOpen = false;
      for (final sh in openShifts) {
        final u = await (db.select(db.users)
              ..where((t) => t.id.equals(sh.cashierId)))
            .getSingleOrNull();
        if (u?.role == 'manager') {
          managerShiftOpen = true;
          break;
        }
      }

      final pendingDevices = await (db.select(db.devices)
            ..where((t) => t.status.equals('pending')))
          .get();

      final license = await LicenseService(db).getActiveLicense();

      if (!mounted) return;
      setState(() {
        _netSales = gross - refunded;
        _openOrdersCount = openOrders.length;
        _occupiedTables = occupiedTables;
        _totalTables = tables.length;
        _managerShiftOpen = managerShiftOpen;
        _pendingDevicesCount = pendingDevices.length;
        _activeLicense = license;
        _loadingKpis = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingKpis = false);
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => page),
    );
    if (!mounted) return;
    await _loadKpis();
  }

  String get _licenseSummaryText {
    final lic = _activeLicense;
    if (lic == null) return 'license_error_not_activated'.tr();
    final userLimit = LicenseService.displayedUserLimit(lic);
    final deviceLimit = LicenseService.displayedDeviceLimit(lic);
    final parts = <String>[
      '${'manager.license_plan'.tr()}: ${lic.plan}',
      '${'manager.license_users'.tr()}: ${userLimit <= 0 ? 'manager.license_unlimited'.tr() : userLimit}',
      '${'manager.license_devices'.tr()}: ${deviceLimit <= 0 ? 'manager.license_unlimited'.tr() : deviceLimit}',
    ];
    if (lic.computedRemainingDays != null) {
      parts.add(
          '${'manager.license_remaining'.tr()}: ${lic.computedRemainingDays}');
    }
    return parts.join(' | ');
  }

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
                '${'manager.license_users'.tr()}: ${LicenseService.displayedUserLimit(license) <= 0 ? 'manager.license_unlimited'.tr() : LicenseService.displayedUserLimit(license)}',
              ),
              Text(
                '${'manager.license_devices'.tr()}: ${LicenseService.displayedDeviceLimit(license) <= 0 ? 'manager.license_unlimited'.tr() : LicenseService.displayedDeviceLimit(license)}',
              ),
              if (LicenseService.isLocalTestMode)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('manager.local_test_mode'.tr()),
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
    if (mounted) await _loadKpis();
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
        AppToast.error(context, 'license_error_invalid_code'.tr());
      }
      return;
    }

    final db = ref.read(databaseProvider);
    final activation = await LicenseService(db).activateFromBytes(bytes);
    if (!mounted) return;
    if (activation == 'ok') {
      AppToast.success(context, 'manager.license_activate_success'.tr());
      await _loadKpis();
    } else {
      AppToast.error(context, activation.tr());
    }
  }

  Future<void> _toggleTheme(ThemeMode themeMode) async {
    final next = themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    await ref.read(themeModeProvider.notifier).set(next);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isRtl = context.locale.languageCode.startsWith('ar');

    final destinationGroups = <List<_Destination>>[
      [
        _Destination(
          icon: Icons.point_of_sale,
          title: 'manager.open_pos'.tr(),
          subtitle: 'manager.pos_card_subtitle'.tr(),
          page: const PosScreen(),
        ),
        _Destination(
          icon: Icons.takeout_dining_outlined,
          title: 'manager.takeaway_handover'.tr(),
          subtitle: 'manager.takeaway_handover_subtitle'.tr(),
          page: const TakeawayHandoverScreen(),
        ),
        _Destination(
          icon: Icons.local_cafe_outlined,
          title: 'kds.drinks_title'.tr(),
          subtitle: 'manager.drinks_bar_subtitle'.tr(),
          page: const KdsScreen(initialStation: 'drinks'),
        ),
        _Destination(
          icon: Icons.schedule,
          title: 'manager.shifts'.tr(),
          subtitle: 'manager.shift_card_subtitle'.tr(),
          page: const ShiftScreen(),
        ),
        _Destination(
          icon: Icons.account_balance_wallet_outlined,
          title: 'finance.title'.tr(),
          subtitle: 'manager.finance_card_subtitle'.tr(),
          page: const FinanceScreen(),
        ),
        _Destination(
          icon: Icons.receipt_long_outlined,
          title: 'order_history.title'.tr(),
          subtitle: 'order_history.subtitle'.tr(),
          page: const OrderHistoryScreen(),
        ),
      ],
      [
        _Destination(
          icon: Icons.restaurant_menu,
          title: 'menu_mgmt.title'.tr(),
          subtitle: 'menu_mgmt.card_subtitle'.tr(),
          page: const MenuItemsScreen(),
        ),
        _Destination(
          icon: Icons.tune,
          title: 'modifier.title'.tr(),
          subtitle: 'modifier.subtitle'.tr(),
          page: const ModifierGroupsScreen(),
        ),
        _Destination(
          icon: Icons.menu_book_outlined,
          title: 'manager.costs_card_title'.tr(),
          subtitle: 'manager.costs_card_subtitle'.tr(),
          page: const RecipeScreen(),
        ),
        _Destination(
          icon: Icons.table_restaurant_outlined,
          title: 'tables.title'.tr(),
          subtitle: 'manager.tables_card_subtitle'.tr(),
          page: const TablesScreen(),
        ),
        _Destination(
          icon: Icons.people_outline,
          title: 'staff.title'.tr(),
          subtitle: 'manager.staff_card_subtitle'.tr(),
          page: const StaffScreen(),
        ),
      ],
      [
        _Destination(
          icon: Icons.settings_outlined,
          title: 'settings.title'.tr(),
          subtitle: 'manager.settings_card_subtitle'.tr(),
          page: const RestaurantSettingsScreen(),
        ),
        _Destination(
          icon: Icons.devices_other,
          title: 'manager.pending_devices'.tr(),
          subtitle: 'manager.devices_card_subtitle'.tr(),
          page: const PendingDevicesScreen(),
        ),
        _Destination(
          icon: Icons.sync,
          title: 'central.title'.tr(),
          subtitle: 'central.tile_subtitle'.tr(),
          page: const CentralSyncScreen(),
        ),
        _Destination(
          icon: Icons.backup_outlined,
          title: 'manager.backup_restore_title'.tr(),
          subtitle: 'manager.backup_restore_subtitle'.tr(),
          page: const BackupRestoreScreen(),
        ),
      ],
      [
        _Destination(
          icon: Icons.inventory_2_outlined,
          title: 'stock.title'.tr(),
          subtitle: 'manager.stock_card_subtitle'.tr(),
          page: const StockScreen(),
        ),
        _Destination(
          icon: Icons.print_outlined,
          title: 'print_queue.title'.tr(),
          subtitle: 'manager.print_queue_card_subtitle'.tr(),
          page: const PrintQueueScreen(),
        ),
        _Destination(
          icon: Icons.history_edu_outlined,
          title: 'audit_log.title'.tr(),
          subtitle: 'manager.audit_log_card_subtitle'.tr(),
          page: const AuditLogScreen(),
        ),
        _Destination(
          icon: Icons.qr_code_scanner_outlined,
          title: 'mobile_scanner.title'.tr(),
          subtitle: 'manager.scanner_card_subtitle'.tr(),
          page: const MobileScannerScreen(),
        ),
      ],
    ];

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: true,
        title: Row(
          children: [
            const AppLogo(size: 32),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'manager.dashboard_title'.tr(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'common.refresh'.tr(),
            onPressed: _loadKpis,
          ),
          const LanguageMenuButton(),
          const SessionActions(),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'manager.dashboard_subtitle'.tr(),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (_loadingKpis) ...[
                    const SizedBox(height: 10),
                    const LinearProgressIndicator(),
                  ],
                  const SizedBox(height: 16),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final cardWidth = ((constraints.maxWidth - 48) / 5)
                          .clamp(190.0, 280.0)
                          .toDouble();
                      return Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          _KpiCard(
                            width: cardWidth,
                            label: 'manager.kpi_net_sales'.tr(),
                            value: 'finance.amount_egp'.tr(namedArgs: {
                              'amount': Money.format(_netSales),
                            }),
                            subtitle: 'manager.kpi_subtitle_sales'.tr(),
                            icon: Icons.payments_outlined,
                          ),
                          _KpiCard(
                            width: cardWidth,
                            label: 'manager.kpi_open_orders'.tr(),
                            value: '$_openOrdersCount',
                            subtitle: 'manager.kpi_subtitle_orders'.tr(),
                            icon: Icons.receipt_long_outlined,
                            onTap: () => _open(const PosScreen()),
                          ),
                          _KpiCard(
                            width: cardWidth,
                            label: 'manager.kpi_tables'.tr(),
                            value: '$_occupiedTables / $_totalTables',
                            subtitle: 'manager.kpi_subtitle_tables'.tr(),
                            icon: Icons.table_restaurant_outlined,
                            onTap: () => _open(const TablesScreen()),
                          ),
                          _KpiCard(
                            width: cardWidth,
                            label: 'manager.kpi_shift'.tr(),
                            value: _managerShiftOpen
                                ? 'manager.kpi_shift_open'.tr()
                                : 'manager.kpi_shift_closed'.tr(),
                            subtitle: 'manager.kpi_subtitle_shift'.tr(),
                            icon: Icons.schedule_outlined,
                            onTap: () => _open(const ShiftScreen()),
                          ),
                          _KpiCard(
                            width: cardWidth,
                            label: 'manager.kpi_pending_devices'.tr(),
                            value: '$_pendingDevicesCount',
                            subtitle: 'manager.kpi_subtitle_devices'.tr(),
                            icon: Icons.devices_other_outlined,
                            onTap: () => _open(const PendingDevicesScreen()),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'manager.quick_actions'.tr(),
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final cardWidth = constraints.maxWidth >= 820
                          ? (constraints.maxWidth - 16) / 2
                          : constraints.maxWidth;
                      return Wrap(
                        spacing: 16,
                        runSpacing: 16,
                        children: [
                          for (final group in destinationGroups)
                            SizedBox(
                              width: cardWidth,
                              child: _buildDestinationCard(group, isRtl),
                            ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  Card(
                    elevation: 0,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: colorScheme.outlineVariant),
                    ),
                    child: Column(
                      children: [
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 4),
                          leading: Icon(
                            _activeLicense != null
                                ? Icons.verified_outlined
                                : Icons.info_outline,
                            color: colorScheme.primary,
                          ),
                          title: Text(
                            'manager.license_status'.tr(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            _licenseSummaryText,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style:
                                TextStyle(color: colorScheme.onSurfaceVariant),
                          ),
                          onTap: _showLicenseDialog,
                        ),
                        Divider(height: 1, color: colorScheme.outlineVariant),
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 4),
                          leading: Icon(Icons.upload_file_outlined,
                              color: colorScheme.primary),
                          title: Text(
                            'manager.activate_license_title'.tr(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            'manager.activate_license_subtitle'.tr(),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style:
                                TextStyle(color: colorScheme.onSurfaceVariant),
                          ),
                          onTap: _activateLicense,
                        ),
                        Divider(height: 1, color: colorScheme.outlineVariant),
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 4),
                          leading: Icon(
                            themeMode == ThemeMode.dark
                                ? Icons.light_mode
                                : Icons.dark_mode,
                            color: colorScheme.primary,
                          ),
                          title: Text(
                            'manager.dark_mode'.tr(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            themeMode == ThemeMode.dark
                                ? 'manager.switch_to_light'.tr()
                                : 'manager.switch_to_dark'.tr(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                TextStyle(color: colorScheme.onSurfaceVariant),
                          ),
                          trailing: Switch(
                            value: themeMode == ThemeMode.dark,
                            onChanged: (_) => _toggleTheme(themeMode),
                          ),
                          onTap: () => _toggleTheme(themeMode),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  const BrandFooter(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDestinationCard(List<_Destination> items, bool isRtl) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) Divider(height: 1, color: colorScheme.outlineVariant),
            ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              leading: Icon(items[i].icon, color: colorScheme.primary),
              title: Text(
                items[i].title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                items[i].subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colorScheme.onSurfaceVariant),
              ),
              trailing: Icon(
                isRtl ? Icons.chevron_left : Icons.chevron_right,
                color: colorScheme.onSurfaceVariant,
              ),
              onTap: () => _open(items[i].page),
            ),
          ],
        ],
      ),
    );
  }
}

class _Destination {
  const _Destination({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.page,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget page;
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({
    required this.width,
    required this.label,
    required this.value,
    required this.subtitle,
    required this.icon,
    this.onTap,
  });

  final double width;
  final String label;
  final String value;
  final String subtitle;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return SizedBox(
      width: width,
      child: Card(
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 18, color: colorScheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
