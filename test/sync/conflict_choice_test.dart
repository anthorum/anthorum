import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/nextcloud_sync/conflict_choice.dart';
import 'package:anthorum/nextcloud_sync/conflict_merge.dart';
import 'package:anthorum_core/scanner.dart';

/// The real record that motivated this: on the A24 at 02:47,
/// `daily/2026-08-21.typ` was local 184 bytes against remote 221 — the remote
/// being local plus the appended line "today we will play concert with Luna".
/// The dialog preselected keep-local unconditionally, so accepting the default
/// would have silently deleted that line. Now everything is kept by default.
void main() {
  const base = '#import "/_system/tylog.typ" as tylog\n\n= 2026-08-21\n';
  const extended = '$base\ntoday we will play concert with Luna\n';

  /// What saving does while nothing is unticked.
  SyncConflictResolution byDefault(String local, String remote) =>
      resolutionForText(
        mergeConflictBlocks(conflictBlocks(local, remote)),
        local: local,
        remote: remote,
      );

  group('passages appended on two devices', () {
    const paper = '$base\n= Marked passages';
    const p1 = Passage(id: 'p1', page: 1, quote: 'first quote');
    const p2 = Passage(id: 'p2', page: 2, quote: 'second quote');

    test('independent passage appends are both kept', () {
      final local = appendPassage(paper, p1);
      final remote = appendPassage(paper, p2);
      expect(byDefault(local, remote), SyncConflictResolution.merge);
      final merged = mergeConflictBlocks(conflictBlocks(local, remote));
      expect(merged, contains('first quote'));
      expect(merged, contains('second quote'));
    });

    test('a passage already present on remote is a safe local superset', () {
      final remote = appendPassage(paper, p2);
      final local = appendPassage(remote, p1);
      expect(byDefault(local, remote), SyncConflictResolution.keepLocal);
    });
  });

  group('what is saved while everything is ticked', () {
    test('identical copies are left as they are', () {
      expect(byDefault(base, base), SyncConflictResolution.keepLocal);
    });

    test('the superset, never the side that would lose a line', () {
      expect(byDefault(extended, base), SyncConflictResolution.keepLocal);
      expect(byDefault(base, extended), SyncConflictResolution.keepRemote);
    });

    test('independent edits are merged, not chosen between', () {
      expect(
        byDefault('${base}local line\n', '${base}other\n'),
        SyncConflictResolution.merge,
      );
    });
  });

  test('bytes that are not text are never decoded with replacements', () {
    expect(conflictText(utf8.encode('Olá\n')), 'Olá\n');
    expect(conflictText(const [0x4f, 0xe1, 0x0a]), isNull);
    expect(conflictText(null), isNull);
  });

  test('a page is named without its folder and extension', () {
    expect(conflictPageName('daily/2026-12-10.typ'), '2026-12-10');
    expect(conflictPageName('assets/map.png'), 'map.png');
  });

  group('a deleted remote is never shown as a version to keep', () {
    // _markConflictRemoteDeleted keeps remoteSnapshot as evidence. Showing
    // those bytes as "the Nextcloud version" made the dialog offer the
    // strictly-worse outcome as the safe one: the text looks like local plus
    // more, so keeping it looks lossless - and the resolve deletes the local
    // file.
    SyncConflict deletedRemote() => SyncConflict(
      id: 'c',
      path: 'notes/a.typ',
      recordPath: '.anthorum/conflicts/c.json',
      createdAt: DateTime.utc(2026),
      localExists: true,
      remoteExists: false,
      localSnapshot: '.anthorum/conflicts/c.local',
      remoteSnapshot: '.anthorum/conflicts/c.remote',
    );

    test('its snapshot bytes are withheld from the dialog', () {
      final shown = conflictRemoteBytesToShow(
        deletedRemote(),
        utf8.encode(extended),
      );
      expect(shown, isNull);
      // Without a text the screen asks for a side, with nothing preselected
      // (conflict_merge_test.dart, "a deleted side asks").
      expect(conflictText(shown), isNull);
    });

    test('a live remote still shows its snapshot', () {
      final live = SyncConflict(
        id: 'c',
        path: 'notes/a.typ',
        recordPath: '.anthorum/conflicts/c.json',
        createdAt: DateTime.utc(2026),
        localExists: true,
        remoteExists: true,
        remoteSnapshot: '.anthorum/conflicts/c.remote',
      );
      expect(conflictRemoteBytesToShow(live, utf8.encode(extended)), isNotNull);
    });
  });

  test('the other side is named for a paired device', () {
    const peers = {'pixel': 'Pixel 8', 'mac': 'MacBook Air'};
    expect(
      conflictRemoteName(peerId: 'mac', cloudReady: true, peers: peers),
      'MacBook Air',
    );
    expect(
      conflictRemoteName(peerId: null, cloudReady: true, peers: peers),
      'Nextcloud',
    );
    expect(
      conflictRemoteName(
        peerId: null,
        cloudReady: true,
        peers: peers,
        webDav: true,
      ),
      'the server',
    );
    // An untagged record on a device-only vault came from its one device.
    expect(
      conflictRemoteName(
        peerId: null,
        cloudReady: false,
        peers: const {'pixel': 'Pixel 8'},
      ),
      'Pixel 8',
    );
    expect(
      conflictRemoteName(peerId: null, cloudReady: false, peers: peers),
      'the other device',
    );
  });
}
