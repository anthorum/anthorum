import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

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
      await markGroupBundleSent(andre, bundle);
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

  test('a bundle made before 0.49.1 (kind tylogsync) still opens', () async {
    final andre = await member(), ana = await member();
    await andre.writeText('notes/plan.typ', '= Plan\n\nOld app.\n');
    final bundle = await buildGroupBundle(andre, memberId: 'andre', now: now);
    final old = Archive();
    for (final file in ZipDecoder().decodeBytes(bundle.zip)) {
      var bytes = file.content;
      if (file.name == 'manifest.json') {
        final manifest = jsonDecode(utf8.decode(bytes)) as Map;
        expect(manifest['kind'], 'anthorumsync');
        bytes = utf8.encode(jsonEncode({...manifest, 'kind': 'tylogsync'}));
      }
      old.addFile(ArchiveFile(file.name, bytes.length, bytes));
    }
    final zip = ZipEncoder().encodeBytes(old);
    expect(peekGroupBundle(zip)?.from, 'andre');
    await applyGroupBundle(ana, zip, now: now);
    expect(await ana.readText('notes/plan.typ'), contains('Old app.'));
  });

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

  test('an invite starts a new member from the whole space', () async {
    final andre = await member();
    await andre.writeText('notes/plan.typ', '= Plan\n\nDraft.\n');
    final invite = await buildGroupInvite(andre, memberId: 'andre', now: now);
    final peek = peekGroupBundle(invite.zip)!;
    expect(peek.invite, isTrue);
    expect(peek.name, 'UX group project');

    final dir = await Directory.systemTemp.createTemp('group-join-');
    dirs.add(dir);
    final joao = LocalVaultStorage(dir);
    final joined = await joinGroupSpace(
      joao,
      invite.zip,
      me: const GroupMember(id: 'joao', name: 'João'),
      now: now,
    );
    expect(joined.member('joao')?.name, 'João');
    expect(await readGroupMe(joao), 'joao');
    expect(await joao.readText('notes/plan.typ'), contains('Draft.'));
    // Only the new member entry is pending.
    final pending = await pendingGroupChanges(joao, memberId: 'joao', now: now);
    expect(pending.map((c) => c.path), [groupSpacePath]);
    // Andre takes the new member in.
    final hello = await buildGroupBundle(joao, memberId: 'joao', now: now);
    final result = await applyGroupBundle(andre, hello.zip, now: now);
    expect(result.applied, [groupSpacePath]);
    expect((await readGroupSpace(andre))!.member('joao'), isNotNull);
  });

  test('a kept copy is settled either way', () async {
    final andre = await member(), ana = await member();
    await andre.writeText('notes/plan.typ', '= Plan\n\nAndre.\n');
    await ana.writeText('notes/plan.typ', '= Plan\n\nAna.\n');
    final bundle = await buildGroupBundle(andre, memberId: 'andre', now: now);
    await applyGroupBundle(ana, bundle.zip, now: now);
    final copies = await groupCopies(ana);
    expect(copies.single.of, 'notes/plan.typ');
    expect(copies.single.from, 'andre');
    await resolveGroupCopy(ana, copies.single.copy, takeTheirs: true);
    expect(await ana.readText('notes/plan.typ'), contains('Andre.'));
    expect(await ana.exists(copies.single.copy), isFalse);
    expect(await groupCopies(ana), isEmpty);
    expect(groupMemberId('João Silva'), 'joao-silva');
  });
}
