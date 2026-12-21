import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:restaurant_pos/core/auth/auth_service.dart';
import 'package:restaurant_pos/core/db/app_database.dart';
import 'package:restaurant_pos/core/network/host_server.dart';

Future<void> main() async {
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  final auth = AuthService(db);
  await auth.bootstrap('PureSip Web', 'admin-1', 'Admin', '1234');

  for (final u in [
    ['cashier-1', 'Cashier', 'cashier'],
    ['waiter-1', 'Waiter', 'waiter'],
    ['accountant-1', 'Accountant', 'accountant'],
    ['kds-1', 'KDS', 'kds'],
    ['chef-1', 'Chef', 'chef'],
  ]) {
    await db.into(db.users).insert(UsersCompanion.insert(
          id: u[0],
          name: u[1],
          role: u[2],
          pinHash: await auth.hashPin(u[0], '1234'),
          pinSalt: Value(u[0]),
          updatedAt: DateTime.now(),
        ));
  }

  await _device(db, 'dev-web-waiter', 'Web Waiter', 'waiter', 'web-waiter-token');
  await _device(db, 'dev-web-kds', 'Web KDS', 'kds', 'web-kds-token');
  await _device(db, 'dev-web-accountant', 'Web Accountant', 'accountant',
      'web-accountant-token');

  final server = HostServer(db);
  await server.start(port: 8080);
  stdout.writeln('PureSip seed host listening on 0.0.0.0:8080');
  await Future<void>.delayed(const Duration(days: 3650));
}

Future<void> _device(
  AppDatabase db,
  String id,
  String name,
  String role,
  String token,
) =>
    db.into(db.devices).insert(DevicesCompanion.insert(
          id: id,
          name: name,
          role: role,
          token: Value<String?>(token),
          status: 'approved',
        ));