import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'core/localization/app_localizations.dart';
import 'core/utils/theme_mode.dart';
import 'core/localization/l10n.dart';
import 'core/network/outbox.dart';
import 'core/network/ws_client.dart';
import 'core/session.dart';
import 'core/utils/tab_storage.dart';
import 'core/widgets/app_brand.dart';
import 'features/accountant/accountant_screen.dart';
import 'features/pos/takeaway_handover_screen.dart';
import 'features/auth/pin_screen.dart';
import 'features/kds/kds_screen.dart';
import 'features/pos/web_cashier_screen.dart';
import 'features/waiter/waiter_screen.dart';

class _WebApp extends ConsumerWidget {
  const _WebApp({required this.role, required this.client});

  final String role;
  final WsClient client;

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp(
        title: 'web.title'.tr(),
        localizationsDelegates: appLocalizationDelegates(context),
        supportedLocales: context.supportedLocales,
        debugShowCheckedModeBanner: false,
        locale: context.locale,
        themeMode: ref.watch(themeModeProvider),
        theme: ThemeData(
          useMaterial3: true,
          colorSchemeSeed: const Color(0xFF1F4E5F),
          brightness: Brightness.light,
        ),
        darkTheme: ThemeData(
          useMaterial3: true,
          colorSchemeSeed: const Color(0xFF1F4E5F),
          brightness: Brightness.dark,
        ),
        home: _WebHome(role: role, client: client),
      );
}

class _WebHome extends ConsumerStatefulWidget {
  const _WebHome({required this.role, required this.client});

  final String role;
  final WsClient client;

  @override
  ConsumerState<_WebHome> createState() => _WebHomeState();
}

class _WebHomeState extends ConsumerState<_WebHome> {
  StreamSubscription<Map<String, dynamic>>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = widget.client.events.listen((e) {
      if (e['kind'] == 'approved' && mounted) {
        ref.read(currentUserIdProvider.notifier).state = null;
        ref.read(currentUserRoleProvider.notifier).state = null;
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: widget.client.authenticated,
      builder: (context, authed, _) {
        if (authed) {
          // `Consumer` gives ref.watch its own build scope (never call ref.watch
          // directly inside ValueListenableBuilder's callback).
          return Consumer(
            builder: (context, ref, _) {
              final userId = ref.watch(currentUserIdProvider);
              if (userId == null) return const PinScreen();
              final userRole =
                  ref.watch(currentUserRoleProvider) ?? widget.role;
              if (widget.role == 'handover' || userRole == 'handover') {
                return const TakeawayHandoverScreen();
              }
              if (widget.role == 'drinks' || widget.role == 'bar') {
                return const KdsScreen(initialStation: 'drinks');
              }
              return switch (userRole) {
                'kds' || 'chef' => const KdsScreen(),
                'accountant' => const AccountantScreen(),
                'cashier' || 'manager' => const WebCashierScreen(),
                _ => const WaiterScreen(),
              };
            },
          );
        }
        return _PairingGate(client: widget.client);
      },
    );
  }
}

class _PairingGate extends StatelessWidget {
  const _PairingGate({required this.client});

  final WsClient client;

  @override
  Widget build(BuildContext context) {
    const brand = Color(0xFF1F4E5F);
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F9),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Card(
            elevation: 0,
            color: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: const BorderSide(color: Color(0xFFE2E8EE)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: ValueListenableBuilder<String?>(
                valueListenable: client.pairingCode,
                builder: (context, code, _) {
                  return ValueListenableBuilder<bool>(
                    valueListenable: client.tokenRejected,
                    builder: (context, rejected, _) {
                      return ValueListenableBuilder<String?>(
                        valueListenable: client.pairingError,
                        builder: (context, pairingError, _) {
                          if (pairingError != null) {
                            return Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Center(child: AppLogo(size: 64)),
                                const SizedBox(height: 20),
                                const Icon(Icons.error_outline,
                                    size: 44, color: Colors.red),
                                const SizedBox(height: 12),
                                Text('pairing.failed'.tr(),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w800,
                                        color: brand)),
                                const SizedBox(height: 10),
                                Text(pairingError.tr(),
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                        fontSize: 14,
                                        color: Colors.grey.shade800)),
                                const SizedBox(height: 20),
                                FilledButton.icon(
                                  onPressed: client.repairPairing,
                                  icon: const Icon(Icons.sync),
                                  label: Text('web.repair_pairing'.tr()),
                                ),
                              ],
                            );
                          }
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Center(
                                  child: AppLogo(size: 64, showWordmark: true)),
                              const SizedBox(height: 24),
                              if (code != null) ...[
                                Text('pairing.title'.tr(),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w800,
                                        color: brand)),
                                const SizedBox(height: 14),
                                Text(code,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        fontSize: 48,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 8,
                                        color: brand)),
                                const SizedBox(height: 16),
                                Text('web.pairing_hint'.tr(),
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                        fontSize: 14,
                                        height: 1.5,
                                        color: Colors.grey.shade700)),
                                const SizedBox(height: 20),
                                Align(
                                  child: TextButton(
                                    onPressed: client.repairPairing,
                                    child: Text('web.repair_pairing'.tr()),
                                  ),
                                ),
                              ] else if (rejected) ...[
                                const Icon(Icons.link_off,
                                    size: 44, color: Colors.orange),
                                const SizedBox(height: 12),
                                Text('web.token_rejected'.tr(),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(fontSize: 14)),
                                const SizedBox(height: 18),
                                FilledButton.icon(
                                  onPressed: client.repairPairing,
                                  icon: const Icon(Icons.sync),
                                  label: Text('web.repair_pairing'.tr()),
                                ),
                              ] else ...[
                                const Center(
                                    child: CircularProgressIndicator()),
                                const SizedBox(height: 20),
                                Text('web.connecting'.tr(),
                                    textAlign: TextAlign.center,
                                    style:
                                        TextStyle(color: Colors.grey.shade700)),
                              ],
                            ],
                          );
                        },
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await EasyLocalization.ensureInitialized();

  final q = Uri.base.queryParameters;
  final role = q['role'] ?? 'waiter';
  // Connect back to the host that served this page (works both on
  // http://localhost:8080 and from LAN phones via http://<host-ip>:8080).
  final host =
      q['host'] ?? (Uri.base.host.isNotEmpty ? Uri.base.host : 'localhost');
  final portParam = int.tryParse(q['port'] ?? '');
  final port = portParam != null && portParam > 0
      ? portParam
      : (Uri.base.port > 0 ? Uri.base.port : 8080);

  // Stable per browser tab so a refresh never registers a new device or
  // clobbers the token of another open role tab.
  var deviceId = q['device'] ?? getTabSession('web_device_id');
  if (deviceId == null || deviceId.isEmpty) {
    deviceId = 'web-$role-${const Uuid().v4()}';
    setTabSession('web_device_id', deviceId);
  } else if (q['device'] != null) {
    setTabSession('web_device_id', deviceId);
  }

  final prefs = await SharedPreferences.getInstance();
  final perDeviceToken = prefs.getString('device_token_$deviceId');
  final legacyToken = prefs.getString('device_id') == deviceId
      ? prefs.getString('device_token')
      : null;
  final token = (perDeviceToken != null && perDeviceToken.isNotEmpty)
      ? perDeviceToken
      : (legacyToken != null && legacyToken.isNotEmpty)
          ? legacyToken
          : (q['token'] ?? '');

  final shortId =
      deviceId.length >= 4 ? deviceId.substring(deviceId.length - 4) : deviceId;
  final name = q['name'] ?? '$role-$shortId';

  final client = WsClient(Outbox());
  await client.connect(host, port, deviceId, token, name: name, role: role);

  final startLocale = await L10n.resolveStartLocale();

  runApp(EasyLocalization(
    supportedLocales: L10n.supportedLocales,
    path: L10n.translationsPath,
    fallbackLocale: L10n.fallbackLocale,
    startLocale: startLocale,
    useOnlyLangCode: true,
    useFallbackTranslations: true,
    saveLocale: true,
    child: ProviderScope(
      overrides: [wsClientProvider.overrideWithValue(client)],
      child: _WebApp(role: role, client: client),
    ),
  ));
}
