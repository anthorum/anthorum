import 'package:anthorum/widgets/edit_details_dialog.dart';
import 'package:anthorum_core/anthorum_core.dart' show scanNote;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _source =
    '#import "/_system/tylog.typ" as tylog\n'
    '#show: tylog.note.with(id: "a", title: "Page", kind: "note", '
    'properties: ("og:title": "Web", mood: "good"))\n\nText\n';

void main() {
  testWidgets('a line it cannot read is asked for, not dropped', (
    tester,
  ) async {
    String Function(String)? edit;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => edit = await showEditDetailsDialog(
              context,
              scanNote('notes/a.typ', _source),
              const [],
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Not shown here, and kept: og:title.'),
      findsOne,
    );

    final details = find.byKey(const Key('metadata-details'));
    await tester.enterText(details, 'mood:: calm\nphone 12');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('name:: value: phone 12'), findsOne);
    expect(edit, isNull);

    await tester.enterText(details, 'mood:: calm\nphone:: 12');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final note = scanNote('notes/a.typ', edit!(_source));
    expect(note.properties, {'og:title': 'Web', 'mood': 'calm', 'phone': '12'});
  });
}
