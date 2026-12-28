import 'package:material_ui/material_ui.dart';

import 'constants.dart';
import 'app_search_field.dart';
import 'edge_fade.dart';

/// The search-and-filter header of a page that is not a list of content: a
/// search field with a clear button, optional [trailing] sort/group buttons,
/// and one horizontally scrolling row of [chips] ([LibraryFilterChip]).
///
/// On phone landscape (under 480dp tall) it drops its vertical gaps so the
/// list keeps the height.
class LibraryToolbar extends StatelessWidget {
  const LibraryToolbar({
    super.key,
    required this.controller,
    required this.hintText,
    required this.onChanged,
    this.searchKey,
    this.filtersKey,
    this.trailing = const [],
    this.chips = const [],
    this.chipsTrailing = const [],
    this.showSearch = true,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String> onChanged;
  final Key? searchKey;
  final Key? filtersKey;
  final List<Widget> trailing;
  final List<Widget> chips;

  /// Controls pinned at the end of the chip row (view toggle, table button),
  /// so they never take a row of their own under the chips.
  final List<Widget> chipsTrailing;
  final bool showSearch;

  @override
  Widget build(BuildContext context) {
    // Phone landscape (< 480 dp tall) has no room for the roomy layout.
    final compact = MediaQuery.sizeOf(context).height < 480;
    final gap = compact ? 0.0 : kSpace8;
    if (!showSearch &&
        chips.isEmpty &&
        trailing.isEmpty &&
        chipsTrailing.isEmpty) {
      return const SizedBox.shrink();
    }
    // Phone: the view toggle and table button scroll after the chips instead
    // of taking width from them; pinned, they left 5 dp of the last chip at
    // 1.5x text (persona night N-001). Sort and group stay pinned.
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final pinned = [
      if (!showSearch) ...trailing,
      if (!narrow) ...chipsTrailing,
    ];
    // No chips: the pinned controls join the search row instead of standing
    // alone on a row of their own.
    final pinnedOnField = showSearch && chips.isEmpty;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: kSpace16, vertical: gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showSearch)
            Row(
              children: [
                Expanded(
                  child: AppSearchField(
                    controller: controller,
                    fieldKey: searchKey,
                    hintText: hintText,
                    onChanged: onChanged,
                  ),
                ),
                ...trailing,
                if (pinnedOnField) ...chipsTrailing,
              ],
            ),
          if (showSearch && chips.isNotEmpty) SizedBox(height: gap),
          if (!pinnedOnField &&
              (chips.isNotEmpty || chipsTrailing.isNotEmpty || !showSearch))
            FilterChipRow(
              chips: [...chips, if (narrow) ...chipsTrailing],
              rowKey: filtersKey,
              trailing: pinned.isEmpty
                  ? null
                  : Row(mainAxisSize: MainAxisSize.min, children: pinned),
            ),
        ],
      ),
    );
  }
}

/// A horizontally scrolling row of filter chips with an optional pinned action.
class FilterChipRow extends StatelessWidget {
  const FilterChipRow({
    super.key,
    required this.chips,
    this.trailing,
    this.rowKey,
    this.fit = false,
  });

  final List<Widget> chips;
  final Widget? trailing;
  final Key? rowKey;

  /// The chips share the width and shorten their words instead of scrolling
  /// sideways: for a few drop-downs.
  final bool fit;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: fit
            ? Row(
                key: rowKey,
                children: [
                  for (final chip in chips)
                    Flexible(
                      child: Padding(
                        padding: const EdgeInsets.only(right: kSpace8),
                        child: chip,
                      ),
                    ),
                ],
              )
            // The fade says the row goes on past the edge (N-001, N-007).
            : EdgeFade(
                child: SingleChildScrollView(
                  key: rowKey,
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final chip in chips)
                        Padding(
                          padding: const EdgeInsets.only(right: kSpace8),
                          child: chip,
                        ),
                    ],
                  ),
                ),
              ),
      ),
      ?trailing,
    ],
  );
}

/// One choice in a [LibraryToolbar] chip row. [count] appends "· n" to the
/// label; [icon] shows a kind icon before it.
class LibraryFilterChip extends StatelessWidget {
  const LibraryFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
    this.count,
    this.icon,
    this.showCheck = true,
    this.avatar,
  });

  final String label;
  final Widget? avatar; // replaces [icon], e.g. a colour swatch
  final int? count;
  final IconData? icon;
  final bool showCheck;
  final bool selected;

  /// Null while a choice is not possible.
  final ValueChanged<bool>? onSelected;

  @override
  Widget build(BuildContext context) => ChoiceChip(
    avatar: avatar ?? (icon == null ? null : Icon(icon, size: kIconSmall)),
    label: Text(count == null ? label : '$label · $count'),
    selected: selected,
    // The icon stays readable; the fill shows the selection.
    showCheckmark: icon == null && avatar == null && showCheck ? null : false,
    onSelected: onSelected,
    materialTapTargetSize: MediaQuery.sizeOf(context).height < 480
        ? MaterialTapTargetSize.shrinkWrap
        : null,
  );
}

/// A filter of a list as one drop-down: "Kind ▾" opens the values, each with a
/// tick, and several can be ticked. The chip keeps its name; the number of ticks
/// takes the arrow's place.
class TickMenuChip extends StatelessWidget {
  const TickMenuChip({
    super.key,
    required this.label,
    required this.values,
    required this.ticked,
    required this.onChanged,
  });

  final String label;

  /// Each value with the number of items that have it.
  final List<(String, int)> values;
  final Set<String> ticked;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      for (final (value, count) in values)
        CheckboxMenuButton(
          key: ValueKey('tick-$value'),
          value: ticked.contains(value),
          closeOnActivate: false,
          // In brackets: a bare cascade would take the value out of both.
          onChanged: (on) => onChanged(
            on ?? false ? {...ticked, value} : ({...ticked}..remove(value)),
          ),
          trailingIcon: Text('$count'),
          child: Text(value),
        ),
      if (ticked.isNotEmpty)
        // Surface: design system
        MenuItemButton(
          key: const ValueKey('tick-clear'),
          onPressed: () => onChanged(const {}),
          child: const Text('Clear'),
        ),
    ],
    builder: (context, menu, _) => ChoiceChip(
      showCheckmark: false,
      selected: ticked.isNotEmpty,
      tooltip: ticked.isEmpty ? label : '$label: ${ticked.join(', ')}',
      // Narrow, so that three drop-downs and the controls fit a phone.
      labelPadding: const EdgeInsets.only(left: kSpace4),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Gives way in a row that fits its chips to the width.
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          // The number of ticks stands where the arrow was: a ticked chip is
          // as wide as an empty one, so ticking moves nothing.
          if (ticked.isEmpty)
            const Icon(Icons.arrow_drop_down, size: kIconDense)
          else
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: kIconDense),
              child: Text(
                '${ticked.length}',
                key: const ValueKey('tick-count'),
                textAlign: TextAlign.center,
                maxLines: 1,
              ),
            ),
        ],
      ),
      onSelected: (_) => menu.isOpen ? menu.close() : menu.open(),
      materialTapTargetSize: MediaQuery.sizeOf(context).height < 480
          ? MaterialTapTargetSize.shrinkWrap
          : null,
    ),
  );
}
