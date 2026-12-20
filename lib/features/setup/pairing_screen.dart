import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/network/ws_client.dart';
import '../../core/widgets/app_brand.dart';
import '../auth/pin_screen.dart';

class PairingScreen extends StatefulWidget {
  const PairingScreen({super.key, required this.client});
  final WsClient client;

  @override
  State<PairingScreen> createState() => _State();
}

class _State extends State<PairingScreen> {
  StreamSubscription<Map<String, dynamic>>? _sub;
  Timer? _tick;
  Duration _left = Duration.zero;

  @override
  void initState() {
    super.initState();
    if (widget.client.authenticated.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => const PinScreen()),
          );
        }
      });
      return;
    }
    _sub = widget.client.events.listen((m) {
      if (m['kind'] == 'welcome' && mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const PinScreen()),
        );
      }
    });
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      final exp = widget.client.pairingExpiry.value;
      if (mounted) {
        setState(
          () => _left = exp == null ? Duration.zero : exp.difference(DateTime.now()),
        );
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('ربط الجهاز')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ValueListenableBuilder<String?>(
                valueListenable: widget.client.pairingCode,
                builder: (_, code, __) => Card(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const AppLogo(size: 56, showWordmark: true),
                        const SizedBox(height: 24),
                        const Text('أدخل هذا الكود على جهاز الكاشير للموافقة',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 18),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF3F7F9),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFD8E4EA)),
                          ),
                          child: Text(
                            code ??
                                (widget.client.pendingApproval
                                    ? 'جارٍ إنشاء الكود...'
                                    : 'في انتظار الاستجابة...'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: code == null ? 22 : 44,
                              fontWeight: FontWeight.bold,
                              letterSpacing: code == null ? 0 : 8,
                              color: AppBrand.primary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          code == null
                              ? 'سيظهر كود الربط بعد الاتصال بالخادم.'
                              : _left.isNegative
                                  ? 'انتهت صلاحية الكود، جارٍ طلب كود جديد...'
                                  : 'ينتهي خلال ${_left.inMinutes}:${(_left.inSeconds % 60).toString().padLeft(2, '0')}',
                          style: TextStyle(color: Colors.grey.shade700),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}
