import 'package:easy_localization/easy_localization.dart';

String itemStatusLabel(String? status) => switch (status) {
      'pending' => 'order.status_pending'.tr(),
      'cooking' => 'order.status_cooking'.tr(),
      'ready' => 'order.status_ready'.tr(),
      'served' => 'order.status_served'.tr(),
      'cancelled' => 'order.status_cancelled'.tr(),
      _ => status ?? '',
    };

String tableStatusLabel(String? status) => switch (status) {
      'available' => 'tables.available'.tr(),
      'occupied' => 'tables.occupied'.tr(),
      'reserved' => 'tables.reserved'.tr(),
      'cleaning' => 'tables.cleaning'.tr(),
      _ => status ?? '',
    };
