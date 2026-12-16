import 'package:material_ui/material_ui.dart';

import '../constants.dart';
import 'app_search_field.dart';
import 'edge_fade.dart';

/// The search-and-filter header shared by every Library tab: an always-visible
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
    final pinned = [if (!showSearch) ...trailing, ...chipsTrailing];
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
              chips: chips,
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
  });

  final List<Widget> chips;
  final Widget? trailing;
  final Key? rowKey;

  @override
  Widget build(BuildContext context) {
    // Phone: the pinned action scrolls after the chips instead of taking
    // width from them. Pinned, it left 5 dp of the last chip at 1.5x text
    // (persona night N-001). The fade says the row goes on.
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final row = EdgeFade(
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
            if (narrow) ?trailing,
          ],
        ),
      ),
    );
    return Row(
      children: [
        Expanded(child: row),
        if (!narrow) ?trailing,
      ],
    );
  }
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
  final ValueChanged<bool> onSelected;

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
