import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';

import '../constants.dart';
import '../../date_format.dart';
import 'property_field.dart';

/// A flat card showing a record title and its fields.
///
/// No outline or elevation; the list draws the hairline between records.
class RecordCard extends StatelessWidget {
  const RecordCard({
    super.key,
    this.label,
    required this.title,
    required this.fields,
    this.locked = false,
    this.selected = false,
    this.stacked = false,
    this.onTap,
    this.onLongPress,
    this.picture,
  });

  /// A small picture before the title.
  final Widget? picture;

  final String title;
  final String? label;
  final List<({TableColumn column, String value})> fields;
  final bool locked;
  final bool selected;

  /// Shows each field's value under its label.
  final bool stacked;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: ColoredBox(
        color: selected ? scheme.secondaryContainer : const Color(0x00000000),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kMinTapTarget),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: kSpace16,
              vertical: kSpace8,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (label != null)
                  Text(
                    label!,
                    key: const Key('record-card-label'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                Row(
                  children: [
                    if (selected) const Checkbox(value: true, onChanged: null),
                    if (picture case final picture?) ...[
                      picture,
                      const SizedBox(width: kSpace12),
                    ],
                    Expanded(
                      child: Text(
                        title.trim().isEmpty ? 'Untitled row' : title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: title.trim().isEmpty || locked
                              ? scheme.onSurfaceVariant
                              : null,
                        ),
                      ),
                    ),
                    if (locked)
                      Icon(
                        Icons.lock,
                        size: kIconSmall,
                        color: scheme.onSurfaceVariant,
                      ),
                  ],
                ),
                if (fields.isNotEmpty) const SizedBox(height: kSpace16),
                for (final f in fields)
                  if (!hidesEmptyField(
                    f.column,
                    f.value,
                    readOnly: locked || f.column.readOnly,
                  ))
                    PropertyField(
                      column: f.column,
                      value: f.value,
                      interactive: false,
                      readOnly: locked || f.column.readOnly,
                      showLock: !locked,
                      stacked: stacked,
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The second line of a [RecordRow]: the first two filled of [fields], without
/// their names, joined by " · ". An unchecked box says nothing.
String recordLine(List<({TableColumn column, String value})> fields) {
  final parts = <String>[];
  for (final (:column, :value) in fields) {
    final text = switch (column.type) {
      ColumnType.entity => [
        for (final l in entityLinks(value)) l.label ?? l.target,
      ].join(', '),
      ColumnType.multiSelect ||
      ColumnType.relation => splitMultiSelect(value).join(', '),
      ColumnType.checkbox =>
        const ['true', 'yes'].contains(value.toLowerCase()) ? column.title : '',
      ColumnType.date => switch (parseTableDate(value)) {
        final date? => dayMonthYear(date),
        null => value,
      },
      _ => value,
    }.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isNotEmpty) parts.add(text);
    if (parts.length == 2) break;
  }
  return parts.join(' · ');
}

/// The round picture before a [RecordRow]: the initials of [name] (people),
/// or [icon] when there is no name to take them from.
class RecordAvatar extends StatelessWidget {
  const RecordAvatar({super.key, required this.icon, this.name = ''});

  final IconData icon;
  final String name;

  /// First letters of the first and last word; a title such as "Dr." is
  /// not a name.
  static String initials(String name) {
    final words = [
      for (final word in name.split(RegExp(r'\s+')))
        if (!word.endsWith('.') &&
            RegExp(r'^[\p{L}\p{N}]', unicode: true).hasMatch(word))
          word,
    ];
    if (words.isEmpty) return '';
    return [
      words.first,
      if (words.length > 1) words.last,
    ].map((w) => String.fromCharCode(w.runes.first).toUpperCase()).join();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final letters = initials(name);
    return CircleAvatar(
      backgroundColor: scheme.primaryContainer,
      foregroundColor: scheme.onPrimaryContainer,
      child: letters.isEmpty
          ? Icon(icon, size: kIconSmall)
          : ExcludeSemantics(
              child: Text(
                letters,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: scheme.onPrimaryContainer,
                ),
              ),
            ),
    );
  }
}

/// One record in a list: a round picture, the title in one line and under it
/// [line]. Every field is in the record itself, which a tap opens.
class RecordRow extends StatelessWidget {
  const RecordRow({
    super.key,
    this.label,
    required this.title,
    this.line = '',
    required this.leading,
    this.locked = false,
    this.selected = false,
    this.onTap,
    this.onLongPress,
  });

  /// What kind of row this is, such as "Footer"; starts the second line.
  final String? label;
  final String title;
  final String line;
  final Widget leading;
  final bool locked;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final quiet = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return Semantics(
      selected: selected,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: ColoredBox(
          color: selected ? scheme.secondaryContainer : const Color(0x00000000),
          child: ConstrainedBox(
            // 40 dp of picture and 8 above and below.
            constraints: const BoxConstraints(
              minHeight: kMinTapTarget + kSpace8,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: kSpace16,
                vertical: kSpace8,
              ),
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: kMinTapTarget - kSpace8,
                    child: selected
                        ? const Checkbox(value: true, onChanged: null)
                        : leading,
                  ),
                  const SizedBox(width: kSpace16),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title.trim().isEmpty ? 'Untitled row' : title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: title.trim().isEmpty || locked
                                ? scheme.onSurfaceVariant
                                : null,
                          ),
                        ),
                        if (label != null || line.isNotEmpty)
                          Row(
                            children: [
                              if (label != null) ...[
                                Text(
                                  label!,
                                  key: const Key('record-card-label'),
                                  style: quiet,
                                ),
                                if (line.isNotEmpty) Text(' · ', style: quiet),
                              ],
                              Flexible(
                                child: Text(
                                  line,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: quiet,
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                  if (locked) ...[
                    const SizedBox(width: kSpace8),
                    Icon(
                      Icons.lock,
                      size: kIconSmall,
                      color: scheme.onSurfaceVariant,
                      semanticLabel: 'Locked',
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
