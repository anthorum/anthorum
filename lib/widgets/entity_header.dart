import 'dart:async';
import 'dart:typed_data';

import '../table/record_peek.dart' show lockReasonText;
import '../table/record_peek.dart' show PickRelation;
import 'package:material_ui/material_ui.dart';
import 'package:tylog_core/table.dart';
import 'package:tylog_core/tylog_core.dart'
    show
        Board,
        familyOf,

        VaultIndex,
        VaultStorage,
        boardPath,
        familyBoard,
        readBoard,
        familyPackJson,
        isFamilyPackV1,
        ontologyDir,
        writeBoard;

import 'app_icons.dart';
import '../calendar_feeds.dart' show googleCalendarTemplateUrl;
import '../models.dart';
import 'constants.dart';
import 'ds/property_pill.dart';
import 'ds/record_properties.dart';
import 'snack.dart';
import 'whiteboard.dart';

/// What the Family tree button needs; a header without it has no button.
class FamilyTreeHost {
  const FamilyTreeHost({
    required this.storage,
    required this.index,
    this.deviceId = 'unknown',
    this.onOpenBoard,
  });
  final VaultStorage storage;
  final VaultIndex index;
  final String deviceId;

  /// Opens the saved board; the default pushes the whiteboard.
  final void Function(BuildContext context, Board board)? onOpenBoard;
}

/// Installs the family pack when missing (never overwrites a changed one), draws the person
/// and every reachable relative, and saves the drawing as a new board pinned to
/// the person. When a saved tree of the person holds more people than the new
/// drawing, that saved tree is returned and nothing is written.
Future<Board> createFamilyTreeBoard(FamilyTreeHost host, NoteRef person) async {
  final storage = host.storage;
  final pack = '$ontologyDir/family.json';
  if (!await storage.exists(pack)) {
    await storage.createDirectory(ontologyDir);
    await storage.writeText(pack, familyPackJson());
  } else if (isFamilyPackV1(await storage.readText(pack))) {
    // The untouched first pack gains partners and adoptive parents.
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
  Board? best;
  var id = 'family-${person.id}';
  for (var n = 2; await storage.exists(boardPath(id)); n++) {
    final saved = await readBoard(storage, id);
    if (saved != null && (best == null || people(saved) > people(best))) {
      best = saved;
    }
    id = 'family-${person.id}-$n';
  }
  if (best != null && people(best) > found) return best;
  final board = Board.fromJson({
    ...drawn.toJson(),
    'id': id,
    'title': '${person.title} family tree',
    'scope': {...drawn.scopeExtra, 'entity': person.id},
  });
  await writeBoard(storage, board);
  return board;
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
    this.columns,
    this.onPropertyChanged,
    this.lockedReason,
    this.resolveLink,
    this.pickRelation,
    this.familyTree,
  });

  final FamilyTreeHost? familyTree;

  /// Opens the one metadata editor (`key:: value` lines).
  final VoidCallback? onEditDetails;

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

  String? get _avatarPath => note.attachments
      .where((a) => a.kind == 'image')
      .map((a) => a.path)
      .firstOrNull;

  Future<void> _familyTree() async {
    final host = widget.familyTree!;
    try {
      final board = await createFamilyTreeBoard(host, note);
      if (!mounted) return;
      if (host.onOpenBoard != null) {
        host.onOpenBoard!(context, board);
      } else {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => Whiteboard(
              board: board,
              storage: host.storage,
              index: host.index,
              deviceId: host.deviceId,
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) showSnack(context, 'Could not draw the family tree: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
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
          padding: const EdgeInsets.symmetric(
            horizontal: kSpace12,
            vertical: kSpace4,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final narrow = constraints.maxWidth < 600;
                  // Narrow (phone): one row of icons with tooltips; labelled
                  // buttons wrapped onto two lines on the P30.
                  Widget action(
                    String key,
                    IconData icon,
                    String label,
                    VoidCallback onPressed,
                  ) => narrow
                      ? IconButton(
                          key: Key(key),
                          tooltip: label,
                          onPressed: onPressed,
                          icon: Icon(icon),
                        )
                      : TextButton.icon(
                          key: Key(key),
                          onPressed: onPressed,
                          icon: Icon(icon),
                          label: Text(label),
                        );
                  final actions = <Widget>[
                    if (onOpenTimeline != null)
                      action(
                        'entity-timeline',
                        Icons.timeline,
                        'Timeline',
                        onOpenTimeline!,
                      ),
                    if (onOpenBoard != null)
                      action(
                        'entity-board-button',
                        Icons.view_kanban_outlined,
                        'Board',
                        onOpenBoard!,
                      ),
                    if (onFillInfo != null)
                      action(
                        'entity-fill-info',
                        Icons.auto_awesome_outlined,
                        'Fill info',
                        onFillInfo!,
                      ),
                    if (onOpenLoans != null ||
                        (widget.familyTree != null && note.kind == 'person') ||
                        onEditDetails != null ||
                        calendarUrl != null)
                      PopupMenuButton<VoidCallback>(
                        key: const Key('entity-more'),
                        tooltip: 'More',
                        icon: const Icon(AppIcons.overflow, size: kIcon),
                        onSelected: (callback) => callback(),
                        itemBuilder: (context) => [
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
                        ],
                      ),
                  ];
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          IconButton(
                            tooltip: 'Change kind icon',
                            onPressed: onChangeKindIcon,
                            icon: _Avatar(
                              path: _avatarPath,
                              kind: note.kind,
                              imageResolver: imageResolver,
                            ),
                          ),
                          const SizedBox(width: kSpace8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  note.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.headlineSmall
                                      ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurface,
                                      ),
                                ),
                                Text(
                                  labelForKind(note.kind),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.labelMedium
                                      ?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                ),
                              ],
                            ),
                          ),
                          if (!narrow) ...actions,
                        ],
                      ),
                      if (narrow) Wrap(children: actions),
                      if (!_isPublic)
                        Text(
                          'Mark public to search the web',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  );
                },
              ),
              ?relationships,
              if (showDetails)
                Row(
                  children: [
                    if (showDetails)
                      TextButton.icon(
                        key: const Key('entity-details-toggle'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () => setState(() {
                          if (!_expandedIds.remove(note.id)) {
                            _expandedIds.add(note.id);
                          }
                        }),
                        icon: Icon(
                          expanded ? Icons.expand_less : Icons.expand_more,
                        ),
                        label: Text(
                          expanded ? 'Hide details' : 'Details ($detailCount)',
                        ),
                      ),
                  ],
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
                TextFormField(
                  key: ValueKey('github-${note.id}'),
                  initialValue: note.properties['github'] as String? ?? '',
                  decoration: const InputDecoration(
                    labelText: 'GitHub repository (owner/repo)',
                  ),
                  onFieldSubmitted: onGithubChanged,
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

class _Avatar extends StatelessWidget {
  const _Avatar({required this.path, required this.kind, this.imageResolver});

  final String? path;
  final String kind;
  final Future<Uint8List?> Function(String path)? imageResolver;

  @override
  Widget build(BuildContext context) {
    final fallback = CircleAvatar(
      radius: 20,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Icon(iconForKind(kind), size: kIconSmall),
    );
    if (path == null || imageResolver == null) return fallback;
    return FutureBuilder<Uint8List?>(
      future: imageResolver!(path!),
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (data == null || data.isEmpty) return fallback;
        final side = (40 * MediaQuery.devicePixelRatioOf(context)).round();
        return CircleAvatar(
          radius: 20,
          backgroundImage: ResizeImage(
            MemoryImage(data),
            width: side,
            height: side,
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
