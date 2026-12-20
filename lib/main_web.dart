import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:restaurant_pos/core/localization/l10n.dart';
import 'package:restaurant_pos/core/network/outbox.dart';
import 'package:restaurant_pos/core/network/ws_client.dart';
import 'package:restaurant_pos/core/session.dart';
import 'package:restaurant_pos/features/accountant/accountant_screen.dart';
import 'package:restaurant_pos/features/kds/kds_screen.dart';
import 'package:restaurant_pos/features/waiter/waiter_screen.dart';

String _defaultUser(String role) => switch (role) {
      'kds' => 'kds-1',
      'accountant' => 'accountant-1',
      'cashier' => 'cashier-1',
      _ => 'waiter-1',
    };

class _WebApp extends ConsumerWidget {
  const _WebApp(
      {required this.role, required this.userId, required this.client});

  final String role;
  final String userId;
  final WsClient client;

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp(
        title: 'PureSip Web',
        localizationsDelegates: context.localizationDelegates,
        supportedLocales: context.supportedLocales,
        debugShowCheckedModeBanner: false,
        locale: context.locale,
        theme: ThemeData(
          useMaterial3: true,
          colorSchemeSeed: const Color(0xFF1F4E5F),
        ),
        home: _WebHome(role: role, userId: userId, client: client),
      );
}

class _WebHome extends ConsumerStatefulWidget {
  const _WebHome(
      {required this.role, required this.userId, required this.client});

  final String role;
  final String userId;
  final WsClient client;

  @override
  ConsumerState<_WebHome> createState() => _WebHomeState();
}

class _WebHomeState extends ConsumerState<_WebHome> {
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    widget.client.events.listen((m) {
      if (m['kind'] == 'welcome' || m['kind'] == 'approved') {
        setState(() => _ready = true);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(currentUserIdProvider.notifier).state = widget.userId;
      if (widget.client.authenticated.value) setState(() => _ready = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      final code = widget.client.pairingCode.value;
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(code == null
                  ? 'Connecting to host...'
                  : 'Waiting for approval\nPairing code: $code'),
            ],
          ),
        ),
      );
    }
    return switch (widget.role) {
      'kds' => const KdsScreen(),
      'accountant' => const AccountantScreen(),
      _ => const WaiterScreen(),
    };
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await EasyLocalization.ensureInitialized();
  final q = Uri.base.queryParameters;
  final role = q['role'] ?? 'waiter';
  final host = q['host'] ?? 'localhost';
  final deviceId =
      q['device'] ?? 'web-$role-${DateTime.now().millisecondsSinceEpoch}';
  final token = q['token'] ?? '';
  final userId = q['user'] ?? _defaultUser(role);
  final name = q['name'] ?? role;

  final client = WsClient(Outbox());
  await client.connect(host, 8080, deviceId, token, name: name, role: role);

  runApp(EasyLocalization(
    supportedLocales: L10n.supportedLocales,
    path: L10n.translationsPath,
    fallbackLocale: L10n.fallbackLocale,
    useOnlyLangCode: true,
    saveLocale: true,
    child: ProviderScope(
      overrides: [wsClientProvider.overrideWithValue(client)],
      child: _WebApp(role: role, userId: userId, client: client),
    ),
  ));
}
