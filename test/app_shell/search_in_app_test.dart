import 'dart:async';
// ignore_for_file: depend_on_referenced_packages

import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/audio_note_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/knowledge_screen.dart';
import 'package:anthorum/main.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/retrieval/cosine_search.dart';
import 'package:anthorum/saved_searches.dart';
import 'package:anthorum_core/search_index.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum/vault.dart';
import '../support/main_places.dart';
import '../support/memory_vault.dart';
import '../support/notifications.dart';
import 'support/home.dart';

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  for (final (kind, label) in [
    ('audio', 'Audio'),
    ('screenshot', 'Screenshot'),
  ]) {
    testWidgets('Search labels $kind from its note header', (tester) async {
      final storage = MemoryVault();
      const path = 'notes/Audio 20261101-143844.typ';
      final source =
          '#show: tylog.note.with(id: "song", '
          'title: "Luna Prado — delincuente", kind: "$kind")\n';
      await storage.writeText(path, source);
      final index = VaultIndex(
        notesByPath: {path: scanNote(path, source)},
        backlinksByTarget: const {},
      );
      final search = await PkmsSearchIndex.buildStorage(storage, index);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: _knowledgeScreen(
              search: (_, _, _) async => search.search('delincuente'),
            ),
          ),
        ),
      );
      await tester.pump();
      final row = find.ancestor(
        of: find.text('Luna Prado — delincuente'),
        matching: find.byType(ListTile),
      );
      expect(
        find.descendant(of: row, matching: find.text(label)),
        findsOneWidget,
      );
      expect(find.text('Entity'), findsNothing);
    });
  }

  for (final fromSearch in [true, false]) {
    testWidgets('audio opens its screen; fromSearch=$fromSearch', (
      tester,
    ) async {
      final storage = _AudioNavigationStorage();
      const path = 'notes/Audio 20261101-143844.typ';
      const title = 'Luna Prado — delincuente';
      const source =
          '#show: tylog.note.with(id: "song", title: "$title", kind: "audio")\n'
          '#tylog.attachment("/assets/song.m4a", kind: "audio")[Song]\n'
          '== Summary en\n- 00:00 Summary\n'
          '== Scenes en\n- 00:01 Scene\n'
          '== References en\n- 00:02 Reference\n'
          '== Transcript\n- 00:03 delincuente\n';
      const current = '#tylog.ref-note("song")[$title]\n';
      await storage.writeText(path, source);
      await storage.writeText('notes/current.typ', current);
      // Links must route by the loaded header even when the index is stale.
      final index = VaultIndex(
        notesByPath: {
          path: scanNote(
            path,
            fromSearch
                ? source
                : source.replaceFirst('kind: "audio"', 'kind: "note"'),
          ),
          'notes/current.typ': scanNote('notes/current.typ', current),
        },
        backlinksByTarget: const {},
      );
      await tester.pumpWidget(
        const MaterialApp(home: HomeScreen(startup: emptyStartup)),
      );
      await tester.pumpAndSettle();
      final dynamic home = tester.state(find.byType(HomeScreen));
      home.workspace.vault = Vault.withStorage(storage);
      home.workspace.index = index;
      home.workspace.linkResolver = LinkResolver(index.notes);
      home.workspace.searchIndex = await PkmsSearchIndex.buildStorage(
        storage,
        index,
      );
      home.workspace.searchReady = true;
      home.workspace.replaceNote('notes/current.typ', current);
      home.sourceController.text = current;
      home.richController.loadSource(current);
      home.mode = 'normal';
      home.primaryDestination = 0;
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      if (fromSearch) {
        await tester.tap(mainPlace('Search'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(
            TextField,
            'Search pages, tasks, and attachments',
          ),
          'delincuente',
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text(title).last);
      await tester.pumpAndSettle();
      expect(find.byType(AudioNoteScreen), findsOneWidget);
      expect(find.text('Comments'), findsOneWidget);
      expect(find.text('Text'), findsOneWidget);
      expect(find.text('Properties'), findsOneWidget);
      expect(find.byType(KnowledgeScreen), findsNothing);
      await tester.tap(find.text('Text'));
      await tester.pumpAndSettle();
      expect(find.byType(AudioNoteScreen), findsOneWidget);
      expect(home.workspace.note, 'notes/current.typ');
      Navigator.of(tester.element(find.byType(AudioNoteScreen))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(AudioNoteScreen), findsNothing);
      expect(find.byType(KnowledgeScreen), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('cold Search keeps the workspace index absent', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(MemoryVault());
    home.workspace.index = null;
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeScreen), findsOneWidget);
    expect(home.workspace.index, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('cold Search observes the index published while open', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(MemoryVault());
    home.workspace.index = null;
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'coldtag');
    await tester.pump(const Duration(milliseconds: 400));
    final live = VaultIndex(
      notesByPath: {
        'notes/live.typ': const NoteRef(
          id: 'live',
          path: 'notes/live.typ',
          title: 'Live',
          outgoingLinks: [],
          tags: ['coldtag'],
        ),
      },
      backlinksByTarget: {},
    );
    home.workspace.index = live;
    home.workspace.notifyListeners();
    await tester.pump();
    expect(
      tester.widget<KnowledgeScreen>(find.byType(KnowledgeScreen)).index,
      same(live),
    );
    expect(find.text('#coldtag'), findsOneWidget);
    final route = tester.widget<KnowledgeScreen>(find.byType(KnowledgeScreen));
    expect(route.resolveMissing!('notes/live.typ')!.title, 'Live');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Search semantic callbacks remain available before async init', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(MemoryVault());
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    final route = tester.widget<KnowledgeScreen>(find.byType(KnowledgeScreen));
    expect(route.vectorSearch, isNotNull);
    expect(route.citedSearch, isNotNull);
    expect(await route.vectorSearch!('query'), isEmpty);
    expect(await route.citedSearch!('query'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  for (final cold in [false, true]) {
    testWidgets('Search opens during a gated rebuild; cold=$cold', (
      tester,
    ) async {
      final storage = GatedScanStorage();
      final vault = Vault.withStorage(storage);
      await storage.writeText('notes/current.typ', '= Existing result');
      await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
      await tester.pumpAndSettle();
      final dynamic home = tester.state(find.byType(HomeScreen));
      final dynamic controller = home.workspace;
      controller.vault = vault;
      controller.replaceNote('notes/current.typ', '= Existing result');
      final partial = VaultIndex(
        notesByPath: {
          'notes/current.typ': scanNote(
            'notes/current.typ',
            '= Existing result',
          ),
        },
        backlinksByTarget: {},
      );
      controller.index = cold ? null : partial;
      controller.searchIndex = await PkmsSearchIndex.buildStorage(
        storage,
        partial,
      );
      controller.searchReady = true;
      final release = Completer<void>();
      storage.listGate = release.future;
      storage.gateNextList = true;
      final Future<void> rebuild = controller.rebuildIndex();
      await tester.pump();
      expect(controller.rebuilding, isTrue);
      await tester.tap(mainPlace('Search'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Search pages, tasks, and attachments'), findsOneWidget);
      // The result tile (titled by file name until the rebuild lands).
      expect(
        find.descendant(
          of: find.byType(KnowledgeScreen),
          matching: find.text('current'),
        ),
        findsOneWidget,
      );
      expect(controller.rebuilding, isTrue);
      release.complete();
      await tester.pumpAndSettle();
      await rebuild;
      if (cold) {
        expect(controller.status, 'Index rebuilt');
        expect(controller.validation, isNotNull);
        expect(controller.validation.summary(), contains('warnings=1'));
      }
      expect(
        controller.index.notesByPath.containsKey('notes/current.typ'),
        isTrue,
      );
    });
  }

  testWidgets('knowledge screen exposes all PKMS work areas', (tester) async {
    await tester.pumpWidget(MaterialApp(home: _knowledgeScreen()));

    expect(find.text('Search pages, tasks, and attachments'), findsOneWidget);
    // Problems opens from More now; Search has no section menu.
    expect(find.byTooltip('Knowledge sections'), findsNothing);
    await tester.tap(find.byKey(const Key('kind-menu')));
    await tester.pumpAndSettle();
    for (final shelf in ['All', 'Pages', 'Articles', 'Screenshots', 'Tasks']) {
      expect(find.byKey(ValueKey('search-kind-$shelf')), findsOneWidget);
    }
  });

  testWidgets('knowledge search fits a phone-width screen', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(home: _knowledgeScreen()));

    // One kind menu, starting on All.
    expect(find.byKey(const Key('kind-menu')), findsOneWidget);
    expect(find.text('Search pages, tasks, and attachments'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('knowledge screen can open directly on Problems', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: _knowledgeScreen(initialView: KnowledgeView.problems)),
    );

    expect(find.text('No vault problems'), findsOneWidget);
    expect(find.text('Search pages, tasks, and attachments'), findsNothing);
  });

  testWidgets('a problem of the whole vault offers no page to open', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: _knowledgeScreen(
          initialView: KnowledgeView.problems,
          problems: const [
            PkmsProblem(
              code: 'typst-engine-unavailable',
              severity: PkmsSeverity.error,
              subject: '_system',
              message: 'Typst did not start.',
            ),
          ],
        ),
      ),
    );

    expect(find.textContaining('_system'), findsNothing);
    final row = find.widgetWithText(ListTile, 'Typst did not start.');
    expect(tester.widget<ListTile>(row).onTap, isNull);
  });

  testWidgets('knowledge problems show details and open the affected note', (
    tester,
  ) async {
    String? opened;
    const conflict = PkmsProblem(
      code: 'sync-conflict',
      severity: PkmsSeverity.error,
      subject: 'daily/2026/07/today.typ.remote-conflict-1',
      message: 'Both copies changed.',
      detail: 'Raw compiler output',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: _knowledgeScreen(
          initialView: KnowledgeView.problems,
          problems: const [conflict],
          onOpenNote: (path) => opened = path,
        ),
      ),
    );
    expect(find.text('Both copies changed.'), findsOneWidget);
    expect(find.text('Raw compiler output'), findsNothing);
    await tester.tap(find.text('Technical details'));
    await tester.pumpAndSettle();
    expect(find.text('Raw compiler output'), findsOneWidget);
    final icon = tester.widget<Icon>(find.byIcon(Icons.error_outline));
    expect(
      icon.color,
      Theme.of(tester.element(find.byType(KnowledgeScreen))).colorScheme.error,
    );

    await tester.tap(find.widgetWithText(ListTile, 'Both copies changed.'));
    await tester.pumpAndSettle();
    expect(opened, conflict.subject);
  });

  testWidgets('knowledge problems groups a large same-code flood', (
    tester,
  ) async {
    final flood = [
      for (var i = 0; i < 8; i++)
        PkmsProblem(
          code: 'metadata-fallback',
          severity: PkmsSeverity.warning,
          subject: 'notes/note-$i.typ',
          message: 'Typst metadata was unavailable; using legacy parsing.',
        ),
    ];
    const smallGroup = [
      PkmsProblem(
        code: 'metadata-query-failed',
        severity: PkmsSeverity.warning,
        subject: 'notes/broken-a.typ',
        message: "A page's formatting couldn't be read.",
        detail: 'Typst metadata query failed: boom',
      ),
      PkmsProblem(
        code: 'metadata-query-failed',
        severity: PkmsSeverity.warning,
        subject: 'notes/broken-b.typ',
        message: "A page's formatting couldn't be read.",
        detail: 'Typst metadata query failed: boom',
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: _knowledgeScreen(
          initialView: KnowledgeView.problems,
          problems: [...flood, ...smallGroup],
        ),
      ),
    );

    // Collapsed: one summary tile for the 8-strong flood; the 2-item group
    // still renders its rows directly, same as before grouping existed.
    expect(
      find.text('Typst metadata was unavailable; using legacy parsing.'),
      findsOneWidget,
    );
    expect(find.textContaining('8 pages · notes/note-0.typ'), findsOneWidget);
    expect(find.text('notes/broken-a.typ'), findsOneWidget);
    expect(find.text('notes/broken-b.typ'), findsOneWidget);
    expect(find.text('notes/note-0.typ'), findsNothing);

    await tester.tap(find.textContaining('8 pages · notes/note-0.typ'));
    await tester.pumpAndSettle();

    expect(find.text('notes/note-0.typ'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('notes/note-7.typ'),
      100,
      scrollable: find.byType(Scrollable),
    );
    expect(find.text('notes/note-7.typ'), findsOneWidget);
  });

  testWidgets('problems show a Fix button only for fixable codes', (
    tester,
  ) async {
    final fixed = <List<PkmsProblem>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: _knowledgeScreen(
          initialView: KnowledgeView.problems,
          problems: const [
            PkmsProblem(
              code: 'metadata-fallback',
              severity: PkmsSeverity.warning,
              subject: 'notes/legacy.typ',
              message: 'Typst metadata was unavailable; using legacy parsing.',
            ),
            PkmsProblem(
              code: 'unverified-note-metadata',
              severity: PkmsSeverity.info,
              subject: 'notes/fallback.typ',
              message: 'The details of this page could not be checked.',
            ),
          ],
          onFixProblems: (list) async {
            fixed.add(list);
            return const []; // pretend everything got resolved
          },
        ),
      ),
    );

    // Fixable code gets a Convert button; the info-only one does not.
    expect(find.widgetWithText(TextButton, 'Convert'), findsOneWidget);
    expect(find.byType(TextButton), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Convert'));
    await tester.pumpAndSettle();

    expect(fixed, hasLength(1));
    expect(fixed.single.single.subject, 'notes/legacy.typ');
    // The list redrew from the callback's result (empty → "No vault problems").
    expect(find.text('No vault problems'), findsOneWidget);
  });

  testWidgets('an ambiguous link offers Pick for that one row (GF.6)', (
    tester,
  ) async {
    final fixed = <List<PkmsProblem>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: _knowledgeScreen(
          initialView: KnowledgeView.problems,
          problems: const [
            PkmsProblem(
              code: 'ambiguous-link',
              severity: PkmsSeverity.warning,
              subject: 'notes/day.typ',
              message: 'ambiguous link: Lab',
            ),
          ],
          onFixProblems: (list) async {
            fixed.add(list);
            return null;
          },
        ),
      ),
    );
    await tester.tap(find.widgetWithText(TextButton, 'Pick'));
    await tester.pumpAndSettle();
    expect(fixed.single.single.message, 'ambiguous link: Lab');
  });

  testWidgets(
    'KnowledgeScreen shows saved searches and invokes callback with status',
    (tester) async {
      final invokedQueries = <(String query, String? tag, String? status)>[];
      final searches = [
        SavedSearch(name: 'To-do', query: '', status: 'todo'),
        SavedSearch(name: 'Tagged', query: 'flutter', tag: 'dart'),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: _knowledgeScreen(
              savedSearches: searches,
              search: (query, tag, status) async {
                invokedQueries.add((query, tag, status));
                return const [];
              },
            ),
          ),
        ),
      );

      // Verify both saved search chips are rendered
      expect(find.text('To-do'), findsOneWidget);
      expect(find.text('Tagged'), findsOneWidget);

      // Tap the "To-do" preset
      await tester.tap(find.text('To-do'));
      await tester.pumpAndSettle();

      // Verify the search was invoked with the preset's status and empty query
      expect(invokedQueries.last, ('', null, 'todo'));

      // Tap the "Tagged" preset
      await tester.tap(find.text('Tagged'));
      await tester.pumpAndSettle();

      // Verify the search was invoked with the preset's query and tag
      expect(invokedQueries.last, ('flutter', 'dart', null));
    },
  );

  testWidgets('KnowledgeScreen refreshes when search becomes ready', (
    tester,
  ) async {
    final state = _SearchStateProbe();
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: _knowledgeScreen(
            searchState: state,
            searchReady: () => state.ready,
            searchRevision: () => state.revision,
            search: (_, _, _) async {
              calls++;
              return const [
                PkmsSearchResult(
                  id: 'ready',
                  path: 'notes/ready.typ',
                  title: 'Ready result',
                  kind: 'note',
                  tags: [],
                  score: 1,
                ),
              ];
            },
          ),
        ),
      ),
    );
    expect(find.text('Indexing search…'), findsOneWidget);
    expect(find.textContaining('slow to draw'), findsOneWidget);
    expect(calls, 0);
    state.publish(ready: true, revision: 1);
    await tester.pump();
    await tester.pump();
    expect(find.text('Ready result'), findsOneWidget);
    expect(find.textContaining('slow to draw'), findsNothing);
    expect(calls, 1);
  });

  testWidgets('KnowledgeScreen distinguishes an empty search result', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: _knowledgeScreen(search: (_, _, _) async => const []),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'zebra');
    await tester.pumpAndSettle();
    expect(find.text('No matches'), findsOneWidget);
    expect(find.text('Indexing search…'), findsNothing);
  });

  testWidgets('KnowledgeScreen opens a retrieved note', (tester) async {
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: _knowledgeScreen(
            search: (_, _, _) async => const [
              PkmsSearchResult(
                id: 'paper',
                path: 'articles/paper.typ',
                title: 'Paper',
                kind: 'article',
                tags: ['research'],
                score: 1,
              ),
            ],
            onOpenNote: (path) => opened = path,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Paper'), findsOneWidget);
    await tester.tap(find.text('Paper'));
    await tester.pumpAndSettle();
    expect(opened, 'articles/paper.typ');
  });

  testWidgets('KnowledgeScreen applies optional hybrid result ordering', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: _knowledgeScreen(
            search: (_, _, _) async => const [
              PkmsSearchResult(
                id: 'a',
                path: 'notes/a.typ',
                title: 'A',
                kind: 'note',
                tags: [],
                score: 1,
              ),
              PkmsSearchResult(
                id: 'b',
                path: 'notes/b.typ',
                title: 'B',
                kind: 'note',
                tags: [],
                score: 1,
              ),
            ],
            initialQuery: 'hybrid',
            vectorSearch: (_) async => const [VectorHit(id: 'b', score: 0.9)],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final titles = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data)
        .whereType<String>()
        .toList();
    expect(titles.indexOf('B'), lessThan(titles.indexOf('A')));
  });

  testWidgets('KnowledgeScreen drops delayed results from an older query', (
    tester,
  ) async {
    final oldResult = Completer<List<PkmsSearchResult>>();
    final newResult = Completer<List<PkmsSearchResult>>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: _knowledgeScreen(
            search: (query, _, _) {
              if (query == 'old') return oldResult.future;
              if (query == 'new') return newResult.future;
              return Future.value(const <PkmsSearchResult>[]);
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'old');
    await tester.pump(const Duration(milliseconds: 260));
    await tester.enterText(find.byType(TextField), 'new');
    await tester.pump(const Duration(milliseconds: 260));
    newResult.complete(const [
      PkmsSearchResult(
        id: 'new',
        path: 'notes/new.typ',
        title: 'New result',
        kind: 'note',
        tags: [],
        score: 1,
      ),
    ]);
    await tester.pump();
    oldResult.complete(const [
      PkmsSearchResult(
        id: 'old',
        path: 'notes/old.typ',
        title: 'Old result',
        kind: 'note',
        tags: [],
        score: 1,
      ),
    ]);
    await tester.pump();
    expect(find.text('New result'), findsOneWidget);
    expect(find.text('Old result'), findsNothing);
  });

  testWidgets('KnowledgeScreen resamples a replacement search state', (
    tester,
  ) async {
    final oldState = _SearchStateProbe();
    final newState = _SearchStateProbe()
      ..ready = true
      ..revision = 1;
    Widget screen(_SearchStateProbe state) => Scaffold(
      body: _knowledgeScreen(
        searchState: state,
        searchReady: () => state.ready,
        searchRevision: () => state.revision,
        search: (_, _, _) async => const [
          PkmsSearchResult(
            id: 'replacement',
            path: 'notes/replacement.typ',
            title: 'Replacement result',
            kind: 'note',
            tags: [],
            score: 1,
          ),
        ],
      ),
    );
    await tester.pumpWidget(MaterialApp(home: screen(oldState)));
    expect(find.text('Indexing search…'), findsOneWidget);
    await tester.pumpWidget(MaterialApp(home: screen(newState)));
    await tester.pump();
    expect(find.text('Replacement result'), findsOneWidget);
  });

  testWidgets('KnowledgeScreen removes search listener on dispose', (
    tester,
  ) async {
    final state = _SearchStateProbe()..ready = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: _knowledgeScreen(
            searchState: state,
            searchReady: () => state.ready,
            searchRevision: () => state.revision,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    state.publish(ready: true, revision: 1);
    await tester.pump();
    expect(find.byType(KnowledgeScreen), findsNothing);
  });

  testWidgets('saved searches stay current across saves, delete, and failure', (
    tester,
  ) async {
    var stored = <SavedSearch>[];
    var failSave = false;
    Future<void> save(SavedSearch search) async {
      if (failSave) throw StateError('write failed');
      stored = [...stored.where((item) => item.name != search.name), search];
    }

    Future<void> delete(SavedSearch search) async {
      stored = stored.where((item) => item.name != search.name).toList();
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            search: (_, _, _) async => const [],
            problems: const [],
            onOpenNote: (_) {},
            onSaveSearch: save,
            onDeleteSearch: delete,
          ),
        ),
      ),
    );

    Future<void> saveNamed(String name, String query) async {
      await tester.enterText(find.byType(TextField).first, query);
      await tester.pump();
      await tester.tap(find.byTooltip('Save search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, name);
      await tester.pump(); // Save waits for a name.
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
    }

    await saveNamed('First', 'one');
    await saveNamed('Second', 'two');
    expect(stored.map((item) => item.name), ['First', 'Second']);
    expect(find.text('First'), findsOneWidget);
    expect(find.text('Second'), findsOneWidget);

    await tester.longPress(find.text('Second'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(stored.map((item) => item.name), ['First']);
    expect(find.text('Second'), findsNothing);

    failSave = true;
    await saveNamed('Failed', 'three');
    expect(find.text('First'), findsOneWidget);
    expect(find.text('Failed'), findsNothing);
    expect(find.textContaining('Could not save the search'), findsOneWidget);
  });

  testWidgets('saved-search controls stay locked during a delayed write', (
    tester,
  ) async {
    final release = Completer<void>();
    var deletes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            search: (_, _, _) async => const [],
            problems: const [],
            onOpenNote: (_) {},
            savedSearches: const [SavedSearch(name: 'First', query: 'one')],
            onSaveSearch: (_) => release.future,
            onDeleteSearch: (_) async => deletes++,
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField).first, 'two');
    await tester.pump();
    await tester.tap(find.byTooltip('Save search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Second');
    await tester.pump(); // Save waits for a name.
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pump();
    expect(find.byTooltip('Save search'), findsNothing);
    await tester.longPress(find.text('First'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pump();
    expect(deletes, 0);
    release.complete();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Save search'), findsOneWidget);
  });

  testWidgets('saved search deletes from its chip without long-press', (
    tester,
  ) async {
    final deleted = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            search: (_, _, _) async => const [],
            problems: const [],
            onOpenNote: (_) {},
            savedSearches: const [SavedSearch(name: 'First', query: 'one')],
            onSaveSearch: (_) async {},
            onDeleteSearch: (preset) async => deleted.add(preset.name),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Delete saved search'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(deleted, ['First']);
    expect(find.text('First'), findsNothing);
  });
}

class _AudioNavigationStorage extends MemoryVault {
  @override
  Future<Uint8List> readBytesNow(String path) => path.startsWith('assets/')
      ? Completer<Uint8List>().future
      : super.readBytesNow(path);
}

KnowledgeScreen _knowledgeScreen({
  KnowledgeView initialView = KnowledgeView.search,
  List<PkmsProblem> problems = const [],
  ValueChanged<String>? onOpenNote,
  Future<List<PkmsProblem>?> Function(List<PkmsProblem>)? onFixProblems,
  List<SavedSearch> savedSearches = const [],
  Listenable? searchState,
  bool Function()? searchReady,
  int Function()? searchRevision,
  String initialQuery = '',
  Future<List<VectorHit>> Function(String query)? vectorSearch,
  Future<List<PkmsSearchResult>> Function(
    String query,
    String? tag,
    String? status,
  )?
  search,
}) => KnowledgeScreen(
  initialView: initialView,
  initialQuery: initialQuery,
  index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
  search: search ?? (_, _, _) async => const [],
  problems: problems,
  onOpenNote: onOpenNote ?? (_) {},
  onFixProblems: onFixProblems,
  savedSearches: savedSearches,
  searchState: searchState,
  searchReady: searchReady,
  searchRevision: searchRevision,
  vectorSearch: vectorSearch,
);

class _SearchStateProbe extends ChangeNotifier {
  bool ready = false;
  int revision = 0;

  void publish({required bool ready, int? revision}) {
    this.ready = ready;
    if (revision != null) this.revision = revision;
    notifyListeners();
  }
}
