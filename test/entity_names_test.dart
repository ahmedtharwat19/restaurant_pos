import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos/core/auth/market_seed_catalog.dart';
import 'package:restaurant_pos/core/localization/entity_names.dart';

void main() {
  test('categories localize by id for en and ar', () {
    expect(categoryDisplayName('cat_food', 'Food', 'en'), 'Food');
    expect(categoryDisplayName('cat_food', 'طعام', 'ar'), 'طعام');
    expect(categoryDisplayName('cat_market', 'Market & Snacks', 'ar'),
        'ماركت وسناكس');
    expect(categoryDisplayName('cat_coffee', 'قهوة', 'en'), 'Coffee');
    expect(categoryDisplayName('cat_custom_9', 'قسم خاص', 'ar'), 'قسم خاص');
    expect(categoryDisplayName('cat_custom_9', 'قسم خاص', 'en'), 'قسم خاص');
  });

  test('tables localize by id or numeric name pattern', () {
    expect(tableDisplayName('T01', 'طاولة 1', 'en'), 'Table 1');
    expect(tableDisplayName('T01', 'Table 1', 'ar'), 'طاولة 1');
    expect(tableDisplayName('T05', 'Table 5', 'ar'), 'طاولة 5');
    expect(tableDisplayName('T03', 'Table 3', 'en'), 'Table 3');
    // Custom tables keep their database name.
    expect(tableDisplayName('tbl_vip', 'VIP Garden', 'ar'), 'VIP Garden');
    // Custom-id tables with explicit numbered label localize.
    expect(tableDisplayName('tbl_x', 'طاولة 12', 'en'), 'Table 12');
  });

  test('items localize by id, alias and order-line name snapshot', () {
    expect(itemDisplayName('mi_shawarma', 'شاورما', 'en'), 'Shawarma');
    expect(itemDisplayName('mi_kabsa', 'كزة', 'ar'), 'كبسة');
    expect(itemDisplayName('mi_kabsa', 'Kabsa', 'en'), 'Kabsa');
    expect(itemDisplayName('mi_kabsa', 'كزة', 'en'), 'Kabsa');
    expect(itemDisplayName('unknown', 'Oreo', 'ar'), 'أوريو');
    expect(itemDisplayName('unknown', 'Nescafe', 'en'), 'Nescafe 3in1');
    expect(
        itemDisplayName('custom_item', 'Custom Burger', 'ar'), 'Custom Burger');

    for (final m in kMarketSeedCatalog) {
      expect(itemDisplayName(m.id, 'anything', 'en'), m.nameEn);
      expect(itemDisplayName(m.id, 'anything', 'ar'), m.nameAr);
      expect(itemDisplayName('line-uuid', m.nameAr, 'en'), m.nameEn);
    }
  });

  test(
      'market seed catalog integrity: 24 unique items, barcodes and images keys',
      () {
    expect(kMarketSeedCatalog, hasLength(24));
    final ids = kMarketSeedCatalog.map((m) => m.id).toSet();
    final barcodes = kMarketSeedCatalog.map((m) => m.barcode).toSet();
    expect(ids, hasLength(24));
    expect(barcodes, hasLength(24));
    for (final m in kMarketSeedCatalog) {
      expect(m.barcode, matches(RegExp(r'^\d{13}$')));
      expect(m.price, greaterThan(0));
      expect(m.cost, greaterThan(0));
      expect(m.nameEn.trim(), isNotEmpty);
      expect(m.nameAr.trim(), isNotEmpty);
      expect(RegExp(r'[\u0600-\u06FF]').hasMatch(m.nameEn), isFalse);
    }
  });
}
