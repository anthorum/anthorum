part of '../app_mobile.dart';

Widget namespaceImportDialog(
  BuildContext context,
  NamespacePlan plan,
) => AlertDialog(
  title: const Text('Migrate imported namespace titles'),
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

extension _VaultImportFlow on _HomeScreenState {
  Future<void> _importVault() async {
    if (dirty && !await _save(syncAfter: false)) return;
    final opened = vault;
    if (!mounted || opened == null) return;

    final source = await _pickVaultImportSource();
    if (source == null || !mounted || vault != opened) return;

    var dialect = detectVaultDialect(
      hasObsidianDir: await source.exists('.obsidian'),
      hasLogseqDir: await source.exists('logseq'),
      hasJournalsDir: await source.exists('journals'),
    );
    if (dialect.isEmpty) {
      dialect = await _chooseVaultDialect() ?? '';
    }
    if (dialect.isEmpty || !mounted || vault != opened) return;

    final activeEntry = _activeRegistryEntry;
    if (activeEntry == null) return;
    final db = await _databaseForVault(activeEntry);
    if (db == null) return;
    final VaultImportReport report;
    try {
      report = await _withImportProgress(
        'Importing vault',
        (message, cancelled) => importVault(
          opened: opened,
          source: source,
          dialect: dialect,
          database: db,
          notes: index?.notes ?? const [],
          onProgress: (text) => message.value = text,
          cancelled: cancelled,
        ),
        canCancel: true,
      );
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('vault import', error, stack));
      if (mounted) showSnack(context, importErrorText(error));
      return;
    }
    if (!mounted || vault != opened) return;

    final writtenPaths = report.writtenPaths;
    await workspace.refreshIndex(updateStatus: false, always: true);
    if (!mounted || vault != opened) return;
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
      if (!mounted || vault != opened) return;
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
        report.details.add('Namespace migration stopped: $error');
      }
    }
    _queueCloudSync();
    _rebuild(
      () => status = report.complete
          ? 'Vault import: ${report.notes} notes'
          : 'Vault import paused: ${report.notes} notes',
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
          'Anthorum needs access to one folder to read and convert your notes. '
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
                Text('Journals appended: ${report.appended}'),
                Text('Files skipped-empty: ${report.skippedEmpty}'),
                Text('Unchanged (skipped): ${report.unchanged}'),
                Text('Changed (imported as copy): ${report.changedCopies}'),
                Text('Assets copied: ${report.assetsCopied}'),
                Text('Assets skipped: ${report.assetsSkipped}'),
                Text('Assets missing: ${report.assetsMissing}'),
                Text('Unresolved wikilinks: ${report.unresolvedWikilinks}'),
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
