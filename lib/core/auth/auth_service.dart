import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' as crypto_pkg;
import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../db/app_database.dart';
import 'market_seed_catalog.dart';
import 'market_seed_images.dart';

class AuthService {
  AuthService(this.db);
  final AppDatabase db;

  static const _pbkdf2Iterations = 100000;

  /// Hash a PIN using PBKDF2-HMAC-SHA256 with a random salt.
  /// Returns a portable string: `pbkdf2v1:<iterations>$<saltBase64>$<hashBase64>`.
  /// Falls back to legacy SHA-256 if the stored hash lacks the `pbkdf2v1:` prefix.
  Future<String> hashPin(String salt, String pin) async {
    // This async variant is used for new hashes; the sync variant below is kept
    // for call sites that cannot await. New callers should use [hashPinAsync].
    return sha256.convert(utf8.encode('$salt:$pin')).toString();
  }

  /// Async PBKDF2 hash for new PINs.
  Future<String> hashPinAsync(String salt, String pin) async {
    final algorithm = crypto_pkg.Pbkdf2(
      macAlgorithm: crypto_pkg.Hmac.sha256(),
      iterations: _pbkdf2Iterations,
      bits: 256,
    );
    final key = await algorithm.deriveKey(
      secretKey: crypto_pkg.SecretKey(utf8.encode(pin)),
      nonce: utf8.encode(salt),
    );
    final bytes = (await key.extract()).bytes;
    return 'pbkdf2v1:$_pbkdf2Iterations\$'
        '${base64Url.encode(utf8.encode(salt))}\$'
        '${base64Url.encode(bytes)}';
  }

  /// Verify a PIN against a stored hash. Supports legacy SHA-256 and PBKDF2.
  Future<bool> verifyPin(String storedHash, String salt, String pin) async {
    if (storedHash.startsWith('pbkdf2v1:')) {
      try {
        final parts = storedHash.substring('pbkdf2v1:'.length).split('\$');
        if (parts.length != 3) return false;
        final iterations = int.tryParse(parts[0]) ?? _pbkdf2Iterations;
        final saltBytes = base64Url.decode(parts[1]);
        final expected = base64Url.decode(parts[2]);
        final algorithm = crypto_pkg.Pbkdf2(
          macAlgorithm: crypto_pkg.Hmac.sha256(),
          iterations: iterations,
          bits: expected.length * 8,
        );
        final key = await algorithm.deriveKey(
          secretKey: crypto_pkg.SecretKey(utf8.encode(pin)),
          nonce: saltBytes,
        );
        final actual = (await key.extract()).bytes;
        return _constEq(actual, expected);
      } catch (_) {
        return false;
      }
    }
    // Legacy SHA-256 fallback
    final expected = sha256.convert(utf8.encode('$salt:$pin')).toString();
    return _constEq(utf8.encode(expected), utf8.encode(storedHash));
  }

  bool _constEq(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// Generate a random salt string for a new user.
  String _newSalt() {
    final rnd = Random.secure();
    return base64Url.encode(List<int>.generate(16, (_) => rnd.nextInt(256)));
  }

  Future<bool> hasAnyAdmin() async =>
      (await (db.select(db.users)..where((t) => t.role.equals('manager')))
              .get())
          .isNotEmpty;

  /// Bootstrap: first Admin only, NO default user/PIN.
  /// Runs the admin-existence check inside the transaction to prevent
  /// race conditions when two devices bootstrap simultaneously.
  Future<void> bootstrap(
    String restaurant,
    String adminId,
    String name,
    String pin,
  ) async {
    if (restaurant.trim().isEmpty || name.trim().isEmpty || pin.length < 4) {
      throw ArgumentError('invalid bootstrap details');
    }
    final dup =
        await (db.select(db.users)..where((t) => t.name.equals(name))).get();
    if (dup.isNotEmpty) throw StateError('name_already_exists');
    await db.transaction(() async {
      final already = await (db.select(db.users)
            ..where((t) => t.role.equals('manager')))
          .get();
      if (already.isNotEmpty) throw StateError('already bootstrapped');
      final now = DateTime.now();
      await db.into(db.settings).insert(SettingsCompanion.insert(
            key: 'restaurantName',
            valueJson: jsonEncode(restaurant),
            updatedAt: now,
          ));
      final salt = _newSalt();
      await db.into(db.users).insert(UsersCompanion.insert(
            id: adminId,
            name: name,
            role: 'manager',
            pinHash: await hashPinAsync(salt, pin),
            pinSalt: Value(salt),
            updatedAt: now,
          ));
      await db.into(db.settings).insert(SettingsCompanion.insert(
            key: 'serviceTaxable',
            valueJson: 'true',
            updatedAt: now,
          ));
      for (final e in {
        'restaurantAddress': '',
        'restaurantPhone': '',
        'taxNumber': '',
        'receiptFooter': 'Thank you for your visit - Powered by PureSip',
        'currency': 'EGP',
      }.entries) {
        await db.into(db.settings).insert(SettingsCompanion.insert(
              key: e.key,
              valueJson: jsonEncode(e.value),
              updatedAt: now,
            ));
      }
      for (final e in {
        'defaultTaxRate': 1400,
        'servicePct': 0,
        'maxDiscountPctForCashier': 1000,
      }.entries) {
        await db.into(db.settings).insert(SettingsCompanion.insert(
              key: e.key,
              valueJson: '${e.value}',
              updatedAt: now,
            ));
      }
      await db.into(db.settings).insert(SettingsCompanion.insert(
            key: 'taxMode',
            valueJson: '"inclusive"',
            updatedAt: now,
          ));
      for (final cat in [
        ('cat_food', 'Food', 1, 'kitchen'),
        ('cat_drinks', 'Drinks', 2, 'direct'),
        ('cat_hot_meals', 'Hot Meals', 3, 'kitchen'),
        ('cat_salads', 'Salads', 4, 'kitchen'),
      ]) {
        await db.into(db.categories).insert(CategoriesCompanion.insert(
              id: cat.$1,
              name: cat.$2,
              sortOrder: Value(cat.$3),
              printerId: Value(cat.$4 == 'kitchen' ? 'pr_kitchen' : null),
              prepStation: Value(cat.$4),
            ));
      }
      // Counter snacks/cigarettes/cold drinks go straight to preparation at the
      // counter (direct); coffee & fresh juices go to the drinks bar — neither
      // goes to the food chef's KDS or kitchen printer.
      for (final cat in [
        ('cat_market', 'Market & Snacks', 5, 'direct'),
        ('cat_juices', 'Juices', 6, 'drinks'),
        ('cat_cigarettes', 'Cigarettes', 7, 'direct'),
        ('cat_coffee', 'Coffee', 8, 'drinks'),
      ]) {
        await db.into(db.categories).insert(CategoriesCompanion.insert(
              id: cat.$1,
              name: cat.$2,
              sortOrder: Value(cat.$3),
              prepStation: Value(cat.$4),
            ));
      }
      for (final mi in [
        (
          'mi_shawarma',
          'cat_food',
          'Shawarma',
          4500,
          1800,
          'assets/images/shawarma.png'
        ),
        ('mi_fries', 'cat_food', 'Fries', 1200, 500, 'assets/images/fries.png'),
        ('mi_cola', 'cat_drinks', 'Cola', 800, 300, 'assets/images/cola.png'),
        // Hot meals
        (
          'mi_grilled_chicken',
          'cat_hot_meals',
          'Grilled Chicken',
          6500,
          3200,
          'assets/images/grilled_chicken.png'
        ),
        (
          'mi_kabsa',
          'cat_hot_meals',
          'Kabsa',
          5500,
          2800,
          'assets/images/kabsa.png'
        ),
        (
          'mi_falafel_plate',
          'cat_hot_meals',
          'Falafel Plate',
          2500,
          900,
          'assets/images/falafel_plate.png'
        ),
        // Salads
        (
          'mi_fattoush',
          'cat_salads',
          'Fattoush',
          1800,
          700,
          'assets/images/fattoush.png'
        ),
        (
          'mi_caesar',
          'cat_salads',
          'Caesar Chicken',
          3200,
          1500,
          'assets/images/caesar.png'
        ),
      ]) {
        await db.into(db.menuItems).insert(MenuItemsCompanion.insert(
              id: mi.$1,
              categoryId: mi.$2,
              name: mi.$3,
              price: mi.$4,
              cost: Value(mi.$5),
              imageUrl: Value(mi.$6),
              taxRate: const Value(1400),
            ));
      }
      for (final m in kMarketSeedCatalog) {
        await db.into(db.menuItems).insert(MenuItemsCompanion.insert(
              id: m.id,
              categoryId: m.categoryId,
              name: m.nameEn,
              barcode: Value(m.barcode),
              price: m.price,
              cost: Value(m.cost),
              imageUrl: Value(kMarketSeedImages[m.id]),
              taxRate: const Value(1400),
              isAvailable: const Value(true),
              prepStation: Value(m.id == 'mk_beyti_juice' ? 'direct' : null),
            ));
      }
      // Ingredients with unit cost and initial stock (g / ml / pcs)
      for (final ing in [
        ('ing_bread', 'Arabic Bread', 'pcs', 150, 500, 50),
        ('ing_chicken_breast', 'Chicken Breast', 'g', 400, 2000, 200),
        ('ing_rice', 'Rice', 'g', 120, 3000, 300),
        ('ing_ground_meat', 'Ground Beef', 'g', 600, 1500, 150),
        ('ing_tomato', 'Tomatoes', 'g', 80, 1000, 100),
        ('ing_cucumber', 'Cucumber', 'g', 90, 1000, 100),
        ('ing_lettuce', 'Lettuce', 'g', 100, 500, 50),
        ('ing_oil', 'Cooking Oil', 'ml', 200, 2000, 200),
        ('ing_falafel_mix', 'Falafel Mix', 'pcs', 200, 300, 30),
        ('ing_caesar_dressing', 'Caesar Dressing', 'ml', 150, 500, 50),
      ]) {
        await db.into(db.ingredients).insert(IngredientsCompanion.insert(
              id: ing.$1,
              name: ing.$2,
              unit: Value(ing.$3),
              costPerUnit: Value(ing.$4),
              currentStock: Value(ing.$5),
              minStock: Value(ing.$6),
              isActive: const Value(true),
              updatedAt: now,
            ));
      }
      // وصفات: تربط كل صنف بمكوناته مع الكمية المطلوبة لكل وحدة مباعة
      for (final recipe in [
        // شاورما: خبز + دجاج + طماطم + خضروات
        ('mi_shawarma', 'ing_bread', 1),
        ('mi_shawarma', 'ing_chicken_breast', 120),
        ('mi_shawarma', 'ing_tomato', 30),
        ('mi_shawarma', 'ing_lettuce', 20),
        // بطاطس: بطاطس + زيت
        ('mi_fries', 'ing_oil', 15),
        // دجاج مشوي: دجاج + زيت + خبز
        ('mi_grilled_chicken', 'ing_chicken_breast', 200),
        ('mi_grilled_chicken', 'ing_oil', 20),
        ('mi_grilled_chicken', 'ing_bread', 1),
        // كزة: أرز + لحم + زيت
        ('mi_kabsa', 'ing_rice', 250),
        ('mi_kabsa', 'ing_ground_meat', 150),
        ('mi_kabsa', 'ing_oil', 25),
        // فلافل: خلطة فلافل + زيت + خبز
        ('mi_falafel_plate', 'ing_falafel_mix', 1),
        ('mi_falafel_plate', 'ing_oil', 10),
        ('mi_falafel_plate', 'ing_bread', 1),
        // فتوش: خضروات + خبز + زيت
        ('mi_fattoush', 'ing_tomato', 60),
        ('mi_fattoush', 'ing_cucumber', 60),
        ('mi_fattoush', 'ing_lettuce', 30),
        ('mi_fattoush', 'ing_bread', 1),
        ('mi_fattoush', 'ing_oil', 10),
        // سيزر دجاج: دجاج + خس + صلصة سيزر
        ('mi_caesar', 'ing_chicken_breast', 100),
        ('mi_caesar', 'ing_lettuce', 40),
        ('mi_caesar', 'ing_caesar_dressing', 30),
      ]) {
        await db.into(db.recipeItems).insert(RecipeItemsCompanion.insert(
              id: '${recipe.$1}_${recipe.$2}',
              menuItemId: recipe.$1,
              ingredientId: recipe.$2,
              qty: recipe.$3,
            ));
      }
      for (var i = 1; i <= 5; i++) {
        await db.into(db.diningTables).insert(DiningTablesCompanion.insert(
              id: 'T0$i',
              name: 'Table $i',
              capacity: const Value(4),
            ));
      }
      await db.into(db.printers).insert(PrintersCompanion.insert(
            id: 'pr_kitchen',
            name: 'Kitchen Printer',
            type: 'network',
            address: const Value('192.168.1.100:9100'),
            ownerDeviceId: 'host',
          ));
      await db.into(db.printers).insert(PrintersCompanion.insert(
            id: 'pr_cashier',
            name: 'Cashier Printer',
            type: 'network',
            address: const Value('192.168.1.101:9100'),
            ownerDeviceId: 'host',
          ));
      await db.into(db.settings).insert(SettingsCompanion.insert(
            key: 'cashierPrinterId',
            valueJson: jsonEncode('pr_cashier'),
            updatedAt: now,
          ));
      await db.into(db.settings).insert(SettingsCompanion.insert(
            key: 'kitchenPrinterId',
            valueJson: jsonEncode('pr_kitchen'),
            updatedAt: now,
          ));
    });
  }

  Future<User?> loginByIdentifier(String identifier, String pin) async {
    final idMatch = await (db.select(db.users)
          ..where((t) => t.id.equals(identifier)))
        .getSingleOrNull();
    if (idMatch != null) return login(idMatch.id, pin);
    final users = await (db.select(db.users)
          ..where((t) => t.name.equals(identifier)))
        .get();
    for (final u in users) {
      final r = await login(u.id, pin);
      if (r != null) return r;
    }
    return null;
  }

  Future<User?> login(String userId, String pin) async {
    final u = await (db.select(db.users)..where((t) => t.id.equals(userId)))
        .getSingleOrNull();
    if (u == null || !u.isActive) return null;
    if (u.lockedUntil != null && u.lockedUntil!.isAfter(DateTime.now())) {
      return null;
    }
    if (!(await verifyPin(
        u.pinHash, u.pinSalt.isEmpty ? userId : u.pinSalt, pin))) {
      final fails = u.failedAttempts + 1;
      await (db.update(db.users)..where((t) => t.id.equals(userId))).write(
        UsersCompanion(
          failedAttempts: Value(fails),
          lockedUntil: Value(
            fails >= 5 ? DateTime.now().add(const Duration(minutes: 5)) : null,
          ),
        ),
      );
      return null;
    }
    await (db.update(db.users)..where((t) => t.id.equals(userId))).write(
      const UsersCompanion(
        failedAttempts: Value(0),
        lockedUntil: Value(null),
      ),
    );
    return u;
  }
}

final bootstrapStatusProvider = FutureProvider<bool>((ref) async {
  final auth = ref.watch(authServiceProvider);
  return auth.hasAnyAdmin();
});

final authServiceProvider =
    Provider<AuthService>((ref) => AuthService(ref.watch(databaseProvider)));
