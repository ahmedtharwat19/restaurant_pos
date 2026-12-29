import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Map<String, String> _flatten(Map<String, dynamic> src, [String prefix = '']) {
  final out = <String, String>{};
  src.forEach((key, value) {
    final full = prefix.isEmpty ? key : '$prefix.$key';
    if (value is Map<String, dynamic>) {
      out.addAll(_flatten(value, full));
    } else {
      out[full] = value as String;
    }
  });
  return out;
}

void main() {
  test('ar and en translation files have identical keys', () {
    final root = Directory.current.path;
    final ar = _flatten(
        jsonDecode(File('$root/assets/translations/ar.json').readAsStringSync())
            as Map<String, dynamic>);
    final en = _flatten(
        jsonDecode(File('$root/assets/translations/en.json').readAsStringSync())
            as Map<String, dynamic>);

    expect(ar.keys.toSet(), equals(en.keys.toSet()));
    expect(ar.isNotEmpty, isTrue);
  });

  test('all translation keys used in lib exist in both locales', () {
    final root = Directory.current.path;
    final ar = _flatten(
        jsonDecode(File('$root/assets/translations/ar.json').readAsStringSync())
            as Map<String, dynamic>);
    final en = _flatten(
        jsonDecode(File('$root/assets/translations/en.json').readAsStringSync())
            as Map<String, dynamic>);
    final keyRe = RegExp(r"'([a-z][a-z0-9_.]+)'\.tr\(");
    final used = <String>{};
    for (final file in Directory('$root/lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      final src = file.readAsStringSync();
      for (final m in keyRe.allMatches(src)) {
        used.add(m.group(1)!);
      }
    }

    expect(used, isNotEmpty);
    for (final key in used) {
      expect(ar.containsKey(key), isTrue, reason: 'Missing ar key: $key');
      expect(en.containsKey(key), isTrue, reason: 'Missing en key: $key');
      final placeholders = RegExp(r'\{([a-zA-Z0-9_]+)\}')
          .allMatches(ar[key]!)
          .map((m) => m.group(1))
          .toSet();
      expect(
          placeholders,
          equals(RegExp(r'\{([a-zA-Z0-9_]+)\}')
              .allMatches(en[key]!)
              .map((m) => m.group(1))
              .toSet()),
          reason: 'Placeholder mismatch for $key');
    }
  });

  test('feature screens contain no hardcoded Arabic UI text', () {
    final root = Directory.current.path;
    final arabic = RegExp(r"[\u0600-\u06FF]");
    final literal = RegExp(r"'([^'\n]+)'");
    final violations = <String>[];
    for (final file in Directory('$root/lib/features')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) =>
            f.path.endsWith('.dart') &&
            // Legacy persisted role values compared against stored preferences.
            !f.path.endsWith('connect_host_screen.dart'))) {
      final lines = file.readAsStringSync().split('\n');
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].trim();
        if (line.startsWith('//') ||
            line.startsWith('*') ||
            line.startsWith('/*') ||
            !arabic.hasMatch(line)) {
          continue;
        }
        for (final m in literal.allMatches(line)) {
          if (arabic.hasMatch(m.group(1)!)) {
            violations.add('${file.path}:${i + 1}: ${m.group(1)}');
          }
        }
      }
    }
    expect(violations, isEmpty, reason: violations.join('\n'));
  });
}
