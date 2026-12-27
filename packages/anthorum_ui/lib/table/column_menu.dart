import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';

import '../ds/constants.dart';
import '../ds/dialogs.dart';
import '../ds/app_sheet.dart';
import '../ds/snack.dart';
import 'database_controller.dart';

/// Lists the columns; choosing one opens its [showColumnMenu].
Future<void> showColumnList(
  BuildContext context,
  DatabaseController controller,
) async {
  final columns = controller.data!.columns;
  final index = await showAppSheet<int>(
    context,
    isScrollControlled: true,
    builder: (sheet) => AppSheet(
      title: 'Columns',
      children: [
        for (var i = 0; i < columns.length; i++)
          ListTile(
            title: Text(columns[i].title),
            onTap: () => Navigator.pop(sheet, i),
          ),
      ],
    ),
  );
  if (index == null || !context.mounted) return;
  await showColumnMenu(context, controller, index);
}

/// Rename, add, delete or retype column [index] of an editable file table.
Future<void> showColumnMenu(
  BuildContext context,
  DatabaseController controller,
  int index,
) async {
  final column = controller.data!.columns[index];
  final action = await showAppSheet<String>(
    context,
    builder: (sheet) => AppSheet(
      title: column.title,
      children: [
        for (final (id, label) in const [
          ('rename', 'Rename column'),
          ('add', 'Add column'),
          ('delete', 'Delete column'),
          ('type', 'Change type'),
        ])
          ListTile(title: Text(label), onTap: () => Navigator.pop(sheet, id)),
      ],
    ),
  );
  if (action == null || !context.mounted) return;
  switch (action) {
    case 'type':
      final type = await showDialog<ColumnType>(
        context: context,
        builder: (dialog) => SimpleDialog(
          title: const Text('Change type'),
          children: [
            for (final type in ColumnType.values.where(
              (type) => type != ColumnType.entity,
            ))
              SimpleDialogOption(
                onPressed: () => Navigator.pop(dialog, type),
                child: Text(switch (type) {
                  ColumnType.multiSelect => 'Multi-select',
                  ColumnType.url => 'URL',
                  ColumnType.relation => 'Link to page',
                  _ => '${type.name[0].toUpperCase()}${type.name.substring(1)}',
                }),
              ),
          ],
        ),
      );
      if (type == null || !context.mounted) return;
      if (!await controller.setColumnType(index, type) && context.mounted) {
        showSnack(context, 'Could not change the type.');
      }
    case 'delete':
      final confirmed = await showConfirmDialog(
        context,
        title: 'Delete column?',
        message: 'The column "${column.name}" and its values are removed.',
        confirmLabel: 'Delete',
        destructive: true,
      );
      if (!confirmed || !context.mounted) return;
      final deleted = await controller.deleteColumn(index);
      if (context.mounted) _report(context, deleted);
    default:
      final rename = action == 'rename';
      final name = await _askName(
        context,
        rename ? 'Rename column' : 'Add column',
        rename ? column.name : '',
      );
      if (name == null || name.isEmpty || !context.mounted) return;
      final result = rename
          ? await controller.renameColumn(index, name)
          : await controller.addColumn(name);
      if (context.mounted) _report(context, result);
  }
}

/// A refused save is explained here; a file conflict has its own dialog.
void _report(BuildContext context, SaveResult result) {
  if (!context.mounted) return;
  switch (result) {
    case SaveResult.saved || SaveResult.changedOnDisk:
      break;
    case SaveResult.readOnly:
      showSnack(context, 'This table is read-only.');
    case SaveResult.failed:
      showSnack(context, 'Could not save. Check the column name.');
  }
}

Future<String?> _askName(BuildContext context, String title, String initial) {
  var name = initial;
  return showDialog<String>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (dialog, setState) => AlertDialog(
        title: Text(title),
        content: Semantics(
          label: title,
          child: TextFormField(
            initialValue: initial,
            autofocus: true,
            onChanged: (value) => setState(() => name = value),
            decoration: const InputDecoration(border: kFieldBorder),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: name.trim().isEmpty
                ? null
                : () => Navigator.pop(dialog, name.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
}
