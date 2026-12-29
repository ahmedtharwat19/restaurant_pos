import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bootstrap.dart';
import '../accountant/accountant_screen.dart';
import '../kds/kds_screen.dart';
import '../manager/manager_screen.dart';
import '../pos/pos_screen.dart';
import '../pos/takeaway_handover_screen.dart';
import '../waiter/waiter_screen.dart';

/// Native-only local login and post-login routing, isolated from the web build
/// so browser client screens do not pull in native `dart:io`/`dart:ffi` code.
Future<({String userId, String role})?> nativeLogin(
    WidgetRef ref, String identifier, String pin) async {
  final u =
      await ref.read(authServiceProvider).loginByIdentifier(identifier, pin);
  if (u == null) return null;
  ref.read(hostServerProvider)?.bindLocalUser(u.id);
  return (userId: u.id, role: u.role);
}

void nativeUnbindLocalUser(WidgetRef ref) {
  ref.read(hostServerProvider)?.unbindLocalUser();
}

Widget? screenForRole(String role) => switch (role) {
      'manager' => const ManagerScreen(),
      'accountant' => const AccountantScreen(),
      'kds' || 'chef' => const KdsScreen(),
      'waiter' => const WaiterScreen(),
      'handover' => const TakeawayHandoverScreen(),
      _ => const PosScreen(),
    };

Widget? screenForTarget(String target) => switch (target) {
      'cashier' || 'cashier_host' => const PosScreen(),
      'manager' => const ManagerScreen(),
      'kds' => const KdsScreen(),
      'drinks' => const KdsScreen(initialStation: 'drinks'),
      'waiter' => const WaiterScreen(),
      'accountant' => const AccountantScreen(),
      'handover' => const TakeawayHandoverScreen(),
      _ => null,
    };

bool canOpenTarget(String userRole, String target) {
  final t = target == 'cashier_host' ? 'cashier' : target;
  if (userRole == 'manager') return true;
  return switch (t) {
    'cashier' => userRole == 'cashier',
    'kds' || 'drinks' => userRole == 'kds' || userRole == 'chef',
    'waiter' => userRole == 'waiter',
    'accountant' => userRole == 'accountant',
    'handover' =>
      userRole == 'handover' || userRole == 'waiter' || userRole == 'cashier',
    _ => false,
  };
}
