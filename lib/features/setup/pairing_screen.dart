import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/network/ws_client.dart';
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
          child: ValueListenableBuilder<String?>(
            valueListenable: widget.client.pairingCode,
            builder: (_, code, _) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('اعرض هذا الكود على الكاشير للموافقة'),
                const SizedBox(height: 16),
                Text(
                  code ??
                      (widget.client.pendingApproval
                          ? 'جار الاتصال...'
                          : 'تمت الموافقة، جار الدخول...'),
                  style: TextStyle(
                    fontSize: code == null ? 24 : 48,
                    fontWeight: FontWeight.bold,
                    letterSpacing: code == null ? 0 : 6,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  code == null
                      ? ''
                      : _left.isNegative
                          ? 'انتهت صلاحية الكود، جار طلب كود جديد...'
                          : 'ينتهي خلال ${_left.inMinutes}:${(_left.inSeconds % 60).toString().padLeft(2, '0')}',
                ),
              ],
            ),
          ),
        ),
      );
}
