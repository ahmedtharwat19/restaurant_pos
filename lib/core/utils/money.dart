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

  /// Parses an EGP amount typed by the user ("50", "50.5", "50,50",
  /// "50٫50", Arabic-Indic digits) and returns piasters.
  static int? parseOrNull(String input) {
    var s = input.trim();
    if (s.isEmpty) return null;
    const arabicDigits = {
      '٠': '0',
      '١': '1',
      '٢': '2',
      '٣': '3',
      '٤': '4',
      '٥': '5',
      '٦': '6',
      '٧': '7',
      '٨': '8',
      '٩': '9',
    };
    s = s.split('').map((c) => arabicDigits[c] ?? c).join();
    s = s.replaceAll('٫', '.').replaceAll('٬', '');
    final hasComma = s.contains(',');
    final hasDot = s.contains('.');
    if (hasComma && hasDot) {
      s = s.replaceAll(',', '');
    } else if (hasComma) {
      final parts = s.split(',');
      if (parts.length == 2 && parts[1].length == 2) {
        s = '${parts[0]}.${parts[1]}';
      } else {
        s = s.replaceAll(',', '');
      }
    }
    s = s.replaceAll(RegExp(r'\s'), '');
    final v = double.tryParse(s);
    if (v == null) return null;
    if (v < 0) return null;
    final piastres = (v * 100).round();
    return v == 0 ? 0 : piastres;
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
