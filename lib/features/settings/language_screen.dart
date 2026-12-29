import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/localization/l10n.dart';
import '../../core/widgets/app_brand.dart';

class LanguageScreen extends StatelessWidget {
  const LanguageScreen({super.key});
  @override
  Widget build(BuildContext context) {
    // ignore: avoid_print
    print('[LANGUAGE] build');
    return Scaffold(
      appBar: AppBar(
          title: Row(children: [
        const AppLogo(size: 32),
        const SizedBox(width: 10),
        Text('language.title'.tr())
      ])),
      body: ListView(children: [
        _tile(context, L10n.arabic, 'language.arabic'.tr()),
        _tile(context, L10n.english, 'language.english'.tr()),
      ]),
    );
  }

  Widget _tile(BuildContext context, Locale locale, String label) => ListTile(
        title: Text(label),
        trailing: context.locale == locale
            ? const Icon(Icons.check_circle, color: Colors.green)
            : null,
        onTap: () => L10n.applyUserLocale(context, locale),
      );
}
