import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../session.dart';
import 'protocol.dart';

/// Sends a command through whichever client is active (`WsClient` on browser
/// and remote devices, `LocalClient` on the host Windows app).
Future<Map<String, dynamic>> sendUiCommand(
  WidgetRef ref,
  String type,
  Map<String, dynamic> payload,
) async {
  final ws = ref.read(wsClientProvider);
  if (ws == null) return {'error': 'offline'};
  final userId = ref.read(currentUserIdProvider) ?? '';
  final req = const Uuid().v4();
  final res = await ws.sendCommand(
    Msg.command(type, req, '', userId, payload),
    req,
  );
  if (res is Map<String, dynamic>) return res;
  if (res is Map) return Map<String, dynamic>.from(res);
  return <String, dynamic>{};
}

/// Turns server/client error codes into readable localized messages.
String uiErrorText(Object? error) {
  final raw = (error ?? '').toString().replaceFirst('Bad state: ', '').trim();
  if (raw.isEmpty) return 'common.failed'.tr();
  if (raw.startsWith('underpayment')) return 'pos.underpayment'.tr();
  switch (raw) {
    case 'discount not allowed':
      return 'pos.discount_not_allowed'.tr();
    case 'discount exceeds cashier limit':
      return 'pos.discount_exceeds_limit'.tr();
    case 'manager shift required':
    case 'no open shift':
      return 'shift.manager_shift_required'.tr();
    case 'cashier already has open shift':
      return 'shift.already_open'.tr();
    case 'order already claimed':
      return 'handover.already_claimed'.tr();
    case 'not order claimer':
      return 'handover.not_claimer'.tr();
    case 'no ready items to hand over':
      return 'handover.no_ready_items'.tr();
    case 'not a takeaway order':
      return 'handover.not_takeaway'.tr();
    case 'order is paid, cannot modify':
      return 'handover.order_paid_no_modify'.tr();
    case 'order is cancelled, cannot hand over':
    case 'order is paid, cannot hand over':
    case 'order is refunded, cannot hand over':
    case 'order is closed, cannot hand over':
      return 'handover.order_closed_no_modify'.tr();
    case 'invalid prep station':
      return 'menu_mgmt.invalid_prep_station'.tr();
    case 'forbidden':
    case 'login_required':
    case 'device_bound_user_mismatch':
      return 'error.no_permission'.tr();
    case 'timeout':
      return 'error.timeout'.tr();
    case 'offline':
      return 'error.offline'.tr();
    case 'internal':
      return 'common.failed'.tr();
    case 'invalid_credentials':
      return 'auth.invalid_credentials'.tr();
    case 'table name required':
    case 'table_name_required':
      return 'tables.name_required'.tr();
    case 'invalid capacity':
      return 'tables.capacity_error'.tr();
    case 'table already exists':
      return 'tables.duplicate_name'.tr();
    case 'invalid price':
      return 'menu_mgmt.error_price'.tr();
    case 'invalid cost':
      return 'menu_mgmt.error_cost'.tr();
    case 'invalid tax rate':
      return 'menu_mgmt.error_tax'.tr();
    case 'insufficient_stock':
    case _ when raw.startsWith('insufficient_stock:'):
      return 'stock.insufficient'.tr();
    case 'category and name required':
      return 'menu_mgmt.name_required'.tr();
    case 'category name required':
      return 'menu_mgmt.category_name_required'.tr();
    case 'category not found':
      return 'menu_mgmt.category_missing'.tr();
    case 'barcode already exists':
      return 'menu_mgmt.barcode_exists'.tr();
    case 'invalid image':
      return 'menu_mgmt.image_error'.tr();
    case 'printer name required':
      return 'settings.error_printer_name'.tr();
    case 'invalid printer type':
      return 'settings.error_printer_address'.tr();
    case 'invalid printer address':
      return 'settings.error_printer_address'.tr();
    case 'printer not found':
      return 'settings.no_printers'.tr();
    default:
      return raw;
  }
}
