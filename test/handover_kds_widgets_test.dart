import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:restaurant_pos/bootstrap.dart';
import 'package:restaurant_pos/core/localization/app_localizations.dart';
import 'package:restaurant_pos/core/localization/l10n.dart';
import 'package:restaurant_pos/core/network/host_server.dart';
import 'package:restaurant_pos/core/network/protocol.dart';
import 'package:restaurant_pos/features/kds/kds_screen.dart';
import 'package:restaurant_pos/features/pos/takeaway_handover_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'l10n_test_loader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'Takeaway handover and KDS Kitchen/Drinks Bar work in EN/AR across sizes',
      timeout: const Timeout(Duration(minutes: 3)), (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.localeTestValue = const Locale('en');
    addTearDown(() => tester.platformDispatcher.clearLocaleTestValue());
    SharedPreferences.setMockInitialValues({});

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final auth = AuthService(db);
    final server = HostServer(db);
    late LocalClient client;
    late Map<String, dynamic> ordA;

    addTearDown(() async {
      await tester.runAsync(() async {
        await server.stop();
        await db.close();
      });
    });

    // AuthService.bootstrap hashes PINs with PBKDF2 in a background isolate, so
    // all DB/seed setup runs in a real-async zone before pumping UI in FakeAsync.
    await tester.runAsync(() async {
      await auth.bootstrap('PureSip Widget Test', 'admin-1', 'Bakr', '1234');
      await db
          .update(db.printers)
          .write(const PrintersCompanion(isActive: Value(false)));
      await db.delete(db.recipeItems).go();
      client = LocalClient(server);

      var seq = 0;
      Future<Map<String, dynamic>> cmd(
        String type,
        Map<String, dynamic> payload,
      ) {
        return server.handleLocalCommand({
          'requestId': 'req-w-${++seq}',
          'userId': 'admin-1',
          'type': type,
          'payload': payload,
        });
      }

      await cmd(Cmd.openShift, {'id': 'sh-w1', 'openingCash': 5000});

      // Order A: paid takeaway with kitchen food (ready) + direct snack (auto ready).
      ordA = await cmd(Cmd.createOrder, {
        'id': 'ord-a',
        'orderType': 'takeaway',
        'customerLabel': 'Ahmed',
        'items': [
          {'id': 'a-kabsa', 'menuItemId': 'mi_kabsa', 'qty': 1},
          {'id': 'a-hohos', 'menuItemId': 'mk_hohos', 'qty': 1},
        ],
      });
      await cmd(Cmd.setItemStatus, {'itemId': 'a-kabsa', 'status': 'ready'});
      await cmd(Cmd.payOrder, {
        'orderId': 'ord-a',
        'payments': [
          {'method': 'cash', 'amount': ordA['total']},
        ],
      });

      // Order B: open takeaway with drinks (pending) + direct water (ready).
      await cmd(Cmd.createOrder, {
        'id': 'ord-b',
        'orderType': 'takeaway',
        'customerLabel': 'Mona',
        'items': [
          {'id': 'b-coffee', 'menuItemId': 'cf_turkish', 'qty': 1},
          {'id': 'b-water', 'menuItemId': 'mk_water', 'qty': 1},
        ],
      });

      // Order C: dine-in order (never on takeaway handover board).
      await cmd(Cmd.createOrder, {
        'id': 'ord-c',
        'orderType': 'dine_in',
        'tableId': 'T01',
        'items': [
          {'id': 'c-kabsa', 'menuItemId': 'mi_kabsa', 'qty': 1},
          {'id': 'c-coffee', 'menuItemId': 'cf_turkish', 'qty': 1},
        ],
      });

      // Order D: paid takeaway espresso (drinks bar must see paid drinks).
      final ordD = await cmd(Cmd.createOrder, {
        'id': 'ord-d',
        'orderType': 'takeaway',
        'items': [
          {'id': 'd-espresso', 'menuItemId': 'cf_espresso', 'qty': 1},
        ],
      });
      await cmd(Cmd.payOrder, {
        'orderId': 'ord-d',
        'payments': [
          {'method': 'cash', 'amount': ordD['total']},
        ],
      });

      client.snapshot.value = await server.buildSnapshot();
    });

    late StateSetter setHome;
    Widget homeChild = const TakeawayHandoverScreen();

    Future<void> pumpN([int n = 8]) async {
      for (var i = 0; i < n; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> pumpUntil(Finder finder, {int max = 50}) async {
      for (var i = 0; i < max; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (finder.evaluate().isNotEmpty) {
          await pumpN(2);
          return;
        }
      }
    }

    Future<void> switchLocale(Locale locale, String marker) async {
      final ctx = homeChildContext(tester);
      await ctx.setLocale(locale);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (find.text(marker).evaluate().isNotEmpty && i >= 3) break;
      }
      await pumpN(4);
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          wsClientProvider.overrideWithValue(client),
          databaseProvider.overrideWithValue(db),
          hostServerProvider.overrideWithValue(server),
          currentUserIdProvider.overrideWith((ref) => 'admin-1'),
          currentUserRoleProvider.overrideWith((ref) => 'manager'),
        ],
        child: EasyLocalization(
          supportedLocales: L10n.supportedLocales,
          path: L10n.translationsPath,
          assetLoader: const SyncJsonAssetLoader(),
          fallbackLocale: L10n.fallbackLocale,
          startLocale: const Locale('en'),
          saveLocale: false,
          useOnlyLangCode: true,
          child: Builder(
            builder: (context) => MaterialApp(
              locale: context.locale,
              supportedLocales: context.supportedLocales,
              localizationsDelegates: appLocalizationDelegates(context),
              home: StatefulBuilder(
                builder: (ctx, setS) {
                  setHome = setS;
                  return homeChild;
                },
              ),
            ),
          ),
        ),
      ),
    );

    await pumpUntil(find.text('Hohos'));
    expect(tester.takeException(), isNull);

    // Two paid takeaway orders (A and D), one unpaid (B); dine-in excluded.
    expect(find.text('Paid'), findsNWidgets(2));
    expect(find.text('Not paid yet'), findsOneWidget);
    expect(find.text('Ahmed'), findsOneWidget);
    expect(find.text('Mona'), findsOneWidget);
    expect(find.text('Table 1'), findsNothing);
    expect(find.text('طاولة 1'), findsNothing);

    // Hand over ready items of Order A -> leaves active board, audit recorded.
    final serveReadyBtn = find.text('Hand over ready (2)');
    expect(serveReadyBtn, findsOneWidget);
    await tester.ensureVisible(serveReadyBtn);
    await pumpN(2);
    await tester.tap(serveReadyBtn);
    await pumpN(16);
    expect(tester.takeException(), isNull);

    final aItems = await (db.select(db.orderItems)
          ..where((t) => t.orderId.equals('ord-a')))
        .get();
    expect(aItems.every((i) => i.status == 'served'), isTrue);
    expect(aItems.every((i) => i.servedBy == 'admin-1'), isTrue);
    final aRow = await (db.select(db.orders)
          ..where((t) => t.id.equals('ord-a')))
        .getSingle();
    expect(aRow.status, 'paid');
    expect(aRow.total, ordA['total']);
    expect(aRow.handedOverAt, isNotNull);
    expect(aRow.handedOverByName, 'Bakr');

    // Only Order D still carries a visible Paid badge in active list now.
    expect(find.text('Paid'), findsOneWidget);

    // Done filter shows handed-over card with who handed it over.
    await tester.tap(find.textContaining('Handed over ('));
    await pumpN(4);
    expect(find.textContaining('Handed over by:'), findsWidgets);
    await tester.tap(find.textContaining('All ('));
    await pumpN(4);

    // Claim Order B via its card Claim button -> shows claimer & Mine filter.
    final cardB = find.ancestor(
      of: find.text('Mona'),
      matching: find.byType(Card),
    );
    final claimB = find.descendant(of: cardB, matching: find.text('Claim'));
    await tester.ensureVisible(claimB);
    await pumpN(2);
    await tester.tap(claimB);
    await pumpN(12);
    expect(tester.takeException(), isNull);
    final bRow = await (db.select(db.orders)
          ..where((t) => t.id.equals('ord-b')))
        .getSingle();
    expect(bRow.claimedBy, 'admin-1');
    expect(bRow.claimedByName, 'Bakr');
    expect(find.text('You are handling this'), findsOneWidget);

    await tester.tap(find.textContaining('My orders ('));
    await pumpN(4);
    expect(find.text('Mona'), findsOneWidget);
    expect(find.text('Espresso'), findsNothing);
    await tester.tap(find.textContaining('All ('));
    await pumpN(4);

    // Arabic switch: localized strings, item names, RTL, no exceptions.
    await switchLocale(const Locale('ar'), 'تسليم التيك أواي');
    expect(tester.takeException(), isNull);
    expect(find.text('تسليم التيك أواي'), findsOneWidget);
    expect(find.text('مياه معدنية'), findsOneWidget);
    expect(find.text('Mineral Water'), findsNothing);
    expect(find.text('أنت بتسلّمه'), findsOneWidget);
    final scaffoldCtx = tester.element(find.byType(Scaffold).first);
    expect(Directionality.of(scaffoldCtx), ui.TextDirection.rtl);

    // Back to English for KDS checks, then KDS at 1024x768.
    await switchLocale(const Locale('en'), 'Takeaway Handover');
    await tester.binding.setSurfaceSize(const Size(1024, 768));
    setHome(() => homeChild = const KdsScreen(key: ValueKey('kds-kitchen')));
    await pumpUntil(find.text('Chef KDS'));
    expect(tester.takeException(), isNull);

    // Kitchen tab shows kitchen items only (item text is "$name × $qty").
    expect(find.textContaining('Kabsa'), findsOneWidget); // dine-in open C
    expect(find.textContaining('Turkish Coffee'), findsNothing);
    expect(find.textContaining('Espresso'), findsNothing);
    expect(find.textContaining('Hohos'), findsNothing);

    // Switch to Drinks Bar tab via the station switcher.
    final drinksChip = find.textContaining('Drinks Bar');
    await tester.ensureVisible(drinksChip);
    await pumpN(2);
    await tester.tap(drinksChip);
    await pumpN(8);
    expect(find.text('Drinks & Juice Bar'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Turkish Coffee'), findsWidgets);
    expect(find.textContaining('Espresso'), findsWidgets); // from paid order D
    expect(find.textContaining('Kabsa'), findsNothing);
    expect(find.textContaining('Hohos'), findsNothing);
    expect(find.text('Paid'), findsOneWidget);
    expect(find.text('Not paid yet'), findsNWidgets(2));

    // Barista can mark pending drinks ready directly on Drinks Bar.
    final readyBtns = find.widgetWithText(TextButton, 'Ready');
    expect(readyBtns, findsWidgets);
    await tester.ensureVisible(readyBtns.first);
    await pumpN(2);
    await tester.tap(readyBtns.first);
    await pumpN(16);
    expect(tester.takeException(), isNull);
    final coffees = await (db.select(db.orderItems)
          ..where((t) => t.menuItemId.equals('cf_turkish')))
        .get();
    expect(coffees.any((c) => c.status == 'ready'), isTrue);

    // initialStation: 'drinks' opens directly on the Drinks Bar tab.
    setHome(() => homeChild = const KdsScreen(
        key: ValueKey('kds-drinks-explicit'), initialStation: 'drinks'));
    await pumpUntil(find.text('Drinks & Juice Bar'));
    expect(find.text('Drinks & Juice Bar'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Compact size (800x600) + Arabic for both screens.
    await tester.binding.setSurfaceSize(const Size(800, 600));
    setHome(() =>
        homeChild = const TakeawayHandoverScreen(key: ValueKey('ho-compact')));
    await pumpUntil(find.text('Takeaway Handover'));
    expect(tester.takeException(), isNull);
    await switchLocale(const Locale('ar'), 'تسليم التيك أواي');
    expect(tester.takeException(), isNull);
    expect(find.text('تسليم التيك أواي'), findsOneWidget);

    setHome(() => homeChild = const KdsScreen(
        key: ValueKey('kds-drinks-ar-compact'), initialStation: 'drinks'));
    await pumpUntil(find.text('بار المشروبات والعصائر'));
    expect(tester.takeException(), isNull);
    expect(find.text('بار المشروبات والعصائر'), findsOneWidget);
    expect(find.textContaining('بار المشروبات'), findsWidgets);

    await tester.pumpWidget(const SizedBox());
    await pumpN(2);
  });
}

BuildContext homeChildContext(WidgetTester tester) {
  return tester.element(find.byType(Scaffold).first);
}
