import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/sync_status.dart';

void main() {
  SyncStatusKind kind({
    int paired = 0,
    int conflicts = 0,
    bool cloud = false,
  }) => syncStatusKind(
    vaultOpen: true,
    storageHealthy: true,
    cloudConfigured: cloud,
    desktopManaged: false,
    syncing: false,
    error: null,
    conflicts: conflicts,
    result: null,
    pairedDevices: paired,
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
}
