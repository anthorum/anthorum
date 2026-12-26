import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/widgets/entity_relationships.dart';
import 'package:anthorum/widgets/linked_references.dart';

const shot = NoteRef(
  id: 'shot-1',
  path: 'screenshots/2026/02/shot-1.typ',
  title: 'Metronome',
  kind: 'screenshot',
  date: '2026-02-14',
  outgoingLinks: [],
  partOf: ['flow'],
);
const project = NoteRef(
  id: 'flow',
  path: 'projects/Flow.typ',
  title: 'Flow',
  kind: 'project',
  outgoingLinks: [],
);
const index = VaultIndex(
  notesByPath: {
    'screenshots/2026/02/shot-1.typ': shot,
    'projects/Flow.typ': project,
  },
  backlinksByTarget: {},
);

void main() {
  testWidgets('a linked reference row says kind and date (W68.10)', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LinkedReferences(
            initiallyExpanded: true,
            backlinks: const ['screenshots/2026/02/shot-1.typ'],
            index: index,
            targets: const {'flow'},
            readSource: (_) async => '',
            onOpenPath: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Metronome'), findsOneWidget);
    expect(find.text('screenshot · 2026-02-14'), findsOneWidget);
  });

  testWidgets('a Contains row says kind and date (W68.10)', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityRelationships(
            note: project,
            index: index,
            onAdd: () {},
            onRemove: (_) {},
            onOpen: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Contains · 1'));
    await tester.pumpAndSettle();
    expect(find.text('screenshot · 2026-02-14'), findsOneWidget);
  });
}
