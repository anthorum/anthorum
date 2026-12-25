import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../table/record_peek.dart' show lockReasonText;
import '../table/record_peek.dart' show PickRelation;

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        Board,
        familyFields,
        familyOf,
        notePicture,
        picturePaths,
        picturesField,
        VaultIndex,
        VaultStorage,
        boardPath,
        familyBoard,
        readBoard,
        familyPackJson,
        isFamilyPackOld,
        ontologyDir,
        parseGitHubRepo,
        writeBoard;

import 'app_icons.dart';
import '../diagnostics/app_log.dart';
import '../calendar_feeds.dart' show googleCalendarTemplateUrl;
import '../models.dart';
import 'constants.dart';
import 'ds/property_pill.dart';
import 'ds/record_properties.dart';
import 'snack.dart';
import 'task_pictures.dart';
import 'whiteboard.dart';

/// What the Family tree button needs; a header without it has no button.
class FamilyTreeHost {
  const FamilyTreeHost({
    required this.storage,
    required this.index,
    this.deviceId = 'unknown',
    this.onOpenBoard,
    this.onOpenPath,
    this.onAddPicture,
    this.prefs,
    this.onPrefs,
  });
  final VaultStorage storage;
  final VaultIndex index;
  final String deviceId;

  /// Opens the saved board; the default pushes the whiteboard.
  final void Function(BuildContext context, Board board)? onOpenBoard;

  /// Opens the page of a person in the tree [board].
  final void Function(Board board, String path)? onOpenPath;

  /// Asks for a picture of the person and writes it on their page; gives its
  /// path, or null when there is none.
  final Future<String?> Function(NoteRef person)? onAddPicture;

  /// See [Whiteboard.prefs]; read when the board opens.
  final Map<String, String> Function()? prefs;
  final ValueChanged<Map<String, String>>? onPrefs;
}

/// What a family tree shows, whatever its cards' places: its people and the
/// lines between them. The pieces of a children's bar are left out, because
/// they depend on the order of the cards.
String _familyLinks(Board board) {
  bool onBar(String id) => id.contains(':bar');
  final parts = [
    for (final c in board.cards)
      if (c.type == 'person') c.id,
    for (final e in board.edges)
      if (!onBar(e.from) || !onBar(e.to))
        '${e.id} ${e.extra['style'] ?? ''} ${e.label}',
  ]..sort();
  return sha256.convert(utf8.encode(parts.join('\n'))).toString();
}

/// Changes with any card or line that the owner moves, adds or removes.
String _familyPlaces(Board board) {
  final parts = [
    for (final c in board.cards)
      c.type == 'point'
          ? c.id
          : '${c.id} ${c.x.round()} ${c.y.round()} ${c.w.round()} ${c.h.round()}',
  ]..sort();
  return sha256
      .convert(utf8.encode('${_familyLinks(board)}\n${parts.join('\n')}'))
      .toString();
}

/// Whether the owner put something on [board] that a new drawing would lose
/// and that [_familyPlaces] does not see: a frame, ink, a colour, a group, a
/// lock or a changed line.
bool _familyMarked(Board board) =>
    board.frames.isNotEmpty ||
    board.strokes.isNotEmpty ||
    board.cards.any(
      (c) =>
          c.color != null ||
          c.text != null ||
          c.group != null ||
          c.locked ||
          c.extra.isNotEmpty,
    ) ||
    board.edges.any(
      (e) => e.extra.keys.any((key) => key != 'head' && key != 'style'),
    );

/// The saved tree [id], or null when its file cannot be read: one damaged tree
/// must not keep the others from opening. The file itself is left alone.
Future<Board?> _readTree(VaultStorage storage, String id) async {
  try {
    return await readBoard(storage, id);
  } catch (error, stack) {
    unawaited(AppLog.instance?.record('family tree $id', error, stack));
    return null;
  }
}

/// The saved trees of [person], the most recently changed first.
Future<List<Board>> _savedFamilyTrees(
  VaultStorage storage,
  NoteRef person,
) async {
  if (!await storage.exists('boards')) return [];
  final name = RegExp(
    '^family-${RegExp.escape(person.id)}(?:-(\\d+))?\\.board\\.json\$',
  );
  final found = [
    for (final e in await storage.list(path: 'boards'))
      if (!e.isDirectory)
        if (name.firstMatch(e.path.split('/').last) case final match?)
          (
            id: e.path.split('/').last.replaceFirst('.board.json', ''),
            copy: int.tryParse(match.group(1) ?? '') ?? 1,
            modified: e.modified ?? DateTime(0),
          ),
  ];
  found.sort((a, b) {
    final byTime = b.modified.compareTo(a.modified);
    return byTime != 0 ? byTime : b.copy.compareTo(a.copy);
  });
  return [
    for (final f in found)
      // `family-ann-2` can also be the tree of a person with the id `ann-2`.
      if (await _readTree(storage, f.id) case final board?
          when board.scopeEntity == person.id)
        board,
  ];
}

/// The family tree of [person]: the person and every reachable relative, on a
/// board pinned to the person. Installs the family pack when missing (never
/// overwrites a changed one).
///
/// The saved tree opens again while the family is the same. Once the family
/// has changed, a tree that nobody rearranged is drawn again in place; a
/// rearranged one stays, and the new drawing is saved next to it. When a saved
/// tree holds more people than the new drawing, that tree is returned and
/// nothing is written.
Future<Board> createFamilyTreeBoard(FamilyTreeHost host, NoteRef person) async {
  final storage = host.storage;
  final pack = '$ontologyDir/family.json';
  if (!await storage.exists(pack)) {
    await storage.createDirectory(ontologyDir);
    await storage.writeText(pack, familyPackJson());
  } else if (isFamilyPackOld(await storage.readText(pack))) {
    // An untouched earlier pack gains the newer fields.
    await storage.writeText(pack, familyPackJson());
  }
  // Parents, adoptive parents, spouses and partners, until no new person
  // turns up.
  final family = familyOf(person.id, host.index.notes);
  final drawn = familyBoard(
    family.people,
    titleOf: (id) => family.titles[id] ?? id,
    extras: family.extras,
  );
  // A drawing that finds fewer people than a saved tree of this person is
  // missing data (0.38.4 lost every spouse written as a bare id): open the
  // saved tree instead of saving a worse one.
  int people(Board b) => b.cards.where((c) => c.type == 'person').length;
  final found = people(drawn);
  final saved = await _savedFamilyTrees(storage, person);
  Board? best;
  for (final board in saved) {
    if (best == null || people(board) > people(best)) best = board;
  }
  if (best != null && people(best) > found) return best;
  final links = _familyLinks(drawn);
  for (final board in saved) {
    // An older saved tree has no `familyLinks`: its own lines tell.
    if ((board.scopeExtra['familyLinks'] ?? _familyLinks(board)) == links) {
      return board;
    }
  }
  final untouched = saved
      .where(
        (b) =>
            b.scopeExtra['familyPlaces'] == _familyPlaces(b) &&
            !_familyMarked(b),
      )
      .firstOrNull;
  var id = untouched?.id ?? 'family-${person.id}';
  if (untouched == null) {
    for (var n = 2; await storage.exists(boardPath(id)); n++) {
      id = 'family-${person.id}-$n';
    }
  }
  final board = Board.fromJson({
    ...?untouched?.extra,
    ...drawn.toJson(),
    'id': id,
    'title': untouched?.title ?? '${person.title} family tree',
    'scope': {
      ...?untouched?.scopeExtra,
      ...drawn.scopeExtra,
      'entity': person.id,
      'familyLinks': links,
      'familyPlaces': _familyPlaces(drawn),
    },
  });
  await writeBoard(storage, board);
  return board;
}

/// The page of a saved family tree, the same from every entry.
Route<void> familyTreeRoute(
  FamilyTreeHost host,
  Board board, {
  Future<Uint8List?> Function(String path)? imageResolver,
}) => MaterialPageRoute<void>(
  builder: (_) => Whiteboard(
    board: board,
    storage: host.storage,
    index: host.index,
    deviceId: host.deviceId,
    imageResolver: imageResolver,
    onOpenPath: host.onOpenPath == null
        ? null
        : (path) => host.onOpenPath!(board, path),
    onAddPicture: host.onAddPicture,
    prefs: host.prefs?.call() ?? const {},
    onPrefs: host.onPrefs,
  ),
);

/// The tree More > Family tree opens, so it is two taps from anywhere
/// (persona journey F-004): the tree of the person whose saved family tree
/// (`boards/family-*.board.json`) changed last, up to date as on their own
/// page ([createFamilyTreeBoard]). With none saved yet, it draws the tree of
/// the person with the most family links ([createFamilyTreeBoard] draws every
/// reachable relative, so any well-linked person gives the whole tree).
/// Returns null when the vault has no person with family links.
Future<Board?> openFamilyTreeBoard(FamilyTreeHost host) async {
  final storage = host.storage;
  if (await storage.exists('boards')) {
    final saved =
        [
          for (final e in await storage.list(path: 'boards'))
            if (!e.isDirectory &&
                e.path.split('/').last.startsWith('family-') &&
                e.path.endsWith('.board.json'))
              e,
        ]..sort(
          (a, b) =>
              (b.modified ?? DateTime(0)).compareTo(a.modified ?? DateTime(0)),
        );
    for (final e in saved) {
      final id = e.path
          .split('/')
          .last
          .replaceFirst(RegExp(r'\.board\.json$'), '');
      final board = await _readTree(storage, id);
      if (board == null) continue;
      final person = host.index.notes
          .where((n) => n.id == board.scopeEntity)
          .firstOrNull;
      return person == null ? board : createFamilyTreeBoard(host, person);
    }
  }
  // `[[id|Name]]` links, several to a value ("[[a]], [[b]]"), or bare ids and
  // names with commas between them ([familyFields]).
  int links(NoteRef n) {
    var count = 0;
    for (final f in familyFields) {
      final raw = n.properties[f];
      for (final item in raw is List ? raw : [?raw]) {
        final text = '$item';
        count += text.contains('[[')
            ? '[['.allMatches(text).length
            : text.split(',').where((part) => part.trim().isNotEmpty).length;
      }
    }
    return count;
  }

  final people = [
    for (final n in host.index.notes)
      if (n.kind == 'person') n,
  ];
  final linked = [
    for (final n in people)
      if (links(n) case final count when count > 0) (note: n, count: count),
  ]..sort((a, b) => b.count.compareTo(a.count));
  // Bare words may name nobody ("unknown"): the first one with a relative.
  for (final person in linked.take(20)) {
    if (familyOf(person.note.id, people).people.length > 1) {
      return createFamilyTreeBoard(host, person.note);
    }
  }
  return null;
}

/// A Logseq-style info card for an entity note (person/place/org…): avatar,
/// title + kind, aliases, and its `properties` (email tappable), shown above the
/// note body. Collapsed by default (title, kind, relationships and a Details
/// toggle) so the body stays on screen; aliases, tags and properties show when
/// expanded.
class EntityHeader extends StatefulWidget {
  const EntityHeader({
    super.key,
    required this.note,
    required this.onOpenUrl,
    this.imageResolver,
    this.onChangeKindIcon,
    this.onOpenBoard,
    this.onOpenTimeline,
    this.onOpenLoans,
    this.relationships,
    this.onGithubChanged,
    this.onFillInfo,
    this.onEditDetails,
    this.onAddPicture,
    this.onSetPictures,
    this.columns,
    this.onPropertyChanged,
    this.onListChanged,
    this.lockedReason,
    this.resolveLink,
    this.pickRelation,
    this.familyTree,
    this.onAddParent,
    this.onAddFamilyParent,
  });

  final FamilyTreeHost? familyTree;

  /// Adds a "Part of" parent. On a phone it is a More entry, because the
  /// relationship row's own "+ add" was cut off (persona night N-006).
  final VoidCallback? onAddParent;

  /// Links a mother or father. With it "Add parent" means that, and
  /// [onAddParent] is called "Part of…".
  final VoidCallback? onAddFamilyParent;

  /// Opens the one metadata editor (`key:: value` lines).
  final VoidCallback? onEditDetails;

  /// Asks for a picture of a person; null when the page is locked.
  final VoidCallback? onAddPicture;

  /// Writes the page's `pictures`; null when the page is locked.
  final ValueChanged<List<String>>? onSetPictures;

  /// Requests a draft of this page from public sources (Incoming > Fill info).
  final VoidCallback? onFillInfo;
  final ValueChanged<String>? onGithubChanged;
  final Widget? relationships;
  final VoidCallback? onChangeKindIcon;
  final VoidCallback? onOpenBoard;
  final VoidCallback? onOpenTimeline;
  final VoidCallback? onOpenLoans;
  final NoteRef note;
  final void Function(String url) onOpenUrl;
  final Future<Uint8List?> Function(String path)? imageResolver;
  final List<TableColumn>? columns;
  final void Function(String key, String text)? onPropertyChanged;

  /// Called instead of [onPropertyChanged] for links and several values,
  /// also with what the field showed before.
  final void Function(String key, String before, String after)? onListChanged;
  final String? lockedReason;
  final ResolveLink? resolveLink;
  final PickRelation? pickRelation;

  @override
  State<EntityHeader> createState() => _EntityHeaderState();
}

class _EntityHeaderState extends State<EntityHeader> {
  // ponytail: expanded state lives for the app session only; persist it per
  // page if people want it kept across restarts.
  static final _expandedIds = <String>{};

  NoteRef get note => widget.note;
  ValueChanged<String>? get onGithubChanged => widget.onGithubChanged;
  Widget? get relationships => widget.relationships;
  VoidCallback? get onChangeKindIcon => widget.onChangeKindIcon;
  VoidCallback? get onOpenBoard => widget.onOpenBoard;
  VoidCallback? get onOpenTimeline => widget.onOpenTimeline;
  VoidCallback? get onOpenLoans => widget.onOpenLoans;
  VoidCallback? get onFillInfo => widget.onFillInfo;
  VoidCallback? get onEditDetails => widget.onEditDetails;
  void Function(String url) get onOpenUrl => widget.onOpenUrl;
  Future<Uint8List?> Function(String path)? get imageResolver =>
      widget.imageResolver;

  bool get _isPublic =>
      note.properties['public'] == true ||
      '${note.properties['public']}' == 'true';

  String? get _avatarPath => notePicture(note);

  void _openPictures() {
    final own = picturePaths(note.properties[picturesField]);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TaskPicturesPage(
          title: note.title,
          pictures: own.isEmpty ? [_avatarPath!] : own,
          read: imageResolver!,
          // A picture in the page's text is removed there.
          onChanged: own.isEmpty ? null : widget.onSetPictures,
        ),
      ),
    );
  }

  Future<void> _familyTree() async {
    final host = widget.familyTree!;
    try {
      final board = await createFamilyTreeBoard(host, note);
      if (!mounted) return;
      if (host.onOpenBoard != null) {
        host.onOpenBoard!(context, board);
      } else {
        await Navigator.of(
          context,
        ).push(familyTreeRoute(host, board, imageResolver: imageResolver));
      }
    } catch (error, stack) {
      if (mounted) {
        showError(
          ScaffoldMessenger.of(context),
          'draw the family tree',
          error,
          stack: stack,
        );
      }
    }
  }

  /// The whole header when collapsed: one 48 dp row. Relationship chips and
  /// Details scroll sideways on one line; Timeline and the entity menu stay
  /// pinned at the row's end (Compact UI rule: no control row of its own).
  /// The title and kind are in the app bar, so the header does not repeat them.
  Widget _chipRow(
    BuildContext context, {
    required bool expanded,
    required bool showDetails,
    required int detailCount,
    required String? calendarUrl,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final menu = <PopupMenuEntry<VoidCallback>>[
      if (widget.onAddFamilyParent != null)
        PopupMenuItem(
          key: const Key('entity-add-family-parent'),
          value: widget.onAddFamilyParent!,
          child: const Text('Add parent'),
        ),
      if (narrow && widget.onAddParent != null)
        PopupMenuItem(
          key: const Key('entity-add-parent'),
          value: widget.onAddParent!,
          child: Text(
            widget.onAddFamilyParent == null ? 'Add parent' : 'Part of…',
          ),
        ),
      if (onOpenBoard != null)
        PopupMenuItem(
          key: const Key('entity-board-button'),
          value: onOpenBoard!,
          child: const Text('Board'),
        ),
      if (onFillInfo != null)
        PopupMenuItem(
          key: const Key('entity-fill-info'),
          value: onFillInfo!,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Fill info'),
            // Private pages fill from the vault only; say how to widen it
            // here instead of on a row of its own under the title.
            subtitle: _isPublic
                ? null
                : const Text('Mark public to search the web'),
          ),
        ),
      if (onOpenLoans != null)
        PopupMenuItem(
          key: const Key('entity-loans'),
          value: onOpenLoans!,
          child: const Text('Loans'),
        ),
      if (widget.familyTree != null && note.kind == 'person')
        PopupMenuItem(
          key: const Key('entity-family-tree'),
          value: () => unawaited(_familyTree()),
          child: const Text('Family tree'),
        ),
      if (note.kind == 'person' && widget.onAddPicture != null)
        PopupMenuItem(
          key: const Key('entity-add-picture'),
          value: widget.onAddPicture!,
          child: Text(_avatarPath == null ? 'Add picture' : 'Change picture'),
        ),
      if (onEditDetails != null)
        PopupMenuItem(
          key: const Key('entity-edit-details'),
          value: onEditDetails!,
          child: const Text('Edit details'),
        ),
      if (calendarUrl != null)
        PopupMenuItem(
          key: const Key('entity-google-calendar'),
          value: () => onOpenUrl(calendarUrl),
          child: const Text('Add to Google Calendar'),
        ),
      if (onChangeKindIcon != null)
        PopupMenuItem(
          key: const Key('entity-kind-icon'),
          value: onChangeKindIcon!,
          child: const Text('Change kind icon'),
        ),
    ];
    return SizedBox(
      key: const Key('entity-chip-row'),
      height: kMinTapTarget,
      child: Row(
        children: [
          if (_avatarPath != null && imageResolver != null) ...[
            Semantics(
              label: 'Picture of ${note.title}',
              button: true,
              child: InkWell(
                key: const Key('entity-picture'),
                customBorder: const CircleBorder(),
                onTap: _openPictures,
                child: SizedBox.square(
                  dimension: kMinTapTarget,
                  child: Center(
                    child: _Avatar(
                      path: _avatarPath,
                      kind: note.kind,
                      imageResolver: imageResolver,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: kSpace8),
          ],
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  // Details first: the page's own fields, never scrolled
                  // out of view behind a long relationship list.
                  if (showDetails) ...[
                    ActionChip(
                      key: const Key('entity-details-toggle'),
                      avatar: Icon(
                        expanded ? Icons.expand_less : Icons.expand_more,
                        size: kIconDense,
                        color: scheme.onSurfaceVariant,
                      ),
                      label: Text(
                        expanded ? 'Hide details' : 'Details ($detailCount)',
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onPressed: () => setState(() {
                        if (!_expandedIds.remove(note.id)) {
                          _expandedIds.add(note.id);
                        }
                      }),
                    ),
                    const SizedBox(width: kSpace8),
                  ],
                  ?relationships,
                ],
              ),
            ),
          ),
          if (onOpenTimeline != null)
            IconButton(
              key: const Key('entity-timeline'),
              tooltip: 'Timeline',
              onPressed: onOpenTimeline,
              icon: const Icon(Icons.timeline),
            ),
          if (menu.isNotEmpty)
            PopupMenuButton<VoidCallback>(
              key: const Key('entity-more'),
              tooltip: 'More',
              icon: const Icon(AppIcons.overflow, size: kIcon),
              onSelected: (callback) => callback(),
              itemBuilder: (context) => menu,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final expanded = _expandedIds.contains(note.id);
    final calendarUrl = note.kind == 'event'
        ? googleCalendarTemplateUrl(note)
        : null;
    final tags = note.tags.where((tag) => tag != note.kind).toList();
    final properties = note.properties.entries
        .where(
          (e) =>
              e.key != 'part_of' &&
              e.key != 'github' &&
              e.key != picturesField &&
              e.value != null &&
              '${e.value}'.trim().isNotEmpty,
        )
        .toList();
    final detailCount =
        note.aliases.length +
        tags.length +
        properties.length +
        (note.kind == 'project' && onGithubChanged != null ? 1 : 0);
    final columns = widget.columns;
    final showDetails = detailCount > 0 || (columns?.length ?? 0) > 1;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: kSpace12, right: kSpace4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _chipRow(
                context,
                expanded: expanded,
                showDetails: showDetails,
                detailCount: detailCount,
                calendarUrl: calendarUrl,
              ),
              if (expanded && note.aliases.isNotEmpty) ...[
                const SizedBox(height: kSpace4),
                _Chips(labels: note.aliases),
              ],
              if (expanded && tags.isNotEmpty) ...[
                const SizedBox(height: kSpace4),
                _Chips(labels: tags),
              ],
              if (expanded && note.kind == 'project' && onGithubChanged != null)
                _GithubField(
                  key: ValueKey('github-${note.id}'),
                  value: note.properties['github'] as String? ?? '',
                  onChanged: onGithubChanged!,
                ),
              if (expanded && columns != null)
                RecordProperties(
                  columns: columns,
                  // Title first, then each column as the note stores it.
                  values: [
                    note.title,
                    for (final column in columns.skip(1))
                      cellText(
                        note.properties[column.name],
                        column,
                        resolve: widget.resolveLink,
                      ),
                  ],
                  onPickLink: widget.pickRelation == null
                      ? null
                      : (index) async {
                          final column = columns[index];
                          final picked = await widget.pickRelation!(
                            context,
                            column,
                            cellText(
                              note.properties[column.name],
                              column,
                              resolve: widget.resolveLink,
                            ),
                            rowPath: note.path,
                          );
                          return picked == null || picked.id.isEmpty
                              ? null
                              : (id: picked.id, title: picked.title);
                        },
                  onOpenUrl: onOpenUrl,
                  lockedReason: widget.lockedReason == null
                      ? null
                      : lockReasonText(widget.lockedReason!),
                  onChanged: (index, text) =>
                      widget.onPropertyChanged?.call(columns[index].name, text),
                  onListChanged: widget.onListChanged == null
                      ? null
                      : (index, before, after) => widget.onListChanged!(
                          columns[index].name,
                          before,
                          after,
                        ),
                )
              else if (expanded)
                for (final entry in properties)
                  _PropertyRow(
                    name: entry.key,
                    value: '${entry.value}',
                    onOpenUrl: onOpenUrl,
                  ),
            ],
          ),
        ),
        const Divider(height: 1),
      ],
    );
  }
}

/// The GitHub repository of a project. Saved with Enter and on leaving the
/// field; what is not a repository name stays in the field and says so.
class _GithubField extends StatefulWidget {
  const _GithubField({super.key, required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  State<_GithubField> createState() => _GithubFieldState();
}

class _GithubFieldState extends State<_GithubField> {
  late final _text = TextEditingController(text: widget.value);
  late String _saved = widget.value;
  String? _problem;

  @override
  void didUpdateWidget(_GithubField old) {
    super.didUpdateWidget(old);
    if (widget.value == old.value) return;
    if (_text.text == _saved) _text.text = widget.value;
    _saved = widget.value;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final value = _text.text.trim();
    if (value == _saved.trim()) return;
    final valid = value.isEmpty || parseGitHubRepo(value) != null;
    setState(() => _problem = valid ? null : 'For example name/project');
    if (!valid) return;
    _saved = value;
    widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) => Focus(
    skipTraversal: true,
    canRequestFocus: false,
    onFocusChange: (focused) {
      if (!focused) _save();
    },
    child: TextField(
      controller: _text,
      decoration: InputDecoration(
        labelText: 'GitHub address, for example name/project',
        errorText: _problem,
      ),
      onSubmitted: (_) => _save(),
    ),
  );
}

class _Avatar extends StatefulWidget {
  const _Avatar({required this.path, required this.kind, this.imageResolver});

  final String? path;
  final String kind;
  final Future<Uint8List?> Function(String path)? imageResolver;

  @override
  State<_Avatar> createState() => _AvatarState();
}

class _AvatarState extends State<_Avatar> {
  /// Read once per picture, not on every rebuild.
  late Future<Uint8List?>? _picture = _read();

  Future<Uint8List?>? _read() =>
      widget.path == null ? null : widget.imageResolver?.call(widget.path!);

  @override
  void didUpdateWidget(_Avatar old) {
    super.didUpdateWidget(old);
    if (widget.path != old.path ||
        (widget.imageResolver == null) != (old.imageResolver == null)) {
      _picture = _read();
    }
  }

  @override
  Widget build(BuildContext context) {
    final fallback = CircleAvatar(
      radius: 20,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Icon(iconForKind(widget.kind), size: kIconSmall),
    );
    if (_picture == null) return fallback;
    return FutureBuilder<Uint8List?>(
      future: _picture,
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (data == null || data.isEmpty) return fallback;
        // Twice the circle: the shorter side of a photo still fills it.
        final side = (80 * MediaQuery.devicePixelRatioOf(context)).round();
        return CircleAvatar(
          radius: 20,
          backgroundImage: ResizeImage(
            MemoryImage(data),
            width: side,
            height: side,
            policy: ResizeImagePolicy.fit,
          ),
        );
      },
    );
  }
}

class _Chips extends StatelessWidget {
  const _Chips({required this.labels});

  final List<String> labels;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: kSpace4,
    runSpacing: kSpace4,
    children: [for (final label in labels) PropertyPill(label)],
  );
}

class _PropertyRow extends StatelessWidget {
  const _PropertyRow({
    required this.name,
    required this.value,
    required this.onOpenUrl,
  });

  final String name;
  final String value;
  final void Function(String url) onOpenUrl;

  bool get _isEmail =>
      name.toLowerCase() == 'email' ||
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value);
  bool get _isUrl => RegExp(r'^https?://').hasMatch(value);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tappable = _isEmail || _isUrl;
    final valueWidget = Text(
      value,
      style: TextStyle(color: tappable ? scheme.primary : null),
    );
    return Padding(
      padding: const EdgeInsets.only(top: kSpace8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            _isEmail
                ? Icons.alternate_email
                : _isUrl
                ? AppIcons.link
                : Icons.label_outline,
            size: kIconInline,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: kSpace8),
          SizedBox(
            width: 84,
            child: Text(
              name,
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: tappable
                ? InkWell(
                    onTap: () => onOpenUrl(
                      _isEmail && !_isUrl ? 'mailto:$value' : value,
                    ),
                    child: valueWidget,
                  )
                : valueWidget,
          ),
        ],
      ),
    );
  }
}
