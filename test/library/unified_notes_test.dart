import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/table/content_list.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum/widgets/work_surface.dart';
import 'package:anthorum_core/models.dart';

import '../support/library_fixture.dart';

NoteRef _note(String id, String kind) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: id,
  kind: kind,
  outgoingLinks: const [],
);

void main() {
  final notes = [
    _note('plain-note', 'note'),
    _note('the-project', 'project'),
    _note('ilya', 'person'),
    _note('an-article', 'article'),
    _note('an-idea', 'idea'),
    _note('a-screenshot', 'screenshot'),
    _note('Stravinsky Petrouchka', 'note'),
    _note('Stravinsky concert', 'screenshot'),
  ];

  Widget frame(LibraryView page, bool empty) =>
      empty ? libraryScaffold(page) : Scaffold(body: page);

  Widget surface({
    bool empty = false,
    bool searchOpen = false,
    bool showArticles = true,
    ValueChanged<String>? onOpenPath,
    ValueChanged<String>? onReadPath,
  }) => MaterialApp(
    home: frame(
      LibraryView(
        searchOpen: searchOpen,
        showArticles: showArticles,
        calendar: const [],
        dayMarks: (daily: <String>{}, refs: <String>{}),
        index: VaultIndex(
          notesByPath: {
            if (!empty)
              for (final n in notes) n.path: n,
          },
          backlinksByTarget: const {},
          tasks: const [],
        ),
        progressByPath: const {},
        onOpenPath: onOpenPath ?? (_) {},
        onOpenDay: (_) {},
        onSetTaskStatus: (_, _) async {},
        onSetReadStatus: (_, _) async {},
        onSetRelevance: (_, _) async {},
        onCreateNote: (_) {},
        onCreateEntity: () {},
        onImportMarkdownArticles: () async {},
        onReadPath: onReadPath ?? (_) {},
        onDeleteArticle: (_) async {},
      ),
      empty,
    ),
  );

  testWidgets('one Notes tab lists notes, projects, and entities together', (
    tester,
  ) async {
    await tester.pumpWidget(surface());
    await tester.pumpAndSettle();

    // The old silo tabs are gone…
    expect(find.text('Projects'), findsNothing);
    expect(find.text('Entities'), findsNothing);
    // …and their contents live in the default Notes list.
    expect(find.text('New page'), findsNothing);
    expect(find.text('New person or place'), findsNothing);
    expect(find.text('plain-note'), findsOneWidget);
    expect(find.text('the-project'), findsOneWidget);
    expect(find.text('ilya'), findsOneWidget);
    // Articles keep their own shelf; the unified list does not double them.
    expect(find.text('an-article'), findsNothing);
    expect(find.text('a-screenshot'), findsNothing);
    expect(find.widgetWithText(ChoiceChip, 'screenshot'), findsNothing);
    if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('kind-menu')));
    }
    await tester.pumpAndSettle();
    expect(find.text('Screenshots'), findsOneWidget);
  });

  testWidgets('Notes cards have separators, open on tap', (tester) async {
    String? openedPath;
    await tester.pumpWidget(surface(onOpenPath: (path) => openedPath = path));
    await tester.pumpAndSettle();

    final cards = tester.widgetList(find.byType(ContentCard)).toList();
    expect(cards, hasLength(5));
    expect(find.byType(Divider), findsNWidgets(cards.length - 1));

    await tester.tap(find.text('ilya'));
    expect(openedPath, 'notes/ilya.typ');
  });

  testWidgets('empty Notes keeps note and entity creation', (tester) async {
    await tester.pumpWidget(surface(empty: true));
    await tester.pumpAndSettle();
    expect(find.text('Nothing here yet'), findsOneWidget);
    await tester.tap(find.text('New'));
    await tester.pumpAndSettle();
    // Each in the empty page and again in the menu of New.
    expect(find.text('New page'), findsNWidgets(2));
    expect(find.text('New person or place'), findsOneWidget);
    expect(find.text('Add a person'), findsOneWidget);
  });

  testWidgets('the kinds row is there before the list arrives', (
    tester,
  ) async {
    await tester.pumpWidget(surface());
    expect(find.byType(LoadingIndicator), findsOneWidget);
    expect(find.byKey(const ValueKey('library-kind-Tasks')), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('plain-note'), findsOneWidget);
  });

  testWidgets('Notes search filters titles without case and clears', (
    tester,
  ) async {
    await tester.pumpWidget(surface(searchOpen: true));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('notes-search')), 'PLAIN');
    await tester.pumpAndSettle();
    expect(find.text('plain-note'), findsOneWidget);
    expect(find.text('the-project'), findsNothing);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('the-project'), findsOneWidget);
  });

  testWidgets('Library search matches a name in the other script (W64.65)', (
    tester,
  ) async {
    await tester.pumpWidget(surface(searchOpen: true));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('notes-search')),
      'Стравинский',
    );
    await tester.pumpAndSettle();
    expect(find.text('Stravinsky Petrouchka'), findsOneWidget);
    expect(find.text('plain-note'), findsNothing);

    if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('kind-menu')));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-kind-Screenshots')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('screenshots-search')),
      'Стравинский',
    );
    await tester.pumpAndSettle();
    expect(find.text('Stravinsky concert'), findsOneWidget);
    expect(find.text('a-screenshot'), findsNothing);
  });

  testWidgets('library search fields follow the header search state', (
    tester,
  ) async {
    await tester.pumpWidget(surface());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('notes-search')), findsNothing);
    expect(find.byKey(const Key('tasks-search')), findsNothing);
    if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('kind-menu')));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-kind-Articles')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('articles-search')), findsNothing);
    if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('kind-menu')));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-kind-Screenshots')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('screenshots-search')), findsNothing);

    await tester.pumpWidget(surface(searchOpen: true));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextButton, 'Screenshots'), findsOneWidget);
    if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('kind-menu')));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-kind-Pages')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('notes-search')), findsOneWidget);
    if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('kind-menu')));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-kind-Articles')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('articles-search')), findsOneWidget);
    if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('kind-menu')));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-kind-Screenshots')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('screenshots-search')), findsOneWidget);
    if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('kind-menu')));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-kind-Tasks')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tasks-search')), findsOneWidget);
  });

  testWidgets('closing header search clears Notes query', (tester) async {
    await tester.pumpWidget(surface(searchOpen: true));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('notes-search')), 'PLAIN');
    await tester.pumpAndSettle();
    expect(find.text('the-project'), findsNothing);
    await tester.pumpWidget(surface(searchOpen: false));
    await tester.pumpAndSettle();
    expect(find.text('the-project'), findsOneWidget);
  });

  testWidgets('kind chips filter the unified list', (tester) async {
    await tester.pumpWidget(surface());
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'People · 1'));
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'People · 1'));
    await tester.pumpAndSettle();
    expect(find.text('ilya'), findsOneWidget);
    expect(find.text('plain-note'), findsNothing);
    expect(find.text('the-project'), findsNothing);

    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Ideas · 1'));
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Ideas · 1'));
    await tester.pumpAndSettle();
    expect(find.text('an-idea'), findsOneWidget);
    expect(find.text('ilya'), findsNothing);
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'People · 1'));
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'People · 1'));
    await tester.pumpAndSettle();

    // Tapping again clears the filter.
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'People · 1'));
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'People · 1'));
    await tester.pumpAndSettle();
    expect(find.text('plain-note'), findsOneWidget);
  });

  testWidgets('the Tree layout is in the layout menu, not on its own row', (
    tester,
  ) async {
    await tester.pumpWidget(surface());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('list-layout')));
    await tester.pumpAndSettle();
    expect(find.text('Tree'), findsOneWidget);
  });

  testWidgets('without the Articles tab, articles list under Notes (J-003)', (
    tester,
  ) async {
    await tester.pumpWidget(surface(showArticles: false));
    await tester.pumpAndSettle();
    if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('kind-menu')));
    }
    await tester.pumpAndSettle();
    expect(find.text('Articles'), findsNothing);
    expect(find.text('an-article'), findsOneWidget);
    expect(find.text('a-screenshot'), findsNothing);
  });

  testWidgets('an article listed under Notes opens to read (mama_03)', (
    tester,
  ) async {
    final opened = <String>[], read = <String>[];
    await tester.pumpWidget(
      surface(
        showArticles: false,
        onOpenPath: opened.add,
        onReadPath: read.add,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('an-article'));
    await tester.pumpAndSettle();
    expect(read, hasLength(1));
    expect(opened, isEmpty);
    await tester.tap(find.text('plain-note'));
    await tester.pumpAndSettle();
    expect(opened, hasLength(1));
  });
}
