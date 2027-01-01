import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/knowledge_screen.dart';
import 'package:anthorum/retrieval/hybrid_search.dart';
import 'package:anthorum/retrieval/cosine_search.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/search_index.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum/saved_searches.dart';
import 'package:anthorum/widgets/entity_tree.dart';
import 'package:anthorum_ui/ds/ds.dart';
import 'package:anthorum/widgets/task_row.dart';

PkmsProblem _broken(String subject, String target) => PkmsProblem(
  code: 'broken-link',
  severity: PkmsSeverity.warning,
  subject: subject,
  message: 'unresolved link: $target',
);

void main() {
  testWidgets('no matches during a scan says that more may show', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: KnowledgeScreen(
          index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
          search: (_, _, _) async => const [],
          indexing: () => true,
          problems: const [],
          onOpenNote: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Tea');
    await tester.pumpAndSettle();
    expect(find.text('No matches'), findsOneWidget);
    expect(find.textContaining('still being read'), findsOneWidget);
  });

  testWidgets('a vault with nothing in it does not say a search failed', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: KnowledgeScreen(
          index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
          search: (_, _, _) async => const [],
          problems: const [],
          onOpenNote: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Nothing to search yet'), findsOneWidget);
    expect(find.text('No matches'), findsNothing);
  });

  testWidgets('an empty search lists recently opened notes first', (
    tester,
  ) async {
    NoteRef note(String name) => NoteRef(
      id: name,
      path: 'notes/$name.typ',
      title: name,
      kind: 'note',
      outgoingLinks: const [],
    );
    final notes = {
      for (final n in ['Alpha', 'Beta', 'Family tree', 'Zeta'])
        'notes/$n.typ': note(n),
    };
    PkmsSearchResult hit(NoteRef n) => PkmsSearchResult(
      id: n.id,
      path: n.path,
      title: n.title,
      kind: n.kind,
      tags: const [],
      score: 0,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            index: VaultIndex(notesByPath: notes, backlinksByTarget: const {}),
            // The browse list is capped: 'Family tree' is not in it.
            search: (query, _, _) async => [
              for (final n in notes.values)
                if (n.title != 'Family tree' &&
                    n.title.toLowerCase().contains(query.toLowerCase()))
                  hit(n),
            ],
            resolveMissing: (path) =>
                notes[path] == null ? null : hit(notes[path]!),
            recentPaths: const ['notes/Family tree.typ', 'notes/Zeta.typ'],
            problems: const [],
            onOpenNote: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final titles = [
      for (final title in ['Family tree', 'Zeta', 'Alpha', 'Beta'])
        tester.getTopLeft(find.text(title)).dy,
    ];
    expect(titles, orderedEquals([...titles]..sort()));
    expect(find.text('Recent · Page'), findsNWidgets(2));

    // Typing searches as before, without the Recent marks.
    await tester.enterText(find.byType(TextField), 'eta');
    await tester.pumpAndSettle();
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('Zeta'), findsOneWidget);
    expect(find.text('Family tree'), findsNothing);
    expect(find.textContaining('Recent'), findsNothing);
  });

  testWidgets('same-text task results show their journal day or note title', (
    tester,
  ) async {
    final tasks = [
      const TaskRef(
        id: 'day-2',
        notePath: 'daily/2026/11/2026-11-02.typ',
        text: 'IADE',
      ),
      const TaskRef(
        id: 'day-9',
        notePath: 'daily/2026/11/2026-11-09.typ',
        text: 'IADE',
      ),
    ];
    final notes = {
      for (final day in ['2026-11-02', '2026-11-09'])
        'daily/2026/11/$day.typ': NoteRef(
          id: day,
          path: 'daily/2026/11/$day.typ',
          title: day,
          kind: 'daily',
          date: day,
          outgoingLinks: const [],
        ),
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            key: UniqueKey(),
            index: VaultIndex(
              notesByPath: notes,
              backlinksByTarget: const {},
              tasks: tasks,
            ),
            search: (_, _, _) async => [
              for (final task in tasks)
                PkmsSearchResult(
                  id: task.id,
                  path: task.notePath,
                  title: task.text,
                  kind: 'task',
                  tags: const [],
                  score: 0,
                ),
            ],
            problems: const [],
            onOpenNote: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(monthDay(DateTime(2026, 11, 2))), findsOneWidget);
    expect(find.text(monthDay(DateTime(2026, 11, 9))), findsOneWidget);
  });

  testWidgets('same-text tasks in notes show their note titles', (
    tester,
  ) async {
    final tasks = [
      const TaskRef(id: 'a', notePath: 'notes/A.typ', text: 'IADE'),
      const TaskRef(id: 'b', notePath: 'notes/B.typ', text: 'IADE'),
    ];
    final notes = {
      for (final entry in {
        'notes/A.typ': 'Alpha',
        'notes/B.typ': 'Beta',
      }.entries)
        entry.key: NoteRef(
          id: entry.key,
          path: entry.key,
          title: entry.value,
          outgoingLinks: const [],
        ),
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            key: UniqueKey(),
            index: VaultIndex(
              notesByPath: notes,
              backlinksByTarget: const {},
              tasks: tasks,
            ),
            search: (_, _, _) async => [
              for (final task in tasks)
                PkmsSearchResult(
                  id: task.id,
                  path: task.notePath,
                  title: task.text,
                  kind: 'task',
                  tags: const [],
                  score: 0,
                ),
            ],
            problems: const [],
            onOpenNote: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);
  });

  testWidgets('a unique task has no subtitle', (tester) async {
    const task = TaskRef(
      id: 'unique',
      notePath: 'notes/Unique.typ',
      text: 'Unique',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            key: UniqueKey(),
            index: const VaultIndex(
              notesByPath: {},
              backlinksByTarget: {},
              tasks: [task],
            ),
            search: (_, _, _) async => const [
              PkmsSearchResult(
                id: 'unique',
                path: 'notes/Unique.typ',
                title: 'Unique',
                kind: 'task',
                tags: [],
                score: 0,
              ),
            ],
            problems: const [],
            onOpenNote: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Unique'), findsOneWidget);
    expect(tester.widget<TaskRow>(find.byType(TaskRow)).subtitle, isNull);
  });

  for (final vector in [false, true]) {
    testWidgets(
      vector
          ? 'vector search failure keeps the keyword answer'
          : 'keyword search failure keeps query and Retry recovers without reflow',
      (tester) async {
        var fail = false;
        final pending = Completer<List<PkmsSearchResult>>();
        await tester.pumpWidget(
          MaterialApp(
            home: KnowledgeScreen(
              index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
              search: (query, _, _) async {
                if (query.isEmpty) return const [];
                if (fail && !vector) throw StateError('keyword failed');
                return pending.future;
              },
              vectorSearch: vector
                  ? (_) async {
                      if (fail) throw StateError('vector failed');
                      return const <VectorHit>[];
                    }
                  : null,
              problems: const [],
              onOpenNote: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        final before = tester.getRect(find.byType(TextField));
        fail = true;
        await tester.enterText(find.byType(TextField), 'retained query');
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.text('No matches'), findsNothing);
        pending.complete(const []);
        await tester.pumpAndSettle();
        if (vector) {
          // Semantic search is optional: its failure keeps the keyword answer.
          expect(find.text('Search failed. Try again.'), findsNothing);
          expect(find.text('No matches'), findsOneWidget);
          return;
        }
        expect(find.text('Search failed. Try again.'), findsOneWidget);
        expect(tester.getRect(find.byType(TextField)), before);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'retained query',
        );
        fail = false;
        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();
        expect(find.text('Search failed. Try again.'), findsNothing);
        expect(find.text('No matches'), findsOneWidget);
      },
    );
  }

  testWidgets('keyword hits show before the semantic half finishes', (
    tester,
  ) async {
    final vector = Completer<List<VectorHit>>();
    final keyword = Completer<List<PkmsSearchResult>>();
    await tester.pumpWidget(
      MaterialApp(
        home: KnowledgeScreen(
          index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
          initialQuery: 'running',
          search: (_, _, _) => keyword.future,
          vectorSearch: (_) => vector.future,
          problems: const [],
          onOpenNote: (_) {},
        ),
      ),
    );
    await tester.pump();
    // Waiting is visible instead of a blank list.
    expect(find.text('Searching…'), findsOneWidget);
    keyword.complete(const [
      PkmsSearchResult(
        id: 'a',
        path: 'notes/a.typ',
        title: 'Morning run',
        kind: 'note',
        tags: [],
        score: 1,
      ),
    ]);
    await tester.pump();
    expect(find.text('Morning run'), findsOneWidget);
    expect(find.byKey(const ValueKey('search-progress')), findsOneWidget);
    // One bar only: none pinned above the keyboard as well.
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    vector.complete(const []);
    await tester.pumpAndSettle();
    expect(find.text('Morning run'), findsOneWidget);
    expect(find.byKey(const ValueKey('search-progress')), findsNothing);
  });

  testWidgets('a new query keeps the previous results until it answers', (
    tester,
  ) async {
    final second = Completer<List<PkmsSearchResult>>();
    await tester.pumpWidget(
      MaterialApp(
        home: KnowledgeScreen(
          index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
          search: (query, _, _) async => query.isEmpty
              ? const [
                  PkmsSearchResult(
                    id: 'a',
                    path: 'notes/a.typ',
                    title: 'First answer',
                    kind: 'note',
                    tags: [],
                    score: 1,
                  ),
                ]
              : second.future,
          problems: const [],
          onOpenNote: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'next');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('First answer'), findsOneWidget);
    expect(find.byKey(const ValueKey('search-progress')), findsOneWidget);
    second.complete(const []);
    await tester.pumpAndSettle();
    expect(find.text('First answer'), findsNothing);
    expect(find.text('No matches'), findsOneWidget);
  });

  testWidgets('search top bar exposes timestamp capture', (tester) async {
    var captures = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: KnowledgeScreen(
          index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
          search: (_, _, _) async => const [],
          problems: const [],
          onOpenNote: (_) {},
          onCaptureTimestamp: () => captures++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add a line with the time'));
    expect(captures, 1);
  });

  testWidgets('a search is saved under a name only', (tester) async {
    final saved = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: KnowledgeScreen(
          index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
          search: (_, _, _) async => const [],
          problems: const [],
          onOpenNote: (_) {},
          onSaveSearch: (search) async => saved.add(search.name),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField).first, 'plan');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('search-save')));
    await tester.pumpAndSettle();
    final button = find.widgetWithText(FilledButton, 'Save');
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tester.enterText(find.byType(TextField).last, 'Plans');
    await tester.pump();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(saved, ['Plans']);
  });

  testWidgets('search results show human kind labels', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            search: (_, _, _) async => [
              for (final kind in ['note', 'article', 'task', 'custom_kind'])
                PkmsSearchResult(
                  id: kind,
                  path: '$kind.typ',
                  title: 'Result $kind',
                  kind: kind,
                  tags: const [],
                  score: 0,
                ),
            ],
            problems: const [],
            onOpenNote: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in ['Page', 'Article', 'Task', 'Item']) {
      expect(find.text(label), findsOneWidget);
    }
    for (final kind in ['note', 'article', 'task', 'custom_kind']) {
      expect(find.text(kind), findsNothing);
    }
  });

  testWidgets('a row found by alias names the alias', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            search: (_, _, _) async => const [
              PkmsSearchResult(
                id: 'alexandre',
                path: 'people/alexandre.typ',
                title: 'Alexandre Pestana',
                kind: 'person',
                tags: [],
                score: 0,
                matchedIn: SearchMatch.alias,
                matchedAlias: 'Алешандрэ',
              ),
            ],
            problems: const [],
            onOpenNote: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Person · alias “Алешандрэ”'), findsOneWidget);
  });

  testWidgets('same-title search rows show a folder or file name', (
    tester,
  ) async {
    Future<void> showResults(List<PkmsSearchResult> results) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: KnowledgeScreen(
              // A fresh state per list: the screen keeps its results otherwise.
              key: UniqueKey(),
              index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
              search: (_, _, _) async => results,
              problems: const [],
              onOpenNote: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    PkmsSearchResult result(String path, String title) => PkmsSearchResult(
      id: path,
      path: path,
      title: title,
      kind: 'organization',
      tags: const [],
      score: 0,
    );

    await showResults([
      result('notes/IADE.typ', 'IADE'),
      result('projects/IADE.typ', 'IADE'),
    ]);
    expect(find.text('Organization · notes'), findsOneWidget);
    expect(find.text('Organization · projects'), findsOneWidget);

    await showResults([
      result('notes/IADE.typ', 'IADE'),
      result('notes/IADE 2.typ', 'IADE'),
    ]);
    expect(find.text('Organization · IADE.typ'), findsOneWidget);
    expect(find.text('Organization · IADE 2.typ'), findsOneWidget);

    await showResults([result('notes/Unique.typ', 'Unique')]);
    expect(find.text('Organization'), findsOneWidget);
  });

  testWidgets('a row found in the text says how often', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            search: (_, _, _) async => const [
              PkmsSearchResult(
                id: 'article',
                path: 'articles/example.typ',
                title: 'Example article',
                kind: 'article',
                tags: [],
                score: 0,
                matchedIn: SearchMatch.text,
                textHits: 3,
              ),
            ],
            problems: const [],
            onOpenNote: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Article · text, 3 hits'), findsOneWidget);
  });

  for (final (from, matchedIn) in [
    ('index', SearchMatch.text),
    // The device's database doesn't say where it found the word.
    ('database', null),
  ]) {
    testWidgets(
      'a text match shows the line it found, a daily its date ($from)',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: KnowledgeScreen(
                initialQuery: 'weimar',
                index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
                search: (_, _, _) async => [
                  PkmsSearchResult(
                    id: 'day',
                    path: 'daily/2026/12/2026-12-14.typ',
                    title: '2026-12-14',
                    kind: 'daily',
                    tags: const [],
                    score: 0,
                    matchedIn: matchedIn,
                    textHits: matchedIn == null ? 0 : 1,
                  ),
                ],
                readSource: (_) async =>
                    '#import "/_system/tylog.typ" as tylog\n- Bauhaus began in Weimar\n',
                problems: const [],
                onOpenNote: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('“Bauhaus began in Weimar”'),
          findsOneWidget,
        );
        expect(find.textContaining('December 14'), findsOneWidget);
        expect(find.textContaining('text, 1 hit'), findsNothing);
      },
    );
  }

  testWidgets('a title match shows the kind alone', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            search: (_, _, _) async => const [
              PkmsSearchResult(
                id: 'title-match',
                path: 'articles/title-match.typ',
                title: 'Title match',
                kind: 'article',
                tags: [],
                score: 0,
                matchedIn: SearchMatch.title,
              ),
            ],
            problems: const [],
            onOpenNote: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Article'), findsOneWidget);
  });

  // Shapes taken from the real migrated vault: 2687 broken links over 1350
  // targets, of which 98 still carry escaped brackets and ~150 are really an
  // existing tag under a different casing.
  group('unresolvedLinkTargets', () {
    test('groups by target, most referenced first', () {
      final targets = unresolvedLinkTargets([
        _broken('daily/2022/04/2022-04-01.typ', 'Илья Бирман'),
        _broken('daily/2022/04/2022-04-02.typ', 'Илья Бирман'),
        _broken('notes/trip.typ', 'Дубай'),
      ], const {});

      expect(targets.map((t) => t.target), ['Илья Бирман', 'Дубай']);
      expect(targets.first.count, 2);
      expect(targets.first.referrers, hasLength(2));
    });

    test('a target that is already a tag is folded out, not offered', () {
      // The index stores tags folded, so a raw comparison would miss both of
      // these — `Tutorial` is the single most referenced target in the vault.
      final targets = unresolvedLinkTargets(
        [
          _broken('notes/a.typ', 'Tutorial'),
          _broken('notes/b.typ', 'quick capture'),
          _broken('notes/c.typ', 'Дубай'),
        ],
        const {'tutorial', 'quick-capture'},
      );

      expect(targets.map((t) => t.target), ['Дубай']);
    });

    test('escaped-bracket import artefacts are dropped', () {
      final targets = unresolvedLinkTargets([
        _broken('articles/x.typ', r'\[\[80.lv\]\]'),
        _broken('notes/c.typ', 'Дубай'),
      ], const {});

      expect(targets.map((t) => t.target), ['Дубай']);
    });

    test('other problem codes are ignored', () {
      final targets = unresolvedLinkTargets([
        const PkmsProblem(
          code: 'ambiguous-link',
          severity: PkmsSeverity.warning,
          subject: 'notes/a.typ',
          message: 'ambiguous link: Дубай',
        ),
      ], const {});

      expect(targets, isEmpty);
    });
  });

  test('person-shaped targets default to the person kind', () {
    expect(defaultKindForTarget('Илья Бирман'), 'person');
    expect(defaultKindForTarget('Grant Abbitt'), 'person');
    // One word, or a lowercase second word, is not a name.
    expect(defaultKindForTarget('Дубай'), 'note');
    expect(defaultKindForTarget('quick capture'), 'note');
  });

  testWidgets('a problem names its page by title, not by path', (tester) async {
    PkmsProblem problem(int n) => PkmsProblem(
      code: 'broken-link',
      severity: PkmsSeverity.warning,
      subject: 'notes/$n.typ',
      message: 'A link leads nowhere.',
    );
    for (final count in [1, 6]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: KnowledgeScreen(
              key: ValueKey(count),
              index: VaultIndex(
                notesByPath: {
                  for (var n = 0; n < 6; n++)
                    'notes/$n.typ': NoteRef(
                      id: '$n',
                      path: 'notes/$n.typ',
                      title: 'Garden $n',
                      outgoingLinks: const [],
                    ),
                },
                backlinksByTarget: const {},
              ),
              initialView: KnowledgeView.problems,
              search: (_, _, _) async => const [],
              resolveMissing: (_) => null,
              problems: [for (var n = 0; n < count; n++) problem(n)],
              onOpenNote: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Garden 0'), findsOneWidget);
      expect(find.textContaining('.typ'), findsNothing);
    }
  });

  testWidgets('a page read as plain text offers Try again', (tester) async {
    const problem = PkmsProblem(
      code: 'metadata-query-skipped',
      severity: PkmsSeverity.warning,
      subject: 'notes/a.typ',
      message: 'This page is read as plain text now.',
    );
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final asked = <PkmsProblem>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            index: VaultIndex(
              notesByPath: const {},
              backlinksByTarget: const {},
            ),
            initialView: KnowledgeView.problems,
            search: (_, _, _) async => const [],
            resolveMissing: (_) => null,
            problems: const [problem],
            onFixProblems: (problems) async {
              asked.addAll(problems);
              return const [];
            },
            onOpenNote: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The button stays near its words on a wide window.
    expect(
      tester.getSize(find.widgetWithText(ListTile, problem.message)).width,
      lessThanOrEqualTo(kListMaxWidth),
    );

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(asked, [problem]);
    expect(find.text(problem.message), findsNothing);
  });

  testWidgets('cited PDF result opens with its exact source range', (
    tester,
  ) async {
    ChunkCitation? opened;
    const citation = ChunkCitation(
      chunkId: 'version:4:9',
      sourceId: 'source',
      sourceKind: 'pdf',
      sourceLocator: 'papers/example.pdf',
      sourceTitle: 'Example paper',
      sourceVersionId: 'version',
      startOffset: 4,
      endOffset: 9,
      content: 'proof',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            initialQuery: 'proof',
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            search: (_, _, _) async => const [],
            citedSearch: (_) async => const [citation],
            problems: const [],
            onOpenNote: (_) {},
            onOpenSearchCitation: (value, _) async => opened = value,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Example paper'), findsOneWidget);
    expect(find.text('No matches'), findsNothing);
    await tester.tap(find.text('Example paper'));
    expect(opened, same(citation));
  });

  testWidgets('a passage from the top of a page shows no code', (tester) async {
    const citation = ChunkCitation(
      chunkId: 'c1',
      sourceId: 'note:notes/garden.typ',
      sourceKind: 'note',
      sourceLocator: 'notes/garden.typ',
      sourceTitle: 'Garden',
      sourceVersionId: 'v',
      startOffset: 0,
      endOffset: 800,
      content:
          '#show: tylog.note.with(\n  id: "garden",\n  title: "Garden",\n)\n'
          'Compost and seedlings',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            initialQuery: 'soil',
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            search: (_, _, _) async => const [],
            citedSearch: (_) async => const [citation],
            problems: const [],
            onOpenNote: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Compost and seedlings'), findsOneWidget);
    expect(find.textContaining('tylog.note'), findsNothing);
  });

  testWidgets('keyword note hits are listed above cited passages', (
    tester,
  ) async {
    const citation = ChunkCitation(
      chunkId: 'c1',
      sourceId: 'note:articles/a.typ',
      sourceKind: 'note',
      sourceLocator: 'articles/a.typ',
      sourceTitle: 'Some article passage',
      sourceVersionId: 'v',
      startOffset: 0,
      endOffset: 800,
      content: 'text',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            search: (_, _, _) async => const [
              PkmsSearchResult(
                id: 'run',
                path: 'notes/Пробежка.typ',
                title: 'Пробежка',
                kind: 'note',
                tags: [],
                score: 1,
              ),
            ],
            citedSearch: (_) async => const [citation],
            problems: const [],
            onOpenNote: (_) {},
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField).first, 'пробежка');
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(
      tester.getTopLeft(find.text('Пробежка')).dy,
      lessThan(tester.getTopLeft(find.text('Some article passage')).dy),
    );
  });

  for (final width in [400.0, 1100.0]) {
    testWidgets('cited note opens its source at width $width', (tester) async {
      String? openedPath;
      const citation = ChunkCitation(
        chunkId: 'note-chunk',
        sourceId: 'note:articles/source.typ',
        sourceKind: 'note',
        sourceLocator: 'articles/truncated.typ',
        sourceTitle: 'Source article',
        sourceVersionId: 'version',
        startOffset: 0,
        endOffset: 10,
        content: 'article',
      );
      await tester.binding.setSurfaceSize(Size(width, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: KnowledgeScreen(
              initialQuery: 'proof',
              index: const VaultIndex(
                notesByPath: {
                  'articles/source.typ': NoteRef(
                    id: 'source',
                    path: 'articles/source.typ',
                    title: 'Source article',
                    outgoingLinks: [],
                  ),
                },
                backlinksByTarget: {},
              ),
              search: (_, _, _) async => const [],
              citedSearch: (_) async => const [citation],
              problems: const [],
              onOpenNote: (path) => openedPath = path,
              onOpenSearchCitation: (value, _) async {
                openedPath = resolveCitationPath(
                  sourceId: value.sourceId,
                  sourceLocator: value.sourceLocator,
                  sourceTitle: value.sourceTitle,
                  locatorsById: const {},
                  titlesByPath: const {'articles/source.typ': 'Source article'},
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Source article'));
      await tester.pump();
      expect(openedPath, 'articles/source.typ');
    });
  }

  testWidgets('shows a vector-only note resolved by path', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            initialQuery: 'vector',
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            search: (_, _, _) async => const [],
            vectorSearch: (_) async => const [
              VectorHit(id: 'notes/vector.typ', score: 1),
            ],
            resolveMissing: (id) => PkmsSearchResult(
              id: id,
              path: id,
              title: 'Vector note',
              kind: 'note',
              tags: const [],
              score: 0,
            ),
            problems: const [],
            onOpenNote: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Vector note'), findsOneWidget);
    expect(find.text('Page'), findsOneWidget);
    expect(find.text('note'), findsNothing);
  });

  testWidgets('search uses the shared page header without search actions', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: KnowledgeScreen(
          index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
          search: (_, _, _) async => const [],
          problems: const [],
          onOpenNote: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PageHeader), findsOneWidget);
    // Search is a main place: its own title over the Library kinds.
    expect(find.text('Search'), findsOneWidget);
    expect(find.byKey(const Key('kind-menu')), findsOneWidget);
    expect(find.byKey(const ValueKey('page-header-search')), findsNothing);
    expect(find.byKey(const ValueKey('page-header-more')), findsNothing);
  });

  testWidgets('tag suggestions use library filter chips and still select', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: KnowledgeScreen(
          index: const VaultIndex(
            notesByPath: {
              'notes/Alpha.typ': NoteRef(
                id: 'alpha',
                path: 'notes/Alpha.typ',
                title: 'Alpha',
                tags: ['reading'],
                outgoingLinks: [],
              ),
            },
            backlinksByTarget: {},
          ),
          search: (_, _, _) async => const [],
          problems: const [],
          onOpenNote: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'read');
    await tester.pumpAndSettle(const Duration(seconds: 1));

    // The shelves are the Library kind menu now; the chips hold the one tag
    // suggestion only.
    final suggestions = find.byType(LibraryFilterChip);
    expect(suggestions, findsOneWidget);
    expect(
      find.byType(ChoiceChip),
      findsNWidgets(suggestions.evaluate().length),
    );
    await tester.tap(find.text('#reading').first);
    await tester.pumpAndSettle();
    expect(find.byType(InputChip), findsOneWidget);
    expect(find.text('#reading'), findsOneWidget);
  });

  testWidgets('search results are flat app tiles separated by hairlines', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: KnowledgeScreen(
          index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
          search: (_, _, _) async => const [
            PkmsSearchResult(
              id: 'one',
              path: 'notes/One.typ',
              title: 'One',
              kind: 'note',
              tags: [],
              score: 0,
            ),
            PkmsSearchResult(
              id: 'two',
              path: 'notes/Two.typ',
              title: 'Two',
              kind: 'note',
              tags: [],
              score: 0,
            ),
          ],
          problems: const [],
          onOpenNote: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final tiles = tester.widgetList<AppTile>(find.byType(AppTile)).toList();
    expect(tiles.map((tile) => tile.title), ['One', 'Two']);
    expect(tiles.every((tile) => tile.flat), isTrue);
    expect(
      find.descendant(
        of: find.byType(ListView).first,
        matching: find.byType(Divider),
      ),
      findsNWidgets(tiles.length - 1),
    );
  });

  testWidgets(
    'Save and List/Tree sit on the kind row, saved searches under it',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: KnowledgeScreen(
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            search: (_, _, _) async => const [],
            problems: const [],
            onOpenNote: (_) {},
            savedSearches: const [SavedSearch(name: 'Unread', query: 'x')],
            onSaveSearch: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'orlov');
      await tester.pumpAndSettle(const Duration(seconds: 1));

      final save = find.byTooltip('Save search');
      final preset = find.widgetWithText(InputChip, 'Unread');
      final toggle = find.byType(EntityTreeToggle);
      final field = find.byType(TextField).first;
      expect(save, findsOneWidget);
      double mid(Finder f) => tester.getCenter(f).dy;
      final menu = find.byKey(const Key('kind-menu'));
      expect(mid(save), moreOrLessEquals(mid(menu), epsilon: kSpace8));
      expect(mid(toggle), moreOrLessEquals(mid(menu), epsilon: kSpace8));
      final fieldBottom = tester.getBottomLeft(field).dy;
      expect(
        tester.getTopLeft(preset).dy - fieldBottom,
        lessThan(kSpace16 * 2),
      );
    },
  );

  testWidgets('an empty tab says where the hits are and shows them (J-004)', (
    tester,
  ) async {
    PkmsSearchResult hit(String id, String kind) => PkmsSearchResult(
      id: id,
      path: 'notes/$id.typ',
      title: id,
      kind: kind,
      tags: const [],
      score: 0,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: KnowledgeScreen(
          index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
          search: (_, _, _) async => [
            hit('Winter paper', 'article'),
            hit('Winter task', 'task'),
            hit('Winter task 2', 'task'),
          ],
          problems: const [],
          onOpenNote: (_) {},
          initialKind: 'Pages',
          initialQuery: 'winter',
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('No matches in Pages'), findsOneWidget);
    expect(find.text('1 in Articles · 2 in Tasks'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search-elsewhere')));
    await tester.pumpAndSettle();
    expect(find.text('Winter paper'), findsOneWidget);
    expect(find.text('Winter task'), findsOneWidget);
    expect(find.byKey(const ValueKey('search-elsewhere')), findsNothing);
  });

  testWidgets(
    'Library kinds filter one answer and open on the tab Search came from',
    (tester) async {
      PkmsSearchResult hit(String id, String kind) => PkmsSearchResult(
        id: id,
        path: 'notes/$id.typ',
        title: id,
        kind: kind,
        tags: const [],
        score: 0,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: KnowledgeScreen(
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            search: (_, _, _) async => [
              hit('Plain page', 'note'),
              hit('Paper one', 'article'),
            ],
            problems: const [],
            onOpenNote: (_) {},
            initialKind: 'Articles',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Paper one'), findsOneWidget);
      expect(find.text('Plain page'), findsNothing);
      await tester.tap(find.byKey(const Key('kind-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('search-kind-All')));
      await tester.pumpAndSettle();
      expect(find.text('Paper one'), findsOneWidget);
      expect(find.text('Plain page'), findsOneWidget);
      await tester.tap(find.byKey(const Key('kind-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('search-kind-Pages')));
      await tester.pumpAndSettle();
      expect(find.text('Paper one'), findsNothing);
      expect(find.text('Plain page'), findsOneWidget);
    },
  );

  testWidgets('with no chips the List/Tree toggle sits on the kind row', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: KnowledgeScreen(
          index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
          search: (_, _, _) async => const [],
          problems: const [],
          onOpenNote: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search-controls')), findsNothing);
    final menu = tester.getRect(find.byKey(const Key('kind-menu')));
    final toggle = tester.getRect(find.byType(EntityTreeToggle));
    expect(toggle.center.dy, closeTo(menu.center.dy, kSpace16));
  });

  testWidgets('List/Tree is one button that steps through the views', (
    tester,
  ) async {
    final saved = <Object?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: KnowledgeScreen(
          index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
          search: (_, _, _) async => const [],
          problems: const [],
          onOpenNote: (_) {},
          onShelfPrefsChanged: (prefs) => saved.add(prefs['knowledge.view']),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final toggle = find.byType(EntityTreeToggle);
    expect(tester.getSize(toggle).width, 48);
    expect(find.byTooltip('List view, switch to Tree'), findsOneWidget);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Tree view, switch to List'), findsOneWidget);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.byTooltip('List view, switch to Tree'), findsOneWidget);
    expect(saved, ['tree', 'list']);
  });
}
