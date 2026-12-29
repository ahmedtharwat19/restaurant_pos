import 'dart:convert';

class Msg {
  static String command(
    String type,
    String requestId,
    String deviceId,
    String userId,
    Map<String, dynamic> payload,
  ) =>
      jsonEncode({
        'kind': 'command',
        'type': type,
        'requestId': requestId,
        'deviceId': deviceId,
        'userId': userId,
        'payload': payload,
      });

  static String event(String type, int eventId, Map<String, dynamic> payload) =>
      jsonEncode({
        'kind': 'event',
        'type': type,
        'eventId': eventId,
        'serverTime': DateTime.now().toUtc().toIso8601String(),
        'payload': payload,
      });
}

abstract class Cmd {
  static const login = 'LOGIN',
      createOrder = 'CREATE_ORDER',
      addItems = 'ADD_ITEMS',
      getOpenOrders = 'GET_OPEN_ORDERS',
      voidItem = 'VOID_ITEM',
      setItemStatus = 'SET_ITEM_STATUS',
      setTableStatus = 'SET_TABLE_STATUS',
      applyDiscount = 'APPLY_DISCOUNT',
      payOrder = 'PAY_ORDER',
      cancelOrder = 'CANCEL_ORDER',
      openShift = 'OPEN_SHIFT',
      closeShift = 'CLOSE_SHIFT',
      createRefund = 'CREATE_REFUND',
      createExpense = 'CREATE_EXPENSE',
      approveExpense = 'APPROVE_EXPENSE',
      createCategory = 'CREATE_CATEGORY',
      updateCategory = 'UPDATE_CATEGORY',
      createMenuItem = 'CREATE_MENU_ITEM',
      updateMenuItem = 'UPDATE_MENU_ITEM',
      createTable = 'CREATE_TABLE',
      updateTable = 'UPDATE_TABLE',
      upsertPrinter = 'UPSERT_PRINTER',
      updateSettings = 'UPDATE_SETTINGS',
      sync = 'SYNC',
      devicePairApprove = 'DEVICE_PAIR_APPROVE',
      deviceRevoke = 'DEVICE_REVOKE',
      refund = 'REFUND', // 👈 جديد
      moveTable = 'MOVE_TABLE', // نقل طلب لطاولة أخرى
      mergeTables = 'MERGE_TABLES', // دمج طاولات
      splitOrder = 'SPLIT_ORDER', // تقسيم الفاتورة
      lookupBarcode = 'LOOKUP_BARCODE', // البحث عن صنف بالباركود
      scanAddItem = 'SCAN_ADD_ITEM', // إضافة صنف للطلب عبر الماسح
      stockIn = 'STOCK_IN', // إضافة مخزون
      stockOut = 'STOCK_OUT', // صرف مخزون
      openDrawer = 'OPEN_DRAWER', // فتح درج النقدية
      printProforma = 'PRINT_PROFORMA', // فاتورة مؤقتة غير نهائية
      testPrinter = 'TEST_PRINTER',
      claimHandover = 'CLAIM_HANDOVER',
      handoverOrder = 'HANDOVER_ORDER', // اختبار طابعة شبكة من السيرفر
      createModifierGroup = 'CREATE_MODIFIER_GROUP',
      updateModifierGroup = 'UPDATE_MODIFIER_GROUP',
      deleteModifierGroup = 'DELETE_MODIFIER_GROUP',
      createModifierOption = 'CREATE_MODIFIER_OPTION',
      updateModifierOption = 'UPDATE_MODIFIER_OPTION',
      deleteModifierOption = 'DELETE_MODIFIER_OPTION',
      linkModifierGroup = 'LINK_MODIFIER_GROUP',
      unlinkModifierGroup = 'UNLINK_MODIFIER_GROUP';
}

abstract class Evt {
  static const orderCreated = 'ORDER_CREATED',
      orderUpdated = 'ORDER_UPDATED',
      tableUpdated = 'TABLE_UPDATED',
      menuUpdated = 'MENU_UPDATED',
      shiftUpdated = 'SHIFT_UPDATED',
      paymentCompleted = 'PAYMENT_COMPLETED',
      refundCreated = 'REFUND_CREATED',
      expenseUpdated = 'EXPENSE_UPDATED',
      settingsUpdated = 'SETTINGS_UPDATED',
      printerUpdated = 'PRINTER_UPDATED',
      printerAlert = 'PRINTER_ALERT',
      devicePaired = 'DEVICE_PAIRED',
      deviceRevoked = 'DEVICE_REVOKED',
      orderMoved = 'ORDER_MOVED',
      tablesMerged = 'TABLES_MERGED',
      orderSplit = 'ORDER_SPLIT',
      stockUpdated = 'STOCK_UPDATED',
      modifierGroupUpdated = 'MODIFIER_GROUP_UPDATED',
      modifierOptionUpdated = 'MODIFIER_OPTION_UPDATED';
}
