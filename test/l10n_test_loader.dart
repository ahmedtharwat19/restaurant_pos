import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/widgets.dart' show Locale;

/// Loads translation JSON synchronously from disk without `rootBundle`.
///
/// `rootBundle.loadString` delegates strings >= 50 KB (`ar.json` is ~52 KB) to a
/// real `compute` isolate. Inside `testWidgets` (FakeAsync) that isolate's reply
/// is never delivered unless `runAsync` is used, so `setLocale('ar')` hangs until
/// the 10-minute default widget-test timeout. This loader keeps every step on
/// microtasks so locale switches settle deterministically with `pump`.
class SyncJsonAssetLoader extends AssetLoader {
  const SyncJsonAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) {
    final file = File('$path/${locale.languageCode}.json');
    final map = json.decode(file.readAsStringSync()) as Map<String, dynamic>;
    return Future.value(map);
  }
}
