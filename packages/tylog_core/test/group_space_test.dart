import 'dart:io';

import 'package:test/test.dart';
import 'package:tylog_core/tylog_core.dart';

void main() {
  final now = DateTime.utc(2026, 12, 15, 18);
  const space = GroupSpace(
    id: 'iade-ux-group',
    name: 'UX group project',
    members: [
      GroupMember(id: 'andre', name: 'Andre', transports: ['p2p', 'github']),
      GroupMember(id: 'ana', name: 'Ana', transports: ['file']),
      GroupMember(id: 'rui', name: 'Rui', transports: ['nextcloud']),
    ],
  );
  final dirs = <Directory>[];
  tearDown(() async {
    for (final d in dirs) {
      await d.delete(recursive: true);
    }
    dirs.clear();
  });

  Future<VaultStorage> member() async {
    final dir = await Directory.systemTemp.createTemp('group-');
    dirs.add(dir);
    final storage = LocalVaultStorage(dir);
    await storage.writeText('notes/plan.typ', '= Plan\n');
    await createGroupSpace(storage, space);
    return storage;
  }

  test('the record round-trips and unknown transports fall back', () {
    final parsed = GroupSpace.fromJson({
      ...space.toJson(),
      'members': [
        {
          'id': 'ana',
          'name': 'Ana',
          'transports': ['carrier-pigeon'],
        },
        {'id': 'Not An Id', 'name': 'x'},
      ],
    })!;
    expect(parsed.members.single.transports, ['file']);
    expect(GroupSpace.fromJson(space.toJson())!.members.length, 3);
  });

  test(
    'an edit travels by file and the same change twice applies once',
    () async {
      final andre = await member(), ana = await member();
      await andre.writeText('notes/plan.typ', '= Plan\n\nInterviews first.\n');
      await andre.writeText('notes/new.typ', '= New\n');
      final bundle = await buildGroupBundle(andre, memberId: 'andre', now: now);
      expect(bundle.changes.map((c) => c.path), [
        'notes/new.typ',
        'notes/plan.typ',
      ]);
      // Nothing left to send.
      expect(
        await pendingGroupChanges(andre, memberId: 'andre', now: now),
        isEmpty,
      );

      final first = await applyGroupBundle(ana, bundle.zip, now: now);
      expect(first.applied, ['notes/new.typ', 'notes/plan.typ']);
      expect(
        await ana.readText('notes/plan.typ'),
        contains('Interviews first'),
      );
      // The same bundle again, say over P2P after the file: nothing new.
      final second = await applyGroupBundle(ana, bundle.zip, now: now);
      expect(second.applied, isEmpty);
      expect(second.skipped.length, 2);
      // Received changes are agreed, so Ana sends nothing back.
      expect(
        await pendingGroupChanges(ana, memberId: 'ana', now: now),
        isEmpty,
      );
    },
  );

  test(
    'both edited the same file: keep both, and the copy stays home',
    () async {
      final andre = await member(), ana = await member();
      await andre.writeText('notes/plan.typ', '= Plan\n\nAndre.\n');
      await ana.writeText('notes/plan.typ', '= Plan\n\nAna.\n');
      final bundle = await buildGroupBundle(andre, memberId: 'andre', now: now);
      final result = await applyGroupBundle(ana, bundle.zip, now: now);
      expect(result.kept, ['notes/plan (from Andre).typ']);
      expect(await ana.readText('notes/plan.typ'), contains('Ana.'));
      expect(
        await ana.readText('notes/plan (from Andre).typ'),
        contains('Andre.'),
      );
      final pending = await pendingGroupChanges(ana, memberId: 'ana', now: now);
      expect(pending.map((c) => c.path), ['notes/plan.typ']);
    },
  );

  test('deletes travel; a bundle of another space is refused', () async {
    final andre = await member(), ana = await member();
    await andre.delete('notes/plan.typ');
    final bundle = await buildGroupBundle(andre, memberId: 'andre', now: now);
    await applyGroupBundle(ana, bundle.zip, now: now);
    expect(await ana.exists('notes/plan.typ'), isFalse);

    final dir = await Directory.systemTemp.createTemp('group-other-');
    dirs.add(dir);
    final other = LocalVaultStorage(dir);
    await createGroupSpace(
      other,
      const GroupSpace(id: 'other', name: 'Other', members: []),
    );
    expect(
      () => applyGroupBundle(other, bundle.zip, now: now),
      throwsStateError,
    );
    expect(
      () => buildGroupBundle(andre, memberId: 'stranger', now: now),
      throwsStateError,
    );
  });
}
