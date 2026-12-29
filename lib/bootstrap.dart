import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
export 'core/auth/auth_service.dart';
import 'core/db/app_database.dart';
export 'core/db/app_database.dart';
import 'core/license/license_service.dart';
import 'core/network/host_server.dart';
import 'core/network/outbox.dart';
import 'core/network/ws_client.dart';
import 'core/printing/print_service.dart';
import 'core/session.dart';

export 'core/session.dart';

final hostServerProvider = Provider<HostServer?>((ref) => null);

final printServiceProvider = Provider<PrintService?>((ref) => null);

class LocalClient {
  LocalClient(this.server) {
    server.onSnapshotBuilt = (snap) {
      snapshot.value = snap;
    };
    server.buildSnapshot().then((snap) {
      snapshot.value ??= snap;
    }).catchError((_) {});
  }
  final HostServer server;
  final ValueNotifier<Map<String, dynamic>?> snapshot = ValueNotifier(null);

  Future<Map<String, dynamic>> sendCommand(String msg, String requestId) async {
    try {
      final result = await server
          .handleLocalCommand(jsonDecode(msg) as Map<String, dynamic>);
      try {
        snapshot.value = await server.buildSnapshot();
      } catch (e, st) {
        debugPrint('local snapshot failed: $e');
        debugPrintStack(stackTrace: st);
      }
      return result;
    } catch (e) {
      final raw = '$e';
      final friendly = raw.contains('forbidden')
          ? 'error.no_permission'.tr()
          : raw.contains('manager shift required')
              ? 'shift.manager_shift_required'.tr()
              : raw.contains('already has open shift')
                  ? 'shift.already_open'.tr()
                  : raw.contains('no open shift')
                      ? 'shift.no_open_shift'.tr()
                      : raw.contains('payments required')
                          ? 'error.payments_required'.tr()
                          : raw.contains('pairing code expired')
                              ? 'error.pairing_expired'.tr()
                              : raw.contains('invalid pairing code')
                                  ? 'error.pairing_invalid'.tr()
                                  : raw.replaceFirst('Bad state: ', '');
      return {'error': friendly};
    }
  }
}

final themeModeProvider =
    StateNotifierProvider<ThemeModeNotifier, ThemeMode>((ref) {
  return ThemeModeNotifier();
});

class ThemeModeNotifier extends StateNotifier<ThemeMode> {
  ThemeModeNotifier() : super(ThemeMode.system) {
    _load();
  }

  static const _key = 'theme_mode_v1';

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    final v = p.getString(_key);
    state = switch (v) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }

  Future<void> set(ThemeMode mode) async {
    state = mode;
    final p = await SharedPreferences.getInstance();
    await p.setString(
        _key,
        switch (mode) {
          ThemeMode.light => 'light',
          ThemeMode.dark => 'dark',
          _ => 'system',
        });
  }
}

Future<Widget> buildApp({required bool isHost}) async {
  final db = AppDatabase();
  LicenseService.instance = LicenseService(db);
  HostServer? server;
  WsClient? client;
  if (isHost) {
    server = HostServer(db);
    await server.start();
  } else {
    client = WsClient(Outbox());
  }
  return ProviderScope(
    overrides: [
      databaseProvider.overrideWithValue(db),
      hostServerProvider.overrideWithValue(server),
      printServiceProvider.overrideWithValue(PrintService(db)),
      wsClientProvider
          .overrideWithValue(server != null ? LocalClient(server) : client),
    ],
    child: const RestaurantApp(),
  );
}
