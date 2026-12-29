import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class L10n {
  L10n._();
  static const supportedLocales = [Locale('en'), Locale('ar')];
  static const fallbackLocale = Locale('en');
  static const translationsPath = 'assets/translations';
  static const arabic = Locale('ar');
  static const english = Locale('en');

  static const String explicitLocaleKey = 'puresip_explicit_locale';

  /// Device language is the default (Arabic only when device is Arabic).
  /// A manual choice is remembered and wins over device/default.
  /// Also clears legacy easy_localization auto-saved 'locale' when no explicit
  /// choice exists, so old Arabic-default installs follow the device language.
  static Future<Locale> resolveStartLocale() async {
    final prefs = await SharedPreferences.getInstance();
    final explicit = prefs.getString(explicitLocaleKey);
    if (explicit == 'ar' || explicit == 'en') {
      await prefs.setString('locale', explicit!);
      return Locale(explicit);
    }
    await prefs.remove('locale');
    final device = WidgetsBinding
        .instance.platformDispatcher.locale.languageCode
        .toLowerCase();
    return device == 'ar' ? arabic : english;
  }

  static Future<void> applyUserLocale(
      BuildContext context, Locale locale) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(explicitLocaleKey, locale.languageCode);
    if (!context.mounted) return;
    await context.setLocale(locale);
  }
}
