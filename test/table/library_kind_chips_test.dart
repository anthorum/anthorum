import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/work_surface.dart';
import 'package:anthorum_core/models.dart';

NoteRef _note(String id, String title, String kind) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: title,
  kind: kind,
  outgoingLinks: const [],
);

void main() {
  final notes = [
    _note('ann', 'Ann', 'person'),
    _note('bea', 'Bea', 'person'),
    _note('cora', 'Cora', 'idea'),
    _note('dax', 'Dax', 'organization'),
    _note('eli', 'Eli', 'gadget'),
    _note('fay', 'Fay', 'note'),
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

  List<String?> visibleTitles(WidgetTester tester) => tester
      .widgetList<ListTile>(find.byType(ListTile))
      .map((tile) => (tile.title as Text).data)
      .toList();

  testWidgets('kind chips use plural labels and remain raw-kind sorted', (
    tester,
  ) async {
    await tester.pumpWidget(library());
    await tester.pumpAndSettle();

    final chips = tester
        .widgetList<ChoiceChip>(find.byType(ChoiceChip))
        .map((chip) => (chip.label as Text).data)
        .toList();
    expect(chips, [
      'Everything · 6',
      'gadget · 1',
      'Ideas · 1',
      'Pages · 1',
      'Organizations · 1',
      'People · 2',
    ]);
    expect(find.text('person · 2'), findsNothing);
    expect(find.text('idea · 1'), findsNothing);
    expect(find.text('organization · 1'), findsNothing);
  });

  testWidgets('People chip toggles its filtered notes', (tester) async {
    await tester.pumpWidget(library());
    await tester.pumpAndSettle();

    final people = find.widgetWithText(ChoiceChip, 'People · 2');
    await tester.ensureVisible(people);
    await tester.tap(people);
    await tester.pumpAndSettle();
    expect(visibleTitles(tester), ['Ann', 'Bea']);
    expect(tester.widget<ChoiceChip>(people).selected, isTrue);

    await tester.ensureVisible(people);
    await tester.tap(people);
    await tester.pumpAndSettle();
    expect(visibleTitles(tester), ['Ann', 'Bea', 'Cora', 'Dax', 'Eli', 'Fay']);
    expect(tester.widget<ChoiceChip>(people).selected, isFalse);
  });

  testWidgets('registry plural overrides the kind chip label', (tester) async {
    final previous = kindRegistry.value;
    addTearDown(() => kindRegistry.value = previous);
    kindRegistry.value = {
      'gadget': {'plural': 'Gadgets'},
    };

    await tester.pumpWidget(library());
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, 'Gadgets · 1'), findsOneWidget);
  });

  testWidgets('kind table callback receives the raw kind', (tester) async {
    String? openedKind;
    await tester.pumpWidget(
      library(onOpenKindTable: (kind) => openedKind = kind),
    );
    await tester.pumpAndSettle();

    final people = find.widgetWithText(ChoiceChip, 'People · 2');
    await tester.ensureVisible(people);
    await tester.tap(people);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('notes-kind-table')));
    expect(openedKind, 'person');
  });
}
