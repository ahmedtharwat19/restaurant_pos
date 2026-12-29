import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Web clients always authenticate through the WebSocket host.
Future<({String userId, String role})?> nativeLogin(
        WidgetRef ref, String identifier, String pin) async =>
    null;

/// On web, `_WebHome` swaps to the selected role screen as soon as
/// `currentUserIdProvider` is set, so no extra navigation is needed here.
void nativeUnbindLocalUser(WidgetRef ref) {}

Widget? screenForRole(String role) => null;

Widget? screenForTarget(String target) => null;

bool canOpenTarget(String userRole, String target) => false;
