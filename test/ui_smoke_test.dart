import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:restaurant_pos/features/splash/splash_screen.dart';
import 'package:restaurant_pos/core/localization/l10n.dart';

void main() {
  setUpAll(() async {
    WidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  group('SplashScreen widget', () {
    testWidgets('builds with PureSip logo and translations', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(EasyLocalization(
        supportedLocales: L10n.supportedLocales,
        path: L10n.translationsPath,
        fallbackLocale: L10n.fallbackLocale,
        saveLocale: false,
        useOnlyLangCode: true,
        useFallbackTranslations: true,
        child: Builder(builder: (context) {
          return MaterialApp(
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            home: const SplashScreen(),
          );
        }),
      ));

      // الـ glow/loop في الـ Splash مستمر بالتصميم، فنضخّ إطارًا بعد انتهاء الـ intro
      // بدل pumpAndSettle اللي بيستنى توقف كل الـ animations.
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump(const Duration(milliseconds: 2100));

      expect(tester.takeException(), isNull);
      expect(find.byType(Image), findsNWidgets(4));
      expect(find.text('PureSip'), findsOneWidget);
      expect(find.text('Restaurant POS'), findsOneWidget);
    });
  });

  group('Translation keys', () {
    test('ar.json contains required keys', () {
      final data = jsonDecode(
        File('assets/translations/ar.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(data['app']['title'], isNotEmpty);
      expect(data['language_label'], isNotEmpty);
      expect(data['license_activation_title'], isNotEmpty);
      expect(data['language']['arabic'], isNotEmpty);
      expect(data['language']['english'], isNotEmpty);
    });

    test('en.json contains required keys', () {
      final data = jsonDecode(
        File('assets/translations/en.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(data['app']['title'], isNotEmpty);
      expect(data['language_label'], isNotEmpty);
      expect(data['license_activation_title'], isNotEmpty);
      expect(data['language']['arabic'], isNotEmpty);
      expect(data['language']['english'], isNotEmpty);
    });
  });
}
