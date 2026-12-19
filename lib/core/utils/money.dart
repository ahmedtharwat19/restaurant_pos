/// All money int piasters. Tax rate int basis points: 1400 = 14.00%
class Money {
  static int netFromGross(int gross, int taxRateBp) =>
      (gross * 10000) ~/ (10000 + taxRateBp);

  static int extractTax(int gross, int taxRateBp) =>
      gross - netFromGross(gross, taxRateBp);

  static String format(int v) {
    final sign = v < 0 ? '-' : '';
    final a = v.abs();
    return '$sign${a ~/ 100}.${(a % 100).toString().padLeft(2, '0')}';
  }

  static ({int gross, int net, int tax}) totals({
    required int subtotal,
    int discount = 0,
    int service = 0,
    int taxRateBp = 1400,
  }) {
    final gross = subtotal - discount + service;
    final net = netFromGross(gross, taxRateBp);
    return (gross: gross, net: net, tax: gross - net);
  }
}
