import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../database/anthorum_database.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/progress_dialog.dart';
import 'package:anthorum_ui/error_text.dart';
import '../import/vault_import.dart';
import '../namespace_migration.dart';
import '../vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'home_flow.dart';

Widget namespaceImportDialog(
  BuildContext context,
  NamespacePlan plan,
) => AlertDialog(
  title: const Text('Turn titles like A/B into pages under pages'),
  content: SizedBox(
    width: 500,
    child: SingleChildScrollView(
      child: Text(
        [
          for (final c in plan.changes)
            '${c.existingId == null ? "Create" : "Update"}: ${c.fullPath} → ${c.newTitle}${c.parentPath == null ? "" : " (parent: ${c.parentPath})"}',
          for (final title in plan.skipped) 'Skipped: $title',
        ].join('\n'),
      ),
    ),
  ),
  actions: [
    TextButton(
      onPressed: () => Navigator.pop(context, false),
      child: const Text('Cancel'),
    ),
    if (plan.changes.isNotEmpty)
      FilledButton(
        onPressed: () => Navigator.pop(context, true),
        child: const Text('Apply'),
      ),
  ],
);

/// What [VaultImportFlow] needs from the home screen besides [HomeHost].
abstract interface class VaultImportHost implements HomeHost {
  VaultEntry? get activeRegistryEntry;

  Future<AnthorumDatabase?> databaseForVault(VaultEntry entry);
}

/// Brings another app's vault in.
class VaultImportFlow extends HomeFlow<VaultImportHost> {
  VaultImportFlow(super.home, {this.converter = convertNatively});

  /// Makes a page of a Markdown file; the native library's, but in a test.
  final VaultNoteConverter converter;

  Future<void> importVaultFolder() =>
      guarded(context, 'import the vault', _pickAndImportVault);

  Future<void> _pickAndImportVault() async {
    if (dirty && !await save(syncAfter: false)) return;
    final opened = vault;
    if (!context.mounted || opened == null) return;

    final source = await _pickVaultImportSource();
    if (source == null || !context.mounted || vault != opened) return;

    var dialect = detectVaultDialect(
      hasObsidianDir: await source.exists('.obsidian'),
      hasLogseqDir: await source.exists('logseq'),
      hasJournalsDir: await source.exists('journals'),
    );
    if (dialect.isEmpty) {
      dialect = await _chooseVaultDialect() ?? '';
    }
    if (dialect.isEmpty || !context.mounted || vault != opened) return;

    final activeEntry = home.activeRegistryEntry;
    if (activeEntry == null) return;
    final db = await home.databaseForVault(activeEntry);
    if (db == null || !context.mounted || vault != opened) return;
    var cancelled = false;
    final report = await withProgress(
      context,
      'Importing vault',
      (progress) => importVault(
        opened: opened,
        source: source,
        dialect: dialect,
        database: db,
        notes: index?.notes ?? const [],
        onProgress: (text) {
          if (!cancelled) progress.say(text);
        },
        cancelled: () => cancelled,
        converter: converter,
      ),
      onCancel: () => cancelled = true,
    );
    if (!context.mounted || vault != opened) return;

    final writtenPaths = report.writtenPaths;
    await workspace.refreshIndex(updateStatus: false, always: true);
    if (!context.mounted || vault != opened) return;
    if (dialect == 'logseq' && index != null && writtenPaths.isNotEmpty) {
      final notes = index!.notes.toList();
      final full = namespacePlan(notes);
      final importedIds = notes
          .where((n) => writtenPaths.contains(n.path))
          .map((n) => n.id)
          .toSet();
      final targets = full.changes
          .where((c) => importedIds.contains(c.existingId))
          .map((c) => c.fullPath.toLowerCase())
          .toList();
      final changes = full.changes
          .where(
            (c) => targets.any(
              (t) =>
                  t == c.fullPath.toLowerCase() ||
                  t.startsWith('${c.fullPath.toLowerCase()}/'),
            ),
          )
          .toList();
      final plan = NamespacePlan(changes, full.skipped);
      final confirmed = (changes.isNotEmpty || full.skipped.isNotEmpty)
          ? await showDialog<bool>(
              context: context,
              builder: (context) => namespaceImportDialog(context, plan),
            )
          : false;
      if (!context.mounted || vault != opened) return;
      try {
        if (confirmed == true) {
          await applyNamespacePlan(
            opened,
            notes,
            plan,
            mutate: workspace.mutateNote,
          );
          await workspace.waitForMutationRefresh();
          await workspace.refreshIndex(updateStatus: false, always: true);
        }
      } catch (error) {
        unawaited(AppLog.instance?.record('namespace titles', error, null));
        report.details.add(errorText(error, doing: 'change all titles'));
      }
    }
    queueCloudSync();
    rebuild(
      () => workspace.status = report.complete
          ? 'Vault import: ${report.notes} pages'
          : 'Vault import paused: ${report.notes} pages',
    );
    await _showVaultImportReport(report);
  }

  Future<VaultStorage?> _pickVaultImportSource() async {
    if (!Platform.isAndroid) {
      final path = await FilePicker.getDirectoryPath(
        dialogTitle: 'Choose Logseq or Obsidian vault',
      );
      return path == null ? null : LocalVaultStorage(Directory(path));
    }

    final allowed = await showConfirmDialog(
      context,
      title: 'Allow source vault access',
      message:
          'Anthorum needs access to one folder to read and convert your pages. '
          'Android will open its folder picker. Choose your Logseq or Obsidian '
          'vault, then tap “Use this folder”. Anthorum cannot access other folders.',
      confirmLabel: 'Choose folder',
      barrierDismissible: false,
    );
    if (!allowed || !mounted) return null;
    final selection = await AndroidTreeVaultStorage.pick();
    return selection == null
        ? null
        : AndroidTreeVaultStorage(uri: selection.uri, name: selection.name);
  }

  Future<String?> _chooseVaultDialect() => showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('What kind of vault is this?'),
      children: [
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, 'logseq'),
          child: const Text('Logseq'),
        ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, 'obsidian'),
          child: const Text('Obsidian'),
        ),
      ],
    ),
  );

  Future<void> _showVaultImportReport(VaultImportReport report) =>
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(vaultImportReportTitle(report.complete)),
          content: SizedBox(
            width: 560,
            child: ListView(
              shrinkWrap: true,
              children: [
                Text('Pages converted: ${report.pages}'),
                Text('Journals converted: ${report.journals}'),
                Text('Journals added to a day: ${report.appended}'),
                Text('Empty files, left out: ${report.skippedEmpty}'),
                Text('Unchanged, left out: ${report.unchanged}'),
                Text('Changed, imported as a copy: ${report.changedCopies}'),
                Text('Pictures and files copied: ${report.assetsCopied}'),
                Text(
                  'Pictures and files already here: ${report.assetsPresent}',
                ),
                Text('Pictures and files left out: ${report.assetsSkipped}'),
                Text('Pictures and files not found: ${report.assetsMissing}'),
                Text('Links with no page: ${report.unresolvedWikilinks}'),
                if (report.details.isNotEmpty) ...[
                  const Divider(),
                  for (final detail in report.details.take(50))
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.info_outline),
                      title: Text(detail),
                    ),
                ],
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Done'),
            ),
          ],
        ),
      );
}
