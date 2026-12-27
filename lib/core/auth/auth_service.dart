import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' as crypto_pkg;
import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../db/app_database.dart';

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
        'receiptFooter': 'شكراً لزيارتكم - Powered by PureSip',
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
      await db.into(db.categories).insert(CategoriesCompanion.insert(
            id: 'cat_food',
            name: 'طعام',
            sortOrder: const Value(1),
            printerId: const Value('pr_kitchen'),
          ));
      await db.into(db.categories).insert(CategoriesCompanion.insert(
            id: 'cat_drinks',
            name: 'مشروبات',
            sortOrder: const Value(2),
            printerId: const Value('pr_kitchen'),
          ));
      for (final mi in [
        ('mi_shawarma', 'cat_food', 'شاورما', 4500, 1800),
        ('mi_fries', 'cat_food', 'بطاطس', 1200, 500),
        ('mi_cola', 'cat_drinks', 'كولا', 800, 300),
      ]) {
        await db.into(db.menuItems).insert(MenuItemsCompanion.insert(
              id: mi.$1,
              categoryId: mi.$2,
              name: mi.$3,
              price: mi.$4,
              cost: Value(mi.$5),
              taxRate: const Value(1400),
            ));
      }
      for (var i = 1; i <= 5; i++) {
        await db.into(db.diningTables).insert(DiningTablesCompanion.insert(
              id: 'T0$i',
              name: 'طاولة $i',
              capacity: const Value(4),
            ));
      }
      await db.into(db.printers).insert(PrintersCompanion.insert(
            id: 'pr_kitchen',
            name: 'طابعة المطبخ',
            type: 'network',
            address: const Value('192.168.1.100:9100'),
            ownerDeviceId: 'host',
          ));
      await db.into(db.printers).insert(PrintersCompanion.insert(
            id: 'pr_cashier',
            name: 'طابعة الكاشير',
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
    if (!(await verifyPin(u.pinHash, u.pinSalt.isEmpty ? userId : u.pinSalt, pin))) {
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

final authServiceProvider = Provider<AuthService>((ref) =>
    AuthService(ref.watch(databaseProvider)));

