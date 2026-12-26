import 'package:anthorum/rich_editor.dart';

import 'rich_editor_links_test.dart' as links;
import 'rich_editor_lists_test.dart' as lists;
import 'rich_editor_parse_test.dart' as parse;
import 'rich_editor_tables_test.dart' as tables;
import 'rich_editor_tasks_test.dart' as tasks;
import 'rich_editor_toolbar_test.dart' as toolbar;
import 'rich_editor_typing_test.dart' as typing;

/// Every test of the rich editor again, on the bounded editing window.
void main() {
  debugEnableEditorWindow = true;
  links.main();
  lists.main();
  parse.main();
  tables.main();
  tasks.main();
  toolbar.main();
  typing.main();
}
