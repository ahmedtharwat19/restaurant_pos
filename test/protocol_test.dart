import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos/core/network/protocol.dart';

void main() {
  test('Msg.command encodes all fields', () {
    final json = Msg.command(
      Cmd.createOrder,
      'req-1',
      'dev-1',
      'user-1',
      {'orderId': 'ord-1', 'qty': 2},
    );
    final decoded = jsonDecode(json) as Map<String, dynamic>;
    expect(decoded['kind'], 'command');
    expect(decoded['type'], Cmd.createOrder);
    expect(decoded['requestId'], 'req-1');
    expect(decoded['deviceId'], 'dev-1');
    expect(decoded['userId'], 'user-1');
    expect(decoded['payload'], {'orderId': 'ord-1', 'qty': 2});
  });

  test('Msg.event encodes all fields', () {
    final json = Msg.event(
      Evt.orderCreated,
      42,
      {'id': 'ord-1', 'status': 'paid'},
    );
    final decoded = jsonDecode(json) as Map<String, dynamic>;
    expect(decoded['kind'], 'event');
    expect(decoded['type'], Evt.orderCreated);
    expect(decoded['eventId'], 42);
    expect(decoded['payload'], {'id': 'ord-1', 'status': 'paid'});
    expect(decoded['serverTime'], isNotNull);
  });

  test('Cmd constants are unique and non-empty', () {
    final cmds = <String>[
      Cmd.createOrder, Cmd.addItems, Cmd.voidItem, Cmd.setItemStatus,
      Cmd.setTableStatus, Cmd.applyDiscount, Cmd.payOrder, Cmd.cancelOrder,
      Cmd.openShift, Cmd.closeShift, Cmd.createRefund, Cmd.createExpense,
      Cmd.approveExpense, Cmd.createCategory, Cmd.updateCategory,
      Cmd.createMenuItem, Cmd.updateMenuItem, Cmd.createTable,
      Cmd.updateTable, Cmd.upsertPrinter, Cmd.updateSettings, Cmd.sync,
      Cmd.devicePairApprove, Cmd.deviceRevoke, Cmd.refund,
    ];
    expect(cmds.toSet().length, cmds.length);
    expect(cmds.every((c) => c.isNotEmpty), isTrue);
  });

  test('Evt constants are unique and non-empty', () {
    const evts = <String>[
      Evt.orderCreated, Evt.orderUpdated, Evt.tableUpdated, Evt.menuUpdated,
      Evt.shiftUpdated, Evt.paymentCompleted, Evt.refundCreated,
      Evt.expenseUpdated, Evt.settingsUpdated, Evt.printerUpdated,
      Evt.printerAlert, Evt.devicePaired, Evt.deviceRevoked,
    ];
    expect(evts.toSet().length, evts.length);
    expect(evts.every((e) => e.isNotEmpty), isTrue);
  });
}
