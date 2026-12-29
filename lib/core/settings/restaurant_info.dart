import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:easy_localization/easy_localization.dart';

import '../db/app_database.dart';

/// Restaurant data stored in settings table (editable by manager).
class RestaurantInfo {
  RestaurantInfo({
    this.name = '',
    this.address = '',
    this.phone = '',
    this.taxNumber = '',
    String? receiptFooter,
    this.currency = 'EGP',
  }) : receiptFooter = receiptFooter ?? _defaultFooter;

  static String get _defaultFooter {
    const key = 'settings.default_receipt_footer';
    // `.trExists()` avoids the "key not found" warning in unit tests that
    // call core helpers before EasyLocalization has loaded its assets.
    return key.trExists() ? key.tr() : 'Thank you for visiting';
  }

  final String name, address, phone, taxNumber, receiptFooter, currency;

  static Future<RestaurantInfo> load(AppDatabase db) async {
    Future<String> get(String k, String fb) async {
      final r = await (db.select(db.settings)..where((t) => t.key.equals(k)))
          .getSingleOrNull();
      if (r == null) return fb;
      final v = jsonDecode(r.valueJson);
      return v is String ? v : '$v';
    }

    return RestaurantInfo(
      name: await get('restaurantName', ''),
      address: await get('restaurantAddress', ''),
      phone: await get('restaurantPhone', ''),
      taxNumber: await get('taxNumber', ''),
      receiptFooter: await get('receiptFooter', _defaultFooter),
      currency: await get('currency', 'EGP'),
    );
  }

  Future<void> save(AppDatabase db, String userId) async {
    final values = {
      'restaurantName': name,
      'restaurantAddress': address,
      'restaurantPhone': phone,
      'taxNumber': taxNumber,
      'receiptFooter': receiptFooter,
      'currency': currency,
    };
    await db.transaction(() async {
      for (final e in values.entries) {
        await db.into(db.settings).insertOnConflictUpdate(
              SettingsCompanion.insert(
                key: e.key,
                valueJson: jsonEncode(e.value),
                updatedAt: DateTime.now(),
                updatedBy: Value(userId),
              ),
            );
      }
    });
  }
}
