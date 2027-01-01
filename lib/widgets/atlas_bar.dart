// Surface: moreGraph
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/graph.dart' show NoteOrigin;

import 'package:anthorum_ui/atlas.dart';
import '../atlas_views.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_search_field.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/library_toolbar.dart';

const _originLabels = {
  NoteOrigin.typed: 'Typed',
  NoteOrigin.extracted: 'Extracted',
  NoteOrigin.institutional: 'Institutional',
  NoteOrigin.imported: 'Imported',
};

// Frame: graph_structure, graph_timeline_window, graph_local_depth, graph_scope
// Frame: graph_views_menu, graph_problem_ring
/// One bar for every map: which map, what colour means, and what is included.
class AtlasBar extends StatefulWidget {
  const AtlasBar({
    super.key,
    required this.atlas,
    required this.onChanged,
    required this.kinds,
    required this.origins,
    this.unlinked = 0,
    this.hasSuggestions = false,
    this.proposalCount,
    this.views,
    this.onSaveView,
    this.onApplyView,
    this.onDeleteView,
    this.onExport,
    this.scopes = const [],
  });

  final AtlasState atlas;
  final ValueChanged<AtlasState> onChanged;

  /// Notes per kind and origin in the whole vault, for the filter sheet.
  final Map<String, int> kinds;
  final Map<NoteOrigin, int> origins;

  /// Notes with no edges in the current map, before the unlinked filter.
  final int unlinked;
  final bool hasSuggestions;
  final int? proposalCount;
  final List<AtlasView>? views;
  final ValueChanged<String>? onSaveView;
  final ValueChanged<AtlasView>? onApplyView;
  final ValueChanged<AtlasView>? onDeleteView;

  /// Exports the claims of the shown notes as `mermaid` or `graphml`
  /// (graph format GF.6); null leaves the menu without Export.
  final ValueChanged<String>? onExport;

  /// Documents and spaces the graph can be narrowed to (PG.1); none hides
  /// the Scope section.
  final List<AtlasScope> scopes;

  @override
  State<AtlasBar> createState() => _AtlasBarState();
}

class _AtlasBarState extends State<AtlasBar> {
  bool _searching = false;
  final _search = TextEditingController();

  AtlasState get atlas => widget.atlas;
  ValueChanged<AtlasState> get onChanged => widget.onChanged;
  Map<String, int> get kinds => widget.kinds;
  Map<NoteOrigin, int> get origins => widget.origins;
  int get unlinked => widget.unlinked;
  bool get hasSuggestions => widget.hasSuggestions;

  @override
  void initState() {
    super.initState();
    _searching = atlas.query.isNotEmpty;
    _search.text = atlas.query;
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _closeSearch() {
    _search.clear();
    setState(() => _searching = false);
    if (atlas.query.isNotEmpty) onChanged(atlas.copyWith(query: ''));
  }

  static const _saveView = Object();

  Widget _viewsMenu() => PopupMenuButton<Object>(
    tooltip: 'Views',
    icon: const Icon(Icons.bookmarks_outlined),
    onSelected: (value) {
      if (value is AtlasView) {
        widget.onApplyView?.call(value);
      } else if (value is String) {
        widget.onExport?.call(value);
      } else {
        _askViewName();
      }
    },
    itemBuilder: (menu) => [
      for (final view in widget.views!)
        PopupMenuItem<Object>(
          value: view,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  view.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                tooltip: 'Delete view ${view.name}',
                onPressed: () {
                  Navigator.pop(menu);
                  widget.onDeleteView?.call(view);
                },
                icon: const Icon(AppIcons.delete),
              ),
            ],
          ),
        ),
      if (widget.views!.isNotEmpty) const PopupMenuDivider(),
      const PopupMenuItem<Object>(
        value: _saveView,
        child: Text('Save current view…'),
      ),
      if (widget.onExport != null) ...const [
        PopupMenuDivider(),
        PopupMenuItem<Object>(
          value: 'mermaid',
          child: Text('Export as Mermaid'),
        ),
        PopupMenuItem<Object>(
          value: 'graphml',
          child: Text('Export as GraphML'),
        ),
      ],
    ],
  );

  Future<void> _askViewName() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _ViewNameDialog(),
    );
    if (name != null) widget.onSaveView?.call(name);
  }

  Widget _searchField() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: kSpace8, vertical: 2),
    child: HintName(
      controller: _search,
      hint: 'Search the map',
      child: TextField(
        key: const Key('atlas-search'),
        controller: _search,
        autofocus: true,
        textInputAction: TextInputAction.search,
        onChanged: (text) => onChanged(atlas.copyWith(query: text)),
        decoration: InputDecoration(
          hintText: 'Search the map',
          border: kFieldBorder,
          prefixIcon: const Icon(Icons.search),
          suffixIcon: IconButton(
            tooltip: 'Clear search',
            onPressed: _closeSearch,
            icon: const Icon(AppIcons.close),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    // Territory has cells, not nodes: the query does not apply there.
    final canSearch = atlas.map != 'voronoi';
    if (_searching && canSearch) return _searchField();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: kSpace8, vertical: 2),
      child: Row(
        children: [
          // The map menu takes the room the buttons leave; when that is under
          // _kLensLabelWidth the colour menu is its icon only, so
          // "Neighbourhood" fits a 360 dp phone (FR device pass 2026-12-03).
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => Row(
                children: [
                  Flexible(
                    child: PopupMenuButton<String>(
                      tooltip: 'Graph view',
                      initialValue: atlas.map,
                      onSelected: (map) => onChanged(atlas.copyWith(map: map)),
                      itemBuilder: (_) => [
                        for (final entry in atlasMaps.entries)
                          PopupMenuItem(
                            value: entry.key,
                            child: Text(entry.value),
                          ),
                      ],
                      child: _MenuLabel(atlasMaps[atlas.map] ?? atlas.map),
                    ),
                  ),
                  PopupMenuButton<AtlasLens>(
                    tooltip: 'Colour by',
                    initialValue: atlas.lens,
                    onSelected: (lens) => onChanged(atlas.copyWith(lens: lens)),
                    itemBuilder: (_) => [
                      for (final entry in atlasLensLabels.entries)
                        PopupMenuItem(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                    ],
                    child: _MenuLabel(
                      box.maxWidth < _kLensLabelWidth
                          ? null
                          : atlasLensLabels[atlas.lens]!,
                      icon: Icons.palette_outlined,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (widget.views != null) _viewsMenu(),
          if (canSearch)
            IconButton(
              tooltip: 'Search the map',
              onPressed: () => setState(() => _searching = true),
              icon: const Icon(Icons.search),
            ),
          IconButton(
            tooltip: 'Filters',
            onPressed: () => _openFilters(context),
            icon: Badge(
              isLabelVisible: atlas.activeFilters > 0,
              label: Text('${atlas.activeFilters}'),
              child: const Icon(Icons.filter_list),
            ),
          ),
        ],
      ),
    );
  }

  // Frame: graph_timeline_window
  Future<void> _openFilters(BuildContext context) => showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (context) {
      var state = atlas;
      return StatefulBuilder(
        builder: (context, setSheet) {
          void set(AtlasState next) {
            setSheet(() => state = next);
            onChanged(next);
          }

          final scheme = Theme.of(context).colorScheme;
          final kindOrder = kinds.keys.toList()
            ..sort((a, b) {
              final byCount = kinds[b]!.compareTo(kinds[a]!);
              return byCount != 0 ? byCount : a.compareTo(b);
            });
          return AppSheet(
            title: 'Filters',
            trailing: state.activeFilters == 0 && state.showSuggestions
                ? null
                : TextButton(
                    onPressed: () => set(
                      state.copyWith(
                        hiddenOrigins: const {},
                        hiddenKinds: const {},
                        showSuggestions: true,
                        unlinkedOnly: false,
                        scope: '',
                      ),
                    ),
                    child: const Text('Reset'),
                  ),
            children: [
              if (widget.scopes.isNotEmpty) ...[
                _SectionTitle('Scope'),
                Wrap(
                  spacing: kSpace8,
                  runSpacing: kSpace8,
                  children: [
                    LibraryFilterChip(
                      label: 'Whole vault',
                      selected: state.scope.isEmpty,
                      onSelected: (_) => set(state.copyWith(scope: '')),
                    ),
                    for (final scope in widget.scopes)
                      LibraryFilterChip(
                        label: scope.label,
                        selected: state.scope == scope.prefix,
                        onSelected: (_) =>
                            set(state.copyWith(scope: scope.prefix)),
                      ),
                  ],
                ),
                const SizedBox(height: kSpace4),
                Text(
                  'Its pages and the pages they link with.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (state.map == 'timeline') ...[
                _SectionTitle('Window'),
                SegmentedButton<int>(
                  key: const Key('atlas-window'),
                  showSelectedIcon: false,
                  segments: [
                    for (final days in atlasWindows)
                      ButtonSegment(value: days, label: Text('$days days')),
                  ],
                  selected: {state.windowDays},
                  onSelectionChanged: (days) =>
                      set(state.copyWith(windowDays: days.single)),
                ),
                const SizedBox(height: kSpace4),
                Text(
                  'Shows the most recent days that have activity.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (state.map == 'local') ...[
                _SectionTitle('Depth'),
                SegmentedButton<int>(
                  key: const Key('atlas-depth'),
                  showSelectedIcon: false,
                  segments: [
                    for (final hops in atlasDepths)
                      ButtonSegment(
                        value: hops,
                        label: Text(hops == 1 ? '1 hop' : '$hops hops'),
                      ),
                  ],
                  selected: {state.depth},
                  onSelectionChanged: (hops) =>
                      set(state.copyWith(depth: hops.single)),
                ),
                const SizedBox(height: kSpace4),
                Text(
                  'How far from the open page the map reaches.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              _SectionTitle('Origin'),
              Wrap(
                spacing: kSpace8,
                runSpacing: kSpace8,
                children: [
                  for (final origin in NoteOrigin.values)
                    if (origins[origin] case final count?)
                      LibraryFilterChip(
                        avatar: _Swatch(originColor(origin, scheme)),
                        label: '${_originLabels[origin]}',
                        count: count,
                        selected: !state.hiddenOrigins.contains(origin),
                        onSelected: (_) => set(
                          state.copyWith(
                            hiddenOrigins: toggled(state.hiddenOrigins, origin),
                          ),
                        ),
                      ),
                ],
              ),
              _SectionTitle('Kind'),
              Wrap(
                spacing: kSpace8,
                runSpacing: kSpace8,
                children: [
                  for (final kind in kindOrder)
                    LibraryFilterChip(
                      avatar: _Swatch(kindColor(kind, scheme)),
                      label: kind,
                      count: kinds[kind],
                      selected: !state.hiddenKinds.contains(kind),
                      onSelected: (_) => set(
                        state.copyWith(
                          hiddenKinds: toggled(state.hiddenKinds, kind),
                        ),
                      ),
                    ),
                ],
              ),
              _SectionTitle('Show'),
              if (hasSuggestions)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Suggested links'),
                  value: state.showSuggestions,
                  onChanged: (value) =>
                      set(state.copyWith(showSuggestions: value)),
                ),
              if (widget.proposalCount case final count?)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('All proposals ($count)'),
                  value: state.allProposals,
                  onChanged: (value) =>
                      set(state.copyWith(allProposals: value)),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Only unlinked pages ($unlinked)'),
                value: state.unlinkedOnly,
                onChanged: (value) => set(state.copyWith(unlinkedOnly: value)),
              ),
            ],
          );
        },
      );
    },
  );
}

/// Room the two menus need before the colour menu shows its label.
const _kLensLabelWidth = 260.0;

class _MenuLabel extends StatelessWidget {
  const _MenuLabel(this.text, {this.icon});

  final String? text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurface;
    return Padding(
      // Icon only: a 48 dp square tap target, no arrow.
      padding: EdgeInsets.symmetric(
        horizontal: text == null ? kSpace12 : kSpace8,
        vertical: kSpace12,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, color: color),
            if (text != null) const SizedBox(width: kSpace4),
          ],
          // Shrinks a little rather than cut "Neighbourhood" on a narrow or
          // large-font phone (FR recheck on the P30).
          if (text case final text?)
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  text,
                  maxLines: 1,
                  style: Theme.of(
                    context,
                  ).textTheme.labelLarge?.copyWith(color: color),
                ),
              ),
            ),
          if (text != null) Icon(Icons.arrow_drop_down, color: color),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: kSpace16, bottom: kSpace8),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );
}

class _Swatch extends StatelessWidget {
  const _Swatch(this.color);

  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

class _ViewNameDialog extends StatefulWidget {
  const _ViewNameDialog();

  @override
  State<_ViewNameDialog> createState() => _ViewNameDialogState();
}

class _ViewNameDialogState extends State<_ViewNameDialog> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Save current view'),
    content: TextField(
      key: const Key('atlas-view-name'),
      controller: _name,
      autofocus: true,
      onChanged: (_) => setState(() {}),
      decoration: const InputDecoration(
        labelText: 'Name',
        border: kFieldBorder,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _name.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, _name.text.trim()),
        child: const Text('Save'),
      ),
    ],
  );
}
