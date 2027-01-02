import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/work_surface.dart';
import 'package:anthorum_core/models.dart';

import '../support/tick_filter.dart';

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

  Future<bool> ticked(WidgetTester tester, String value) async =>
      (await tickItems(
        tester,
        'shelf',
      )).singleWhere((item) => item.value == value).ticked;

  testWidgets('Favorites and Recent chips filter notes, by title', (
    tester,
  ) async {
    await tester.pumpWidget(surface());
    await tester.pumpAndSettle();

    expect(await tickCounts(tester, 'shelf'), {'Favorites': 2, 'Recent': 2});
    expect(
      tester.getTopLeft(tickChip('shelf')).dx,
      lessThan(tester.getTopLeft(tickChip('kind')).dx),
    );

    await toggleTick(tester, 'shelf', 'Favorites');
    expect(visibleTitles(tester), ['A', 'D']);
    await toggleTick(tester, 'shelf', 'Favorites');
    await toggleTick(tester, 'shelf', 'Recent');
    expect(visibleTitles(tester), ['A', 'B']);
    await toggleTick(tester, 'shelf', 'Recent');
    expect(visibleTitles(tester), ['A', 'B', 'D']);
  });

  testWidgets('a journal day with a star is under Favorites', (tester) async {
    notes.add(_note('2026-12-30', 'daily/2026/12/2026-12-30.typ', 'daily'));
    addTearDown(notes.removeLast);
    await tester.pumpWidget(surface());
    await tester.pumpAndSettle();
    expect(visibleTitles(tester), ['A', 'B', 'D']);
    await tester.pumpWidget(surface(favoriteIds: const ['2026-12-30']));
    await tester.pumpAndSettle();
    await toggleTick(tester, 'shelf', 'Favorites');
    expect(visibleTitles(tester), ['2']);
  });

  testWidgets('an article with a star is under Favorites', (tester) async {
    await tester.pumpWidget(surface(favoriteIds: const ['c-id', 'a-id']));
    await tester.pumpAndSettle();
    await toggleTick(tester, 'shelf', 'Favorites');
    expect(visibleTitles(tester), ['A', 'C']);
  });

  testWidgets('empty and missing favorite or recent entries are skipped', (
    tester,
  ) async {
    await tester.pumpWidget(
      surface(favoriteIds: const [], recentPaths: const []),
    );
    await tester.pumpAndSettle();
    // No value in use, so no drop-down of the shelf.
    expect(tickChip('shelf'), findsNothing);

    await tester.pumpWidget(
      surface(
        favoriteIds: const ['missing-id', 'a-id'],
        recentPaths: const ['notes/missing.typ', 'notes/b.typ'],
      ),
    );
    await tester.pumpAndSettle();
    await toggleTick(tester, 'shelf', 'Favorites');
    expect(visibleTitles(tester), ['A']);
    await toggleTick(tester, 'shelf', 'Favorites');
    await toggleTick(tester, 'shelf', 'Recent');
    expect(visibleTitles(tester), ['B']);
  });

  testWidgets('empty Favorites selection clears and returns when restored', (
    tester,
  ) async {
    await tester.pumpWidget(surface());
    await tester.pumpAndSettle();
    await toggleTick(tester, 'shelf', 'Favorites');

    await tester.pumpWidget(surface(favoriteIds: const []));
    await tester.pumpAndSettle();
    expect(visibleTitles(tester), ['A', 'B', 'D']);
    expect(await tickCounts(tester, 'shelf'), isNot(contains('Favorites')));
    expect(find.byKey(const Key('list-clear')), findsNothing);

    await tester.pumpWidget(surface());
    await tester.pumpAndSettle();
    expect(await ticked(tester, 'Favorites'), isFalse);
    expect(visibleTitles(tester), ['A', 'B', 'D']);
  });

  testWidgets('empty Recent selection clears and returns when restored', (
    tester,
  ) async {
    await tester.pumpWidget(surface());
    await tester.pumpAndSettle();
    await toggleTick(tester, 'shelf', 'Recent');

    await tester.pumpWidget(surface(recentPaths: const []));
    await tester.pumpAndSettle();
    expect(visibleTitles(tester), ['A', 'B', 'D']);
    expect(await tickCounts(tester, 'shelf'), isNot(contains('Recent')));
    expect(find.byKey(const Key('list-clear')), findsNothing);

    await tester.pumpWidget(surface());
    await tester.pumpAndSettle();
    expect(await ticked(tester, 'Recent'), isFalse);
    expect(visibleTitles(tester), ['A', 'B', 'D']);
  });
}
