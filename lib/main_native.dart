import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import 'bootstrap.dart';
import 'core/localization/l10n.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await EasyLocalization.ensureInitialized();
  final app = await buildApp(isHost: Platform.isWindows);
  runApp(EasyLocalization(
    supportedLocales: const [
      Locale('en'),
      Locale('ar')
    ], //L10n.supportedLocales,
    path: L10n.translationsPath,
    fallbackLocale: const Locale('en'), //L10n.fallbackLocale,
    saveLocale: true,
    useOnlyLangCode: true,
    child: app,
  ));
}
