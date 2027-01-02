import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart'
    show
        GitHubRepoRef,
        NoteOrigin,
        parseGitHubRepo,
        readMounts,
        RepoFileMention,
        repoNodePrefix;
import 'package:anthorum_core/enrich.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/atlas.dart';
import '../write_turns.dart';
import '../atlas_views.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/desktop.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/graph.dart';
import '../graph_export.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/surfaces.dart';
import '../thesis/project_bibliography.dart';
import '../vault.dart';
import '../vault_registry.dart';
import '../voronoi_view.dart';
import '../widgets/atlas_bar.dart';
import '../widgets/enrich_review.dart';
import '../widgets/graph_connections_sheet.dart';
import '../widgets/save_or_share.dart';
import '../widgets/work_surface.dart';
import '../workspace_controller.dart';
import 'enrich_view.dart';
import 'home_flow.dart';

/// A built map: the bounded graph, how many nodes it had before the bound,
/// and what the atlas bar shows.
typedef _AtlasGraph = ({
  NoteGraph graph,
  int total,
  int unlinked,
  bool suggestions,
});

/// What [GraphFlow] needs from the home screen besides [HomeHost].
abstract interface class GraphHost implements HomeHost {
  Future<bool> acceptEnrich(
    String path,
    EnrichMention mention,
    NoteRef target, {
    bool refresh,
  });

  bool get awaitingNotes;

  Future<NoteRef?> createEntity({
    String? initialName,
    String? initialKind,
    List<String> partOf,
  });

  Future<void> deleteArticle(NoteRef ref, {bool logDeleted});

  (String, EnrichView)? get enrichDecisions;

  Future<void> enrichOnce(
    Future<void> Function() action, {
    bool wait,
    void Function()? onBusy,
  });

  Future<void> importMarkdownArticles();

  Future<ProposalData> loadProposals(Vault v, VaultIndex currentIndex);

  List<RecentNote> mergedRecent();

  Future<void> newPage({String kind});

  Future<bool> openDay(DateTime day);

  Future<void> openRepoMap(
    GitHubRepoRef repo, {
    List<RepoFileMention> named,
    NoteRef? namedBy,
  });

  EnrichDecision? pendingEnrichDecision(String from, String to);

  void readPath(String path);

  Future<void> rejectEnrich(String path, EnrichMention mention, NoteRef target);

  Future<Set<String>> searchPaths(String query);

  Future<void> setReadStatus(NoteRef note, String status);

  Future<void> setRelevance(NoteRef note, String relevance);

  Future<void> setTaskField(TaskRef task, String field, String value);

  Future<void> setTaskStatus(TaskRef task, String nextStatus);

  Future<void> shareGraphSvg(NoteGraph graph, Map<String, Offset> positions);

  Future<void> showProposalSheet(
    Vault v,
    ProposalData proposalData,
    ProposedEntity entity,
    BuildContext context, [
    Future<bool> Function(ProposedEntity, String)? createProposal,
  ]);
}

/// The graph pane: one [AtlasState] for every map, the filtered index each map
/// is built from, and the graph cache.
class GraphFlow extends HomeFlow<GraphHost> {
  GraphFlow(super.home);

  // Map, lens and filters of the graph pane (see graph_flow.dart).
  AtlasState atlas = const AtlasState();

  List<AtlasView>? _atlasViews;

  /// Documents and mounted space names of the open vault, for the graph's
  /// Scope filter (PG.1); loaded with the saved views.
  List<({String label, String root})> _atlasDocuments = const [];

  Map<String, String> _atlasSpaceNames = const {};

  Vault? _atlasViewsVault;

  (Object, VaultIndex)? _atlasIndexMemo;

  (int, ({Map<String, int> kinds, Map<NoteOrigin, int> origins}))?
  _atlasCountsMemo;

  String? _graphSelectedPath;

  // Concept/note path the local graph is rooted at when expanded from the map.
  String? graphFocusPath;

  final _graphCache =
      <
        ({
          int revision,
          int pendingRevision,
          String mode,
          int filter,
          String? focus,
          String? current,
        }),
        _AtlasGraph
      >{};

  int _graphCacheRevision = -1;

  void _setAtlas(AtlasState next) => rebuild(() {
    // A new map starts at its own root, not at a hub opened in the old one.
    if (next.map != atlas.map) graphFocusPath = null;
    atlas = next;
  });

  /// The index without hidden origins and kinds, once per revision, filter
  /// and focus. [keep] stays even when its kind is hidden.
  VaultIndex _atlasIndex(VaultIndex index, String? keep) {
    final key = (workspace.indexRevision, atlas.graphKey, keep);
    if (_atlasIndexMemo case (final k, final cached) when k == key) {
      return cached;
    }
    final filtered = filterIndexForAtlas(index, atlas, keep: keep);
    _atlasIndexMemo = (key, filtered);
    return filtered;
  }

  ({Map<String, int> kinds, Map<NoteOrigin, int> origins}) _atlasCountsOf(
    VaultIndex index,
  ) {
    if (_atlasCountsMemo case (
      final revision,
      final counts,
    ) when revision == workspace.indexRevision) {
      return counts;
    }
    final counts = atlasCounts(index);
    _atlasCountsMemo = (workspace.indexRevision, counts);
    return counts;
  }

  /// The graph for the current pane, built at most once per set of inputs.
  ///
  /// Keyed on [WorkspaceController.indexRevision] rather than the index object:
  /// the controller retains the index in place, so its identity never changes
  /// and an `identical` check would cache the first graph forever.
  _AtlasGraph _memoizedGraph(
    VaultIndex fullIndex,
    String? current,
    List<ProposedEntity> proposals,
  ) {
    final graphFocus = graphFocusPath ?? current;
    final enrichView = home.enrichDecisions;
    final pending = enrichView != null && enrichView.$1 == graphFocus
        ? [
            for (final decision in enrichView.$2.decisions)
              if (decision.status == EnrichStatus.review &&
                  decision.target != null)
                (enrichView.$1, decision.target!.path),
          ]
        : const <(String, String)>[];
    final key = (
      revision: workspace.indexRevision,
      pendingRevision: Object.hash(
        Object.hashAll(pending),
        Object.hashAll(proposals.map((p) => p.key)),
      ),
      mode: atlas.map,
      filter: atlas.graphKey,
      focus: graphFocusPath,
      current: current,
    );
    if (_graphCacheRevision != workspace.indexRevision) {
      _graphCache.clear();
      _graphCacheRevision = workspace.indexRevision;
    }
    final cached = _graphCache[key];
    if (cached != null) return cached;
    // shortcut: wipe-when-full cap; local-graph keys grow per opened note.
    if (_graphCache.length >= 8) _graphCache.clear();
    final idx = _atlasIndex(fullIndex, graphFocus);
    final built = buildAtlasMap(
      atlas,
      idx,
      focusPath: graphFocus,
      pending: pending,
      proposed: proposals,
      readDays: {
        for (final r in home.mergedRecent()) r.path: isoDay(r.openedAt),
      },
    );
    final filtered = applyAtlasFilter(built, atlas);
    final result = (
      graph: boundGraphForLayout(filtered, currentPath: current),
      total: filtered.nodes.length,
      unlinked: computeGraphStats(built).orphanPaths.length,
      suggestions: built.edges.any((e) => e.status == KnowledgeStatus.proposed),
    );
    _graphCache[key] = result;
    return result;
  }

  /// Loads the saved views of the open vault once per vault.
  void _loadAtlasViews() {
    final v = vault;
    if (v == null || identical(_atlasViewsVault, v)) return;
    _atlasViewsVault = v;
    unawaited(() async {
      try {
        final views = await readAtlasViews(v.storage);
        if (context.mounted && identical(vault, v)) {
          rebuild(() => _atlasViews = views);
        }
      } catch (error) {
        if (context.mounted) {
          showSettingsError(context, 'No saved views', error);
        }
      }
      try {
        final documents = [
          for (final p in await loadTypstProjects(v.storage))
            (label: p.displayName, root: p.root),
        ];
        final names = {
          for (final m in await readMounts(v.storage)) m.id: m.name,
        };
        if (context.mounted && identical(vault, v)) {
          rebuild(() {
            _atlasDocuments = documents;
            _atlasSpaceNames = names;
          });
        }
      } catch (error, stack) {
        unawaited(AppLog.instance?.record('read graph scopes', error, stack));
        if (context.mounted && identical(vault, v)) {
          showSettingsError(
            context,
            'Documents and boxes are missing in the graph filter',
            error,
          );
        }
      }
    }());
  }

  /// Re-reads the file first so a view saved on another device is kept.
  /// False when nothing was saved.
  Future<bool> _changeAtlasViews(
    List<AtlasView> Function(List<AtlasView> current) change,
  ) async {
    final v = vault;
    if (v == null) return false;
    try {
      final next = await inWriteTurn(v.storage, atlasViewsPath, () async {
        final next = change(await readAtlasViews(v.storage));
        await writeAtlasViews(v.storage, next);
        return next;
      });
      if (context.mounted && identical(vault, v)) {
        rebuild(() => _atlasViews = next);
      }
      return true;
    } catch (error) {
      if (context.mounted) {
        showSettingsError(context, 'Could not save views', error);
      }
      return false;
    }
  }

  void _saveAtlasView(String name) {
    final selected = _graphSelectedPath;
    final focusId = selected == null ? null : index?.notesByPath[selected]?.id;
    final view = AtlasView(
      name: name,
      state: atlas.copyWith(query: ''),
      focusId: focusId,
    );
    // The same name again is the same view, changed.
    bool same(AtlasView v) => v.name.toLowerCase() == name.toLowerCase();
    unawaited(
      _changeAtlasViews(
        (views) => views.any(same)
            ? [for (final v in views) same(v) ? view : v]
            : [...views, view],
      ),
    );
  }

  void _applyAtlasView(AtlasView view) {
    // The search text is not part of a view: applying one clears it.
    _setAtlas(view.state.copyWith(query: ''));
    final id = view.focusId;
    if (id == null) return;
    final target = index?.notes.where((n) => n.id == id).firstOrNull;
    if (target != null) rebuild(() => _graphSelectedPath = target.path);
  }

  Future<void> _deleteAtlasView(AtlasView view) async {
    bool same(AtlasView v) => v.name.toLowerCase() == view.name.toLowerCase();
    var at = 0;
    final removed = await _changeAtlasViews((views) {
      at = views.indexWhere(same);
      return [
        for (final v in views)
          if (!same(v)) v,
      ];
    });
    if (!removed || at < 0 || !context.mounted) return;
    showUndoSnack(context, 'Removed ${view.name}', () {
      unawaited(
        _changeAtlasViews(
          (views) => views.any(same)
              ? views
              : ([...views]..insert(at.clamp(0, views.length), view)),
        ),
      );
    });
  }

  /// The claims of the notes on screen as Mermaid or GraphML (GF.6): a save
  /// dialog on desktop, the share sheet on phones.
  Future<void> _exportGraph(
    Vault v,
    VaultIndex index,
    NoteGraph shown,
    String format,
  ) async {
    await guarded(context, 'export the graph', () async {
      final bytes = await graphClaimsFile(v.storage, index, shown, format);
      final ext = format == 'mermaid' ? 'mmd' : 'graphml';
      final filename = 'graph.$ext';
      if (isDesktopPlatform) {
        final saved = await FilePicker.saveFile(
          fileName: filename,
          bytes: bytes,
          allowedExtensions: [ext],
          type: FileType.custom,
        );
        if (context.mounted) {
          showSnack(context, saved == null ? 'Not saved' : 'Saved $filename');
        }
        return true;
      }
      if (!context.mounted) return false;
      await shareFile(context, filename, bytes, mimeType: 'text/plain');
      return true;
    });
  }

  Widget graphPane(VaultIndex? index, String? current) {
    final v = vault;
    if (v == null || index == null) {
      return _graphPaneContents(index, current, null, null);
    }
    final future = home.loadProposals(v, index);
    return FutureBuilder<ProposalData>(
      key: ObjectKey(future),
      future: future,
      builder: (context, snapshot) =>
          _graphPaneContents(index, current, v, snapshot.data),
    );
  }

  Widget _graphPaneContents(
    VaultIndex? index,
    String? current,
    Vault? v,
    ProposalData? data,
  ) {
    _loadAtlasViews();
    final communities = workspace.communities;
    final graph = index == null
        ? null
        : _memoizedGraph(
            index,
            current,
            data == null
                ? const []
                : (atlas.allProposals ? data.candidates : data.proposals),
          );
    final counts = index == null
        ? (kinds: const <String, int>{}, origins: const <NoteOrigin, int>{})
        : _atlasCountsOf(index);
    return Column(
      children: [
        AtlasBar(
          atlas: atlas,
          proposalCount: data?.candidates.length,
          onChanged: _setAtlas,
          kinds: counts.kinds,
          origins: counts.origins,
          unlinked: graph?.unlinked ?? 0,
          hasSuggestions: graph?.suggestions ?? false,
          views: _atlasViews,
          onSaveView: _saveAtlasView,
          onApplyView: _applyAtlasView,
          onDeleteView: (view) => unawaited(_deleteAtlasView(view)),
          onExport: v == null || index == null || graph == null
              ? null
              : (format) =>
                    unawaited(_exportGraph(v, index, graph.graph, format)),
          scopes: index == null
              ? const []
              : atlasScopes(
                  index,
                  _atlasDocuments,
                  spaceNames: _atlasSpaceNames,
                ),
        ),
        Expanded(
          child: index == null && home.awaitingNotes
              ? const Center(child: LoadingIndicator())
              : atlas.map == 'voronoi' && index != null
              ? _territory(index, communities)
              : GraphView(
                  graph: graph?.graph ?? const NoteGraph(nodes: [], edges: []),
                  totalNodes: graph?.total,
                  atlas: atlas,
                  onAtlasChanged: _setAtlas,
                  communities: communities,
                  clusterNames: workspace.clusterNames,
                  onExportSvg: home.shareGraphSvg,
                  currentPath: graphFocusPath ?? current,
                  initialSelectedPath: _graphSelectedPath,
                  onSelectionChanged: (path) =>
                      rebuild(() => _graphSelectedPath = path),
                  onConnections: index == null
                      ? null
                      : (path) => unawaited(_showConnections(index, path)),
                  onProposedTap: (path) async {
                    if (v == null || data == null) return;
                    final entity = data.candidates
                        .where((p) => 'proposed:${p.key}' == path)
                        .firstOrNull;
                    if (entity == null) return;
                    await home.showProposalSheet(v, data, entity, context);
                    if (mounted && identical(vault, v)) rebuild(() {});
                  },
                  onAcceptSuggestion: (from, to) async {
                    if (home.pendingEnrichDecision(from, to)
                        case final decision?) {
                      await guarded(
                        context,
                        'save your answer',
                        () => home.enrichOnce(
                          () => home.acceptEnrich(
                            from,
                            decision.mention,
                            decision.target!,
                          ),
                        ),
                      );
                    }
                  },
                  onRejectSuggestion: (from, to) async {
                    if (home.pendingEnrichDecision(from, to)
                        case final decision?) {
                      await guarded(
                        context,
                        'save your answer',
                        () => home.enrichOnce(
                          () => home.rejectEnrich(
                            from,
                            decision.mention,
                            decision.target!,
                          ),
                        ),
                      );
                    }
                  },
                  // Opening a concept/work hub expands it into a rooted
                  // Neighbourhood rather than opening a file.
                  onOpenPath: (path) {
                    if (path.startsWith('concept:') ||
                        path.startsWith('cite:')) {
                      rebuild(() {
                        atlas = atlas.copyWith(map: 'local');
                        graphFocusPath = path;
                      });
                    } else if (path.startsWith(repoNodePrefix)) {
                      // A repository hub opens the repository's map.
                      final slug = path.substring(repoNodePrefix.length);
                      if (parseGitHubRepo('https://github.com/$slug')
                          case final repo?) {
                        unawaited(home.openRepoMap(repo));
                      }
                    } else {
                      unawaited(openPath(path));
                    }
                  },
                ),
        ),
      ],
    );
  }

  /// How the page at [path] connects: over the whole box, whatever the map
  /// hides now.
  Future<void> _showConnections(VaultIndex index, String path) async {
    final page = index.notesByPath[path];
    if (page == null) return;
    final chosen = await showAppSheet<String>(
      context,
      isScrollControlled: true,
      builder: (_) => GraphConnectionsSheet(index: index, page: page),
    );
    if (chosen != null && context.mounted) await openPath(chosen);
  }

  /// Territory: cells from the filtered index, hues from the whole vault's
  /// communities so a topic keeps its colour when filters change.
  Widget _territory(VaultIndex index, CommunityMap? communities) => VoronoiView(
    index: _atlasIndex(index, null),
    communities: communities,
    indexRevision: Object.hash(workspace.indexRevision, atlas.graphKey),
    lensFills: communities == null
        ? const {}
        : territoryLensColors(
            _atlasIndex(index, null),
            communities,
            atlas.lens,
            Theme.of(context).colorScheme,
          ),
    clusterNames: workspace.clusterNames,
    onRenameCluster: (label, name) => guarded(
      context,
      'save the name',
      () => workspace.renameCluster(label, name),
    ),
    initialSelectedPath: _graphSelectedPath,
    onSelectionChanged: (path) => rebuild(() => _graphSelectedPath = path),
    onOpenPath: (path) => unawaited(openPath(path)),
    onOpenNotes: (paths) {
      final ids = paths.toSet();
      int? of;
      late VaultIndex filtered;
      // Its own route: a ticked task or a deleted page shows here too.
      VaultIndex shown() {
        final now = workspace.index ?? index;
        if (of == workspace.indexRevision) return filtered;
        of = workspace.indexRevision;
        return filtered = VaultIndex(
          notesByPath: {
            for (final entry in now.notesByPath.entries)
              if (ids.contains(entry.key)) entry.key: entry.value,
          },
          backlinksByTarget: const {},
          tasks: [
            for (final task in now.tasks)
              if (ids.contains(task.notePath)) task,
          ],
        );
      }

      final target = LibraryAddTarget();
      var tab = Surface.libraryNotes;
      Navigator.of(context).push(
        // Surface: moreGraph
        MaterialPageRoute<void>(
          builder: (context) => StatefulBuilder(
            builder: (context, setPage) => ListenableBuilder(
              listenable: workspace,
              builder: (context, _) {
                final filtered = shown();
                final library = LibraryView(
                  addTarget: target,
                  initialTab: tab,
                  onTabChanged: (next) => setPage(() => tab = next),
                  searchPaths: home.searchPaths,
                  searchOpen: true,
                  index: filtered,
                  calendar: const [],
                  dayMarks: (daily: <String>{}, refs: <String>{}),
                  progressByPath: const {},
                  onOpenPath: (path) {
                    Navigator.of(context).pop();
                    unawaited(openPath(path));
                  },
                  onOpenDay: (day) {
                    Navigator.of(context).pop();
                    unawaited(home.openDay(day));
                  },
                  onSetTaskStatus: home.setTaskStatus,
                  onSetTaskField: home.setTaskField,
                  onSetReadStatus: home.setReadStatus,
                  onSetRelevance: home.setRelevance,
                  onCreateNote: (kind) {
                    Navigator.of(context).pop();
                    unawaited(home.newPage(kind: kind));
                  },
                  onCreateEntity: () {
                    Navigator.of(context).pop();
                    unawaited(
                      guarded(this.context, 'make the page', home.createEntity),
                    );
                  },
                  onImportMarkdownArticles: home.importMarkdownArticles,
                  onReadPath: (path) {
                    Navigator.of(context).pop();
                    return home.readPath(path);
                  },
                  onDeleteArticle: home.deleteArticle,
                );
                final adds = library.adds(tab);
                return Scaffold(
                  appBar: AppBar(
                    title: Text(
                      ids.length == 1 ? '1 page' : '${ids.length} pages',
                    ),
                    actions: [
                      if (!library.addsInOneMenu(tab)) ?libraryAddMenu(adds),
                    ],
                  ),
                  floatingActionButton: libraryAddButton(
                    adds,
                    menu: library.addsInOneMenu(tab),
                  ),
                  body: library,
                );
              },
            ),
          ),
        ),
      );
    },
  );
}
