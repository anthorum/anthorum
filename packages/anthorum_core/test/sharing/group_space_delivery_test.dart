import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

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

  Future<VaultStorage> member([
    VaultStorage Function(Directory) open = LocalVaultStorage.new,
  ]) async {
    final dir = await Directory.systemTemp.createTemp('group-delivery-');
    addTearDown(() => dir.delete(recursive: true));
    final storage = open(dir);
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

  Future<VaultStorage> folder() async {
    final dir = await Directory.systemTemp.createTemp('group-joiner-');
    addTearDown(() => dir.delete(recursive: true));
    return LocalVaultStorage(dir);
  }

  test('two people who join at once are both in the list', () async {
    final joana = await member();
    final invite = await buildGroupInvite(joana, memberId: 'joana', now: now);
    final bundles = <GroupBundle>[];
    final joined = <VaultStorage>[];
    for (final id in ['bo', 'cy']) {
      final storage = await folder();
      await joinGroupSpace(
        storage,
        invite.zip,
        me: GroupMember(id: id, name: id),
        now: now,
      );
      final bundle = await buildGroupBundle(storage, memberId: id, now: now);
      await markGroupBundleSent(storage, bundle);
      bundles.add(bundle);
      joined.add(storage);
    }
    for (final bundle in bundles) {
      expect(
        (await applyGroupBundle(joana, bundle.zip, now: now)).kept,
        isEmpty,
      );
    }
    Future<Set<String>> members(VaultStorage storage) async => {
      for (final m in (await readGroupSpace(storage))!.members) m.id,
    };
    const everyone = {'joana', 'ana', 'bo', 'cy'};
    expect(await members(joana), everyone);
    final back = await buildGroupBundle(joana, memberId: 'joana', now: now);
    for (final storage in joined) {
      expect(
        (await applyGroupBundle(storage, back.zip, now: now)).kept,
        isEmpty,
      );
      expect(await members(storage), everyone);
      expect(
        await pendingGroupChanges(storage, memberId: 'bo', now: now),
        isEmpty,
      );
    }
  });

  test('taking their list of members keeps you in it', () async {
    final joana = await member();
    const copy = '_system/group (from Bo).json';
    // As 0.50.1 left it: Bo's list without Joana, waiting as a second copy.
    const theirs = GroupSpace(
      id: 'ux-group',
      name: 'UX group',
      members: [GroupMember(id: 'bo', name: 'Bo')],
    );
    await writeGroupMe(joana, 'joana');
    await joana.writeText(copy, jsonEncode(theirs.toJson()));
    await joana.writeText(
      groupConflictsPath,
      jsonEncode({
        copy: {'of': groupSpacePath, 'from': 'bo'},
      }),
    );
    await resolveGroupCopy(joana, copy, takeTheirs: true);
    Future<List<String>> members() async => [
      for (final m in (await readGroupSpace(joana))!.members) m.id,
    ];
    expect(await members(), unorderedEquals(['joana', 'ana', 'bo']));

    // A list that lost you in an earlier version gets you back.
    await joana.writeText(groupSpacePath, jsonEncode(theirs.toJson()));
    await buildGroupBundle(joana, memberId: 'joana', now: now);
    expect(await members(), unorderedEquals(['joana', 'bo']));
    await expectLater(
      buildGroupBundle(joana, memberId: 'cy', now: now),
      throwsStateError,
    );
  });

  test('names in another alphabet are different people', () async {
    expect(groupMemberId('Мария'), isNot(groupMemberId('Иван')));
    expect(groupMemberId('Мария'), groupMemberId(' мария '));
    // Someone the list names already joins as that member.
    final joana = await member();
    final invite = await buildGroupInvite(joana, memberId: 'joana', now: now);
    final storage = await folder();
    final joined = await joinGroupSpace(
      storage,
      invite.zip,
      me: const GroupMember(id: 'other', name: 'ANA '),
      now: now,
    );
    expect(joined.members, hasLength(2));
    expect(await readGroupMe(storage), 'ana');
  });

  test(
    "a member's own folders stay at home, however they are spelled",
    () async {
      final joana = await member();
      // What 0.50.1 sent is no deletion now.
      final state = jsonDecode(await joana.readText(groupStatePath)) as Map;
      await joana.writeText(
        groupStatePath,
        jsonEncode({...state, '_index/index.json': 'old'}),
      );
      for (final own in [
        '_index/index.json',
        '_System/settings/ai.local.json',
        'Outputs/a.pdf',
      ]) {
        await joana.writeText(own, 'x');
      }
      expect(
        await pendingGroupChanges(joana, memberId: 'joana', now: now),
        isEmpty,
      );
      for (final (path, refused) in [
        ('_index/index.json', false),
        ('_System/settings/ai.local.json', true),
        ('_SYSTEM/group.json', true),
        ('../outside.typ', true),
        ('notes/../../outside.typ', true),
        ('/outside.typ', true),
      ]) {
        final bytes = utf8.encode('from outside');
        final change = GroupChange(
          path: path,
          base: null,
          digest: sha256.convert(bytes).toString(),
          author: 'ana',
          at: now.toIso8601String(),
        );
        final manifest = utf8.encode(
          jsonEncode({
            'schema': 1,
            'kind': 'anthorumsync',
            'space': 'ux-group',
            'from': 'ana',
            'changes': [change.toJson()],
          }),
        );
        final zip = ZipEncoder().encode(
          Archive()
            ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
            ..addFile(ArchiveFile('files/$path', bytes.length, bytes)),
        );
        final fresh = await member();
        if (refused) {
          await expectLater(
            applyGroupBundle(fresh, zip, now: now),
            throwsFormatException,
          );
        } else {
          await applyGroupBundle(fresh, zip, now: now);
        }
        if (!path.contains('outside')) {
          // Where capitals don't count, _SYSTEM/group.json is the own one.
          final text = await fresh.exists(path)
              ? await fresh.readText(path)
              : '';
          expect(text, isNot('from outside'));
        }
      }
    },
  );

  test('a file saved while an invite is made does not break it', () async {
    final joana = await member((dir) => _SavedMeanwhile(dir, path));
    final invite = await buildGroupInvite(joana, memberId: 'joana', now: now);
    final storage = await folder();
    await joinGroupSpace(
      storage,
      invite.zip,
      me: const GroupMember(id: 'bo', name: 'Bo'),
      now: now,
    );
    expect(await storage.readText(path), isNotEmpty);
  });
}

/// The file at [path] is saved again after each time it is read.
class _SavedMeanwhile extends LocalVaultStorage {
  _SavedMeanwhile(super.root, this.path);
  final String path;

  @override
  Future<Uint8List> readBytes(String at) async {
    final bytes = await super.readBytes(at);
    if (at == path) await writeText(path, '${utf8.decode(bytes)}more\n');
    return bytes;
  }
}
