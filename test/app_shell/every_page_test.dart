import 'package:anthorum_ui/ds/constants.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/every_page/devices.dart';
import '../support/every_page/every_page.dart';
import '../support/every_page/notes.dart';
import '../support/every_page/outside.dart';
import '../support/every_page/pdf.dart';
import '../support/every_page/tables.dart';
import '../support/every_page/tools.dart';

/// Each way in of the every-button test opens the page it names.
void main() {
  for (final (group, pages) in [
    ('devices', devicePages),
    ('notes', notePages),
    ('outside', outsidePages),
    ('tables', tablePages),
    ('tools', toolPages),
  ]) {
    for (final MapEntry(key: name, value: open) in pages.entries) {
      testWidgets('$group: $name', (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        late BuildContext home;
        await tester.pumpWidget(
          MaterialApp(
            theme: anthorumTheme(Brightness.light),
            home: Builder(
              builder: (context) {
                home = context;
                return const Scaffold();
              },
            ),
          ),
        );
        await tester.runAsync(() => open(home));
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(
          find.byWidgetPredicate((w) => '${w.runtimeType}' == name),
          findsWidgets,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 11));
      });
    }
  }

  testWidgets('the New tag field of a device is read by its own name', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    late BuildContext home;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            home = context;
            return const Scaffold();
          },
        ),
      ),
    );
    await devicePages['SyncDevicePage']!(home);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byType(TextField), 200);
    await tester.pumpAndSettle();
    final field = find.bySemanticsLabel('New tag');
    expect(field, findsOneWidget);
    expect(
      tester.getSemantics(field).rect.height,
      tester.getSize(find.byType(TextField)).height,
    );
    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 11));
  });

  test('no page is in two groups', () {
    expect(
      everyPage,
      hasLength(
        devicePages.length +
            notePages.length +
            outsidePages.length +
            pdfPages.length +
            tablePages.length +
            toolPages.length,
      ),
    );
  });
}
