import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';
import '../support/busy_storage.dart';

void main() {
  test('two lists of members become one, two spaces do not', () {
    List<int> record(String id, List<String> members) => utf8.encode(
      jsonEncode(
        GroupSpace(
          id: id,
          name: 'Trip',
          members: [for (final m in members) GroupMember(id: m, name: m)],
        ).toJson(),
      ),
    );
    final merged = mergeGroupRecords(
      record('trip', ['teo', 'ana']),
      record('trip', ['teo', 'rui']),
    );
    expect(
      GroupSpace.fromJson(
        jsonDecode(utf8.decode(merged!)),
      )!.members.map((m) => m.id),
      unorderedEquals(['teo', 'ana', 'rui']),
    );
    expect(
      mergeGroupRecords(record('trip', ['teo']), record('hike', ['ana'])),
      isNull,
    );
    expect(mergeGroupRecords(record('trip', ['teo']), [1, 2]), isNull);
  });

  final now = DateTime.utc(2026, 12, 15, 18);
  const space = GroupSpace(
    id: 'iade-ux-group',
    name: 'UX group project',
    members: [
      GroupMember(id: 'teo', name: 'Teo', transports: ['p2p', 'github']),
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
      final teo = await member(), ana = await member();
      await teo.writeText('notes/plan.typ', '= Plan\n\nInterviews first.\n');
      await teo.writeText('notes/new.typ', '= New\n');
      final bundle = await buildGroupBundle(teo, memberId: 'teo', now: now);
      expect(bundle.changes.map((c) => c.path), [
        'notes/new.typ',
        'notes/plan.typ',
      ]);
      await markGroupBundleSent(teo, bundle);
      // Nothing left to send.
      expect(
        await pendingGroupChanges(teo, memberId: 'teo', now: now),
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
      final teo = await member(), ana = await member();
      await teo.writeText('notes/plan.typ', '= Plan\n\nTeo.\n');
      await ana.writeText('notes/plan.typ', '= Plan\n\nAna.\n');
      final bundle = await buildGroupBundle(teo, memberId: 'teo', now: now);
      final result = await applyGroupBundle(ana, bundle.zip, now: now);
      expect(result.kept, ['notes/plan (from Teo).typ']);
      expect(await ana.readText('notes/plan.typ'), contains('Ana.'));
      expect(await ana.readText('notes/plan (from Teo).typ'), contains('Teo.'));
      final pending = await pendingGroupChanges(ana, memberId: 'ana', now: now);
      expect(pending.map((c) => c.path), ['notes/plan.typ']);
    },
  );

  test('a bundle made before 0.49.1 (kind tylogsync) still opens', () async {
    final teo = await member(), ana = await member();
    await teo.writeText('notes/plan.typ', '= Plan\n\nOld app.\n');
    final bundle = await buildGroupBundle(teo, memberId: 'teo', now: now);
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
    expect(peekGroupBundle(zip)?.from, 'teo');
    await applyGroupBundle(ana, zip, now: now);
    expect(await ana.readText('notes/plan.typ'), contains('Old app.'));
  });

  test('deletes travel; a bundle of another space is refused', () async {
    final teo = await member(), ana = await member();
    await teo.delete('notes/plan.typ');
    final bundle = await buildGroupBundle(teo, memberId: 'teo', now: now);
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
      () => buildGroupBundle(teo, memberId: 'stranger', now: now),
      throwsStateError,
    );
  });

  test('an invite starts a new member from the whole space', () async {
    final teo = await member();
    await teo.writeText('notes/plan.typ', '= Plan\n\nDraft.\n');
    final invite = await buildGroupInvite(teo, memberId: 'teo', now: now);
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
    // Teo takes the new member in.
    final hello = await buildGroupBundle(joao, memberId: 'joao', now: now);
    final result = await applyGroupBundle(teo, hello.zip, now: now);
    expect(result.applied, [groupSpacePath]);
    expect((await readGroupSpace(teo))!.member('joao'), isNotNull);
  });

  test('changes cut short at any write leave one copy, and it asks', () async {
    final teo = await member();
    await teo.writeText('notes/plan.typ', '= Plan\n\nTeo.\n');
    final bundle = await buildGroupBundle(teo, memberId: 'teo', now: now);
    for (var stop = 0; ; stop++) {
      final ana = await member();
      await ana.writeText('notes/plan.typ', '= Plan\n\nAna.\n');
      final stopping = _StopsAt(dirs.last, stop);
      try {
        await applyGroupBundle(stopping, bundle.zip, now: now);
        expect(stop, greaterThan(2));
        break;
      } on FileSystemException {
        await applyGroupBundle(ana, bundle.zip, now: now);
      }
      final copies = await groupCopies(ana);
      expect(copies.map((copy) => copy.of), [
        'notes/plan.typ',
      ], reason: '$stop');
      expect(await ana.readText(copies.single.copy), contains('Teo.'));
      final notes = await ana.list(path: 'notes', recursive: true);
      expect(
        notes.where((entry) => entry.path.contains('from ')),
        hasLength(1),
        reason: '$stop',
      );
    }
  });

  test('a kept copy is settled either way', () async {
    final teo = await member(), ana = await member(), rui = await member();
    await teo.writeText('notes/plan.typ', '= Plan\n\nTeo.\n');
    await ana.writeText('notes/plan.typ', '= Plan\n\nAna.\n');
    await rui.writeText('notes/plan.typ', '= Plan\n\nRui.\n');
    final bundle = await buildGroupBundle(teo, memberId: 'teo', now: now);
    await applyGroupBundle(ana, bundle.zip, now: now);
    await applyGroupBundle(rui, bundle.zip, now: now);
    await resolveGroupCopy(
      rui,
      (await groupCopies(rui)).single.copy,
      takeTheirs: false,
    );
    expect(await rui.readText('notes/plan.typ'), contains('Rui.'));
    expect(await groupCopies(rui), isEmpty);

    final copies = await groupCopies(ana);
    expect(copies.single.of, 'notes/plan.typ');
    expect(copies.single.from, 'teo');
    final replaced = <String, String>{};
    await resolveGroupCopy(
      ana,
      copies.single.copy,
      takeTheirs: true,
      replacing: (path, mine) async => replaced[path] = utf8.decode(mine),
    );
    expect(replaced, {'notes/plan.typ': '= Plan\n\nAna.\n'});
    expect(await ana.readText('notes/plan.typ'), contains('Teo.'));
    expect(await ana.exists(copies.single.copy), isFalse);
    expect(await groupCopies(ana), isEmpty);
    expect(groupMemberId('João Silva'), 'joao-silva');
  });

  test('two kept copies settled at once are both settled', () async {
    final teo = await member(), ana = await member();
    for (final name in ['plan', 'list']) {
      await teo.writeText('notes/$name.typ', '= Page\n\nTeo.\n');
      await ana.writeText('notes/$name.typ', '= Page\n\nAna.\n');
    }
    final bundle = await buildGroupBundle(teo, memberId: 'teo', now: now);
    await applyGroupBundle(ana, bundle.zip, now: now);
    final copies = await groupCopies(ana);
    expect(copies, hasLength(2));
    await Future.wait([
      for (final copy in copies)
        resolveGroupCopy(ana, copy.copy, takeTheirs: true),
    ]);
    expect(await groupCopies(ana), isEmpty);
  });

  test('a kept list of members of another space changes nothing', () async {
    final ana = await member();
    const copy = '.anthorum/list (from Teo).json';
    await ana.writeText(
      copy,
      jsonEncode(
        const GroupSpace(
          id: 'another-group',
          name: 'Another',
          members: [
            GroupMember(id: 'eve', name: 'Eve', transports: ['file']),
          ],
        ).toJson(),
      ),
    );
    await ana.writeText(
      groupConflictsPath,
      jsonEncode({
        copy: {'of': groupSpacePath, 'from': 'teo'},
      }),
    );
    await resolveGroupCopy(ana, copy, takeTheirs: true);
    final list = (await readGroupSpace(ana))!;
    expect(list.id, space.id);
    expect(list.members.map((m) => m.id), ['teo', 'ana', 'rui']);
    // The question is answered, also for the next start of the app.
    expect(jsonDecode(await ana.readText(groupConflictsPath)), isEmpty);
  });

  test('an edit saved while a file of the group is applied stays', () async {
    final teo = await member();
    final dir = await Directory.systemTemp.createTemp('group-');
    dirs.add(dir);
    final ana = BusyStorage(dir, 'notes/plan.typ', (now) => '${now}Mine.\n')
      ..saved = Future.value();
    await ana.writeText('notes/plan.typ', '= Plan\n');
    await createGroupSpace(ana, space);
    await teo.writeText('notes/plan.typ', '= Plan\n\nInterviews first.\n');
    final bundle = await buildGroupBundle(teo, memberId: 'teo', now: now);
    ana.saved = null;
    await applyGroupBundle(ana, bundle.zip, now: now);
    await ana.saved;
    expect(
      await ana.readText('notes/plan.typ'),
      '= Plan\n\nInterviews first.\nMine.\n',
    );
  });

  test('an own edit that the group did not agree on keeps its base', () async {
    for (final theirs in ['= Plan\n\nInterviews first.\n', null]) {
      final teo = await member(), ana = await member();
      if (theirs == null) {
        await teo.delete('notes/plan.typ');
      } else {
        await teo.writeText('notes/plan.typ', theirs);
      }
      await ana.writeText('notes/plan.typ', '= Plan\n\nSurvey first.\n');
      Future<GroupChange> mine() async => (await pendingGroupChanges(
        ana,
        memberId: 'ana',
        now: now,
      )).singleWhere((c) => c.path == 'notes/plan.typ');
      final base = (await mine()).base;
      final bundle = await buildGroupBundle(teo, memberId: 'teo', now: now);
      await applyGroupBundle(ana, bundle.zip, now: now);
      expect((await mine()).base, base, reason: '$theirs');
      expect(await ana.readText('notes/plan.typ'), contains('Survey first.'));
    }
  });
}

/// A disk that refuses everything after [left] writes.
class _StopsAt extends LocalVaultStorage {
  _StopsAt(super.root, this.left);
  int left;

  @override
  Future<void> writeBytes(String path, List<int> bytes) {
    if (left-- <= 0) throw FileSystemException('stopped', path);
    return super.writeBytes(path, bytes);
  }
}
