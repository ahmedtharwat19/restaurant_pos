import 'package:drift/drift.dart' hide Column;
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../bootstrap.dart';
import '../../core/license/license_service.dart';
import '../../core/widgets/app_brand.dart';

class StaffScreen extends ConsumerStatefulWidget {
  const StaffScreen({super.key});

  @override
  ConsumerState<StaffScreen> createState() => _StaffScreenState();
}

class _StaffScreenState extends ConsumerState<StaffScreen> {
  String _q = '';

  Future<void> _upsertUser({User? existing}) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final pinCtrl = TextEditingController();
    String role = existing?.role ?? 'cashier';
    bool canDiscount = existing?.canDiscount ?? false;
    bool canVoid = existing?.canVoid ?? false;
    bool isActive = existing?.isActive ?? true;
    final formKey = GlobalKey<FormState>();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(
            existing == null ? 'staff.add_title'.tr() : 'staff.edit_title'.tr(),
          ),
          content: SizedBox(
            width: 420,
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: nameCtrl,
                    decoration: InputDecoration(labelText: 'staff.name'.tr()),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'staff.name_required'.tr()
                        : null,
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: role,
                    decoration: InputDecoration(labelText: 'staff.role'.tr()),
                    items: [
                      DropdownMenuItem(
                        value: 'manager',
                        child: Text('staff.role_manager'.tr()),
                      ),
                      DropdownMenuItem(
                        value: 'cashier',
                        child: Text('staff.role_cashier'.tr()),
                      ),
                      DropdownMenuItem(
                        value: 'waiter',
                        child: Text('staff.role_waiter'.tr()),
                      ),
                      DropdownMenuItem(
                        value: 'kds',
                        child: Text('staff.role_kds'.tr()),
                      ),
                      DropdownMenuItem(
                        value: 'accountant',
                        child: Text('staff.role_accountant'.tr()),
                      ),
                    ],
                    onChanged: (v) => setLocal(() => role = v ?? role),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: pinCtrl,
                    keyboardType: TextInputType.number,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: existing == null
                          ? 'staff.pin'.tr()
                          : 'staff.pin_new'.tr(),
                    ),
                    validator: (v) {
                      if (existing == null) {
                        if (v == null || v.trim().length < 4) {
                          return 'staff.pin_min_length'.tr();
                        }
                      } else if (v != null &&
                          v.isNotEmpty &&
                          v.trim().length < 4) {
                        return 'staff.pin_min_length'.tr();
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('staff.allow_discount'.tr()),
                    value: canDiscount,
                    onChanged: (v) => setLocal(() => canDiscount = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('staff.allow_void'.tr()),
                    value: canVoid,
                    onChanged: (v) => setLocal(() => canVoid = v),
                  ),
                  if (existing != null)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('staff.active_account'.tr()),
                      value: isActive,
                      onChanged: (v) => setLocal(() => isActive = v),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('common.cancel'.tr()),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState!.validate()) {
                  Navigator.pop(ctx, true);
                }
              },
              child: Text('common.save'.tr()),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;

    final db = ref.read(databaseProvider);
    final auth = ref.read(authServiceProvider);
    final now = DateTime.now();
    final name = nameCtrl.text.trim();
    final pin = pinCtrl.text.trim();

    if (existing == null) {
      try {
        await LicenseService(db).ensureUserSlotAvailable();
      } on StateError catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(e.message.tr())));
        }
        return;
      }
      final id = const Uuid().v4();
      await db
          .into(db.users)
          .insert(
            UsersCompanion.insert(
              id: id,
              name: name,
              role: role,
              pinHash: await auth.hashPin(id, pin),
              canDiscount: Value(canDiscount),
              canVoid: Value(canVoid),
              pinSalt: Value(id),
              isActive: const Value(true),
              updatedAt: now,
            ),
          );
    } else {
      await (db.update(db.users)..where((t) => t.id.equals(existing.id))).write(
        UsersCompanion(
          name: Value(name),
          role: Value(role),
          canDiscount: Value(canDiscount),
          canVoid: Value(canVoid),
          isActive: Value(isActive),
          pinHash: pin.isEmpty
              ? const Value.absent()
              : Value(
                  await auth.hashPin(
                    existing.pinSalt.isEmpty ? existing.id : existing.pinSalt,
                    pin,
                  ),
                ),
          updatedAt: Value(now),
          failedAttempts: pin.isEmpty ? const Value.absent() : const Value(0),
          lockedUntil: pin.isEmpty ? const Value.absent() : const Value(null),
        ),
      );
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('staff.saved'.tr())));
      setState(() {});
    }
  }

  String _roleAr(String role) => switch (role) {
    'manager' => 'staff.role_manager'.tr(),
    'cashier' => 'staff.role_cashier'.tr(),
    'waiter' => 'staff.role_waiter'.tr(),
    'kds' => 'staff.role_kds'.tr(),
    'chef' => 'staff.role_chef'.tr(),
    'accountant' => 'staff.role_accountant'.tr(),
    _ => role,
  };

  @override
  Widget build(BuildContext context) {
    // ignore: avoid_print
    print('[STAFF_SCREEN] build');
    final db = ref.watch(databaseProvider);
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          const AppLogo(size: 32),
          const SizedBox(width: 10),
          Text('staff.title'.tr()),
        ]),
        actions: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: FilledButton.icon(
              onPressed: () => _upsertUser(),
              icon: const Icon(Icons.person_add_alt_1),
              label: Text('staff.add_button'.tr()),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              decoration: InputDecoration(
                hintText: 'staff.search_hint'.tr(),
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
            ),
          ),
          Expanded(
            child: StreamBuilder<List<User>>(
              stream: (db.select(
                db.users,
              )..orderBy([(t) => OrderingTerm.asc(t.name)])).watch(),
              builder: (context, snap) {
                var users = snap.data ?? const <User>[];
                if (_q.isNotEmpty) {
                  users = users
                      .where(
                        (u) =>
                            u.name.toLowerCase().contains(_q) ||
                            _roleAr(u.role).contains(_q) ||
                            u.role.toLowerCase().contains(_q),
                      )
                      .toList();
                }
                if (users.isEmpty) {
                  return Center(child: Text('staff.empty'.tr()));
                }
                return ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: users.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final u = users[i];
                    return Card(
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: AppBrand.primary.withValues(
                            alpha: 0.1,
                          ),
                          child: Icon(
                            u.role == 'manager'
                                ? Icons.admin_panel_settings
                                : Icons.person_outline,
                            color: AppBrand.primary,
                          ),
                        ),
                        title: Text(
                          u.name,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${_roleAr(u.role)} • ${u.isActive ? 'staff.active'.tr() : 'staff.inactive'.tr()}${u.canDiscount ? ' • ${'staff.can_discount'.tr()}' : ''}${u.canVoid ? ' • ${'staff.can_void'.tr()}' : ''}',
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () => _upsertUser(existing: u),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          const BrandFooter(),
        ],
      ),
    );
  }
}
