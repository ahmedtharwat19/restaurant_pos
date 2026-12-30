import 'package:easy_localization/easy_localization.dart';

import '../settings/restaurant_info.dart';
import '../utils/amount_in_words.dart';
import '../utils/money.dart';
import 'thermal_codepage.dart';

/// ESC/POS receipt + kitchen ticket builder (80mm = 48 chars, 58mm = 32).
/// Arabic uses the configured thermal code page (CP1256 by default, selectable
/// in Settings > Printers) so printer firmware renders shaping and RTL.
class ReceiptBuilder {
  ReceiptBuilder({this.width = 48, this.codePage = 'utf8'});
  final int width;
  final String codePage;

  List<int> get _init {
    final codeId = thermalCodePageIds[codePage];
    return [0x1B, 0x40, if (codeId != null) ...[0x1B, 0x74, codeId]];
  }

  List<int> _cmd(List<int> b) => b;
  List<int> _line(String t) => [...encodeThermal(t, codePage), '\n'.codeUnitAt(0)];

  String _row(String a, String b) {
    final gap = width - a.length - b.length;
    return gap > 0 ? '$a${' ' * gap}$b' : '$a $b';
  }

  int _unitPrice(Map<String, dynamic> item) {
    var price = (item['price'] as num?)?.toInt() ?? 0;
    for (final raw in (item['modifiers'] as List? ?? const [])) {
      if (raw is Map) {
        price += (raw['priceAdjustment'] as num?)?.toInt() ?? 0;
      }
    }
    return price;
  }

  void _appendModifiers(List<int> out, Map<String, dynamic> item) {
    for (final raw in (item['modifiers'] as List? ?? const [])) {
      if (raw is! Map) continue;
      final name = '${raw['name'] ?? ''}'.trim();
      final adj = (raw['priceAdjustment'] as num?)?.toInt() ?? 0;
      if (name.isEmpty && adj == 0) continue;
      final suffix = adj == 0 ? '' : ' (${adj > 0 ? '+' : '-'}${Money.format(adj.abs())})';
      out.addAll(_line('   + $name$suffix'));
    }
  }

  String get _sep => '-' * width;

  List<int> receipt(
    RestaurantInfo info,
    Map<String, dynamic> order, {
    List<Map<String, dynamic>> payments = const [],
  }) {
    final out = <int>[..._init]; // init
    out.addAll(_cmd([0x1B, 0x61, 1])); // center
    out.addAll(_cmd([0x1B, 0x45, 1]));
    out.addAll(_line(info.name));
    out.addAll(_cmd([0x1B, 0x45, 0]));
    if (info.address.isNotEmpty) out.addAll(_line(info.address));
    if (info.phone.isNotEmpty) out.addAll(_line('Tel: ${info.phone}'));
    if (info.taxNumber.isNotEmpty) {
      out.addAll(_line('Tax No: ${info.taxNumber}'));
    }
    out.addAll(_cmd([0x1B, 0x61, 0]));
    out.addAll(_line(_sep));
    out.addAll(
        _line(_row('Order: ${order['orderNo']}', '${order['orderType']}')));
    if (order['customerLabel'] != null) {
      out.addAll(_line('Name: ${order['customerLabel']}'));
    }
    if (order['tableId'] != null) {
      out.addAll(_line('Table: ${order['tableId']}'));
    }
    out.addAll(_line(_sep));
    for (final raw in (order['items'] ?? const [])) {
      final i = Map<String, dynamic>.from(raw as Map);
      if (i['status'] == 'cancelled') continue;
      final price = _unitPrice(i);
      final qty = i['qty'] as int;
      out.addAll(_line(_row('$qty x ${i['name']}', Money.format(price * qty))));
      _appendModifiers(out, i);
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
    out.addAll(
        _line(_row('VAT (included)', Money.format(order['tax'] as int))));
    out.addAll(_cmd([0x1B, 0x45, 1]));
    out.addAll(_line(
      _row('TOTAL ${info.currency}', Money.format(order['total'] as int)),
    ));
    final arWords = AmountInWords.arabic(order['total'] as int);
    const arKey = 'finance.amount_in_words_ar';
    out.addAll(_line(
        arKey.trExists() ? arKey.tr(namedArgs: {'amount': arWords}) : arWords));
    final enWords = AmountInWords.english(order['total'] as int);
    const enKey = 'finance.amount_in_words_en';
    out.addAll(_line(
        enKey.trExists() ? enKey.tr(namedArgs: {'amount': enWords}) : enWords));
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
      ..._init,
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
      _appendModifiers(out, i);
      if (i['notes'] != null) out.addAll(_line('   * ${i['notes']}'));
    }
    out.addAll(_line('\n\n'));
    out.addAll(_cmd([0x1D, 0x56, 0]));
    return out;
  }

  String _trOr(String key, String fallback, [Map<String, String>? args]) =>
      key.trExists() ? key.tr(namedArgs: args) : fallback;

  List<int> proforma(
    RestaurantInfo info,
    Map<String, dynamic> order, {
    String? tableName,
  }) {
    final out = <int>[..._init]; // init
    out.addAll(_cmd([0x1B, 0x61, 1])); // center
    out.addAll(_cmd([0x1B, 0x45, 1]));
    out.addAll(_line(_trOr('proforma.title', 'PROFORMA BILL')));
    out.addAll(_cmd([0x1B, 0x45, 0]));
    out.addAll(_line(info.name));
    if (info.address.isNotEmpty) out.addAll(_line(info.address));
    if (info.phone.isNotEmpty) out.addAll(_line('Tel: ${info.phone}'));
    out.addAll(_cmd([0x1B, 0x61, 0]));
    out.addAll(_line(_sep));
    final oType = order['orderType'] == 'takeaway'
        ? _trOr('order.takeaway', 'Takeaway')
        : _trOr('order.dine_in', 'Dine in');
    out.addAll(_line(_row('Order: ${order['orderNo']}', oType)));
    if (order['tableId'] != null || tableName != null) {
      out.addAll(_line(
          _trOr('proforma.table', 'Table: ${tableName ?? order['tableId']}', {
        'table': '${tableName ?? order['tableId']}',
      })));
    }
    if (order['customerLabel'] != null) {
      out.addAll(_line('Name: ${order['customerLabel']}'));
    }
    final createdRaw = order['createdAt']?.toString();
    final created =
        createdRaw != null ? DateTime.tryParse(createdRaw)?.toLocal() : null;
    final dt = created ?? DateTime.now();
    final dtStr = '${dt.year.toString().padLeft(4, '0')}-'
        '${dt.month.toString().padLeft(2, '0')}-'
        '${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}';
    out.addAll(_line(_trOr('proforma.date', 'Date: $dtStr', {'date': dtStr})));
    out.addAll(_line(_sep));
    final items = <Map<String, dynamic>>[
      for (final raw in (order['items'] as List? ?? const []))
        Map<String, dynamic>.from(raw as Map),
    ].where((i) => i['status'] != 'cancelled').toList();
    var fallbackSubtotal = 0;
    for (final i in items) {
      final price = _unitPrice(i);
      final qty = (i['qty'] as num?)?.toInt() ?? 0;
      fallbackSubtotal += price * qty;
      out.addAll(_line(_row('$qty x ${i['name']}', Money.format(price * qty))));
      _appendModifiers(out, i);
      if (i['notes'] != null && '${i['notes']}'.isNotEmpty) {
        out.addAll(_line('   * ${i['notes']}'));
      }
    }
    out.addAll(_line(_sep));
    final subtotal = (order['subtotal'] as num?)?.toInt() ?? fallbackSubtotal;
    out.addAll(_line(_row('Subtotal', Money.format(subtotal))));
    final discount = (order['discount'] as num?)?.toInt() ?? 0;
    if (discount > 0) {
      out.addAll(_line(_row('Discount', '-${Money.format(discount)}')));
    }
    final service = (order['service'] as num?)?.toInt() ?? 0;
    if (service > 0) {
      out.addAll(_line(_row('Service', Money.format(service))));
    }
    out.addAll(_line(_row(
        'VAT (included)', Money.format((order['tax'] as num?)?.toInt() ?? 0))));
    out.addAll(_cmd([0x1B, 0x45, 1]));
    out.addAll(_line(_row('TOTAL ${info.currency}',
        Money.format((order['total'] as num?)?.toInt() ?? 0))));
    out.addAll(_cmd([0x1B, 0x45, 0]));
    out.addAll(_line(_sep));
    out.addAll(_cmd([0x1B, 0x61, 1]));
    out.addAll(_cmd([0x1B, 0x45, 1]));
    out.addAll(
        _line(_trOr('proforma.not_final', 'Proforma - not a payment receipt')));
    out.addAll(_cmd([0x1B, 0x45, 0]));
    out.addAll(_line(info.receiptFooter));
    out.addAll(_line('Powered by PureSip'));
    out.addAll(_line('\n\n'));
    out.addAll(_cmd([0x1D, 0x56, 0])); // cut
    return out;
  }
}
