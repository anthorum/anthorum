import 'dart:convert';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:flutter_test/flutter_test.dart';

/// Who wins when both sides changed a record that an agent writes.
void main() {
  const path = 'notes/records/news/item-1.typ';
  List<int> record({String? owner, List<String> times = const []}) =>
      utf8.encode(
        '#tylog.record(("title": "Item"'
        '${owner == null ? '' : ', "owner": "$owner"'}'
        '${[for (final time in times) ', "seen": "$time"'].join()}))\n',
      );

  bool fromServer(List<int> local, List<int> remote, [String at = path]) =>
      agentRecordFromServer(local: local, remote: remote, path: at);

  test("a record both copies give to one agent takes the server's copy", () {
    expect(fromServer(record(owner: 'desk'), record(owner: 'desk')), isTrue);
  });

  test('a record a person took over, or gave away, still asks', () {
    expect(fromServer(record(), record(owner: 'desk')), isFalse);
    expect(fromServer(record(owner: 'desk'), record()), isFalse);
    expect(fromServer(record(), record()), isFalse);
    expect(fromServer(record(owner: 'desk'), record(owner: 'lab')), isFalse);
  });

  test('a page outside the records still asks, whatever it says', () {
    final page = record(owner: 'desk');
    expect(fromServer(page, page, 'notes/plan.typ'), isFalse);
    expect(fromServer(page, page, 'notes/records/news/item-1.json'), isFalse);
  });

  test('without a server the copy with the latest time in it stays', () {
    SyncConflictResolution newer(List<String> mine, List<String> theirs) =>
        newerAgentRecord(
          local: record(times: mine),
          remote: record(times: theirs),
        );
    const early = '2026-10-01T09:00:00Z', late = '2026-10-02T09:00:00Z';
    expect(newer([early, late], [early]), SyncConflictResolution.keepLocal);
    expect(newer([early], [late]), SyncConflictResolution.keepRemote);
    // The same moment, written with another offset, is not newer.
    expect(
      newer(['2026-10-01T10:00:00+01:00'], [early]),
      SyncConflictResolution.keepRemote,
    );
    expect(newer([early], []), SyncConflictResolution.keepLocal);
    expect(newer([], []), SyncConflictResolution.keepRemote);
  });
}
