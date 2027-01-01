// Surface: barSearch
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'widgets/primary_nav.dart';
import 'widgets/action_results.dart';
import 'widgets/entity_tree.dart';
import 'widgets/find_actions.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:anthorum_core/models.dart';
import 'saved_searches.dart';
import 'retrieval/cosine_search.dart';
import 'retrieval/hybrid_search.dart';
import 'scanner.dart';
import 'package:anthorum_core/search_index.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_search_field.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/kind_menu.dart';
import 'package:anthorum_ui/ds/library_toolbar.dart';
import 'package:anthorum_ui/ds/page_header.dart';
import 'widgets/property_select_chip.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'widgets/task_row.dart';
import 'task_agenda.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'search_match_label.dart';

enum KnowledgeView { search, problems }

// Frame: main_library_search, library_search_elsewhere
class KnowledgeScreen extends StatefulWidget {
  const KnowledgeScreen({
    super.key,
    this.initialView = KnowledgeView.search,
    this.initialQuery = '',
    required this.index,
    required this.search,
    required this.problems,
    required this.onOpenNote,
    this.onCaptureTimestamp,
    this.searchState,
    this.searchReady,
    this.searchRevision,
    this.indexRevision = 0,
    this.indexing,
    this.vectorSearch,
    this.resolveMissing,
    this.citedSearch,
    this.onOpenSearchNote,
    this.onOpenSearchCitation,
    this.onFixProblems,
    this.savedSearches = const <SavedSearch>[],
    this.onSaveSearch,
    this.onDeleteSearch,
    this.onSetTaskStatus,
    this.onSetTaskField,
    this.shelfPrefs = const {},
    this.onShelfPrefsChanged,
    this.onNavigate,
    this.recentPaths = const [],
    this.initialKind,
    this.readSource,
    this.repairLine,
    this.onFind,
    this.enabled = const {},
  });

  /// Opens an action or a setting that Search found; null shows none.
  final ValueChanged<Find>? onFind;

  /// The extensions the open vault has on.
  final Set<String> enabled;

  final ValueChanged<int>? onNavigate;

  /// `Last repair run: …` for Problems.
  final Future<String?> Function()? repairLine;

  /// Recently opened notes, newest first. An empty search lists them first,
  /// marked Recent, before everything else.
  final List<String> recentPaths;

  /// The Library tab Search opened from ('Notes', 'Articles', ...); null = All.
  final String? initialKind;
  final Map<String, String> shelfPrefs;
  final ValueChanged<Map<String, String>>? onShelfPrefsChanged;
  final Future<void> Function(TaskRef, String)? onSetTaskStatus;
  final Future<void> Function(TaskRef, String, String)? onSetTaskField;
  final KnowledgeView initialView;
  final String initialQuery;
  final VaultIndex index;

  /// Reads a note's source, so a text match can show the line it found.
  final Future<String> Function(String path)? readSource;

  /// Runs a full-text query. A callback rather than a [PkmsSearchIndex] because
  /// the index itself lives in the worker isolate — shipping it to the UI cost
  /// ~71 ms of root-isolate time per rebuild on a P30.
  final Future<List<PkmsSearchResult>> Function(
    String query,
    String? tag,
    String? status,
  )
  search;

  /// Optional vector candidates used to reorder the keyword result metadata.
  /// When omitted, the existing FTS order is unchanged.
  final Future<List<VectorHit>> Function(String query)? vectorSearch;
  final PkmsSearchResult? Function(String id)? resolveMissing;

  /// Optional retrieved chunks with a validated source locator and range.
  final Future<List<ChunkCitation>> Function(String query)? citedSearch;
  final Future<void> Function(String path, String query)? onOpenSearchNote;
  final Future<void> Function(ChunkCitation, String)? onOpenSearchCitation;

  final List<PkmsProblem> problems;
  final ValueChanged<String> onOpenNote;
  final VoidCallback? onCaptureTimestamp;

  /// Optional controller notifications used to refresh an already-open search
  /// screen when the background search index becomes usable or is replaced.
  final Listenable? searchState;
  final bool Function()? searchReady;
  final int Function()? searchRevision;

  /// Changes with the contents of [index]: a scan fills the same object again,
  /// so its identity says nothing.
  final int indexRevision;

  /// A scan runs: changes from elsewhere may not be found yet.
  final bool Function()? indexing;

  /// Resolves the given problems (a single tile or a whole group). Returns the
  /// refreshed problem list to redraw when the fix changes the vault, or null
  /// when the fix only navigates (e.g. opening duplicate owners to merge).
  final Future<List<PkmsProblem>?> Function(List<PkmsProblem> problems)?
  onFixProblems;

  /// Saved search presets.
  final List<SavedSearch> savedSearches;

  /// Called to save a new search preset.
  final Future<void> Function(SavedSearch)? onSaveSearch;

  /// Called to delete a saved search preset.
  final Future<void> Function(SavedSearch)? onDeleteSearch;

  /// Codes this screen offers a one-tap "Fix" for.
  static const fixableCodes = {
    'metadata-fallback',
    'metadata-query-failed',
    'metadata-query-skipped',
    'duplicate-note-id',
    'duplicate-alias',
    'broken-link',
    'ambiguous-link',
    'app-sync-failed',
    'app-index-failed',
  };

  static Widget withNavigation(
    BuildContext context,
    Widget body,
    ValueChanged<int> onNavigate,
  ) {
    if (!primaryNavIsWide(context)) {
      return Scaffold(
        bottomNavigationBar: PrimaryNavigationBar(
          selectedIndex: 3,
          onSelected: onNavigate,
        ),
        body: body,
      );
    }
    return Row(
      children: [
        PrimaryNavigationRail(
          selectedIndex: 3,
          onSelected: onNavigate,
          compactHeight: MediaQuery.sizeOf(context).height < 480,
        ),
        const VerticalDivider(width: 1),
        Expanded(child: body),
      ],
    );
  }

  @override
  State<KnowledgeScreen> createState() => _KnowledgeScreenState();
}

class _KnowledgeScreenState extends State<KnowledgeScreen> {
  late bool _tree = widget.shelfPrefs['knowledge.view'] == 'tree';
  late KnowledgeView view = widget.initialView;

  /// `#garden` as the first query is that tag, the way a tapped tag opens it.
  late String? selectedTag = widget.initialQuery.startsWith('#')
      ? widget.initialQuery.substring(1)
      : null;
  late String query = selectedTag == null ? widget.initialQuery : '';

  /// What Back opens Search with again.
  String get _keptQuery =>
      query.isEmpty && selectedTag != null ? '#$selectedTag' : query;
  String? selectedStatus;
  String? _activePreset;

  /// Every found action shows, not only the first three.
  bool _allActions = false;
  final _searchController = TextEditingController();

  /// Results now arrive asynchronously, so they need somewhere to live.
  List<PkmsSearchResult> _results = const [];
  List<ChunkCitation> _citations = const [];
  Timer? _searchDebounce;
  bool _searchPending = false;
  bool _searchFailed = false;

  /// Guards against a slow reply overwriting a newer one. The query has *two*
  /// inputs (text and tag) reachable from three places, so comparing the reply
  /// against the current text alone would not be enough.
  int _searchGeneration = 0;
  // Codes with more than 5 problems collapse to one summary tile (a single
  // failing inspector can dead-mark itself for the rest of a scan and flood
  // this list with one unactionable row per article otherwise).
  final Set<String> _expandedCodes = {};
  // Local copy so a fix can redraw the list without popping the screen.
  late List<PkmsProblem> _problemList = widget.problems;
  late final List<SavedSearch> _savedSearches = List.of(widget.savedSearches);
  bool _presetBusy = false;
  bool _fixing = false;
  bool _isSearchReady = true;
  int _observedSearchRevision = -1;

  bool _canFix(String code) =>
      widget.onFixProblems != null &&
      KnowledgeScreen.fixableCodes.contains(code);

  String _fixLabel(String code) => switch (code) {
    'metadata-fallback' => 'Convert',
    'metadata-query-failed' => 'Repair',
    'metadata-query-skipped' => 'Try again',
    'broken-link' => 'Triage',
    'ambiguous-link' => 'Pick',
    'app-sync-failed' => 'Open Sync',
    'app-index-failed' => 'Re-index',
    _ => 'Open files',
  };

  Future<void> _runFix(List<PkmsProblem> toFix) async {
    if (_fixing || widget.onFixProblems == null) return;
    setState(() => _fixing = true);
    try {
      final updated = await widget.onFixProblems!(toFix);
      if (!mounted) return;
      if (updated != null) {
        setState(() {
          _problemList = updated;
          _expandedCodes.removeWhere(
            (code) => !updated.any((p) => p.code == code),
          );
        });
      }
    } catch (error, stack) {
      // A failed SAF write used to vanish into a discarded future — the
      // button then "did nothing" with no explanation.
      if (mounted) {
        showError(
          ScaffoldMessenger.of(context),
          'fix this',
          error,
          stack: stack,
        );
      }
    } finally {
      if (mounted) setState(() => _fixing = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _kind = _kinds.contains(widget.initialKind) ? widget.initialKind : null;
    _searchController.text = query;
    _isSearchReady = widget.searchReady?.call() ?? true;
    _observedSearchRevision = widget.searchRevision?.call() ?? 0;
    widget.searchState?.addListener(_searchStateChanged);
    // The screen can open straight onto Search with a tag or empty query, and
    // an empty query is a real query here (it lists everything).
    if (_isSearchReady) _runSearch(immediate: true);
  }

  @override
  void didUpdateWidget(covariant KnowledgeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchState != widget.searchState) {
      oldWidget.searchState?.removeListener(_searchStateChanged);
      widget.searchState?.addListener(_searchStateChanged);
    }
    if (oldWidget.searchState != widget.searchState ||
        oldWidget.searchReady != widget.searchReady ||
        oldWidget.searchRevision != widget.searchRevision) {
      _searchStateChanged();
    }
    // The saved searches are read after the screen opened.
    if (oldWidget.savedSearches.isEmpty && _savedSearches.isEmpty) {
      _savedSearches.addAll(widget.savedSearches);
    }
  }

  @override
  void dispose() {
    widget.searchState?.removeListener(_searchStateChanged);
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _searchStateChanged() {
    if (!mounted) return;
    final ready = widget.searchReady?.call() ?? true;
    final revision = widget.searchRevision?.call() ?? 0;
    if (!ready) {
      if (_isSearchReady) {
        setState(() {
          _isSearchReady = false;
          _searchPending = false;
          _searchFailed = false;
          _results = const [];
          _citations = const [];
        });
      }
      _searchDebounce?.cancel();
      _searchGeneration++;
      return;
    }
    if (!_isSearchReady || revision != _observedSearchRevision) {
      // The index changed under an open screen: re-ask, but keep the current
      // answer on screen until the new one arrives (it used to blank first).
      _isSearchReady = true;
      _observedSearchRevision = revision;
      _sources.clear();
      _matchLines.clear();
      _runSearch(immediate: true);
    }
  }

  /// Paths [_recentFirst] put on top of the last empty search.
  Set<String> _recentShown = const {};

  /// [all] with the recently opened notes first, newest first. A recent note
  /// the browse list left out (it is capped) is looked up by path.
  List<PkmsSearchResult> _recentFirst(List<PkmsSearchResult> all) {
    // A task has the path of its page, and is not that page.
    final byPath = {
      for (final r in all)
        if (r.kind != 'task') r.path: r,
    };
    final recent = <PkmsSearchResult>[];
    for (final path in widget.recentPaths) {
      final hit = byPath[path] ?? widget.resolveMissing?.call(path);
      if (hit != null && recent.every((r) => r.path != path)) recent.add(hit);
    }
    _recentShown = {for (final r in recent) r.path};
    if (recent.isEmpty) return all;
    return [
      ...recent,
      for (final r in all)
        if (r.kind == 'task' || !_recentShown.contains(r.path)) r,
    ];
  }

  /// Re-queries for the current [query]/[selectedTag]/[selectedStatus].
  ///
  /// Debounced because it crosses an isolate boundary and the field fires on
  /// every keystroke. [immediate] skips the wait for the paths where the user
  /// did not type — first open, and picking or clearing a tag chip.
  ///
  /// Progressive: keyword hits (SQLite FTS + the worker index, tens of ms)
  /// show as soon as they arrive; semantic hits and passages (a query
  /// embedding plus a vector scan) are merged in when they follow. The previous
  /// answer stays on screen, under a progress bar, until the new one lands.
  void _runSearch({bool immediate = false}) {
    _searchDebounce?.cancel();
    final generation = ++_searchGeneration;
    if (!_isSearchReady) return;
    setState(() {
      _searchPending = true;
      _searchFailed = false;
    });
    bool stale() => !mounted || generation != _searchGeneration;
    Future<void> run() async {
      final text = query;
      List<PkmsSearchResult> keyword;
      try {
        keyword = await widget.search(text, selectedTag, selectedStatus);
      } catch (error, stack) {
        debugPrint('search failed: $error\n$stack');
        if (stale()) return;
        setState(() {
          _searchPending = false;
          _searchFailed = true;
        });
        return;
      }
      if (stale()) return;
      final browsing =
          text.trim().isEmpty && selectedTag == null && selectedStatus == null;
      if (browsing) keyword = _recentFirst(keyword);
      final vectorSearch = widget.vectorSearch;
      final citedSearch = widget.citedSearch;
      // A one- or two-letter query has no meaning to embed; skip the model.
      final semantic =
          text.trim().length >= 3 &&
          (vectorSearch != null || citedSearch != null);
      setState(() {
        if (text != _answeredQuery) _matchLines.clear();
        _answeredQuery = text;
        _results = keyword;
        _citations = const [];
        _searchPending = semantic;
      });
      if (!semantic) return;
      final (hits, citations) = await (
        vectorSearch == null
            ? Future.value(const <VectorHit>[])
            : vectorSearch(text).catchError((Object error, StackTrace stack) {
                AppLog.instance?.record('semantic search', error, stack);
                return const <VectorHit>[];
              }),
        citedSearch == null
            ? Future.value(const <ChunkCitation>[])
            : citedSearch(text).catchError((Object error, StackTrace stack) {
                AppLog.instance?.record('passage search', error, stack);
                return const <ChunkCitation>[];
              }),
      ).wait;
      if (stale()) return;
      setState(() {
        if (hits.isNotEmpty) {
          _results = mergeHybridSearchResults(
            keywordResults: keyword,
            vectorHits: hits,
            resolveMissing: widget.resolveMissing,
            limit: keyword.length < 20 ? 20 : keyword.length,
            query: text,
          );
        }
        _citations = citations;
        _searchPending = false;
      });
    }

    if (immediate) {
      unawaited(run());
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      unawaited(run());
    });
  }

  Future<void> _confirmDeletePreset(SavedSearch preset) async {
    final confirm = await showConfirmDialog(
      context,
      title: 'Delete saved search?',
      message: 'Delete "${preset.name}"?',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (confirm == true && mounted && !_presetBusy) {
      setState(() => _presetBusy = true);
      try {
        await widget.onDeleteSearch?.call(preset);
        if (mounted) {
          setState(() => _savedSearches.remove(preset));
        }
      } catch (error, stack) {
        if (mounted) {
          showError(
            ScaffoldMessenger.of(context),
            'delete the search',
            error,
            stack: stack,
          );
        }
      } finally {
        if (mounted) setState(() => _presetBusy = false);
      }
    }
  }

  /// Asks for a name and saves the current query, tag and status as a preset.
  Future<void> _saveCurrentSearch() async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) {
        final controller = TextEditingController();
        return AlertDialog(
          title: const Text('Save search'),
          content: HintName(
            controller: controller,
            hint: 'Search name',
            child: TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(
                border: kFieldBorder,
                hintText: 'Search name',
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            ListenableBuilder(
              listenable: controller,
              builder: (context, _) => FilledButton(
                onPressed: controller.text.trim().isEmpty
                    ? null
                    : () => Navigator.pop(context, controller.text.trim()),
                child: const Text('Save'),
              ),
            ),
          ],
        );
      },
    );
    if (name != null && name.isNotEmpty && mounted) {
      final search = SavedSearch(
        name: name,
        query: query,
        tag: selectedTag,
        status: selectedStatus,
      );
      setState(() => _presetBusy = true);
      try {
        await widget.onSaveSearch?.call(search);
        if (mounted) {
          setState(() {
            _savedSearches.removeWhere((s) => s.name == search.name);
            _savedSearches.add(search);
          });
        }
      } catch (error, stack) {
        if (mounted) {
          showError(
            ScaffoldMessenger.of(context),
            'save the search',
            error,
            stack: stack,
          );
        }
      } finally {
        if (mounted) setState(() => _presetBusy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final screen = Scaffold(
      appBar: PageHeader(
        // Opened over another place, so it has a way back on desktop too.
        leading: Navigator.of(context).canPop() ? const BackButton() : null,
        title: switch (view) {
          KnowledgeView.search => 'Search',
          KnowledgeView.problems => 'Problems',
        },
        actions: [
          if (widget.onCaptureTimestamp != null)
            IconButton(
              tooltip: 'Add a line with the time',
              icon: const Icon(Icons.more_time),
              onPressed: widget.onCaptureTimestamp,
            ),
        ],
      ),
      body: switch (view) {
        // The failure banner floats at the bottom: at the top it covered the
        // search field and left the List/Tree toggle alone on a row, and in
        // the flow it would move the field while the person types.
        // No second bar here: pending work shows once, as the 2 px bar under
        // the field (or the "Searching…" row on an empty list).
        KnowledgeView.search => Stack(
          children: [
            Positioned.fill(
              child: Column(
                children: [
                  _kindRow(),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) =>
                          _search(listEndInset(box.maxWidth)),
                    ),
                  ),
                ],
              ),
            ),
            if (_searchFailed)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: MaterialBanner(
                  backgroundColor: Theme.of(context).colorScheme.errorContainer,
                  content: const Text('Search failed. Try again.'),
                  actions: [
                    TextButton(
                      onPressed: () => _runSearch(immediate: true),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
          ],
        ),
        KnowledgeView.problems => LayoutBuilder(
          builder: (context, box) => _problems(listEndInset(box.maxWidth)),
        ),
      },
    );
    final onNavigate = widget.onNavigate;
    return onNavigate == null
        ? screen
        : KnowledgeScreen.withNavigation(context, screen, onNavigate);
  }

  // Derived from the whole vault index (13k notes in the owner's vault), so they
  // are kept until the index or the results change instead of being rebuilt
  // on every keystroke and every workspace notification.
  (VaultIndex, int)? _tagCountsFor;
  Map<String, int> _tagCounts = const {};
  (VaultIndex, int)? _tasksFor;
  Map<(String, String), TaskRef> _tasksByKey = const {};
  (VaultIndex, int, List<PkmsSearchResult>)? _treeFor;
  List<EntityTreeNode> _treeNodes = const [];

  Map<String, int> _tagCountsOf(VaultIndex index) {
    final key = (index, widget.indexRevision);
    if (_tagCountsFor == key) return _tagCounts;
    final counts = <String, int>{};
    for (final note in index.notes) {
      for (final tag in note.tags) {
        counts[tag] = (counts[tag] ?? 0) + 1;
      }
    }
    _tagCountsFor = key;
    return _tagCounts = counts;
  }

  TaskRef? _taskFor(PkmsSearchResult result) {
    final index = widget.index;
    final key = (index, widget.indexRevision);
    if (_tasksFor != key) {
      _tasksFor = key;
      _tasksByKey = {for (final t in index.tasks) (t.id, t.notePath): t};
    }
    return _tasksByKey[(result.id, result.path)];
  }

  List<EntityTreeNode> _treeOf(
    List<PkmsSearchResult> shown,
    Set<String> matchedPaths,
  ) {
    final key = _treeFor;
    if (key != null &&
        identical(key.$1, widget.index) &&
        key.$2 == widget.indexRevision &&
        identical(key.$3, shown)) {
      return _treeNodes;
    }
    _treeFor = (widget.index, widget.indexRevision, shown);
    return _treeNodes = buildEntityTree(
      widget.index.notes,
      matchedPaths,
      ranked: true,
    );
  }

  /// Library's kinds as filters over one answer: Search is Library's search,
  /// so its results narrow by the same menu (All first: dailies and pages of
  /// no kind).
  static const _kinds = [
    'Pages',
    'Articles',
    'Screenshots',
    'Tasks',
    'Recordings',
  ];
  String? _kind;

  /// Library's row: the kind menu, and at its end Save and List/Tree. The row
  /// under the field holds only filters, never a control (persona night N-014).
  Widget _kindRow() => KindRow(
    menu: KindMenu<String?>(
      selected: _kind,
      onSelected: (kind) => setState(() => _kind = kind),
      kinds: [
        for (final (kind, icon) in const [
          (null, AppIcons.library),
          ('Pages', Icons.description_outlined),
          ('Articles', Icons.article_outlined),
          ('Screenshots', AppIcons.screenshot),
          ('Tasks', Icons.checklist),
          ('Recordings', Icons.graphic_eq),
        ])
          (
            value: kind,
            label: kind ?? 'All',
            icon: icon,
            key: ValueKey('search-kind-${kind ?? 'All'}'),
          ),
      ],
    ),
    actions: [
      if (widget.onSaveSearch != null &&
          !_presetBusy &&
          (query.isNotEmpty || selectedTag != null || selectedStatus != null))
        IconButton(
          key: const Key('search-save'),
          tooltip: 'Save search',
          icon: const Icon(Icons.bookmark_add_outlined),
          onPressed: _saveCurrentSearch,
        ),
      EntityTreeToggle(
        tree: _tree,
        onChanged: (value) {
          setState(() => _tree = value);
          widget.onShelfPrefsChanged?.call({
            'knowledge.view': value ? 'tree' : 'list',
          });
        },
      ),
    ],
  );

  (List<PkmsSearchResult>, String?)? _shownFor;
  List<PkmsSearchResult> _shownResults = const [];

  static bool _ofKind(PkmsSearchResult result, String kind) => switch (kind) {
    'Articles' => result.kind == 'article',
    'Screenshots' => result.kind == 'screenshot',
    'Tasks' => result.kind == 'task',
    'Recordings' => result.kind == 'audio',
    _ => !const {
      'article',
      'screenshot',
      'task',
      'audio',
      'file',
    }.contains(result.kind),
  };

  /// [_results] narrowed to the chosen shelf, kept while neither changes so
  /// the tree memo below still sees the same list.
  List<PkmsSearchResult> get _shown {
    final kind = _kind;
    if (kind == null) return _results;
    final key = _shownFor;
    if (key != null && identical(key.$1, _results) && key.$2 == kind) {
      return _shownResults;
    }
    _shownFor = (_results, kind);
    return _shownResults = [
      for (final r in _results)
        if (_ofKind(r, kind)) r,
    ];
  }

  /// With a tab chosen and nothing in it: where the other hits are, as
  /// "1 in Articles · 2 in Tasks"; null when the whole search is empty.
  String? _matchesElsewhere() {
    final kind = _kind;
    if (kind == null || _results.isEmpty) return null;
    final parts = <String>[];
    var placed = 0;
    for (final other in _kinds) {
      if (other == kind) continue;
      final n = _results.where((r) => _ofKind(r, other)).length;
      placed += n;
      if (n > 0) parts.add('$n in $other');
    }
    final rest = _results.length - placed;
    if (rest > 0) parts.add('$rest more in All');
    return parts.isEmpty ? null : parts.join(' · ');
  }

  Widget _search(double endInset) {
    final shown = _shown;
    final actions =
        widget.onFind == null || selectedTag != null || selectedStatus != null
        ? const <Find>[]
        : findActions(query);
    final tagCounts = _tagCountsOf(widget.index);
    final tagSuggestions = query.isEmpty
        ? const <String>[]
        : (tagCounts.keys
                  .where((tag) => tag.contains(query.trim().toLowerCase()))
                  .toList()
                ..sort((a, b) => tagCounts[b]!.compareTo(tagCounts[a]!)))
              .take(8)
              .toList();
    final matchedPaths = shown
        .where(
          (r) =>
              r.kind != 'task' &&
              r.kind != 'file' &&
              widget.index.notesByPath.containsKey(r.path),
        )
        .map((r) => r.path)
        .toSet();
    final treeNodes = _tree ? _treeOf(shown, matchedPaths) : <EntityTreeNode>[];
    final results = _tree
        ? shown
              .where(
                (r) =>
                    r.kind == 'task' ||
                    r.kind == 'file' ||
                    !matchedPaths.contains(r.path),
              )
              .toList()
        : shown;
    final titleKindCounts = <String, int>{};
    final titleKindFolderCounts = <String, int>{};
    String resultTitleKindKey(PkmsSearchResult result) =>
        '${result.title.toLowerCase()}|${result.kind}';
    String resultFolder(PkmsSearchResult result) {
      final separator = result.path.lastIndexOf('/');
      return separator < 0 ? '' : result.path.substring(0, separator);
    }

    for (final result in results) {
      final key = resultTitleKindKey(result);
      titleKindCounts.update(key, (count) => count + 1, ifAbsent: () => 1);
      final folderKey = '$key|${resultFolder(result)}';
      titleKindFolderCounts.update(
        folderKey,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
    final collidingTitleKinds = titleKindCounts.entries
        .where((entry) => entry.value > 1)
        .map((entry) => entry.key)
        .toSet();
    final taskTextCounts = <String, int>{};
    for (final result in results.where((result) => result.kind == 'task')) {
      final task = _taskFor(result);
      if (task != null) {
        final key = task.text.trim().toLowerCase();
        taskTextCounts.update(key, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    final collidingTaskTexts = taskTextCounts.entries
        .where((entry) => entry.value > 1)
        .map((entry) => entry.key)
        .toSet();
    final hasTree = treeNodes.isNotEmpty;
    // Passages are notes and docs; a shelf filter other than Notes hides them.
    final citations = _kind == null || _kind == 'Pages'
        ? _citations
        : const <ChunkCitation>[];
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(
        kSpace16,
        kSpace4,
        kSpace16,
        kSpace16,
      ).copyWith(right: kSpace16 + endInset),
      itemCount:
          1 +
          citations.length +
          (hasTree ? 1 : 0) +
          (results.isEmpty && citations.isEmpty && !hasTree
              ? 1
              : results.length),
      itemBuilder: (context, i) {
        if (i == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Builder(
                builder: (context) {
                  final controls = <Widget>[
                    if (selectedTag != null)
                      InputChip(
                        label: Text('#$selectedTag'),
                        onDeleted: () {
                          setState(() => selectedTag = null);
                          _runSearch(immediate: true);
                        },
                      ),
                    for (final tag in tagSuggestions)
                      LibraryFilterChip(
                        label: '#$tag',
                        selected: false,
                        onSelected: (_) {
                          setState(() {
                            selectedTag = tag;
                            query = '';
                            _searchController.clear();
                          });
                          _runSearch(immediate: true);
                        },
                      ),
                    for (final preset in _savedSearches)
                      GestureDetector(
                        onLongPress: () => _confirmDeletePreset(preset),
                        child: InputChip(
                          label: Text(preset.name),
                          onDeleted: widget.onDeleteSearch == null
                              ? null
                              : () => _confirmDeletePreset(preset),
                          deleteButtonTooltipMessage: 'Delete saved search',
                          selected: _activePreset == preset.name,
                          onSelected: (_) {
                            if (_activePreset == preset.name) {
                              // Deselect
                              setState(() => _activePreset = null);
                            } else {
                              // Select and apply the preset
                              setState(() {
                                _activePreset = preset.name;
                                query = preset.query;
                                selectedTag = preset.tag;
                                selectedStatus = preset.status;
                                _searchController.text = preset.query;
                              });
                              _runSearch(immediate: true);
                            }
                          },
                        ),
                      ),
                  ];
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppSearchField(
                        controller: _searchController,
                        autofocus: true,
                        hintText: 'Search pages, tasks, and attachments',
                        onChanged: (value) {
                          setState(() {
                            query = value;
                            _allActions = false;
                          });
                          _runSearch();
                        },
                      ),
                      if (controls.isNotEmpty) ...[
                        const SizedBox(height: kSpace8),
                        FilterChipRow(
                          rowKey: const Key('search-controls'),
                          chips: controls,
                        ),
                      ],
                    ],
                  );
                },
              ),
              // Old results stay readable while the next answer (or its
              // semantic half) is on its way; a 2 px bar says so.
              if (_searchPending && _results.isNotEmpty)
                const Padding(
                  key: ValueKey('search-progress'),
                  padding: EdgeInsets.only(top: kSpace4),
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              if (actions.isNotEmpty)
                ActionResults(
                  matches: actions,
                  enabled: widget.enabled,
                  expanded: _allActions,
                  onMore: () => setState(() => _allActions = true),
                  onOpen: widget.onFind!,
                ),
              if (actions.isNotEmpty &&
                  (results.isNotEmpty || citations.isNotEmpty || hasTree))
                const GroupHeading('Pages'),
            ],
          );
        }
        if (hasTree && i == 1) {
          return EntityTree(
            nodes: treeNodes,
            reasonFor: (path) {
              final result = shown.firstWhere((r) => r.path == path);
              return searchMatchLabel(labelForKind(result.kind), result);
            },
            expand:
                query.isNotEmpty ||
                selectedTag != null ||
                selectedStatus != null,
            onOpen: (path) {
              widget.onOpenSearchNote?.call(path, _keptQuery) ??
                  widget.onOpenNote(path);
            },
          );
        }
        if (hasTree) i--;
        // Keyword results (the user's notes) first, related passages after:
        // passages listed first pushed every note hit below the fold
        // ('пробежка' showed 7 article passages, 50 note hits unseen).
        if (i > 0 &&
            i - 1 >= results.length &&
            i - 1 - results.length < citations.length) {
          final citation = citations[i - 1 - results.length];
          return _flatRow(
            divider: i > 1,
            AppTile(
              flat: true,
              key: ValueKey('citation-${citation.chunkId}'),
              icon: AppIcons.citation,
              title: citation.sourceTitle ?? citation.sourceLocator,
              subtitle: citation.sourceKind == 'note'
                  ? passageText(citation.content)
                  : citation.content.replaceAll(RegExp(r'\s+'), ' ').trim(),
              onTap: widget.onOpenSearchCitation == null
                  ? null
                  : switch (citation.sourceKind) {
                      'pdf' => () => widget.onOpenSearchCitation?.call(
                        citation,
                        query,
                      ),
                      'note' => () => widget.onOpenSearchCitation?.call(
                        citation,
                        query,
                      ),
                      _ => null,
                    },
            ),
          );
        }
        final resultIndex = i - 1;
        if (results.isEmpty || resultIndex >= results.length) {
          if (_searchFailed) return const SizedBox.shrink();
          if (_searchPending) {
            // A blank list read as a frozen app; say that work is running.
            return const ListTile(
              key: ValueKey('search-pending'),
              leading: LoadingIndicator(size: kSpace16, strokeWidth: 2),
              title: Text('Searching…'),
            );
          }
          final elsewhere = _isSearchReady ? _matchesElsewhere() : null;
          if (elsewhere != null) {
            // The tab Search opened on is a filter, not the scope: say where
            // the hits are and show them all (J-004).
            return ListTile(
              key: const ValueKey('search-elsewhere'),
              leading: const Icon(Icons.search_off),
              title: Text('No matches in $_kind'),
              subtitle: Text(elsewhere),
              trailing: Text(
                'Show all',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              onTap: () => setState(() => _kind = null),
            );
          }
          // What the app can do was found: nothing to apologise for.
          if (actions.isNotEmpty && _isSearchReady) {
            return const SizedBox.shrink();
          }
          final none = ListTile(
            leading: Icon(
              _isSearchReady ? Icons.search_off : Icons.hourglass_top,
            ),
            title: Text(
              !_isSearchReady
                  ? 'Indexing search…'
                  // Nothing was asked yet: an empty vault, not a failed search.
                  : query.trim().isEmpty &&
                        selectedTag == null &&
                        selectedStatus == null
                  ? 'Nothing to search yet'
                  : 'No matches',
            ),
            subtitle: !_isSearchReady
                ? const Text(
                    'Your pages are being read. A page that is slow to draw '
                    'makes this longer. You can keep writing.',
                  )
                : widget.indexing?.call() ?? false
                ? const Text(
                    'New changes are still being read. More may show soon.',
                  )
                : null,
          );
          final find = widget.onFind;
          if (find == null || query.trim().isEmpty) return none;
          const help = Find(Surface.moreHelp, 'Help');
          return Column(
            children: [
              none,
              FindTile(
                help,
                subtitle: 'How do I… and where everything is',
                onTap: () => find(help),
              ),
            ],
          );
        }
        final result = results[resultIndex];
        final titleKindKey = resultTitleKindKey(result);
        final folder = resultFolder(result);
        final collisionDetail = !collidingTitleKinds.contains(titleKindKey)
            ? ''
            : titleKindFolderCounts['$titleKindKey|$folder']! > 1
            ? result.path.substring(result.path.lastIndexOf('/') + 1)
            : folder;
        final matchLabel = searchMatchLabel(labelForKind(result.kind), result);
        final subtitle =
            query.isEmpty &&
                selectedTag == null &&
                selectedStatus == null &&
                _recentShown.contains(result.path)
            ? 'Recent · $matchLabel'
            : matchLabel;
        final task = result.kind == 'task' ? _taskFor(result) : null;
        if (task != null) {
          final taskTextKey = task.text.trim().toLowerCase();
          final taskDay = journalTaskDay(task, widget.index.notesByPath);
          final taskSubtitle = !collidingTaskTexts.contains(taskTextKey)
              ? null
              : taskDay != null
              ? monthDay(taskDay)
              : widget.index.notesByPath[task.notePath]?.title ??
                    task.notePath.substring(task.notePath.lastIndexOf('/') + 1);
          return TaskRow(
            task: task,
            subtitle: taskSubtitle,
            onSetStatus: widget.onSetTaskStatus,
            onSetField: widget.onSetTaskField,
            onOpenPath: (path) {
              widget.onOpenSearchNote?.call(path, _keptQuery) ??
                  widget.onOpenNote(path);
            },
          );
        }
        Widget row(String subtitle) => _flatRow(
          divider: i > 1,
          AppTile(
            flat: true,
            icon: iconForKind(result.kind),
            title: _resultTitle(result),
            subtitle: collisionDetail.isEmpty
                ? subtitle
                : '$subtitle · $collisionDetail',
            singleLineSubtitle: true,
            onTap: result.kind == 'file'
                ? null
                : () {
                    widget.onOpenSearchNote?.call(result.path, _keptQuery) ??
                        widget.onOpenNote(result.path);
                  },
          ),
        );
        final read = widget.readSource;
        if (read == null ||
            _answeredQuery.trim().isEmpty ||
            // The device's database doesn't say where it found the words.
            !const {SearchMatch.text, null}.contains(result.matchedIn) ||
            result.kind == 'file') {
          return row(subtitle);
        }
        // the line that matched, instead of "text, 1 hit" (persona night N-013)
        final future = _matchLine(result.path, read);
        return FutureBuilder<String?>(
          future: future,
          builder: (context, snap) {
            final line = snap.data;
            return row(
              line == null
                  ? subtitle
                  : '${labelForKind(result.kind)} · “$line”',
            );
          },
        );
      },
    );
  }

  /// The query that the shown results answer; the field may be ahead of it.
  String _answeredQuery = '';

  /// The line that matched per path, for [_answeredQuery].
  final _matchLines = <String, Future<String?>>{};

  /// The note files behind the rows, so that a new query reads none again.
  final _sources = <String, Future<String?>>{};
  static const _maxSources = 100;

  Future<String?> _matchLine(
    String path,
    Future<String> Function(String path) read,
  ) => _matchLines.putIfAbsent(path, () async {
    final query = _answeredQuery;
    if (_sources.length >= _maxSources) _sources.remove(_sources.keys.first);
    final source = await _sources.putIfAbsent(path, () async {
      try {
        return await read(path);
      } catch (error, stack) {
        AppLog.instance?.record('read a search hit', error, stack);
        return null;
      }
    });
    if (source == null) {
      // Not kept: the next search reads the page again.
      _sources.remove(path);
      return null;
    }
    return matchingLine(source, query);
  });

  /// A daily page's title is its ISO date; show it the way Journal does.
  String _resultTitle(PkmsSearchResult result) {
    if (result.kind == 'daily') {
      final day = DateTime.tryParse(result.title.trim());
      if (day != null) return humanDate(day);
    }
    return result.title;
  }

  // Hairline between result rows (no divider above the first one).
  Widget _flatRow(Widget tile, {required bool divider}) =>
      divider ? Column(children: [const Divider(height: 1), tile]) : tile;

  late final Future<String?>? _repair = widget.repairLine?.call();

  Widget _repairTile() => FutureBuilder<String?>(
    future: _repair,
    builder: (context, repair) => repair.data == null
        ? const SizedBox.shrink()
        : ListTile(
            leading: const Icon(Icons.healing),
            title: Text(repair.data!),
          ),
  );

  Widget _problems(double end) {
    final problems = _problemList;
    if (problems.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(kSpace12).copyWith(right: kSpace12 + end),
        children: [
          _repairTile(),
          const ListTile(
            leading: Icon(Icons.check_circle_outline),
            title: Text('No box problems'),
          ),
        ],
      );
    }
    final byCode = <String, List<PkmsProblem>>{};
    for (final problem in problems) {
      byCode.putIfAbsent(problem.code, () => []).add(problem);
    }
    final items = <Object>[];
    for (final group in byCode.values) {
      if (group.length > 5) {
        items.add(group);
        if (_expandedCodes.contains(group.first.code)) {
          items.addAll(group);
        }
      } else {
        items.addAll(group);
      }
    }
    return ListView.builder(
      padding: const EdgeInsets.all(kSpace12).copyWith(right: kSpace12 + end),
      itemCount: items.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) return _repairTile();
        final item = items[i - 1];
        return item is List<PkmsProblem>
            ? _problemGroupTile(item)
            : _problemTile(item as PkmsProblem);
      },
    );
  }

  /// Subjects that stand for the app or the vault as a whole: no page to open.
  static const _noPage = {'_system', 'Sync', 'Index'};

  /// The page by its title; a subject that is no page (an id, a date) as is.
  String _problemPage(PkmsProblem problem) =>
      widget.index.notesByPath[problem.subject]?.title ?? problem.subject;

  Widget _problemTile(PkmsProblem problem) => Column(
    children: [
      ListTile(
        leading: Icon(
          _problemIcon(problem.severity),
          color: _problemColor(problem.severity),
        ),
        title: Text(problem.message),
        subtitle: _noPage.contains(problem.subject)
            ? (problem.fix == null ? null : Text(problem.fix!))
            : Text(
                '${_problemPage(problem)}${problem.fix == null ? '' : '\n${problem.fix}'}',
              ),
        isThreeLine: problem.fix != null && !_noPage.contains(problem.subject),
        trailing: _canFix(problem.code)
            ? TextButton(
                onPressed: _fixing ? null : () => _runFix([problem]),
                child: Text(_fixLabel(problem.code)),
              )
            : null,
        onTap: _noPage.contains(problem.subject)
            ? null
            : () {
                // Duplicate problems carry an id/date as subject, not an
                // openable path — route them to the owners sheet instead of a
                // dead open.
                if (problem.code.startsWith('duplicate-')) {
                  unawaited(_runFix([problem]));
                  return;
                }
                widget.onOpenNote(problem.subject);
                Navigator.pop(context);
              },
      ),
      if (problem.detail != null)
        ExpansionTile(
          title: const Text('Technical details'),
          childrenPadding: const EdgeInsets.fromLTRB(
            kSpace16,
            0,
            kSpace16,
            kSpace16,
          ),
          children: [SelectableText(problem.detail!)],
        ),
    ],
  );

  Widget _problemGroupTile(List<PkmsProblem> group) {
    final code = group.first.code;
    final expanded = _expandedCodes.contains(code);
    return ListTile(
      leading: Icon(
        _problemIcon(group.first.severity),
        color: _problemColor(group.first.severity),
      ),
      title: Text(group.first.message),
      subtitle: Text(
        expanded
            ? group.map(_problemPage).join('\n')
            : '${group.length} pages · ${group.take(2).map(_problemPage).join(', ')}…',
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_canFix(code))
            TextButton(
              onPressed: _fixing ? null : () => _runFix(group),
              // Duplicates aren't auto-fixable — the group action opens the
              // owners sheet for a manual merge, so don't promise "Fix all".
              child: Text(switch (code) {
                // Neither of these fixes anything on its own: they open a
                // review UI, so don't promise "Fix all".
                'broken-link' => 'Triage',
                'ambiguous-link' => 'Pick',
                _ when code.startsWith('duplicate-') => 'Open files',
                _ => 'Fix all ${group.length}',
              }),
            ),
          Icon(expanded ? Icons.expand_less : Icons.expand_more),
        ],
      ),
      onTap: () => setState(() {
        if (expanded) {
          _expandedCodes.remove(code);
        } else {
          _expandedCodes.add(code);
        }
      }),
    );
  }

  IconData _problemIcon(PkmsSeverity severity) => switch (severity) {
    PkmsSeverity.error => Icons.error_outline,
    PkmsSeverity.warning => AppIcons.warning,
    PkmsSeverity.info => Icons.info_outline,
  };

  Color _problemColor(PkmsSeverity severity) => switch (severity) {
    PkmsSeverity.error => Theme.of(context).colorScheme.error,
    // Raw `Colors.amber` scored 1.56:1 on the light surface — below even the
    // 3:1 non-text minimum. `warningColor` clears 3:1 on both themes.
    PkmsSeverity.warning => warningColor(Theme.of(context).colorScheme),
    PkmsSeverity.info => Theme.of(context).colorScheme.onSurfaceVariant,
  };
}

const _unresolvedPrefix = 'unresolved link: ';

/// The kinds a missing page can be created as. `note` first — it is the safe
/// default; the entity kinds are what turn an imported Logseq wikilink into a
/// real person/place node.
const missingPageKinds = [
  'note',
  'person',
  'place',
  'organization',
  'software',
  'project',
];

/// One missing page, aggregated over every note that links to it.
class UnresolvedTarget {
  const UnresolvedTarget(this.target, this.referrers);

  final String target;
  final List<String> referrers;

  int get count => referrers.length;
}

/// Groups `broken-link` problems into one row per missing page, most
/// referenced first.
///
/// Logseq treats `[[Tutorial]]` as a page even with no file behind it; the
/// importer only reported these, so a migrated vault carries thousands of
/// broken links — and the persons and places the user expected are among them.
///
/// Two classes are dropped rather than offered:
/// * targets that are already a tag — the right action there is a tag, not a
///   page. Compared through [normalizeTag] because the index stores tags
///   folded, so a raw match misses `Tutorial` vs `tutorial`.
/// * import artefacts that still carry escaped `\[\[…\]\]` brackets — no page
///   title would ever resolve those.
List<UnresolvedTarget> unresolvedLinkTargets(
  Iterable<PkmsProblem> problems,
  Set<String> tags,
) {
  final folded = {for (final tag in tags) normalizeTag(tag)};
  final byTarget = <String, List<String>>{};
  for (final problem in problems) {
    if (problem.code != 'broken-link' ||
        !problem.message.startsWith(_unresolvedPrefix)) {
      continue;
    }
    final target = problem.message.substring(_unresolvedPrefix.length).trim();
    if (target.isEmpty || target.contains('[')) continue;
    if (folded.contains(normalizeTag(target))) continue;
    byTarget.putIfAbsent(target, () => []).add(problem.subject);
  }
  return byTarget.entries
      .map((entry) => UnresolvedTarget(entry.key, entry.value))
      .toList()
    ..sort(
      (a, b) => b.count != a.count
          ? b.count.compareTo(a.count)
          : a.target.compareTo(b.target),
    );
}

/// "Илья Бирман", "Grant Abbitt" — two capitalised words, the shape a Logseq
/// person page takes. Only a starting guess; the row's picker overrides it.
String defaultKindForTarget(String target) {
  final parts = target.trim().split(' ');
  final capitalised =
      parts.length == 2 &&
      parts.every(
        (part) =>
            part.isNotEmpty &&
            part[0].toUpperCase() == part[0] &&
            part[0].toLowerCase() != part[0],
      );
  return capitalised ? 'person' : 'note';
}

// Surface: moreIncoming
/// Picks which missing pages to create, and as what. Writes nothing itself —
/// it pops `target -> kind` and the caller does the batch, the same split as
/// the duplicate-owners sheet.
class TriageMissingPagesScreen extends StatefulWidget {
  const TriageMissingPagesScreen({required this.targets, super.key});

  final List<UnresolvedTarget> targets;

  @override
  State<TriageMissingPagesScreen> createState() =>
      _TriageMissingPagesScreenState();
}

class _TriageMissingPagesScreenState extends State<TriageMissingPagesScreen> {
  /// Empty on open, deliberately: with 1350 candidates the default must never
  /// be "create everything".
  final Map<String, String> _picked = {};

  void _selectAtLeast(int references) => setState(() {
    for (final target in widget.targets.where((t) => t.count >= references)) {
      _picked.putIfAbsent(
        target.target,
        () => defaultKindForTarget(target.target),
      );
    }
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.targets.length == 1
            ? '1 missing page'
            : '${widget.targets.length} missing pages',
      ),
      actions: [
        PopupMenuButton<int>(
          tooltip: 'Select by how often they are referenced',
          onSelected: _selectAtLeast,
          itemBuilder: (context) => const [
            PopupMenuItem(value: 10, child: Text('Select 10+ references')),
            PopupMenuItem(value: 5, child: Text('Select 5+ references')),
            PopupMenuItem(value: 3, child: Text('Select 3+ references')),
          ],
          icon: const Icon(Icons.checklist),
        ),
        if (_picked.isNotEmpty)
          IconButton(
            tooltip: 'Clear selection',
            onPressed: () => setState(_picked.clear),
            icon: const Icon(Icons.deselect),
          ),
      ],
    ),
    body: LayoutBuilder(
      builder: (context, box) => ListView.builder(
        padding: EdgeInsets.only(right: listEndInset(box.maxWidth)),
        key: const Key('missing-pages-list'),
        itemCount: widget.targets.length,
        itemBuilder: (context, index) {
          final item = widget.targets[index];
          final kind =
              _picked[item.target] ?? defaultKindForTarget(item.target);
          // The list does not build its rows again for a new theme: the row's own
          // context does (light and dark switched while the page is open).
          return Builder(
            builder: (context) => CheckboxListTile(
              key: Key('missing-page-${item.target}'),
              value: _picked.containsKey(item.target),
              onChanged: (checked) => setState(() {
                if (checked ?? false) {
                  _picked[item.target] = kind;
                } else {
                  _picked.remove(item.target);
                }
              }),
              isThreeLine: true,
              secondary: Icon(iconForKind(kind)),
              title: Text('${item.target}  ·  ${item.count}'),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.referrers.take(2).join('\n'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: kSpace4),
                  PropertySelectChip(
                    value: kind,
                    options: missingPageKinds,
                    labels: const {},
                    tooltip: 'Create as',
                    onChanged: (next) =>
                        setState(() => _picked[item.target] = next),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(kSpace12),
        child: FilledButton(
          onPressed: _picked.isEmpty
              ? null
              : () => Navigator.pop(context, Map.of(_picked)),
          child: Text(
            _picked.isEmpty
                ? 'Select pages to create'
                : 'Create ${_picked.length} page${_picked.length == 1 ? '' : 's'}',
          ),
        ),
      ),
    ),
  );
}

/// Sync and index failures as Problems rows (#45): before this the screen
/// showed a clean bill of health while sync was broken, and an index failure
/// was only a status string.
List<PkmsProblem> appStateProblems({String? syncError, String? status}) => [
  if (syncError != null && syncError.isNotEmpty)
    PkmsProblem(
      code: 'app-sync-failed',
      severity: PkmsSeverity.error,
      subject: 'Sync',
      message: syncError,
    ),
  if (status != null && status.startsWith('Index refresh failed'))
    PkmsProblem(
      code: 'app-index-failed',
      severity: PkmsSeverity.error,
      subject: 'Index',
      message: status,
    ),
];
