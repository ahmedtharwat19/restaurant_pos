import 'package:drift/drift.dart' hide Column;
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bootstrap.dart';
import '../../core/license/license_service.dart';
import '../../core/utils/toast.dart';
import '../../core/widgets/app_brand.dart';

class StaffScreen extends ConsumerStatefulWidget {
  const StaffScreen({super.key});

  @override
  ConsumerState<StaffScreen> createState() => _StaffScreenState();
}

class _StaffScreenState extends ConsumerState<StaffScreen> {
  String _q = '';

  String _suggestedId(List<User> users) {
    // Prefer the manager's ID as the branch/format reference (e.g. B001 -> B002).
    User? refUser;
    for (final u in users) {
      if (u.role == 'manager') {
        refUser = u;
        break;
      }
    }
    refUser ??= users.isNotEmpty ? users.first : null;
    final refId = (refUser?.id ?? 'B001').trim();
    final m = RegExp(r'^([A-Za-z]*?)(\d+)$').firstMatch(refId);
    final g1 = m?.group(1) ?? '';
    final g2 = m?.group(2) ?? '001';
    final prefix = g1.isNotEmpty ? g1 : 'B';
    final width = g2.length.clamp(3, 6);
    var maxNum = 0;
    final re = RegExp('^${RegExp.escape(prefix)}(\\d+)\$');
    for (final u in users) {
      final mm = re.firstMatch(u.id.trim());
      if (mm != null) {
        final n = int.tryParse(mm.group(1)!) ?? 0;
        if (n > maxNum) maxNum = n;
      }
    }
    if (maxNum == 0 && m != null) {
      maxNum = int.tryParse(m.group(2)!) ?? 0;
    }
    final next = (maxNum + 1).toString().padLeft(width, '0');
    return '$prefix$next'.toUpperCase();
  }

  Future<void> _upsertUser({User? existing}) async {
    final db = ref.read(databaseProvider);
    final allUsers = await (db.select(db.users)).get();
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final idCtrl =
        TextEditingController(text: existing?.id ?? _suggestedId(allUsers));
    final pinCtrl = TextEditingController();
    String role = existing?.role ?? 'cashier';
    bool canDiscount = existing?.canDiscount ?? false;
    bool canVoid = existing?.canVoid ?? false;
    bool isActive = existing?.isActive ?? true;
    final formKey = GlobalKey<FormState>();
    String? dialogError;

    if (!mounted) return;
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
                    controller: idCtrl,
                    enabled: existing == null,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: existing == null
                          ? 'staff.id'.tr()
                          : 'staff.id_readonly'.tr(),
                      hintText: 'staff.id_hint'.tr(),
                    ),
                    validator: (v) {
                      final value = (v ?? '').trim().toUpperCase();
                      if (existing == null) {
                        if (value.isEmpty) return 'staff.id_required'.tr();
                        if (!RegExp(r'^[A-Z]+[0-9]{2,}$').hasMatch(value)) {
                          return 'staff.id_format'.tr();
                        }
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 10),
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
                        value: 'handover',
                        child: Text('staff.role_handover'.tr()),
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
                  if (dialogError != null) ...[
                    const SizedBox(height: 8),
                    Text(dialogError!,
                        style: const TextStyle(color: Colors.red)),
                  ],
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
              onPressed: () async {
                if (!formKey.currentState!.validate()) return;
                final name = nameCtrl.text.trim();
                final id = idCtrl.text.trim().toUpperCase();
                final nameTaken = allUsers.any((u) =>
                    u.id != (existing?.id ?? '') &&
                    u.name.trim().toLowerCase() == name.toLowerCase());
                if (nameTaken) {
                  setLocal(() => dialogError = 'staff.name_exists'.tr());
                  return;
                }
                if (existing == null) {
                  final idTaken = allUsers.any(
                      (u) => u.id.trim().toUpperCase() == id.toUpperCase());
                  if (idTaken) {
                    setLocal(() => dialogError = 'staff.id_exists'.tr());
                    return;
                  }
                }
                Navigator.pop(ctx, true);
              },
              child: Text('common.save'.tr()),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;

    final auth = ref.read(authServiceProvider);
    final now = DateTime.now();
    final name = nameCtrl.text.trim();
    final pin = pinCtrl.text.trim();
    final id = idCtrl.text.trim().toUpperCase();

    if (existing == null) {
      try {
        await LicenseService(db).ensureUserSlotAvailable();
      } on StateError catch (e) {
        if (mounted) {
          AppToast.error(context, e.message.tr());
        }
        return;
      }
      await db.into(db.users).insert(
            UsersCompanion.insert(
              id: id,
              name: name,
              role: role,
              pinHash: await auth.hashPinAsync(id, pin),
              canDiscount: Value(canDiscount),
              canVoid: Value(canVoid),
              pinSalt: Value(id),
              isActive: const Value(true),
              updatedAt: now,
            ),
          );
    } else {
      // Prevent duplicate name on edit (race-safe enough for local single-db use).
      final dup = await (db.select(db.users)
            ..where((t) => t.name.equals(name))
            ..where((t) => t.id.isNotValue(existing.id)))
          .get();
      if (dup.isNotEmpty) {
        if (mounted) {
          AppToast.error(context, 'staff.name_exists'.tr());
        }
        return;
      }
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
                  await auth.hashPinAsync(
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
      AppToast.success(context, 'staff.saved'.tr());
      setState(() {});
    }
  }

  String _roleAr(String role) => switch (role) {
        'manager' => 'staff.role_manager'.tr(),
        'cashier' => 'staff.role_cashier'.tr(),
        'waiter' => 'staff.role_waiter'.tr(),
        'kds' => 'staff.role_kds'.tr(),
        'chef' => 'staff.role_chef'.tr(),
        'handover' => 'staff.role_handover'.tr(),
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
              )..orderBy([(t) => OrderingTerm.asc(t.name)]))
                  .watch(),
              builder: (context, snap) {
                var users = snap.data ?? const <User>[];
                if (_q.isNotEmpty) {
                  users = users
                      .where(
                        (u) =>
                            u.name.toLowerCase().contains(_q) ||
                            u.id.toLowerCase().contains(_q) ||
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
                          '${u.id} • ${_roleAr(u.role)} • ${u.isActive ? 'staff.active'.tr() : 'staff.inactive'.tr()}${u.canDiscount ? ' • ${'staff.can_discount'.tr()}' : ''}${u.canVoid ? ' • ${'staff.can_void'.tr()}' : ''}',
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
