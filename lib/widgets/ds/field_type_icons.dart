import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';

import '../app_icons.dart';

/// Returns the icon associated with a table column type.
IconData fieldTypeIcon(ColumnType type, {bool locked = false}) {
  if (locked) return Icons.lock;
  return switch (type) {
    ColumnType.text => Icons.short_text,
    ColumnType.number => Icons.tag,
    ColumnType.date => Icons.event,
    ColumnType.checkbox => Icons.check_box,
    ColumnType.select => Icons.arrow_drop_down_circle,
    ColumnType.multiSelect => Icons.checklist,
    ColumnType.entity || ColumnType.relation => AppIcons.link,
    ColumnType.url => Icons.language,
    ColumnType.email => Icons.mail,
  };
}
