import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/nextcloud_sync/conflict_choice.dart';
import 'package:anthorum_core/scanner.dart';

/// The real record that motivated this: on the A24 at 02:47,
/// `daily/2026-08-21.typ` was local 184 bytes against remote 221 — the remote
/// being local plus the appended line "today we will play concert with Flor".
/// The dialog preselected keep-local unconditionally, so accepting the default
/// would have silently deleted that line.
void main() {
  const base = '#import "/_system/tylog.typ" as tylog\n\n= 2026-08-21\n';
  const extended = '$base\ntoday we will play concert with Flor\n';

  group('passages appended on two devices', () {
    const paper = '$base\n= Marked passages';
    const p1 = Passage(id: 'p1', page: 1, quote: 'first quote');
    const p2 = Passage(id: 'p2', page: 2, quote: 'second quote');

    test('independent passage appends require an explicit choice', () {
      final local = appendPassage(paper, p1);
      final remote = appendPassage(paper, p2);
      final shape = conflictShape(local: local, remote: remote);
      expect(shape, ConflictShape.diverged);
      expect(defaultResolution(shape), isNull);
    });

    test('a passage already present on remote is a safe local superset', () {
      final remote = appendPassage(paper, p2);
      final local = appendPassage(remote, p1);
      expect(
        conflictShape(local: local, remote: remote),
        ConflictShape.localSuperset,
      );
    });
  });

  group('conflictShape', () {
    test('identical bytes', () {
      expect(conflictShape(local: base, remote: base), ConflictShape.identical);
    });

    test('an append on either side is a superset, not a disagreement', () {
      expect(
        conflictShape(local: extended, remote: base),
        ConflictShape.localSuperset,
      );
      expect(
        conflictShape(local: base, remote: extended),
        ConflictShape.remoteSuperset,
      );
    });

    test('independent edits diverge', () {
      expect(
        conflictShape(local: '${base}local line\n', remote: '${base}other\n'),
        ConflictShape.diverged,
      );
    });

    test('a missing or binary side cannot be compared', () {
      expect(
        conflictShape(local: base, remote: null),
        ConflictShape.incomparable,
      );
      expect(
        conflictShape(local: null, remote: null),
        ConflictShape.incomparable,
      );
    });
  });

  group('defaultResolution', () {
    test('offers the superset, never the side that would lose a line', () {
      expect(
        defaultResolution(ConflictShape.remoteSuperset),
        SyncConflictResolution.keepRemote,
      );
      expect(
        defaultResolution(ConflictShape.localSuperset),
        SyncConflictResolution.keepLocal,
      );
    });

    test('the A24 record no longer defaults to destroying the newer side', () {
      final shape = conflictShape(local: base, remote: extended);
      expect(defaultResolution(shape), SyncConflictResolution.keepRemote);
      expect(defaultResolution(shape), isNot(SyncConflictResolution.keepLocal));
    });

    test('forces an explicit choice wherever a default could discard data', () {
      expect(defaultResolution(ConflictShape.diverged), isNull);
      expect(defaultResolution(ConflictShape.incomparable), isNull);
    });

    test('identical content may default — either choice is lossless', () {
      expect(defaultResolution(ConflictShape.identical), isNotNull);
    });
  });

  group('a deleted remote is never shown as a version to keep', () {
    // _markConflictRemoteDeleted keeps remoteSnapshot as evidence. Showing
    // those bytes as "the Nextcloud version" made the dialog offer the
    // strictly-worse outcome as the safe one: shape reads remoteSuperset,
    // defaultResolution preselects keepRemote, the hint promises "loses
    // nothing" - and the resolve deletes the local file.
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
      expect(
        conflictRemoteBytesToShow(deletedRemote(), utf8.encode(extended)),
        isNull,
      );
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

    test('so it can never be preselected as the lossless side', () {
      // The exact destructive combination: local is a strict prefix of the
      // deleted remote's last known content.
      final shown = conflictRemoteBytesToShow(
        deletedRemote(),
        utf8.encode(extended),
      );
      final shape = conflictShape(
        local: base,
        remote: shown == null ? null : utf8.decode(shown),
      );
      expect(shape, ConflictShape.incomparable);
      expect(
        defaultResolution(shape),
        isNull,
        reason: 'deleting the local file must never be the default',
      );
    });
  });

  group('conflictSideLabel', () {
    test('describes each side against the other, not in raw bytes', () {
      expect(
        conflictSideLabel(
          ConflictShape.remoteSuperset,
          isLocal: false,
          text: extended,
          byteLength: 221,
        ),
        contains('plus more'),
      );
      expect(
        conflictSideLabel(
          ConflictShape.remoteSuperset,
          isLocal: true,
          text: base,
          byteLength: 184,
        ),
        contains('Missing what the other side added'),
      );
    });

    test('a deleted side says so', () {
      expect(
        conflictSideLabel(
          ConflictShape.incomparable,
          isLocal: true,
          text: null,
          byteLength: null,
        ),
        'File deleted',
      );
    });
  });

  test('the diverged hint warns that something will be lost', () {
    expect(conflictShapeHint(ConflictShape.diverged), contains('lose changes'));
    expect(conflictShapeHint(ConflictShape.incomparable), isNull);
  });

  test('the hint and the other side are named for a paired device', () {
    expect(
      conflictShapeHint(ConflictShape.remoteSuperset, remote: 'Pixel 8'),
      startsWith('Pixel 8 has everything this device has'),
    );
    expect(
      conflictShapeHint(
        ConflictShape.remoteSuperset,
        remote: 'the other device',
      ),
      startsWith('The other device has everything'),
    );
    const peers = {'pixel': 'Pixel 8', 'mac': 'MacBook Air'};
    expect(
      conflictRemoteName(peerId: 'mac', cloudReady: true, peers: peers),
      'MacBook Air',
    );
    expect(
      conflictRemoteName(peerId: null, cloudReady: true, peers: peers),
      'Nextcloud',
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
