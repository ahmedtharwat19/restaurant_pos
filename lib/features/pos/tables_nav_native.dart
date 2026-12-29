import 'package:material_ui/material_ui.dart';

import 'pos_screen.dart';

/// Opens the full native POS screen from the table board, pre-selecting [tableId].
void openPosFromTables(BuildContext context, {String? tableId}) {
  Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => PosScreen(tableId: tableId)),
  );
}
