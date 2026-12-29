import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(tables: [
  Settings,
  Users,
  Devices,
  DiningTables,
  Categories,
  MenuItems,
  Orders,
  OrderItems,
  Payments,
  Refunds,
  Shifts,
  CashDrops,
  Events,
  ProcessedRequests,
  PrintQueue,
  Printers,
  Expenses,
  Ingredients,
  RecipeItems,
  LicenseTable,
  ActivatedDeviceTable,
  AppMetaTable,
  AuditLogs,
  ModifierGroups,
  ModifierOptions,
  MenuItemModifierGroups,
  OrderItemModifiers,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_open());
  AppDatabase.forTesting(super.e);

  @override
  int get schemaVersion => 9;

  static const _dbFileName = 'resturant_databse.sqlite';

  static LazyDatabase _open() => LazyDatabase(() async {
        final dir = await _getDatabaseDirectory();
        final target = File(p.join(dir.path, _dbFileName));
        return NativeDatabase.createInBackground(target);
      });

  /// بيانات التطبيق في مجلد التنفيذ نفسه ( portable ) على ويندوز، وفي مجلد المستندات على الأنظمة الأخرى.
  static Future<Directory> _getDatabaseDirectory() async {
    if (Platform.isWindows) {
      final exeDir = Directory(p.dirname(Platform.resolvedExecutable));
      if (!await exeDir.exists()) await exeDir.create(recursive: true);
      return exeDir;
    }
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'PureSIP Restaurant POS'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Professional backup: never copy file while writing.
  Future<void> backupTo(String path) async {
    if (path.trim().isEmpty || !path.endsWith('.sqlite.bak')) {
      throw ArgumentError('backup path must end .sqlite.bak');
    }
    final parent = Directory(p.dirname(path));
    if (!await parent.exists()) {
      throw ArgumentError('backup folder does not exist: ${parent.path}');
    }
    if (await File(path).exists()) {
      throw StateError('backup file already exists');
    }
    await customStatement('PRAGMA wal_checkpoint(TRUNCATE)');
    await customStatement('VACUUM INTO ?', [path]);
  }

  /// Restores from a `.sqlite.bak`. Keeps a safety backup of the live DB first,
  /// replaces the file atomically where possible, and requires an app restart.
  Future<void> restoreFrom(String backupPath) async {
    if (!backupPath.endsWith('.sqlite.bak')) {
      throw ArgumentError('restore path must end .sqlite.bak');
    }
    final source = File(backupPath);
    if (!await source.exists()) {
      throw ArgumentError('backup file does not exist: $backupPath');
    }
    final dbDir = await _getDatabaseDirectory();
    final dbFile = File(p.join(dbDir.path, _dbFileName));

    final stamp = DateTime.now().millisecondsSinceEpoch;
    final safety = p.join(dbDir.path, 'pre_restore_$stamp.sqlite.bak');
    await backupTo(safety);
    await close();

    final tmp = File('${dbFile.path}.restore_tmp');
    if (await tmp.exists()) await tmp.delete();
    await source.copy(tmp.path);
    if (await dbFile.exists()) await dbFile.delete();
    for (final suffix in ['-wal', '-shm']) {
      final sidecar = File('${dbFile.path}$suffix');
      if (await sidecar.exists()) await sidecar.delete();
    }
    await tmp.rename(dbFile.path);
  }

  @override
  MigrationStrategy get migration => MigrationStrategy(
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
        onCreate: (m) async {
          await m.createAll();
          await customStatement(
            'CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_order_no ON orders(order_no)',
          );
          await customStatement(
            'CREATE INDEX IF NOT EXISTS idx_events_created ON events(created_at)',
          );
          await customStatement(
            'CREATE INDEX IF NOT EXISTS idx_events_device ON events(device_id,id)',
          );
          await customStatement(
            'CREATE INDEX IF NOT EXISTS idx_orders_created_status ON orders(created_at,status)',
          );
          await customStatement(
            'CREATE INDEX IF NOT EXISTS idx_payments_shift ON payments(shift_id,created_at)',
          );
          await customStatement(
            'CREATE INDEX IF NOT EXISTS idx_refunds_shift ON refunds(shift_id,created_at)',
          );
          await customStatement(
            'CREATE INDEX IF NOT EXISTS idx_order_items_order_status ON order_items(order_id,status)',
          );
        },
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.addColumn(expenses, expenses.status);
            await m.addColumn(expenses, expenses.approvedBy);
          }
          if (from < 3) {
            await customStatement('''
              CREATE TABLE IF NOT EXISTS license_table (
                id INTEGER NOT NULL DEFAULT 1,
                license_json TEXT NOT NULL,
                activated_at TEXT NOT NULL,
                last_check_date TEXT NOT NULL,
                remaining_days INTEGER,
                raw_code TEXT NOT NULL,
                integrity_seal TEXT NOT NULL,
                PRIMARY KEY (id)
              );
            ''');
            await customStatement('''
              CREATE TABLE IF NOT EXISTS activated_device_table (
                device_fingerprint TEXT NOT NULL,
                slot_number INTEGER NOT NULL DEFAULT 0,
                activated_at TEXT NOT NULL,
                PRIMARY KEY (device_fingerprint)
              );
            ''');
            await customStatement('''
              CREATE TABLE IF NOT EXISTS app_meta_table (
                key TEXT NOT NULL,
                value TEXT NOT NULL,
                PRIMARY KEY (key)
              );
            ''');
          }
          if (from < 4) {
            await customStatement('''
              CREATE TABLE IF NOT EXISTS ingredients (
                id TEXT NOT NULL,
                name TEXT NOT NULL,
                unit TEXT NOT NULL DEFAULT 'جرام',
                cost_per_unit INTEGER NOT NULL DEFAULT 0,
                current_stock INTEGER NOT NULL DEFAULT 0,
                min_stock INTEGER NOT NULL DEFAULT 0,
                is_active INTEGER NOT NULL DEFAULT 1,
                updated_at TEXT NOT NULL,
                PRIMARY KEY (id)
              );
            ''');
            await customStatement('''
              CREATE TABLE IF NOT EXISTS recipe_items (
                id TEXT NOT NULL,
                menu_item_id TEXT NOT NULL,
                ingredient_id TEXT NOT NULL,
                qty INTEGER NOT NULL,
                notes TEXT,
                PRIMARY KEY (id),
                FOREIGN KEY (menu_item_id) REFERENCES menu_items(id),
                FOREIGN KEY (ingredient_id) REFERENCES ingredients(id)
              );
            ''');
            await customStatement('''
              CREATE INDEX IF NOT EXISTS idx_recipe_items_menu ON recipe_items(menu_item_id);
            ''');
            await customStatement('''
              CREATE INDEX IF NOT EXISTS idx_recipe_items_ingredient ON recipe_items(ingredient_id);
            ''');
            await customStatement('''
              ALTER TABLE order_items ADD COLUMN cost_snapshot INTEGER NOT NULL DEFAULT 0;
            ''');
          }
          if (from < 5) {
            await customStatement('''
              CREATE TABLE IF NOT EXISTS audit_logs (
                id TEXT NOT NULL,
                action TEXT NOT NULL,
                entity_type TEXT NOT NULL,
                entity_id TEXT,
                user_id TEXT NOT NULL,
                user_name TEXT,
                old_values TEXT,
                new_values TEXT,
                created_at TEXT NOT NULL,
                PRIMARY KEY (id)
              );
            ''');
            await customStatement('''
              CREATE INDEX IF NOT EXISTS idx_audit_logs_user ON audit_logs(user_id, created_at);
            ''');
            await customStatement('''
              CREATE INDEX IF NOT EXISTS idx_audit_logs_action ON audit_logs(action, created_at);
            ''');
          }
          if (from < 6) {
            await customStatement('''
              CREATE TABLE IF NOT EXISTS modifier_groups (
                id TEXT NOT NULL,
                name TEXT NOT NULL,
                min_selection INTEGER NOT NULL DEFAULT 0,
                max_selection INTEGER NOT NULL DEFAULT 1,
                is_required INTEGER NOT NULL DEFAULT 0,
                is_active INTEGER NOT NULL DEFAULT 1,
                updated_at TEXT NOT NULL,
                PRIMARY KEY (id)
              );
            ''');
            await customStatement('''
              CREATE TABLE IF NOT EXISTS modifier_options (
                id TEXT NOT NULL,
                group_id TEXT NOT NULL,
                name TEXT NOT NULL,
                price_adjustment INTEGER NOT NULL DEFAULT 0,
                is_default INTEGER NOT NULL DEFAULT 0,
                is_active INTEGER NOT NULL DEFAULT 1,
                sort_order INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (id),
                FOREIGN KEY (group_id) REFERENCES modifier_groups(id)
              );
            ''');
            await customStatement('''
              CREATE TABLE IF NOT EXISTS menu_item_modifier_groups (
                menu_item_id TEXT NOT NULL,
                modifier_group_id TEXT NOT NULL,
                PRIMARY KEY (menu_item_id, modifier_group_id),
                FOREIGN KEY (menu_item_id) REFERENCES menu_items(id),
                FOREIGN KEY (modifier_group_id) REFERENCES modifier_groups(id)
              );
            ''');
            await customStatement('''
              CREATE TABLE IF NOT EXISTS order_item_modifiers (
                id TEXT NOT NULL,
                order_item_id TEXT NOT NULL,
                modifier_option_id TEXT NOT NULL,
                price_adjustment INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (id),
                FOREIGN KEY (order_item_id) REFERENCES order_items(id),
                FOREIGN KEY (modifier_option_id) REFERENCES modifier_options(id)
              );
            ''');
            await customStatement('''
              CREATE INDEX IF NOT EXISTS idx_modifier_options_group ON modifier_options(group_id);
            ''');
            await customStatement('''
              CREATE INDEX IF NOT EXISTS idx_menu_item_modifier_groups_menu ON menu_item_modifier_groups(menu_item_id);
            ''');
            await customStatement('''
              CREATE INDEX IF NOT EXISTS idx_menu_item_modifier_groups_group ON menu_item_modifier_groups(modifier_group_id);
            ''');
            await customStatement('''
              CREATE INDEX IF NOT EXISTS idx_order_item_modifiers_item ON order_item_modifiers(order_item_id);
            ''');
          }
          if (from < 7) {
            await customStatement('''
              ALTER TABLE menu_items ADD COLUMN barcode TEXT;
            ''');
            await customStatement('''
              CREATE UNIQUE INDEX IF NOT EXISTS idx_menu_items_barcode ON menu_items(barcode) WHERE barcode IS NOT NULL;
            ''');
          }
          if (from < 8) {
            await customStatement('''
              ALTER TABLE menu_items ADD COLUMN image_url TEXT;
            ''');
          }
          if (from < 9) {
            await m.addColumn(orders, orders.claimedBy);
            await m.addColumn(orders, orders.claimedByName);
            await m.addColumn(orders, orders.claimedAt);
            await m.addColumn(orders, orders.handedOverBy);
            await m.addColumn(orders, orders.handedOverByName);
            await m.addColumn(orders, orders.handedOverAt);
            await m.addColumn(orderItems, orderItems.servedBy);
            await m.addColumn(orderItems, orderItems.servedByName);
            await m.addColumn(orderItems, orderItems.servedAt);
            await m.addColumn(categories, categories.prepStation);
            await m.addColumn(menuItems, menuItems.prepStation);
            await customStatement(
              "UPDATE categories SET prep_station = 'direct' WHERE id IN ('cat_drinks', 'cat_market', 'cat_cigarettes')",
            );
            await customStatement(
              "UPDATE categories SET prep_station = 'drinks' WHERE id IN ('cat_coffee', 'cat_juices')",
            );
            await customStatement(
              "UPDATE categories SET printer_id = NULL WHERE id IN ('cat_drinks', 'cat_market', 'cat_cigarettes', 'cat_coffee', 'cat_juices')",
            );
            await customStatement(
              "UPDATE menu_items SET prep_station = 'direct' WHERE id = 'mk_beyti_juice'",
            );
          }
        },
      );

  Future<bool> integrityOk() async {
    final r = await customSelect('PRAGMA integrity_check').getSingle();
    return r.data.values.first == 'ok';
  }

  String nextOrderNo(int seqToday) {
    final d = DateTime.now();
    final ymd =
        '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';
    return '$ymd-${seqToday.toString().padLeft(4, '0')}';
  }
}

final databaseProvider =
    Provider<AppDatabase>((ref) => throw UnimplementedError());
