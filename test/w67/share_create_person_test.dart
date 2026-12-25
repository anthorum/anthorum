import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/models.dart';
import 'package:anthorum/widgets/share_from_sheet.dart';

const _flor = NoteRef(
  id: 'f1',
  path: 'notes/Luna Prado.typ',
  title: 'Luna Prado',
  kind: 'person',
  outgoingLinks: [],
);

Future<NoteRef?> _open(
  WidgetTester tester,
  void Function(NoteRef?) done,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => done(
              await showModalBottomSheet<NoteRef>(
                context: context,
                isScrollControlled: true,
                builder: (_) =>
                    const ShareFromSheet(notes: [_flor], recent: []),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return null;
}

void main() {
  testWidgets('an unknown name offers Create person and returns a person ref', (
    tester,
  ) async {
    NoteRef? picked;
    await _open(tester, (value) => picked = value);
    await tester.enterText(find.byType(TextField), '  Milo ');
    await tester.pump();
    expect(find.text('Create person "Milo"'), findsOneWidget);
    await tester.tap(find.byKey(const Key('share-create-person')));
    await tester.pumpAndSettle();
    expect(picked, isNotNull);
    expect(picked!.kind, 'person');
    expect(picked!.title, 'Milo');
    expect(picked!.path, isEmpty);
  });

  testWidgets('no Create row when something matches or the query is blank', (
    tester,
  ) async {
    await _open(tester, (_) {});
    await tester.enterText(find.byType(TextField), 'Luna');
    await tester.pump();
    expect(find.textContaining('Create person'), findsNothing);
    await tester.enterText(find.byType(TextField), '   ');
    await tester.pump();
    expect(find.textContaining('Create person'), findsNothing);
  });
}
