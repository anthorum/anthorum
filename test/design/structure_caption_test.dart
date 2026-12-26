import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum_ui/graph.dart' show GraphView;
import 'package:anthorum_ui/ds/constants.dart' show anthorumTheme;
import 'package:anthorum_core/anthorum_core.dart' show NoteRef, VaultIndex;
import 'package:anthorum_core/graph.dart' show buildStructureGraph;

NoteRef _note(String path, String title, {List<String> partOf = const []}) =>
    NoteRef(
      id: path,
      path: path,
      title: title,
      outgoingLinks: const [],
      partOf: partOf,
    );

VaultIndex _structureIndex() {
  final notes = [
    _note('lab.typ', 'Lab'),
    _note('bench.typ', 'Bench', partOf: ['lab.typ']),
    _note('shelf.typ', 'Shelf', partOf: ['lab.typ']),
    _note('scope.typ', 'Scope', partOf: ['bench.typ']),
    _note('kit.typ', 'Kit', partOf: ['shelf.typ']),
  ];
  return VaultIndex(
    notesByPath: {for (final note in notes) note.path: note},
    backlinksByTarget: const {},
  );
}

void main() {
  testWidgets('Structure map shows the note and part-of count caption', (
    tester,
  ) async {
    final graph = buildStructureGraph(_structureIndex());
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Scaffold(
          body: GraphView(
            graph: graph,
            currentPath: null,
            onOpenPath: (_) {},
            atlas: const AtlasState(map: 'structure'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final caption = find.text('5 pages in part-of relations');
    expect(caption, findsOneWidget);
    final context = tester.element(caption);
    expect(
      tester.widget<Text>(caption).style,
      Theme.of(context).textTheme.bodySmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  });

  testWidgets('Local map has no structure relation caption', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Scaffold(
          body: GraphView(
            graph: buildStructureGraph(_structureIndex()),
            currentPath: null,
            onOpenPath: (_) {},
            atlas: const AtlasState(map: 'local'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('5 pages in part-of relations'), findsNothing);
  });
}
