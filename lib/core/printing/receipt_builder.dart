import 'dart:convert';

import '../settings/restaurant_info.dart';
import '../utils/amount_in_words.dart';
import '../utils/money.dart';

/// ESC/POS receipt + kitchen ticket builder (80mm = 48 chars, 58mm = 32).
/// NOTE: Arabic on thermal printers needs printer codepage or raster/image mode;
/// numbers, totals and layout below are printer-safe.
class ReceiptBuilder {
  ReceiptBuilder({this.width = 48});
  final int width;

  List<int> _cmd(List<int> b) => b;
  List<int> _line(String t) => [...utf8.encode(t), '\n'.codeUnitAt(0)];

  String _row(String a, String b) {
    final gap = width - a.length - b.length;
    return gap > 0 ? '$a${' ' * gap}$b' : '$a $b';
  }

  String get _sep => '-' * width;

  List<int> receipt(
    RestaurantInfo info,
    Map<String, dynamic> order, {
    List<Map<String, dynamic>> payments = const [],
  }) {
    final out = <int>[..._cmd([0x1B, 0x40])]; // init
    out.addAll(_cmd([0x1B, 0x61, 1])); // center
    out.addAll(_cmd([0x1B, 0x45, 1]));
    out.addAll(_line(info.name));
    out.addAll(_cmd([0x1B, 0x45, 0]));
    if (info.address.isNotEmpty) out.addAll(_line(info.address));
    if (info.phone.isNotEmpty) out.addAll(_line('Tel: ${info.phone}'));
    if (info.taxNumber.isNotEmpty) out.addAll(_line('Tax No: ${info.taxNumber}'));
    out.addAll(_cmd([0x1B, 0x61, 0]));
    out.addAll(_line(_sep));
    out.addAll(_line(_row('Order: ${order['orderNo']}', '${order['orderType']}')));
    if (order['customerLabel'] != null) {
      out.addAll(_line('Name: ${order['customerLabel']}'));
    }
    if (order['tableId'] != null) out.addAll(_line('Table: ${order['tableId']}'));
    out.addAll(_line(_sep));
    for (final raw in (order['items'] ?? const [])) {
      final i = Map<String, dynamic>.from(raw as Map);
      if (i['status'] == 'cancelled') continue;
      final price = i['price'] as int;
      final qty = i['qty'] as int;
      out.addAll(_line(_row('$qty x ${i['name']}', Money.format(price * qty))));
      if (i['notes'] != null) out.addAll(_line('   * ${i['notes']}'));
    }
    out.addAll(_line(_sep));
    out.addAll(_line(_row('Subtotal', Money.format(order['subtotal'] as int))));
    final discount = (order['discount'] as int?) ?? 0;
    if (discount > 0) {
      out.addAll(_line(_row('Discount', '-${Money.format(discount)}')));
    }
    final service = (order['service'] as int?) ?? 0;
    if (service > 0) {
      out.addAll(_line(_row('Service', Money.format(service))));
    }
    out.addAll(_line(_row('VAT (included)', Money.format(order['tax'] as int))));
    out.addAll(_cmd([0x1B, 0x45, 1]));
    out.addAll(_line(
      _row('TOTAL ${info.currency}', Money.format(order['total'] as int)),
    ));
    out.addAll(_line('بالحروف: ${AmountInWords.arabic(order['total'] as int)}'));
    out.addAll(_line('In words: ${AmountInWords.english(order['total'] as int)}'));
    out.addAll(_cmd([0x1B, 0x45, 0]));
    for (final pay in payments) {
      out.addAll(
        _line(_row('${pay['method']}', Money.format(pay['amount'] as int))),
      );
    }
    if (order['change'] != null) {
      out.addAll(_line(_row('Change', Money.format(order['change'] as int))));
    }
    out.addAll(_line(_sep));
    out.addAll(_cmd([0x1B, 0x61, 1]));
    out.addAll(_line(info.receiptFooter));
    out.addAll(_line('Powered by PureSip'));
    out.addAll(_line('\n\n'));
    out.addAll(_cmd([0x1D, 0x56, 0])); // cut
    return out;
  }

  List<int> kitchenTicket(
    Map<String, dynamic> order,
    List<Map<String, dynamic>> newItems,
  ) {
    final out = <int>[
      ..._cmd([0x1B, 0x40]),
      ..._cmd([0x1B, 0x61, 1]),
      ..._cmd([0x1B, 0x45, 1]),
    ];
    out.addAll(_line(
      order['orderType'] == 'takeaway' ? '*** TAKEAWAY ***' : '*** DINE IN ***',
    ));
    out.addAll(_line('Order: ${order['orderNo']}'));
    out.addAll(_cmd([0x1B, 0x45, 0]));
    out.addAll(_cmd([0x1B, 0x61, 0]));
    out.addAll(_line(_sep));
    for (final i in newItems) {
      if (i['status'] == 'cancelled') continue;
      out.addAll(_line('${i['qty']} x ${i['name']}'));
      if (i['notes'] != null) out.addAll(_line('   * ${i['notes']}'));
    }
    out.addAll(_line('\n\n'));
    out.addAll(_cmd([0x1D, 0x56, 0]));
    return out;
  }
}
