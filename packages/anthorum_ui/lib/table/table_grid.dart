import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:two_dimensional_scrollables/two_dimensional_scrollables.dart';
import 'package:anthorum_core/table.dart';

import '../ds/app_icons.dart';
import '../ds/constants.dart';
import '../date_format.dart';
import '../ds/field_type_icons.dart';
import '../ds/property_pill.dart';

const _kMinColumnWidth = 96.0;
const _kMaxColumnWidth = 280.0;
const _kSampleRows = 50;

/// Pill text of a select-like cell; a plain select holds one value. [olt] is
/// true for a link to an OpenLabTwin entity, which gets the lab icon.
List<({String label, bool olt})> _pills(ColumnType type, String value) {
  if (type == ColumnType.entity) {
    return [
      for (final l in entityLinks(value))
        (label: l.label ?? l.target, olt: isOltTarget(l.target)),
    ];
  }
  return [
    for (final label
        in type == ColumnType.select
            ? (value.trim().isEmpty ? const <String>[] : [value.trim()])
            : value
                  .split(',')
                  .map((part) => part.trim())
                  .where((part) => part.isNotEmpty))
      (label: label, olt: false),
  ];
}

bool _isPills(ColumnType type) =>
    type == ColumnType.select ||
    type == ColumnType.multiSelect ||
    type == ColumnType.entity;

/// Whether a click on the cell edits it in place: not the first column (it
/// opens the record), and neither a read-only table, locked row, read-only
/// column nor a link to other records.
bool cellEditableInPlace(TableData data, int row, int column) {
  final col = data.columns[column];
  return column != 0 && !data.readOnly && !data.isLocked(row) && !col.readOnly;
}

class TableGrid extends StatefulWidget {
  const TableGrid({
    super.key,
    required this.data,
    required this.order,
    this.groups,
    this.onCellTap,
    this.onCellClick,
    this.onHeaderLongPress,
    this.rowLines = 1,
    this.showAddHint = false,
    this.pinned = true,
    this.lead,
    this.dimmed,
    this.firstColumnShare = 0.4,
    this.onAddColumn,
    this.cellContent,
    this.onRowMenu,
    this.bottomClearance = 0,
  }) : assert(rowLines >= 1 && rowLines <= 3);

  final TableData data;
  final List<int> order;

  /// Rows shown under a header per group; null shows `order` as one list.
  final List<RowGroup>? groups;
  final void Function(int row, int column)? onCellTap;

  /// A mouse click, or any tap when there is no [onCellTap].
  final void Function(int row, int column, Rect cell)? onCellClick;
  final void Function(int column)? onHeaderLongPress;
  final int rowLines;
  final bool showAddHint;

  /// Whether the names row and the first column are pinned. The default
  /// keeps them pinned; `false` lets the header row and the first column
  /// scroll with the rest.
  final bool pinned;

  /// What stands before the first cell of a row, such as its indent and fold
  /// button; it takes the place of the cell's left padding.
  final Widget Function(int row)? lead;

  /// Rows drawn in grey.
  final bool Function(int row)? dimmed;

  /// How much of a narrow screen the pinned first column may take.
  final double firstColumnShare;

  /// Shows a + after the last column's name.
  final VoidCallback? onAddColumn;

  /// A long press or a right click on a row.
  final void Function(int row)? onRowMenu;

  /// Empty room after the last row, for a button that floats over the table.
  final double bottomClearance;

  /// What a cell shows in place of its value; null keeps the value.
  final Widget? Function(int row, int column)? cellContent;

  @override
  State<TableGrid> createState() => _TableGridState();
}

class _TableGridState extends State<TableGrid> {
  List<double>? _widths;
  TextScaler? _scaler;
  PointerDeviceKind? _tapKind;

  // Widths come from the header and the first rows only, so a late long cell
  // never widens a column (shortcut: theme changes do not invalidate them).
  double _textWidth(BuildContext context, String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final result = painter.width;
    painter.dispose();
    return result;
  }

  /// A pill with the gap after it; rounded up, so its text is never cut for a
  /// part of a pixel.
  double _pillWidth(BuildContext context, ({String label, bool olt}) pill) =>
      _textWidth(
        context,
        pill.label,
        Theme.of(context).textTheme.labelMedium ?? const TextStyle(),
      ).ceilToDouble() +
      1 +
      2 * kSpace8 +
      kSpace4 +
      (pill.olt ? kIconSmall + kSpace4 : 0);

  /// The width each of [pills] gets in [room]: its own width while all fit,
  /// otherwise the wide ones share what the narrow ones leave.
  List<double> _pillWidths(
    BuildContext context,
    List<({String label, bool olt})> pills,
    double room,
  ) {
    final widths = [for (final p in pills) _pillWidth(context, p)];
    final order = [for (var i = 0; i < pills.length; i++) i]
      ..sort((a, b) => widths[a].compareTo(widths[b]));
    var left = room;
    for (final (done, i) in order.indexed) {
      widths[i] = math.min(widths[i], left / (order.length - done));
      left -= widths[i];
    }
    return widths;
  }

  List<double> _columnWidths(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final cached = _widths;
    if (cached != null && scaler == _scaler) return cached;
    final theme = Theme.of(context);
    final body = theme.textTheme.bodyMedium ?? const TextStyle();
    final bold = body.copyWith(fontWeight: FontWeight.bold);
    double measure(String text, TextStyle style) =>
        _textWidth(context, text, style);

    final data = widget.data;
    final sample = widget.order.take(_kSampleRows);
    _scaler = scaler;
    return _widths = List<double>.generate(data.columns.length, (column) {
      final type = data.columns[column].type;
      var maxWidth =
          kIconSmall + kSpace4 + measure(data.columns[column].title, bold);
      for (final index in sample) {
        final row = data.rows[index];
        if (column >= row.length) continue;
        final width = _isPills(type)
            ? _pills(
                type,
                row[column],
              ).fold<double>(0, (sum, p) => sum + _pillWidth(context, p))
            : measure(row[column], body);
        if (width > maxWidth) maxWidth = width;
      }
      if (column == 0 && widget.lead != null) {
        maxWidth += kMinTapTarget + 2 * kSpace16;
      }
      return (maxWidth + kSpace24).clamp(_kMinColumnWidth, _kMaxColumnWidth);
    });
  }

  @override
  void didUpdateWidget(TableGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.data.columns, widget.data.columns) ||
        !identical(oldWidget.data.rows, widget.data.rows) ||
        !identical(oldWidget.order, widget.order)) {
      _widths = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final order = widget.order;
    if (data.columns.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final body = theme.textTheme.bodyMedium ?? const TextStyle();
    final lineHeight =
        MediaQuery.textScalerOf(context).scale(body.fontSize ?? 0) *
        (body.height ?? 1);
    final rowExtent = kMinTapTarget + (widget.rowLines - 1) * lineHeight;
    final widths = _columnWidths(context);
    // One item per shown line: a group header (row null) or a data row.
    final groups = widget.groups;
    // Fixed rows above the names row are pinned over it, in the order shown.
    final lead = groups == null
        ? [
            for (final r in order)
              if (r < data.namesRow && data.fixedRows.containsKey(r)) r,
          ]
        : const <int>[];
    final items = <({int group, int? row})>[
      if (groups == null) ...[
        for (final r in lead) (group: -1, row: r),
        for (final r in order)
          if (!lead.contains(r)) (group: -1, row: r),
      ] else
        for (var g = 0; g < groups.length; g++)
          if (groups[g].rows.isNotEmpty) ...[
            (group: g, row: null),
            for (final r in groups[g].rows) (group: g, row: r),
          ],
    ];

    final namesAt = lead.length;
    // Visual row of an item: the names row sits at [namesAt].
    int visualOf(int item) => item < namesAt ? item : item + 1;
    final visualRow = <int, int>{
      for (var i = 0; i < items.length; i++)
        if (items[i].row != null) items[i].row!: visualOf(i),
    };
    // Merges by their first visual slot; a merge that cannot be drawn as one
    // cell (rows apart in the shown order, across the names row) stays plain.
    final merges = <(int, int), ({int rows, int columns})>{};
    for (final m in data.merges) {
      if (m.row == data.namesRow || m.column >= data.columns.length) continue;
      final first = m.row < data.namesRow ? m.row : m.row - 1;
      final start = visualRow[first];
      if (start == null) continue;
      var rows = m.rowSpan;
      if (rows > 1) {
        final crossesNames =
            m.row < data.namesRow && m.row + rows > data.namesRow;
        var consecutive = !crossesNames;
        for (var k = 1; consecutive && k < rows; k++) {
          consecutive = visualRow[first + k] == start + k;
        }
        if (!consecutive || (start <= namesAt && start + rows > namesAt + 1)) {
          rows = 1;
        }
      }
      final columns = (m.column + m.colSpan > data.columns.length)
          ? data.columns.length - m.column
          : m.colSpan;
      if (rows > 1 || columns > 1) {
        merges[(start, m.column)] = (rows: rows, columns: columns);
      }
    }

    Widget content(int column, int? rowIndex) {
      final col = data.columns[column];
      if (rowIndex == null) {
        return Row(
          children: [
            Icon(
              fieldTypeIcon(col.type, locked: col.managed),
              size: kIconSmall,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: kSpace4),
            Expanded(
              child: Text(
                col.title,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        );
      }
      final own = widget.cellContent?.call(rowIndex, column);
      if (own != null) return own;
      final row = data.rows[rowIndex];
      final value = column < row.length ? row[column] : '';
      final locked = data.isLocked(rowIndex);
      // Fixed rows above the names row read as header text.
      final aboveNames =
          rowIndex < data.namesRow && data.fixedRows.containsKey(rowIndex);
      final muted =
          locked || aboveNames || (widget.dimmed?.call(rowIndex) ?? false)
          ? scheme.onSurfaceVariant
          : null;
      final Widget main;
      if (widget.showAddHint &&
          value.isEmpty &&
          col.type != ColumnType.checkbox &&
          cellEditableInPlace(data, rowIndex, column)) {
        main = Text(
          '+ add',
          style: body.copyWith(color: scheme.onSurfaceVariant),
          maxLines: 1,
        );
      } else if (col.type == ColumnType.checkbox) {
        final on = const {'true', 'yes'}.contains(value.trim().toLowerCase());
        main = Icon(
          on ? Icons.check_box : Icons.check_box_outline_blank,
          size: kIconSmall,
          color: on ? scheme.primary : muted ?? scheme.onSurfaceVariant,
        );
      } else if (_isPills(col.type)) {
        final pills = _pills(col.type, value);
        final room = _pillWidths(context, pills, widths[column] - kSpace24);
        main = Row(
          children: [
            for (final (i, p) in pills.indexed)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: room[i]),
                child: Padding(
                  padding: const EdgeInsets.only(right: kSpace4),
                  child: PropertyPill(
                    p.label,
                    leading: p.olt ? AppIcons.lab : null,
                    tone: col.type == ColumnType.entity
                        ? PropertyPillTone.neutral
                        : PropertyPillTone.tertiary,
                  ),
                ),
              ),
          ],
        );
      } else {
        main = Text(
          col.type == ColumnType.date && parseTableDate(value) != null
              ? dayMonthYear(parseTableDate(value)!)
              : value,
          style: body.copyWith(
            color:
                muted ??
                (col.type == ColumnType.email || col.type == ColumnType.url
                    ? scheme.primary
                    : null),
          ),
          maxLines: widget.rowLines,
          overflow: TextOverflow.ellipsis,
        );
      }
      final ticked = col.type == ColumnType.checkbox;
      // A cell without words is a button without a name to a screen reader.
      final cell = value.isNotEmpty && !ticked
          ? main
          : Semantics(
              label: ticked
                  ? '${col.title}: ${const {'true', 'yes'}.contains(value.trim().toLowerCase()) ? 'yes' : 'no'}'
                  : '${col.title}: no value',
              child: main,
            );
      if (!(locked && column == 0)) return cell;
      return Row(
        children: [
          Icon(Icons.lock, size: kIconInline, color: muted),
          const SizedBox(width: kSpace4),
          Expanded(child: cell),
        ],
      );
    }

    final pinColumn = !merges.keys.any(
      (k) => k.$2 == 0 && merges[k]!.columns > 1,
    );
    return LayoutBuilder(
      builder: (context, box) => TableView.builder(
        // TableView.builder does not yet expose scrollCacheExtent.
        // ignore: deprecated_member_use
        cacheExtent: kMinTapTarget * 2,
        pinnedRowCount: widget.pinned ? namesAt + 1 : 0,
        // A merge may not span pinned and unpinned columns, so a table with a
        // colspan from the first column scrolls it with the rest.
        pinnedColumnCount: widget.pinned && pinColumn ? 1 : 0,
        columnCount: data.columns.length + (widget.onAddColumn == null ? 0 : 1),
        rowCount: items.length + (widget.bottomClearance > 0 ? 2 : 1),
        // A pinned first column keeps at most 40 % of a narrow screen (more
        // with levels, whose indent takes room), so the
        // other columns stay readable on a phone (user 2026-12-06).
        columnBuilder: (column) => TableSpan(
          extent: FixedTableSpanExtent(
            column == data.columns.length
                ? kMinTapTarget
                : column == 0 &&
                      widget.pinned &&
                      pinColumn &&
                      box.maxWidth.isFinite
                ? widths[0]
                      .clamp(0, box.maxWidth * widget.firstColumnShare)
                      .toDouble()
                : widths[column],
          ),
        ),
        rowBuilder: (row) => TableSpan(
          extent: FixedTableSpanExtent(
            row > items.length ? widget.bottomClearance : rowExtent,
          ),
        ),
        cellBuilder: (context, vicinity) {
          final column = vicinity.column;
          if (vicinity.row > items.length) {
            return const TableViewCell(child: SizedBox.shrink());
          }
          final header = vicinity.row == namesAt;
          if (column == data.columns.length) {
            return TableViewCell(
              child: header
                  ? IconButton(
                      key: const Key('grid-add-column'),
                      tooltip: 'Add field',
                      onPressed: widget.onAddColumn,
                      icon: const Icon(Icons.add),
                    )
                  : const SizedBox.shrink(),
            );
          }
          final item = header
              ? null
              : items[vicinity.row < namesAt ? vicinity.row : vicinity.row - 1];
          final rowIndex = item?.row;
          if (item != null && rowIndex == null) {
            final group = groups![item.group];
            return TableViewCell(
              child: ColoredBox(
                color: scheme.surfaceContainerLow,
                child: column == 0
                    ? Padding(
                        key: Key('grid-group-${item.group}'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: kSpace12,
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '${group.name.isEmpty ? 'No value' : group.name}'
                            ' · ${group.rows.length}',
                            style: theme.textTheme.labelLarge,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                    : null,
              ),
            );
          }
          final side = BorderSide(color: scheme.outlineVariant);
          final merge = merges[(vicinity.row, column)];
          return TableViewCell(
            rowMergeStart: merge == null ? null : vicinity.row,
            rowMergeSpan: merge?.rows,
            columnMergeStart: merge == null ? null : column,
            columnMergeSpan: merge?.columns,
            child: DecoratedBox(
              decoration: BoxDecoration(
                // A note table's header and footer rows are shaded like the names row.
                color:
                    header ||
                        (rowIndex != null &&
                            data.fixedRows.containsKey(rowIndex))
                    ? scheme.surfaceContainerHigh
                    : null,
                border: Border(right: side, bottom: side),
              ),
              child: Builder(
                builder: (cellContext) => InkWell(
                  key: header
                      ? Key('grid-header-${data.columns[column].name}')
                      : Key('grid-cell-$rowIndex-$column'),
                  onTapDown: (details) => _tapKind = details.kind,
                  onTap:
                      header ||
                          (widget.onCellTap == null &&
                              widget.onCellClick == null)
                      ? null
                      : () {
                          final click = widget.onCellClick;
                          if (click != null &&
                              (widget.onCellTap == null ||
                                  _tapKind == PointerDeviceKind.mouse)) {
                            final box =
                                cellContext.findRenderObject()! as RenderBox;
                            click(
                              rowIndex!,
                              column,
                              box.localToGlobal(Offset.zero) & box.size,
                            );
                          } else {
                            widget.onCellTap?.call(rowIndex!, column);
                          }
                        },
                  onLongPress: header && widget.onHeaderLongPress != null
                      ? () => widget.onHeaderLongPress!(column)
                      : !header && widget.onRowMenu != null
                      ? () => widget.onRowMenu!(rowIndex!)
                      : null,
                  onSecondaryTap: header || widget.onRowMenu == null
                      ? null
                      : () => widget.onRowMenu!(rowIndex!),
                  child: column == 0 && rowIndex != null && widget.lead != null
                      ? Padding(
                          padding: const EdgeInsets.only(right: kSpace12),
                          child: Row(
                            children: [
                              widget.lead!(rowIndex),
                              Expanded(child: content(column, rowIndex)),
                            ],
                          ),
                        )
                      : Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: kSpace12,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: content(column, rowIndex),
                          ),
                        ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
