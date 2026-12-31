import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/p2p/sync_attention.dart';
import 'package:anthorum/p2p/sync_overview.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.utc(2026, 12, 24, 12);

PeerEntry _peer(String id, String name, {Duration? ago, Duration? paired}) =>
    PeerEntry(
      nodeId: id,
      name: name,
      pairedAt: _now.subtract(paired ?? const Duration(days: 30)),
      lastSyncAt: ago == null ? null : _now.subtract(ago),
    );

SyncOverview _data(
  List<PeerEntry> peers, {
  Map<String, Map<String, String>> errors = const {},
  List<String> pausedDevices = const [],
  List<PendingVaultOffer> offers = const [],
}) => SyncOverview.build(
  [VaultEntry(id: 'journal', name: 'Journal', path: '/j', peers: peers)],
  activeId: 'journal',
  errors: errors,
  pausedDevices: pausedDevices,
  offers: offers,
);

void main() {
  test('nothing to do is an empty list', () {
    final data = _data([_peer('a', 'Tablet', ago: const Duration(hours: 1))]);
    expect(syncAttention(data, now: _now), isEmpty);
  });

  test('items come in the order of the kinds', () {
    final data = _data(
      [
        _peer('a', 'Tablet', ago: const Duration(days: 8)),
        _peer('b', 'Laptop', paired: const Duration(days: 40)),
        _peer('c', 'Laptop', ago: const Duration(hours: 1)),
      ],
      errors: {
        'journal': {'c': 'Disk full.'},
      },
      offers: [
        PendingVaultOffer(
          from: 'a',
          fromName: 'Tablet',
          vaultName: 'Recipes',
          offeredAt: _now,
        ),
      ],
    );
    final items = syncAttention(
      data,
      bigSyncs: const {'journal'},
      conflicts: const {'journal': 2},
      skippedNames: const ['a?.typ'],
      storageHealthy: false,
      now: _now,
    );
    expect(items.map((item) => item.kind), SyncAttentionKind.values);
    expect(items[1].title, '2 conflicts in Journal');
    expect(items[2].nodeId, 'c');
    expect(items.last.nodeId, 'b');
  });

  test('new and paused devices are left alone', () {
    final data = _data(
      [
        _peer('a', 'Tablet', paired: const Duration(minutes: 30)),
        _peer('b', 'Laptop', ago: const Duration(days: 8)),
      ],
      pausedDevices: ['b'],
    );
    expect(syncAttention(data, now: _now), isEmpty);
  });

  test('a conflict held by the other device says where to settle it', () {
    final data = _data([_peer('a', 'Tablet', ago: const Duration(hours: 1))]);
    final item = syncAttention(
      data,
      peerConflicts: const {
        'journal': {'a': 1, 'gone': 3},
      },
      now: _now,
    ).single;
    expect(item.kind, SyncAttentionKind.conflicts);
    expect(item.title, '1 conflict in Journal');
    expect(item.detail, 'Open Anthorum on Tablet to choose what to keep.');
    expect(item.nodeId, 'a');
  });

  test('a file two devices wait for counts once', () {
    final data = SyncOverview.build(
      [
        VaultEntry(
          id: 'journal',
          name: 'Journal',
          path: '/j',
          peers: [_peer('a', 'Tablet'), _peer('b', 'Laptop')],
        ),
      ],
      activeId: 'journal',
      waiting: const {
        'journal': {
          'a': {'notes/x.typ', 'notes/y.typ'},
          'b': {'notes/x.typ'},
        },
      },
    );
    expect(data.devices.map((d) => d.pending), [1, 2]);
    expect(data.filesWaiting(), 2);
  });

  test('a big sync comes first and says where to look', () {
    final data = _data([_peer('a', 'Tablet', ago: const Duration(hours: 1))]);
    final here = syncAttention(
      data,
      bigSyncs: const {'journal'},
      conflicts: const {'journal': 2},
      now: _now,
    );
    expect(here.first.kind, SyncAttentionKind.bigSync);
    expect(here.first.title, 'A big sync waits in Journal');
    expect(here.first.nodeId, isNull);
    final there = syncAttention(
      data,
      peerReviews: const {
        'journal': {'a': 1},
      },
      now: _now,
    );
    expect(
      there.single.detail,
      'Open Anthorum on Tablet to see what would change.',
    );
  });
}
