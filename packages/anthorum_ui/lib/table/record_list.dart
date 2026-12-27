import 'dart:math' as math;

import 'package:anthorum_core/table.dart';
import 'package:material_ui/material_ui.dart';

import '../ds/app_section.dart';
import '../ds/constants.dart';

/// The cards of a table's rows under their group's name: the list of a
/// database and of every [ContentList].
///
/// One lazy list of what is on top, headers and cards. A SliverGrid per group
/// built every group's first card even off-screen: hundreds of groups decoded
/// hundreds of thumbnails (P30 290 -> 660 MB just opening the tab).
class RecordList extends StatelessWidget {
  const RecordList({
    super.key,
    required this.rows,
    required this.groups,
    required this.card,
    this.top = const [],
    this.empty,
    this.gallery = false,
    this.inset = false,
  });

  final List<int> rows;

  /// Null shows [rows] as one list; a group without rows is left out.
  final List<RowGroup>? groups;
  final Widget Function(int row) card;
  final List<Widget> top;

  /// Stands under [top] when there are no rows.
  final Widget? empty;

  /// Square tiles side by side instead of one card per line.
  final bool gallery;

  /// Keeps the cards off the right edge of a wide window ([listEndInset]).
  final bool inset;

  static const _tile = 180.0;
  static const _gap = kSpace8;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final side = gallery ? kSpace4 : 0.0;
      final columns = gallery
          ? math.max(1, ((box.maxWidth - 2 * side) / (_tile + _gap)).ceil())
          : 1;
      final items = <Object>[
        ...top,
        for (final group in groups ?? [RowGroup('', rows)])
          if (group.rows.isNotEmpty) ...[
            if (groups != null) group,
            for (var i = 0; i < group.rows.length; i += columns)
              group.rows.sublist(i, math.min(i + columns, group.rows.length)),
          ],
        if (rows.isEmpty) ?empty,
      ];
      return ListView.builder(
        padding: EdgeInsets.fromLTRB(
          side,
          0,
          inset && !gallery ? listEndInset(box.maxWidth) : side,
          kFabClearance,
        ),
        itemCount: items.length,
        itemBuilder: (context, i) => switch (items[i]) {
          final Widget widget => widget,
          final RowGroup group => AppSectionHeader(
            title: group.name.isEmpty ? 'No value' : group.name,
            count: group.rows.length,
          ),
          final List<int> line when gallery => _tiles(line, columns),
          final List<int> line => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              card(line.single),
              if (i + 1 < items.length && items[i + 1] is List<int>)
                const Divider(height: 1),
            ],
          ),
          _ => const SizedBox.shrink(),
        },
      );
    },
  );

  Widget _tiles(List<int> line, int columns) => Padding(
    padding: const EdgeInsets.only(bottom: _gap),
    child: Row(
      children: [
        for (var c = 0; c < columns; c++) ...[
          if (c > 0) const SizedBox(width: _gap),
          Expanded(
            child: c < line.length
                ? AspectRatio(aspectRatio: 1, child: card(line[c]))
                : const SizedBox.shrink(),
          ),
        ],
      ],
    ),
  );
}
