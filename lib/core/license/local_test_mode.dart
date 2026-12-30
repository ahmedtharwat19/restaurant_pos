import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;

import 'local_test_mode_web.dart' if (dart.library.io) 'dart:io';

/// Local-only QA mode for opening several screens / staff logins at once.
///
/// Enabled exclusively by setting `PURESIP_TEST_MODE=1` in the process
/// environment before starting the Windows host. It is never persisted,
/// never sent over the network, and never changes the issued license or the
/// sealed one-time demo mirror. Production defaults stay 1 user / 1 device.
class LocalTestMode {
  const LocalTestMode._();

  static const String envVar = 'PURESIP_TEST_MODE';
  static const int maxUsers = 10;
  static const int maxDevices = 10;

  /// Test-only override; production always reads the process environment.
  static bool? _enabledOverride;
  static set enabledOverrideForTests(bool? value) => _enabledOverride = value;

  static bool get isEnabled {
    if (_enabledOverride != null) return _enabledOverride!;
    if (kIsWeb || !kDebugMode) return false;
    try {
      return Platform.environment[envVar] == '1';
    } catch (_) {
      return false;
    }
  }

  static int userLimit(int? licenseLimit) =>
      isEnabled ? maxUsers : (licenseLimit ?? 0);

  static int deviceLimit(int? licenseLimit) =>
      isEnabled ? maxDevices : (licenseLimit ?? 0);
}
