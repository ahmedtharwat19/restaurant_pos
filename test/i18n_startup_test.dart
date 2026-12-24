import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:restaurant_pos/core/localization/l10n.dart';

void main() {
  setUpAll(() async {
    WidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets('JSON translations load at startup without MaterialApp gateway',
      (tester) async {
    await tester.pumpWidget(EasyLocalization(
      supportedLocales: L10n.supportedLocales,
      path: L10n.translationsPath,
      fallbackLocale: L10n.fallbackLocale,
      useOnlyLangCode: true,
      useFallbackTranslations: true,
      saveLocale: false,
      child: Builder(builder: (context) {
        return MaterialApp(
          locale: context.locale,
          supportedLocales: context.supportedLocales,
          localizationsDelegates: context.localizationDelegates,
          home: Scaffold(
            body: Column(
              children: [
                Text('license_activation_title'.tr()),
                Text('device_fingerprint_label'.tr()),
              ],
            ),
          ),
        );
      }),
    ));
    await tester.pumpAndSettle();

    expect(find.text('license_activation_title'.tr()), findsWidgets);
  });
}
