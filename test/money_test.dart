import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos/core/utils/money.dart';

void main() {
  group('Money.format', () {
    test('zero', () => expect(Money.format(0), '0.00'));
    test('one piastre', () => expect(Money.format(1), '0.01'));
    test('forty-five pounds', () => expect(Money.format(4500), '45.00'));
    test('negative', () => expect(Money.format(-250), '-2.50'));
  });

  group('Money.parseOrNull', () {
    test('integer EGP', () => expect(Money.parseOrNull('50'), 5000));
    test('decimal point', () => expect(Money.parseOrNull('50.5'), 5050));
    test('decimal comma', () => expect(Money.parseOrNull('50,50'), 5050));
    test('Arabic decimal separator',
        () => expect(Money.parseOrNull('٥٠٫٥٠'), 5050));
    test('Arabic-Indic digits', () => expect(Money.parseOrNull('٥٠'), 5000));
    test('thousands separator',
        () => expect(Money.parseOrNull('1,000'), 100000));
    test('mixed thousands and decimal',
        () => expect(Money.parseOrNull('1,234.50'), 123450));
    test('whitespace', () => expect(Money.parseOrNull(' 50.5 '), 5050));
    test('zero', () => expect(Money.parseOrNull('0'), 0));
    test('negative rejected', () => expect(Money.parseOrNull('-1'), isNull));
    test('invalid rejected', () => expect(Money.parseOrNull('abc'), isNull));
    test('empty rejected', () => expect(Money.parseOrNull(''), isNull));
  });

  group('Money totals', () {
    test('net and tax extraction', () {
      final t = Money.totals(subtotal: 10000, taxRateBp: 1400);
      expect(t.net, 8771);
      expect(t.tax, 1229);
    });
  });
}
