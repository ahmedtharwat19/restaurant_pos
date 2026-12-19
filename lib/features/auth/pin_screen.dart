import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../bootstrap.dart';
import '../accountant/accountant_screen.dart';
import '../kds/kds_screen.dart';
import '../manager/manager_screen.dart';
import '../pos/shift_screen.dart';
import '../waiter/waiter_screen.dart';

class PinScreen extends ConsumerStatefulWidget {
  const PinScreen({super.key});

  @override
  ConsumerState<PinScreen> createState() => _State();
}

class _State extends ConsumerState<PinScreen> {
  final _id = TextEditingController();
  final _pin = TextEditingController();
  String? _err;
  bool _busy = false;

  @override
  void dispose() {
    _id.dispose();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      final u = await ref
          .read(authServiceProvider)
          .loginByIdentifier(_id.text.trim(), _pin.text);
      if (u == null) {
        if (mounted) {
          setState(() => _err = 'بيانات غير صحيحة أو مقفل مؤقتا');
        }
        return;
      }
      if (!mounted) return;
      ref.read(currentUserIdProvider.notifier).state = u.id;
      final role =
          (await SharedPreferences.getInstance()).getString('device_role') ??
              '';
      final dest = role.contains('KDS')
          ? const KdsScreen()
          : role == 'ويتر'
              ? const WaiterScreen()
              : role == 'محاسب'
                  ? const AccountantScreen()
                  : role == 'مدير'
                      ? const ManagerScreen()
                      : const ShiftScreen();
      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => dest),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _err = 'تعذر تسجيل الدخول: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('تسجيل الدخول')),
        body: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            TextField(
              controller: _id,
              decoration:
                  const InputDecoration(labelText: 'اسم المستخدم أو المعرف'),
            ),
            TextField(
              controller: _pin,
              obscureText: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'PIN'),
            ),
            if (_err != null)
              Text(_err!, style: const TextStyle(color: Colors.red)),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _login,
              child: Text(_busy ? 'جار الدخول...' : 'دخول'),
            ),
          ],
        ),
      );
}
