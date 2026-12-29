import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/localization/entity_names.dart';
import '../../core/network/protocol.dart';
import '../../core/network/snapshot.dart';
import '../../core/network/ui_command.dart';
import '../../core/session.dart';
import '../../core/utils/money.dart';
import '../../core/utils/status_labels.dart';
import '../../core/utils/toast.dart';
import '../../core/widgets/app_brand.dart';
import '../../core/widgets/language_button.dart';
import '../../core/widgets/session_actions.dart';
import 'proforma_dialog.dart';

/// Shared live takeaway handover board (native and web safe).
///
/// All handover screens see the same takeaway orders (paid ones stay visible
/// with a "Paid" badge until every active item is handed over). Staff can claim
/// an order ("Handling: X") so colleagues don't interfere, take over with
/// confirmation, and record who handed over each item and the whole order.
class TakeawayHandoverScreen extends ConsumerStatefulWidget {
  const TakeawayHandoverScreen({super.key});
  @override
  ConsumerState<TakeawayHandoverScreen> createState() =>
      _TakeawayHandoverScreenState();
}

class _TakeawayHandoverScreenState
    extends ConsumerState<TakeawayHandoverScreen> {
  SnapshotData _snap = SnapshotData();
  ValueNotifier<Map<String, dynamic>?>? _live;
  final Set<String> _busyOrderIds = <String>{};
  String _filter = 'all'; // all | mine | done

  @override
  void initState() {
    super.initState();
    _live = liveSnapshot(ref.read(wsClientProvider));
    _live?.addListener(_onLive);
    final initial = _live?.value;
    if (initial != null) {
      _snap = SnapshotData.fromJson(initial);
    }
    _load();
  }

  void _onLive() {
    final v = _live?.value;
    if (!mounted || v == null) return;
    setState(() => _snap = SnapshotData.fromJson(v));
  }

  @override
  void dispose() {
    _live?.removeListener(_onLive);
    super.dispose();
  }

  Future<void> _load() async {
    final snap = await loadSnapshot(ref);
    if (!mounted) return;
    setState(() => _snap = snap);
  }

  List<Map<String, dynamic>> _activeLines(Map<String, dynamic> order) {
    return [
      for (final raw in (order['items'] as List? ?? const []))
        if (raw is Map && raw['status'] != 'cancelled')
          Map<String, dynamic>.from(raw),
    ];
  }

  List<Map<String, dynamic>> _unservedLines(Map<String, dynamic> order) {
    return [
      for (final l in _activeLines(order))
        if (l['status'] != 'served') l,
    ];
  }

  bool _isReady(Map<String, dynamic> order) {
    final lines = _activeLines(order);
    if (lines.isEmpty) return false;
    for (final line in lines) {
      final status = line['status'];
      if (status != 'ready' && status != 'served') return false;
    }
    return true;
  }

  String? _freshClaimer(Map<String, dynamic> order) {
    final by = order['claimedBy']?.toString();
    if (by == null || by.isEmpty) return null;
    final rawAt = order['claimedAt']?.toString();
    final at = rawAt == null ? null : DateTime.tryParse(rawAt);
    if (at == null) return by;
    if (DateTime.now().difference(at) >= const Duration(minutes: 15)) {
      return null;
    }
    return by;
  }

  List<Map<String, dynamic>> get _allTakeaway {
    final seen = <String>{};
    final result = <Map<String, dynamic>>[];
    for (final o in [..._snap.openOrders, ..._snap.paidOrders]) {
      if (o['orderType'] != 'takeaway') continue;
      final st = '${o['status']}';
      if (st != 'open' && st != 'paid') continue;
      final id = '${o['id']}';
      if (!seen.add(id)) continue;
      result.add(o);
    }
    return result;
  }

  List<Map<String, dynamic>> get _waitingOrders {
    final list = <Map<String, dynamic>>[];
    for (final o in _allTakeaway) {
      final lines = _activeLines(o);
      if (lines.isEmpty) continue;
      if (!lines.any((l) => l['status'] != 'served')) continue;
      list.add(o);
    }
    list.sort((a, b) {
      final ra = _isReady(a) ? 0 : 1;
      final rb = _isReady(b) ? 0 : 1;
      if (ra != rb) return ra.compareTo(rb);
      return (b['createdAt'] ?? '')
          .toString()
          .compareTo((a['createdAt'] ?? '').toString());
    });
    return list;
  }

  List<Map<String, dynamic>> get _mineOrders {
    final uid = ref.read(currentUserIdProvider);
    if (uid == null || uid.isEmpty) return const [];
    return [
      for (final o in _waitingOrders)
        if (o['claimedBy']?.toString() == uid) o,
    ];
  }

  List<Map<String, dynamic>> get _doneOrders {
    final list = <Map<String, dynamic>>[
      for (final o in _allTakeaway)
        if ((o['handedOverAt'] ?? '').toString().isNotEmpty) o,
    ];
    list.sort((a, b) => (b['handedOverAt'] ?? '')
        .toString()
        .compareTo((a['handedOverAt'] ?? '').toString()));
    return list.take(60).toList();
  }

  List<Map<String, dynamic>> _visibleOrders() {
    switch (_filter) {
      case 'mine':
        return _mineOrders;
      case 'done':
        return _doneOrders;
      default:
        return _waitingOrders;
    }
  }

  String _emptyKey() {
    switch (_filter) {
      case 'mine':
        return 'handover.empty_mine';
      case 'done':
        return 'handover.empty_done';
      default:
        return 'handover.empty';
    }
  }

  Future<bool> _confirm(String title, String message) async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('common.cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('common.ok'.tr()),
          ),
        ],
      ),
    );
    return res == true;
  }

  Future<void> _sendForOrder(
    Map<String, dynamic> order,
    String type,
    Map<String, dynamic> payload, {
    String? successMessage,
  }) async {
    final orderId = order['id']?.toString() ?? '';
    if (orderId.isEmpty || _busyOrderIds.contains(orderId)) return;
    setState(() => _busyOrderIds.add(orderId));
    try {
      final res = await sendUiCommand(ref, type, payload);
      if (!mounted) return;
      if (res['error'] != null) {
        AppToast.error(context, uiErrorText(res['error']));
      } else {
        if (successMessage != null) {
          AppToast.success(context, successMessage);
        }
        await _load();
      }
    } catch (e) {
      if (mounted) AppToast.error(context, uiErrorText(e));
    } finally {
      if (mounted) setState(() => _busyOrderIds.remove(orderId));
    }
  }

  Future<void> _claim(Map<String, dynamic> order,
      {bool release = false, bool force = false}) async {
    if (!release && !force) {
      final claimer = _freshClaimer(order);
      if (claimer != null && claimer != ref.read(currentUserIdProvider)) {
        final name = '${order['claimedByName'] ?? ''}';
        final ok = await _confirm(
          'handover.takeover_title'.tr(),
          'handover.takeover_confirm'
              .tr(namedArgs: {'name': name.isEmpty ? claimer : name}),
        );
        if (!ok || !mounted) return;
        force = true;
      }
    }
    await _sendForOrder(
      order,
      Cmd.claimHandover,
      {
        'orderId': order['id'],
        if (release) 'release': true,
        if (force) 'force': true,
      },
      successMessage: release
          ? 'handover.released_toast'.tr()
          : 'handover.claimed_toast'.tr(),
    );
  }

  Future<void> _handover(
    Map<String, dynamic> order, {
    List<String>? itemIds,
    bool allRemaining = false,
    bool allowNotReady = false,
  }) async {
    final claimer = _freshClaimer(order);
    var force = false;
    if (claimer != null && claimer != ref.read(currentUserIdProvider)) {
      final name = '${order['claimedByName'] ?? ''}';
      final ok = await _confirm(
        'handover.takeover_title'.tr(),
        'handover.takeover_confirm'
            .tr(namedArgs: {'name': name.isEmpty ? claimer : name}),
      );
      if (!ok || !mounted) return;
      force = true;
    } else if (allowNotReady) {
      final ok = await _confirm(
        'handover.serve_all_now'.tr(),
        itemIds != null && itemIds.length == 1
            ? 'handover.confirm_not_ready_line'.tr(namedArgs: {
                'name': _lineNameById(order, itemIds.first),
              })
            : 'handover.confirm_not_ready_order'.tr(),
      );
      if (!ok || !mounted) return;
    }
    await _sendForOrder(
      order,
      Cmd.handoverOrder,
      {
        'orderId': order['id'],
        if (itemIds != null) 'itemIds': itemIds,
        if (allRemaining) 'allRemaining': true,
        if (allowNotReady) 'allowNotReady': true,
        if (force) 'force': true,
      },
      successMessage: 'handover.handover_done'.tr(),
    );
  }

  String _lineNameById(Map<String, dynamic> order, String itemId) {
    final lang = context.locale.languageCode;
    for (final l in _activeLines(order)) {
      if ('${l['id']}' == itemId) {
        return itemDisplayName(
          '${l['menuItemId'] ?? ''}',
          '${l['name'] ?? ''}',
          lang,
        );
      }
    }
    return '';
  }

  String _formatTime(String raw) {
    final dt = DateTime.tryParse(raw)?.toLocal();
    if (dt == null) return '';
    return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    // Subscribe to locale changes so names and strings update live.
    final langCode = context.locale.languageCode;
    ref.watch(currentUserIdProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final waiting = _waitingOrders;
    final mine = _mineOrders;
    final done = _doneOrders;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: true,
        title: Row(
          children: [
            const AppLogo(size: 32),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'handover.title'.tr(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'common.refresh'.tr(),
            onPressed: _load,
          ),
          const LanguageMenuButton(),
          const SessionActions(),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          Material(
            color: colorScheme.surface,
            elevation: 0,
            child: Container(
              decoration: BoxDecoration(
                border: Border(
                    bottom: BorderSide(color: colorScheme.outlineVariant)),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ChoiceChip(
                    label: Text(
                        '${'handover.filter_all'.tr()} (${waiting.length})'),
                    selected: _filter == 'all',
                    onSelected: (_) => setState(() => _filter = 'all'),
                  ),
                  ChoiceChip(
                    label:
                        Text('${'handover.filter_mine'.tr()} (${mine.length})'),
                    selected: _filter == 'mine',
                    onSelected: (_) => setState(() => _filter = 'mine'),
                  ),
                  ChoiceChip(
                    label:
                        Text('${'handover.filter_done'.tr()} (${done.length})'),
                    selected: _filter == 'done',
                    onSelected: (_) => setState(() => _filter = 'done'),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final orders = _visibleOrders();
                if (orders.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.takeout_dining_outlined,
                            size: 56,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            _emptyKey().tr(),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 16),
                          FilledButton.tonalIcon(
                            onPressed: _load,
                            icon: const Icon(Icons.refresh, size: 18),
                            label: Text('common.refresh'.tr()),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                final listView = constraints.maxWidth < 760
                    ? ListView.separated(
                        padding: const EdgeInsets.all(12),
                        itemCount: orders.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, i) =>
                            _buildOrderCard(orders[i], langCode),
                      )
                    : null;

                if (listView != null) return listView;

                final cardWidth = ((constraints.maxWidth - 32 - 14) / 2)
                    .clamp(300.0, 520.0)
                    .toDouble();
                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1100),
                    child: ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        Wrap(
                          spacing: 14,
                          runSpacing: 14,
                          children: [
                            for (final o in orders)
                              SizedBox(
                                width: cardWidth,
                                child: _buildOrderCard(o, langCode),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const BrandFooter(),
        ],
      ),
    );
  }

  Widget _pill(
    String label, {
    required Color color,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderCard(Map<String, dynamic> order, String langCode) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final myId = ref.read(currentUserIdProvider);

    final lines = _activeLines(order);
    final unserved = _unservedLines(order);
    final readyLines = [
      for (final l in unserved)
        if (l['status'] == 'ready') l,
    ];
    final isPaid = order['status'] == 'paid';
    final isReady = _isReady(order);
    final isDoneView = _filter == 'done';

    final claimer = _freshClaimer(order);
    final claimedByMe = claimer != null && myId != null && claimer == myId;
    final claimerName = '${order['claimedByName'] ?? ''}';
    final displayClaimerName =
        claimerName.isNotEmpty ? claimerName : (claimer ?? '');

    final orderId = order['id']?.toString() ?? '';
    final busy = _busyOrderIds.contains(orderId);

    final customerLabel = (order['customerLabel'] ?? '').toString().trim();
    final timeLabel = _formatTime('${order['createdAt'] ?? ''}');
    final handedAtLabel = _formatTime('${order['handedOverAt'] ?? ''}');

    final readinessColor = isReady
        ? (isDark ? const Color(0xFF81C784) : const Color(0xFF2E7D5B))
        : (isDark ? const Color(0xFFFFB74D) : const Color(0xFFB26A00));
    final payColor = isPaid
        ? (isDark ? const Color(0xFF81C784) : const Color(0xFF2E7D5B))
        : (isDark ? const Color(0xFFFFB74D) : const Color(0xFFB26A00));

    final borderColor = claimedByMe
        ? colorScheme.primary
        : (isReady ? const Color(0xFF2E7D5B) : colorScheme.outlineVariant);

    final total = order['total'];
    final handedBy = (order['handedOverByName'] ?? '').toString();

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: borderColor,
          width: claimedByMe || isReady ? 1.8 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'handover.order_label'
                            .tr(namedArgs: {'no': '${order['orderNo'] ?? ''}'}),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      if (customerLabel.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            customerLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (timeLabel.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(
                    timeLabel,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _pill(
                  isPaid ? 'handover.paid'.tr() : 'handover.unpaid'.tr(),
                  color: payColor,
                  icon: isPaid
                      ? Icons.payments_outlined
                      : Icons.schedule_outlined,
                ),
                if (!isDoneView)
                  _pill(
                    isReady
                        ? 'handover.ready_for_pickup'.tr()
                        : (unserved.length < lines.length
                            ? 'handover.partial_served'.tr()
                            : 'handover.preparing'.tr()),
                    color: readinessColor,
                    icon: isReady
                        ? Icons.check_circle_outline
                        : Icons.hourglass_top_outlined,
                  ),
                if (!isDoneView && claimer != null)
                  _pill(
                    claimedByMe
                        ? 'handover.claimed_by_me'.tr()
                        : 'handover.claimed_by'
                            .tr(namedArgs: {'name': displayClaimerName}),
                    color: claimedByMe
                        ? colorScheme.primary
                        : (isDark
                            ? const Color(0xFFCE93D8)
                            : const Color(0xFF6A1B9A)),
                    icon: claimedByMe
                        ? Icons.person_pin_circle_outlined
                        : Icons.lock_person_outlined,
                  ),
              ],
            ),
            if (!isDoneView && unserved.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    'handover.summary_ready'
                        .tr(namedArgs: {'count': '${readyLines.length}'}),
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF2E7D5B),
                    ),
                  ),
                  Text(
                    'handover.summary_waiting'
                        .tr(namedArgs: {'count': '${unserved.length}'}),
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
            if (isDoneView && handedBy.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '${'handover.handed_over_by'.tr(namedArgs: {
                      'name': handedBy
                    })}${handedAtLabel.isNotEmpty ? ' • $handedAtLabel' : ''}',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF2E7D5B),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Divider(height: 1, color: colorScheme.outlineVariant),
            const SizedBox(height: 8),
            if (lines.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  'common.no_data'.tr(),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              )
            else
              for (final line in lines)
                _buildLineRow(order, line, langCode, busy),
            if (total is int) ...[
              const SizedBox(height: 8),
              Text(
                'finance.amount_egp'.tr(
                  namedArgs: {'amount': Money.format(total)},
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: colorScheme.primary,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!isDoneView) ...[
                  if (claimer == null)
                    OutlinedButton.icon(
                      onPressed: busy ? null : () => _claim(order),
                      icon: const Icon(Icons.back_hand_outlined, size: 18),
                      label: Text(
                        'handover.claim'.tr(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    )
                  else if (claimedByMe)
                    OutlinedButton.icon(
                      onPressed:
                          busy ? null : () => _claim(order, release: true),
                      icon: const Icon(Icons.lock_open_outlined, size: 18),
                      label: Text(
                        'handover.release'.tr(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: busy ? null : () => _claim(order),
                      icon: const Icon(Icons.swap_horiz, size: 18),
                      label: Text(
                        'handover.takeover'
                            .tr(namedArgs: {'name': displayClaimerName}),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  if (unserved.isNotEmpty) ...[
                    if (readyLines.isNotEmpty)
                      FilledButton.icon(
                        onPressed: busy ? null : () => _handover(order),
                        icon: busy
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.check_circle_outline, size: 18),
                        label: Text(
                          'handover.serve_ready'
                              .tr(namedArgs: {'count': '${readyLines.length}'}),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    if (readyLines.length < unserved.length)
                      OutlinedButton.icon(
                        onPressed: busy
                            ? null
                            : () => _handover(
                                  order,
                                  allRemaining: true,
                                  allowNotReady: true,
                                ),
                        icon: const Icon(Icons.done_all, size: 18),
                        label: Text(
                          'handover.serve_all_now'.tr(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ],
                OutlinedButton.icon(
                  onPressed: () => ProformaDialog.showForOrder(
                    context,
                    ref,
                    order: order,
                    tableName: order['customerLabel']?.toString(),
                  ),
                  icon: const Icon(Icons.receipt_outlined, size: 18),
                  label: Text(
                    'handover.proforma'.tr(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLineRow(
    Map<String, dynamic> order,
    Map<String, dynamic> line,
    String langCode,
    bool orderBusy,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final qty = line['qty'] ?? line['sentQty'] ?? 1;
    final name = itemDisplayName(
      '${line['menuItemId'] ?? ''}',
      '${line['name'] ?? ''}',
      langCode,
    );
    final status = '${line['status'] ?? ''}';
    final station = '${line['prepStation'] ?? 'kitchen'}';
    final stationIcon = station == 'direct'
        ? Icons.shopping_basket_outlined
        : (station == 'drinks'
            ? Icons.local_cafe_outlined
            : Icons.restaurant_outlined);
    final stationLabel = station == 'direct'
        ? 'menu_mgmt.prep_direct'.tr()
        : (station == 'drinks'
            ? 'menu_mgmt.prep_drinks'.tr()
            : 'menu_mgmt.prep_kitchen'.tr());

    final statusColor = switch (status) {
      'ready' => isDark ? const Color(0xFF81C784) : const Color(0xFF2E7D5B),
      'served' => isDark ? const Color(0xFF80DEEA) : const Color(0xFF1F4E5F),
      'cooking' => isDark ? const Color(0xFFFFB74D) : const Color(0xFFB26A00),
      'pending' => colorScheme.onSurfaceVariant,
      _ => colorScheme.onSurfaceVariant,
    };
    final servedBy = '${line['servedByName'] ?? ''}'.trim();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '${qty}x',
                style: theme.textTheme.bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(width: 6),
              Tooltip(
                message: stationLabel,
                child: Icon(stationIcon, size: 16, color: statusColor),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  itemStatusLabel(status),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: statusColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          if (line['notes'] != null && '${line['notes']}'.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 28, top: 2),
              child: Text(
                '${line['notes']}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          if (status == 'served')
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 28, top: 2),
              child: Text(
                servedBy.isNotEmpty
                    ? 'handover.served_by'.tr(namedArgs: {'name': servedBy})
                    : itemStatusLabel('served'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: const Color(0xFF2E7D5B),
                  fontWeight: FontWeight.w600,
                ),
              ),
            )
          else if (_filter != 'done')
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 28, top: 2),
              child: status == 'ready'
                  ? OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 2),
                        minimumSize: const Size(0, 30),
                      ),
                      onPressed: orderBusy
                          ? null
                          : () => _handover(
                                order,
                                itemIds: ['${line['id']}'],
                              ),
                      child: Text('handover.serve_line'.tr()),
                    )
                  : TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 2),
                        minimumSize: const Size(0, 30),
                      ),
                      onPressed: orderBusy
                          ? null
                          : () => _handover(
                                order,
                                itemIds: ['${line['id']}'],
                                allowNotReady: true,
                              ),
                      child: Text('handover.serve_anyway'.tr()),
                    ),
            ),
        ],
      ),
    );
  }
}
