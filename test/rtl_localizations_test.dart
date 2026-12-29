import 'dart:ui' as ui;

import 'package:easy_localization/easy_localization.dart' as ez;
import 'package:flutter/widgets.dart' as fw;
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' as mui;
import 'package:restaurant_pos/core/localization/app_localizations.dart';
import 'package:restaurant_pos/core/localization/l10n.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'l10n_test_loader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'flutter_localizations-only delegates fail on Arabic material_ui TextField',
      (tester) async {
    final prevOnError = fw.FlutterError.onError;
    final details = <fw.FlutterErrorDetails>[];
    fw.FlutterError.onError = (d) => details.add(d);
    addTearDown(() => fw.FlutterError.onError = prevOnError);

    await tester.pumpWidget(
      mui.MaterialApp(
        locale: const fw.Locale('ar'),
        supportedLocales: const [fw.Locale('ar'), fw.Locale('en')],
        localizationsDelegates: const [
          // ignore: deprecated_member_use
          fl.GlobalMaterialLocalizations.delegate,
          fl.GlobalWidgetsLocalizations.delegate,
          // ignore: deprecated_member_use
          fl.GlobalCupertinoLocalizations.delegate,
        ],
        home: const mui.Scaffold(body: mui.TextField()),
      ),
    );
    for (var i = 0; i < 20 && details.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    fw.FlutterError.onError = prevOnError;

    expect(details, isNotEmpty);
    expect(
      details.any(
        (d) => d.exceptionAsString().contains('MaterialLocalizations'),
      ),
      isTrue,
      reason: 'Expected material_ui MaterialLocalizations failure, got: '
          '${details.map((e) => e.exceptionAsString()).join(' | ')}',
    );
  }, timeout: const Timeout(Duration(seconds: 60)));

  testWidgets(
      'appLocalizationDelegates support Arabic RTL and L10n persists manual locale',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{'locale': 'ar'});
    tester.platformDispatcher.localeTestValue = const fw.Locale('en');
    addTearDown(() => tester.platformDispatcher.clearLocaleTestValue());

    // Without an explicit choice, legacy auto-saved Arabic is cleared and the
    // device language (English here) wins.
    final deviceEn = await L10n.resolveStartLocale();
    expect(deviceEn.languageCode, 'en');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('locale'), isNull);

    // Arabic device language defaults to Arabic when no explicit choice exists.
    tester.platformDispatcher.localeTestValue = const fw.Locale('ar');
    expect((await L10n.resolveStartLocale()).languageCode, 'ar');
    tester.platformDispatcher.localeTestValue = const fw.Locale('en');

    late fw.BuildContext homeCtx;
    await tester.pumpWidget(
      ez.EasyLocalization(
        supportedLocales: L10n.supportedLocales,
        path: L10n.translationsPath,
        assetLoader: const SyncJsonAssetLoader(),
        fallbackLocale: L10n.fallbackLocale,
        startLocale: L10n.english,
        useOnlyLangCode: true,
        saveLocale: false,
        child: fw.Builder(
          builder: (context) => mui.MaterialApp(
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: appLocalizationDelegates(context),
            home: fw.Builder(
              builder: (ctx) {
                homeCtx = ctx;
                final isAr = ctx.locale.languageCode.startsWith('ar');
                return mui.Scaffold(
                  appBar: mui.AppBar(title: const fw.Text('Locale test')),
                  body: mui.Column(
                    children: [
                      mui.Text(isAr ? 'مرحبا' : 'Hello'),
                      const mui.TextField(),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.takeException(), isNull);
    expect(find.text('Hello'), findsOneWidget);
    expect(
      mui.Directionality.of(tester.element(find.byType(mui.Scaffold))),
      ui.TextDirection.ltr,
    );

    await L10n.applyUserLocale(homeCtx, const fw.Locale('ar'));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('مرحبا').evaluate().isNotEmpty && i >= 3) break;
    }

    expect(tester.takeException(), isNull);
    expect(find.text('مرحبا'), findsOneWidget);
    expect(find.byType(mui.TextField), findsOneWidget);
    expect(
      mui.Directionality.of(tester.element(find.byType(mui.Scaffold))),
      ui.TextDirection.rtl,
    );

    expect(prefs.getString(L10n.explicitLocaleKey), 'ar');
    expect((await L10n.resolveStartLocale()).languageCode, 'ar');
  }, timeout: const Timeout(Duration(seconds: 60)));
}
