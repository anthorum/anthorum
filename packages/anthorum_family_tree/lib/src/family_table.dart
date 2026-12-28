import 'package:anthorum_core/table.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/database_view_store.dart';
import 'package:anthorum_ui/ds/app_icons.dart';

/// The people of a family tree, read for a table. Nothing is written: a
/// person is changed on their own page.
class FamilyTableSource implements TableSource {
  FamilyTableSource(this.data);

  final TableData data;

  @override
  Future<TableData> load() async => data;

  @override
  Future<SaveResult> save(TableChanges changes) async => SaveResult.readOnly;

  @override
  Future<String?> saveCopy(TableChanges changes) async => null;

  @override
  TableSettings get settings => const TableSettings();

  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

/// Whether the table of a family tree leaves people out.
bool familyTableSliced(DatabaseController table) =>
    table.rows.length < (table.data?.rows.length ?? 0);

// Surface: moreFamilyTree
// Frame: w64_family_table
/// The people of a family tree as a table, cards or a board by group, with
/// the search, filters, sorting and saved views of every other table. What it
/// leaves out fades in the tree ([FamilyView.only]).
class FamilyTablePage extends StatelessWidget {
  const FamilyTablePage({
    super.key,
    required this.title,
    required this.controller,
    required this.store,
    required this.pictureOf,
    this.onOpenPath,
  });

  final String title;
  final DatabaseController controller;
  final DatabaseViewStore store;

  /// The round picture of the person in a row; null when nobody has one.
  final Widget Function(int row)? pictureOf;
  final ValueChanged<String>? onOpenPath;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: DatabaseScreen(
        controller: controller,
        title: title,
        kind: 'person',
        icon: AppIcons.table,
        store: store,
        initialLayout: controller.view.id == 'all'
            ? ViewLayout.table
            : controller.view.layout,
        leading: const BackButton(),
        rowPicture: pictureOf,
        onOpenPath: onOpenPath,
      ),
    ),
  );
}
