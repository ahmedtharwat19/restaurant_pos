import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos/core/utils/money.dart';

void main() {
  test('114 inclusive 14% => net 100, tax 14', () {
    final r = Money.totals(subtotal: 11400, taxRateBp: 1400);
    expect(r.gross, 11400);
    expect(r.net, 10000);
    expect(r.tax, 1400);
  });

  test('service before tax extraction', () {
    final r = Money.totals(subtotal: 10000, service: 1400, taxRateBp: 1400);
    expect(r.gross, 11400);
    expect(r.net, 10000);
  });

  test('format negative refund', () {
    expect(Money.format(-1), '-0.01');
    expect(Money.format(-150), '-1.50');
    expect(Money.format(11400), '114.00');
  });
}
