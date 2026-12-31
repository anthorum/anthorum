import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/sync_status.dart';

void main() {
  SyncStatusKind kind({
    int paired = 0,
    int conflicts = 0,
    int reviews = 0,
    int waiting = 0,
    SyncResult? result,
    bool cloud = false,
  }) => syncStatusKind(
    vaultOpen: true,
    storageHealthy: true,
    cloudConfigured: cloud,
    desktopManaged: false,
    syncing: false,
    error: null,
    conflicts: conflicts,
    result: result,
    pairedDevices: paired,
    reviews: reviews,
    waiting: waiting,
  );

  test('a vault synced only with paired devices is not "not connected"', () {
    expect(kind(), SyncStatusKind.notConfigured);
    expect(kind(paired: 1), SyncStatusKind.devicesOnly);
    expect(
      syncStatusTitle(SyncStatusKind.devicesOnly),
      'Syncing with paired devices',
    );
    expect(syncStatusAction(SyncStatusKind.devicesOnly), 'Devices');
  });

  test('peer conflicts still surface without Nextcloud', () {
    expect(kind(paired: 1, conflicts: 2), SyncStatusKind.conflicts);
  });

  test('with Nextcloud configured, peers change nothing', () {
    expect(kind(paired: 1, cloud: true), SyncStatusKind.ready);
  });

  test('while a big sync waits the status never says synced', () {
    final waiting = kind(cloud: true, reviews: 1);
    expect(waiting, SyncStatusKind.review);
    expect(syncStatusBadge(waiting), 'A big sync waits for you');
    expect(syncStatusAction(waiting), 'Check');
  });

  test(
    'while a page waits for a paired device the status never says synced',
    () {
      for (final uploaded in [0, 1]) {
        final waits = kind(
          cloud: true,
          paired: 1,
          waiting: 1,
          result: SyncResult(
            trigger: 'manual',
            uploaded: uploaded,
            downloaded: 0,
            skipped: 0,
            conflicts: 0,
            remoteCount: 1,
          ),
        );
        expect(waits, SyncStatusKind.waitsForDevice);
        expect(
          syncStatusBadge(waits, waiting: 1),
          '1 page waits for a paired device',
        );
        expect(
          syncStatusTitle(waits, waiting: 2),
          '2 pages wait for a paired device',
        );
      }
      expect(
        kind(cloud: true, waiting: 1, conflicts: 1),
        SyncStatusKind.conflicts,
      );
    },
  );
}
