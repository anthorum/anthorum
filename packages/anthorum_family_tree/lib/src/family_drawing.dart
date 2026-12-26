import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart' show DatabaseView;
import 'package:anthorum_ui/extension_boards.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_view_store.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:material_ui/material_ui.dart';

import 'family_life_lines.dart';
import 'family_marks.dart';
import 'family_table.dart';
import 'family_tree_view.dart';
import 'family_year_ruler.dart';

/// Family trees, as the whiteboard shows them.
class FamilyBoards extends BoardKind {
  const FamilyBoards();

  @override
  bool draws(Board board) => isFamilyBoard(board);

  @override
  Board decorated(Board board, VaultIndex index) =>
      familyDecorated(board, familyOf(board.scopeEntity!, index.notes));

  @override
  BoardDrawing start(BoardHost host) => FamilyDrawing(host);

  @override
  ({CustomPainter painter, String label})? mark(
    BoardCard card,
    ColorScheme colors,
  ) => switch (card.extra['sex']) {
    final String sex => (
      painter: FamilySexPainter(sex, colors.onSurfaceVariant),
      label: sex == 'unknown' ? 'sex not given' : sex,
    ),
    _ => null,
  };

  @override
  CustomPainter? frame(BoardCard card, ColorScheme colors) =>
      card.extra['adopted'] == true
      ? FamilyBracketsPainter(colors.tertiary)
      : null;

  @override
  VoidCallback? edgeLabel(
    Canvas canvas,
    BoardEdge edge, {
    required TextStyle style,
    required Offset middle,
    required Offset from,
    required Offset to,
    required ColorScheme colors,
  }) => switch (edge.extra['sign']) {
    final String sign => familySignLabel(
      canvas,
      sign: sign,
      label: edge.label,
      style: style,
      middle: middle,
      from: from,
      to: to,
      colors: colors,
    ),
    _ => null,
  };
}

/// A generated family tree (FV.2): the vault's family of the scope person,
/// shown in [view]. Any view but the default is drawn, not saved.
class FamilyDrawing extends BoardDrawing {
  FamilyDrawing(this._host)
    : family = familyOf(_host.openedBoard.scopeEntity!, _host.notes);

  final BoardHost _host;
  final FamilyTreeData family;
  FamilyView view = const FamilyView();

  /// The saved board, while another view is on screen.
  late Board _saved = _host.board;
  final _back = <String?>[];

  String get _home => _host.openedBoard.scopeEntity!;

  static const _hiddenCardParts = 'family.cards.hidden';

  /// What the tree's cards show; kept per device.
  late Set<FamilyCardPart> _cards = () {
    final hidden = (_host.prefs[_hiddenCardParts] ?? '').split(',');
    return {
      for (final part in FamilyCardPart.values)
        if (!hidden.contains(part.name)) part,
    };
  }();

  void _setCards(Set<FamilyCardPart> parts) {
    _host
      ..redraw(() => _cards = parts)
      ..keepPrefs({
        _hiddenCardParts: [
          for (final part in FamilyCardPart.values)
            if (!parts.contains(part)) part.name,
        ].join(','),
      });
  }

  @override
  bool get asSaved => view.isDefault;

  @override
  Board decorated(Board board) => familyDecorated(board, family, parts: _cards);

  void _setView(FamilyView next, {bool remember = true}) {
    if (remember && next.focus != view.focus) _back.add(view.focus);
    _host.show(() {
      if (view.isDefault) _saved = _host.board;
      view = next;
      return next.isDefault
          ? _saved
          : familyViewBoard(_host.openedBoard, family, next, home: _home);
    });
  }

  /// The table of the tree's people; its filter stays while the tree is open.
  DatabaseController? _table;
  late final _tableViews = DatabaseViewStore(
    _host.storage,
    'family-${_home.replaceAll(RegExp(r'[^\w-]'), '-')}',
  );

  Future<void> _showTable() async {
    final context = _host.context;
    final table = _table ??= DatabaseController(
      FamilyTableSource(familyTable(family, _home, _host.notes)),
    );
    await table.load();
    await _tableViews.load();
    if (!context.mounted) return;
    final pictures = [
      for (final p in family.people)
        if (_person(p.id) case final person?) _host.pictureOf(person) else null,
    ];
    final openPath = _host.openPath;
    String? opened;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (page) => FamilyTablePage(
          title: _host.board.title,
          controller: table,
          store: _tableViews,
          pictureOf: pictures.every((path) => path == null)
              ? null
              : (row) => _host.portrait(
                  family.people[row].id,
                  pictures[row],
                  radius: 16,
                ),
          onOpenPath: openPath == null
              ? null
              : (path) {
                  opened = path;
                  Navigator.of(page).pop();
                },
        ),
      ),
    );
    if (!context.mounted) return;
    if (opened case final path?) {
      Navigator.of(context).pop();
      openPath!(path);
      return;
    }
    final only = familyTableSliced(table)
        ? {for (final row in table.rows) family.people[row].id}
        : null;
    if (setEquals(only, view.only)) return;
    // A slice is of the whole tree, not of the people around one person.
    _setView(
      only == null
          ? view.copyWith(only: () => null)
          : view.copyWith(focus: () => null, only: () => only),
    );
  }

  void _clearTable() {
    _table
      ?..setSearch('')
      ..setQuickFilter(null)
      ..setView(const DatabaseView(id: 'all', name: 'All'));
    _setView(view.copyWith(only: () => null));
  }

  String _title(String id) => family.titles[id] ?? id;

  NoteRef? _person(String id) =>
      _host.notes.where((n) => n.id == id).firstOrNull;

  @override
  void cardMenu(String id, Offset at) => unawaited(_menu(id, at));

  /// The menu of a person's card, or of their life line, which can only be
  /// opened from here ([open]).
  Future<void> _menu(String id, Offset at, {bool open = false}) async {
    final context = _host.context;
    final from = view.focus ?? _home;
    final person = _person(id);
    final askPicture = _host.askPicture;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        at & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        if (open && person != null && _host.openPath != null)
          const PopupMenuItem(
            key: Key('family-menu-open'),
            value: 'open',
            child: Text('Open page'),
          ),
        PopupMenuItem(
          key: const Key('family-menu-focus'),
          value: 'focus',
          enabled: id != view.focus,
          child: const Text('Focus here'),
        ),
        PopupMenuItem(
          key: const Key('family-menu-path'),
          value: 'path',
          enabled: id != from,
          child: Text('How are we related to ${_title(from)}?'),
        ),
        if (person != null && askPicture != null)
          PopupMenuItem(
            key: const Key('family-menu-picture'),
            value: 'picture',
            child: Text(
              _host.pictureOf(person) == null
                  ? 'Add picture'
                  : 'Change picture',
            ),
          ),
      ],
    );
    if (!context.mounted || choice == null) return;
    if (choice == 'open') {
      _host.openCardOf(id);
    } else if (choice == 'picture') {
      await askPicture!(person!);
    } else if (choice == 'focus') {
      _setView(
        view.copyWith(focus: () => id, path: const [], pathFrom: () => null),
      );
    } else {
      final path = familyPath(family, from, id);
      _setView(
        view.copyWith(path: path, pathFrom: () => path.isEmpty ? null : from),
      );
      if (context.mounted) await _showPath(from, path);
    }
  }

  Future<void> _showPath(String from, List<FamilyStep> path) => showFamilyPath(
    _host.context,
    from: from,
    path: path,
    titleOf: _title,
    data: family,
  );

  @override
  Widget? page() {
    if (!view.lifeLines) return null;
    final (:shown, :faded) = familyShown(family, view, home: _home);
    return FamilyLifeLinesView(
      data: shown,
      faded: faded,
      onTap: (id, at) => _menu(id, at, open: true),
    );
  }

  @override
  Widget toolbar() {
    final focus = view.focus;
    return FamilyToolbar(
      view: view,
      titleOf: _title,
      depths: focus == null ? (up: 0, down: 0) : familyDepths(family, focus),
      onChanged: _setView,
      onFilters: () => showFamilyFilters(
        _host.context,
        data: family,
        owner: focus ?? _home,
        filter: view.filter,
        onChanged: (f) => _setView(view.copyWith(filter: f)),
        cards: _cards,
        onCards: _setCards,
      ),
      onPath: () => _showPath(view.pathFrom ?? _home, view.path),
      onTable: _showTable,
      onClearTable: _clearTable,
      onHome: focus == _home
          ? null
          : () => _setView(view.copyWith(focus: () => _home)),
      // Back to the home person is what Home already does.
      onBack: _back.isEmpty || (_back.last == _home && focus != _home)
          ? null
          : () => _setView(
              view.copyWith(focus: () => _back.removeLast()),
              remember: false,
            ),
    );
  }

  @override
  Set<String>? get only => view.only;

  @override
  String? get focus => view.focus;

  /// The tree opens on its own person (FV.6); the whole tree is one tap away.
  @override
  bool showReadablePart() {
    if (!_host.board.cards.any((c) => c.id == _home)) return false;
    _setView(view.copyWith(focus: () => _home), remember: false);
    return true;
  }

  @override
  String get takesNone => 'A family tree takes no pictures or pages.';

  @override
  ({Widget? behind, Widget? above}) scale(
    TransformationController transform,
    Rect view,
    double origin,
  ) {
    final years = this.view.years ? FamilyYearAxis.of(_host.board) : null;
    if (years == null) return (behind: null, above: null);
    return (
      behind: CustomPaint(
        key: const Key('family-year-lines'),
        painter: FamilyYearLines(
          years,
          transform.value.getMaxScaleOnAxis(),
          view,
          origin,
          Theme.of(_host.context).colorScheme.outlineVariant,
        ),
      ),
      above: FamilyYearRuler(axis: years, transform: transform, origin: origin),
    );
  }

  @override
  void dispose() => _table?.dispose();
}
