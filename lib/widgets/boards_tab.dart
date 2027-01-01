// Surface: libraryBoards
import 'dart:async';
import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/error_text.dart';
import 'package:anthorum_ui/github_client.dart';
import '../board_kinds.dart';
import '../github/github_projects.dart';
import '../index_views.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'board_change.dart';
import 'board_removal.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'whiteboard.dart';

/// Lets the Library FAB menu start a new board on the Boards tab (W67.A2-5).
class BoardsTabController {
  VoidCallback? newWhiteboard;
  VoidCallback? newProjectBoard;
}

// Frame: w64_whiteboard
class BoardsTab extends StatefulWidget {
  const BoardsTab({
    super.key,
    required this.storage,
    required this.index,
    this.imageResolver,
    this.onOpenPath,
    this.onOpenColumns,
    this.githubClient,
    this.deviceId = 'unknown',
    this.controller,
    this.prefs = const {},
    this.onPrefs,
  });
  final BoardsTabController? controller;

  /// See [Whiteboard.prefs].
  final Map<String, String> prefs;
  final ValueChanged<Map<String, String>>? onPrefs;
  final Future<GitHubClient> Function()? githubClient;
  final void Function(BuildContext, Board)? onOpenColumns;
  final String deviceId;
  final VaultStorage storage;
  final VaultIndex? index;
  final Future<Uint8List?> Function(String)? imageResolver;
  final ValueChanged<String>? onOpenPath;
  @override
  State<BoardsTab> createState() => _BoardsTabState();
}

class _BoardsTabState extends State<BoardsTab> {
  @override
  void initState() {
    super.initState();
    unawaited(_load());
    widget.controller?.newWhiteboard = _newWhiteboard;
    widget.controller?.newProjectBoard = widget.githubClient == null
        ? null
        : newProjectBoard;
  }

  @override
  void dispose() {
    // On a vault switch the next Boards tab is there before this one leaves.
    if (widget.controller?.newWhiteboard == _newWhiteboard) {
      widget.controller?.newWhiteboard = null;
      widget.controller?.newProjectBoard = null;
    }
    super.dispose();
  }

  void _newWhiteboard() {
    final id = 'wb-${DateTime.now().microsecondsSinceEpoch}';
    // Two rows with one name cannot be told apart in a menu or a question.
    final taken = {for (final board in _rows) boardRowTitle(board)};
    var title = 'Whiteboard';
    for (var n = 2; taken.contains(title); n++) {
      title = 'Whiteboard $n';
    }
    open(Board(id: id, title: title, layout: 'free'), create: true);
  }

  /// The board files read last, null before the first time; [_broken] could
  /// not be read.
  List<Board>? _saved;
  List<String> _broken = const [];
  Object? _error;
  int _reads = 0;

  /// What the list shows, from the files and the index.
  List<Board> _rows = const [];
  Map<String, ({int tasks, int issues, int children})> counts = {};
  Map<String, NoteRef> _byId = const {};
  final hashes = <String, String>{};
  // Row id -> board files behind that row (empty for an entity-only row).
  final files = <String, List<Board>>{};

  /// The state of the index that [_rows] show; it is changed in place.
  int? _revision;

  @override
  void didUpdateWidget(BoardsTab old) {
    super.didUpdateWidget(old);
    if (!identical(old.storage, widget.storage)) {
      _saved = null;
      unawaited(_load());
    } else if (!identical(old.index, widget.index) ||
        _revision != widget.index?.viewsRevision) {
      _group();
      // What changed the index, a sync for example, may have brought boards.
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final read = ++_reads;
    final storage = widget.storage;
    try {
      final saved = <Board>[];
      final broken = <String>[];
      final found = <String, String>{};
      for (final entry in await storage.list(path: 'boards')) {
        if (entry.isDirectory || !entry.path.endsWith('.board.json')) continue;
        try {
          final text = await storage.readText(entry.path);
          final board = parseBoard(text);
          found[board.id] = sha256.convert(utf8.encode(text)).toString();
          saved.add(board);
        } catch (error, stack) {
          unawaited(AppLog.instance?.record('open a board', error, stack));
          broken.add(entry.path);
        }
      }
      if (!mounted || read != _reads) return;
      setState(() {
        _saved = saved;
        // With the rows: a new hash beside an old row would let an edit of the
        // old board go over the new one.
        hashes.addAll(found);
        _broken = broken..sort();
        _error = null;
        _group();
      });
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('load the boards', error, stack));
      if (!mounted || read != _reads) return;
      // Once: every change of the vault reads the boards again.
      if (_error == null && _saved != null) {
        showSnack(context, 'The boards could not be read again');
      }
      setState(() => _error = error);
    }
  }

  /// Makes the rows of [_saved]: a page's boards become the one row of that
  /// page.
  void _group() {
    _revision = widget.index?.viewsRevision;
    final saved = _saved;
    if (saved == null) return;
    files.clear();
    // Its row opens only the board itself, so a copy gets a row of its own.
    final copies = saved.where(isBoardCopy).toList();
    // A family tree lives behind its person's Family tree action; listed
    // here it read as an empty board named after the person (J-007). A build
    // without that extension has no such action, so there it is listed.
    final boards = [
      for (final board in saved)
        if (!isBoardCopy(board) && boardKindOf(board) == null) board,
    ];
    for (final board in [...boards, ...copies]) {
      files[board.id] = [board];
    }
    final index = widget.index;
    final rows = <Board>[];
    final taken = <Board>{};
    counts = index == null ? {} : boardCounts(index);
    _byId = {for (final note in index?.notes ?? <NoteRef>[]) note.id: note};
    if (index != null) {
      final children = childrenByParent(index.notes);
      final owners = boardEntityIds(index);
      final byPage = <String, List<Board>>{};
      for (final board in boards) {
        for (final page in {
          ?board.scopeEntity,
          if (board.scopeExtra['github_project'] is! Map) board.id,
        }) {
          (byPage[page] ??= []).add(board);
        }
      }
      for (final entity in index.notes) {
        final scoped = [
          for (final board in byPage[entity.id] ?? const <Board>[])
            if (!taken.contains(board)) board,
        ];
        if (scoped.isEmpty &&
            (structuralNoteKinds.contains(entity.kind) ||
                !owners.contains(entity.id) &&
                    (children[entity.id]?.isEmpty ?? true))) {
          continue;
        }
        taken.addAll(scoped);
        final rowId =
            scoped.where((b) => b.id == entity.id).firstOrNull?.id ??
            scoped.where((b) => b.id != '${entity.id}-wb').firstOrNull?.id ??
            entity.id;
        files[rowId] = scoped;
        rows.add(Board(id: rowId, title: entity.title, scopeEntity: entity.id));
      }
    }
    _rows = [
      for (final board in boards)
        if (!taken.contains(board)) board,
      ...rows,
      ...copies,
    ]..sort((a, b) => boardRowTitle(a).compareTo(boardRowTitle(b)));
  }

  static String _count(int n, String one, [String? many]) =>
      '$n ${n == 1 ? one : many ?? '${one}s'}';

  String _countSubtitle(({int tasks, int issues, int children})? count) {
    final tasks = count?.tasks ?? 0;
    final issues = count?.issues ?? 0;
    final children = count?.children ?? 0;
    return [
      _count(tasks, 'task'),
      _count(issues, 'issue'),
      _count(children, 'child', 'children'),
    ].join(' · ');
  }

  /// Whether a row is a drawing of its own; the others open as a page's or a
  /// GitHub project's board of tasks.
  bool _drawn(Board board) =>
      isBoardCopy(board) ||
      (board.scopeEntity == null &&
          board.scopeExtra['github_project'] is! Map &&
          !const {'columns', 'gantt', 'table'}.contains(board.layout));

  String _word(Board board) => _drawn(board) ? 'whiteboard' : 'board';

  Future<void> _rename(Board board) async {
    final controller = TextEditingController(text: board.title);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Rename ${_word(board)}'),
        content: Semantics(
          label: 'Name',
          child: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(border: kFieldBorder),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ValueListenableBuilder(
            valueListenable: controller,
            builder: (context, value, _) => FilledButton(
              onPressed: value.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(context, value.text.trim()),
              child: const Text('Rename'),
            ),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || name == board.title) return;
    if (!mounted) return;
    await guarded(
      context,
      'rename the ${_word(board)}',
      () => changeBoard(
        widget.storage,
        board.id,
        // The list may be older than the file.
        (now) => Board.fromJson({...(now ?? board).toJson(), 'title': name}),
      ),
    );
    if (mounted) unawaited(_load());
  }

  /// Deletes only the board file(s) behind the row, never the entity or tasks.
  Future<void> _delete(Board board) async {
    final storage = widget.storage;
    final behind = files[board.id] ?? const <Board>[];
    final title = boardRowTitle(board);
    final own = boardOwnContent(behind);
    final ok = await showConfirmDialog(
      context,
      title: 'Delete ${_word(board)}?',
      message:
          'Deletes the ${_word(board)} layout of "$title"'
          '${own.isEmpty ? '' : ', with $own'}. '
          'Pages and tasks stay, and Older versions keeps a copy.',
      confirmLabel: 'Delete ${_word(board)}',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await guarded(context, 'delete the ${_word(board)}', () async {
      final gone = await deleteBoardFiles(storage, behind.map((b) => b.id));
      if (mounted) {
        showUndoSnack(
          context,
          'Deleted ${_word(board)} $title',
          () => _putBack(storage, gone),
          duration: const Duration(seconds: 10),
        );
      }
      return true;
    });
    if (mounted) unawaited(_load());
  }

  Future<void> _putBack(
    VaultStorage storage,
    Map<String, Uint8List> gone,
  ) async {
    if (!mounted) return restoreBoardFiles(storage, gone);
    await guarded(
      context,
      'put the board back',
      () => restoreBoardFiles(storage, gone),
    );
    if (mounted) unawaited(_load());
  }

  Widget _menu(Board board) {
    final hasFile = (files[board.id] ?? const <Board>[]).isNotEmpty;
    final canRename = board.scopeEntity == null || isBoardCopy(board);
    return PopupMenuButton<String>(
      key: ValueKey('board-menu-${board.id}'),
      tooltip: '${_drawn(board) ? 'Whiteboard' : 'Board'} actions',
      onSelected: (value) =>
          value == 'rename' ? _rename(board) : _delete(board),
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'rename',
          enabled: canRename,
          child: Text(
            canRename ? 'Rename' : 'Rename (rename its page instead)',
          ),
        ),
        PopupMenuItem(
          value: 'delete',
          enabled: hasFile,
          child: Text(
            hasFile
                ? 'Delete ${_word(board)}'
                : 'Remove (no board file; listed for its tasks or children)',
          ),
        ),
      ],
    );
  }

  Future<void> open(Board board, {bool create = false}) async {
    if (create) {
      final made = await guarded(context, 'add the ${_word(board)}', () async {
        await writeBoard(widget.storage, board);
        hashes[board.id] = await widget.storage.hash(boardPath(board.id));
        return true;
      });
      if (!made) return;
    }
    // The board screens go by the page and would open the board itself.
    if (!_drawn(board)) {
      if (mounted) widget.onOpenColumns?.call(context, board);
      return;
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Whiteboard(
          board: board,
          initialHash: hashes[board.id],
          deviceId: widget.deviceId,
          storage: widget.storage,
          index: widget.index,
          imageResolver: widget.imageResolver,
          onOpenPath: widget.onOpenPath,
          prefs: widget.prefs,
          onPrefs: widget.onPrefs,
        ),
      ),
    );
    if (mounted) unawaited(_load());
  }

  Future<void> newProjectBoard() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final projects = await GitHubProjects(
        await widget.githubClient!(),
      ).fetchProjectsFromGitHub();
      if (!mounted) return;
      final project = await showDialog<GitHubProject>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Choose a GitHub project'),
          children: [
            for (final project in projects)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, project),
                child: Text(
                  '${project.owner} · ${project.title} (#${project.number})',
                ),
              ),
            if (projects.isEmpty)
              const Padding(
                padding: EdgeInsets.all(kSpace16),
                child: Text('No projects found'),
              ),
          ],
        ),
      );
      if (project == null || !mounted) return;
      await open(
        Board(
          id: 'github-${DateTime.now().microsecondsSinceEpoch}',
          title: project.title,
          scopeExtra: {
            'github_project': {
              'owner': project.owner,
              'number': project.number,
            },
          },
        ),
        create: true,
      );
      if (mounted) unawaited(_load());
    } catch (error, stack) {
      showError(messenger, 'load your GitHub projects', error, stack: stack);
    }
  }

  /// A board whose file can't be read keeps a row, or it would seem gone.
  Widget _brokenRow(String path) {
    final id = path.split('/').last.replaceFirst('.board.json', '');
    return ListTile(
      key: ValueKey('board-broken-$id'),
      leading: Icon(
        AppIcons.warning,
        color: Theme.of(context).colorScheme.error,
      ),
      title: Text(_byId[id]?.title ?? id),
      subtitle: const Text(
        'This board file is damaged and could not be read. '
        'Older versions may have a good copy.',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_error case final error? when _saved == null) {
      return AppEmptyState.error(
        title: 'Could not load the boards',
        hint: errorCause(error) ?? 'Try again.',
        details: '$error',
        primaryAction: FilledButton(
          onPressed: () {
            setState(() => _error = null);
            unawaited(_load());
          },
          child: const Text('Try again'),
        ),
      );
    }
    if (_saved == null) return const Center(child: LoadingIndicator());
    if (_rows.isEmpty && _broken.isEmpty) {
      return const AppEmptyState(
        icon: Icons.dashboard_outlined,
        title: 'No boards yet',
        hint: 'Whiteboards and task boards show here.',
      );
    }
    // A column, not a lazy list: board rows are cheap and all must exist.
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: EdgeInsets.only(
          right: listEndInset(box.maxWidth),
          bottom: kFabClearance,
        ),
        child: Column(
          children: [
            for (final path in _broken) _brokenRow(path),
            for (final board in _rows)
              ListTile(
                leading: board.scopeEntity == null
                    ? null
                    : Icon(
                        iconForKind(_byId[board.scopeEntity]?.kind ?? 'note'),
                      ),
                title: Text(boardRowTitle(board)),
                subtitle: Text(
                  board.scopeEntity != null &&
                          !isBoardCopy(board) &&
                          widget.index != null
                      ? _countSubtitle(counts[board.scopeEntity!])
                      : _count(board.cards.length, 'card'),
                ),
                trailing: _menu(board),
                onTap: () => open(board),
              ),
          ],
        ),
      ),
    );
  }
}
