import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final textDirection in [TextDirection.ltr, TextDirection.rtl]) {
    for (final value in ['fixed', 'percent', 'complimentary']) {
      testWidgets('discount dropdown fits 160px in $textDirection ($value)',
          (tester) async {
        await tester.pumpWidget(
          Directionality(
            textDirection: textDirection,
            child: MaterialApp(
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 160,
                    height: 36,
                    child: StatefulBuilder(
                      builder: (context, setState) => DropdownButton<String>(
                        value: value,
                        isDense: true,
                        isExpanded: true,
                        items: const [
                          DropdownMenuItem(
                              value: 'fixed',
                              child: Text('Fixed discount',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(
                              value: 'percent',
                              child: Text('Percent discount',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(
                              value: 'complimentary',
                              child: Text('Complimentary',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (v) => setState(() {}),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
      });
    }
  }
}
