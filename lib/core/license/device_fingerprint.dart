import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;

class DeviceFingerprint {
  static Future<String> get() async {
    final info = DeviceInfoPlugin();
    String raw;

    if (kIsWeb) {
      final w = await info.webBrowserInfo;
      raw = '${w.browserName}-${w.platform}-${w.vendor}-${w.userAgent}';
    } else {
      switch (defaultTargetPlatform) {
        case TargetPlatform.windows:
          final win = await info.windowsInfo;
          raw = '${win.deviceId}|${win.productId}|${win.computerName}';
          break;
        case TargetPlatform.linux:
          final lin = await info.linuxInfo;
          raw = '${lin.machineId ?? lin.id}|${lin.name}';
          break;
        case TargetPlatform.macOS:
          final mac = await info.macOsInfo;
          raw = '${mac.systemGUID ?? ''}|${mac.computerName}';
          break;
        case TargetPlatform.android:
          final and = await info.androidInfo;
          raw = '${and.id}|${and.device}|${and.model}';
          break;
        case TargetPlatform.iOS:
          final ios = await info.iosInfo;
          raw =
              '${ios.identifierForVendor ?? 'unknown-ios'}|${ios.utsname.machine}';
          break;
        default:
          raw = 'unknown-platform';
      }
    }

    final digest = sha256.convert(utf8.encode(raw));
    return digest.toString().substring(0, 24).toUpperCase();
  }
}
