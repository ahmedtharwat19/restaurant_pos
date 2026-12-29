import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/network/protocol.dart';
import '../../core/network/ui_command.dart';
import '../../core/utils/money.dart';
import '../../core/utils/toast.dart';
import 'receipt_slide_dialog.dart';

/// Pure-Dart proforma (temporary, non-fiscal) bill preview + print dialog.
/// Safe for both web and native because it never touches Drift or dart:io.
class ProformaDialog extends StatelessWidget {
  const ProformaDialog({
    super.key,
    required this.order,
    this.tableName,
    required this.onPrint,
    required this.printing,
  });

  final Map<String, dynamic> order;
  final String? tableName;
  final Future<void> Function() onPrint;
  final bool printing;

  static Future<void> showForOrder(
    BuildContext context,
    WidgetRef ref, {
    required Map<String, dynamic> order,
    String? tableName,
  }) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => _ProformaDialogHost(
        order: order,
        tableName: tableName,
        onSendPrint: () async {
          return sendUiCommand(ref, Cmd.printProforma, {
            'orderId': order['id'],
          });
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = [
      for (final raw in (order['items'] as List? ?? const []))
        Map<String, dynamic>.from(raw as Map),
    ].where((i) => i['status'] != 'cancelled').toList();

    final fallbackSubtotal = items.fold<int>(0, (sum, i) {
      final p = (i['price'] as num?)?.toInt() ?? 0;
      final q = (i['qty'] as num?)?.toInt() ?? 0;
      return sum + p * q;
    });
    final subtotal = (order['subtotal'] as num?)?.toInt() ?? fallbackSubtotal;
    final discount = (order['discount'] as num?)?.toInt() ?? 0;
    final service = (order['service'] as num?)?.toInt() ?? 0;
    final tax = (order['tax'] as num?)?.toInt() ?? 0;
    final total =
        (order['total'] as num?)?.toInt() ?? (subtotal - discount + service);

    String money(num v) =>
        'finance.amount_egp'.tr(namedArgs: {'amount': Money.format(v.toInt())});

    return AlertDialog(
      backgroundColor: const Color(0xFFF3F4F6),
      surfaceTintColor: Colors.transparent,
      contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
      title: Row(children: [
        const Icon(Icons.receipt_long_outlined, color: Color(0xFF1F4E5F)),
        const SizedBox(width: 8),
        Expanded(
          child: Text('proforma.title'.tr(),
              style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF1F4E5F))),
        ),
      ]),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 400,
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
            child: ClipPath(
              clipper: const ZigzagBottomClipper(toothWidth: 12, toothDepth: 6),
              child: Container(
                width: double.infinity,
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 28),
                child: ListView(shrinkWrap: true, children: [
                  Center(
                    child: Text('proforma.subtitle'.tr(),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 12, color: Colors.grey.shade700)),
                  ),
                  const Divider(height: 20),
                  Row(children: [
                    Expanded(
                      child: Text(
                        'proforma.order_no'.tr(namedArgs: {
                          'orderNo': '${order['orderNo'] ?? ''}'
                        }),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ]),
                  if (tableName != null || order['tableId'] != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'proforma.table'.tr(namedArgs: {
                        'table': '${tableName ?? order['tableId']}',
                      }),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                  if (order['customerLabel'] != null &&
                      '${order['customerLabel']}'.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('${order['customerLabel']}',
                          style: TextStyle(color: Colors.grey.shade700)),
                    ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(order['orderType'] == 'takeaway'
                          ? 'order.takeaway'.tr()
                          : 'order.dine_in'.tr()),
                    ),
                  ),
                  const Divider(height: 18),
                  for (final i in items)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${i['qty']} × ${i['name']}',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600)),
                                if (i['notes'] != null &&
                                    '${i['notes']}'.isNotEmpty)
                                  Text('* ${i['notes']}',
                                      style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.grey.shade600)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(money(((i['price'] as num?) ?? 0) *
                              ((i['qty'] as num?) ?? 0))),
                        ],
                      ),
                    ),
                  const Divider(height: 18),
                  _totalRow('pos.subtotal'.tr(), money(subtotal)),
                  if (discount > 0)
                    _totalRow('pos.discount'.tr(), '-${money(discount)}'),
                  if (service > 0)
                    _totalRow('pos.service'.tr(), money(service)),
                  _totalRow('pos.tax_included'.tr(), money(tax)),
                  const SizedBox(height: 4),
                  Row(children: [
                    Expanded(
                      child: Text('pos.grand_total'.tr(),
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w800)),
                    ),
                    Text(money(total),
                        style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF1F4E5F))),
                  ]),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF7E0),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFF0C75E)),
                    ),
                    child: Text('proforma.not_final'.tr(),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: Color(0xFF7A5200),
                            fontSize: 12,
                            fontWeight: FontWeight.w700)),
                  ),
                ]),
              ),
            ),
          ),
        ]),
      ),
      actions: [
        TextButton(
          onPressed: printing ? null : () => Navigator.of(context).pop(),
          child: Text('common.close'.tr()),
        ),
        FilledButton.icon(
          onPressed: printing ? null : onPrint,
          icon: printing
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.print, size: 18),
          label: Text('proforma.print'.tr()),
        ),
      ],
    );
  }

  Widget _totalRow(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
          Text(value, style: const TextStyle(fontSize: 13)),
        ]),
      );
}

class _ProformaDialogHost extends StatefulWidget {
  const _ProformaDialogHost({
    required this.order,
    this.tableName,
    required this.onSendPrint,
  });

  final Map<String, dynamic> order;
  final String? tableName;
  final Future<Map<String, dynamic>> Function() onSendPrint;

  @override
  State<_ProformaDialogHost> createState() => _ProformaDialogHostState();
}

class _ProformaDialogHostState extends State<_ProformaDialogHost> {
  bool _printing = false;

  Future<void> _print() async {
    setState(() => _printing = true);
    try {
      final res = await widget.onSendPrint();
      if (!mounted) return;
      final err = res['error'];
      if (err != null) {
        AppToast.error(
            context, 'proforma.print_failed'.tr(namedArgs: {'error': '$err'}));
      } else if (res['proformaQueued'] == false) {
        AppToast.warning(context, 'proforma.no_printer'.tr());
      } else {
        AppToast.success(context, 'proforma.printed'.tr());
        Navigator.of(context).pop();
        return;
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(
            context, 'proforma.print_failed'.tr(namedArgs: {'error': '$e'}));
      }
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  @override
  Widget build(BuildContext context) => ProformaDialog(
        order: widget.order,
        tableName: widget.tableName,
        printing: _printing,
        onPrint: _print,
      );
}
