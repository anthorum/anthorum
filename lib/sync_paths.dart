/// Which paths of a vault sync, and what each path holds.
library;

import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show groupLastSentPath, groupMePath;
import 'package:anthorum_core/maintenance.dart' show isSafBackupPath;
import 'package:anthorum_core/sync_paths.dart' as sync_paths;

import 'vault.dart';

bool isSyncInternalPath(String path) =>
    !isSyncableVaultPath(path) ||
    path.startsWith('.anthorum/') ||
    path.startsWith('.tylog/') ||
    path.startsWith('_index/') ||
    path.contains('.remote-conflict-') ||
    path.endsWith('.tmp') ||
    isOwnGroupPath(path) ||
    isSafBackupPath(path);

/// Who uses this device and the changes file it sent last. They stay on the
/// device, on a server too: two people can sync one shared box through one
/// shared folder, and each must stay who they are.
bool isOwnGroupPath(String path) =>
    path == groupMePath || path == groupLastSentPath;

/// What each member of a group space keeps for themselves: who they are, what
/// was agreed and which changes were seen (docs/sharing.md, Group spaces).
/// Two paired devices are two people as a rule, so it stays on each of them.
/// Devices that share one server folder hold the same pages, so they share
/// what was agreed and seen, but not [isOwnGroupPath].
bool isGroupMemberPath(String path) => path.startsWith('_system/group/');

bool isMachineRevisionPath(String path) =>
    path.startsWith('_system/revisions/') && path.endsWith('.json');

/// A path holding a regenerable cache rather than anything a user wrote.
///
/// Index donors are the only such thing inside the sync allowlist. They matter
/// here because the two halves of the donor mechanism disagree by design:
/// `pruneUnusable` deletes a donor this build cannot read, and the sync engine
/// cannot tell that deletion from a user deleting a file. When a schema bump
/// crosses with the publishing device republishing — exactly what happened on
/// the P30 at 15:47 with `_system/index/cli-7e1afd3ac405.json` — the two race
/// and produce a conflict over a cache file, which is nobody's idea of
/// something to review.
///
/// Nothing is lost by taking the remote copy: a donor is derived data, and the
/// worst case is that this device prunes it again on the next scan.
bool isRegenerableCachePath(String path) =>
    path.startsWith('_system/index/') && path.endsWith('.json');

// The leftover predicates and the sweep itself now live in anthorum_core, beside
// the maintenance routine that runs them, so the CLI sweeps too. Notes kept
// there: a `.tmp` that outlives its rename is dead weight nothing will ever
// look at again (three were sitting in the live vault, the oldest three weeks
// old, two of them whole articles that never landed), and the forked-lock
// pattern is matched exactly rather than generalised to "anything with (n)" —
// `Report (1).typ` is perfectly ordinary user content and a broader sweep would
// delete notes.

/// This device's own bookkeeping inside the syncable `_system/` tree: reading
/// progress (rewritten on every note open) and the index donor (rewritten
/// after every scan). Both are per-device by path, so uploading one tells us
/// only that *we* wrote it — never that the vault's content moved.
///
/// Worker heartbeats (`_system/workers/<host>.json`) are the same kind: the
/// Mac worker rewrites its file every minute, and counting that as content
/// made every phone poll sync and rescan the whole vault.
bool isDeviceScopedVaultPath(String path) =>
    path.startsWith('_system/reading/') ||
    path.startsWith('_system/workers/') ||
    // Rewritten by every healer run.
    path == '_system/heal/last-run.json' ||
    isGroupMemberPath(path) ||
    path.startsWith('${Vault.indexDonorsPath}/');

bool isSyncableVaultPath(String path) => sync_paths.isSyncableVaultPath(path);

bool isNextcloudManagedVault(
  Directory vault, {
  Map<String, String>? environment,
  bool? desktop,
}) {
  if (!(desktop ?? (Platform.isMacOS || Platform.isLinux))) return false;
  final home = (environment ?? Platform.environment)['HOME'];
  if (home == null) return false;
  // Only macOS and Linux reach here in the app, so paths are POSIX. A test on
  // a Windows host would get the working directory prefixed by `absolute`.
  final path = vault.path.startsWith('/') ? vault.path : vault.absolute.path;
  return path == '$home/Nextcloud' ||
      path.startsWith('$home/Nextcloud/') ||
      (path.startsWith('$home/Library/CloudStorage/') &&
          path
              .substring('$home/Library/CloudStorage/'.length)
              .split('/')
              .first
              .toLowerCase()
              .contains('nextcloud'));
}

/// Whether a path holds text we may reason about line-wise.
bool isTextSyncPath(String path) => const {
  '.typ',
  '.yml',
  '.yaml',
  '.json',
  '.txt',
  '.md',
  '.csv',
}.any(path.toLowerCase().endsWith);
