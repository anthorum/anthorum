import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/entity_tree.dart';
import 'package:anthorum_core/models.dart';

NoteRef note(String id, [List<String> parents = const []]) => NoteRef(
  id: id,
  path: '$id.typ',
  title: id,
  kind: 'person',
  partOf: parents,
  outgoingLinks: const [],
);

void main() {
  testWidgets('a parent kept only for its matching child says so', (
    tester,
  ) async {
    final notes = [
      note('P'),
      note('C', ['P']),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityTree(
            nodes: buildEntityTree(notes, {'C.typ'}),
            onOpen: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('contains 1 match'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pumpAndSettle();
    expect(find.text('contains 1 match'), findsOneWidget);
  });

  testWidgets('a search tree keeps the search order and says why each row '
      'matched (1197)', (tester) async {
    final notes = [
      note('A'),
      note('B'),
      note('Z'),
      note('C', ['A']),
    ];
    // Ranked: Z best, then C (under A), then B.
    final nodes = buildEntityTree(notes, {
      'Z.typ',
      'C.typ',
      'B.typ',
    }, ranked: true);
    expect(nodes.map((n) => n.note.id), ['Z', 'A', 'B']);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityTree(
            nodes: nodes,
            expand: true,
            reasonFor: (path) =>
                path == 'Z.typ' ? 'Person · alias “Zed”' : null,
            onOpen: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Person · alias “Zed”'), findsOneWidget);
    expect(find.text('contains 1 match'), findsOneWidget);
  });

  test('matchCount counts matched descendants', () {
    final notes = [
      note('P'),
      note('C1', ['P']),
      note('C2', ['P']),
      note('G', ['C1']),
    ];
    final tree = buildEntityTree(notes, {'C1.typ', 'C2.typ', 'G.typ'});
    expect(tree.single.matchCount, 3);
  });

  testWidgets('a matched parent has no context subtitle', (tester) async {
    final notes = [
      note('P'),
      note('C', ['P']),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityTree(
            nodes: buildEntityTree(notes, {'P.typ', 'C.typ'}),
            onOpen: (_) {},
          ),
        ),
      ),
    );
    expect(find.textContaining('contains'), findsNothing);
  });

  test(
    'roots, multiple parents, missing parents, cycles and filtered ancestors',
    () {
      final notes = [
        note('a'),
        note('b'),
        note('child', ['a', 'b']),
        note('orphan', ['missing']),
        note('x', ['y']),
        note('y', ['x']),
      ];
      final tree = buildEntityTree(notes, notes.map((n) => n.path).toSet());
      expect(tree.map((n) => n.note.id), ['a', 'b', 'orphan', 'x']);
      expect(tree[0].children.single.note.id, 'child');
      expect(tree[1].children.single.note.id, 'child');
      expect(tree.last.children.single.note.id, 'y');
      expect(tree.last.children.single.children, isEmpty);
      final filtered = buildEntityTree(notes, {'child.typ'});
      expect(filtered.map((n) => n.note.id), ['a', 'b']);
      expect(
        filtered.every((n) => n.children.single.note.id == 'child'),
        isTrue,
      );
    },
  );

  testWidgets('tree expands and opens a child', (tester) async {
    final notes = [
      note('parent'),
      note('child', ['parent']),
    ];
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: EntityTree(
              nodes: buildEntityTree(notes, notes.map((n) => n.path).toSet()),
              onOpen: (path) => opened = path,
            ),
          ),
        ),
      ),
    );
    expect(find.text('child'), findsNothing);
    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pumpAndSettle();
    await tester.tap(find.text('child'));
    expect(opened, 'child.typ');
  });
}
