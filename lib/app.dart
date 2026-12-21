import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easy_localization/easy_localization.dart';
import 'features/setup/bootstrap_admin_screen.dart';
import 'features/setup/setup_screen.dart';
import 'core/license/license_gate.dart';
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
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _showSplash = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);
    if (_showSplash) return const SplashScreen();
    return LicenseGate(
      child: Consumer(
        builder: (context, ref, child) {
          final asyncBootstrap = ref.watch(bootstrapStatusProvider);
          return asyncBootstrap.when(
            data: (hasAdmin) {
              if (!hasAdmin) return const BootstrapAdminScreen();
              return MaterialApp(
                title: 'PureSip POS',
                debugShowCheckedModeBanner: false,
                localizationsDelegates: context.localizationDelegates,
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
                home: const SetupScreen(),
              );
            },
            loading: () => const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            ),
            error: (_, __) => MaterialApp(
              title: 'PureSip POS',
              debugShowCheckedModeBanner: false,
              home: const SetupScreen(),
            ),
          );
        },
      ),
    );
  }
}
