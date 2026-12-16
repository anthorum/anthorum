import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/entity_relationships.dart';
import 'package:anthorum/widgets/entity_tree.dart';
import 'package:anthorum/widgets/work_surface.dart';
import 'package:anthorum_core/models.dart';

NoteRef _note(String id, String kind, {List<String> partOf = const []}) =>
    NoteRef(
      id: id,
      path: 'notes/$id.typ',
      title: id,
      kind: kind,
      outgoingLinks: const [],
      partOf: partOf,
    );

void main() {
  final notes = [
    _note('ana', 'person'),
    _note('bob', 'person'),
    _note('proj', 'project'),
    _note('memo', 'note'),
  ];
  final index = VaultIndex(
    notesByPath: {for (final note in notes) note.path: note},
    backlinksByTarget: const {},
    tasks: const [],
  );

  Widget library({ValueChanged<String>? onOpenKindTable}) => MaterialApp(
    home: Scaffold(
      body: LibraryView(
        calendar: const [],
        dayMarks: (daily: <String>{}, refs: <String>{}),
        index: index,
        progressByPath: const {},
        onOpenPath: (_) {},
        onOpenDay: (_) {},
        onSetTaskStatus: (_, _) async {},
        onSetReadStatus: (_, _) async {},
        onSetRelevance: (_, _) async {},
        onCreateNote: (_) {},
        onCreateEntity: () {},
        onImportMarkdownArticles: () async {},
        onReadPath: (_) {},
        onDeleteArticle: (_) async {},
        onOpenKindTable: onOpenKindTable,
      ),
    ),
  );

  testWidgets('selected kind opens its database from the Notes toolbar', (
    tester,
  ) async {
    String? openedKind;
    await tester.pumpWidget(
      library(onOpenKindTable: (kind) => openedKind = kind),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('notes-kind-table')), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, 'People · 2'));
    await tester.pumpAndSettle();
    final tableButton = find.byKey(const Key('notes-kind-table'));
    expect(tableButton, findsOneWidget);
    expect(find.text('Open database'), findsOneWidget);
    expect(
      find.descendant(of: tableButton, matching: find.text('Open database')),
      findsOneWidget,
    );
    expect(find.byTooltip('Table'), findsNothing);
    await tester.tap(tableButton);
    expect(openedKind, 'person');
  });

  testWidgets('kind table button does not shift the notes list', (
    tester,
  ) async {
    await tester.pumpWidget(library(onOpenKindTable: (_) {}));
    await tester.pumpAndSettle();
    final labelTop = tester.getTopLeft(find.byType(EntityTreeToggle)).dy;
    final listTop = tester.getTopLeft(find.byType(ListView).first).dy;

    await tester.tap(find.widgetWithText(ChoiceChip, 'People · 2'));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(find.byType(EntityTreeToggle)).dy, labelTop);
    expect(tester.getTopLeft(find.byType(ListView).first).dy, listTop);
  });

  testWidgets('kind table button is hidden without a callback', (tester) async {
    await tester.pumpWidget(library());
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'People · 2'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('notes-kind-table')), findsNothing);
  });

  testWidgets('Contains opens a database filtered to a child kind', (
    tester,
  ) async {
    const parent = NoteRef(
      id: 'proj',
      path: 'notes/proj.typ',
      title: 'Project',
      kind: 'project',
      outgoingLinks: [],
    );
    final children = [
      _note('ana', 'person', partOf: const ['proj']),
      _note('acme', 'organization', partOf: const ['proj']),
    ];
    final relationshipsIndex = VaultIndex(
      notesByPath: {
        parent.path: parent,
        for (final child in children) child.path: child,
      },
      backlinksByTarget: const {},
    );
    String? openedKind;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityRelationships(
            note: parent,
            index: relationshipsIndex,
            onAdd: () {},
            onRemove: (_) {},
            onOpen: (_) {},
            onOpenKindTable: (kind) => openedKind = kind,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Contains · 2'));
    await tester.pumpAndSettle();
    final tableEntry = find.byKey(const Key('contains-table-person'));
    expect(tableEntry, findsOneWidget);
    expect(tester.widget<IconButton>(tableEntry).tooltip, 'Open database');
    await tester.tap(tableEntry);
    await tester.pumpAndSettle();
    expect(openedKind, 'person');
    expect(find.text('Contains'), findsNothing);
  });
}
