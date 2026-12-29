import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../network/ws_client.dart';
import '../session.dart';
import '../../features/auth/pin_screen.dart';
import '../../features/auth/auth_gate.dart'
    if (dart.library.js_interop) '../../features/auth/auth_gate_web.dart';

/// AppBar action that lets a logged-in user switch accounts on a shared screen
/// without pairing the device again.
class SessionActions extends ConsumerWidget {
  const SessionActions({super.key});

  void _logout(BuildContext context, WidgetRef ref) {
    final ws = ref.read(wsClientProvider);
    if (ws is WsClient) {
      ws.logoutSession();
    } else {
      nativeUnbindLocalUser(ref);
    }
    ref.read(currentUserIdProvider.notifier).state = null;
    ref.read(currentUserRoleProvider.notifier).state = null;
    if (!kIsWeb && context.mounted) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const PinScreen()),
        (_) => false,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userId = ref.watch(currentUserIdProvider);
    if (userId == null) return const SizedBox.shrink();
    return IconButton(
      tooltip: 'auth.switch_user'.tr(),
      onPressed: () => _logout(context, ref),
      icon: const Icon(Icons.logout),
    );
  }
}
