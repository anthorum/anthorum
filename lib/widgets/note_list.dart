import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart'
    show VaultStorage, notePicture;
import 'package:anthorum_core/table.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../index_views.dart';
import '../models.dart';
import 'package:anthorum_ui/table/content_list.dart';
import 'package:anthorum_ui/table/content_picture.dart';
import 'package:anthorum_ui/table/display_sheet.dart' show viewWith;
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/date_format.dart';
import 'entity_tree.dart';

/// Library's Notes: pages, projects, people and every other kind in one list.
class NoteList extends StatefulWidget {
  const NoteList({
    super.key,
    required this.index,
    this.pagedNotes,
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
  });

  final VaultIndex? index;
  final List<NoteRef>? pagedNotes;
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
  _Shelf(List<NoteRef> source, {required bool articles, required bool audio})
    : all = [
        for (final note in source)
          if (note.kind != 'daily') note,
      ],
      byId = {for (final note in source) note.id: note} {
    notes = [
      for (final note in all)
        if (note.kind != 'screenshot' &&
            (articles || note.kind != 'article') &&
            (audio || note.kind != 'audio'))
          note,
    ]..sort((a, b) => a.title.compareTo(b.title));
    kinds = {for (final note in notes) note.kind}.toList()..sort();
    tags = {for (final note in notes) ...note.tags}.toList()..sort();
  }

  final List<NoteRef> all;
  final Map<String, NoteRef> byId;
  late final List<NoteRef> notes;
  late final List<String> kinds, tags;
}

class _NoteListState extends State<NoteList> {
  static const _name = 'notes';
  static const _home = DatabaseView(id: 'all', name: 'All');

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
  List<EntityTreeNode> _tree(List<NoteRef> all, List<NoteRef> shown) {
    if (!listEquals(all, _treeAll) || !listEquals(shown, _treeShown)) {
      _treeAll = all;
      _treeShown = shown;
      _treeNodes = buildEntityTree(all, {for (final note in shown) note.path});
    }
    return _treeNodes;
  }

  /// Read once for each change of the index, or of the notes given instead.
  _Shelf _shelf() {
    _Shelf make() => _Shelf(
      widget.pagedNotes ?? widget.index?.notesView ?? const [],
      articles: widget.listArticles,
      audio: widget.listAudio,
    );
    return widget.index?.view(
          'pages shelf',
          make,
          on: (widget.pagedNotes, widget.listArticles, widget.listAudio),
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
    final _Shelf(:all, :notes, :byId, :kinds, :tags) = _shelf();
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
      items: notes,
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
          'Kind',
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
        subtitle: structuralNoteKinds.contains(note.kind)
            ? ''
            : [
                note.kind,
                if (note.aliases.isNotEmpty) note.aliases.join(', '),
              ].join(' · '),
        actions: () => _actions(note),
        onOpen: () => widget.onOpenPath(note.path),
      ),
      pictureOf: (note) => _picture(note, kSpace24),
      actionsOf: _actions,
      tree: (context, shown) => LayoutBuilder(
        builder: (context, box) => ListView(
          padding: EdgeInsets.only(
            right: listEndInset(box.maxWidth),
            bottom: kFabClearance,
          ),
          children: [
            EntityTree(
              nodes: _tree(all, shown),
              expand: shown.length < notes.length,
              onOpen: widget.onOpenPath,
            ),
          ],
        ),
      ),
      controlsOf: (chip) {
        final kind = chip?.field == 'kind'
            ? kinds.where((kind) => labels[kind] == chip!.value).firstOrNull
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
      emptyTitle: 'No pages yet',
      emptyHint: 'Pages, projects and people you add show here.',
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

  List<ListAction> _actions(NoteRef note) => [
    ListAction('Open', Icons.open_in_new, () => widget.onOpenPath(note.path)),
  ];
}
