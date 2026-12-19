import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../bootstrap.dart';
import '../../core/network/protocol.dart';
import 'pos_screen.dart';

class ShiftScreen extends ConsumerStatefulWidget {
  const ShiftScreen({super.key});

  @override
  ConsumerState<ShiftScreen> createState() => _State();
}

class _State extends ConsumerState<ShiftScreen> {
  final _cash = TextEditingController(text: '0');
  bool _busy = false;

  @override
  void dispose() {
    _cash.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    final ws = ref.read(wsClientProvider);
    final userId = ref.read(currentUserIdProvider);
    if (ws == null || userId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('سجل دخول أولا')),
      );
      return;
    }
    final openingCash = int.tryParse(_cash.text.trim());
    if (openingCash == null || openingCash < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أدخل قيمة صحيحة للنقدية الافتتاحية')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final req = const Uuid().v4();
      final res = await ws.sendCommand(
        jsonEncode({
          'kind': 'command',
          'requestId': req,
          'userId': userId,
          'type': Cmd.openShift,
          'payload': {
            'id': const Uuid().v4(),
            'openingCash': openingCash,
          },
        }),
        req,
      );
      if (res is Map && res['error'] != null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('فشل: ${res['error']}')),
          );
        }
        return;
      }
      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const PosScreen()),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('فتح وردية')),
        body: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const Text('افتح وردية قبل أول عملية دفع.'),
            TextField(
              controller: _cash,
              keyboardType: TextInputType.number,
              decoration:
                  const InputDecoration(labelText: 'النقدية الافتتاحية (قرش)'),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _open,
              child: Text(_busy ? 'جار الفتح...' : 'فتح الوردية'),
            ),
          ],
        ),
      );
}
