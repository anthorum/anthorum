import 'package:anthorum_core/anthorum_core.dart';
import 'package:material_ui/material_ui.dart';

import '../usage_counter.dart';
import '../widgets/year_recap_page.dart';
import '../workspace_controller.dart';

/// Opens Your year: the notes of the open vault, counted.
Future<void> openYearRecap(
  BuildContext context,
  WorkspaceController workspace,
) async {
  final storage = workspace.vault?.storage;
  if (storage == null) return;
  final now = DateTime.now();
  final year = recapYear(now);
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => YearRecapPage(
        year: year,
        count: (onProgress) async {
          // Opened before the first scan is through: wait for the index.
          // Without connected vaults: those are not this person's writing.
          if (workspace.index == null) await workspace.refreshIndex();
          final pages = workspace.index;
          if (pages == null) throw StateError('The notes are not read yet');
          return (
            recap: await countYear(
              pages,
              year,
              today: now,
              read: (path) async {
                try {
                  return await storage.readText(path);
                } catch (_) {
                  return null;
                }
              },
              onProgress: onProgress,
            ),
            usage: await UsageCounter.instance.of(year),
          );
        },
      ),
    ),
  );
}
