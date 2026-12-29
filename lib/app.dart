import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easy_localization/easy_localization.dart';
import 'features/setup/bootstrap_admin_screen.dart';
import 'features/setup/setup_screen.dart';
import 'core/license/license_gate.dart';
import 'core/localization/app_localizations.dart';
import 'features/splash/splash_screen.dart';
import 'bootstrap.dart';

class RestaurantApp extends ConsumerStatefulWidget {
  const RestaurantApp({super.key});

  @override
  ConsumerState<RestaurantApp> createState() => _RestaurantAppState();
}

class _RestaurantAppState extends ConsumerState<RestaurantApp> {
  bool _showSplash = true;

  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(seconds: 6), () {
      if (mounted) setState(() => _showSplash = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);
    // MaterialApp must wrap the entire tree so EasyLocalization's delegate
    // loads at startup (including splash and license activation screens).
    return MaterialApp(
      title: 'PureSip POS',
      debugShowCheckedModeBanner: false,
      localizationsDelegates: appLocalizationDelegates(context),
      supportedLocales: context.supportedLocales,
      locale: context.locale,
      themeMode: themeMode,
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
      home: _showSplash
          ? const SplashScreen()
          : LicenseGate(
              child: Consumer(
                builder: (context, ref, child) {
                  final asyncBootstrap = ref.watch(bootstrapStatusProvider);
                  return asyncBootstrap.when(
                    data: (hasAdmin) => hasAdmin
                        ? const SetupScreen()
                        : const BootstrapAdminScreen(),
                    loading: () => const Scaffold(
                      body: Center(child: CircularProgressIndicator()),
                    ),
                    error: (_, __) => const SetupScreen(),
                  );
                },
              ),
            ),
    );
  }
}
