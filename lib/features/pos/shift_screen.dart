import 'package:drift/drift.dart' hide Column;
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../bootstrap.dart';
import '../../core/network/protocol.dart';
import '../../core/network/ui_command.dart';
import '../../core/utils/money.dart';
import '../../core/utils/toast.dart';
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
    final userId = ref.read(currentUserIdProvider);
    if (userId == null) {
      _snack('auth.login_first'.tr());
      return null;
    }
    final res = await sendUiCommand(ref, type, payload);
    if (res['error'] != null) {
      _snack(uiErrorText(res['error']));
      return null;
    }
    return res;
  }

  void _snack(String msg) {
    if (!mounted) return;
    AppToast.show(context, message: msg);
  }

  Future<void> _openShift() async {
    final amount = Money.parseOrNull(_openingCash.text.trim());
    if (amount == null || amount < 0) {
      _snack('shift.enter_opening_cash'.tr());
      return;
    }
    setState(() => _busy = true);
    try {
      final res = await _send(
          Cmd.openShift, {'id': const Uuid().v4(), 'openingCash': amount});
      if (res != null && mounted) {
        _snack('shift.shift_open'.tr());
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
        title: Text('shift.close_title'.tr()),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                  '${'shift.opening_cash_short'.tr()}: ${'finance.amount_egp'.tr(namedArgs: {
                    'amount': Money.format(shift.openingCash)
                  })}'),
              const SizedBox(height: 8),
              TextField(
                controller: ctrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'shift.actual_cash'.tr(),
                  helperText: 'shift.actual_cash_hint'.tr(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('common.cancel'.tr())),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('shift.close_button'.tr())),
        ],
      ),
    );
    if (ok != true) return;
    final actual = Money.parseOrNull(ctrl.text.trim());
    if (actual == null || actual < 0) {
      _snack('shift.enter_correct_amount'.tr());
      return;
    }
    setState(() => _busy = true);
    try {
      final res = await _send(
          Cmd.closeShift, {'shiftId': shift.id, 'actualCash': actual});
      if (res != null) {
        final diff = (res['difference'] as int?) ?? 0;
        _snack('shift.shift_closed_detail'.tr(namedArgs: {
          'expected': Money.format(res['expectedCash'] as int),
          'actual': Money.format(res['actualCash'] as int),
          'difference': Money.format(diff),
        }));
        setState(() {});
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Shift?> _activeManagerShift(AppDatabase db) async {
    final open = await (db.select(db.shifts)
          ..where((t) => t.closedAt.isNull())
          ..orderBy([(t) => OrderingTerm.desc(t.openedAt)]))
        .get();
    for (final s in open) {
      final u = await (db.select(db.users)
            ..where((t) => t.id.equals(s.cashierId)))
          .getSingleOrNull();
      if (u?.role == 'manager') return s;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseProvider);
    final userId = ref.watch(currentUserIdProvider);
    final isManager = ref.watch(currentUserRoleProvider) == 'manager';
    return Scaffold(
      appBar: AppBar(
          title: Row(children: [
        const AppLogo(size: 32),
        const SizedBox(width: 10),
        Expanded(
            child: Text('shift.recent_shifts'.tr(),
                overflow: TextOverflow.ellipsis)),
      ])),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (userId != null)
            FutureBuilder<Shift?>(
              future: _activeManagerShift(db),
              builder: (context, curSnap) {
                return StreamBuilder<List<Shift>>(
                  stream: (db.select(db.shifts)
                        ..orderBy([(t) => OrderingTerm.desc(t.openedAt)])
                        ..limit(20))
                      .watch(),
                  builder: (context, snap) {
                    final shifts = snap.data ?? const <Shift>[];
                    final current = curSnap.data;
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
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        'shift.current_shift'.tr(),
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium
                                            ?.copyWith(
                                                fontWeight: FontWeight.w700),
                                      ),
                                    ),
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
                                            ? 'shift.no_open_shift'.tr()
                                            : 'shift.shift_open_status'.tr(),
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
                                  Text('shift.new_shift'.tr(),
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge
                                          ?.copyWith(
                                              fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 8),
                                  Text('shift.enter_opening'.tr(),
                                      style: TextStyle(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant)),
                                  const SizedBox(height: 14),
                                  if (isManager)
                                    Wrap(
                                      spacing: 12,
                                      runSpacing: 12,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        SizedBox(
                                          width: 280,
                                          child: TextField(
                                            controller: _openingCash,
                                            keyboardType: const TextInputType
                                                .numberWithOptions(
                                                decimal: true),
                                            decoration: InputDecoration(
                                              labelText:
                                                  'shift.opening_cash_label'
                                                      .tr(),
                                              helperText:
                                                  'shift.opening_hint'.tr(),
                                              prefixIcon: const Icon(
                                                  Icons.payments_outlined),
                                            ),
                                          ),
                                        ),
                                        FilledButton.icon(
                                          onPressed: _busy ? null : _openShift,
                                          icon: const Icon(
                                              Icons.play_arrow_rounded),
                                          label: Text(_busy
                                              ? '...'
                                              : 'shift.open_button'.tr()),
                                        ),
                                      ],
                                    )
                                  else
                                    Align(
                                      alignment:
                                          AlignmentDirectional.centerStart,
                                      child: FilledButton.icon(
                                        onPressed: () => Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                                builder: (_) =>
                                                    const PosScreen())),
                                        icon: const Icon(Icons.point_of_sale),
                                        label: Text('shift.enter_pos'.tr()),
                                      ),
                                    ),
                                ] else ...[
                                  Wrap(
                                    spacing: 16,
                                    runSpacing: 8,
                                    children: [
                                      _InfoChip(
                                          label: 'shift.opened'.tr(),
                                          value: _fmtDt(current.openedAt)),
                                      _InfoChip(
                                          label:
                                              'shift.opening_cash_short'.tr(),
                                          value: 'finance.amount_egp'.tr(
                                              namedArgs: {
                                                'amount': Money.format(
                                                    current.openingCash)
                                              })),
                                      _InfoChip(
                                          label: 'shift.id'.tr(),
                                          value: current.id.length > 8
                                              ? current.id.substring(0, 8)
                                              : current.id),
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
                                                builder: (_) =>
                                                    const PosScreen())),
                                        icon: const Icon(Icons.point_of_sale),
                                        label: Text('shift.enter_pos'.tr()),
                                      ),
                                      if (isManager)
                                        OutlinedButton.icon(
                                          onPressed: _busy
                                              ? null
                                              : () => _closeShift(current),
                                          icon: const Icon(Icons.lock_outline),
                                          label: Text('shift.close_shift'.tr()),
                                        ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text('shift.recent_shifts'.tr(),
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 8),
                        if (shifts.isEmpty)
                          Card(
                              child: Padding(
                                  padding: const EdgeInsets.all(20),
                                  child: Text('shift.no_shifts'.tr())))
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
                                      '${_fmtDt(s.openedAt)}  •  ${s.closedAt == null ? 'shift.shift_status_open'.tr() : 'shift.shift_status_closed'.tr()}'),
                                  subtitle: Text(
                                    '${'shift.opening'.tr()}: ${Money.format(s.openingCash)}'
                                    '${s.expectedCash != null ? ' | ${'shift.expected'.tr()}: ${Money.format(s.expectedCash!)}' : ''}'
                                    '${s.actualCash != null ? ' | ${'shift.actual'.tr()}: ${Money.format(s.actualCash!)}' : ''}'
                                    '${s.difference != null ? ' | ${'shift.difference'.tr()}: ${Money.format(s.difference!)}' : ''}',
                                  ),
                                ),
                              )),
                      ],
                    );
                  },
                );
              },
            )
          else
            Card(
                child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text('shift.login_first_shift'.tr()))),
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
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label,
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
        const SizedBox(height: 2),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
      ]),
    );
  }
}
