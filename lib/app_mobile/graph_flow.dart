part of '../app_mobile.dart';

/// A built map: the bounded graph, how many nodes it had before the bound,
/// and what the atlas bar shows.
typedef _AtlasGraph = ({
  NoteGraph graph,
  int total,
  int unlinked,
  bool suggestions,
});

/// The graph pane: one [AtlasState] for every map, the filtered index each map
/// is built from, and the graph cache.
extension _GraphFlow on _HomeScreenState {
  void _setAtlas(AtlasState next) => _rebuild(() {
    // A new map starts at its own root, not at a hub opened in the old one.
    if (next.map != _atlas.map) _graphFocusPath = null;
    _atlas = next;
  });

  /// The index without hidden origins and kinds, once per revision, filter
  /// and focus. [keep] stays even when its kind is hidden.
  VaultIndex _atlasIndex(VaultIndex index, String? keep) {
    final key = (workspace.indexRevision, _atlas.graphKey, keep);
    if (_atlasIndexMemo case (final k, final cached) when k == key) {
      return cached;
    }
    final filtered = filterIndexForAtlas(index, _atlas, keep: keep);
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
    final graphFocus = _graphFocusPath ?? current;
    final enrichView = _enrichDecisions;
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
      mode: _atlas.map,
      filter: _atlas.graphKey,
      focus: _graphFocusPath,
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
      _atlas,
      idx,
      focusPath: graphFocus,
      pending: pending,
      proposed: proposals,
      readDays: {for (final r in _mergedRecent()) r.path: isoDay(r.openedAt)},
    );
    final filtered = applyAtlasFilter(built, _atlas);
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
        if (mounted && identical(vault, v)) _rebuild(() => _atlasViews = views);
      } catch (error) {
        if (mounted) showSettingsError(context, 'No saved views', error);
      }
      try {
        final documents = [
          for (final p in await loadTypstProjects(v.storage))
            (label: p.displayName, root: p.root),
        ];
        final names = <String, String>{};
        if (await v.storage.exists(mountsSettingsPath)) {
          for (final m in parseMounts(
            await v.storage.readText(mountsSettingsPath),
          )) {
            names[m.id] = m.name;
          }
        }
        if (mounted && identical(vault, v)) {
          _rebuild(() {
            _atlasDocuments = documents;
            _atlasSpaceNames = names;
          });
        }
      } catch (error) {
        debugPrint('Could not read graph scopes: $error');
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
      final next = change(await readAtlasViews(v.storage));
      await writeAtlasViews(v.storage, next);
      if (mounted && identical(vault, v)) {
        _rebuild(() => _atlasViews = next);
      }
      return true;
    } catch (error) {
      if (mounted) showSettingsError(context, 'Could not save views', error);
      return false;
    }
  }

  void _saveAtlasView(String name) {
    final selected = _graphSelectedPath;
    final focusId = selected == null ? null : index?.notesByPath[selected]?.id;
    final view = AtlasView(
      name: name,
      state: _atlas.copyWith(query: ''),
      focusId: focusId,
    );
    unawaited(_changeAtlasViews((views) => [...views, view]));
  }

  void _applyAtlasView(AtlasView view) {
    // The search text is not part of a view: applying one clears it.
    _setAtlas(view.state.copyWith(query: ''));
    final id = view.focusId;
    if (id == null) return;
    final target = index?.notes.where((n) => n.id == id).firstOrNull;
    if (target != null) _rebuild(() => _graphSelectedPath = target.path);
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
    if (!removed || at < 0 || !mounted) return;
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
      if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
        final saved = await FilePicker.saveFile(
          fileName: filename,
          bytes: bytes,
          allowedExtensions: [ext],
          type: FileType.custom,
        );
        if (mounted) {
          showSnack(context, saved == null ? 'Not saved' : 'Saved $filename');
        }
        return true;
      }
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              bytes,
              mimeType: 'text/plain',
              name: filename,
              length: bytes.length,
            ),
          ],
          fileNameOverrides: [filename],
        ),
      );
      return true;
    });
  }

  Widget _graphPane(VaultIndex? index, String? current) {
    final v = vault;
    if (v == null || index == null) {
      return _graphPaneContents(index, current, null, null);
    }
    final future = _loadProposals(v, index);
    return FutureBuilder<_ProposalData>(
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
    _ProposalData? data,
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
                : (_atlas.allProposals ? data.candidates : data.proposals),
          );
    final counts = index == null
        ? (kinds: const <String, int>{}, origins: const <NoteOrigin, int>{})
        : _atlasCountsOf(index);
    return Column(
      children: [
        AtlasBar(
          atlas: _atlas,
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
          child: index == null && _awaitingNotes
              ? const Center(child: LoadingIndicator())
              : _atlas.map == 'voronoi' && index != null
              ? _territory(index, communities)
              : GraphView(
                  graph: graph?.graph ?? const NoteGraph(nodes: [], edges: []),
                  totalNodes: graph?.total,
                  atlas: _atlas,
                  onAtlasChanged: _setAtlas,
                  communities: communities,
                  clusterNames: workspace.clusterNames,
                  onExportSvg: _shareGraphSvg,
                  currentPath: _graphFocusPath ?? current,
                  initialSelectedPath: _graphSelectedPath,
                  onSelectionChanged: (path) =>
                      _rebuild(() => _graphSelectedPath = path),
                  onProposedTap: (path) async {
                    if (v == null || data == null) return;
                    final entity = data.candidates
                        .where((p) => 'proposed:${p.key}' == path)
                        .firstOrNull;
                    if (entity == null) return;
                    await _showProposal(v, data, entity, context);
                    if (mounted && identical(vault, v)) _rebuild(() {});
                  },
                  onAcceptSuggestion: (from, to) async {
                    if (_pendingEnrichDecision(from, to) case final decision?) {
                      await _enrichOnce(
                        () => _acceptEnrich(
                          from,
                          decision.mention,
                          decision.target!,
                        ),
                      );
                    }
                  },
                  onRejectSuggestion: (from, to) async {
                    if (_pendingEnrichDecision(from, to) case final decision?) {
                      await _enrichOnce(
                        () => _rejectEnrich(
                          from,
                          decision.mention,
                          decision.target!,
                        ),
                      );
                    }
                  },
                  // Opening a concept/work hub expands it into a rooted
                  // Neighbourhood rather than opening a file.
                  onOpenPath: (path) {
                    if (path.startsWith('concept:') ||
                        path.startsWith('cite:')) {
                      _rebuild(() {
                        _atlas = _atlas.copyWith(map: 'local');
                        _graphFocusPath = path;
                      });
                    } else if (path.startsWith(repoNodePrefix)) {
                      // A repository hub opens the repository's map.
                      final slug = path.substring(repoNodePrefix.length);
                      if (parseGitHubRepo('https://github.com/$slug')
                          case final repo?) {
                        unawaited(_openRepoMap(repo));
                      }
                    } else {
                      unawaited(_openPath(path));
                    }
                  },
                ),
        ),
      ],
    );
  }

  /// Territory: cells from the filtered index, hues from the whole vault's
  /// communities so a topic keeps its colour when filters change.
  Widget _territory(VaultIndex index, CommunityMap? communities) => VoronoiView(
    index: _atlasIndex(index, null),
    communities: communities,
    indexRevision: Object.hash(workspace.indexRevision, _atlas.graphKey),
    lensFills: communities == null
        ? const {}
        : territoryLensColors(
            _atlasIndex(index, null),
            communities,
            _atlas.lens,
            Theme.of(context).colorScheme,
          ),
    clusterNames: workspace.clusterNames,
    onRenameCluster: (label, name) => guarded(
      context,
      'save the name',
      () => workspace.renameCluster(label, name),
    ),
    initialSelectedPath: _graphSelectedPath,
    onSelectionChanged: (path) => _rebuild(() => _graphSelectedPath = path),
    onOpenPath: (path) => unawaited(_openPath(path)),
    onOpenNotes: (paths) {
      final ids = paths.toSet();
      final filtered = VaultIndex(
        notesByPath: {
          for (final entry in index.notesByPath.entries)
            if (ids.contains(entry.key)) entry.key: entry.value,
        },
        backlinksByTarget: const {},
      );
      final target = LibraryAddTarget();
      var tab = 0;
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (context) => StatefulBuilder(
            builder: (context, setPage) {
              final library = LibraryView(
                addTarget: target,
                initialTab: tab,
                onTabChanged: (next) => setPage(() => tab = next),
                searchPaths: _searchPaths,
                searchOpen: true,
                index: filtered,
                calendar: const [],
                dayMarks: (daily: <String>{}, refs: <String>{}),
                progressByPath: const {},
                onOpenPath: (path) {
                  Navigator.of(context).pop();
                  unawaited(_openPath(path));
                },
                onOpenDay: (day) => unawaited(_openDay(day)),
                onSetTaskStatus: _setTaskStatus,
                onSetTaskField: _setTaskField,
                onSetReadStatus: _setReadStatus,
                onSetRelevance: _setRelevance,
                onCreateNote: (kind) => unawaited(_newPage(kind: kind)),
                onCreateEntity: () => unawaited(_createEntity()),
                onImportMarkdownArticles: _importMarkdownArticles,
                onReadPath: _readPath,
                onDeleteArticle: _deleteArticle,
              );
              final adds = library.adds(tab);
              return Scaffold(
                appBar: AppBar(
                  title: Text(
                    ids.length == 1 ? '1 note' : '${ids.length} notes',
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
      );
    },
  );
}
