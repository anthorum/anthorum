import 'package:anthorum_ui/table/list_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The labels of the open menu: rows of a popup, or of the sheet a phone shows.
List<String> openMenuLabels(WidgetTester tester) => [
  for (final item in tester.widgetList<PopupMenuItem<ListAction>>(
    find.byType(PopupMenuItem<ListAction>),
  ))
    item.value!.label,
  for (final sheet in tester.widgetList<ListActionsSheet>(
    find.byType(ListActionsSheet),
  ))
    for (final action in sheet.actions) action.label,
];
