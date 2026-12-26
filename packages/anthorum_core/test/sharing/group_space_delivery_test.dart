import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

/// An edit in a group space reaches the others, also when the file of changes
/// was never sent, or when the same edit is made again.
void main() {
  final now = DateTime.utc(2026, 12, 25, 18);
  const space = GroupSpace(
    id: 'ux-group',
    name: 'UX group',
    members: [
      GroupMember(id: 'joana', name: 'Joana'),
      GroupMember(id: 'ana', name: 'Ana'),
    ],
  );
  const path = 'notes/plan.typ';

  Future<VaultStorage> member() async {
    final dir = await Directory.systemTemp.createTemp('group-delivery-');
    addTearDown(() => dir.delete(recursive: true));
    final storage = LocalVaultStorage(dir);
    await storage.writeText(path, 'A\n');
    await createGroupSpace(storage, space);
    return storage;
  }

  test('a file of changes that was not sent leaves them waiting', () async {
    final joana = await member();
    await joana.writeText(path, 'B\n');
    final first = await buildGroupBundle(joana, memberId: 'joana', now: now);
    // The save dialog was closed. The edit still waits, as the same change.
    final again = await buildGroupBundle(joana, memberId: 'joana', now: now);
    expect(again.changes.map((c) => c.id), first.changes.map((c) => c.id));
    expect(await lastSentGroupBundle(joana), isNull);

    await markGroupBundleSent(joana, again);
    expect(
      await pendingGroupChanges(joana, memberId: 'joana', now: now),
      isEmpty,
    );
    // Kept to send again, for a member who did not get it.
    final ana = await member();
    final last = await lastSentGroupBundle(joana);
    await applyGroupBundle(ana, last!, now: now);
    expect(await ana.readText(path), 'B\n');
  });

  test('what is saved after the file was made still waits', () async {
    final joana = await member();
    await joana.writeText(path, 'B\n');
    final bundle = await buildGroupBundle(joana, memberId: 'joana', now: now);
    await joana.writeText(path, 'C\n');
    await markGroupBundleSent(joana, bundle);
    final pending = await pendingGroupChanges(
      joana,
      memberId: 'joana',
      now: now,
    );
    expect(pending.single.base, bundle.changes.single.digest);
  });

  test(
    'a change opened while the file was being sent keeps its state',
    () async {
      final joana = await member(), ana = await member();
      await joana.writeText(path, 'B\n');
      await ana.writeText(path, 'B\n');
      final mine = await buildGroupBundle(joana, memberId: 'joana', now: now);
      final same = await buildGroupBundle(ana, memberId: 'ana', now: now);
      await markGroupBundleSent(ana, same);
      await ana.writeText(path, 'C\n');
      final later = await buildGroupBundle(ana, memberId: 'ana', now: now);
      await applyGroupBundle(joana, same.zip, now: now);
      await applyGroupBundle(joana, later.zip, now: now);
      await markGroupBundleSent(joana, mine);
      expect(await joana.readText(path), 'C\n');
      expect(
        await pendingGroupChanges(joana, memberId: 'joana', now: now),
        isEmpty,
      );
    },
  );

  test('a file deleted and made again reaches a member who joined', () async {
    final joana = await member();
    final invite = await buildGroupInvite(joana, memberId: 'joana', now: now);
    final dir = await Directory.systemTemp.createTemp('group-joined-');
    addTearDown(() => dir.delete(recursive: true));
    final rui = LocalVaultStorage(dir);
    await joinGroupSpace(
      rui,
      invite.zip,
      me: const GroupMember(id: 'rui', name: 'Rui'),
      now: now,
    );
    for (final text in [null, 'A\n']) {
      text == null
          ? await joana.delete(path)
          : await joana.writeText(path, text);
      final bundle = await buildGroupBundle(joana, memberId: 'joana', now: now);
      await markGroupBundleSent(joana, bundle);
      await applyGroupBundle(rui, bundle.zip, now: now);
      expect(await rui.exists(path), text != null);
    }
  });

  test('the same edit made again reaches the others', () async {
    final joana = await member(), ana = await member();
    for (final text in ['B\n', 'A\n', 'B\n', 'A\n', 'B\n']) {
      await joana.writeText(path, text);
      final bundle = await buildGroupBundle(joana, memberId: 'joana', now: now);
      await markGroupBundleSent(joana, bundle);
      final result = await applyGroupBundle(ana, bundle.zip, now: now);
      expect(result.applied, [path], reason: 'to $text');
      expect(await ana.readText(path), text);
    }
  });
}
