import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:restaurant_pos/core/localization/l10n.dart';
import 'package:restaurant_pos/features/pos/receipt_slide_dialog.dart';

void main() {
  setUpAll(() async {
    WidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  test('ZigzagBottomClipper builds a closed torn-edge path', () {
    const clipper = ZigzagBottomClipper();
    final path = clipper.getClip(const Size(280, 220));
    expect(path.getBounds().width, greaterThan(270));
    expect(path.getBounds().height, greaterThan(200));
    expect(clipper.shouldReclip(const ZigzagBottomClipper()), isFalse);
  });

  testWidgets('ReceiptSlideDialog shows payment summary and closes on Done',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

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
            body: Center(
              child: Builder(
                builder: (ctx) => FilledButton(
                  onPressed: () => ReceiptSlideDialog.show(
                    ctx,
                    total: '120.00 ج.م',
                    paid: '150.00 ج.م',
                    change: '30.00 ج.م',
                    orderId: 'ORD-42',
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
      }),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('pos.payment_success'.tr()), findsOneWidget);
    expect(find.textContaining('120.00 ج.م'), findsOneWidget);
    expect(find.text('ORD-42'), findsOneWidget);
    expect(find.text('common.done'.tr()), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('common.done'.tr()));
    await tester.pumpAndSettle();
    expect(find.text('pos.payment_success'.tr()), findsNothing);
  });
}
