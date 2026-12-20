import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos/core/auth/auth_service.dart';
import 'package:restaurant_pos/core/db/app_database.dart';

void main() {
  late AppDatabase db;
  late AuthService auth;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    auth = AuthService(db);
    await auth.bootstrap('مطعم التيست', 'admin-1', 'أحمد', '1234');
  });

  tearDown(() async {
    await db.close();
  });

  test('login succeeds with correct id and pin', () async {
    final u = await auth.login('admin-1', '1234');
    expect(u, isNotNull);
    expect(u!.id, 'admin-1');
    expect(u.role, 'manager');
  });

  test('login fails with wrong pin', () async {
    expect(await auth.login('admin-1', '0000'), isNull);
  });

  test('login fails for unknown user', () async {
    expect(await auth.login('nope', '1234'), isNull);
  });

  test('loginByIdentifier works by id or name', () async {
    expect((await auth.loginByIdentifier('admin-1', '1234'))?.id, 'admin-1');
    expect((await auth.loginByIdentifier('أحمد', '1234'))?.id, 'admin-1');
    expect(await auth.loginByIdentifier('أحمد', '0000'), isNull);
  });

  test('lockout after 5 failed attempts', () async {
    for (var i = 0; i < 5; i++) {
      expect(await auth.loginByIdentifier('admin-1', '0000'), isNull);
    }
    // Even the right PIN is rejected while locked
    expect(await auth.loginByIdentifier('admin-1', '1234'), isNull);
  });

  test('failed attempts reset on successful login', () async {
    await auth.loginByIdentifier('admin-1', '0000');
    expect(await auth.login('admin-1', '1234'), isNotNull);
  });

  test('hashPin is salted and not plaintext', () {
    expect(auth.hashPin('salt1', '1234'), isNot(auth.hashPin('salt2', '1234')));
    expect(auth.hashPin('salt1', '1234'), isNot(contains('1234')));
  });

  test('bootstrap rejects empty details and short pin', () async {
    expect(() => auth.bootstrap('', 'a', 'ن', '1234'), throwsArgumentError);
    expect(() => auth.bootstrap('م', 'a', 'ن', '123'), throwsArgumentError);
  });

  test('bootstrap rejects duplicate name', () async {
    expect(
      () => auth.bootstrap('مطعم التيست', 'admin-2', 'أحمد', '5678'),
      throwsStateError,
    );
  });

  test('hasAnyAdmin true after bootstrap', () async {
    expect(await auth.hasAnyAdmin(), isTrue);
  });
}
