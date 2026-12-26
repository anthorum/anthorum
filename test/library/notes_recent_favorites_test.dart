import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/work_surface.dart';
import 'package:anthorum_core/models.dart';

NoteRef _note(String id, String path, String kind) => NoteRef(
  id: id,
  path: path,
  title: id.substring(0, 1).toUpperCase(),
  kind: kind,
  outgoingLinks: const [],
);

void main() {
  final notes = [
    _note('a-id', 'notes/a.typ', 'note'),
    _note('b-id', 'notes/b.typ', 'note'),
    _note('c-id', 'notes/c.typ', 'article'),
    _note('d-id', 'notes/d.typ', 'person'),
  ];

  Widget surface({
    List<String> favoriteIds = const ['d-id', 'a-id'],
    List<String> recentPaths = const ['notes/b.typ', 'notes/a.typ'],
  }) => MaterialApp(
    home: Scaffold(
      body: LibraryView(
        calendar: const [],
        dayMarks: (daily: <String>{}, refs: <String>{}),
        index: VaultIndex(
          notesByPath: {for (final note in notes) note.path: note},
          backlinksByTarget: const {},
          tasks: const [],
        ),
        progressByPath: const {},
        favoriteIds: favoriteIds,
        recentPaths: recentPaths,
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
      ),
    ),
  );

  List<String?> visibleTitles(WidgetTester tester) => tester
      .widgetList<ListTile>(find.byType(ListTile))
      .map((tile) => (tile.title as Text).data)
      .toList();

  bool chipSelected(WidgetTester tester, Key key) => tester
      .widget<ChoiceChip>(
        find.descendant(of: find.byKey(key), matching: find.byType(ChoiceChip)),
      )
      .selected;

  testWidgets('Favorites and Recent chips filter notes, by title', (
    tester,
  ) async {
    await tester.pumpWidget(surface());
    await tester.pumpAndSettle();

    final favorites = find.byKey(const Key('quick-chip-shelf=Favorites'));
    final recent = find.byKey(const Key('quick-chip-shelf=Recent'));
    expect(favorites, findsOneWidget);
    expect(recent, findsOneWidget);
    expect(
      find.descendant(
        of: favorites,
        matching: find.textContaining('Favorites'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: favorites, matching: find.textContaining('2')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: recent, matching: find.textContaining('Recent')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: recent, matching: find.textContaining('2')),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(favorites).dx,
      lessThan(
        tester.getTopLeft(find.widgetWithText(ChoiceChip, 'People · 1')).dx,
      ),
    );

    await tester.tap(favorites);
    await tester.pumpAndSettle();
    expect(visibleTitles(tester), ['A', 'D']);
    await tester.tap(recent);
    await tester.pumpAndSettle();
    expect(visibleTitles(tester), ['A', 'B']);
    await tester.tap(recent);
    await tester.pumpAndSettle();
    expect(visibleTitles(tester), ['A', 'B', 'D']);
  });

  testWidgets('empty and missing favorite or recent entries are skipped', (
    tester,
  ) async {
    await tester.pumpWidget(
      surface(favoriteIds: const [], recentPaths: const []),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('quick-chip-shelf=Favorites')), findsNothing);
    expect(find.byKey(const Key('quick-chip-shelf=Recent')), findsNothing);

    await tester.pumpWidget(
      surface(
        favoriteIds: const ['missing-id', 'a-id'],
        recentPaths: const ['notes/missing.typ', 'notes/b.typ'],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('quick-chip-shelf=Favorites')));
    await tester.pumpAndSettle();
    expect(visibleTitles(tester), ['A']);
    await tester.tap(find.byKey(const Key('quick-chip-shelf=Recent')));
    await tester.pumpAndSettle();
    expect(visibleTitles(tester), ['B']);
  });

  testWidgets('empty Favorites selection clears and returns when restored', (
    tester,
  ) async {
    await tester.pumpWidget(surface());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('quick-chip-shelf=Favorites')));
    await tester.pumpAndSettle();

    await tester.pumpWidget(surface(favoriteIds: const []));
    await tester.pumpAndSettle();
    expect(visibleTitles(tester), ['A', 'B', 'D']);
    expect(find.byKey(const Key('quick-chip-shelf=Favorites')), findsNothing);

    await tester.pumpWidget(surface());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('quick-chip-shelf=Favorites')), findsOneWidget);
    expect(
      chipSelected(tester, const Key('quick-chip-shelf=Favorites')),
      isFalse,
    );
    expect(visibleTitles(tester), ['A', 'B', 'D']);
  });

  testWidgets('empty Recent selection clears and returns when restored', (
    tester,
  ) async {
    await tester.pumpWidget(surface());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('quick-chip-shelf=Recent')));
    await tester.pumpAndSettle();

    await tester.pumpWidget(surface(recentPaths: const []));
    await tester.pumpAndSettle();
    expect(visibleTitles(tester), ['A', 'B', 'D']);
    expect(find.byKey(const Key('quick-chip-shelf=Recent')), findsNothing);

    await tester.pumpWidget(surface());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('quick-chip-shelf=Recent')), findsOneWidget);
    expect(chipSelected(tester, const Key('quick-chip-shelf=Recent')), isFalse);
    expect(visibleTitles(tester), ['A', 'B', 'D']);
  });
}
