import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart';

import 'package:anthorum_ui/github_client.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/display_sheet.dart';
import '../vault.dart';
import 'package:anthorum_ui/table/board_filter.dart';
import 'board_change.dart';
import 'board_levels.dart';
import 'entity_board.dart';
import 'whiteboard.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';

// Frame: gantt_board, gantt_board_desktop
class UnifiedBoard extends StatefulWidget {
  const UnifiedBoard({
    super.key,
    required this.entity,
    required this.vault,
    required this.index,
    required this.setStatus,
    required this.mutateNote,
    this.addToNote,
    required this.refreshIndex,
    this.sourceBoardId,
    this.githubClient,
    this.githubTools = true,
    this.onOpenUrl,
    this.onOpenPath,
    this.onOpenRepoFiles,
    this.onTaskAdded,
    this.imageResolver,
    this.onAddPicture,
    this.prefs = const {},
    this.onPrefs,
    this.deviceId = 'unknown',
    this.savedView,
    this.onViewChanged,
  });

  /// The board's filter, sort and group as last left on this device, and where
  /// to keep a change ([boardViewPref]).
  final String? savedView;
  final ValueChanged<String>? onViewChanged;
  final String? sourceBoardId;
  final NoteRef entity;
  final Vault vault;
  final VaultIndex index;
  final Future<void> Function(TaskRef, String) setStatus;
  final Future<bool> Function(String, String Function(String)) mutateNote;

  /// `WorkspaceController.addToNote`: true also when the added text stands in
  /// the open page and its save is still to come.
  final Future<bool> Function(String, String, String Function(String))?
  addToNote;
  final Future<VaultIndex?> Function() refreshIndex;
  final Future<GitHubClient> Function()? githubClient;

  /// See [EntityBoard.githubTools].
  final bool githubTools;
  final void Function(String)? onOpenUrl;
  final ValueChanged<String>? onOpenPath;
  final void Function(GitHubRepoRef, List<RepoFileMention>, NoteRef)?
  onOpenRepoFiles;

  /// Called after a "+" task is saved, to log it on today's page (W66.N24).
  final void Function(NoteRef entity, String text)? onTaskAdded;
  final Future<Uint8List?> Function(String)? imageResolver;

  /// See [Whiteboard.onAddPicture].
  final Future<String?> Function(NoteRef person)? onAddPicture;

  /// See [Whiteboard.prefs].
  final Map<String, String> prefs;
  final ValueChanged<Map<String, String>>? onPrefs;
  final String deviceId;

  @override
  State<UnifiedBoard> createState() => _UnifiedBoardState();
}

class _UnifiedBoardState extends State<UnifiedBoard> {
  Board? board;
  String? hash;
  String layout = 'columns';
  bool busy = true;
  Object? loadError;
  Future<void> Function()? flush;
  late VaultIndex _index = widget.index;
  late final _tasks = BoardTaskSource(
    () => tasksForEntity(widget.entity.id, _index),
  );
  late final _view = DatabaseController(_tasks)
    ..setView(parseBoardView(widget.savedView));
  late DatabaseView _savedView = _view.view;
  final _folds = BoardFolds();

  @override
  void didUpdateWidget(UnifiedBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.index, widget.index)) _index = widget.index;
  }

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  /// Keeps a changed filter on this device and redraws the filter button.
  void _viewChanged() {
    if (!identical(_view.view, _savedView)) {
      _savedView = _view.view;
      widget.onViewChanged?.call(jsonEncode(_savedView.toJson()));
    }
    setState(() {});
  }

  Future<void> _filter() async {
    await _view.load();
    final saved = boardViews(board!);
    if (!mounted) return;
    await showDisplaySheet(
      context,
      controller: _view,
      savedViews: saved,
      viewCount: saved.length,
      onSaveAsView: _saveView,
      onOpenView: _openView,
      onRemoveView: _removeView,
    );
  }

  /// Writes the views that [change] makes of the board file's own.
  Future<bool> _writeViews(
    List<DatabaseView> Function(List<DatabaseView> views) change, {
    ScaffoldMessengerState? told,
  }) async {
    final messenger = told ?? ScaffoldMessenger.of(context);
    try {
      late List<DatabaseView> views;
      await changeBoard(widget.vault.storage, widget.entity.id, (now) {
        // A board without a file yet: with the cards it shows.
        final current =
            now ?? Board.fromJson({...board!.toJson(), 'layout': layout});
        views = change(boardViews(current));
        return boardWithViews(current, views);
      });
      widget.vault.restoreWriteMarkers(
        boardPath(widget.entity.id),
        stale: false,
        pendingSync: true,
      );
      if (mounted) setState(() => board = boardWithViews(board!, views));
      return true;
    } catch (error, stack) {
      showError(messenger, 'save the view', error, stack: stack);
      return false;
    }
  }

  /// Saves the filter, sort, group, search words and board view as [view]; a
  /// view of the same name is replaced.
  Future<void> _saveView(DatabaseView view) async {
    late DatabaseView kept;
    final saved = await _writeViews((views) {
      final at = views.indexWhere((v) => v.name == view.name);
      kept = viewWith(
        view,
        id: at < 0 ? view.id : views[at].id,
        extra: {'board': layout, 'search': _view.search.trim()},
      );
      return at < 0 ? [...views, kept] : ([...views]..[at] = kept);
    });
    if (!saved || !mounted) return;
    _view.setView(kept);
    showSnack(context, 'Saved view ${view.name}');
  }

  Future<void> _openView(DatabaseView view) async {
    final search = view.extra['search'];
    _view
      ..setSearch(search is String ? search : '')
      ..setView(view);
    final shown = view.extra['board'];
    if (shown != 'free' && _views.any((v) => v.layout == shown)) {
      await select(shown as String);
    }
  }

  Future<void> _removeView(DatabaseView view) async {
    var at = 0;
    final removed = await _writeViews((views) {
      at = views.indexWhere((v) => v.id == view.id);
      return [
        for (final v in views)
          if (v.id != view.id) v,
      ];
    });
    if (!removed || !mounted) return;
    // The snack stays when the page is left.
    final messenger = ScaffoldMessenger.of(context);
    showUndoSnack(
      context,
      'Removed view ${view.name}',
      () => _writeViews(
        (views) => [...views]..insert(at.clamp(0, views.length), view),
        told: messenger,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _view.addListener(_viewChanged);
    load();
  }

  Future<void> load() async {
    try {
      final storage = widget.vault.storage;
      var saved = await readBoard(storage, widget.entity.id);
      if (saved == null &&
          widget.sourceBoardId != null &&
          widget.sourceBoardId != widget.entity.id &&
          widget.sourceBoardId != '${widget.entity.id}-wb') {
        final old = await readBoard(storage, widget.sourceBoardId!);
        if (old != null) {
          saved = await changeBoard(
            storage,
            widget.entity.id,
            (now) =>
                now ??
                Board.fromJson({...old.toJson(), 'id': widget.entity.id}),
          );
          widget.vault.restoreWriteMarkers(
            boardPath(widget.entity.id),
            stale: false,
            pendingSync: true,
          );
        }
      }
      final hadFile = saved != null;
      saved ??= Board(
        id: widget.entity.id,
        title: widget.entity.title,
        scopeEntity: widget.entity.id,
        schema: 2,
      );
      hash = await storage.exists(boardPath(saved.id))
          ? await storage.hash(boardPath(saved.id))
          : null;
      // A board saved in the old Tree view opens as its whiteboard.
      layout = saved.layout == 'tree'
          ? 'free'
          : {'columns', 'gantt', 'table', 'free'}.contains(saved.layout)
          ? saved.layout
          : 'columns';
      var shown = await canvasBoard(saved);
      if (!identical(shown, saved)) {
        // What a sync wrote since the read goes first.
        final read = encodeBoard(saved);
        final drawn = shown;
        shown = (await changeBoard(
          storage,
          saved.id,
          (now) => now == null || encodeBoard(now) == read ? drawn : now,
        ))!;
        widget.vault.restoreWriteMarkers(
          boardPath(saved.id),
          stale: false,
          pendingSync: true,
        );
        hash = await storage.hash(boardPath(saved.id));
      }
      if (!hadFile) shown = _seeded(shown);
      board = shown;
      if (mounted) setState(() => busy = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          loadError = e;
        });
      }
    }
  }

  Future<Board> canvasBoard(Board saved) async {
    if (saved.extra['legacy_canvas_migrated'] == true ||
        saved.cards.isNotEmpty ||
        saved.frames.isNotEmpty ||
        saved.edges.isNotEmpty) {
      return saved;
    }
    final fallback = await readBoard(
      widget.vault.storage,
      '${widget.entity.id}-wb',
    );
    if (fallback == null) return saved;
    return Board.fromJson({
      ...saved.toJson(),
      'schema': 2,
      'legacy_canvas_migrated': true,
      'cards': fallback.cards.map((c) => c.toJson()).toList(),
      'frames': fallback.frames.map((f) => f.toJson()).toList(),
      'edges': fallback.edges.map((e) => e.toJson()).toList(),
      'viewport': fallback.viewport.toJson(),
    });
  }

  Future<void> select(String value) async {
    if (busy || value == layout) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => busy = true);
    try {
      await flush?.call();
      flush = null;
      final storage = widget.vault.storage;
      final saved = await readBoard(storage, widget.entity.id);
      final current =
          saved ??
          Board(
            id: widget.entity.id,
            title: widget.entity.title,
            scopeEntity: widget.entity.id,
          );
      Board shownAs(Board board) =>
          Board.fromJson({...board.toJson(), 'schema': 2, 'layout': value});
      var next = shownAs(current);
      // W66.C3b: switching the view of a board with no file is not an edit;
      // the first real change writes the file with this layout.
      if (saved != null) {
        next = (await changeBoard(
          storage,
          next.id,
          (now) => shownAs(now ?? current),
        ))!;
        widget.vault.restoreWriteMarkers(
          boardPath(next.id),
          stale: false,
          pendingSync: true,
        );
        hash = await storage.hash(boardPath(next.id));
      }
      final canvas = await canvasBoard(next);
      final shown = saved == null ? _seeded(canvas) : canvas;
      if (mounted) {
        setState(() {
          layout = value;
          board = shown;
        });
      }
    } catch (error, stack) {
      showError(messenger, 'change the view', error, stack: stack);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Board _seeded(Board base) {
    if (base.cards.isNotEmpty ||
        base.scopeEntity == null ||
        (childrenByParent(widget.index.notes)[widget.entity.id] ?? const [])
            .isEmpty) {
      return base;
    }
    final tree = treeBoardFor(base, widget.index);
    return Board.fromJson({
      ...base.toJson(),
      'schema': 2,
      'cards': [for (final c in tree.cards) c.toJson()],
      'edges': [for (final e in tree.edges) e.toJson()],
    });
  }

  static const _views = [
    // Surface: entityBoard
    (layout: 'columns', name: 'Kanban', icon: Icons.view_kanban_outlined),
    // Surface: boardGantt
    (layout: 'gantt', name: 'Gantt', icon: Icons.view_timeline_outlined),
    // Surface: boardTable
    (layout: 'table', name: 'Table', icon: Icons.table_chart_outlined),
    // Surface: whiteboard
    (layout: 'free', name: 'Whiteboard', icon: Icons.gesture),
  ];

  /// The views in one button: four icons leave a phone no room for the title.
  Widget _viewMenu() {
    final current = _views.firstWhere((view) => view.layout == layout);
    return MenuAnchor(
      builder: (context, menu, _) => IconButton(
        key: const ValueKey('board-view'),
        tooltip: 'View: ${current.name}',
        onPressed: busy ? null : () => menu.isOpen ? menu.close() : menu.open(),
        icon: Icon(current.icon),
      ),
      menuChildren: [
        for (final view in _views)
          MenuItemButton(
            leadingIcon: Icon(view.icon),
            trailingIcon: view.layout == layout
                ? const Icon(Icons.check)
                : null,
            onPressed: () => select(view.layout),
            child: Text(view.name),
          ),
      ],
    );
  }

  bool _leaving = false;

  /// Back from the whiteboard waits for its save, and asks when that failed.
  Future<void> _leaveWhiteboard() async {
    if (_leaving) return;
    _leaving = true;
    try {
      await flush?.call();
    } catch (_) {
      if (!mounted) return;
      if (!await confirmLeavingUnsavedBoard(context)) {
        _leaving = false;
        return;
      }
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: layout != 'free',
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _leaveWhiteboard();
    },
    child: _screen(context),
  );

  Widget _screen(BuildContext context) => Scaffold(
    // The view switch sits in the app bar, icon-only, so the board keeps
    // the whole body (compact layout: no control row of its own).
    appBar: AppBar(
      title: Text('${widget.entity.title} Board'),
      actions: [
        // A whiteboard shows pages, not tasks.
        if (board != null && layout != 'free')
          IconButton(
            key: const ValueKey('board-filter'),
            tooltip: 'Filter and group',
            isSelected: boardViewActive(_view),
            onPressed: busy ? null : _filter,
            icon: const Icon(Icons.filter_list),
          ),
        if (board != null)
          Padding(
            padding: const EdgeInsets.only(right: kSpace8),
            child: MediaQuery.sizeOf(context).width < 600
                ? _viewMenu()
                : SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: [
                      for (final view in _views)
                        ButtonSegment(
                          value: view.layout,
                          icon: Icon(view.icon),
                          tooltip: view.name,
                        ),
                    ],
                    selected: {layout},
                    onSelectionChanged: busy
                        ? null
                        : (value) => select(value.single),
                  ),
          ),
      ],
    ),
    body: loadError != null && board == null
        ? AppEmptyState.error(
            title: 'This board could not be opened',
            hint:
                'Its file may be damaged or not reachable now. '
                'Your pages and tasks are not changed.',
            details: '$loadError',
            primaryAction: FilledButton(
              key: const ValueKey('board-retry'),
              onPressed: () {
                setState(() {
                  busy = true;
                  loadError = null;
                });
                load();
              },
              child: const Text('Retry'),
            ),
          )
        : board == null
        ? const Center(child: LoadingIndicator())
        : Column(
            children: [
              Expanded(
                child: layout != 'free'
                    ? EntityBoard(
                        key: ValueKey('board-$layout'),
                        gantt: layout == 'gantt',
                        table: layout == 'table',
                        folds: _folds,
                        view: _view,
                        onIndex: (index) => _index = index,
                        boardId: widget.entity.id,
                        embedded: true,
                        entity: widget.entity,
                        vault: widget.vault,
                        index: _index,
                        setStatus: widget.setStatus,
                        mutateNote: widget.mutateNote,
                        addToNote: widget.addToNote,
                        refreshIndex: widget.refreshIndex,
                        githubClient: widget.githubClient,
                        githubTools: widget.githubTools,
                        onOpenUrl: widget.onOpenUrl,
                        onOpenPath: widget.onOpenPath,
                        onOpenRepoFiles: widget.onOpenRepoFiles,
                        onTaskAdded: widget.onTaskAdded,
                      )
                    : Whiteboard(
                        key: ValueKey(layout),
                        board: board!,
                        initialHash: hash,
                        storage: widget.vault.markedStorage,
                        index: _index,
                        embedded: true,
                        registerFlush: (callback) => flush = callback,
                        deviceId: widget.deviceId,
                        imageResolver: widget.imageResolver,
                        onAddPicture: widget.onAddPicture,
                        prefs: widget.prefs,
                        onPrefs: widget.onPrefs,
                        onOpenPath: widget.onOpenPath,
                      ),
              ),
            ],
          ),
  );
}
