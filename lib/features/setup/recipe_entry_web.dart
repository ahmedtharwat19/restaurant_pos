import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';

/// Recipes are edited on the host terminal; web client roles only read live data.
class RecipeScreen extends StatelessWidget {
  const RecipeScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('recipe.title'.tr())),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              'web.host_only_feature'.tr(),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
}
