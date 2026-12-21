import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos/core/utils/amount_in_words.dart';

void main() {
  group('AmountInWords.arabic', () {
    test('zero', () => expect(AmountInWords.arabic(0), 'صفر جنيه'));
    test('one pound', () => expect(AmountInWords.arabic(100), 'جنيه'));
    test('one piastre', () => expect(AmountInWords.arabic(1), 'قرش'));
    test(
        'fifty pounds', () => expect(AmountInWords.arabic(5000), 'خمسون جنيه'));
    test('fifty pounds and fifty piastres',
        () => expect(AmountInWords.arabic(5050), 'خمسون جنيه وخمسون قرش'));
    test('one hundred pounds',
        () => expect(AmountInWords.arabic(10000), 'مئة جنيه'));
    test('one pound and two piastres',
        () => expect(AmountInWords.arabic(102), 'جنيه وقرشان'));
    test(
        'twelve pounds and forty-five piastres',
        () => expect(AmountInWords.arabic(12345),
            'مئة وثلاثة وعشرين جنيه وخمسة وأربعون قرش'));
    test('two thousand pounds',
        () => expect(AmountInWords.arabic(200000), 'ألفان جنيه'));
  });

  group('AmountInWords.english', () {
    test(
        'zero', () => expect(AmountInWords.english(0), 'Zero Egyptian Pounds'));
    test('one pound',
        () => expect(AmountInWords.english(100), 'One Egyptian Pound'));
    test('one piastre', () => expect(AmountInWords.english(1), 'One Piastre'));
    test('fifty pounds',
        () => expect(AmountInWords.english(5000), 'Fifty Egyptian Pounds'));
    test(
        'fifty pounds and fifty piastres',
        () => expect(AmountInWords.english(5050),
            'Fifty Egyptian Pounds and Fifty Piastres'));
    test(
        'one hundred pounds',
        () => expect(
            AmountInWords.english(10000), 'One Hundred Egyptian Pounds'));
    test(
        'one pound and two piastres',
        () => expect(
            AmountInWords.english(102), 'One Egyptian Pound and Two Piastres'));
    test(
        'twelve pounds and forty-five piastres',
        () => expect(AmountInWords.english(12345),
            'One Hundred and Twenty-Three Egyptian Pounds and Forty-Five Piastres'));
    test(
        'two thousand pounds',
        () => expect(
            AmountInWords.english(200000), 'Two Thousand Egyptian Pounds'));
  });
}
