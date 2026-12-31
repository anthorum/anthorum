import 'nextcloud_sync.dart';

enum SyncStatusKind {
  vaultClosed,
  storageUnavailable,
  desktopManaged,
  notConfigured,

  /// No Nextcloud, but the vault syncs with paired devices (P2P).
  devicesOnly,
  syncing,

  /// The last try failed and the next waits: shown as failed, because a pause
  /// is what a person sets on the Devices page.
  paused,

  /// A big sync waits until the person has seen what it would do.
  review,
  conflicts,

  /// A page differs from the server, and a paired device can say which text is
  /// the later one ([SyncConflict.waitsFor]).
  waitsForDevice,
  ready,
  upToDate,
  synced,
}

SyncStatusKind syncStatusKind({
  required bool vaultOpen,
  required bool storageHealthy,
  required bool cloudConfigured,
  required bool desktopManaged,
  required bool syncing,
  required String? error,
  required int conflicts,
  required SyncResult? result,
  int pairedDevices = 0,
  int reviews = 0,
  int waiting = 0,
}) {
  if (!vaultOpen) return SyncStatusKind.vaultClosed;
  if (!storageHealthy) return SyncStatusKind.storageUnavailable;
  if (desktopManaged) return SyncStatusKind.desktopManaged;
  // Above `syncing` deliberately. syncNow clears syncError as it starts, so an
  // error present while a sync is in flight is a *fresh* one — a resolve that
  // just failed, say — and ranking the spinner above it meant it was never
  // rendered at all. A failure the user cannot see is indistinguishable from a
  // button that did nothing.
  if (error != null) return SyncStatusKind.paused;
  if (reviews > 0) return SyncStatusKind.review;
  // Two texts wait for the person: a running sync does not settle that, and
  // another program can cause it in a vault that syncs with nothing.
  if (conflicts > 0) return SyncStatusKind.conflicts;
  // Still above `notConfigured`: during first-run setup the config is a draft
  // while its sync is already running (see the test named for it).
  if (syncing) return SyncStatusKind.syncing;
  if (!cloudConfigured) {
    return pairedDevices == 0
        ? SyncStatusKind.notConfigured
        : SyncStatusKind.devicesOnly;
  }
  if (waiting > 0) return SyncStatusKind.waitsForDevice;
  if (result == null) return SyncStatusKind.ready;
  final changed =
      result.uploaded +
      result.downloaded +
      result.deletedLocal +
      result.deletedRemote +
      result.renamed;
  return changed == 0 ? SyncStatusKind.upToDate : SyncStatusKind.synced;
}

String syncStatusTitle(
  SyncStatusKind kind, {
  int conflicts = 0,
  int waiting = 0,
}) => switch (kind) {
  SyncStatusKind.vaultClosed => 'Vault not open',
  SyncStatusKind.storageUnavailable => 'Folder access unavailable',
  SyncStatusKind.desktopManaged => 'Nextcloud Desktop',
  SyncStatusKind.notConfigured => 'Only on this device',
  SyncStatusKind.devicesOnly => 'Syncing with paired devices',
  SyncStatusKind.syncing => 'Syncing…',
  SyncStatusKind.paused => 'Sync failed',
  SyncStatusKind.review => 'A big sync waits for you',
  SyncStatusKind.conflicts =>
    '$conflicts ${conflicts == 1 ? 'conflict needs' : 'conflicts need'} review',
  SyncStatusKind.waitsForDevice =>
    '$waiting ${waiting == 1 ? 'page waits' : 'pages wait'} for a paired device',
  SyncStatusKind.ready => 'Ready to sync',
  SyncStatusKind.upToDate => 'Up to date',
  SyncStatusKind.synced => 'Synced',
};

String? syncStatusAction(SyncStatusKind kind) => switch (kind) {
  SyncStatusKind.devicesOnly || SyncStatusKind.waitsForDevice => 'Devices',
  SyncStatusKind.paused => 'Retry',
  SyncStatusKind.review => 'Check',
  SyncStatusKind.conflicts => 'Review',
  SyncStatusKind.ready ||
  SyncStatusKind.upToDate ||
  SyncStatusKind.synced => 'Sync now',
  _ => null,
};

/// The short word shown beside the sync icon on wide windows, so where a
/// note lives is visible without a tooltip (desktop persona round
/// 2026-12-17).
String syncStatusBadge(
  SyncStatusKind kind, {
  int conflicts = 0,
  int waiting = 0,
}) => switch (kind) {
  SyncStatusKind.notConfigured => 'Only on this device',
  SyncStatusKind.devicesOnly => 'Syncs with devices',
  SyncStatusKind.upToDate || SyncStatusKind.synced => 'Saved to Nextcloud',
  SyncStatusKind.ready => 'Not synced yet',
  _ => syncStatusTitle(kind, conflicts: conflicts, waiting: waiting),
};
