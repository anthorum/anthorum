import 'package:anthorum_ui/ds/guarded.dart';
import 'package:material_ui/material_ui.dart';

/// Copy, Cut and Paste of the editor's own menu. A page that is only read has
/// no Cut and no Paste, and a clipboard that refuses is told.
List<ContextMenuButtonItem> clipboardItems(
  BuildContext context, {
  required bool selected,
  required bool readOnly,
  required VoidCallback hideMenu,
  required Future<void> Function() copy,
  required Future<void> Function() cut,
  required Future<void> Function() paste,
}) {
  ContextMenuButtonItem item(
    ContextMenuButtonType type,
    String doing,
    Future<void> Function() run,
  ) => ContextMenuButtonItem(
    type: type,
    onPressed: () {
      hideMenu();
      guarded(context, doing, run);
    },
  );
  return [
    if (selected) item(ContextMenuButtonType.copy, 'copy the text', copy),
    if (selected && !readOnly)
      item(ContextMenuButtonType.cut, 'cut the text', cut),
    if (!readOnly) item(ContextMenuButtonType.paste, 'paste the text', paste),
  ];
}
