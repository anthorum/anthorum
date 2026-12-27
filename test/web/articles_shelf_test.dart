import 'dart:convert';

import 'package:anthorum_core/table.dart';
import 'package:anthorum_ui/table/list_shell.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/article_jobs.dart';
import 'package:anthorum/widgets/property_select_chip.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum/widgets/work_surface.dart';

import '../support/filter_editor.dart';

void main() {
  group('articleStatusStage', () {
    test('folds legacy and custom status values onto the five stages', () {
      expect(articleStatusStage(null), 'unread');
      expect(articleStatusStage(''), 'unread');
      expect(articleStatusStage('processed'), 'unread'); // import default
      expect(articleStatusStage('skimmed'), 'skimmed');
      expect(articleStatusStage('reading'), 'read'); // legacy in-progress
      expect(articleStatusStage('read'), 'read');
      expect(articleStatusStage('summarized'), 'extracted'); // custom
      expect(articleStatusStage('extracted'), 'extracted');
      expect(articleStatusStage('cited'), 'cited');
    });
  });

  const unread = NoteRef(
    id: 'a1',
    path: 'articles/Fresh.typ',
    title: 'Fresh',
    kind: 'article',
    outgoingLinks: [],
    tags: ['Inbox'],
    properties: {'status': 'processed', 'relevance': 'high'},
    modifiedMillis: 3000,
  );
  const reading = NoteRef(
    id: 'a2',
    path: 'articles/Halfway.typ',
    title: 'Halfway',
    kind: 'article',
    outgoingLinks: [],
    tags: ['Inbox'],
    properties: {'status': 'reading'},
    modifiedMillis: 2000,
  );
  // `summarized` is a custom extraction value → maps to the Extracted stage.
  const summarized = NoteRef(
    id: 'a3',
    path: 'articles/Done.typ',
    title: 'Done',
    kind: 'article',
    outgoingLinks: [],
    properties: {'status': 'summarized'},
    modifiedMillis: 1000,
  );
  const plainNote = NoteRef(
    id: 'n1',
    path: 'notes/Not an article.typ',
    title: 'Not an article',
    kind: 'note',
    outgoingLinks: [],
  );

  Widget shelf({
    Future<void> Function(NoteRef note)? onDeleteArticle,
    List<ArticleJob> articleJobs = const [],
    Map<String, String> shelfPrefs = const {},
  }) => MaterialApp(
    home: Scaffold(
      body: LibraryView(
        articleJobs: articleJobs,
        calendar: const [],
        dayMarks: (daily: <String>{}, refs: <String>{}),
        index: VaultIndex(
          notesByPath: {
            for (final n in [unread, reading, summarized, plainNote]) n.path: n,
          },
          backlinksByTarget: const {},
          tasks: const [],
        ),
        progressByPath: const {'articles/Halfway.typ': 0.4},
        shelfPrefs: shelfPrefs,
        onOpenPath: (_) {},
        onOpenDay: (_) {},
        onSetTaskStatus: (_, _) async {},
        onSetReadStatus: (_, _) async {},
        onSetRelevance: (_, _) async {},
        onCreateNote: (_) {},
        onCreateEntity: () {},
        onImportMarkdownArticles: () async {},
        onReadPath: (_) {},
        onDeleteArticle: onDeleteArticle ?? (_) async {},
      ),
    ),
  );

  testWidgets('article jobs show queued and processing placeholders', (
    tester,
  ) async {
    await tester.pumpWidget(
      shelf(
        articleJobs: const [
          ArticleJob(
            path: '_system/jobs/articles/a.json',
            url: 'https://example.org/a',
            status: 'queued',
            title: 'Shared article',
          ),
          ArticleJob(
            path: '_system/jobs/articles/b.json',
            url: 'https://example.org/b',
            status: 'processing',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('kind-menu')));
    }
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('library-kind-Articles')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('library-kind-Articles')));
    await tester.pumpAndSettle();
    expect(find.text('Shared article'), findsOneWidget);
    expect(find.text('Queued · https://example.org/a'), findsOneWidget);
    expect(find.text('Processing · https://example.org/b'), findsOneWidget);
    final row = tester.widget<ListTile>(
      find.byKey(const ValueKey('_system/jobs/articles/a.json')),
    );
    expect(row.onTap, isNull);
    await tester.pumpWidget(shelf());
    await tester.pumpAndSettle();
    expect(find.text('Shared article'), findsNothing);
  });

  testWidgets('articles shelf: counts, recent order, filter, resume card', (
    tester,
  ) async {
    await tester.pumpWidget(shelf());
    await tester.pumpAndSettle();
    if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('kind-menu')));
    }
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('library-kind-Articles')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('library-kind-Articles')));
    await tester.pumpAndSettle();

    // 5-stage pipeline chips with counts from the three articles:
    // processed→Unread, reading→Read, summarized→Extracted.
    expect(find.text('All · 3'), findsOneWidget);
    expect(find.text('Unread · 1'), findsOneWidget);
    // A status nobody has gets no chip.
    expect(find.textContaining('Skimmed ·'), findsNothing);
    expect(find.text('Read · 1'), findsOneWidget);
    expect(find.text('Extracted · 1'), findsOneWidget);
    expect(find.textContaining('Cited ·'), findsNothing);
    // Per-row pickers show the stage label, never the raw stored status value.
    expect(find.text('processed'), findsNothing);
    expect(find.text('summarized'), findsNothing);

    // Default sort is recently modified, not alphabetical/path order.
    final freshY = tester.getTopLeft(find.text('Fresh')).dy;
    final halfwayY = tester.getTopLeft(find.text('Halfway')).dy;
    final doneY = tester.getTopLeft(find.text('Done')).dy;
    expect(freshY, lessThan(halfwayY));
    expect(halfwayY, lessThan(doneY));

    // In-progress article gets the resume card with its percentage.
    expect(find.text('Continue reading · Halfway'), findsOneWidget);
    expect(find.text('40%'), findsWidgets);
    expect(find.byType(Card), findsNothing);
    final continueTile = tester.widget<AppTile>(
      find.byKey(const ValueKey('articles-continue-reading')),
    );
    expect(continueTile.flat, isTrue);
    expect(continueTile.chevron, isFalse);

    // Unread filter hides everything but the unread article.
    await tester.tap(find.text('Unread · 1'));
    await tester.pumpAndSettle();
    expect(find.text('Fresh'), findsOneWidget);
    expect(find.text('Done'), findsNothing);
  });

  testWidgets('article group headers use AppSectionHeader', (tester) async {
    await tester.pumpWidget(
      shelf(
        shelfPrefs: {
          'list.articles.view': jsonEncode(
            const DatabaseView(id: 'all', name: 'All', group: 'tags').toJson(),
          ),
        },
      ),
    );
    await tester.pumpAndSettle();
    if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('kind-menu')));
    }
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('library-kind-Articles')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('library-kind-Articles')));
    await tester.pumpAndSettle();

    final header = find.text('Inbox · 2');
    expect(header, findsOneWidget);
    expect(
      find.ancestor(of: header, matching: find.byType(AppSectionHeader)),
      findsOneWidget,
    );
  });

  testWidgets('article rows leave room for titles at 360 dp', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(shelf());
    await tester.pumpAndSettle();
    if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('kind-menu')));
    }
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('library-kind-Articles')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('library-kind-Articles')));
    await tester.pumpAndSettle();

    final title = find.text('Fresh');
    expect(tester.getSize(title).width, greaterThan(180));
    final row = tester.widget<ListTile>(
      find.ancestor(of: title, matching: find.byType(ListTile)),
    );
    expect(row.trailing, isA<ListActionsButton>());
    expect((row.title! as Text).maxLines, 2);
    expect((row.title! as Text).overflow, TextOverflow.ellipsis);
    final subtitle = find.byWidget(row.subtitle!);
    expect(
      find.descendant(of: subtitle, matching: find.byType(PropertySelectChip)),
      findsNWidgets(2),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('articles shelf: relevance filter narrows to matching articles', (
    tester,
  ) async {
    await tester.pumpWidget(shelf());
    await tester.pumpAndSettle();
    if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('kind-menu')));
    }
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('library-kind-Articles')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('library-kind-Articles')));
    await tester.pumpAndSettle();

    // Only Fresh is relevance:high.
    await tester.tap(find.byKey(const Key('list-display')));
    await tester.pumpAndSettle();
    await startFilter(tester, 'Relevance', 'is any of');
    await tapFilterChip(tester, 'High');
    await tapShown(tester, filterDone);
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Fresh'), findsOneWidget);
    expect(find.text('Halfway'), findsNothing);
    expect(find.text('Done'), findsNothing);
  });

  testWidgets(
    'library tasks tab: row tap opens the note; checkbox is the only way '
    'to change status',
    (tester) async {
      final opened = <String>[];
      final statuses = <String>[];
      final task = TaskRef(
        id: 'task-1',
        text: 'Write report',
        notePath: 'notes/task.typ',
        status: 'todo',
        // Due today, so it sits in the expanded Today section; undated tasks
        // are grouped and collapsed in the agenda.
        due: DateTime.now().toIso8601String().substring(0, 10),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LibraryView(
              calendar: const [],
              dayMarks: (daily: <String>{}, refs: <String>{}),
              index: VaultIndex(
                notesByPath: const {},
                backlinksByTarget: const {},
                tasks: [task],
              ),
              progressByPath: const {},
              onOpenPath: opened.add,
              onOpenDay: (_) {},
              onSetTaskStatus: (_, status) async {
                statuses.add(status);
              },
              onSetReadStatus: (_, _) async {},
              onSetRelevance: (_, _) async {},
              onCreateNote: (_) {},
              onCreateEntity: () {},
              onImportMarkdownArticles: () async {},
              onReadPath: (_) {},
              onDeleteArticle: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const Key('kind-menu')));
      }
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('library-kind-Tasks')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('library-kind-Tasks')));
      await tester.pumpAndSettle();

      // Tapping the row body opens the source note, same as TodayPage.
      await tester.tap(find.text('Write report'));
      expect(opened, ['notes/task.typ']);
      expect(statuses, isEmpty);

      // Only the checkbox flips status.
      await tester.tap(find.byTooltip('Task status'));
      await tester.pumpAndSettle();
      expect(statuses, ['done']);
    },
  );

  testWidgets(
    'articles shelf: overflow menu exposes delete and calls onDeleteArticle',
    (tester) async {
      final deleted = <String>[];
      await tester.pumpWidget(
        shelf(onDeleteArticle: (note) async => deleted.add(note.path)),
      );
      await tester.pumpAndSettle();
      if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const Key('kind-menu')));
      }
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('library-kind-Articles')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('library-kind-Articles')));
      await tester.pumpAndSettle();

      // Fresh sorts first (most recently modified); open its overflow menu.
      await tester.tap(find.byIcon(AppIcons.overflow).first);
      await tester.pumpAndSettle();
      expect(find.text('Delete article'), findsOneWidget);

      await tester.tap(find.text('Delete article'));
      await tester.pumpAndSettle();
      expect(deleted, ['articles/Fresh.typ']);
    },
  );
}
