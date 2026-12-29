import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:restaurant_pos/core/localization/app_localizations.dart';
import 'package:restaurant_pos/core/localization/l10n.dart';

import 'l10n_test_loader.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets('defaults are English fallback with en and ar supported',
      (_) async {
    expect(L10n.fallbackLocale, const Locale('en'));
    expect(L10n.supportedLocales,
        containsAll([const Locale('en'), const Locale('ar')]));
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets('explicit manual Arabic choice wins and refreshes legacy key',
      (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('en', 'US');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    SharedPreferences.setMockInitialValues({
      L10n.explicitLocaleKey: 'ar',
      'locale': 'en',
    });
    final locale = await L10n.resolveStartLocale();
    expect(locale, const Locale('ar'));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('locale'), 'ar');
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets('explicit manual English choice wins over Arabic device language',
      (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('ar', 'EG');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    SharedPreferences.setMockInitialValues({
      L10n.explicitLocaleKey: 'en',
      'locale': 'ar',
    });
    final locale = await L10n.resolveStartLocale();
    expect(locale, const Locale('en'));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('locale'), 'en');
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets(
      'no explicit choice follows device language and clears stale locale',
      (tester) async {
    final cases = <Locale, Locale>{
      const Locale('ar', 'EG'): const Locale('ar'),
      const Locale('en', 'US'): const Locale('en'),
      const Locale('fr', 'FR'): const Locale('en'),
      const Locale('de'): const Locale('en'),
    };
    for (final entry in cases.entries) {
      tester.platformDispatcher.localeTestValue = entry.key;
      SharedPreferences.setMockInitialValues({'locale': 'ar'});
      final locale = await L10n.resolveStartLocale();
      expect(locale, entry.value, reason: 'device ${entry.key}');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('locale'), isFalse,
          reason: 'stale auto-saved locale must be removed for ${entry.key}');
      expect(prefs.getString(L10n.explicitLocaleKey), isNull);
    }
    tester.platformDispatcher.clearLocaleTestValue();
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets('unknown explicit value is ignored and device language used',
      (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('fr', 'FR');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    SharedPreferences.setMockInitialValues({
      L10n.explicitLocaleKey: 'fr',
      'locale': 'ar',
    });
    final locale = await L10n.resolveStartLocale();
    expect(locale, const Locale('en'));
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets('applyUserLocale stores explicit choice and switches context',
      (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('en', 'US');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    SharedPreferences.setMockInitialValues({});

    late BuildContext captured;
    await tester.pumpWidget(EasyLocalization(
      supportedLocales: L10n.supportedLocales,
      path: L10n.translationsPath,
      assetLoader: const SyncJsonAssetLoader(),
      fallbackLocale: L10n.fallbackLocale,
      startLocale: await L10n.resolveStartLocale(),
      useOnlyLangCode: true,
      useFallbackTranslations: true,
      saveLocale: false,
      child: Builder(builder: (context) {
        return MaterialApp(
          locale: context.locale,
          supportedLocales: context.supportedLocales,
          localizationsDelegates: appLocalizationDelegates(context),
          home: Builder(builder: (homeContext) {
            captured = homeContext;
            return const SizedBox();
          }),
        );
      }),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await L10n.applyUserLocale(captured, const Locale('ar'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (Localizations.localeOf(captured).languageCode == 'ar' && i >= 3) {
        break;
      }
    }
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(L10n.explicitLocaleKey), 'ar');
    expect(captured.locale, const Locale('ar'));

    // Subsequent cold start follows the manual choice, not the en device.
    expect(await L10n.resolveStartLocale(), const Locale('ar'));
  }, timeout: const Timeout(Duration(seconds: 60)));
}
