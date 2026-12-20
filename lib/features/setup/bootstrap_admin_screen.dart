import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../../bootstrap.dart';
import '../manager/manager_screen.dart';

class BootstrapAdminScreen extends ConsumerStatefulWidget {
  const BootstrapAdminScreen({super.key});
  @override
  ConsumerState<BootstrapAdminScreen> createState() => _State();
}

class _State extends ConsumerState<BootstrapAdminScreen> {
  final _restaurant = TextEditingController(), _name = TextEditingController(), _pin = TextEditingController();
  String? _error;
  @override
  void dispose() { _restaurant.dispose(); _name.dispose(); _pin.dispose(); super.dispose(); }

  Future<void> _submit() async {
    if (_restaurant.text.trim().isEmpty || _name.text.trim().isEmpty || _pin.text.length < 4) {
      setState(() => _error = 'bootstrap.error'.tr());
      return;
    }
    final adminId = const Uuid().v4();
    try {
      await ref.read(authServiceProvider)
          .bootstrap(_restaurant.text.trim(), adminId, _name.text.trim(), _pin.text);
    } catch (e) {
      setState(() => _error = '$e');
      return;
    }
    ref.read(currentUserIdProvider.notifier).state = adminId;
    ref.read(needsSetupProvider.notifier).state = false;
    if (mounted) {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => AlertDialog(
          title: Text('bootstrap.created_title'.tr()),
          content: SelectableText(
              '${'bootstrap.created_username'.tr()}: ${_name.text.trim()}\n'
              '${'bootstrap.created_id'.tr()}: $adminId'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context),
                child: Text('bootstrap.ok'.tr())),
          ],
        ),
      );
    }
    await (await SharedPreferences.getInstance()).setString('device_role', 'manager');
    if (mounted) {
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const ManagerScreen()));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('bootstrap.title'.tr())),
        body: ListView(padding: const EdgeInsets.all(24), children: [
          Text('bootstrap.hint'.tr()),
          TextField(controller: _restaurant,
              decoration: InputDecoration(labelText: 'bootstrap.restaurant_name'.tr())),
          TextField(controller: _name,
              decoration: InputDecoration(labelText: 'bootstrap.manager_name'.tr())),
          TextField(controller: _pin, obscureText: true, keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: 'bootstrap.pin'.tr())),
          if (_error != null) Text(_error!, style: const TextStyle(color: Colors.red)),
          const SizedBox(height: 16),
          FilledButton(onPressed: _submit, child: Text('bootstrap.create'.tr())),
        ]),
      );
}
