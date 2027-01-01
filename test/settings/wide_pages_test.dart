import 'package:anthorum/knowledge_screen.dart';
import 'package:anthorum/widgets/help_page.dart';
import 'package:anthorum/widgets/settings/settings_page.dart';
import 'package:anthorum_ui/ds/ds.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final (name, page, row) in [
    ('Help', const HelpPage(), find.byKey(const ValueKey('help-search-box'))),
    (
      'Repairs',
      const SettingsPage(
        title: 'Repairs',
        asList: true,
        children: [ListTile(title: Text('Repair pages'))],
      ),
      find.byType(ListTile),
    ),
    (
      'Missing pages',
      const TriageMissingPagesScreen(
        targets: [
          UnresolvedTarget('Ana Costa', ['notes/trip.typ']),
        ],
      ),
      find.byType(CheckboxListTile),
    ),
  ]) {
    testWidgets('$name is no wider than a list on a wide window', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: page));
      await tester.pumpAndSettle();
      expect(tester.getSize(row).width, lessThanOrEqualTo(kListMaxWidth));

      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(tester.getSize(row).width, greaterThan(360));
    });
  }
}
