import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum/widgets/entity_relationships.dart';

void main() {
  const project = NoteRef(
    id: 'tylog',
    path: 'projects/TyLog.typ',
    title: 'TyLog',
    kind: 'project',
    outgoingLinks: [],
  );

  Future<void> pump(WidgetTester tester, List<String> backlinks) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EntityRelationships(
              note: project,
              index: VaultIndex(
                notesByPath: {project.path: project},
                backlinksByTarget: {project.path: backlinks},
              ),
              onAdd: () {},
              onRemove: (_) {},
              onOpen: (_) {},
            ),
          ),
        ),
      );

  testWidgets('mentions are counted beside what is inside (W68.8)', (
    tester,
  ) async {
    await pump(tester, ['daily/a.typ', 'daily/b.typ', 'notes/c.typ']);
    await tester.pumpAndSettle();
    expect(find.text('Mentioned in 3'), findsOneWidget);
    expect(find.text('0 inside'), findsOneWidget);
  });

  testWidgets('no mentions, no label (W68.8)', (tester) async {
    await pump(tester, const []);
    await tester.pumpAndSettle();
    expect(find.textContaining('Mentioned in'), findsNothing);
  });
}
