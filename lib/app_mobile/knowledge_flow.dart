import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart'
    show
        applyEdits,
        HealOutcome,
        healPreview,
        healRunLine,
        healSha,
        pickTargetRecords;
import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/search_index.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../knowledge_screen.dart';
import 'package:anthorum_core/models.dart';
import '../project_file_guard.dart';
import '../retrieval/hybrid_search.dart' show ChunkCitation;
import '../retrieval/semantic_search_controller.dart';
import '../saved_searches.dart';
import '../scanner.dart';
import 'package:anthorum_ui/surfaces.dart';
import '../widgets/find_actions.dart';
import '../widgets/heal_cards.dart';
import '../widgets/pick_link_target_sheet.dart';
import '../widgets/primary_nav.dart';
import 'back_view.dart';
import 'home_flow.dart';

/// What [KnowledgeFlow] needs from the home screen besides [HomeHost].
abstract interface class KnowledgeHost implements HomeHost {
  List<BackView> get backViews;

  Future<bool> captureTimestamp();

  Future<String?> citationPath(ChunkCitation citation, VaultIndex ix);

  void Function()? get closeSearch;

  set closeSearch(void Function()? value);

  int get destinationGeneration;

  set destinationGeneration(int value);

  Future<void> ensureSemanticController({bool refresh});

  bool leaveSearch();

  Surface get libraryTab;

  void extensionDayShown();

  int get openGeneration;

  set openGeneration(int value);

  Future<bool> openNote(
    String path, {
    String? heading,
    String? passage,
    int? generation,
    bool rememberView,
    String? searchQuery,
    int? searchOffset,
  });

  Future<void> openSearchNote(
    String path,
    int previousDestination, {
    required String query,
    required int offset,
  });

  int get primaryDestination;

  set primaryDestination(int value);

  List<String> recentPaths();

  void rememberView({
    KnowledgeView? knowledge,
    String? searchQuery,
    bool today,
    String? page,
  });

  Future<List<PkmsSearchResult>> searchNotes(
    String query, {
    String? tag,
    String? status,
  });

  Future<void> selectDestination(int destination, {Surface? tab});

  SemanticSearchController? get semantic;

  Future<void> setTaskField(TaskRef task, String field, String value);

  Future<void> setTaskStatus(TaskRef task, String nextStatus);

  Future<void> showMoreMenu();

  /// Takes the person to what a row of Search names.
  Future<void> doFind(Find find);

  Future<void> showSyncDashboard();

  Future<void> showToday();
}

/// Search over the whole vault, and what a result opens.
class KnowledgeFlow extends HomeFlow<KnowledgeHost> {
  KnowledgeFlow(super.home);

  Future<void> showKnowledge({
    KnowledgeView initialView = KnowledgeView.search,
    String? initialQuery,
  }) async {
    if (!context.mounted) return;
    final v = vault;
    if (v == null) return;
    home.extensionDayShown();
    final generation = ++home.destinationGeneration;
    ++home.openGeneration;
    final previousDestination = home.primaryDestination;
    rebuild(() => home.primaryDestination = 3);
    final searchStore = SavedSearchStore(v.storage);
    var savedSearches = <SavedSearch>[];
    // A big vault that has just opened answers this read late: Search is
    // there before it, and saving waits for it.
    final presets = searchStore.load();
    final presetsLoaded = ValueNotifier<bool>(false);
    final ready = ValueNotifier<bool>(false);
    final navigator = Navigator.of(context);
    late final PageRoute<void> route;
    void navigate(int destination) {
      if (destination == 3) return;
      if (destination == 4) {
        unawaited(home.showMoreMenu());
        return;
      }
      // Problems, reached from Search by way of Settings, lies over it.
      if (initialView != KnowledgeView.search) home.leaveSearch();
      if (route.isActive) navigator.removeRoute(route);
      unawaited(home.selectDestination(destination));
    }

    route = PageRouteBuilder<void>(
      opaque: true,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (routeContext, _, _) => ValueListenableBuilder<bool>(
        valueListenable: ready,
        builder: (_, loaded, _) => loaded
            ? ListenableBuilder(
                listenable: Listenable.merge([workspace, presetsLoaded]),
                builder: (_, _) {
                  final ix =
                      index ??
                      VaultIndex(notesByPath: {}, backlinksByTarget: {});
                  Future<void> openFromSearch(
                    String path,
                    String? query,
                  ) async {
                    final selection = ++home.destinationGeneration;
                    final searchDestination = home.primaryDestination;
                    rebuild(
                      () => home.primaryDestination = previousDestination,
                    );
                    await workspace.materializeEvent(path);
                    // Search stays open until the note is actually shown.
                    final opened =
                        context.mounted &&
                        selection == home.destinationGeneration &&
                        await home.openNote(
                          path,
                          rememberView: false,
                          searchQuery: query,
                        );
                    if (!context.mounted) return;
                    if (!opened) {
                      if (selection == home.destinationGeneration) {
                        rebuild(
                          () => home.primaryDestination = searchDestination,
                        );
                        showSnack(
                          context,
                          "Couldn't open ${ix.notesByPath[path]?.title ?? 'that page'}. "
                          'Try again, or search for it by name.',
                        );
                      }
                      return;
                    }
                    // An audio note pushes its own route above Search.
                    if (route.isActive) navigator.removeRoute(route);
                    // Search is a route; recreate it when leaving its editor.
                    home.rememberView(
                      knowledge: initialView,
                      searchQuery: query,
                    );
                    rebuild(() {});
                  }

                  return KnowledgeScreen(
                    onNavigate: navigate,
                    enabled: workspace.enabledExtensions.value,
                    onFind: (find) {
                      // Search makes way, then the place itself opens.
                      ++home.destinationGeneration;
                      rebuild(
                        () => home.primaryDestination = previousDestination,
                      );
                      if (route.isActive) navigator.removeRoute(route);
                      unawaited(home.doFind(find));
                    },
                    readSource: v.readText,
                    repairLine: () => healRunLine(v.storage),
                    recentPaths: home.recentPaths(),
                    shelfPrefs: vaultRegistry?.shelfPrefs ?? const {},
                    onShelfPrefsChanged: (prefs) {
                      final registry = vaultRegistry;
                      if (registry != null) {
                        unawaited(
                          registry.updateShelfPrefs({
                            ...registry.shelfPrefs,
                            ...prefs,
                          }),
                        );
                      }
                    },
                    onSetTaskStatus: home.setTaskStatus,
                    onSetTaskField: home.setTaskField,
                    initialView: initialView,
                    initialQuery: initialQuery ?? '',
                    // Keep the Library kind when Search supports it.
                    initialKind: previousDestination == 2
                        ? switch (home.libraryTab) {
                            // Without an Articles list, Pages holds them.
                            .libraryNotes
                                when !workspace.shows(.libraryArticles) =>
                              null,
                            .libraryCalendar || .libraryBoards => null,
                            final tab => tab.label,
                          }
                        : null,
                    index: ix,
                    search: (query, tag, status) =>
                        home.searchNotes(query, tag: tag, status: status),
                    searchState: workspace,
                    // The worker loads its search index on the first query,
                    // so the screen only waits for the note index itself.
                    searchReady: () =>
                        workspace.searchReady || workspace.index != null,
                    searchRevision: () => workspace.searchRevision,
                    indexRevision: workspace.indexRevision,
                    indexing: () => workspace.indexing,
                    // Checked per query: the controller may finish installing or
                    // indexing while the search screen is open.
                    vectorSearch: (query) async =>
                        await home.semantic?.searchNotes(query) ?? const [],
                    citedSearch: (query) async =>
                        await home.semantic?.citations(query) ?? const [],
                    resolveMissing: (id) {
                      final note = ix.notesByPath[id];
                      if (note == null) return null;
                      return PkmsSearchResult(
                        id: note.path,
                        path: note.path,
                        title: note.title,
                        kind: note.kind,
                        tags: note.tags,
                        score: 0,
                      );
                    },
                    savedSearches: savedSearches,
                    onSaveSearch: (search) async {
                      savedSearches = await searchStore.add(search);
                      queueCloudSync();
                    },
                    onDeleteSearch: (search) async {
                      savedSearches = await searchStore.remove(search);
                      queueCloudSync();
                    },
                    problems: _knowledgeProblems(),
                    // Same close-and-open as a search hit, minus the reveal.
                    onOpenNote: (path) => unawaited(openFromSearch(path, null)),
                    onCaptureTimestamp: () {
                      Navigator.of(context).pop();
                      unawaited(home.captureTimestamp());
                    },
                    onOpenSearchNote: (path, query) =>
                        openFromSearch(path, query),
                    onOpenSearchCitation: (citation, query) async {
                      if (citation.sourceKind == 'note') {
                        final path = await home.citationPath(citation, ix);
                        if (path == null) {
                          if (context.mounted) {
                            showSnack(
                              context,
                              'Could not open ${citation.sourceTitle ?? citation.sourceLocator}',
                            );
                          }
                          return;
                        }
                        await home.openSearchNote(
                          path,
                          previousDestination,
                          query: query,
                          offset: citation.startOffset,
                        );
                      }
                    },
                    onFixProblems: _fixProblems,
                  );
                },
              )
            : KnowledgeScreen.withNavigation(
                routeContext,
                Scaffold(
                  appBar: AppBar(title: const Text('Search')),
                  body: const Center(child: LoadingIndicator()),
                ),
                navigate,
              ),
      ),
    );
    void close() {
      if (!route.isActive) return;
      ++home.destinationGeneration;
      home.primaryDestination = previousDestination;
      home.rememberView(knowledge: initialView, searchQuery: initialQuery);
      navigator.removeRoute(route);
    }

    if (initialView == KnowledgeView.search) home.closeSearch = close;
    final closed = navigator.push<void>(route);
    bool current() =>
        context.mounted &&
        generation == home.destinationGeneration &&
        vault == v;
    Future<void> prepare() async {
      if (dirty && !await save()) {
        if (current() && route.isActive) navigator.removeRoute(route);
        return;
      }
      if (!current()) return;
      // Builds the vector index off the UI isolate while the user types.
      unawaited(
        home.ensureSemanticController().then((_) => home.semantic?.warmUp()),
      );
      ready.value = true;
      unawaited(workspace.refreshIndex());
      try {
        final loaded = await presets;
        if (!current()) return;
        savedSearches = loaded;
        presetsLoaded.value = true;
      } catch (error) {
        if (!context.mounted) return;
        showSettingsError(context, 'No saved searches', error);
      }
    }

    unawaited(prepare());
    await closed;
    if (home.closeSearch == close) home.closeSearch = null;
    // Ignore late storage completions once this route has closed.
    if (current()) {
      ++home.destinationGeneration;
      // Back from Search returns to where it was opened: the Journal, the
      // Library, or the page that was open over one of them.
      if (initialView == KnowledgeView.search &&
          previousDestination == kJournalPlace &&
          home.backViews.isEmpty) {
        await home.showToday();
      } else {
        rebuild(() => home.primaryDestination = previousDestination);
      }
    }
    // The outgoing route still listens during its reverse transition.
    route.completed.then((_) {
      ready.dispose();
      presetsLoaded.dispose();
    });
  }

  /// The Problems-screen view: everything except sync conflicts (which route to
  /// their own resolver).
  List<PkmsProblem> _knowledgeProblems() => [
    ...appStateProblems(
      syncError: workspace.syncError,
      status: workspace.status,
    ),
    ...(workspace.validation?.problems ??
            index?.problems ??
            const <PkmsProblem>[])
        .where((problem) => !problem.code.startsWith('sync-')),
  ];

  /// Resolves a tile's (or a whole group's) problems from the Problems screen.
  /// Returns the refreshed problem list when the vault changed, or null when
  /// the fix only navigates (opening duplicate owners to merge by hand).
  Future<List<PkmsProblem>?> _fixProblems(List<PkmsProblem> toFix) async {
    toFix = withoutProjectFiles(toFix, index);
    if (toFix.isEmpty) return null;
    switch (toFix.first.code) {
      case 'metadata-fallback':
        return _convertToManagedHeader(toFix);
      case 'metadata-query-failed':
        return _repairArticles(toFix);
      case 'duplicate-note-id':
      case 'duplicate-alias':
        await _openDuplicateOwners(toFix);
        return null;
      case 'broken-link':
        return _triageMissingPages(toFix);
      case 'ambiguous-link':
        return _pickLinkTarget(toFix.first);
      case 'app-sync-failed':
        await home.showSyncDashboard();
        return _knowledgeProblems();
      case 'app-index-failed' || 'metadata-query-skipped':
        await workspace.readAgain(toFix);
        return _knowledgeProblems();
      default:
        return null;
    }
  }

  /// A link that matches several notes (GF.6): the person picks the note;
  /// the link is rewritten to its id through the heal ledger, with Undo.
  Future<List<PkmsProblem>?> _pickLinkTarget(PkmsProblem problem) async {
    final v = vault;
    final ix = index;
    final target = RegExp(
      r'^ambiguous link: (.*)$',
    ).firstMatch(problem.message)?[1];
    if (v == null || ix == null || target == null) return null;
    final paths = LinkResolver(ix.notes).resolve(target).candidates;
    final candidates = [
      for (final path in paths)
        if (ix.notesByPath[path] case final note?)
          (
            id: note.id.isEmpty ? note.path : note.id,
            title: note.title,
            path: note.path,
          ),
    ];
    if (candidates.length < 2) return _knowledgeProblems();
    final id = await showAppSheet<String>(
      context,
      isScrollControlled: true,
      builder: (_) => PickLinkTargetSheet(
        target: target,
        notePath: problem.subject,
        candidates: candidates,
      ),
    );
    if (id == null || !context.mounted) return null;
    final source = await v.readText(problem.subject);
    final record = pickTargetRecords(
      path: problem.subject,
      source: source,
      target: target,
      ids: [id],
      at: DateTime.now().toIso8601String(),
      device: workspace.deviceId ?? 'unknown',
    ).firstOrNull;
    if (record == null) {
      if (context.mounted) {
        showSnack(context, 'The link has changed; open the page');
      }
      return null;
    }
    final preview = healPreview(source, record);
    final outcome = await workspace.acceptHealCard(
      HealCard(record, preview.before, preview.after),
    );
    if (!context.mounted) return null;
    if (outcome != HealOutcome.done) {
      showSnack(context, 'The link has changed; open the page');
      return _knowledgeProblems();
    }
    // Undo only while the note holds exactly what the pick wrote.
    final written = applyEdits(source, record);
    final now = await v.readText(problem.subject);
    if (!context.mounted) return null;
    showSnack(
      context,
      'Linked to ${candidates.firstWhere((c) => c.id == id).title}',
      action: written == null || now != written
          ? null
          : SnackBarAction(
              label: 'Undo',
              onPressed: () => unawaited(
                guarded(context, 'undo the link', () async {
                  final undone = await workspace.undoHealFix(
                    record.copyWith(shaAfter: {problem.subject: healSha(now)}),
                  );
                  // Nothing was written: said as any other failure.
                  if (undone == HealOutcome.failed) return false;
                  if (undone != HealOutcome.done && context.mounted) {
                    showSnack(
                      context,
                      'The page has changed since. The link stays.',
                    );
                  }
                  return null;
                }),
              ),
            ),
    );
    return _knowledgeProblems();
  }

  /// Materialises the pages behind Logseq wikilinks that never had a file.
  /// Logseq treats `[[Tutorial]]` as a page regardless; the importer only
  /// reported them, so a migrated vault is left with thousands of broken links
  /// — and the persons and places the user expected are among them.
  Future<List<PkmsProblem>?> _triageMissingPages(
    List<PkmsProblem> problems,
  ) async {
    final v = vault;
    final ix = index;
    if (v == null || ix == null) return null;
    final targets = unresolvedLinkTargets(problems, {
      for (final note in ix.notes) ...note.tags,
    });
    if (targets.isEmpty) {
      showSnack(context, 'Every unresolved link is already a tag');
      return null;
    }
    final picked = await Navigator.of(context).push<Map<String, String>>(
      MaterialPageRoute(
        builder: (_) => TriageMissingPagesScreen(targets: targets),
      ),
    );
    if (picked == null || picked.isEmpty || !context.mounted) return null;
    if (picked.length > 100) {
      final go = await showConfirmDialog(
        context,
        title: 'Create ${picked.length} pages?',
        message: 'This writes ${picked.length} new pages, then reindexes once.',
        confirmLabel: 'Create',
      );
      if (!go || !context.mounted) return null;
    }
    // One id namespace for the whole batch: nextNoteId otherwise dedups against
    // the last written index, which cannot know about the note created a
    // millisecond ago — and a Cyrillic title slugs to nothing, so a run of them
    // would all collapse onto the same timestamp id.
    final ids = {for (final note in ix.notes) note.id};
    // Folded once: findExistingPage per entry is O(vault) each.
    final taken = {
      for (final note in ix.notes)
        for (final name in [
          note.title,
          ...note.aliases,
          note.path.split('/').last.replaceFirst('.typ', ''),
        ])
          foldPageName(name),
    };
    var created = 0;
    final opened = vault;
    for (final entry in picked.entries) {
      // Another vault was opened: these pages are not missing there.
      if (!identical(vault, opened)) return null;
      if (taken.contains(foldPageName(entry.key))) continue;
      await workspace.createPage(entry.key, kind: entry.value, knownIds: ids);
      created++;
    }
    await workspace.refreshIndex(always: true);
    if (!context.mounted) return null;
    showSnack(context, 'Created $created pages');
    return _knowledgeProblems();
  }

  /// Counts how many of [attempted] still carry [code] after a rescan — the
  /// fix snackbars report resolved-vs-still-failing, not bytes written.
  int _stillFlagged(Iterable<PkmsProblem> attempted, String code) {
    final subjects = attempted.map((p) => p.subject).toSet();
    return _knowledgeProblems()
        .where((p) => p.code == code && subjects.contains(p.subject))
        .length;
  }

  /// Repairs markdown-import artifacts that break a note's Typst metadata query
  /// ("formatting couldn't be read") so it re-parses as verified metadata.
  Future<List<PkmsProblem>?> _repairArticles(List<PkmsProblem> problems) async {
    final v = vault;
    if (v == null) return null;
    for (final problem in problems) {
      if (!await workspace.mutateNote(problem.subject, repairArticleTypst)) {
        if (context.mounted) {
          showSnack(context, 'Repair stopped because the vault changed.');
        }
        return null;
      }
    }
    await workspace.waitForMutationRefresh();
    if (!context.mounted) return null;
    final remaining = _stillFlagged(problems, 'metadata-query-failed');
    final resolved = problems.length - remaining;
    showSnack(
      context,
      remaining == 0
          ? 'Repaired ${problems.length} page${problems.length == 1 ? '' : 's'}'
          : resolved == 0
          ? "Couldn't repair $remaining page${remaining == 1 ? '' : 's'} — "
                'see Technical details for each error'
          : 'Repaired $resolved, $remaining still failing — '
                'see Technical details',
    );
    return _knowledgeProblems();
  }

  /// Upgrades legacy/fallback-parsed notes to a managed `tylog.note.with(...)`
  /// header, rebuilt from the already-parsed metadata (body untouched).
  Future<List<PkmsProblem>?> _convertToManagedHeader(
    List<PkmsProblem> problems,
  ) async {
    final v = vault;
    final ix = index;
    if (v == null || ix == null) return null;
    var converted = 0;
    var alreadyManaged = 0;
    for (final problem in problems) {
      final note = ix.notesByPath[problem.subject];
      if (note == null) continue;
      var changed = false;
      if (!await workspace.mutateNote(problem.subject, (source) {
        if (hasNoteHeader(source)) {
          // The header is fine — the note is flagged because Typst couldn't
          // verify it (engine timeout/death). Rewriting the header from
          // fallback-parsed metadata fixes nothing and risks baking
          // body-recovered tags into it.
          return source;
        }
        final updated = replaceNoteHeader(
          source,
          NoteMetadataDraft.fromNote(note),
        );
        changed = updated != source;
        return updated;
      })) {
        if (context.mounted) {
          showSnack(context, 'Conversion stopped because the vault changed.');
        }
        return null;
      }
      if (changed) converted++;
      if (!changed) alreadyManaged++;
    }
    await workspace.waitForMutationRefresh();
    if (!context.mounted) return null;
    final remaining = _stillFlagged(problems, 'metadata-fallback');
    final parts = [
      if (converted > 0)
        'Converted $converted page${converted == 1 ? '' : 's'}',
      if (alreadyManaged > 0)
        '$alreadyManaged already managed — Typst couldn\'t verify '
            'th${alreadyManaged == 1 ? 'at page' : 'ose pages'}',
    ];
    showSnack(
      context,
      parts.isEmpty
          ? 'Nothing to convert'
          : '${parts.join('; ')}'
                '${remaining > 0 ? ' ($remaining still unverified)' : ''}',
    );
    return _knowledgeProblems();
  }

  /// A duplicated id/date can only be resolved by a human merge, so list every
  /// file that claims it and open the tapped one. Accepts a whole group so the
  /// list's "Open files" action shows all duplicates, not just the first.
  Future<void> _openDuplicateOwners(List<PkmsProblem> problems) async {
    List<String> owners(PkmsProblem problem) =>
        problem.targets.isNotEmpty ? problem.targets : [problem.subject];
    final choice = await showAppSheet<String>(
      context,
      builder: (context) => AppSheet(
        title: 'Duplicate owners',
        children: [
          const ListTile(
            subtitle: Text('Open each to compare, then merge or delete one.'),
          ),
          for (final problem in problems) ...[
            ListTile(
              title: Text(
                '“${problem.subject}” is claimed by ${owners(problem).length} files',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            for (final path in owners(problem))
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: Text(path),
                onTap: () => Navigator.pop(context, path),
              ),
          ],
        ],
      ),
    );
    if (choice == null || !context.mounted) return;
    Navigator.pop(context); // leave the Problems screen
    await openPath(choice);
  }
}
