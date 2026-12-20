import 'dart:io';
import 'package:flutter/material.dart';
import 'package:easy_localization/easy_localization.dart';
import 'bootstrap.dart';
import 'core/localization/l10n.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await EasyLocalization.ensureInitialized();
  final app = await buildApp(isHost: Platform.isWindows);
  runApp(EasyLocalization(
    supportedLocales: L10n.supportedLocales,
    path: L10n.translationsPath,
    fallbackLocale: L10n.fallbackLocale,
    useOnlyLangCode: true,
    saveLocale: true,
    child: app,
  ));
}