import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';

import '../constants.dart';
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
