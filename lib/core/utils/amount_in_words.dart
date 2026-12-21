/// Converts a money amount (stored in piasters) to words in Arabic and English.
class AmountInWords {
  static String arabic(int piastres) {
    if (piastres < 0) return 'سالب ${arabic(-piastres)}';
    final pounds = piastres ~/ 100;
    final cents = piastres % 100;
    final parts = <String>[];
    if (pounds > 0) {
      parts.add(_arabicMoney(pounds, 'جنيه', 'جنيهان', 'جنيهات', 'جنيه'));
    }
    if (cents > 0) {
      parts.add(_arabicMoney(cents, 'قرش', 'قرشان', 'أقيسة', 'قرش'));
    }
    return parts.isEmpty ? 'صفر جنيه' : parts.join(' و');
  }

  static String english(int piastres) {
    if (piastres < 0) return 'minus ${english(-piastres)}';
    final pounds = piastres ~/ 100;
    final cents = piastres % 100;
    final parts = <String>[];
    if (pounds > 0) {
      parts.add(_englishMoney(pounds, 'Egyptian Pound', 'Egyptian Pounds'));
    }
    if (cents > 0) {
      parts.add(_englishMoney(cents, 'Piastre', 'Piastres'));
    }
    return parts.isEmpty ? 'Zero Egyptian Pounds' : parts.join(' and ');
  }

  static String _arabicMoney(int n, String singular, String dual,
      String plural3to10, String pluralMany) {
    if (n == 1) return singular;
    if (n == 2) return dual;
    if (n >= 3 && n <= 10) return '${_arabicNumber(n)} $plural3to10';
    return '${_arabicNumber(n)} $singular';
  }

  static String _englishMoney(int n, String singular, String plural) {
    if (n == 1) return 'One $singular';
    return '${_titleCase(_englishNumber(n))} $plural';
  }

  static String _capitalize(String s) =>
      s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

  static String _titleCase(String s) {
    final words = s.split(' ');
    for (var i = 0; i < words.length; i++) {
      if (words[i] != 'and') words[i] = _capWord(words[i]);
    }
    return words.join(' ');
  }

  static String _capWord(String w) {
    final parts = w.split('-');
    return parts.map(_capitalize).join('-');
  }

  static String _arabicNumber(int n) {
    if (n < 1000) return _arabicHundreds(n);
    if (n < 1000000) {
      final th = n ~/ 1000;
      final r = n % 1000;
      final left = _arabicMoney(th, 'ألف', 'ألفان', 'آلاف', 'ألف');
      return r == 0 ? left : '$left و${_arabicNumber(r)}';
    }
    final m = n ~/ 1000000;
    final r = n % 1000000;
    final left = _arabicMoney(m, 'مليون', 'مليونان', 'ملايين', 'مليون');
    return r == 0 ? left : '$left و${_arabicNumber(r)}';
  }

  static String _arabicHundreds(int n) {
    if (n < 100) return _arabicUnder100(n);
    final h = n ~/ 100;
    final r = n % 100;
    final hundred = switch (h) {
      1 => 'مئة',
      2 => 'مئتان',
      _ => '${_arabicUnder100(h)} مئة',
    };
    return r == 0 ? hundred : '$hundred و${_arabicUnder100(r)}';
  }

  static String _arabicUnder100(int n) {
    const units = [
      'صفر',
      'واحد',
      'اثنان',
      'ثلاثة',
      'أربعة',
      'خمسة',
      'ستة',
      'سبعة',
      'ثمانية',
      'تسعة',
    ];
    const teens = [
      'عشرة',
      'أحد عشر',
      'اثنا عشر',
      'ثلاثة عشر',
      'أربعة عشر',
      'خمسة عشر',
      'ستة عشر',
      'سبعة عشر',
      'ثمانية عشر',
      'تسعة عشر',
    ];
    const tens = [
      '',
      '',
      'عشرين',
      'ثلاثون',
      'أربعون',
      'خمسون',
      'ستون',
      'سبعون',
      'ثمانون',
      'تسعون',
    ];
    if (n < 10) return units[n];
    if (n < 20) return teens[n - 10];
    final t = n ~/ 10;
    final r = n % 10;
    if (r == 0) return tens[t];
    return '${units[r]} و${tens[t]}';
  }

  static String _englishNumber(int n) {
    if (n < 100) return _englishUnder100(n);
    if (n < 1000) {
      final h = n ~/ 100;
      final r = n % 100;
      final hundred = '${_englishUnder100(h)} hundred';
      return r == 0 ? hundred : '$hundred and ${_englishUnder100(r)}';
    }
    if (n < 1000000) {
      final th = n ~/ 1000;
      final r = n % 1000;
      final left = th == 1 ? 'one thousand' : '${_englishNumber(th)} thousand';
      return r == 0 ? left : '$left ${_englishUnder100(r)}';
    }
    final m = n ~/ 1000000;
    final r = n % 1000000;
    final left = m == 1 ? 'one million' : '${_englishNumber(m)} million';
    return r == 0 ? left : '$left ${_englishNumber(r)}';
  }

  static String _englishUnder100(int n) {
    const units = [
      'zero',
      'one',
      'two',
      'three',
      'four',
      'five',
      'six',
      'seven',
      'eight',
      'nine',
    ];
    const teens = [
      'ten',
      'eleven',
      'twelve',
      'thirteen',
      'fourteen',
      'fifteen',
      'sixteen',
      'seventeen',
      'eighteen',
      'nineteen',
    ];
    const tens = [
      '',
      '',
      'twenty',
      'thirty',
      'forty',
      'fifty',
      'sixty',
      'seventy',
      'eighty',
      'ninety',
    ];
    if (n < 10) return units[n];
    if (n < 20) return teens[n - 10];
    final t = n ~/ 10;
    final r = n % 10;
    if (r == 0) return tens[t];
    return '${tens[t]}-${units[r]}';
  }
}
