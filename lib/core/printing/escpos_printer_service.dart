import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:permission_handler/permission_handler.dart';

import 'receipt_builder.dart';
import '../settings/restaurant_info.dart';

/// ESC/POS thermal printer service supporting Network (TCP 9100), USB, and Bluetooth.
/// Uses flutter_esc_pos_utils for command generation.
class EscPosPrinterService {
  EscPosPrinterService();

  /// Build ESC/POS receipt bytes from an order (same layout as ReceiptBuilder).
  static List<int> buildReceiptBytes(
    RestaurantInfo info,
    Map<String, dynamic> order, {
    List<Map<String, dynamic>> payments = const [],
    int width = 48,
  }) {
    final builder = ReceiptBuilder(width: width);
    return builder.receipt(info, order, payments: payments);
  }

  /// Build ESC/POS kitchen ticket bytes.
  static List<int> buildKitchenBytes(
    Map<String, dynamic> order,
    List<Map<String, dynamic>> newItems, {
    int width = 48,
  }) {
    final builder = ReceiptBuilder(width: width);
    return builder.kitchenTicket(order, newItems);
  }

  /// Print bytes to a network printer (TCP 9100).
  static Future<void> printNetwork(
    String host, {
    int port = 9100,
    required List<int> bytes,
  }) async {
    final socket = await Socket.connect(
      host,
      port,
      timeout: const Duration(seconds: 5),
    );
    try {
      socket.add(bytes);
      await socket.flush();
    } finally {
      await socket.close();
    }
  }

  /// Request Android printer-related permissions (USB, Bluetooth).
  static Future<Map<Permission, PermissionStatus>>
      requestAndroidPermissions() async {
    if (!Platform.isAndroid) return {};
    return await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
    ].request();
  }

  /// USB printing is not yet wired on this platform.
  static Future<bool> printUsb({
    required List<int> bytes,
    String? vendorId,
    String? productId,
  }) async {
    // USB printing requires flutter_usb or usb_serial + native USB host access.
    return false;
  }

  /// Bluetooth printing is not yet wired on this platform.
  static Future<bool> printBluetooth({
    required List<int> bytes,
    String? deviceAddress,
  }) async {
    // Bluetooth printing requires flutter_bluetooth_serial or flutter_blue_plus.
    return false;
  }

  /// Test print: generates a simple ESC/POS test pattern to verify the printer.
  static List<int> testPrintBytes(String printerName) {
    // Raw ESC/POS: init, center, bold, double-height text, feed, cut
    final bytes = <int>[];
    bytes.addAll([0x1B, 0x40]); // initialize
    bytes.addAll([0x1B, 0x61, 1]); // center
    bytes.addAll([0x1B, 0x45, 1]); // bold on
    bytes.addAll(utf8.encode('${'print.test_title'.tr()}\n'));
    bytes.addAll(utf8.encode(
        '${'print.test_printer'.tr(namedArgs: {'name': printerName})}\n'));
    bytes.addAll(utf8.encode(
        '${'print.test_date'.tr(namedArgs: {'date': '${DateTime.now()}'})}\n'));
    bytes.addAll([0x1B, 0x45, 0]); // bold off
    bytes.addAll([0x1B, 0x64, 2]); // feed 2 lines
    bytes.addAll([0x1D, 0x56, 0]); // full cut
    return bytes;
  }
}
