/// The one question before a vault or shared space is deleted, and the Undo
/// after it (vault_bin.dart).
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/desktop.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/snack.dart';

import '../sync_paths.dart' show isNextcloudManagedVault;
import '../vault_bin.dart';
import '../vault_registry.dart';

/// The word that is typed, capitals and spaces around it not mattering.
const deleteWord = 'delete';

bool isDeleteWord(String typed) => typed.trim().toLowerCase() == deleteWord;

/// What the question says about deleting [entry]: what leaves this device,
/// what stays elsewhere and whether it can be put back. [pages] is null when
/// they could not be counted.
List<String> deleteVaultLines(
  VaultEntry entry, {
  required int? pages,
  required bool desktop,
  bool nextcloudFolder = false,
}) {
  final device = desktop ? 'computer' : 'phone';
  final devices = {
    for (final peer in entry.peers) peer.nodeId,
    for (final peer in entry.shareRecipients) peer.nodeId,
    if (entry.shareSource case final owner?) owner.nodeId,
  }.length;
  return [
    switch (pages) {
      null => 'Its pages and every file with them leave this $device.',
      1 => '1 page and every file with it leave this $device.',
      _ => '$pages pages and every file with them leave this $device.',
    },
    if (entry.storageKind != 'app-local')
      'The folder ${readableVaultLocation(entry.treeUri ?? entry.path)} goes, '
          'with everything in it.',
    if (nextcloudFolder)
      'Nextcloud syncs this folder, so it is removed from your server too.'
    else if (entry.cloud != null)
      'The copy on your server stays.',
    if (devices == 1) 'The other device keeps its copy.',
    if (devices > 1) 'The other devices keep their copies.',
    if (devices == 0 && entry.cloud == null && !nextcloudFolder)
      'There is no copy on another device or server that Anthorum knows of.',
    VaultBin.canHold(entry)
        ? 'It stays in Recently deleted for $deletedKeptDays days.'
        : 'It cannot be put back.',
  ];
}

/// Asks to type the word; true only for "Delete". A vault that holds another
/// one of [registry] is not deleted: it says why and what to do.
Future<bool> askDeleteVault(
  BuildContext context,
  VaultEntry entry, {
  VaultRegistry? registry,
}) async {
  final other = registry == null
      ? null
      : await VaultBin.inside(registry, entry);
  if (!context.mounted) return false;
  if (other != null) {
    // Frame: delete_vault_blocked
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('“${entry.name}” can\'t be deleted yet'),
        content: SingleChildScrollView(child: Text(holdsAnother(entry, other))),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    return false;
  }
  final desktop = isDesktopTarget(Theme.of(context).platform);
  final pages = await _countPages(entry);
  if (!context.mounted) return false;
  final typed = TextEditingController();
  final lines = deleteVaultLines(
    entry,
    pages: pages,
    desktop: desktop,
    nextcloudFolder:
        entry.storageKind == 'local-path' &&
        isNextcloudManagedVault(Directory(entry.path)),
  );
  return showConfirmDialog(
    context,
    title: 'Delete “${entry.name}”?',
    contentBuilder: (context) => SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: kSpace8,
        children: [
          Text(lines.join(' ')),
          const Text.rich(
            TextSpan(
              text: 'Type ',
              children: [
                TextSpan(
                  text: deleteWord,
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                TextSpan(text: ' to confirm.'),
              ],
            ),
          ),
          Semantics(
            label: 'Type delete to confirm',
            child: TextField(
              key: const ValueKey('delete-vault-word'),
              controller: typed,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(border: kFieldBorder),
            ),
          ),
        ],
      ),
    ),
    confirmChanges: typed,
    canConfirm: () => isDeleteWord(typed.text),
    confirmLabel: 'Delete',
    cancelLabel: 'Keep it',
    destructive: true,
  );
}

Future<int?> _countPages(VaultEntry entry) async {
  try {
    final files = await entry.storage.list(recursive: true);
    return files
        .where(
          (file) =>
              !file.isDirectory &&
              file.path.endsWith('.typ') &&
              !file.path.startsWith('_') &&
              !file.path.startsWith('.'),
        )
        .length;
  } catch (error, stack) {
    // The question is asked without a number.
    unawaited(AppLog.instance?.record('count pages', error, stack));
    return null;
  }
}

/// After a deletion that went to the bin: says where it is and offers Undo.
/// [onBack] runs once it is back.
void offerUndoDelete(
  BuildContext context,
  VaultRegistry registry,
  DeletedVault gone, {
  FutureOr<void> Function()? onBack,
}) {
  showUndoSnack(
    context,
    'Deleted “${gone.name}” · it stays in Recently deleted for '
    '$deletedKeptDays days',
    () => unawaited(
      guarded(context, 'put ${gone.name} back', () async {
        await VaultBin.of(registry).putBack(registry, gone);
        await onBack?.call();
        // The screen stays where it was: without this nothing says it worked.
        if (context.mounted) showSnack(context, '“${gone.name}” is back');
        return true;
      }),
    ),
    duration: const Duration(seconds: 10),
  );
}
