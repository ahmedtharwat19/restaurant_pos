import 'package:material_ui/material_ui.dart';

import 'web_cashier_screen.dart';

/// Opens the order screen appropriate for browser sessions, pre-selecting [tableId].
void openPosFromTables(BuildContext context, {String? tableId}) {
  Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => WebCashierScreen(tableId: tableId)),
  );
}
