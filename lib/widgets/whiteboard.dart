import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:anthorum_core/table.dart' show DatabaseView;
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:anthorum_core/safe_file_name.dart' show exportFileStem;
import 'package:anthorum_core/anthorum_core.dart';

import '../board_pdf.dart';
import '../anthorum_assets.dart';
import '../diagnostics/app_log.dart';
import '../github/github_client.dart';
import '../github/github_projects.dart';
import '../lab_results.dart';
import '../table/database_controller.dart';
import '../table/database_view_store.dart';
import 'board_removal.dart';
import 'constants.dart';
import 'dialogs.dart';
import 'edge_bar.dart';
import 'entity_tree.dart';
import 'family_life_lines.dart';
import 'family_marks.dart';
import 'family_table.dart';
import 'family_tree_view.dart';
import 'family_year_ruler.dart';
import 'note_picker_sheet.dart';
import 'app_icons.dart';
import 'snack.dart';
import 'edge_marks.dart';
import 'ds/app_empty_state.dart';
import 'ds/page_header.dart' show BarTitle;
import 'ds/app_sheet.dart';
import 'loading.dart';
import 'whiteboard_export.dart';
import 'whiteboard_find.dart';
import 'whiteboard_frames.dart';
import 'whiteboard_history.dart';
import 'whiteboard_colors.dart';
import 'whiteboard_ink.dart';
import 'whiteboard_names.dart';
import 'whiteboard_pictures.dart';
import 'whiteboard_selection.dart';
import 'whiteboard_selection_bar.dart';
import 'whiteboard_shapes.dart';

String boardNotePreview(String source, {String? title}) {
  final text = source.trimLeft();
  final header = RegExp(
    r'^#show: (?:tylog|anthorum)\.note',
    multiLine: true,
  ).firstMatch(text);
  var body = 0;
  if (header != null) {
    // Skip the whole header call, which usually spans several lines; quoted
    // values may contain parentheses.
    var depth = 0;
    var quoted = false;
    for (
      var i = text.indexOf('(', header.start);
      i >= 0 && i < text.length;
      i++
    ) {
      final c = text[i];
      if (quoted) {
        if (c == '\\') {
          i++;
        } else if (c == '"') {
          quoted = false;
        }
      } else if (c == '"') {
        quoted = true;
      } else if (c == '(') {
        depth++;
      } else if (c == ')' && --depth == 0) {
        body = i + 1;
        break;
      }
    }
  }
  return text
      .substring(body)
      .split('\n')
      .skipWhile((line) => line.trim().isEmpty || line.startsWith('#import '))
      // A card shows its title already: drop heading markers and a first heading that repeats it.
      .map((line) => line.replaceFirst(RegExp(r'^=+\s+'), ''))
      .skipWhile((line) => line.trim().isEmpty || line.trim() == title)
      .map(_plainLine)
      .join('\n')
      .trimLeft();
}

/// A preview line without Typst markup: `#tylog.ref-note("id")[Card]` shows
/// as `Card`, other calls without content go, and list markers are dropped.
String _plainLine(String line) {
  const call = r'#[A-Za-z_][\w.-]*\((?:"(?:[^"\\]|\\.)*"|[^()"])*\)';
  return line
      .replaceAllMapped(RegExp('$call\\[([^\\]]*)\\]'), (m) => m[1]!)
      .replaceAll(RegExp(call), '')
      .replaceFirst(RegExp(r'^\s*[-+]\s+'), '')
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .trimRight();
}

/// Lets the Library FAB menu start a new board on the Boards tab (W67.A2-5).
class BoardsTabController {
  VoidCallback? newWhiteboard;
  VoidCallback? newProjectBoard;
}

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
    open(Board(id: id, title: 'Whiteboard', layout: 'free'), create: true);
  }

  late Future<List<Board>> boards = load();
  Map<String, ({int tasks, int issues, int children})> counts = {};
  final hashes = <String, String>{};
  // Row id -> board files behind that row (empty for an entity-only row).
  final files = <String, List<Board>>{};
  Future<List<Board>> load() async {
    files.clear();
    final entries = await widget.storage.list(path: 'boards');
    final result = <Board>[];
    for (final entry in entries) {
      if (!entry.isDirectory && entry.path.endsWith('.board.json')) {
        try {
          final text = await widget.storage.readText(entry.path);
          final board = parseBoard(text);
          hashes[board.id] = sha256.convert(utf8.encode(text)).toString();
          result.add(board);
        } catch (_) {
          /* Keep other boards accessible. */
        }
      }
    }
    // Its row opens only the board itself, so a copy gets a row of its own.
    final copies = result.where(isBoardCopy).toList();
    result.removeWhere(isBoardCopy);
    // A family tree lives behind its person's Family tree action; listed
    // here it read as an empty board named after the person (J-007).
    result.removeWhere(isFamilyBoard);
    for (final board in [...result, ...copies]) {
      files[board.id] = [board];
    }
    final index = widget.index;
    counts = index == null ? {} : boardCounts(index);
    if (index != null) {
      final children = childrenByParent(index.notes);
      final owners = boardEntityIds(index);
      for (final entity in index.notes) {
        final scoped = result
            .where(
              (board) =>
                  board.scopeEntity == entity.id ||
                  (board.id == entity.id &&
                      board.scopeExtra['github_project'] is! Map),
            )
            .toList();
        if (scoped.isEmpty && structuralNoteKinds.contains(entity.kind)) {
          continue;
        }
        if (scoped.isEmpty &&
            !owners.contains(entity.id) &&
            (children[entity.id]?.isEmpty ?? true)) {
          continue;
        }
        result.removeWhere((board) => scoped.contains(board));
        final rowId =
            scoped.where((b) => b.id == entity.id).firstOrNull?.id ??
            scoped.where((b) => b.id != '${entity.id}-wb').firstOrNull?.id ??
            entity.id;
        files[rowId] = scoped;
        result.add(
          Board(id: rowId, title: entity.title, scopeEntity: entity.id),
        );
      }
    }
    return [...result, ...copies]
      ..sort((a, b) => boardRowTitle(a).compareTo(boardRowTitle(b)));
  }

  String _countSubtitle(({int tasks, int issues, int children})? count) {
    final tasks = count?.tasks ?? 0;
    final issues = count?.issues ?? 0;
    final children = count?.children ?? 0;
    return '$tasks tasks · $issues issues · '
        "$children ${children == 1 ? 'child' : 'children'}";
  }

  Future<void> _rename(Board board) async {
    final controller = TextEditingController(text: board.title);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename board'),
        content: Semantics(
          label: 'Board name',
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
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || name == board.title) return;
    try {
      await writeBoard(
        widget.storage,
        Board.fromJson({...board.toJson(), 'title': name}),
      );
    } catch (e) {
      if (mounted) showSnack(context, 'Could not rename board: $e');
    }
    if (mounted) {
      setState(() {
        boards = load();
      });
    }
  }

  /// Deletes only the board file(s) behind the row, never the entity or tasks.
  Future<void> _delete(Board board) async {
    final storage = widget.storage;
    final behind = files[board.id] ?? const <Board>[];
    final title = boardRowTitle(board);
    final own = boardOwnContent(behind);
    final ok = await showConfirmDialog(
      context,
      title: 'Delete board?',
      message:
          'Deletes the board layout of "$title"'
          '${own.isEmpty ? '' : ', with $own'}. '
          'Notes and tasks stay, and Older versions keeps a copy.',
      confirmLabel: 'Delete board',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      final gone = await deleteBoardFiles(storage, behind.map((b) => b.id));
      if (mounted) {
        showUndoSnack(
          context,
          'Deleted board $title',
          () => _putBack(storage, gone),
          duration: const Duration(seconds: 10),
        );
      }
    } catch (e) {
      if (mounted) showSnack(context, 'Could not delete board: $e');
    }
    if (mounted) {
      setState(() {
        boards = load();
      });
    }
  }

  Future<void> _putBack(
    VaultStorage storage,
    Map<String, Uint8List> gone,
  ) async {
    try {
      await restoreBoardFiles(storage, gone);
    } catch (e) {
      if (mounted) showSnack(context, 'Could not put the board back: $e');
    }
    if (mounted) {
      setState(() {
        boards = load();
      });
    }
  }

  Widget _menu(Board board) {
    final hasFile = (files[board.id] ?? const <Board>[]).isNotEmpty;
    final canRename = board.scopeEntity == null || isBoardCopy(board);
    return PopupMenuButton<String>(
      key: ValueKey('board-menu-${board.id}'),
      tooltip: 'Board actions',
      onSelected: (value) =>
          value == 'rename' ? _rename(board) : _delete(board),
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'rename',
          enabled: canRename,
          child: Text(
            canRename ? 'Rename' : 'Rename (rename the entity instead)',
          ),
        ),
        PopupMenuItem(
          value: 'delete',
          enabled: hasFile,
          child: Text(
            hasFile
                ? 'Delete board'
                : 'Remove (no board file; listed for its tasks or children)',
          ),
        ),
      ],
    );
  }

  Future<void> open(Board board, {bool create = false}) async {
    if (create) {
      await writeBoard(widget.storage, board);
      hashes[board.id] = await widget.storage.hash(boardPath(board.id));
    }
    // The board screens go by the page and would open the board itself.
    if (!isBoardCopy(board) &&
        (board.scopeEntity != null ||
            board.scopeExtra['github_project'] is Map ||
            const {'columns', 'gantt', 'table'}.contains(board.layout))) {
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
    if (mounted) {
      setState(() {
        boards = load();
      });
    }
  }

  Future<void> newProjectBoard() async {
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
      if (mounted) {
        setState(() {
          boards = load();
        });
      }
    } catch (error) {
      if (mounted) {
        showSnack(context, 'Could not load GitHub projects: $error');
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: FutureBuilder<List<Board>>(
          future: boards,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Text('Could not load boards: ${snapshot.error}');
            }
            if (!snapshot.hasData) {
              return const Center(child: LoadingIndicator());
            }
            final byId = {
              for (final note in widget.index?.notes ?? <NoteRef>[])
                note.id: note,
            };

            if (snapshot.data!.isEmpty) {
              return const AppEmptyState(
                icon: Icons.dashboard_outlined,
                title: 'No boards yet',
                hint: 'Boards you add show here.',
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
                    for (final board in snapshot.data!)
                      ListTile(
                        leading: board.scopeEntity == null
                            ? null
                            : Icon(
                                iconForKind(
                                  byId[board.scopeEntity]?.kind ?? 'note',
                                ),
                              ),
                        title: Text(boardRowTitle(board)),
                        subtitle: Text(
                          board.scopeEntity != null &&
                                  !isBoardCopy(board) &&
                                  widget.index != null
                              ? _countSubtitle(counts[board.scopeEntity!])
                              : '${board.layout} · ${board.cards.length} cards',
                        ),
                        trailing: _menu(board),
                        onTap: () => open(board),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ],
  );
}

/// Asked on Back when the last change of a board could not be written.
Future<bool> confirmLeavingUnsavedBoard(BuildContext context) =>
    showConfirmDialog(
      context,
      title: 'Leave without saving?',
      message: 'The board could not be saved. Your last change will be lost.',
      cancelLabel: 'Stay',
      confirmLabel: 'Leave without saving',
      destructive: true,
    );

Future<void> openEntityWhiteboard(
  BuildContext context, {
  required VaultStorage storage,
  required VaultIndex? index,
  required String entityId,
  required String title,
  Future<Uint8List?> Function(String)? imageResolver,
  ValueChanged<String>? onOpenPath,
  String deviceId = 'unknown',
}) async {
  final id = '$entityId-wb';
  final path = boardPath(id);
  late Board board;
  String? hash;
  if (await storage.exists(path)) {
    final text = await storage.readText(path);
    board = parseBoard(text);
    hash = sha256.convert(utf8.encode(text)).toString();
  } else {
    // Created in memory; the first real edit writes the file.
    board = Board(id: id, title: title, layout: 'free', scopeEntity: entityId);
    hash = null;
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => Whiteboard(
        board: board,
        initialHash: hash,
        deviceId: deviceId,
        storage: storage,
        index: index,
        imageResolver: imageResolver,
        onOpenPath: onOpenPath,
      ),
    ),
  );
}

/// The family tree of [board]'s scope entity as a free board (W67.A2-2).
Board treeBoardFor(Board board, VaultIndex? index) {
  final layout = layoutTree(
    board.scopeEntity!,
    childrenByParent(index?.notes ?? []),
  );
  return Board(
    id: board.id,
    title: board.title,
    layout: 'free',
    cards: [
      for (final entry in layout.positions.entries)
        BoardCard(
          id: entry.key,
          type: 'entity',
          ref: entry.key,
          x: entry.value.x,
          y: entry.value.y,
        ),
    ],
    edges: [
      for (var i = 0; i < layout.edges.length; i++)
        BoardEdge(
          id: 'tree-$i',
          from: layout.edges[i].from,
          to: layout.edges[i].to,
        ),
    ],
  );
}

class Whiteboard extends StatefulWidget {
  const Whiteboard({
    super.key,
    required this.board,
    required this.storage,
    required this.index,
    this.imageResolver,
    this.onOpenPath,
    this.initialHash,
    this.deviceId = 'unknown',
    this.embedded = false,
    this.registerFlush,
    this.onSharePdf,
    this.printCompile,
    this.printFiles,
    this.onAddPicture,
    this.prefs = const {},
    this.onPrefs,
  });

  /// Per-device view settings (the vault registry's), and where to keep the
  /// ones changed here.
  final Map<String, String> prefs;
  final ValueChanged<Map<String, String>>? onPrefs;

  /// Asks for a picture of a family tree's person and writes it on their page;
  /// gives its path, or null when there is none.
  final Future<String?> Function(NoteRef person)? onAddPicture;

  /// Hands the printed PDF to the platform share sheet (default: share_plus).
  final Future<void> Function(String name, Uint8List pdf)? onSharePdf;
  final Future<Uint8List> Function({
    required String source,
    required Map<String, Uint8List> files,
    String paper,
  })?
  printCompile;
  final Future<Map<String, Uint8List>> Function()? printFiles;
  final bool embedded;
  final void Function(Future<void> Function())? registerFlush;
  final String? initialHash;
  final String deviceId;
  final Board board;
  final VaultStorage storage;
  final VaultIndex? index;
  final Future<Uint8List?> Function(String)? imageResolver;
  final ValueChanged<String>? onOpenPath;
  @override
  State<Whiteboard> createState() => _WhiteboardState();
}

class _WhiteboardState extends State<Whiteboard>
    implements BoardSelectionHost, BoardPictureBytes {
  static const origin = 50000.0;
  @override
  late Board board = _drawn(widget.board);

  /// A family tree saved before 0.47.0 can have a small step in the line to
  /// an only child; it is drawn straight, and saved so with the next edit.
  static Board _drawn(Board saved) =>
      isFamilyBoard(saved) ? straightFamilyLines(saved) : saved;
  late final TransformationController transform;
  Timer? timer;
  Future<void> writes = Future.value();
  String? savedHash;
  late Future<void> hashReady;
  bool saveFailed = false;
  int generation = 0;
  bool leaving = false;
  @override
  final selection = BoardSelection();
  final history = BoardHistory();
  late final pen = BoardPen(widget.prefs, widget.onPrefs);
  late final colors = BoardColors(pen);
  BoardMarquee? marquee;
  Offset _marqueeDown = Offset.zero;
  bool connecting = false;
  bool finding = false;
  final viewerKey = GlobalKey();
  final canvasFocus = FocusNode();
  Offset dragPosition = Offset.zero;
  Set<String> frameCardIds = {};
  Set<String> frameStrokeIds = {};

  /// A drag over empty board began on a selected stroke: it moves the
  /// selection instead of drawing a box.
  bool _strokeDrag = false;
  Size size = Size.zero;

  /// A generated family tree (FV.2): the vault's family of the scope person,
  /// shown in [familyView]. Any view but the default is drawn, not saved.
  late final FamilyTreeData? family =
      isFamilyBoard(widget.board) && widget.index != null
      ? familyOf(widget.board.scopeEntity!, widget.index!.notes)
      : null;
  FamilyView familyView = const FamilyView();
  late Board familyDefault = board;
  final familyBack = <String?>[];

  static const _hiddenCardParts = 'family.cards.hidden';

  /// What the tree's cards show; kept per device.
  late Set<FamilyCardPart> familyCards = () {
    final hidden = (widget.prefs[_hiddenCardParts] ?? '').split(',');
    return {
      for (final part in FamilyCardPart.values)
        if (!hidden.contains(part.name)) part,
    };
  }();

  void setFamilyCards(Set<FamilyCardPart> parts) {
    setState(() => familyCards = parts);
    widget.onPrefs?.call({
      _hiddenCardParts: [
        for (final part in FamilyCardPart.values)
          if (!parts.contains(part)) part.name,
      ].join(','),
    });
  }

  /// [board] with what a family tree's cards and lines say; never saved.
  Board get shownBoard => family == null
      ? board
      : familyDecorated(board, family!, parts: familyCards);

  void setFamilyView(FamilyView next, {bool remember = true}) {
    final data = family;
    if (data == null) return;
    if (remember && next.focus != familyView.focus) {
      familyBack.add(familyView.focus);
    }
    setState(() {
      if (familyView.isDefault) familyDefault = board;
      familyView = next;
      selection.clear();
      board = next.isDefault
          ? familyDefault
          : familyViewBoard(
              widget.board,
              data,
              next,
              home: widget.board.scopeEntity!,
            );
    });
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => fitNeverViewed(force: true),
    );
  }

  /// The table of the tree's people; its filter stays while the tree is open.
  DatabaseController? familyTableRows;
  late final familyTableViews = DatabaseViewStore(
    widget.storage,
    'family-${widget.board.scopeEntity!.replaceAll(RegExp(r'[^\w-]'), '-')}',
  );

  Future<void> showFamilyTable() async {
    final data = family!;
    final table = familyTableRows ??= DatabaseController(
      FamilyTableSource(
        familyTable(data, widget.board.scopeEntity!, widget.index!.notes),
      ),
    );
    await table.load();
    await familyTableViews.load();
    if (!mounted) return;
    final pictures = [
      for (final p in data.people)
        if (_person(p.id) case final person?) _pictureOf(person) else null,
    ];
    String? opened;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (page) => FamilyTablePage(
          title: board.title,
          controller: table,
          store: familyTableViews,
          pictureOf: pictures.every((path) => path == null)
              ? null
              : (row) => _personPicture(
                  data.people[row].id,
                  pictures[row],
                  radius: 16,
                ),
          onOpenPath: widget.onOpenPath == null
              ? null
              : (path) {
                  opened = path;
                  Navigator.of(page).pop();
                },
        ),
      ),
    );
    if (!mounted) return;
    if (opened case final path?) {
      Navigator.of(context).pop();
      widget.onOpenPath!(path);
      return;
    }
    final only = familyTableSliced(table)
        ? {for (final row in table.rows) data.people[row].id}
        : null;
    if (setEquals(only, familyView.only)) return;
    // A slice is of the whole tree, not of the people around one person.
    setFamilyView(
      only == null
          ? familyView.copyWith(only: () => null)
          : familyView.copyWith(focus: () => null, only: () => only),
    );
  }

  void clearFamilyTable() {
    familyTableRows
      ?..setSearch('')
      ..setQuickFilter(null)
      ..setView(const DatabaseView(id: 'all', name: 'All'));
    setFamilyView(familyView.copyWith(only: () => null));
  }

  String familyTitle(String id) => family?.titles[id] ?? id;

  /// Pictures added here, which [Whiteboard.index] does not have.
  final _addedPictures = <String, String>{};

  String? _pictureOf(NoteRef person) =>
      _addedPictures[person.id] ?? notePicture(person);

  NoteRef? _person(String id) =>
      widget.index?.notes.where((n) => n.id == id).firstOrNull;

  /// The menu of a person's card, or of their life line, which can only be
  /// opened from here ([open]).
  Future<void> familyMenu(String id, Offset at, {bool open = false}) async {
    final data = family!;
    final from = familyView.focus ?? widget.board.scopeEntity!;
    final person = _person(id);
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        at & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        if (open && person != null && widget.onOpenPath != null)
          const PopupMenuItem(
            key: Key('family-menu-open'),
            value: 'open',
            child: Text('Open page'),
          ),
        PopupMenuItem(
          key: const Key('family-menu-focus'),
          value: 'focus',
          enabled: id != familyView.focus,
          child: const Text('Focus here'),
        ),
        PopupMenuItem(
          key: const Key('family-menu-path'),
          value: 'path',
          enabled: id != from,
          child: Text('How are we related to ${familyTitle(from)}?'),
        ),
        if (person != null && widget.onAddPicture != null)
          PopupMenuItem(
            key: const Key('family-menu-picture'),
            value: 'picture',
            child: Text(
              _pictureOf(person) == null ? 'Add picture' : 'Change picture',
            ),
          ),
      ],
    );
    if (!mounted || choice == null) return;
    if (choice == 'open') {
      openCard(board.cards.firstWhere((c) => c.id == id));
    } else if (choice == 'picture') {
      final path = await widget.onAddPicture!(person!);
      if (path != null && mounted) {
        setState(() => _addedPictures[person.id] = path);
      }
    } else if (choice == 'focus') {
      setFamilyView(
        familyView.copyWith(
          focus: () => id,
          path: const [],
          pathFrom: () => null,
        ),
      );
    } else {
      final path = familyPath(data, from, id);
      setFamilyView(
        familyView.copyWith(
          path: path,
          pathFrom: () => path.isEmpty ? null : from,
        ),
      );
      if (mounted) {
        await showFamilyPath(
          context,
          from: from,
          path: path,
          titleOf: familyTitle,
          data: data,
        );
      }
    }
  }

  Widget familyLifeLines() {
    final (:shown, :faded) = familyShown(
      family!,
      familyView,
      home: widget.board.scopeEntity!,
    );
    return FamilyLifeLinesView(
      data: shown,
      faded: faded,
      onTap: (id, at) => familyMenu(id, at, open: true),
    );
  }

  Widget familyToolbar() {
    final home = widget.board.scopeEntity!;
    final focus = familyView.focus;
    return FamilyToolbar(
      view: familyView,
      titleOf: familyTitle,
      depths: focus == null ? (up: 0, down: 0) : familyDepths(family!, focus),
      onChanged: setFamilyView,
      onFilters: () => showFamilyFilters(
        context,
        data: family!,
        owner: focus ?? home,
        filter: familyView.filter,
        onChanged: (f) => setFamilyView(familyView.copyWith(filter: f)),
        cards: familyCards,
        onCards: setFamilyCards,
      ),
      onPath: () => showFamilyPath(
        context,
        from: familyView.pathFrom ?? home,
        path: familyView.path,
        titleOf: familyTitle,
        data: family,
      ),
      onTable: showFamilyTable,
      onClearTable: clearFamilyTable,
      onHome: focus == home
          ? null
          : () => setFamilyView(familyView.copyWith(focus: () => home)),
      // Back to the home person is what Home already does.
      onBack: familyBack.isEmpty || (familyBack.last == home && focus != home)
          ? null
          : () => setFamilyView(
              familyView.copyWith(focus: () => familyBack.removeLast()),
              remember: false,
            ),
    );
  }

  final imageFutures = <String, Future<Uint8List?>>{};
  final noteFutures = <String, Future<String>>{};
  final imageVersions = <String, Future<Uint8List?>>{};
  final noteVersions = <String, Future<String>>{};

  @override
  void didUpdateWidget(covariant Whiteboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index ||
        oldWidget.storage != widget.storage ||
        oldWidget.imageResolver != widget.imageResolver) {
      imageFutures.clear();
      noteFutures.clear();
    }
  }

  @override
  Future<Uint8List?> imageContent(String ref) =>
      imageFutures.putIfAbsent(ref, () async {
        try {
          final hash = await widget.storage
              .hash(ref)
              .catchError((_) => 'resolver');
          return await imageVersions.putIfAbsent(
            '$ref:$hash',
            () async =>
                await (widget.imageResolver?.call(ref) ??
                    widget.storage.readBytes(ref)),
          );
        } catch (_) {
          return null;
        }
      });

  Future<String> noteContent(NoteRef note) => noteFutures.putIfAbsent(
    '${note.id}:${note.path}:${note.contentHash ?? note.fingerprint}',
    () async {
      final hash = note.contentHash ?? await widget.storage.hash(note.path);
      return noteVersions.putIfAbsent(
        '${note.id}:${note.path}:$hash',
        () => widget.storage.readText(note.path),
      );
    },
  );

  /// A change of what is on the board: one step to undo, then saved. A drawn
  /// family view is not the saved board and keeps no steps.
  @override
  void change(Board next) {
    next = joinFrames(board, next);
    // An Undo snack outlives a left board: its change still goes to the file.
    if (!mounted) {
      board = next;
      return save();
    }
    if (familyView.isDefault) history.push(board, next);
    setState(() => board = next);
    scheduleSave();
  }

  /// The board as a drag found it: at its end cards join and leave frames.
  Board? _dragFrom;

  void _startDrag() {
    _dragFrom = board;
    if (familyView.isDefault) history.start(board);
  }

  void _endDrag() {
    setState(() {
      board = joinFrames(_dragFrom ?? board, board);
      history.end(board);
    });
    _dragFrom = null;
    scheduleSave();
  }

  bool get canUndo => familyView.isDefault && history.canUndo;
  bool get canRedo => familyView.isDefault && history.canRedo;

  void undo() {
    if (canUndo) _restore(history.undo(board)!);
  }

  void redo() {
    if (canRedo) _restore(history.redo(board)!);
  }

  void _restore(Board next) {
    setState(() {
      board = next;
      selection.prune(next);
    });
    scheduleSave();
  }

  bool get _adding {
    final keys = HardwareKeyboard.instance;
    return keys.isShiftPressed || keys.isControlPressed || keys.isMetaPressed;
  }

  void tapCard(String id) {
    canvasFocus.requestFocus();
    setState(
      () => selection.more || _adding
          ? selection.toggle(id, board)
          : selection.only(id, board),
    );
  }

  /// A tap on the board outside every card: on a pen stroke (no tool on) it
  /// selects the stroke, elsewhere it lets go of the selection.
  void _tapBoard(Offset global) {
    final hit = _strokeUnder(global);
    if (hit != null) return _tapStroke(hit);
    if (selection.isEmpty) return;
    canvasFocus.requestFocus();
    setState(selection.clear);
  }

  /// The pen stroke a tap at [global] means, when no tool is on.
  String? _strokeUnder(Offset global) {
    final box = viewerKey.currentContext?.findRenderObject() as RenderBox?;
    return box == null || pen.on || colors.on || connecting || family != null
        ? null
        : strokeAt(
            board,
            transform.toScene(box.globalToLocal(global)) -
                const Offset(origin, origin),
            6 / transform.value.getMaxScaleOnAxis(),
          );
  }

  void _tapStroke(String id) {
    canvasFocus.requestFocus();
    setState(
      () => selection.more || _adding
          ? selection.toggleStroke(id, board)
          : selection.onlyStroke(id, board),
    );
  }

  /// Where the finger or button went down on a card; a screen reader's tap
  /// has none and always means the card.
  Offset? _cardDown;

  void _tapOnCard(String id) {
    final at = _cardDown;
    _cardDown = null;
    final hit = at == null ? null : _strokeUnder(at);
    hit == null ? tapCard(id) : _tapStroke(hit);
  }

  @override
  void selectAll() {
    if (!_hasItems) return;
    setState(
      () => selection.all(
        board.cards.map((c) => c.id),
        strokeIds: board.strokes.map((s) => s.id),
        frameIds: board.frames.map((f) => f.id),
      ),
    );
  }

  bool get _hasItems =>
      board.cards.isNotEmpty ||
      board.frames.isNotEmpty ||
      board.strokes.isNotEmpty;

  @override
  void toggleSelectMore() => setState(() {
    if (selection.more) {
      selection.clear();
    } else {
      selection.more = true;
    }
  });

  void moveSelected(Offset delta) =>
      change(moveBoardItems(board, board, selection, delta));

  BoardClip _clip() =>
      BoardClip.of(board, selection.every, titleOf: _cardWords);

  void _addClip(BoardClip clip, Offset by) {
    final (next, ids) = clip.addTo(board, by, newId());
    change(next);
    setState(() => selection.take(next, ids));
  }

  @override
  void duplicateSelected() {
    if (selection.every.isNotEmpty) _addClip(_clip(), const Offset(24, 24));
  }

  @override
  void copySelected() {
    if (selection.every.isEmpty) return;
    final clip = BoardClip.copied = _clip();
    unawaited(Clipboard.setData(ClipboardData(text: clip.text)));
  }

  @override
  void initState() {
    super.initState();
    widget.registerFlush?.call(() async {
      _keepView();
      // A save that failed is tried again: the cause may be gone by now.
      if (timer != null || saveFailed) save();
      await writes;
      if (saveFailed) throw StateError('Whiteboard could not be saved');
    });
    hashReady = () async {
      savedHash = widget.initialHash;
      if (savedHash == null &&
          await widget.storage.exists(boardPath(board.id))) {
        savedHash = await widget.storage.hash(boardPath(board.id));
      }
    }();
    final v = readableViewport(
      boardViewFrom(widget.prefs[boardLookPref(board.id)]) ?? board.viewport,
    );
    transform = TransformationController(
      Matrix4.identity()
        ..translateByDouble(
          v.x.toDouble() - origin * v.zoom,
          v.y.toDouble() - origin * v.zoom,
          0,
          1,
        )
        ..scaleByDouble(
          v.zoom.toDouble(),
          v.zoom.toDouble(),
          v.zoom.toDouble(),
          1,
        ),
    );
    transform.addListener(viewportChanged);
    final neverViewed = v.x == 0 && v.y == 0 && v.zoom == 1;
    // A view the user left at a readable size is kept.
    if (_hasItems &&
        (neverViewed || (family != null && v.zoom < readableZoom))) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!openFamilyReadable() && neverViewed) fitNeverViewed();
      });
    }
  }

  /// The smallest zoom a card's name can be read at.
  static const readableZoom = 0.7;

  /// The cards a fitted view must show: all, or the people of a slice.
  List<BoardCard> get _fitCards {
    final only = familyView.only;
    final kept = only == null
        ? board.cards
        : board.cards.where((c) => only.contains(c.id)).toList();
    return kept.isEmpty ? board.cards : kept;
  }

  ({double minX, double minY, double maxX, double maxY, double fit}) _fit() {
    // What 'Fit to screen' counts; a family slice counts its people only.
    final Rect(left: minX, top: minY, right: maxX, bottom: maxY) = boardBounds(
      board,
      familyView.only == null ? null : {for (final c in _fitCards) c.id},
    )!;
    return (
      minX: minX,
      minY: minY,
      maxX: maxX,
      maxY: maxY,
      fit: math.min(
        (size.width - 2 * _fitPad) / (maxX - minX),
        (size.height - 2 * _fitPad) / (maxY - minY),
      ),
    );
  }

  static const _fitPad = 16.0;

  /// A family tree too big to read when fitted opens on its own person
  /// instead (FV.6); the whole tree is one tap away. False when it fits.
  bool openFamilyReadable() {
    if (!mounted || size.isEmpty || family == null) return false;
    final home = widget.board.scopeEntity!;
    if (!board.cards.any((c) => c.id == home)) return false;
    if (_fit().fit >= readableZoom) return false;
    setFamilyView(familyView.copyWith(focus: () => home), remember: false);
    return true;
  }

  /// A generated board is saved with the default viewport; open it on its cards.
  void fitNeverViewed({bool force = false}) {
    if (!mounted || size.isEmpty) return;
    final cs = _fitCards;
    if (!_hasItems) return;
    final (:minX, :minY, :maxX, :maxY, :fit) = _fit();
    if (minX >= 0 && minY >= 0 && maxX <= size.width && maxY <= size.height) {
      if (force) {
        transform.value = Matrix4.identity()
          ..translateByDouble(-origin, -origin, 0, 1);
      }
      return;
    }
    const pad = _fitPad;
    final focused = cs.where((c) => c.id == familyView.focus).firstOrNull;
    if (focused != null && fit < readableZoom) {
      // Names stay readable: centre the person, never past the tree's edges.
      const z = readableZoom;
      double place(double min, double max, double centre, double room) {
        final span = (max - min) * z;
        if (span <= room - 2 * pad) return (room - span) / 2 - min * z;
        return (room / 2 - centre * z).clamp(
          room - pad - max * z,
          pad - min * z,
        );
      }

      final top = (maxY - minY) * z <= size.height - 2 * pad
          ? pad - minY * z
          : place(minY, maxY, focused.y + focused.h / 2, size.height);
      transform.value = Matrix4.identity()
        ..translateByDouble(
          place(minX, maxX, focused.x + focused.w / 2, size.width) - origin * z,
          top - origin * z,
          0,
          1,
        )
        ..scaleByDouble(z, z, z, 1);
      return;
    }
    // A family tree is read as a whole and opens fitted down to the pinch
    // limit; other boards keep cards readable (0.25).
    final floor =
        cs.isNotEmpty &&
            cs.every(
              (c) =>
                  c.type == 'person' ||
                  c.type == 'point' ||
                  c.extra['role'] == 'year',
            )
        ? 0.1
        : 0.25;
    final z = math.min(1.0, math.max(floor, fit));
    // Below the zoom floor the whole box cannot show: anchor on the first card (top row, leftmost).
    final first = fit < floor && cs.isNotEmpty
        ? (cs.toList()..sort(
                (a, b) => a.y != b.y ? a.y.compareTo(b.y) : a.x.compareTo(b.x),
              ))
              .first
        : null;
    final ax = first?.x.toDouble() ?? minX, ay = first?.y.toDouble() ?? minY;
    // Centred across, from the top: no empty band above the cards.
    final across = first == null
        ? math.max(pad, (size.width - (maxX - minX) * z) / 2)
        : pad;
    transform.value = Matrix4.identity()
      ..translateByDouble(
        across - (ax + origin) * z,
        pad - (ay + origin) * z,
        0,
        1,
      )
      ..scaleByDouble(z, z, z, 1);
  }

  void viewportChanged() {
    final m = transform.value;
    final v = BoardViewport(
      x: m.storage[12] + origin * m.getMaxScaleOnAxis(),
      y: m.storage[13] + origin * m.getMaxScaleOnAxis(),
      zoom: m.getMaxScaleOnAxis(),
      extra: board.viewport.extra,
    );
    board = Board.fromJson({...board.toJson(), 'viewport': v.toJson()});
    if (mounted) setState(() {});
    // Looking around is no change of the board: written to its file it made
    // conflict copies on two devices that only looked. The view is kept on
    // this device, and goes into the file with the next change. A drawn family
    // view is not the saved board.
    if (widget.onPrefs == null || !familyView.isDefault) return;
    _view = v;
    _viewTimer?.cancel();
    _viewTimer = Timer(const Duration(seconds: 2), _keepView);
  }

  bool get fileExists => savedHash != null;

  Timer? _viewTimer;
  BoardViewport? _view;

  /// Keeps the view last left on this device, when it changed.
  void _keepView() {
    final view = _view;
    _viewTimer?.cancel();
    _viewTimer = null;
    _view = null;
    if (view != null) {
      widget.onPrefs?.call({boardLookPref(board.id): boardViewText(view)});
    }
  }

  void scheduleSave() {
    // A drawn family view is not the saved board.
    if (!familyView.isDefault) return;
    timer?.cancel();
    timer = Timer(const Duration(milliseconds: 500), save);
  }

  void save() {
    timer?.cancel();
    timer = null;
    final snapshot = board;
    final saveGeneration = generation;
    writes = writes
        .then((_) async {
          await hashReady;
          if (saveGeneration != generation) return;
          final path = boardPath(snapshot.id);
          final currentHash = await widget.storage.exists(path)
              ? await widget.storage.hash(path)
              : null;
          if (currentHash != null && currentHash != savedHash) {
            var copyId = '${snapshot.id}.conflict-${widget.deviceId}';
            if (await widget.storage.exists(boardPath(copyId))) {
              copyId = '$copyId-${DateTime.now().microsecondsSinceEpoch}';
            }
            timer?.cancel();
            timer = null;
            await writeBoard(
              widget.storage,
              Board.fromJson({...board.toJson(), 'id': copyId}),
            );
            final text = await widget.storage.readText(path);
            final synced = parseBoard(text);
            savedHash = sha256.convert(utf8.encode(text)).toString();
            generation++;
            saveFailed = false;
            if (mounted) {
              setState(() {
                board = _drawn(synced);
                selection.clear();
                history.clear();
              });
              final v = readableViewport(synced.viewport);
              transform.removeListener(viewportChanged);
              transform.value = Matrix4.identity()
                ..translateByDouble(
                  v.x.toDouble() - origin * v.zoom,
                  v.y.toDouble() - origin * v.zoom,
                  0,
                  1,
                )
                ..scaleByDouble(
                  v.zoom.toDouble(),
                  v.zoom.toDouble(),
                  v.zoom.toDouble(),
                  1,
                );
              transform.addListener(viewportChanged);
              showSnack(
                context,
                'Board changed on another device - your version saved as a copy',
              );
            }
            return;
          }
          await writeBoard(widget.storage, snapshot);
          saveFailed = false;
          savedHash = await widget.storage.hash(path);
        })
        .catchError((Object e) {
          if (mounted) {
            showSnack(context, 'Could not save board: $e');
          }
          saveFailed = true;
        });
  }

  Future<void> leave() async {
    if (leaving) return;
    leaving = true;
    pen.finishStroke?.call();
    _keepView();
    if (timer != null || saveFailed) save();
    try {
      await writes;
      if (!mounted) return;
      if (saveFailed) {
        if (!await confirmLeavingUnsavedBoard(context) || !mounted) {
          leaving = false;
          return;
        }
      }
      Navigator.of(context).pop();
    } catch (_) {
      leaving = false;
    }
  }

  @override
  void dispose() {
    // The app redraws when a setting is kept, which it can't in the middle of
    // taking a page away.
    if ((_view, widget.onPrefs) case (final view?, final keep?)) {
      final kept = {boardLookPref(board.id): boardViewText(view)};
      scheduleMicrotask(() => keep(kept));
    }
    _viewTimer?.cancel();
    if (timer != null) {
      save();
      unawaited(writes.catchError((Object _) {}));
    }
    transform.removeListener(viewportChanged);
    transform.dispose();
    canvasFocus.dispose();
    familyTableRows?.dispose();
    super.dispose();
  }

  /// The entries of [boardViewItems] (WB.8).
  void viewAction(String value) {
    switch (value) {
      case 'view:find':
        setState(() => finding = true);
      case 'view:fit':
        showBounds(boardBounds(shownBoard));
      case 'view:zoom':
        showBounds(boardBounds(board, selection.every), maxZoom: 2);
      case 'view:picture':
        unawaited(
          exportBoardPicture(
            context,
            shownBoard,
            titleOf: _cardWords,
            readPicture: imageContent,
          ),
        );
    }
  }

  void showBounds(Rect? bounds, {double maxZoom = 1}) {
    if (bounds == null || size.isEmpty) return;
    transform.value = boardViewOf(
      bounds,
      size,
      origin: origin,
      maxZoom: maxZoom,
    );
  }

  void showFound(String id) {
    final card = board.cards.firstWhere((c) => c.id == id);
    setState(() => selection.only(id));
    showBounds(
      Rect.fromLTWH(
        card.x.toDouble(),
        card.y.toDouble(),
        card.w.toDouble(),
        card.h.toDouble(),
      ),
      maxZoom: math.max(readableZoom, transform.value.getMaxScaleOnAxis()),
    );
  }

  Future<void> printBoard() async {
    final picked = await showAppSheet<(String?,)>(
      context,
      builder: (_) => const BoardPrintSheet(),
    );
    if (picked == null || !mounted) return;
    try {
      final pdf = await boardPdfBytes(
        shownBoard,
        files:
            await (widget.printFiles ??
                () async => (await AnthorumAssets.load()).managedVaultFiles)(),
        titleOf: (ref) => boardRefTitle(ref, widget.index),
        readPicture: imageContent,
        compile: widget.printCompile,
        fit: picked.$1,
      );
      if (!mounted) return;
      await (widget.onSharePdf ?? exportPdf)(board.title, pdf);
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('board-print', error, stack));
      if (mounted) showSnack(context, 'Could not print the board. Try again.');
    }
  }

  /// Desktop: a save dialog (the macOS share sheet has no "save to file"),
  /// then Share on the snack for AirDrop, Mail, Messages or Telegram.
  /// Phones: the share sheet, which has Save to Files and every app.
  Future<void> exportPdf(String name, Uint8List pdf) async {
    final filename = '${exportFileStem(name)}.pdf';
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      final saved = await FilePicker.saveFile(
        fileName: filename,
        bytes: pdf,
        mimeType: 'application/pdf',
        allowedExtensions: const ['pdf'],
        type: FileType.custom,
      );
      if (!mounted) return;
      showSnack(
        context,
        saved == null ? 'Not saved' : 'Saved $filename',
        action: Platform.isLinux
            ? null
            : SnackBarAction(
                label: 'Share',
                onPressed: () => sharePdf(name, pdf),
              ),
        persist: false,
      );
      return;
    }
    await sharePdf(name, pdf);
  }

  Future<void> sharePdf(String name, Uint8List pdf) async {
    final filename = '${exportFileStem(name)}.pdf';
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(
            pdf,
            mimeType: 'application/pdf',
            name: filename,
            length: pdf.length,
          ),
        ],
        fileNameOverrides: [filename],
        subject: name,
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }

  /// Removes the selected cards (with their edges) or edge at once and offers
  /// Undo, which puts back what went and leaves later work alone.
  @override
  void delete() {
    if (selection.isEmpty) return;
    // In a drag, what goes comes back where the drag found it.
    final before = _dragFrom ?? board;
    // A locked card or stroke stays, and stays selected.
    final locked = lockedBoardItems(board, selection.every);
    final (gone, goneEdge) = (
      selection.every.difference(locked),
      selection.edge,
    );
    final stay = switch (locked.length) {
      0 => null,
      1 => '1 locked item stays',
      final n => '$n locked items stay',
    };
    if (gone.isEmpty && goneEdge == null) {
      if (stay != null) showSnack(context, stay);
      return;
    }
    final onlyCards = gone.every(selection.cards.contains);
    final what = switch (gone.length) {
      0 => 'link',
      1 => onlyCards ? 'card' : 'item',
      final n => onlyCards ? '$n cards' : '$n items',
    };
    var next = removeBoardItems(board, gone);
    if (goneEdge != null) {
      next = Board.fromJson({
        ...next.toJson(),
        'edges': [
          for (final edge in next.edges)
            if (edge.id != goneEdge) edge.toJson(),
        ],
      });
    }
    setState(() {
      selection.clear();
      if (locked.isNotEmpty) selection.take(next, locked);
    });
    if (_dragFrom != null) {
      // The removed card's drag never reports its end.
      _dragFrom = null;
      history.end(before);
      board = before;
    }
    change(next);
    showUndoSnack(context, ['Removed $what', ?stay].join(', '), () {
      if (!mounted) return;
      final now = board;
      final cards = {for (final card in now.cards) card.id};
      final edges = {for (final edge in now.edges) edge.id};
      change(
        Board.fromJson({
          ...now.toJson(),
          'cards': [
            for (final card in now.cards) card.toJson(),
            for (final card in before.cards)
              if (gone.contains(card.id) && cards.add(card.id)) card.toJson(),
          ],
          'edges': [
            for (final edge in now.edges) edge.toJson(),
            for (final edge in before.edges)
              if ((edge.id == goneEdge ||
                      gone.contains(edge.from) ||
                      gone.contains(edge.to)) &&
                  edges.add(edge.id))
                edge.toJson(),
          ],
          ...restoredBoardItems(now, before, gone),
        }),
      );
    });
  }

  String newId() => DateTime.now().microsecondsSinceEpoch.toString();

  Offset get centre =>
      transform.toScene(Offset(size.width / 2, size.height / 2)) -
      const Offset(origin, origin);

  void addCard(String type, {String? ref, String? text}) {
    final point = centre;
    change(
      board.addCard(
        BoardCard(
          id: newId(),
          type: type,
          ref: ref,
          text: text,
          x: point.dx - 120,
          y: point.dy - 60,
        ),
      ),
    );
  }

  /// Adds the chosen pictures as cards that don't overlap, and selects them.
  /// [at] is where on the board (a drop); without it, the middle of the view.
  Future<void> addPictures(List<PictureFile> files, {Offset? at}) async {
    final stored = await storePictures(widget.storage, board.id, files);
    if (!mounted || stored.isEmpty) return;
    final (next, ids) = addPictureCards(
      board,
      stored,
      at ?? centre,
      DateTime.now().microsecondsSinceEpoch,
    );
    change(next);
    setState(() => selection.all(ids));
  }

  Future<String?> prompt(String title, {String initial = ''}) async {
    var value = initial;
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        // The dialog's title names the field for a screen reader too.
        content: Semantics(
          label: title,
          child: TextFormField(
            initialValue: initial,
            onChanged: (text) => value = text,
            autofocus: true,
            maxLines: title == 'Text' ? 5 : 1,
            decoration: const InputDecoration(border: kFieldBorder),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, value),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    return result;
  }

  Future<void> add(String type) async {
    try {
      if (type == 'Add from OpenLabTwin') {
        addOltTree();
      } else if (type == 'Note/entity') {
        final note = await showAppSheet<Object>(
          context,
          isScrollControlled: true,
          builder: (_) => NotePickerSheet(notes: widget.index?.notes ?? []),
        );
        if (note is NoteRef && mounted) {
          addCard(note.kind == 'note' ? 'note' : 'entity', ref: note.id);
        }
      } else if (type == 'Task') {
        final task = await showAppSheet<TaskRef>(
          context,
          builder: (context) => AppSheet(
            title: 'Add task card',
            children: [
              for (final task in widget.index?.tasks ?? <TaskRef>[])
                ListTile(
                  title: Text(task.text),
                  onTap: () => Navigator.pop(context, task),
                ),
            ],
          ),
        );
        if (task != null && mounted) addCard('task', ref: task.id);
      } else if (type == 'Shape') {
        final card = await pickBoardShape(
          context,
          id: newId(),
          centre: centre,
          text: () => prompt('Text'),
        );
        if (card != null && mounted) change(board.addCard(card));
      } else if (type == 'Text') {
        final value = await prompt('Text');
        if (value != null && mounted) addCard('text', text: value);
      } else if (type == 'Link') {
        final value = await prompt('Link');
        if (value != null && mounted && validUrl(value.trim())) {
          addCard('url', ref: value.trim());
        }
      } else if (type == 'Image from file') {
        if (familyTakesNone()) return;
        final result = await FilePicker.pickFiles(type: FileType.image);
        final (pictures, failed) = await readPictureFiles([
          for (final file in result) (name: file.name, read: file.readAsBytes),
        ]);
        if (!mounted) return;
        showUnreadPictures(context, failed);
        await addPictures(pictures);
      }
    } catch (e) {
      if (mounted) {
        showSnack(context, 'Could not add card: $e');
      }
    }
  }

  bool validUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  /// A family tree is drawn from the vault's people: it takes no pictures,
  /// text or links. True (and says so) on a family tree.
  bool familyTakesNone() {
    if (family == null) return false;
    showSnack(context, 'A family tree takes no pictures or notes.');
    return true;
  }

  Future<void> paste() async {
    if (familyTakesNone()) return;
    final value = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (!mounted) return;
    // Copied picture files first, then text, then a copied picture: an app
    // that copies text often offers a picture of it too.
    if (await pasteBoardPictures(context, addPictures, text: value) ||
        !mounted) {
      return;
    }
    // Copied cards, pen lines and frames come back as copies, in the middle
    // of the view. They need no text on the system clipboard: only other
    // text copied since then goes before them.
    final clip = BoardClip.copied;
    final none = value == null || value.isEmpty;
    if (clip != null && !clip.isEmpty && (none || clip.text == value)) {
      final by = centre - clip.bounds.center;
      // Never exactly on top of what was copied.
      _addClip(
        clip,
        by.dx.abs() < 4 && by.dy.abs() < 4 ? const Offset(24, 24) : by,
      );
    } else if (none) {
      return;
    } else if (validUrl(value.trim())) {
      addCard('url', ref: value.trim());
    } else {
      addCard('text', text: value);
    }
  }

  Future<void> openCard(BoardCard card) async {
    if (card.type == 'text') {
      if (card.locked) {
        showSnack(context, '1 locked item stays');
        return;
      }
      final value = await prompt('Text', initial: card.text ?? '');
      if (value != null && mounted) {
        change(
          Board.fromJson({
            ...board.toJson(),
            'cards': [
              for (final c in board.cards)
                if (c.id == card.id)
                  {...c.toJson(), 'text': value}
                else
                  c.toJson(),
            ],
          }),
        );
      }
    } else if (card.type == 'url' && card.ref != null && validUrl(card.ref!)) {
      await launchUrl(
        Uri.parse(card.ref!),
        mode: LaunchMode.externalApplication,
      );
    } else {
      final path = card.type == 'task'
          ? widget.index?.tasks
                .where((t) => t.id == card.ref)
                .firstOrNull
                ?.notePath
          : widget.index?.notes
                .where((n) => n.id == card.ref)
                .firstOrNull
                ?.path;
      if (path != null && widget.onOpenPath != null) {
        Navigator.of(context).pop();
        widget.onOpenPath!(path);
      }
    }
  }

  void addFrame() async {
    final title = await prompt('Frame title');
    if (title == null || !mounted) return;
    final p = centre;
    change(
      Board.fromJson({
        ...board.toJson(),
        'frames': [
          ...board.frames.map((f) => f.toJson()),
          BoardFrame(
            id: newId(),
            title: title,
            x: p.dx - 300,
            y: p.dy - 200,
            w: 600,
            h: 400,
          ).toJson(),
        ],
      }),
    );
  }

  void finishEdge(BoardCard from, Offset global) {
    final box = viewerKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final p =
        transform.toScene(box.globalToLocal(global)) -
        const Offset(origin, origin);
    final target = board.cards
        .where(
          (c) =>
              c.id != from.id &&
              Rect.fromLTWH(
                c.x.toDouble(),
                c.y.toDouble(),
                c.w.toDouble(),
                c.h.toDouble(),
              ).contains(p),
        )
        .firstOrNull;
    if (target == null) return;
    change(board.addEdge(BoardEdge(id: newId(), from: from.id, to: target.id)));
  }

  Widget edgeHitTarget(BoardEdge edge, Rect from, Rect to) {
    // A bent edge is tapped on its middle part, where its label sits.
    EdgeBox box(Rect r) => (x: r.left, y: r.top, w: r.width, h: r.height);
    final points = [
      for (final (x, y)
          in edgeRoute(edge, box(from), box(to)) ??
              [(from.center.dx, from.center.dy), (to.center.dx, to.center.dy)])
        Offset(x, y),
    ];
    final at = (points.length - 1) ~/ 2;
    final start = points[at];
    final end = points[at + 1];
    final delta = end - start;
    // A short link is still 48 dp to tap, and every link 48 dp across.
    final length = math.max(delta.distance, kMinTapTarget);
    final extent = length + kMinTapTarget;
    final label = edgeLabel(edge);
    return Positioned(
      left: (start.dx + end.dx) / 2 + origin - extent / 2,
      top: (start.dy + end.dy) / 2 + origin - extent / 2,
      width: extent,
      height: extent,
      child: Center(
        child: Transform.rotate(
          angle: math.atan2(delta.dy, delta.dx),
          child: Semantics(
            // people's names, not card ids (persona night N-010); a line
            // between two corner points (a family tree's drop and bar) has
            // no name, so the screen reader skips it (persona roles
            // 2026-12-16 read "Link from u:paul-moreau+rosa-moreau…")
            label: label,
            button: label != null,
            excludeSemantics: label == null,
            child: GestureDetector(
              key: ValueKey('edge-${edge.id}'),
              behavior: HitTestBehavior.translucent,
              onTap: () => setState(() => selection.link(edge.id)),
              child: SizedBox(width: length, height: kMinTapTarget),
            ),
          ),
        ),
      ),
    );
  }

  /// What a screen reader says for [edge], or null for a helper line.
  /// Corner points ('point' cards) have no title: a line from one names only
  /// the card it reaches, and a line between two of them has no name.
  String? edgeLabel(BoardEdge edge) {
    final from = isCorner(edge.from) ? null : cardTitle(edge.from);
    final to = isCorner(edge.to) ? null : cardTitle(edge.to);
    final named = edge.label.trim();
    final link = switch ((from, to)) {
      (final a?, final b?) => '$a to $b',
      (final a?, null) => a,
      (null, final b?) => b,
      (null, null) => null,
    };
    if (link == null) return named.isEmpty ? null : named;
    if (named.isNotEmpty) return '$named: $link';
    return from != null && to != null ? 'Link from $link' : 'Line to $link';
  }

  bool isCorner(String id) =>
      board.cards.where((c) => c.id == id).firstOrNull?.type == 'point';

  /// What a card is called ([boardCardTitle]).
  String cardTitle(String id, {String unnamed = 'Untitled'}) => boardCardTitle(
    board.cards.where((c) => c.id == id).firstOrNull,
    widget.index,
    unnamed: unnamed,
  );

  String _cardWords(String id) => cardTitle(id, unnamed: '');

  void applyEdge(BoardEdge edge) {
    change(
      Board.fromJson({
        ...board.toJson(),
        'edges': [
          for (final e in board.edges)
            e.id == edge.id ? edge.toJson() : e.toJson(),
        ],
      }),
    );
  }

  /// The bar of the selected arrow, placed at its line. A drawn family view
  /// is not saved, so it is read only and has none.
  Widget? edgeBar() {
    if (!familyView.isDefault) return null;
    final edge = board.edges.where((e) => e.id == selection.edge).firstOrNull;
    if (edge == null) return null;
    final from = board.cards.where((c) => c.id == edge.from).firstOrNull;
    final to = board.cards.where((c) => c.id == edge.to).firstOrNull;
    if (from == null || to == null) return null;
    final route = edgeRoute(
      edge,
      edgeBoxOf(from),
      edgeBoxOf(to),
      fromShape: cardShape(from),
      toShape: cardShape(to),
    );
    if (route == null) return null;
    final bar = EdgeBar(
      key: ValueKey('edge-bar-${edge.id}'),
      edge: edge,
      semanticLabel: 'Arrow options, ${edgeLabel(edge) ?? 'line'}',
      onChanged: applyEdge,
      onDelete: delete,
      onLabelClosed: canvasFocus.requestFocus,
    );
    return AnimatedBuilder(
      animation: transform,
      child: bar,
      builder: (context, child) {
        Offset onScreen((double, double) p) => MatrixUtils.transformPoint(
          transform.value,
          Offset(p.$1 + origin, p.$2 + origin),
        );
        // The middle of the line and the place of its label stay in sight.
        final middle = Rect.fromPoints(
          onScreen(routeMidpoint(route)),
          onScreen(routeMidpoint(route, at: edgeLabelAt(edge))),
        ).inflate(kSpace24);
        return CustomSingleChildLayout(
          delegate: EdgeBarLayout(
            avoid: middle,
            phone: phone,
            bottomInset: MediaQuery.paddingOf(context).bottom,
          ),
          child: child,
        );
      },
    );
  }

  Board get treeBoard => treeBoardFor(board, widget.index);

  void addOltTree() {
    final notes = (widget.index?.notes ?? <NoteRef>[])
        // Lab places and equipment arrive as exported vault notes (ADR 0003).
        .where((n) => n.properties['source'] == 'openlabtwin')
        .toList();
    if (notes.isEmpty) {
      showSnack(
        context,
        'No OpenLabTwin places or equipment in this vault yet',
      );
      return;
    }
    final roots = buildEntityTree(notes, notes.map((n) => n.path).toSet());
    final children = childrenByParent(notes);
    const root = 'olt:board-root';
    children[root] = roots.map((n) => n.note).toList();
    final layout = layoutTree(root, children);
    final point = centre;
    pinBoard(
      Board(
        id: board.id,
        title: board.title,
        cards: [
          for (final e in layout.positions.entries)
            if (e.key != root)
              BoardCard(
                id: e.key,
                type: 'entity',
                ref: e.key,
                x: e.value.x + point.dx - 120,
                y: e.value.y + point.dy - 240,
              ),
        ],
        edges: [
          for (var i = 0; i < layout.edges.length; i++)
            if (layout.edges[i].from != root)
              BoardEdge(
                id: 'olt-$i',
                from: layout.edges[i].from,
                to: layout.edges[i].to,
              ),
        ],
      ),
    );
  }

  void pinTree() {
    final tree = treeBoard;
    if (tree.cards.length <= 1) {
      showSnack(
        context,
        'Nothing is part of ${board.title} yet. Add "Part of" on a page.',
      );
      return;
    }
    pinBoard(tree);
  }

  void pinBoard(Board tree) {
    final ids = <String, String>{};
    var next = board;
    final stamp = newId();
    var serial = 0;
    for (final card in tree.cards) {
      final existing = next.cards
          .where(
            (c) =>
                (c.type == 'entity' || c.type == 'note') && c.ref == card.ref,
          )
          .firstOrNull;
      if (existing != null) {
        ids[card.id] = existing.id;
      } else {
        final id = '$stamp-${serial++}';
        ids[card.id] = id;
        final note = widget.index?.notes
            .where((n) => n.id == card.ref)
            .firstOrNull;
        next = next.addCard(
          BoardCard(
            id: id,
            type: note?.kind == 'note' ? 'note' : 'entity',
            ref: card.ref,
            x: card.x,
            y: card.y,
          ),
        );
      }
    }
    for (final edge in tree.edges) {
      if (next.edges.any(
        (e) => e.from == ids[edge.from] && e.to == ids[edge.to],
      )) {
        continue;
      }
      next = next.addEdge(
        BoardEdge(
          id: '$stamp-${serial++}',
          from: ids[edge.from]!,
          to: ids[edge.to]!,
        ),
      );
    }
    if (familyView.isDefault) history.push(board, next);
    setState(() => board = next);
    save();
  }

  /// A family tree card: the name (up to two lines) and one plain line of
  /// the person's page, next to their picture when there is one.
  Widget _personCard(NoteRef note, BoardCard card) {
    final picture = _pictureOf(note);
    if (picture == null) return _personText(note, card);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _personPicture(note.id, picture),
        const SizedBox(width: kSpace8),
        Expanded(child: _personText(note, card)),
      ],
    );
  }

  Widget _personPicture(String id, String? path, {double radius = 20}) =>
      FutureBuilder<Uint8List?>(
        key: ValueKey('person-picture-$id'),
        future: path == null ? null : imageContent(path),
        builder: (context, snapshot) {
          final bytes = snapshot.data;
          final side = (4 * radius * MediaQuery.devicePixelRatioOf(context))
              .round();
          return CircleAvatar(
            radius: radius,
            backgroundColor: Theme.of(
              context,
            ).colorScheme.surfaceContainerHighest,
            foregroundImage: bytes == null
                ? null
                : ResizeImage(
                    MemoryImage(bytes),
                    width: side,
                    height: side,
                    policy: ResizeImagePolicy.fit,
                  ),
            onForegroundImageError: bytes == null ? null : (_, _) {},
            child: const Icon(Icons.person_outline, size: kIconSmall),
          );
        },
      );

  Widget _personText(NoteRef note, BoardCard card) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final titleStyle = text.titleSmall?.copyWith(color: colors.onSurface);
    final smallStyle = text.bodySmall?.copyWith(color: colors.onSurfaceVariant);
    final lines = (card.extra['lines'] as List?)?.cast<String>() ?? const [];
    final sex = card.extra['sex'] as String?;
    Widget title(int maxLines) {
      final name = Text(
        note.title,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        style: titleStyle,
      );
      if (sex == null) return name;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: kSpace4, right: kSpace4),
            child: FamilySexMark(sex, key: ValueKey('family-sex-${card.id}')),
          ),
          Flexible(child: name),
        ],
      );
    }

    // A birth line or dates take the note line's place. The card keeps its
    // size: the name gets its second line only when there is room, and what
    // does not fit at large text sizes is left out.
    if (lines.isNotEmpty) {
      return LayoutBuilder(
        builder: (context, box) {
          double height(TextStyle? style) => (TextPainter(
            text: TextSpan(
              text: 'Ag',
              style: DefaultTextStyle.of(context).style.merge(style),
            ),
            textDirection: TextDirection.ltr,
            textScaler: MediaQuery.textScalerOf(context),
          )..layout()).height;
          final head = height(titleStyle), small = height(smallStyle);
          final two = 2 * head + lines.length * small <= box.maxHeight;
          final room = ((box.maxHeight - head * (two ? 2 : 1)) / small).floor();
          return OverflowBox(
            alignment: Alignment.topLeft,
            maxHeight: double.infinity,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                title(two ? 2 : 1),
                for (final line in lines.take(math.max(0, room)))
                  Text(
                    line,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: smallStyle,
                  ),
              ],
            ),
          );
        },
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title(2),
        // Large text sizes: the line gives way, never the name.
        Flexible(
          child: FutureBuilder<String>(
            future: noteContent(note),
            builder: (_, s) {
              final line = s.data == null
                  ? ''
                  : boardNotePreview(s.data!, title: note.title)
                        .split('\n')
                        .firstWhere(
                          (l) => l.trim().isNotEmpty,
                          orElse: () => '',
                        );
              return line.isEmpty
                  ? const SizedBox.shrink()
                  : Text(
                      line,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: smallStyle,
                    );
            },
          ),
        ),
      ],
    );
  }

  Widget content(BoardCard card) {
    final ref = card.ref;
    if (card.type == 'text') {
      final swatch = card.extra['swatch'] == true
          ? cardTint(context, card)
          : null;
      return Text(
        card.text ?? '',
        maxLines: 6,
        overflow: TextOverflow.ellipsis,
        style: swatch == null
            ? null
            : TextStyle(
                color: swatch.computeLuminance() > 0.5
                    ? Colors.black
                    : Colors.white,
              ),
      );
    }
    if (card.type == 'url' &&
        ref != null &&
        Uri.tryParse(ref)?.host.isNotEmpty == true) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            Uri.parse(ref).host,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          // On a low card the address gives way instead of overflowing.
          Flexible(
            child: Text(ref, maxLines: 3, overflow: TextOverflow.ellipsis),
          ),
        ],
      );
    }
    if (card.type == 'asset' && ref != null) {
      return FutureBuilder<Uint8List?>(
        future: imageContent(ref),
        builder: (_, snapshot) => snapshot.hasData
            ? pictureLook(
                card,
                Image.memory(
                  snapshot.data!,
                  fit: BoxFit.cover,
                  cacheWidth: math.max(
                    1,
                    ((card.w - 20) * MediaQuery.devicePixelRatioOf(context))
                        .round(),
                  ),
                  cacheHeight: math.max(
                    1,
                    ((card.h - 20) * MediaQuery.devicePixelRatioOf(context))
                        .round(),
                  ),
                  errorBuilder: (_, _, _) => const Text('missing'),
                ),
              )
            : snapshot.connectionState == ConnectionState.done
            ? const Text('missing')
            : const LoadingIndicator(),
      );
    }
    if (card.type == 'record') {
      final rows = [
        for (final r in card.extra['rows'] as List? ?? const []) '$r',
      ];
      final sections = {
        for (final i in card.extra['sections'] as List? ?? const [])
          if (i is int) i,
      };
      final colors = Theme.of(context).colorScheme;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 20 px rows as in print; the header gives up 4 px to the Card margin, so all rows fit.
          Container(
            height: 20,
            alignment: Alignment.centerLeft,
            color: colors.surfaceContainerHighest,
            padding: const EdgeInsets.symmetric(horizontal: kSpace8),
            child: Text(
              card.text ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          for (var i = 0; i < rows.length; i++)
            Container(
              key: sections.contains(i)
                  ? ValueKey('record-divider-${card.id}-$i')
                  : null,
              height: 20,
              alignment: Alignment.centerLeft,
              // A line inside the row, so a divided record still fits.
              decoration: sections.contains(i)
                  ? BoxDecoration(
                      border: Border(top: Divider.createBorderSide(context)),
                    )
                  : null,
              padding: const EdgeInsets.symmetric(horizontal: kSpace8),
              child: Text(
                rows[i],
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      );
    }
    if (card.type == 'note' && ref == null && card.text != null) {
      return Text(card.text!, maxLines: 6, overflow: TextOverflow.ellipsis);
    }
    if (card.type == 'person') {
      final note = BoardNames.of(widget.index)?.note(ref);
      if (note != null) return _personCard(note, card);
    }
    if (card.type == 'note' || card.type == 'entity' || card.type == 'person') {
      final note = BoardNames.of(widget.index)?.note(ref);
      if (note != null) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(iconForKind(note.kind), size: kIconDense),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    note.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            if (note.path.startsWith('olt:')) ...[
              const Text('OpenLabTwin'),
              for (final row in (note.properties['stock'] as List? ?? const []))
                if (note.path.startsWith('olt:asset:') &&
                    row is Map &&
                    row['qty'] != null)
                  Builder(
                    builder: (context) {
                      final qty = row['qty'];
                      final low = qty is num && qty <= 0;
                      final colors = Theme.of(context).colorScheme;
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: low
                              ? colors.errorContainer
                              : colors.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(kRadiusSmall),
                        ),
                        child: Text(
                          'Stock: $qty${row['unit'] == null ? '' : ' ${row['unit']}'}',
                          style: TextStyle(
                            color: low
                                ? colors.onErrorContainer
                                : colors.onSurface,
                          ),
                        ),
                      );
                    },
                  ),
            ] else
              FutureBuilder<String>(
                future: noteContent(note),
                builder: (_, s) => Text(
                  s.data == null
                      ? ''
                      : boardNotePreview(s.data!, title: note.title),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        );
      }
    }
    if (card.type == 'task') {
      final task = BoardNames.of(widget.index)?.task(ref);
      if (task != null) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(task.text, maxLines: 3, overflow: TextOverflow.ellipsis),
            Text(task.status),
          ],
        );
      }
    }
    return const Text('missing');
  }

  @override
  Widget build(BuildContext context) => widget.embedded
      ? buildCanvas()
      : PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) leave();
          },
          child: buildCanvas(),
        );

  bool get phone => MediaQuery.sizeOf(context).width < 600;

  /// Every button of the top bar, with Undo and Redo, needs this much; below
  /// it the wide and the less used ones are under More.
  bool get narrowBar => MediaQuery.sizeOf(context).width < 960;

  Widget buildCanvas() => Scaffold(
    appBar: AppBar(
      automaticallyImplyLeading: !widget.embedded,
      leading: widget.embedded ? null : BackButton(onPressed: leave),
      title: widget.embedded ? null : BarTitle(board.title),
      // The family tree's one control row (FV.2).
      bottom: family == null
          ? null
          : PreferredSize(
              preferredSize: const Size.fromHeight(48),
              child: familyToolbar(),
            ),
      actions: [
        // There once a change was made, so a fresh board keeps its room.
        if (canUndo || canRedo) ...[
          IconButton(
            tooltip: 'Undo',
            onPressed: canUndo ? undo : null,
            icon: const Icon(Icons.undo),
          ),
          IconButton(
            tooltip: 'Redo',
            onPressed: canRedo ? redo : null,
            icon: const Icon(Icons.redo),
          ),
        ],
        // Phone: this text button pushed More off screen (P30, 2026-12-05); it lives in More there.
        if (board.scopeEntity != null && !narrowBar)
          TextButton(
            key: const Key('board-add-contents'),
            onPressed: pinTree,
            child: const Text('Add contained pages'),
          ),
        if (!phone)
          IconButton(
            tooltip: 'Paste',
            onPressed: paste,
            icon: const Icon(Icons.content_paste),
          ),
        PopupMenuButton<String>(
          tooltip: 'Add',
          icon: const Icon(Icons.add),
          onSelected: add,
          itemBuilder: (_) => [
            for (final item in [
              if (openLabTwinOn.value) 'Add from OpenLabTwin',
              'Note/entity',
              'Task',
              'Text',
              'Shape',
              'Link',
              'Image from file',
            ])
              PopupMenuItem(value: item, child: Text(item)),
          ],
        ),
        // Phone: Frame, Connect and Print live in More, so the title keeps
        // its room (persona night N-005: a 32 dp title read "I…").
        if (!phone || connecting)
          IconButton(
            tooltip: connecting
                ? 'Stop drawing lines'
                : 'Draw a line between cards',
            isSelected: connecting,
            onPressed: () => setState(() => connecting = !connecting),
            icon: const Icon(Icons.share),
          ),
        if (!phone)
          IconButton(
            tooltip: 'Add a frame',
            onPressed: addFrame,
            icon: const Icon(Icons.crop_square),
          ),
        if (!narrowBar && family == null)
          IconButton(
            tooltip: pen.on ? 'Stop drawing' : 'Draw',
            isSelected: pen.on,
            onPressed: () => setState(pen.toggle),
            icon: const Icon(Icons.draw_outlined),
          ),
        if (!narrowBar && family == null)
          IconButton(
            tooltip: colors.on ? 'Stop picking colours' : 'Pick colour',
            isSelected: colors.on,
            onPressed: () => setState(colors.toggle),
            icon: const Icon(boardPickIcon),
          ),
        if (selection.single case final id?)
          IconButton(
            tooltip: 'Open selected card',
            onPressed: () =>
                openCard(board.cards.firstWhere((c) => c.id == id)),
            icon: const Icon(Icons.open_in_new),
          ),
        if (!narrowBar)
          PopupMenuButton<String>(
            tooltip: 'Find and share',
            icon: const Icon(Icons.search),
            onSelected: viewAction,
            itemBuilder: (_) => boardViewItems(
              hasItems: _hasItems,
              hasSelection: selection.every.isNotEmpty,
            ),
          ),
        if (!phone)
          IconButton(
            key: const ValueKey('board-print'),
            tooltip: 'Print or export PDF',
            onPressed: printBoard,
            icon: const Icon(Icons.print),
          ),
        if (narrowBar)
          PopupMenuButton<String>(
            tooltip: 'More',
            onSelected: (v) {
              switch (v) {
                case 'Paste':
                  paste();
                case 'Contents':
                  pinTree();
                case 'Frame':
                  addFrame();
                case 'Connect':
                  setState(() => connecting = !connecting);
                case 'Print':
                  unawaited(printBoard());
                case 'All':
                  selectAll();
                case 'Draw':
                  setState(pen.toggle);
                case 'Pick':
                  setState(colors.toggle);
                case 'Delete':
                  delete();
                default:
                  viewAction(v);
              }
            },
            itemBuilder: (_) => [
              if (phone)
                const PopupMenuItem(value: 'Frame', child: Text('Add a frame')),
              if (family == null)
                PopupMenuItem(
                  value: 'Draw',
                  child: Text(pen.on ? 'Stop drawing' : 'Draw'),
                ),
              if (family == null)
                PopupMenuItem(
                  value: 'Pick',
                  child: Text(
                    colors.on ? 'Stop picking colours' : 'Pick colour',
                  ),
                ),
              if (phone) ...[
                PopupMenuItem(
                  value: 'Connect',
                  child: Text(
                    connecting
                        ? 'Stop drawing lines'
                        : 'Draw a line between cards',
                  ),
                ),
                const PopupMenuItem(
                  key: ValueKey('board-print'),
                  value: 'Print',
                  child: Text('Print or export PDF'),
                ),
              ],
              if (board.scopeEntity != null)
                const PopupMenuItem(
                  key: Key('board-add-contents'),
                  value: 'Contents',
                  child: Text('Add contained pages'),
                ),
              if (phone)
                const PopupMenuItem(value: 'Paste', child: Text('Paste')),
              PopupMenuItem(
                value: 'All',
                enabled: _hasItems,
                child: const Text('Select all'),
              ),
              if (phone)
                PopupMenuItem(
                  value: 'Delete',
                  enabled: !selection.isEmpty,
                  child: const Text('Delete selected card'),
                ),
              ...boardViewItems(
                hasItems: _hasItems,
                hasSelection: selection.every.isNotEmpty,
              ),
            ],
          ),
        if (!phone)
          IconButton(
            tooltip: 'Delete selected card',
            onPressed: selection.isEmpty ? null : delete,
            icon: const Icon(AppIcons.delete),
          ),
      ],
    ),
    body: GestureDetector(
      // A tap on the empty canvas lets go of the selection.
      // On a pen stroke it selects the stroke.
      onTapUp: selection.isEmpty && board.strokes.isEmpty
          ? null
          : (d) => _tapBoard(d.globalPosition),
      excludeFromSemantics: true,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (family != null && familyView.lifeLines)
            familyLifeLines()
          else
            canvas(),
          // Beside the canvas, not inside it: a Backspace in the label field
          // must not remove the arrow.
          if (edgeBar() case final bar?) Positioned.fill(child: bar),
          if (selection.showBar)
            Positioned.fill(child: BoardSelectionBar(host: this)),
          if (finding)
            Positioned.fill(
              child: BoardFindBar(
                board: shownBoard,
                titleOf: _cardWords,
                onShow: showFound,
                onClose: () {
                  setState(() => finding = false);
                  canvasFocus.requestFocus();
                },
              ),
            ),
        ],
      ),
    ),
  );

  Widget canvas() => Focus(
    focusNode: canvasFocus,
    autofocus: true,
    onKeyEvent: (_, event) {
      if (event is! KeyDownEvent) return KeyEventResult.ignored;
      final key = event.logicalKey;
      final keys = HardwareKeyboard.instance;
      if (keys.isControlPressed || keys.isMetaPressed) {
        final run = switch (key) {
          LogicalKeyboardKey.keyV => paste,
          LogicalKeyboardKey.keyC => copySelected,
          LogicalKeyboardKey.keyA => selectAll,
          LogicalKeyboardKey.keyF => () => viewAction('view:find'),
          LogicalKeyboardKey.keyZ => keys.isShiftPressed ? redo : undo,
          LogicalKeyboardKey.keyY => redo,
          _ => null,
        };
        if (run != null) {
          run();
          return KeyEventResult.handled;
        }
      }
      if (key == LogicalKeyboardKey.escape && colors.on) {
        setState(colors.toggle);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.escape && !selection.isEmpty) {
        setState(selection.clear);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.delete ||
          key == LogicalKeyboardKey.backspace) {
        delete();
        return KeyEventResult.handled;
      }
      if (selection.every.isNotEmpty) {
        final delta = switch (key) {
          LogicalKeyboardKey.arrowLeft => const Offset(-8, 0),
          LogicalKeyboardKey.arrowRight => const Offset(8, 0),
          LogicalKeyboardKey.arrowUp => const Offset(0, -8),
          LogicalKeyboardKey.arrowDown => const Offset(0, 8),
          _ => null,
        };
        if (delta != null) {
          moveSelected(delta);
          return KeyEventResult.handled;
        }
      }
      if (selection.single case final id?
          when key == LogicalKeyboardKey.enter ||
              key == LogicalKeyboardKey.numpadEnter) {
        openCard(board.cards.firstWhere((c) => c.id == id));
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: LayoutBuilder(
      builder: (context, constraints) {
        final displayBoard = shownBoard;
        final years = familyView.years ? FamilyYearAxis.of(board) : null;
        size = Size(constraints.maxWidth, constraints.maxHeight);
        final a = transform.toScene(Offset.zero),
            b = transform.toScene(Offset(size.width, size.height));
        final visible = displayBoard.cardsInRect(
          a.dx - origin,
          a.dy - origin,
          b.dx - a.dx,
          b.dy - a.dy,
        );
        final rects = {
          for (final c in displayBoard.cards)
            c.id: Rect.fromLTWH(
              c.x.toDouble(),
              c.y.toDouble(),
              c.w.toDouble(),
              c.h.toDouble(),
            ),
        };
        final visibleIds = visible.map((c) => c.id).toSet();
        final view = Rect.fromLTRB(
          a.dx - origin,
          a.dy - origin,
          b.dx - origin,
          b.dy - origin,
        );
        // A line between two connector points can cross the view with
        // neither end in it.
        final visibleEdges = displayBoard.edges
            .where(
              (e) =>
                  visibleIds.contains(e.from) ||
                  visibleIds.contains(e.to) ||
                  (rects[e.from] != null &&
                      rects[e.to] != null &&
                      rects[e.from]!
                          .expandToInclude(rects[e.to]!)
                          .inflate(1)
                          .overlaps(view)),
            )
            .toList();
        final viewer = InteractiveViewer(
          key: viewerKey,
          transformationController: transform,
          constrained: false,
          boundaryMargin: const EdgeInsets.all(double.infinity),
          minScale: 0.1,
          maxScale: 4,
          // A drag over empty board moves it. With Shift, or under Select
          // more, it draws a box instead. Cards, frame titles and handles are
          // deeper and win their own drags.
          child: BoardBoxGesture(
            wanted: (at) {
              _strokeDrag = false;
              if (selection.more || HardwareKeyboard.instance.isShiftPressed) {
                return true;
              }
              if (pen.on || colors.on || selection.strokes.isEmpty) {
                return false;
              }
              // A drag that starts on a selected stroke moves the selection.
              final hit = strokeAt(
                board,
                at - const Offset(origin, origin),
                6 / transform.value.getMaxScaleOnAxis(),
              );
              return _strokeDrag = selection.strokes.contains(hit);
            },
            onDown: (at) => _marqueeDown = at - const Offset(origin, origin),
            onStart: () {
              canvasFocus.requestFocus();
              if (_strokeDrag) return _startDrag();
              final more = selection.more;
              final kept = more || _adding ? selection.every : <String>{};
              setState(() {
                selection.clear();
                selection.more = more;
                marquee = BoardMarquee(_marqueeDown, kept);
              });
            },
            onUpdate: (at) {
              if (_strokeDrag) {
                if (_dragFrom == null) return;
                setState(
                  () => board = moveBoardItems(
                    board,
                    _dragFrom!,
                    selection,
                    at - const Offset(origin, origin) - _marqueeDown,
                  ),
                );
                return scheduleSave();
              }
              setState(() {
                marquee!.to = at - const Offset(origin, origin);
                selection.take(board, marquee!.pick(board));
                selection.expand(board);
              });
            },
            onEnd: () {
              if (_strokeDrag) {
                _strokeDrag = false;
                return _endDrag();
              }
              setState(() => marquee = null);
            },
            child: SizedBox(
              width: 100000,
              height: 100000,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  if (board.cards.isEmpty && board.strokes.isEmpty && !pen.on)
                    Positioned(
                      left:
                          centre.dx -
                          math.min(size.width - 32, 360) / 2 +
                          origin,
                      top: centre.dy - 80 + origin,
                      width: math.min(size.width - 32, 360),
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(kSpace16),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'This whiteboard is empty',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: kSpace4),
                              const Text(
                                'Choose Add to place your first card.',
                              ),
                              TextButton.icon(
                                onPressed: () => add('Text'),
                                icon: const Icon(Icons.add),
                                label: const Text('Add text card'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  for (final frame in displayBoard.frames)
                    Positioned(
                      left: frame.x.toDouble() + origin,
                      top: frame.y.toDouble() + origin,
                      width: frame.w.toDouble(),
                      height: frame.h.toDouble(),
                      child: BoardFrameView(
                        frame: frame,
                        selected: selection.frames.contains(frame.id),
                        board: () => board,
                        change: change,
                        rename: (title) =>
                            prompt('Frame title', initial: title),
                        scale: () => transform.value.getMaxScaleOnAxis(),
                        onDragStart: () {
                          _startDrag();
                          dragPosition = Offset(
                            frame.x.toDouble(),
                            frame.y.toDouble(),
                          );
                          frameCardIds = frameMembers(board, frame);
                          frameStrokeIds = frameStrokes(board, frame);
                        },
                        onDragUpdate: (delta) {
                          if (_dragFrom == null) return;
                          dragPosition += delta;
                          setState(
                            () => board = moveFrameStrokes(
                              board.moveFrame(
                                frame.id,
                                dragPosition.dx,
                                dragPosition.dy,
                                cardIds: frameCardIds,
                              ),
                              _dragFrom!,
                              frame.id,
                              frameStrokeIds,
                            ),
                          );
                          scheduleSave();
                        },
                        onDragEnd: _endDrag,
                        onResizeStart: _startDrag,
                        onResize: (w, h) {
                          setState(
                            () =>
                                board = editFrame(board, frame.id, w: w, h: h),
                          );
                          scheduleSave();
                        },
                        onResizeEnd: _endDrag,
                      ),
                    ),
                  if (years != null)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          key: const Key('family-year-lines'),
                          painter: FamilyYearLines(
                            years,
                            transform.value.getMaxScaleOnAxis(),
                            view,
                            origin,
                            Theme.of(context).colorScheme.outlineVariant,
                          ),
                        ),
                      ),
                    ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _EdgePainter(
                          visibleEdges,
                          rects,
                          selection.edge,
                          Theme.of(context).colorScheme,
                          Theme.of(context).textTheme.bodySmall,
                          {
                            for (final c in displayBoard.cards)
                              c.id: ?cardShape(c),
                          },
                        ),
                      ),
                    ),
                  ),
                  for (final edge in visibleEdges)
                    if (rects[edge.from] case final from?)
                      if (rects[edge.to] case final to?)
                        edgeHitTarget(edge, from, to),
                  // Connector corners ('point' cards) draw nothing.
                  for (final card in visible.where(
                    (c) => c.type != 'point' && c.extra['role'] != 'year',
                  ))
                    Positioned(
                      left: card.x.toDouble() + origin,
                      top: card.y.toDouble() + origin,
                      width: card.w.toDouble(),
                      height: card.h.toDouble(),
                      child: Semantics(
                        label: isPicture(card)
                            ? 'Picture ${cardTitle(card.id, unnamed: '')}'
                                  .trim()
                            : '${card.type} card ${cardTitle(card.id)}',
                        selected: selection.contains(card.id),
                        child: GestureDetector(
                          key: ValueKey('board-card-${card.id}'),
                          behavior: HitTestBehavior.opaque,
                          onTapDown: (d) => _cardDown = d.globalPosition,
                          onTapCancel: () => _cardDown = null,
                          onTap: () => _tapOnCard(card.id),
                          onLongPressStart:
                              family != null && card.type == 'person'
                              ? (d) => familyMenu(card.id, d.globalPosition)
                              : (_) => setState(() {
                                  if (!selection.contains(card.id)) {
                                    selection.only(card.id, board);
                                  }
                                  selection.bar = true;
                                }),
                          onPanStart: (_) {
                            dragPosition = Offset.zero;
                            _startDrag();
                            setState(() {
                              if (!selection.contains(card.id)) {
                                selection.more || _adding
                                    ? selection.toggle(card.id, board)
                                    : selection.only(card.id, board);
                              }
                            });
                          },
                          onPanUpdate: (d) {
                            if (_dragFrom == null) return;
                            final scale = transform.value.getMaxScaleOnAxis();
                            dragPosition += d.delta / scale;
                            setState(
                              () => board = moveBoardItems(
                                board,
                                _dragFrom!,
                                selection,
                                dragPosition,
                              ),
                            );
                            scheduleSave();
                          },
                          onPanEnd: (_) => _endDrag(),
                          child: Opacity(
                            // Faded by a family tree filter or path (FV.2).
                            opacity: card.extra['faded'] == true ? 0.3 : 1,
                            child: _bracketed(
                              card,
                              Card(
                                // Words beside a bar in a plan have no box.
                                elevation: isPlainText(card)
                                    ? kElevation0
                                    : null,
                                margin: isPlainText(card)
                                    ? EdgeInsets.zero
                                    : null,
                                color: selection.contains(card.id)
                                    ? Theme.of(
                                        context,
                                      ).colorScheme.secondaryContainer
                                    : cardTint(context, card),
                                shape: selection.contains(card.id)
                                    ? selectedCardOutline(context, card)
                                    : card.extra['focus'] == true
                                    ? familyFocusOutline(context)
                                    : cardOutline(context, card),
                                child: Stack(
                                  children: [
                                    Positioned.fill(
                                      child: Padding(
                                        // A record fills its card edge to edge, like the print.
                                        padding: isBoardShape(card)
                                            ? boardShapePadding(card)
                                            : card.type == 'record'
                                            ? EdgeInsets.zero
                                            : card.type == 'person'
                                            // Two lines of name and one below fit.
                                            ? const EdgeInsets.symmetric(
                                                horizontal: 10,
                                                vertical: kSpace8,
                                              )
                                            : switch (cardShape(card)) {
                                                // A diamond's label sits in its middle half.
                                                'diamond' =>
                                                  EdgeInsets.symmetric(
                                                    horizontal: card.w * 0.25,
                                                    vertical: card.h * 0.25,
                                                  ),
                                                'stadium' || 'circle' =>
                                                  EdgeInsets.symmetric(
                                                    horizontal: card.h * 0.25,
                                                    vertical: math.min(
                                                      6,
                                                      textMargin(card),
                                                    ),
                                                  ),
                                                _ => EdgeInsets.symmetric(
                                                  horizontal: isPlainText(card)
                                                      ? 0
                                                      : 10,
                                                  vertical: textMargin(card),
                                                ),
                                              },
                                        child: ClipRect(
                                          child: cardShape(card) == null
                                              ? content(card)
                                              : Center(child: content(card)),
                                        ),
                                      ),
                                    ),
                                    if (connecting)
                                      Positioned(
                                        right: 0,
                                        top: 4,
                                        child: Semantics(
                                          label:
                                              'Connect ${cardTitle(card.id)}',
                                          child: GestureDetector(
                                            key: ValueKey('connect-${card.id}'),
                                            onPanEnd: (d) => finishEdge(
                                              card,
                                              d.globalPosition,
                                            ),
                                            child: const Icon(
                                              Icons.radio_button_checked,
                                              size: 28,
                                            ),
                                          ),
                                        ),
                                      ),
                                    // On a small card the handle would cover the
                                    // text, so it waits until the card is chosen.
                                    if (card.locked)
                                      Positioned(
                                        right: kSpace4,
                                        bottom: kSpace4,
                                        child: Icon(
                                          Icons.lock_outline,
                                          key: ValueKey('lock-${card.id}'),
                                          size: kIconInline,
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurfaceVariant,
                                          semanticLabel: 'Locked',
                                        ),
                                      ),
                                    // A diamond leaves its corners empty: its
                                    // handle shows with its box, when chosen.
                                    if (!card.locked &&
                                        (selection.contains(card.id) ||
                                            (math.min(card.w, card.h) >= 50 &&
                                                !(isBoardShape(card) &&
                                                    cardShape(card) ==
                                                        'diamond'))))
                                      Positioned(
                                        right: 0,
                                        bottom: 0,
                                        child: Semantics(
                                          label: 'Resize ${cardTitle(card.id)}',
                                          child: GestureDetector(
                                            key: ValueKey('resize-${card.id}'),
                                            onPanStart: (_) => _startDrag(),
                                            onPanEnd: (_) => _endDrag(),
                                            onPanUpdate: (d) {
                                              final scale = transform.value
                                                  .getMaxScaleOnAxis();
                                              setState(
                                                () => board = board.resizeCard(
                                                  card.id,
                                                  (card.w + d.delta.dx / scale)
                                                      .clamp(80, 2000),
                                                  (card.h + d.delta.dy / scale)
                                                      .clamp(50, 2000),
                                                ),
                                              );
                                              scheduleSave();
                                            },
                                            child: const Icon(
                                              Icons.drag_handle,
                                              size: kIconSmall,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  for (final MapEntry(key: group, value: box)
                      in selectedGroupBoxes(displayBoard, selection).entries)
                    Positioned.fromRect(
                      rect: box.shift(const Offset(origin, origin)).inflate(8),
                      child: IgnorePointer(
                        child: DecoratedBox(
                          key: ValueKey('board-group-$group'),
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            borderRadius: BorderRadius.circular(kRadiusMedium),
                          ),
                        ),
                      ),
                    ),
                  if (marquee case final box?)
                    Positioned.fromRect(
                      rect: box.rect.shift(const Offset(origin, origin)),
                      child: IgnorePointer(
                        child: DecoratedBox(
                          key: const Key('board-marquee'),
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            color: Theme.of(
                              context,
                            ).colorScheme.primary.withValues(alpha: 0.12),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            BoardColorSurface(
              colors: colors,
              host: this,
              transform: transform,
              focus: canvasFocus,
              enabled: family == null,
              onChanged: () => setState(() {}),
              child: BoardInkSurface(
                pen: pen,
                board: board,
                transform: transform,
                origin: origin,
                focus: canvasFocus,
                enabled: family == null && !colors.on,
                selected: selection.strokes,
                onChange: change,
                onClose: () => setState(pen.toggle),
                child: BoardPictureDrop(
                  onDrop: (files, at) {
                    if (familyTakesNone()) return;
                    dropBoardPictures(
                      context,
                      files,
                      (pictures) => addPictures(
                        pictures,
                        at:
                            transform.toScene(at) -
                            const Offset(origin, origin),
                      ),
                    );
                  },
                  child: viewer,
                ),
              ),
            ),
            // The years stay on screen (on paper they are on the board).
            if (years != null)
              FamilyYearRuler(
                axis: years,
                transform: transform,
                origin: origin,
              ),
          ],
        );
      },
    ),
  );

  Widget _bracketed(BoardCard card, Widget child) =>
      isBoardShape(card) && child is Card
      ? BoardShapeView(
          card: card,
          fill: child.color,
          selected: selection.contains(card.id),
          child: child.child!,
        )
      : card.extra['adopted'] == true
      ? CustomPaint(
          key: ValueKey('family-adopted-${card.id}'),
          foregroundPainter: FamilyBracketsPainter(
            Theme.of(context).colorScheme.tertiary,
          ),
          child: child,
        )
      : child;
}

class _EdgePainter extends CustomPainter {
  _EdgePainter(
    this.edges,
    this.rects,
    this.selected,
    this.colors,
    this.labelStyle, [
    this.shapes = const {},
  ]);
  final Map<String, String> shapes;
  final List<BoardEdge> edges;
  final Map<String, Rect> rects;
  final String? selected;
  final ColorScheme colors;
  final TextStyle? labelStyle;
  @override
  void paint(Canvas canvas, Size size) {
    // Labels go over every line, so no line runs through a text.
    final labels = <VoidCallback>[];
    for (final edge in edges) {
      final a = rects[edge.from];
      final b = rects[edge.to];
      if (a == null || b == null) continue;
      const o = Offset(_WhiteboardState.origin, _WhiteboardState.origin);
      EdgeBox box(Rect r) => (x: r.left, y: r.top, w: r.width, h: r.height);
      final route = edgeRoute(
        edge,
        box(a),
        box(b),
        fromShape: shapes[edge.from],
        toShape: shapes[edge.to],
      );
      if (route == null) continue;
      final points = [for (final (x, y) in route) Offset(x, y) + o];
      final tail = points.first;
      final tip = points.last;
      final style = edgeStyleOf(edge);
      final color = edge.id == selected ? colors.primary : colors.outline;
      final paint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = edge.id == selected ? 3 : 2;
      paintEdgeLine(canvas, points, style.style, paint);
      for (final (kind, end, from) in [
        (style.head, tip, points[points.length - 2]),
        (style.tail, tail, points[1]),
      ]) {
        paintEdgeEnd(
          canvas,
          kind,
          end,
          from,
          color: color,
          surface: colors.surface,
        );
      }
      if (edge.extra['sign'] case final String sign) {
        labels.add(
          familySignLabel(
            canvas,
            sign: sign,
            label: edge.label,
            style: labelStyle ?? const TextStyle(),
            middle: switch (routeMidpoint(route, at: edgeLabelAt(edge))) {
              (final x, final y) => Offset(x, y) + o,
            },
            from: tail,
            to: tip,
            colors: colors,
          ),
        );
      } else if (edge.label.isNotEmpty) {
        final text = TextPainter(
          text: TextSpan(
            text: edge.label,
            style: labelStyle?.copyWith(color: colors.onSurface),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: 160);
        final (mx, my) = routeMidpoint(route, at: edgeLabelAt(edge));
        final mid = Offset(mx, my) + o;
        final box = Rect.fromCenter(
          center: mid,
          width: text.width + 8,
          height: text.height + 4,
        );
        labels.add(() {
          canvas.drawRect(box, Paint()..color = colors.surface);
          text.paint(canvas, box.topLeft + const Offset(4, 2));
        });
      }
    }
    for (final label in labels) {
      label();
    }
  }

  @override
  bool shouldRepaint(covariant _EdgePainter oldDelegate) => true;
}

/// Text without a box: the dates and names beside the bars of a plan.
bool isPlainText(BoardCard card) =>
    card.type == 'text' && card.extra['plain'] == true;

/// Space above and below a card's text: 10, or less on a card that is just
/// high enough for its own lines (20 each, inside the 4 px margin of a box).
double textMargin(BoardCard card) {
  final text = card.ref == null ? card.text : null;
  if (text == null) return 10;
  final lines = '\n'.allMatches(text).length + 1;
  final margin = isPlainText(card) ? 0 : 8;
  return ((card.h - margin - 20 * lines) / 2).clamp(0, 10).toDouble();
}

/// A saved view the board can be shown with: a zoom outside 0.1 to 4 (a
/// damaged file may say 0, which no view can be made from) is brought inside.
BoardViewport readableViewport(BoardViewport v) {
  final zoom = v.zoom.isFinite ? v.zoom.clamp(0.1, 4) : 1;
  final x = v.x.isFinite ? v.x : 0, y = v.y.isFinite ? v.y : 0;
  if (zoom == v.zoom && x == v.x && y == v.y) return v;
  return BoardViewport(x: x, y: y, zoom: zoom, extra: v.extra);
}

/// The setting that keeps where this device last looked at a board.
String boardLookPref(String id) => 'whiteboard.$id.look';

String boardViewText(BoardViewport v) => '${v.x} ${v.y} ${v.zoom}';

/// The view [boardViewText] wrote; null when there is none to read.
BoardViewport? boardViewFrom(String? text) => switch ([
  for (final part in (text ?? '').split(' ')) num.tryParse(part),
]) {
  [final x?, final y?, final zoom?] => BoardViewport(x: x, y: y, zoom: zoom),
  _ => null,
};

/// A card's own colour (`#rrggbb`, e.g. a journey step's score) as a light
/// tint of the card surface, so text keeps its contrast in both themes.
Color? cardTint(BuildContext context, BoardCard card) {
  if (isPlainText(card)) return Colors.transparent;
  final hex = card.color;
  if (hex == null || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(hex)) return null;
  final colour = Color(int.parse(hex.substring(1), radix: 16) | 0xFF000000);
  // A palette colour is shown as it is, not as a tint.
  if (card.extra['swatch'] == true) return colour;
  return Color.alphaBlend(
    colour.withValues(alpha: 0.28),
    Theme.of(context).colorScheme.surfaceContainerLow,
  );
}

/// Flowchart outlines: a decision is a diamond, start and end are stadiums.
/// Null keeps the theme's card shape.
ShapeBorder? cardOutline(BuildContext context, BoardCard card) {
  if (isPlainText(card)) return const RoundedRectangleBorder();
  final side = BorderSide(color: Theme.of(context).colorScheme.outline);
  return switch (cardShape(card)) {
    'diamond' => StarBorder.polygon(sides: 4, squash: 1, side: side),
    'stadium' || 'circle' => StadiumBorder(side: side),
    'round' => RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(kRadiusLarge),
      side: side,
    ),
    _ => null,
  };
}

/// The outline of a selected card: its own shape with the selection's line.
ShapeBorder selectedCardOutline(BuildContext context, BoardCard card) {
  final side = boardSelectionSide(context);
  final shape = cardOutline(context, card);
  return shape is OutlinedBorder
      ? shape.copyWith(side: side)
      : RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusMedium),
          side: side,
        );
}

/// Print and export layouts for a board: the whole board on one page (A4, A3,
/// or a full-size poster a print dialog scales to any paper), or readable A4
/// pages. Pops `(fit,)`, the anthorum-diagram `fit` option (null = pages).
class BoardPrintSheet extends StatelessWidget {
  const BoardPrintSheet({super.key});

  static const layouts = <(String?, String, String)>[
    ('a4', 'One page, A4', 'The whole board on one sheet'),
    ('a3', 'One page, A3', 'Larger text when printed on A3'),
    ('poster', 'One page, full size', 'Poster: zoom in, or scale to any paper'),
    (null, 'Readable pages', 'A4 pages at a readable text size'),
  ];

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'Print or export PDF',
    children: [
      for (final (fit, title, subtitle) in layouts)
        ListTile(
          key: ValueKey('board-print-${fit ?? 'pages'}'),
          leading: Icon(
            fit == null ? Icons.auto_stories_outlined : Icons.crop_landscape,
          ),
          title: Text(title),
          subtitle: Text(subtitle),
          onTap: () => Navigator.pop(context, (fit,)),
        ),
    ],
  );
}
