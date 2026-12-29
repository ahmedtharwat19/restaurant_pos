import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';

import '../localization/l10n.dart';

/// Compact AppBar-ready language switcher. Saves the choice via EasyLocalization
/// (`saveLocale: true`) and works on both web and native without extra routes.
class LanguageMenuButton extends StatelessWidget {
  const LanguageMenuButton({super.key});

  @override
  Widget build(BuildContext context) {
    final current = context.locale.languageCode;
    return PopupMenuButton<String>(
      tooltip: 'language.title'.tr(),
      icon: const Icon(Icons.language),
      onSelected: (code) => L10n.applyUserLocale(context, Locale(code)),
      itemBuilder: (ctx) => [
        _entry(L10n.arabic, 'language.arabic'.tr(), current),
        _entry(L10n.english, 'language.english'.tr(), current),
      ],
    );
  }

  PopupMenuItem<String> _entry(Locale locale, String label, String current) =>
      PopupMenuItem<String>(
        value: locale.languageCode,
        child: Row(children: [
          Expanded(child: Text(label)),
          if (current == locale.languageCode)
            const Icon(Icons.check, size: 18, color: Color(0xFF1F4E5F)),
        ]),
      );
}
