import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easy_localization/easy_localization.dart';

import '../../core/auth/auth_service.dart';
import '../../core/widgets/app_brand.dart';

/// First-run screen: create the first Manager account.
/// No default user / PIN ever. Called only when hasAnyAdmin() == false.
class BootstrapAdminScreen extends ConsumerStatefulWidget {
  const BootstrapAdminScreen({super.key});

  @override
  ConsumerState<BootstrapAdminScreen> createState() =>
      _BootstrapAdminScreenState();
}

class _BootstrapAdminScreenState extends ConsumerState<BootstrapAdminScreen> {
  final _restaurantController = TextEditingController();
  final _adminIdController = TextEditingController();
  final _nameController = TextEditingController();
  final _pinController = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _restaurantController.dispose();
    _adminIdController.dispose();
    _nameController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final auth = ref.read(authServiceProvider);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await auth.bootstrap(
        _restaurantController.text.trim(),
        _adminIdController.text.trim(),
        _nameController.text.trim(),
        _pinController.text.trim(),
      );
      if (mounted) {
        ref.invalidate(bootstrapStatusProvider);
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // ignore: avoid_print
    print('[BOOTSTRAP_ADMIN] build');
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 24),
                  const Center(child: AppLogo(size: 72, showWordmark: true)),
                  const SizedBox(height: 24),
                  Text(
                    'bootstrap.title'.tr(),
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'bootstrap.hint'.tr(),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.grey.shade700),
                  ),
                  const SizedBox(height: 28),
                  TextField(
                    controller: _restaurantController,
                    decoration: InputDecoration(
                      labelText: 'bootstrap.restaurant_name'.tr(),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _adminIdController,
                    decoration: InputDecoration(
                      labelText: 'manager.id'.tr(),
                      hintText: 'manager.id_hint'.tr(),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _nameController,
                    decoration: InputDecoration(
                      labelText: 'bootstrap.manager_name'.tr(),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _pinController,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: 'bootstrap.pin'.tr(),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: const TextStyle(color: Colors.red)),
                  ],
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      onPressed: _loading ? null : _create,
                      child: _loading
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text('bootstrap.create'.tr()),
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
