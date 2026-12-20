import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../bootstrap.dart';
import '../../core/widgets/app_brand.dart';
import '../manager/manager_screen.dart';

class BootstrapAdminScreen extends ConsumerStatefulWidget {
  const BootstrapAdminScreen({super.key});

  @override
  ConsumerState<BootstrapAdminScreen> createState() => _State();
}

class _State extends ConsumerState<BootstrapAdminScreen> {
  final _restaurant = TextEditingController();
  final _name = TextEditingController();
  final _pin = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _restaurant.dispose();
    _name.dispose();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final restaurant = _restaurant.text.trim();
    final name = _name.text.trim();
    final pin = _pin.text;
    if (restaurant.isEmpty || name.isEmpty || pin.length < 4) {
      setState(() => _error = 'أكمل البيانات، PIN 4 أرقام على الأقل');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final adminId = const Uuid().v4();
      await ref
          .read(authServiceProvider)
          .bootstrap(restaurant, adminId, name, pin);
      if (!mounted) return;
      ref.read(currentUserIdProvider.notifier).state = adminId;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => AlertDialog(
          title: const Text('تم إنشاء المدير'),
          content: SelectableText('اسم الدخول: $name\nالمعرف: $adminId'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('تمام'),
            ),
          ],
        ),
      );
      await (await SharedPreferences.getInstance())
          .setString('device_role', 'مدير');
      if (!mounted) return;
      final nav = Navigator.of(context);
      ref.read(needsSetupProvider.notifier).state = false;
      nav.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const ManagerScreen()),
        (_) => false,
      );
    } catch (e) {
      if (mounted) setState(() => _error = 'تعذر إنشاء المدير: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  const SizedBox(height: 24),
                  const Center(child: AppLogo(size: 72, showWordmark: true)),
                  const SizedBox(height: 24),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text('إعداد النظام لأول مرة',
                              style: Theme.of(context)
                                  .textTheme
                                  .headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 8),
                          Text(
                            'لا يوجد حساب مدير بعد. أنشئ أول مدير للنظام وابدأ استخدام نقطة البيع.',
                            style: TextStyle(color: Colors.grey.shade700),
                          ),
                          const SizedBox(height: 20),
                          TextField(
                            controller: _restaurant,
                            decoration: const InputDecoration(
                              labelText: 'اسم المطعم',
                              prefixIcon: Icon(Icons.storefront_outlined),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _name,
                            decoration: const InputDecoration(
                              labelText: 'اسم المدير',
                              prefixIcon: Icon(Icons.person_outline),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _pin,
                            obscureText: true,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'رمز PIN (4 أرقام على الأقل)',
                              prefixIcon: Icon(Icons.lock_outline),
                            ),
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 10),
                            Text(_error!, style: const TextStyle(color: Colors.red)),
                          ],
                          const SizedBox(height: 20),
                          FilledButton.icon(
                            onPressed: _busy ? null : _submit,
                            icon: _busy
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2, color: Colors.white),
                                  )
                                : const Icon(Icons.arrow_back),
                            label: Text(_busy ? 'جارٍ الإنشاء...' : 'إنشاء حساب المدير'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const BrandFooter(),
                ],
              ),
            ),
          ),
        ),
      );
}
