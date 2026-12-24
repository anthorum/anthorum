import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'app_icons.dart';
import 'constants.dart';
import 'ds/app_sheet.dart';
import 'ds/library_toolbar.dart';

/// How a family tree board is shown: the layout, an hourglass focus, filters
/// and a relationship path. The default view is the saved board; any other
/// view is drawn from the vault and never saved (FV.2).
class FamilyView {
  const FamilyView({
    this.direction = FamilyDirection.down,
    this.years = false,
    this.lifeLines = false,
    this.focus,
    this.up = 3,
    this.down = 2,
    this.filter = const FamilyFilter(),
    this.path = const [],
    this.pathFrom,
    this.only,
  });

  final FamilyDirection direction;

  /// Places couples at their birth year (with a ruler).
  final bool years;

  /// Shows a bar per life instead of the cards. The board stays as it is, so
  /// this is no part of [isDefault].
  final bool lifeLines;

  /// The person of the hourglass; null shows the whole tree.
  final String? focus;

  /// Generations above and below [focus].
  final int up, down;
  final FamilyFilter filter;

  /// A relationship path from [pathFrom], shown by fading everyone else.
  final List<FamilyStep> path;
  final String? pathFrom;

  /// The people the tree's table shows, everyone else faded; null for all.
  final Set<String>? only;

  bool get isDefault =>
      direction == FamilyDirection.down &&
      !years &&
      focus == null &&
      filter.isEmpty &&
      path.isEmpty &&
      only == null;

  FamilyView copyWith({
    FamilyDirection? direction,
    bool? years,
    bool? lifeLines,
    String? Function()? focus,
    int? up,
    int? down,
    FamilyFilter? filter,
    List<FamilyStep>? path,
    String? Function()? pathFrom,
    Set<String>? Function()? only,
  }) => FamilyView(
    direction: direction ?? this.direction,
    years: years ?? this.years,
    lifeLines: lifeLines ?? this.lifeLines,
    focus: focus == null ? this.focus : focus(),
    up: up ?? this.up,
    down: down ?? this.down,
    filter: filter ?? this.filter,
    path: path ?? this.path,
    pathFrom: pathFrom == null ? this.pathFrom : pathFrom(),
    only: only == null ? this.only : only(),
  );
}

/// Filters that are set, for the Filter button's badge.
int familyActiveFilters(FamilyFilter f) =>
    (f.side != null ? 1 : 0) +
    (f.surname != null ? 1 : 0) +
    (f.showUnsure ? 0 : 1) +
    (f.fromYear != null || f.toYear != null ? 1 : 0);

/// The people [view] shows of [data], and those of them it fades. [home] is
/// the tree's own person (sides of the whole tree).
({FamilyTreeData shown, Set<String> faded}) familyShown(
  FamilyTreeData data,
  FamilyView view, {
  required String home,
}) {
  final shown = view.focus == null
      ? data
      : familyHourglass(data, view.focus!, up: view.up, down: view.down);
  final onPath = {?view.pathFrom, for (final s in view.path) s.id};
  final faded = {
    ...familyFaded(data, view.focus ?? home, view.filter),
    if (view.only case final only?)
      for (final p in shown.people)
        if (!only.contains(p.id)) p.id,
    if (onPath.isNotEmpty)
      for (final p in shown.people)
        if (!onPath.contains(p.id)) p.id,
  };
  return (shown: shown, faded: faded);
}

/// [saved] drawn again from [data] as [view] shows it, keeping its id, title
/// and scope. [home] is the tree's own person (sides of the whole tree).
Board familyViewBoard(
  Board saved,
  FamilyTreeData data,
  FamilyView view, {
  required String home,
}) {
  final (:shown, :faded) = familyShown(data, view, home: home);
  final drawn = familyBoard(
    shown.people,
    titleOf: (id) => shown.titles[id] ?? id,
    extras: shown.extras,
    direction: view.direction,
    bornYears: view.years ? familyBornYears(shown) : null,
    faded: faded,
    focus: view.focus,
  );
  final json = saved.toJson();
  return Board.fromJson({
    ...drawn.toJson(),
    'id': saved.id,
    'title': saved.title,
    if (json['scope'] != null) 'scope': json['scope'],
  });
}

/// The family tree's one control row (Compact UI: no second row). Layout is one
/// menu (direction, life lines, years); with a focus, the person's chip and the
/// generation steppers; Home and Back once focus has moved; Filter pinned at
/// the end.
class FamilyToolbar extends StatelessWidget {
  const FamilyToolbar({
    super.key,
    required this.view,
    required this.titleOf,
    required this.depths,
    required this.onChanged,
    required this.onFilters,
    required this.onPath,
    required this.onTable,
    required this.onClearTable,
    this.onHome,
    this.onBack,
  });

  final FamilyView view;
  final String Function(String id) titleOf;

  /// How many generations the focus person has above and below.
  final ({int up, int down}) depths;
  final ValueChanged<FamilyView> onChanged;
  final VoidCallback onFilters;
  final VoidCallback onPath;

  /// Opens the tree's people as a table; [onClearTable] shows everyone again.
  final VoidCallback onTable, onClearTable;
  final VoidCallback? onHome, onBack;

  /// One button for how the tree is laid out: a phone has no room for three.
  Widget _layoutMenu(bool right) {
    CheckedPopupMenuItem<FamilyView> item(
      String key,
      String label,
      bool checked,
      FamilyView next, {
      bool enabled = true,
    }) => CheckedPopupMenuItem(
      key: Key(key),
      value: next,
      checked: checked,
      enabled: enabled,
      child: Text(label),
    );
    final lines = view.lifeLines;
    return PopupMenuButton<FamilyView>(
      key: const Key('family-layout'),
      tooltip: 'Layout',
      icon: Icon(
        lines
            ? Icons.view_timeline_outlined
            : right
            ? Icons.east
            : Icons.south,
      ),
      onSelected: onChanged,
      itemBuilder: (_) => [
        item(
          'family-layout-down',
          'Oldest at the top',
          !lines && !right,
          view.copyWith(direction: FamilyDirection.down, lifeLines: false),
        ),
        item(
          'family-layout-right',
          'Oldest on the left',
          !lines && right,
          view.copyWith(direction: FamilyDirection.right, lifeLines: false),
        ),
        item(
          'family-life-lines',
          'Life lines',
          lines,
          view.copyWith(lifeLines: true),
        ),
        const PopupMenuDivider(),
        item(
          'family-years',
          'By birth year',
          view.years,
          view.copyWith(years: !view.years),
          enabled: !lines,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final right = view.direction == FamilyDirection.right;
    final active = familyActiveFilters(view.filter);
    Widget stepper(
      String key,
      IconData icon,
      int value,
      int max,
      ValueChanged<int> pick,
    ) => PopupMenuButton<int>(
      key: Key(key),
      tooltip: icon == Icons.north ? 'Generations up' : 'Generations down',
      initialValue: value,
      onSelected: pick,
      itemBuilder: (_) => [
        for (var n = 0; n <= (max < value ? value : max); n++)
          PopupMenuItem(value: n, child: Text('$n')),
      ],
      // a full 48 dp target that says what the number is, not a bare "3"
      // (persona night N-010)
      child: Semantics(
        label:
            '${icon == Icons.north ? 'Generations up' : 'Generations down'}: $value',
        excludeSemantics: true,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: kMinTapTarget,
            minHeight: kMinTapTarget,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: kSpace4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: kIconSmall),
                Text('$value'),
              ],
            ),
          ),
        ),
      ),
    );
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: kSpace8),
              child: Row(
                children: [
                  _layoutMenu(right),
                  if (view.focus case final focus?) ...[
                    InputChip(
                      key: const Key('family-focus'),
                      avatar: const Icon(
                        Icons.center_focus_strong,
                        size: kIconSmall,
                      ),
                      label: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 88),
                        child: Text(
                          titleOf(focus),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      onDeleted: () =>
                          onChanged(view.copyWith(focus: () => null)),
                      deleteButtonTooltipMessage: 'Whole tree',
                    ),
                    stepper(
                      'family-up',
                      Icons.north,
                      view.up,
                      depths.up,
                      (n) => onChanged(view.copyWith(up: n)),
                    ),
                    stepper(
                      'family-down',
                      Icons.south,
                      view.down,
                      depths.down,
                      (n) => onChanged(view.copyWith(down: n)),
                    ),
                  ],
                  if (onHome != null)
                    IconButton(
                      key: const Key('family-home'),
                      tooltip: 'Home person',
                      onPressed: onHome,
                      icon: const Icon(Icons.home_outlined),
                    ),
                  if (onBack != null)
                    IconButton(
                      key: const Key('family-back'),
                      tooltip: 'Back',
                      onPressed: onBack,
                      icon: const Icon(Icons.undo),
                    ),
                  if (view.path.isNotEmpty)
                    InputChip(
                      key: const Key('family-path'),
                      avatar: const Icon(Icons.route, size: kIconSmall),
                      label: Text(
                        '${view.path.length} ${view.path.length == 1 ? 'step' : 'steps'}',
                      ),
                      onPressed: onPath,
                      onDeleted: () => onChanged(
                        view.copyWith(path: const [], pathFrom: () => null),
                      ),
                      deleteButtonTooltipMessage: 'Clear path',
                    ),
                  if (view.only case final only?)
                    InputChip(
                      key: const Key('family-only'),
                      avatar: const Icon(AppIcons.table, size: kIconSmall),
                      label: Text(
                        '${only.length} ${only.length == 1 ? 'person' : 'people'}',
                      ),
                      onPressed: onTable,
                      onDeleted: onClearTable,
                      deleteButtonTooltipMessage: 'Show everyone',
                    ),
                ],
              ),
            ),
          ),
          IconButton(
            key: const Key('family-table'),
            tooltip: 'Show as a table',
            onPressed: onTable,
            icon: const Icon(AppIcons.table),
          ),
          IconButton(
            key: const Key('family-filters'),
            tooltip: 'Filters',
            isSelected: active > 0,
            onPressed: onFilters,
            icon: Badge(
              isLabelVisible: active > 0,
              label: Text('$active'),
              child: const Icon(Icons.filter_list),
            ),
          ),
        ],
      ),
    );
  }
}

/// The family tree's filter sheet: side (one per parent of [owner]),
/// surname, unsure, and a birth-year window.
Future<void> showFamilyFilters(
  BuildContext context, {
  required FamilyTreeData data,
  required String owner,
  required FamilyFilter filter,
  required ValueChanged<FamilyFilter> onChanged,
  required Set<FamilyCardPart> cards,
  required ValueChanged<Set<FamilyCardPart>> onCards,
}) => showAppSheet<void>(
  context,
  isScrollControlled: true,
  builder: (context) => FamilyFilterSheet(
    data: data,
    owner: owner,
    filter: filter,
    onChanged: onChanged,
    cards: cards,
    onCards: onCards,
  ),
);

class FamilyFilterSheet extends StatefulWidget {
  const FamilyFilterSheet({
    super.key,
    required this.data,
    required this.owner,
    required this.filter,
    required this.onChanged,
    required this.cards,
    required this.onCards,
  });

  final FamilyTreeData data;

  /// What the cards show: no filters, so no badge and Reset leaves them.
  final Set<FamilyCardPart> cards;
  final ValueChanged<Set<FamilyCardPart>> onCards;

  /// Whose sides the Side chips name.
  final String owner;
  final FamilyFilter filter;
  final ValueChanged<FamilyFilter> onChanged;

  @override
  State<FamilyFilterSheet> createState() => _FamilyFilterSheetState();
}

class _FamilyFilterSheetState extends State<FamilyFilterSheet> {
  late FamilyFilter filter = widget.filter;
  late Set<FamilyCardPart> cards = widget.cards;
  late final sides = familySides(widget.data, widget.owner);
  late final surnames = familySurnames(widget.data);
  late final years = familyBornYears(widget.data).values.toList()..sort();

  void set(FamilyFilter next) {
    setState(() => filter = next);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget section(String text) => Padding(
      padding: const EdgeInsets.only(top: kSpace16, bottom: kSpace8),
      child: Text(text, style: theme.textTheme.titleSmall),
    );
    final first = years.isEmpty ? 0 : years.first,
        last = years.isEmpty ? 0 : years.last;
    return AppSheet(
      title: 'Filters',
      subtitle: 'Others fade but keep their place.',
      trailing: filter.isEmpty
          ? null
          : TextButton(
              key: const Key('family-filters-reset'),
              onPressed: () => set(const FamilyFilter()),
              child: const Text('Reset'),
            ),
      children: [
        if (sides.isNotEmpty) ...[
          section('Side'),
          Wrap(
            spacing: kSpace8,
            runSpacing: kSpace8,
            children: [
              for (final parent in sides.keys)
                LibraryFilterChip(
                  key: ValueKey('family-side-$parent'),
                  label: widget.data.titles[parent] ?? parent,
                  count: sides[parent]!.length,
                  selected: filter.side == parent,
                  onSelected: (on) =>
                      set(filter.copyWith(side: () => on ? parent : null)),
                ),
            ],
          ),
        ],
        if (surnames.isNotEmpty) ...[
          section('Surname'),
          Wrap(
            spacing: kSpace8,
            runSpacing: kSpace8,
            children: [
              for (final s in surnames)
                LibraryFilterChip(
                  key: ValueKey('family-surname-${s.key}'),
                  label: s.label,
                  count: s.count,
                  selected: filter.surname == s.key,
                  onSelected: (on) =>
                      set(filter.copyWith(surname: () => on ? s.key : null)),
                ),
            ],
          ),
        ],
        if (widget.data.unsure.isNotEmpty) ...[
          section('Unsure'),
          LibraryFilterChip(
            key: const Key('family-unsure'),
            label: 'Show unsure people',
            count: widget.data.unsure.length,
            selected: filter.showUnsure,
            onSelected: (on) => set(filter.copyWith(showUnsure: on)),
          ),
        ],
        if (last > first) ...[
          section('Born'),
          Text(
            '${filter.fromYear ?? first} – ${filter.toYear ?? last}',
            key: const Key('family-years-label'),
            style: theme.textTheme.bodyMedium,
          ),
          RangeSlider(
            key: const Key('family-years-window'),
            min: first.toDouble(),
            max: last.toDouble(),
            divisions: last - first,
            values: RangeValues(
              (filter.fromYear ?? first).clamp(first, last).toDouble(),
              (filter.toYear ?? last).clamp(first, last).toDouble(),
            ),
            onChanged: (r) => set(
              filter.copyWith(
                fromYear: () =>
                    r.start.round() <= first ? null : r.start.round(),
                toYear: () => r.end.round() >= last ? null : r.end.round(),
              ),
            ),
          ),
          Text(
            'People without a birth year stay visible.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        section('On the cards'),
        Wrap(
          spacing: kSpace8,
          runSpacing: kSpace8,
          children: [
            for (final (part, label) in const [
              (FamilyCardPart.dates, 'Dates'),
              (FamilyCardPart.birthName, 'Birth name'),
              (FamilyCardPart.symbols, 'Symbols'),
            ])
              LibraryFilterChip(
                key: ValueKey('family-cards-${part.name}'),
                label: label,
                selected: cards.contains(part),
                onSelected: (on) {
                  setState(
                    () => cards = on
                        ? {...cards, part}
                        : cards.difference({part}),
                  );
                  widget.onCards(cards);
                },
              ),
          ],
        ),
      ],
    );
  }
}

/// Words for a path step.
String familyRelationLabel(String relation) => switch (relation) {
  'parent' => 'Parent',
  'child' => 'Child',
  'partner' => 'Partner',
  _ => relation,
};

/// `Half-brother of …` where step [i] comes down again to a brother or sister
/// of someone earlier on the path (through a parent, or a parent's partner).
String? _siblingOnPath(
  FamilyTreeData? data,
  String from,
  List<FamilyStep> path,
  int i,
  String Function(String id) titleOf,
) {
  if (data == null || path[i].relation != 'child') return null;
  for (final back in const [2, 3]) {
    if (i - back < -1) continue;
    final other = i - back < 0 ? from : path[i - back].id;
    final kind = familySibling(data, other, path[i].id);
    if (kind == null) continue;
    // The steps through both parents say it already.
    if (kind == FamilySibling.full) return null;
    return '${familySiblingName(kind, data.sexes[path[i].id])} of ${titleOf(other)}';
  }
  return null;
}

/// "How are we related?": each step from [from] to the last person.
Future<void> showFamilyPath(
  BuildContext context, {
  required String from,
  required List<FamilyStep> path,
  required String Function(String id) titleOf,
  FamilyTreeData? data,
}) => showAppSheet<void>(
  context,
  builder: (context) => AppSheet(
    title: 'How are we related?',
    subtitle: path.isEmpty
        ? 'No family link found.'
        : '${titleOf(from)} to ${titleOf(path.last.id)}: ${path.length} ${path.length == 1 ? 'step' : 'steps'}',
    children: [
      ListTile(
        key: const Key('family-path-start'),
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.person_outline),
        title: Text(titleOf(from)),
      ),
      for (final (i, step) in path.indexed)
        ListTile(
          key: ValueKey('family-path-${step.id}'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.subdirectory_arrow_right),
          title: Text(titleOf(step.id)),
          subtitle: Text(
            [
              '${familyRelationLabel(step.relation)} of ${titleOf(i == 0 ? from : path[i - 1].id)}',
              ?_siblingOnPath(data, from, path, i, titleOf),
            ].join('\n'),
          ),
        ),
    ],
  ),
);

/// The focus person's card outline: the primary colour, 2 px.
ShapeBorder familyFocusOutline(BuildContext context) => RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(kRadiusMedium),
  side: BorderSide(color: Theme.of(context).colorScheme.primary, width: 2),
);

/// A family tree board as Family tree draws it: pinned to a person, only
/// person cards and connector points. A tree that Family tree saved (its
/// scope has `familyLinks`) stays one with another card on it: a pasted
/// picture once turned such a tree into a plain whiteboard.
bool isFamilyBoard(Board board) =>
    board.scopeEntity != null &&
    board.cards.any((c) => c.type == 'person') &&
    (board.scopeExtra.containsKey('familyLinks') ||
        board.cards.every((c) => c.type == 'person' || c.type == 'point'));
