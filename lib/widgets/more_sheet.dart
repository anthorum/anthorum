import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/constants.dart';

/// One row of More; null stands for a line between groups.
typedef MoreRow = ({
  IconData icon,
  String title,
  String? subtitle,

  /// How much waits behind it; nothing shows for 0.
  int count,
  VoidCallback open,
});

/// The More menu: what a person looks for when stuck first, then what has
/// something to show, then the vaults and settings. [rows] is asked again
/// whenever [changes] says so: the sheet can open before the vault does.
Future<void> showMoreSheet(
  BuildContext context, {
  required Listenable changes,
  required List<MoreRow?> Function() rows,
}) async {
  // Frame: main_more_sheet
  final open = await showAppSheet<VoidCallback>(
    context,
    isScrollControlled: true,
    // A few short rows: not the whole width of a computer's window.
    constraints: BoxConstraints(
      maxWidth: 640,
      maxHeight:
          MediaQuery.sizeOf(context).height -
          MediaQuery.viewPaddingOf(context).top,
    ),
    builder: (context) => ListenableBuilder(
      listenable: changes,
      builder: (context, _) => AppSheet(
        title: 'More',
        children: [
          for (final row in rows())
            if (row == null)
              const Divider(height: kSpace16)
            else
              AppTile(
                icon: row.icon,
                title: row.title,
                subtitle: row.subtitle,
                trailing: row.count == 0
                    ? null
                    : Badge(
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        textColor: Theme.of(context).colorScheme.onPrimary,
                        label: Text('${row.count}'),
                      ),
                onTap: () => Navigator.pop(context, row.open),
              ),
        ],
      ),
    ),
  );
  open?.call();
}
