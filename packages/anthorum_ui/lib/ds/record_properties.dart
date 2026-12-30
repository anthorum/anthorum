import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';

import 'property_field.dart';

/// Displays the editable properties of a table record, excluding its title.
class RecordProperties extends StatelessWidget {
  const RecordProperties({
    super.key,
    required this.columns,
    required this.values,
    required this.onChanged,
    this.onTyping,
    this.lockedReason,
    this.readOnly = false,
    this.onOpenUrl,
    this.includeFirst = false,
    this.columnValues,
    this.onCopy,
    this.onPickLink,
    this.onListChanged,
    this.fixedLinks,
    this.onEditRich,
    this.hidden = const {},
    this.details = false,
    this.lines,
  });

  /// The details of a page: only fields with a value, as
  /// [PropertyField.detail] rows.
  final bool details;

  /// The separate values of a column that holds several, else null.
  final List<String>? Function(int column)? lines;

  final List<TableColumn> columns;
  final List<String> values;
  final void Function(int column, String text) onChanged;

  /// The text so far of a field that is still open, null once it is left.
  final void Function(int column, String? text)? onTyping;
  final String? lockedReason;
  final bool readOnly;
  final void Function(String url)? onOpenUrl;
  final bool includeFirst;
  final Iterable<String> Function(int column)? columnValues;

  /// Tapping a read-only value calls this with it (the peek of a file table).
  final void Function(String value)? onCopy;

  final Future<({String id, String title})?> Function(int column)? onPickLink;

  /// Called instead of [onChanged] for links and several values, see [PropertyField].
  final void Function(int column, String before, String after)? onListChanged;
  final Set<String> Function(int column)? fixedLinks;

  /// The editor of a rich note-table cell for [column] (its Typst source), or
  /// null when the column's value is plain text.
  final VoidCallback? Function(int column)? onEditRich;

  /// Names of columns shown elsewhere, left out here.
  final Set<String> hidden;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var index = includeFirst ? 0 : 1; index < columns.length; index++)
        // An empty link field stays when it can be filled through the picker.
        if (!hidden.contains(columns[index].name) &&
            (!details ||
                (index < values.length && values[index].trim().isNotEmpty)) &&
            (!hidesEmptyField(
                  columns[index],
                  index < values.length ? values[index] : '',
                  readOnly:
                      readOnly ||
                      columns[index].readOnly ||
                      lockedReason != null,
                ) ||
                (onPickLink != null &&
                    columns[index].type == ColumnType.entity &&
                    !(readOnly ||
                        columns[index].readOnly ||
                        lockedReason != null))))
          PropertyField(
            key: ValueKey(columns[index].name),
            detail: details,
            lines: lines?.call(index),
            onOpenValue: onOpenUrl == null
                ? null
                : (value) => onOpenUrl!(
                    columns[index].type == ColumnType.email
                        ? 'mailto:$value'
                        : value,
                  ),
            column: columns[index],
            columnValues: columnValues?.call(index),
            // A rich cell is never typed over as plain text: a tap opens its source.
            onCopy: _rich(index) == null ? onCopy : (_) => _rich(index)!(),
            value: index < values.length ? values[index] : '',
            onChanged: (text) => onChanged(index, text),
            onTyping: onTyping == null
                ? null
                : (text) => onTyping!(index, text),
            readOnly:
                readOnly ||
                columns[index].readOnly ||
                lockedReason != null ||
                _rich(index) != null,
            lockedReason: lockedReason,
            onPickLink: onPickLink == null ? null : () => onPickLink!(index),
            onListChanged: onListChanged == null
                ? null
                : (before, after) => onListChanged!(index, before, after),
            fixedLinks: fixedLinks?.call(index) ?? const {},
            onOpen: onOpenUrl == null
                ? null
                : () {
                    final value = index < values.length ? values[index] : '';
                    onOpenUrl!(
                      columns[index].type == ColumnType.email
                          ? 'mailto:$value'
                          : value,
                    );
                  },
          ),
    ],
  );

  VoidCallback? _rich(int index) =>
      readOnly || columns[index].readOnly || lockedReason != null
      ? null
      : onEditRich?.call(index);
}
