/// Localized display names for built-in categories, tables and menu items.
///
/// Pure Dart and web-safe (no `dart:io`, DB or Flutter imports). Custom entities
/// created by the manager fall back to their database `name`.
///
/// Callers should read `context.locale.languageCode` inside `build` so the
/// widget rebuilds and switches names immediately when the language changes.
library;

import '../auth/market_seed_catalog.dart';

const Map<String, Map<String, String>> _categoryNames = {
  'cat_food': {'en': 'Food', 'ar': 'طعام'},
  'cat_drinks': {'en': 'Drinks', 'ar': 'مشروبات'},
  'cat_hot_meals': {'en': 'Hot Meals', 'ar': 'وجبات ساخنة'},
  'cat_salads': {'en': 'Salads', 'ar': 'سلطات'},
  'cat_market': {'en': 'Market & Snacks', 'ar': 'ماركت وسناكس'},
  'cat_juices': {'en': 'Juices', 'ar': 'عصائر'},
  'cat_cigarettes': {'en': 'Cigarettes', 'ar': 'سجائر'},
  'cat_coffee': {'en': 'Coffee', 'ar': 'قهوة'},
};

const Map<String, Map<String, String>> _baseItemNames = {
  'mi_shawarma': {'en': 'Shawarma', 'ar': 'شاورما'},
  'mi_fries': {'en': 'Fries', 'ar': 'بطاطس'},
  'mi_cola': {'en': 'Cola', 'ar': 'كولا'},
  'mi_grilled_chicken': {'en': 'Grilled Chicken', 'ar': 'دجاج مشوي'},
  'mi_kabsa': {'en': 'Kabsa', 'ar': 'كبسة'},
  'mi_falafel_plate': {'en': 'Falafel Plate', 'ar': 'طبق فلافل'},
  'mi_fattoush': {'en': 'Fattoush', 'ar': 'فتوش'},
  'mi_caesar': {'en': 'Caesar Chicken', 'ar': 'سيزر دجاج'},
};

final Map<String, Map<String, String>> _itemNames = {
  ..._baseItemNames,
  for (final m in kMarketSeedCatalog) m.id: {'en': m.nameEn, 'ar': m.nameAr},
};

final Map<String, String> _itemNameAliases = {
  for (final e in _itemNames.entries) ...{
    e.value['en']!: e.key,
    e.value['ar']!: e.key,
  },
  // Historical seed names stored on old order lines or old rows.
  'كزة': 'mi_kabsa',
  'Oreo': 'mk_oreo',
  'Nescafe': 'cf_nescafe_3in1',
};

final RegExp _tableNameRe = RegExp(r'^(?:طاولة|Table)\s+(\d+)$');

bool _isAr(String langCode) => langCode.toLowerCase().startsWith('ar');

/// Localized category name by id, or [fallback] for custom categories.
String categoryDisplayName(String id, String fallback, String langCode) {
  final names = _categoryNames[id];
  if (names == null) {
    // Also localize custom-id categories that still carry a built-in label.
    for (final entry in _categoryNames.values) {
      if (entry['en'] == fallback.trim() || entry['ar'] == fallback.trim()) {
        return entry[_isAr(langCode) ? 'ar' : 'en']!;
      }
    }
    return fallback;
  }
  return names[_isAr(langCode) ? 'ar' : 'en'] ?? fallback;
}

/// Localized table name for built-in `T01`–`T05` (or `طاولة N`/`Table N`) names.
String tableDisplayName(String id, String fallback, String langCode) {
  final m = _tableNameRe.firstMatch(fallback.trim());
  final numMatch = RegExp(r'^T0*(\d+)$').firstMatch(id.trim());
  final numStr = m?.group(1) ??
      (numMatch != null && _isKnownTableId(id) ? numMatch.group(1) : null);
  if (numStr == null) return fallback;
  final n = int.tryParse(numStr);
  if (n == null || n <= 0) return fallback;
  return _isAr(langCode) ? 'طاولة $n' : 'Table $n';
}

bool _isKnownTableId(String id) {
  final m = RegExp(r'^T0*(\d+)$').firstMatch(id.trim());
  if (m == null) return false;
  final n = int.tryParse(m.group(1)!) ?? 0;
  return n >= 1 && n <= 5;
}

/// Localized menu item name by `menuItemId`/`id`, falling back to matching
/// [fallback] (useful for order lines that carry a stored name snapshot).
String itemDisplayName(String id, String fallback, String langCode) {
  final lang = _isAr(langCode) ? 'ar' : 'en';
  final byId = _itemNames[id];
  if (byId != null) return byId[lang] ?? fallback;
  final aliasId = _itemNameAliases[fallback.trim()];
  if (aliasId != null) return _itemNames[aliasId]![lang]!;
  return fallback;
}
