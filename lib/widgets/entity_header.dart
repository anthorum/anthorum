import 'dart:async';
import 'dart:typed_data';

import 'package:anthorum_ui/table/record_peek.dart' show lockReasonText;
import 'package:anthorum_ui/table/record_peek.dart' show PickRelation;

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        Ontology,
        kCoreOntology,
        notePicture,
        picturePaths,
        picturesField,
        parseGitHubRepo;

import 'package:anthorum_ui/ds/app_icons.dart';
import '../calendar_feeds.dart' show googleCalendarTemplateUrl;
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/extension.dart';
import 'package:anthorum_ui/ds/property_pill.dart';
import 'package:anthorum_ui/ds/record_properties.dart';
import 'task_pictures.dart';

/// The line under an entity page's title: its kind, then its other names.
String entitySubtitle(NoteRef note) {
  final label = labelForKind(note.kind);
  final names = note.aliases.where((name) => name != note.title);
  return [
    label == kUnnamedKind ? note.kind : label,
    if (names.isNotEmpty) 'also ${names.join(', ')}',
  ].join(' · ');
}

/// Saves the detail that is being typed, if any, by leaving its field. For when
/// the app goes to the background or quits: no field hears of that.
void leaveOpenDetail() {
  final manager = FocusManager.instance, focus = manager.primaryFocus;
  if (focus?.context?.findAncestorWidgetOfExactType<EntityHeader>() == null) {
    return;
  }
  // An emptied one stays open: the new text may come from another app.
  final field = focus!.context!.findAncestorStateOfType<EditableTextState>();
  if (field?.textEditingValue.text.trim().isEmpty ?? false) return;
  focus.unfocus();
  manager.applyFocusChangesIfNeeded();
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
    this.extensionActions = const [],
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
    this.onAddParent,
    this.onAddFamilyParent,
    this.onMoveOut,
    this.onPutBack,
  });

  /// Moves a project or trip into a vault of its own.
  final VoidCallback? onMoveOut;

  /// Brings a project back from its own vault.
  final VoidCallback? onPutBack;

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
  final Future<bool> Function(List<String> pictures)? onSetPictures;

  /// Requests a draft of this page from public sources (Incoming > Fill info).
  final VoidCallback? onFillInfo;
  final ValueChanged<String>? onGithubChanged;
  final Widget? relationships;
  final VoidCallback? onChangeKindIcon;
  final VoidCallback? onOpenBoard;
  final VoidCallback? onOpenTimeline;

  /// Rows of extensions in the menu, with what a tap does.
  final List<(ExtensionLine, VoidCallback)> extensionActions;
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

  /// A GitHub address that is not one yet, kept while Details is closed.
  final _githubDrafts = <String, String>{};

  NoteRef get note => widget.note;
  ValueChanged<String>? get onGithubChanged => widget.onGithubChanged;
  Widget? get relationships => widget.relationships;
  VoidCallback? get onChangeKindIcon => widget.onChangeKindIcon;
  VoidCallback? get onOpenBoard => widget.onOpenBoard;
  VoidCallback? get onOpenTimeline => widget.onOpenTimeline;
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
        // Surface: relations
        PopupMenuItem(
          key: const Key('entity-add-family-parent'),
          value: widget.onAddFamilyParent!,
          child: const Text('Add parent'),
        ),
      if (narrow && widget.onAddParent != null)
        // Surface: relations
        PopupMenuItem(
          key: const Key('entity-add-parent'),
          value: widget.onAddParent!,
          child: Text(
            widget.onAddFamilyParent == null ? 'Add parent' : 'Part of…',
          ),
        ),
      if (onOpenBoard != null)
        // Surface: entityBoard
        PopupMenuItem(
          key: const Key('entity-board-button'),
          value: onOpenBoard!,
          child: const Text('Board'),
        ),
      if (onFillInfo != null)
        // Surface: entityFillInfo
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
      for (final (line, open) in widget.extensionActions)
        PopupMenuItem(
          key: Key(line.key),
          value: open,
          child: Text(line.surface.label),
        ),
      if (note.kind == 'person' && widget.onAddPicture != null)
        // Surface: entityEditDetails
        PopupMenuItem(
          key: const Key('entity-add-picture'),
          value: widget.onAddPicture!,
          child: Text(_avatarPath == null ? 'Add picture' : 'Change picture'),
        ),
      if (onEditDetails != null)
        // Surface: entityEditDetails
        PopupMenuItem(
          key: const Key('entity-edit-details'),
          value: onEditDetails!,
          child: const Text('Edit details'),
        ),
      if (widget.onMoveOut != null)
        // Surface: entityOwnVault
        PopupMenuItem(
          key: const Key('entity-move-out'),
          value: widget.onMoveOut!,
          child: const Text('Move to its own box'),
        ),
      if (widget.onPutBack != null)
        // Surface: entityOwnVault
        PopupMenuItem(
          key: const Key('entity-put-back'),
          value: widget.onPutBack!,
          child: const Text('Put back from its own box'),
        ),
      if (calendarUrl != null)
        // Surface: entityGoogleCalendar
        PopupMenuItem(
          key: const Key('entity-google-calendar'),
          value: () => onOpenUrl(calendarUrl),
          child: const Text('Add to Google Calendar'),
        ),
      if (onChangeKindIcon != null)
        // Surface: entityKindIcon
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
    final columns =
        widget.columns ??
        [
          const TableColumn('Title', ColumnType.text, readOnly: true),
          ...columnsForKind(Ontology([kCoreOntology]), note.kind, [note]),
        ];
    // Title first, then each column as the note stores it.
    final values = [
      note.title,
      for (final column in columns.skip(1))
        cellText(
          note.properties[column.name],
          column,
          resolve: widget.resolveLink,
        ),
    ];
    final githubField = note.kind == 'project' && onGithubChanged != null;
    // Pictures show as the avatar; a project's repository has its own field.
    final hidden = {picturesField, if (githubField) 'github'};
    var detailCount = note.aliases.length + tags.length + (githubField ? 1 : 0);
    for (var i = 1; i < columns.length; i++) {
      if (!hidden.contains(columns[i].name) && values[i].trim().isNotEmpty) {
        detailCount++;
      }
    }
    final showDetails = detailCount > 0 || columns.length > 1;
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
                  draft: _githubDrafts[note.id],
                  onDraft: (typed) => typed == null
                      ? _githubDrafts.remove(note.id)
                      : _githubDrafts[note.id] = typed,
                ),
              if (expanded)
                RecordProperties(
                  details: true,
                  hidden: hidden,
                  columns: columns,
                  values: values,
                  lines: (index) {
                    final stored = note.properties[columns[index].name];
                    return stored is List &&
                            columns[index].type != ColumnType.entity
                        ? [for (final item in stored) '$item']
                        : null;
                  },
                  // A header given no columns can only show them.
                  readOnly:
                      widget.columns == null &&
                      widget.onPropertyChanged == null,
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
                ),
              if (expanded &&
                  onEditDetails != null &&
                  widget.lockedReason == null)
                TextButton(
                  key: const Key('entity-add-detail'),
                  onPressed: onEditDetails,
                  child: const Text('+ Add detail'),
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
  const _GithubField({
    super.key,
    required this.value,
    required this.onChanged,
    required this.draft,
    required this.onDraft,
  });

  final String value;
  final ValueChanged<String> onChanged;

  /// What was typed and could not be saved, when the field was last removed.
  final String? draft;
  final ValueChanged<String?> onDraft;

  @override
  State<_GithubField> createState() => _GithubFieldState();
}

class _GithubFieldState extends State<_GithubField> {
  late final _text = TextEditingController(text: widget.draft ?? widget.value);
  late String _saved = widget.value;
  late String? _problem = widget.draft == null ? null : _example;
  static const _example = 'For example name/project';

  @override
  void didUpdateWidget(_GithubField old) {
    super.didUpdateWidget(old);
    if (widget.value == old.value) return;
    if (_text.text == _saved) _text.text = widget.value;
    _saved = widget.value;
  }

  @override
  void dispose() {
    // Closed while typing: a removed field hears of no lost focus.
    final value = _text.text.trim();
    final changes = value != _saved.trim();
    final valid = value.isEmpty || parseGitHubRepo(value) != null;
    widget.onDraft(changes && !valid ? value : null);
    if (changes && valid) {
      final changed = widget.onChanged;
      WidgetsBinding.instance.addPostFrameCallback((_) => changed(value));
    }
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final value = _text.text.trim();
    if (value == _saved.trim()) return;
    final valid = value.isEmpty || parseGitHubRepo(value) != null;
    setState(() => _problem = valid ? null : _example);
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
        labelText: 'GitHub address',
        helperText: _example,
        errorText: _problem,
        suffixIcon: widget.value.isEmpty
            ? null
            : IconButton(
                key: const Key('property-copy-github'),
                tooltip: 'Copy',
                iconSize: kIconSmall,
                icon: const Icon(Icons.content_copy),
                onPressed: () => copyText(context, widget.value),
              ),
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
