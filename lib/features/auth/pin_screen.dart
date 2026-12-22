import 'package:material_ui/material_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../bootstrap.dart';
import '../../core/network/protocol.dart';
import '../../core/network/ws_client.dart';
import '../../core/widgets/app_brand.dart';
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
      final ws = ref.read(wsClientProvider);
      String userId;
      String role;
      if (ws is WsClient) {
        // Remote devices authenticate against the host database and receive a
        // server-bound session; the claimed userId on later commands is ignored.
        final reqId = const Uuid().v4();
        final res = await ws.sendCommand(
          Msg.command(Cmd.login, reqId, '', '', {
            'identifier': _id.text.trim(),
            'pin': _pin.text,
          }),
          reqId,
        );
        if (res['error'] != null) {
          if (mounted) {
            setState(
                () => _err = 'بيانات الدخول غير صحيحة أو الحساب مقفّل مؤقتًا');
          }
          return;
        }
        userId = res['id'] as String;
        role = (res['role'] as String?) ?? 'cashier';
      } else {
        final u = await ref
            .read(authServiceProvider)
            .loginByIdentifier(_id.text.trim(), _pin.text);
        if (u == null) {
          if (mounted) {
            setState(
                () => _err = 'بيانات الدخول غير صحيحة أو الحساب مقفّل مؤقتًا');
          }
          return;
        }
        userId = u.id;
        role = u.role;
      }
      if (!mounted) return;
      ref.read(currentUserIdProvider.notifier).state = userId;
      final dest = switch (role) {
        'manager' => const ManagerScreen(),
        'accountant' => const AccountantScreen(),
        'kds' || 'chef' => const KdsScreen(),
        'waiter' => const WaiterScreen(),
        _ => const ShiftScreen(),
      };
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
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  const SizedBox(height: 30),
                  const Center(child: AppLogo(size: 72, showWordmark: true)),
                  const SizedBox(height: 24),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'auth.login_title'.tr(),
                            style: Theme.of(context)
                                .textTheme
                                .headlineSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'auth.login_hint'.tr(),
                            style: TextStyle(color: Colors.grey.shade700),
                          ),
                          const SizedBox(height: 20),
                          TextField(
                            controller: _id,
                            textInputAction: TextInputAction.next,
                            decoration: InputDecoration(
                              labelText: 'auth.username_or_id'.tr(),
                              prefixIcon: Icon(Icons.person_outline),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _pin,
                            obscureText: true,
                            keyboardType: TextInputType.number,
                            onSubmitted: (_) => _busy ? null : _login(),
                            decoration: InputDecoration(
                              labelText: 'auth.pin'.tr(),
                              prefixIcon: Icon(Icons.lock_outline),
                            ),
                          ),
                          if (_err != null) ...[
                            const SizedBox(height: 10),
                            Text(_err!,
                                style: const TextStyle(color: Colors.red)),
                          ],
                          const SizedBox(height: 20),
                          FilledButton.icon(
                            onPressed: _busy ? null : _login,
                            icon: _busy
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2, color: Colors.white),
                                  )
                                : const Icon(Icons.login),
                            label: Text(_busy
                                ? 'auth.verifying'.tr()
                                : 'auth.login_button'.tr()),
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
