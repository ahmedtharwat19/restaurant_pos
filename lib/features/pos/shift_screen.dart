import 'dart:convert';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../bootstrap.dart';
import '../../core/network/protocol.dart';
import '../../core/utils/money.dart';
import '../../core/widgets/app_brand.dart';
import 'pos_screen.dart';

class ShiftScreen extends ConsumerStatefulWidget {
  const ShiftScreen({super.key});

  @override
  ConsumerState<ShiftScreen> createState() => _State();
}

class _State extends ConsumerState<ShiftScreen> {
  final _openingCash = TextEditingController(text: '0');
  bool _busy = false;

  @override
  void dispose() {
    _openingCash.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>?> _send(
      String type, Map<String, dynamic> payload) async {
    final ws = ref.read(wsClientProvider);
    final userId = ref.read(currentUserIdProvider);
    if (ws == null || userId == null) {
      _snack('سجّل الدخول أولاً');
      return null;
    }
    final req = const Uuid().v4();
    final res = await ws.sendCommand(
      jsonEncode({
        'kind': 'command',
        'requestId': req,
        'userId': userId,
        'type': type,
        'payload': payload
      }),
      req,
    );
    if (res is Map && res['error'] != null) {
      _snack('خطأ: ${res['error']}');
      return null;
    }
    return Map<String, dynamic>.from(res as Map);
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _openShift() async {
    final amount = int.tryParse(_openingCash.text.trim());
    if (amount == null || amount < 0) {
      _snack('أدخل مبلغ افتتاح صحيح (بالقرش)');
      return;
    }
    setState(() => _busy = true);
    try {
      final res = await _send(
          Cmd.openShift, {'id': const Uuid().v4(), 'openingCash': amount});
      if (res != null && mounted) {
        _snack('تم فتح الوردية');
        Navigator.pushReplacement(
            context, MaterialPageRoute(builder: (_) => const PosScreen()));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _closeShift(Shift shift) async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إغلاق الوردية'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('رصيد الافتتاح: ${Money.format(shift.openingCash)} ج.م'),
              const SizedBox(height: 8),
              TextField(
                controller: ctrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'النقد الفعلي في الدرج (بالقرش)',
                  helperText: 'مثال: 125000 = 1250.00 ج.م',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('إغلاق الوردية')),
        ],
      ),
    );
    if (ok != true) return;
    final actual = int.tryParse(ctrl.text.trim());
    if (actual == null || actual < 0) {
      _snack('أدخل مبلغًا صحيحًا');
      return;
    }
    setState(() => _busy = true);
    try {
      final res = await _send(
          Cmd.closeShift, {'shiftId': shift.id, 'actualCash': actual});
      if (res != null) {
        final diff = (res['difference'] as int?) ?? 0;
        _snack('تم إغلاق الوردية. الفرق: ${Money.format(diff)} ج.م');
        setState(() {});
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseProvider);
    final userId = ref.watch(currentUserIdProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('الورديات والكاشير')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (userId != null)
            StreamBuilder<List<Shift>>(
              stream: (db.select(db.shifts)
                    ..where((t) => t.cashierId.equals(userId))
                    ..orderBy([(t) => OrderingTerm.desc(t.openedAt)])
                    ..limit(20))
                  .watch(),
              builder: (context, snap) {
                final shifts = snap.data ?? const <Shift>[];
                final open = shifts.where((s) => s.closedAt == null).toList();
                final current = open.isNotEmpty ? open.first : null;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const AppLogo(size: 44, showWordmark: true),
                                const Spacer(),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: current == null
                                        ? const Color(0xFFFBEAEA)
                                        : const Color(0xFFEAF6EE),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    current == null
                                        ? 'لا توجد وردية مفتوحة'
                                        : 'وردية مفتوحة',
                                    style: TextStyle(
                                      color: current == null
                                          ? const Color(0xFFB3261E)
                                          : const Color(0xFF1E6F43),
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            if (current == null) ...[
                              Text('فتح وردية جديدة',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleLarge
                                      ?.copyWith(fontWeight: FontWeight.w700)),
                              const SizedBox(height: 8),
                              Text(
                                  'أدخل رصيد الافتتاح النقدي (بالقرش) لبدء استقبال الطلبات.',
                                  style:
                                      TextStyle(color: Colors.grey.shade700)),
                              const SizedBox(height: 14),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: _openingCash,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                        labelText: 'رصيد الافتتاح (بالقرش)',
                                        helperText: 'مثال: 50000 = 500.00 ج.م',
                                        prefixIcon:
                                            Icon(Icons.payments_outlined),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  FilledButton.icon(
                                    onPressed: _busy ? null : _openShift,
                                    icon: const Icon(Icons.play_arrow_rounded),
                                    label: Text(_busy ? '...' : 'فتح الوردية'),
                                  ),
                                ],
                              ),
                            ] else ...[
                              Text('الوردية الحالية',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleLarge
                                      ?.copyWith(fontWeight: FontWeight.w700)),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 16,
                                runSpacing: 8,
                                children: [
                                  _InfoChip(
                                      label: 'بدأت',
                                      value: _fmtDt(current.openedAt)),
                                  _InfoChip(
                                      label: 'رصيد الافتتاح',
                                      value:
                                          '${Money.format(current.openingCash)} ج.م'),
                                  _InfoChip(
                                      label: 'المعرف',
                                      value: current.id.substring(0, 8)),
                                ],
                              ),
                              const SizedBox(height: 16),
                              Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                children: [
                                  FilledButton.icon(
                                    onPressed: () => Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                            builder: (_) => const PosScreen())),
                                    icon: const Icon(Icons.point_of_sale),
                                    label: const Text('الدخول لنقطة البيع'),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: _busy
                                        ? null
                                        : () => _closeShift(current),
                                    icon: const Icon(Icons.lock_outline),
                                    label: const Text('إغلاق الوردية'),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text('آخر الورديات',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    if (shifts.isEmpty)
                      const Card(
                          child: Padding(
                              padding: EdgeInsets.all(20),
                              child: Text('لا توجد ورديات بعد')))
                    else
                      ...shifts.map((s) => Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              leading: Icon(
                                  s.closedAt == null
                                      ? Icons.lock_open
                                      : Icons.lock_outline,
                                  color: s.closedAt == null
                                      ? const Color(0xFF1E6F43)
                                      : Colors.grey.shade700),
                              title: Text(
                                  '${_fmtDt(s.openedAt)}  •  ${s.closedAt == null ? 'مفتوحة' : 'مغلقة'}'),
                              subtitle: Text(
                                'افتتاح: ${Money.format(s.openingCash)}'
                                '${s.expectedCash != null ? ' | متوقع: ${Money.format(s.expectedCash!)}' : ''}'
                                '${s.actualCash != null ? ' | فعلي: ${Money.format(s.actualCash!)}' : ''}'
                                '${s.difference != null ? ' | فرق: ${Money.format(s.difference!)}' : ''}',
                              ),
                            ),
                          )),
                  ],
                );
              },
            )
          else
            const Card(
                child: Padding(
                    padding: EdgeInsets.all(20),
                    child: Text('سجّل الدخول لعرض الورديات'))),
          const SizedBox(height: 12),
          const BrandFooter(),
        ],
      ),
    );
  }

  String _fmtDt(DateTime d) {
    final l = d.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
          color: const Color(0xFFF6F8FA),
          borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label,
            style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
        const SizedBox(height: 2),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
      ]),
    );
  }
}
