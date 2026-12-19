import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos/core/auth/auth_service.dart';
import 'package:restaurant_pos/core/db/app_database.dart';

void main() {
  test('pin hash is salted, not plain', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final a = AuthService(db);
    expect(a.hashPin('salt1', '1234'), isNot(a.hashPin('salt2', '1234')));
    expect(a.hashPin('salt1', '1234'), isNot(contains('1234')));
    await db.close();
  });
}
