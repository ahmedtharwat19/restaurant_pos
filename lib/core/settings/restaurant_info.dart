import 'dart:convert';

import 'package:drift/drift.dart';

import '../db/app_database.dart';

/// Restaurant data stored in settings table (editable by manager).
class RestaurantInfo {
  const RestaurantInfo({
    this.name = '',
    this.address = '',
    this.phone = '',
    this.taxNumber = '',
    this.receiptFooter = 'شكرا لزيارتكم',
    this.currency = 'EGP',
  });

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
      receiptFooter: await get('receiptFooter', 'شكرا لزيارتكم'),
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
