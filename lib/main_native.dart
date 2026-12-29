import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';

import 'bootstrap.dart';
import 'core/localization/l10n.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await EasyLocalization.ensureInitialized();
  final startLocale = await L10n.resolveStartLocale();
  final app = await buildApp(isHost: Platform.isWindows);
  runApp(EasyLocalization(
    supportedLocales: L10n.supportedLocales,
    path: L10n.translationsPath,
    fallbackLocale: L10n.fallbackLocale,
    startLocale: startLocale,
    saveLocale: true,
    useOnlyLangCode: true,
    useFallbackTranslations: true,
    child: app,
  ));
}
