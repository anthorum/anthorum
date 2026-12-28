// Surface: relations
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart' show fieldTitle;
import 'package:anthorum_core/anthorum_core.dart'
    show Ontology, incomingRelations;

import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/property_pill.dart';

// Frame: main_entity_page, main_entity_page_reverse
/// Parent chips and the reverse, grouped view of an entity's children.
class EntityRelationships extends StatefulWidget {
  const EntityRelationships({
    super.key,
    required this.note,
    required this.index,
    required this.onAdd,
    required this.onRemove,
    required this.onOpen,
    this.onAddChild,
    this.onOpenMentions,
    this.onOpenKindTable,
    this.ontology,
    this.indexRevision = 0,
    this.kindTitle,
    this.onOpenRelationTable,
  });

  final NoteRef note;
  final VaultIndex? index;
  final VoidCallback onAdd;
  final ValueChanged<String> onRemove;

  /// Puts another page in this one, from the list of what it contains.
  final VoidCallback? onAddChild;
  final ValueChanged<String> onOpen;

  /// Opens the notes that mention this one (the linked references sheet).
  /// Without it the count is a plain label.
  final VoidCallback? onOpenMentions;
  final ValueChanged<String>? onOpenKindTable;

  /// Needed for the incoming-link chips; without it none are shown.
  final Ontology? ontology;

  /// Grows when [index] changed in place; the lists are built again then.
  final int indexRevision;

  /// The plural name a kind's database shows, for the chips.
  final String Function(String kind)? kindTitle;

  /// Opens the kind's database filtered to the records that link here through the field.
  final void Function(String kind, String field)? onOpenRelationTable;

  @override
  State<EntityRelationships> createState() => _EntityRelationshipsState();
}

class _EntityRelationshipsState extends State<EntityRelationships> {
  Map<String, NoteRef> _byId = {};
  Map<String, NoteRef> _byName = {};
  Map<String, List<NoteRef>> _children = {};
  List<_Incoming> _incoming = const [];

  @override
  void initState() {
    super.initState();
    _indexNotes();
  }

  @override
  void didUpdateWidget(EntityRelationships oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.index, widget.index) ||
        // The app passes a freshly scanned NoteRef on every build, so compare
        // what incomingRelations reads, not the instance.
        _matchKey(oldWidget.note) != _matchKey(widget.note) ||
        oldWidget.indexRevision != widget.indexRevision ||
        !identical(oldWidget.ontology, widget.ontology)) {
      _indexNotes();
    }
  }

  void _indexNotes() {
    final notes = widget.index?.notes ?? const <NoteRef>[];
    _byId = {for (final item in notes) item.id: item};
    _byName = {};
    for (final item in notes) {
      for (final name in [item.title, ...item.aliases]) {
        _byName.putIfAbsent(name.toLowerCase(), () => item);
      }
    }
    _children = childrenByParent(notes);
    final index = widget.index;
    final ontology = widget.ontology;
    if (index == null || ontology == null) {
      _incoming = const [];
      return;
    }
    final relations = incomingRelations(index, widget.note, ontology);
    final fieldsOfKind = <String, int>{};
    for (final relation in relations) {
      fieldsOfKind[relation.kind] = (fieldsOfKind[relation.kind] ?? 0) + 1;
    }
    final kindTotal = <String, int>{};
    for (final relation in relations) {
      kindTotal[relation.kind] =
          (kindTotal[relation.kind] ?? 0) + relation.notes.length;
    }
    _incoming =
        [
          for (final relation in relations)
            _Incoming(
              kind: relation.kind,
              field: relation.field,
              fieldLabel: _fieldLabel(ontology, relation.kind, relation.field),
              kindTitle: widget.kindTitle?.call(relation.kind) ?? relation.kind,
              named: fieldsOfKind[relation.kind]! > 1,
              notes: relation.notes,
            ),
        ]..sort((a, b) {
          final total = kindTotal[b.kind]! - kindTotal[a.kind]!;
          if (total != 0) return total;
          final kind = a.kindTitle.compareTo(b.kindTitle);
          if (kind != 0) return kind;
          final count = b.notes.length - a.notes.length;
          return count != 0 ? count : a.fieldLabel.compareTo(b.fieldLabel);
        });
  }

  static String _matchKey(NoteRef n) =>
      [n.path, n.id, n.title, ...n.aliases].join('\u0000');

  static String _fieldLabel(Ontology ontology, String kind, String field) =>
      fieldTitle(ontology.slotFor(kind, field), field);

  static String _secondLine(NoteRef note) {
    final role = note.properties['role'];
    return role is String && role.trim().isNotEmpty
        ? role.trim()
        : labelForKind(note.kind);
  }

  void _openIncoming(BuildContext context, _Incoming item) =>
      showAppSheet<void>(
        context,
        builder: (sheetContext) => AppSheet.body(
          title: '${item.kindTitle} · ${item.notes.length}',
          subtitle: '${item.fieldLabel} is ${widget.note.title}',
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final linked in item.notes)
                      ListTile(
                        leading: Icon(
                          iconForKind(linked.kind),
                          size: kIconDense,
                        ),
                        title: Text(linked.title),
                        subtitle: Text(_secondLine(linked)),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          widget.onOpen(linked.path);
                        },
                      ),
                  ],
                ),
              ),
              if (widget.onOpenRelationTable != null)
                Padding(
                  padding: const EdgeInsets.only(top: kSpace8),
                  child: FilledButton.tonalIcon(
                    key: Key('incoming-table-${item.kind}-${item.field}'),
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('Open database'),
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      widget.onOpenRelationTable!(item.kind, item.field);
                    },
                  ),
                ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final note = widget.note;
    final children = _children[note.id] ?? const <NoteRef>[];
    final mentionedIn = widget.index?.backlinksByTarget[note.path]?.length ?? 0;
    final groups = <String, List<NoteRef>>{};
    for (final child in children) {
      (groups[child.kind] ??= []).add(child);
    }
    final kinds = groups.keys.toList()..sort();
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    // Phone: "+ add" lives in the header's More menu (EntityHeader
    // onAddParent), and "Part of" shows only when there is a parent, so the
    // one-line header is not cut (persona night N-006).
    final inlineAdd = MediaQuery.sizeOf(context).width >= 600;
    return Wrap(
      spacing: kSpace8,
      runSpacing: kSpace4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (inlineAdd || note.partOf.isNotEmpty)
          Text(
            'Part of',
            style: theme.textTheme.labelMedium?.copyWith(color: muted),
          ),
        for (final parentId in note.partOf)
          Builder(
            builder: (context) {
              final parent = _byId[parentId] ?? _byName[parentId.toLowerCase()];
              final title = parent?.title ?? parentId;
              return GestureDetector(
                onLongPress: () => showAppSheet<void>(
                  context,
                  builder: (sheetContext) => AppSheet(
                    title: title,
                    children: [
                      ListTile(
                        key: const Key('part-of-remove'),
                        title: const Text('Remove from Part of'),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          widget.onRemove(parentId);
                        },
                      ),
                    ],
                  ),
                ),
                child: PropertyPill(
                  title,
                  onTap: () => parent != null
                      ? widget.onOpen(parent.path)
                      : showSnack(
                          context,
                          'There is no page “$title”. Hold to remove it here.',
                        ),
                ),
              );
            },
          ),
        if (inlineAdd)
          Tooltip(
            message: 'Add parent',
            child: TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(kMinTapTarget, kMinTapTarget),
              ),
              onPressed: widget.onAdd,
              child: Text(
                '+ add',
                style: theme.textTheme.bodyMedium?.copyWith(color: muted),
              ),
            ),
          ),
        ActionChip(
          label: Text(
            'Contains · ${children.length}',
            style: theme.textTheme.labelLarge?.copyWith(color: muted),
          ),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          onPressed: () => showAppSheet<void>(
            context,
            builder: (sheetContext) => AppSheet(
              title: 'Contains',
              children: [
                for (final kind in kinds) ...[
                  ListTile(
                    dense: true,
                    leading: Icon(iconForKind(kind), size: kIconDense),
                    trailing: widget.onOpenKindTable == null
                        ? null
                        : IconButton(
                            key: Key('contains-table-$kind'),
                            tooltip: 'Open database',
                            icon: const Icon(Icons.table_chart_outlined),
                            onPressed: () {
                              Navigator.pop(sheetContext);
                              widget.onOpenKindTable!(kind);
                            },
                          ),
                    title: Text(
                      '${labelForKind(kind) == kUnnamedKind ? kind : labelForKind(kind)} (${groups[kind]!.length})',
                    ),
                  ),
                  for (final child in groups[kind]!)
                    ListTile(
                      dense: true,
                      title: Text(child.title),
                      subtitle: child.date != null && child.date != child.title
                          ? Text('${child.kind} · ${child.date}')
                          : null,
                      onTap: () {
                        Navigator.pop(sheetContext);
                        widget.onOpen(child.path);
                      },
                    ),
                ],
                if (children.isEmpty)
                  const ListTile(title: Text('Nothing in it yet')),
                if (widget.onAddChild case final add?)
                  AppTile(
                    icon: Icons.add,
                    title: 'Add a page',
                    onTap: () {
                      Navigator.pop(sheetContext);
                      add();
                    },
                  ),
              ],
            ),
          ),
        ),
        if (mentionedIn > 0 && widget.onOpenMentions != null)
          ActionChip(
            key: const Key('mentioned-in-count'),
            label: Text(
              'Mentioned in $mentionedIn',
              style: theme.textTheme.labelLarge?.copyWith(color: muted),
            ),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onPressed: widget.onOpenMentions,
          )
        else if (mentionedIn > 0)
          Text(
            'Mentioned in $mentionedIn',
            key: const Key('mentioned-in-count'),
            style: theme.textTheme.labelLarge?.copyWith(color: muted),
          ),
        for (final item in _incoming)
          ActionChip(
            label: Text(
              '${item.kindTitle}${item.named ? ' (${item.fieldLabel})' : ''} · ${item.notes.length}',
              style: theme.textTheme.labelLarge?.copyWith(color: muted),
            ),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onPressed: () => _openIncoming(context, item),
          ),
      ],
    );
  }
}

class _Incoming {
  const _Incoming({
    required this.kind,
    required this.field,
    required this.fieldLabel,
    required this.kindTitle,
    required this.named,
    required this.notes,
  });

  final String kind;
  final String field;
  final String fieldLabel;
  final String kindTitle;
  final bool named;
  final List<NoteRef> notes;
}
