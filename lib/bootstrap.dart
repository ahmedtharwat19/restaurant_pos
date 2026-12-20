import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/auth/auth_service.dart';
import 'core/db/app_database.dart';
import 'core/network/host_server.dart';
import 'core/network/outbox.dart';
import 'core/network/ws_client.dart';
import 'core/session.dart';

export 'core/session.dart';

final databaseProvider =
    Provider<AppDatabase>((ref) => throw UnimplementedError());
final hostServerProvider = Provider<HostServer?>((ref) => null);
final needsSetupProvider = StateProvider<bool>((ref) => false);

class LocalClient {
  LocalClient(this.server);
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
          ? 'ليس لديك صلاحية'
          : raw.contains('already has open shift')
              ? 'يوجد وردية مفتوحة بالفعل'
              : raw.contains('no open shift')
                  ? 'لا توجد وردية مفتوحة'
                  : raw.contains('payments required')
                      ? 'بيانات الدفع مطلوبة'
                      : raw.contains('pairing code expired')
                          ? 'انتهت صلاحية كود الربط'
                          : raw.contains('invalid pairing code')
                              ? 'كود الربط غير صحيح'
                              : raw.replaceFirst('Bad state: ', '');
      return {'error': friendly};
    }
  }
}

final authServiceProvider =
    Provider<AuthService>((ref) => AuthService(ref.watch(databaseProvider)));

Future<Widget> buildApp({required bool isHost}) async {
  final db = AppDatabase();
  final needsSetup = !await AuthService(db).hasAnyAdmin();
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
      needsSetupProvider.overrideWith((ref) => needsSetup),
      wsClientProvider
          .overrideWithValue(server != null ? LocalClient(server) : client),
    ],
    child: const RestaurantApp(),
  );
}
