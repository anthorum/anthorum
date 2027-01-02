// Surface: libraryNotes
import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart'
    show VaultStorage, notePicture;
import 'package:anthorum_core/table.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../index_views.dart';
import '../thing_delete.dart' show canDeleteThing;
import '../things.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/table/content_list.dart';
import 'package:anthorum_ui/table/content_picture.dart';
import 'package:anthorum_ui/table/display_sheet.dart' show viewWith;
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/date_format.dart';
import 'entity_tree.dart';
import 'library_things.dart';

/// Library's Notes: pages, projects, people and every other kind in one list.
class NoteList extends StatefulWidget {
  const NoteList({
    super.key,
    required this.index,
    required this.favoriteIds,
    required this.recentPaths,
    required this.indexing,
    required this.onOpenPath,
    this.onKindChip,
    required this.shelfPrefs,
    required this.onShelfPrefsChanged,
    required this.onOpenKindTable,
    this.storage,
    this.imageResolver,
    this.searchOpen = false,
    this.searchPaths,
    this.searchReady = true,
    this.searchRevision = 0,
    this.listArticles = false,
    this.listAudio = false,
    this.thing,
    this.onThingChip,
    this.onDeleteThing,
    this.emptyActions = const [],
  });

  /// The id of the trip or project chosen when the list opens.
  final String? thing;

  /// Told the chosen trip or project while the list builds (null for none).
  /// It must not rebuild anything.
  final ValueChanged<NoteRef?>? onThingChip;

  /// "Delete trip" on the row of a thing; null hides it.
  final ValueChanged<NoteRef>? onDeleteThing;

  /// The next steps of an empty vault.
  final List<ListAction> emptyActions;

  final VaultIndex? index;
  final List<String> favoriteIds;
  final List<String> recentPaths;
  final bool indexing;
  final ValueChanged<String> onOpenPath;

  /// Told the kind of the chosen chip while the list builds (null for none), so
  /// a new page gets that kind. It must not rebuild anything.
  final ValueChanged<String?>? onKindChip;
  final Map<String, String> shelfPrefs;
  final ValueChanged<Map<String, String>>? onShelfPrefsChanged;
  final ValueChanged<String>? onOpenKindTable;
  final VaultStorage? storage;
  final Future<Uint8List?> Function(String)? imageResolver;
  final bool searchOpen;
  final Future<Set<String>> Function(String query)? searchPaths;
  final bool searchReady;
  final int searchRevision;

  /// Lists articles and recordings here when they have no tab of their own.
  final bool listArticles;
  final bool listAudio;

  @override
  State<NoteList> createState() => _NoteListState();
}

String _kindLabel(String kind) {
  final plural = pluralLabelForKind(kind);
  return plural == kUnnamedKind ? kind : plural;
}

/// What the list shows of all notes, without the search and the filters.
class _Shelf {
  _Shelf(
    List<NoteRef> source, {
    required bool articles,
    required bool audio,
    required bool chapters,
    required Set<String> favorites,
  }) : things = Things(source),
       all = [
         for (final note in source)
           // The Journal has the days; a page with a star is looked for here,
           // whatever list it has of its own.
           if (note.kind != 'daily' || favorites.contains(note.id)) note,
       ],
       byId = {for (final note in source) note.id: note} {
    // Things that hold pages on top, then the pages; a book keeps its
    // chapters inside it until a search looks for them.
    notes =
        [
          for (final note in all)
            if (favorites.contains(note.id) ||
                note.kind != 'screenshot' &&
                    (articles || note.kind != 'article') &&
                    (audio || note.kind != 'audio') &&
                    (chapters || !things.inside(note)))
              note,
        ]..sort(
          (a, b) => things.isThing(a) == things.isThing(b)
              ? a.title.compareTo(b.title)
              : things.isThing(a)
              ? -1
              : 1,
        );
    kinds = {for (final note in notes) note.kind}.toList()..sort();
    tags = {for (final note in notes) ...note.tags}.toList()..sort();
  }

  final Things things;
  final List<NoteRef> all;
  final Map<String, NoteRef> byId;
  late final List<NoteRef> notes;
  late final List<String> kinds, tags;
}

class _NoteListState extends State<NoteList> {
  static const _name = 'notes';
  static const _home = DatabaseView(id: 'all', name: 'All pages');

  /// The id of the trip or project whose pages are shown.
  late String? _thing = widget.thing;

  /// The tree chosen before this list kept its own view.
  Map<String, String> get _prefs {
    final prefs = widget.shelfPrefs;
    final key = listViewPref(_name);
    if (prefs[key] != null || prefs['notes.view'] != 'tree') return prefs;
    final tree = viewWith(_home, extra: {ListShell.treeKey: true});
    return {...prefs, key: jsonEncode(tree.toJson())};
  }

  List<NoteRef> _treeAll = const [], _treeShown = const [];
  List<EntityTreeNode> _treeNodes = const [];

  /// The tree of [all], made again only when a page or the filter changed.
  List<EntityTreeNode> _tree(_Shelf shelf, List<NoteRef> shown) {
    final all = shelf.all;
    if (!listEquals(all, _treeAll) || !listEquals(shown, _treeShown)) {
      _treeAll = all;
      _treeShown = shown;
      final things = shelf.things;
      // A book's chapters are inside it here too.
      final nodes = buildEntityTree(all, {
        for (final note in shown) ...[
          note.path,
          if (things.isBook(note))
            for (final child in things.children[note.id] ?? const <NoteRef>[])
              child.path,
        ],
      });
      _treeNodes = [
        for (final node in nodes)
          if (things.isThing(node.note)) node,
        for (final node in nodes)
          if (!things.isThing(node.note)) node,
      ];
    }
    return _treeNodes;
  }

  /// Read once for each change of the index.
  _Shelf _shelf() {
    _Shelf make() => _Shelf(
      widget.index?.notesView ?? const [],
      articles: widget.listArticles,
      audio: widget.listAudio,
      chapters: widget.searchOpen,
      favorites: widget.favoriteIds.toSet(),
    );
    return widget.index?.view(
          'pages shelf',
          make,
          on: (
            widget.listArticles,
            widget.listAudio,
            widget.searchOpen,
            widget.favoriteIds.join('\n'),
          ),
        ) ??
        make();
  }

  Widget _picture(NoteRef note, double size) => ContentPicture(
    key: ValueKey(note.path),
    path: notePicture(note),
    icon: iconForKind(note.kind),
    imageResolver: widget.imageResolver,
    size: size,
  );

  @override
  Widget build(BuildContext context) {
    final shelf = _shelf();
    final _Shelf(:notes, :byId, :kinds, :tags, :things) = shelf;
    final groups = things.groups;
    final chosen = groups.where((note) => note.id == _thing).firstOrNull;
    widget.onThingChip?.call(chosen);
    final members = chosen == null ? null : things.members(chosen);
    final items = members == null
        ? notes
        : [
            for (final note in notes)
              if (members.contains(note.id)) note,
          ];
    // The names of kinds can change without the index.
    final labels = {for (final kind in kinds) kind: _kindLabel(kind)};
    final kindOptions = {...labels.values}.toList();
    final favorites = widget.favoriteIds.toSet();
    final recent = widget.recentPaths.toSet();

    ContentField<NoteRef> field(
      String name,
      String label,
      ColumnType type,
      String Function(NoteRef) read, {
      List<String> options = const [],
      bool ordered = false,
    }) => ContentField(
      TableColumn(
        name,
        type,
        label: label,
        options: options,
        ordered: ordered,
        readOnly: true,
      ),
      read,
    );

    return ContentList<NoteRef>(
      name: _name,
      title: 'Pages',
      icon: Icons.description_outlined,
      items: items,
      narrowed: chosen != null,
      onAll: () => setState(() => _thing = null),
      chips: [
        if (groups.isNotEmpty)
          ThingChip(
            things: groups,
            chosen: chosen,
            onChosen: (thing) => setState(() => _thing = thing?.id),
          ),
      ],
      emptyActions: chosen == null ? widget.emptyActions : const [],
      revision: [
        ...widget.favoriteIds,
        '',
        ...widget.recentPaths,
        '',
        ...kindOptions,
      ].join('\n'),
      fields: [
        field('name', 'Name', ColumnType.text, (note) => note.title),
        field(
          'kind',
          'Type',
          ColumnType.select,
          (note) => labels[note.kind] ?? _kindLabel(note.kind),
          options: kindOptions,
          ordered: true,
        ),
        field(
          'shelf',
          'Shelf',
          ColumnType.multiSelect,
          (note) => joinMultiSelect([
            if (favorites.contains(note.id)) 'Favorites',
            if (recent.contains(note.path)) 'Recent',
          ]),
          options: const ['Favorites', 'Recent'],
          ordered: true,
        ),
        field('holds', 'Holds', ColumnType.text, (note) => things.holds(note)),
        field(
          'aliases',
          'Also known as',
          ColumnType.text,
          (note) => note.aliases.join(', '),
        ),
        field(
          'partOf',
          'Part of',
          ColumnType.text,
          (note) => note.partOf.map((id) => byId[id]?.title ?? id).join(', '),
        ),
        field(
          'tags',
          'Tags',
          ColumnType.multiSelect,
          (note) => joinMultiSelect(note.tags),
          options: tags,
        ),
        field(
          'changed',
          'Changed',
          ColumnType.date,
          (note) => switch (note.modifiedMillis) {
            final millis? => isoDay(
              DateTime.fromMillisecondsSinceEpoch(millis),
            ),
            null => '',
          },
        ),
      ],
      pathOf: (note) => note.path,
      modifiedOf: (note) => note.modifiedMillis,
      onOpen: (note) => widget.onOpenPath(note.path),
      chipFields: const ['shelf', 'kind'],
      home: _home,
      cardOf: (context, note) => ContentCard(
        leading: _picture(note, kSpace24 + kSpace16),
        title: note.title,
        subtitle: _subtitle(things, note),
        actions: () => _actions(things, note),
        onOpen: () => widget.onOpenPath(note.path),
      ),
      pictureOf: (note) => _picture(note, kSpace24),
      actionsOf: (note) => _actions(things, note),
      tree: (context, shown) => LayoutBuilder(
        builder: (context, box) => ListView(
          padding: EdgeInsets.only(
            right: listEndInset(box.maxWidth),
            bottom: kFabClearance,
          ),
          children: [
            EntityTree(
              nodes: _tree(shelf, shown),
              expand: shown.length < items.length,
              onOpen: widget.onOpenPath,
              subtitleFor: (note) => things.holds(note),
            ),
          ],
        ),
      ),
      controlsOf: (ticked) {
        // One kind alone has a database to open.
        final one = ticked['kind'];
        final kind = one?.length == 1
            ? kinds.where((kind) => labels[kind] == one!.single).firstOrNull
            : null;
        widget.onKindChip?.call(kind);
        final open = widget.onOpenKindTable;
        return [
          if (kind != null && open != null)
            IconButton(
              key: const Key('notes-kind-table'),
              tooltip: 'Open database',
              icon: const Icon(Icons.table_chart_outlined, size: kIcon),
              onPressed: () => open(kind),
            ),
        ];
      },
      emptyTitle: chosen == null
          ? 'Nothing here yet'
          : 'Nothing in ${chosen.title} yet',
      emptyHint: chosen == null
          ? 'Pages, people, trips and books you add show here.'
          : 'New page adds one here.',
      loading: widget.indexing,
      storage: widget.storage,
      prefs: _prefs,
      onPrefsChanged: widget.onShelfPrefsChanged,
      searchOpen: widget.searchOpen,
      searchPaths: widget.searchPaths,
      searchReady: widget.searchReady,
      searchRevision: widget.searchRevision,
    );
  }

  String _subtitle(Things things, NoteRef note) {
    if (things.isThing(note)) return things.holds(note);
    final belongs = things.belongs(note);
    if (belongs.isNotEmpty) return belongs;
    return structuralNoteKinds.contains(note.kind)
        ? ''
        : [
            note.kind,
            if (note.aliases.isNotEmpty) note.aliases.join(', '),
          ].join(' · ');
  }

  List<ListAction> _actions(Things things, NoteRef note) => [
    ListAction('Open', Icons.open_in_new, () => widget.onOpenPath(note.path)),
    if (widget.onDeleteThing case final delete?
        when things.isThing(note) && canDeleteThing(note))
      ListAction(
        'Delete ${things.word(note).toLowerCase()}',
        AppIcons.delete,
        () => delete(note),
        destructive: true,
      ),
  ];
}
