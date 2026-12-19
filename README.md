# Restaurant POS (Generated)
Local-First, Host = Windows cashier, tax-inclusive prices.

## Run
1. `flutter create . --platforms=windows,android`
2. `flutter pub get`
3. `dart run build_runner build --delete-conflicting-outputs`
4. `flutter run -d windows`

## Rules
- Money = int piasters, Host calculates all totals
- No default admin/PIN, Bootstrap on first run
- Device pairing requires cashier approval
- Backup via `VACUUM INTO` only
