import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';

/// Delegates for [MaterialApp] that work with `material_ui` and `cupertino_ui`.
///
/// `EasyLocalization.localizationDelegates` registers delegates from
/// `flutter_localizations`, which provide Flutter SDK's built-in
/// `MaterialLocalizations`/`CupertinoLocalizations` types. `material_ui` and
/// `cupertino_ui` declare their own `MaterialLocalizations` and
/// `CupertinoLocalizations` types; for English `DefaultMaterialLocalizations`
/// silently covers them, but for Arabic no delegate provides them and Material
/// widgets fail (`Null check operator` / `No MaterialLocalizations found`).
///
/// Appending `GlobalMaterialLocalizations.delegates` from `material_ui` supplies
/// `material_ui`'s and `cupertino_ui`'s real Arabic translations. Duplicate
/// `WidgetsLocalizations` delegates are harmless: the first matching delegate
/// for each `type` wins.
List<LocalizationsDelegate<dynamic>> appLocalizationDelegates(
  BuildContext context,
) {
  return [
    ...context.localizationDelegates,
    ...GlobalMaterialLocalizations.delegates,
  ];
}
