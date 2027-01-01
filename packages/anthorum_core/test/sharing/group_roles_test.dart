import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:test/test.dart';

/// Roles in a shared vault's list of people (OV.1).
void main() {
  final now = DateTime.utc(2026, 12, 28, 10);
  const teo = GroupMember(id: 'teo', name: 'Teo');
  const ana = GroupMember(id: 'ana', name: 'Ana', knowsRoles: true);
  final trip = GroupSpace.ownedBy(teo, id: 'trip', name: 'Trip', now: now);

  List<int> bytes(GroupSpace space) => utf8.encode(jsonEncode(space.toJson()));
  GroupSpace merged(GroupSpace mine, GroupSpace theirs) => GroupSpace.fromJson(
    jsonDecode(utf8.decode(mergeGroupRecords(bytes(mine), bytes(theirs))!)),
  )!;
  GroupSpace edited(GroupSpace space, void Function(Map<String, dynamic>) by) {
    final json = jsonDecode(jsonEncode(space.toJson())) as Map<String, dynamic>;
    by(json);
    return GroupSpace.fromJson(json)!;
  }

  GroupSpace withAna([GroupRole role = GroupRole.edit]) => edited(
    trip,
    (json) => (json['members'] as List).add(ana.toJson()),
  ).withRole('ana', role, now: now.add(const Duration(minutes: 1)));

  Future<VaultStorage> vault(GroupSpace space, String me) async {
    final dir = await Directory.systemTemp.createTemp('group-roles-');
    addTearDown(() => dir.delete(recursive: true));
    final storage = LocalVaultStorage(dir);
    await createGroupSpace(storage, space);
    await writeGroupMe(storage, me);
    return storage;
  }

  Future<void> write(VaultStorage storage, GroupSpace space) =>
      storage.writeBytes(groupSpacePath, bytes(space));

  test('a reader who made themselves an editor stays a reader', () {
    final real = withAna(GroupRole.read);
    final own = edited(
      real,
      (json) => ((json['members'] as List)[1] as Map).remove('role'),
    );
    expect(own.roleOf('ana'), GroupRole.edit);
    expect(merged(real, own).roleOf('ana'), GroupRole.read);
    expect(merged(real, own).ownerId, 'teo');
  });

  test("the owner's newer change counts on both sides", () {
    final before = withAna();
    final after = before.withRole(
      'ana',
      GroupRole.read,
      now: now.subtract(const Duration(days: 1)), // a clock that runs behind
    );
    expect(merged(before, after).roleOf('ana'), GroupRole.read);
    expect(merged(after, before).roleOf('ana'), GroupRole.read);
  });

  test('a new person can edit, whatever their own entry says', () {
    final joined = edited(
      trip,
      (json) =>
          (json['members'] as List).add({...ana.toJson(), 'role': 'owner'}),
    );
    final both = merged(trip, joined);
    expect(both.roleOf('ana'), GroupRole.edit);
    expect(both.ownerId, 'teo');
  });

  test('a vault from before there were roles belongs to its first person', () {
    final old = GroupSpace.fromJson({
      'schema': 1,
      'id': 'trip',
      'name': 'Trip',
      'members': [
        {'id': 'teo', 'name': 'Teo'},
        {'id': 'ana', 'name': 'Ana'},
      ],
    })!;
    expect(old.ownerId, 'teo');
    expect(old.roleOf('teo'), GroupRole.owner);
    expect(old.roleOf('ana'), GroupRole.edit);
    expect(old.roleOf('rui'), isNull);
    // Someone who scanned the code has a list with only themselves at first.
    const scanned = GroupSpace(
      id: 'trip',
      name: 'Trip',
      members: [GroupMember(id: 'rui', name: 'Rui', knowsRoles: true)],
      rolesAt: GroupSpace.rolesUnknown,
    );
    expect(scanned.ownerId, isNull);
    for (final both in [merged(scanned, old), merged(old, scanned)]) {
      expect(both.ownerId, 'teo');
      expect(both.members, hasLength(3));
    }
  });

  test('roles are off while an app does not know them', () {
    expect(withAna().rolesOn, isTrue);
    final old = edited(
      withAna(),
      (json) => (json['members'] as List).add({'id': 'rui', 'name': 'Rui'}),
    );
    expect(old.rolesOn, isFalse);
  });

  test('roles that an older app dropped come back, once it is gone', () async {
    final storage = await vault(withAna(GroupRole.read), 'ana');
    await settleGroupRoles(storage);
    await write(
      storage,
      const GroupSpace(
        id: 'trip',
        name: 'Trip',
        members: [
          teo,
          GroupMember(id: 'ana', name: 'Ana'),
        ],
      ),
    );
    final back = (await settleGroupRoles(storage, mark: true))!;
    expect(back.roleOf('ana'), GroupRole.read);
    expect(back.ownerId, 'teo');
    expect(back.rolesOn, isFalse, reason: "Teo's app did not say so again");
    expect(back.member('ana')!.knowsRoles, isTrue);
    expect((await readGroupSpace(storage))!.toJson(), back.toJson());
  });

  test('two devices do not correct each other for ever', () async {
    final real = withAna(GroupRole.read);
    final other = edited(
      real,
      (json) => ((json['members'] as List)[1] as Map).remove('role'),
    );
    final owner = await vault(real, 'teo');
    final reader = await vault(other, 'ana');
    await settleGroupRoles(owner);
    await settleGroupRoles(reader);
    await write(owner, other);
    await write(reader, real);
    expect((await settleGroupRoles(owner))!.roleOf('ana'), GroupRole.read);
    expect((await settleGroupRoles(reader))!.roleOf('ana'), GroupRole.read);
  });

  test('a file of changes brings no role the owner did not give', () async {
    final owner = await vault(withAna(GroupRole.read), 'teo');
    await settleGroupRoles(owner);
    final reader = await vault(withAna(GroupRole.read), 'ana');
    await write(
      reader,
      edited(
        withAna(GroupRole.read),
        (json) => ((json['members'] as List)[1] as Map).remove('role'),
      ),
    );
    final sent = await buildGroupBundle(reader, memberId: 'ana', now: now);
    await applyGroupBundle(owner, sent.zip, now: now);
    expect((await readGroupSpace(owner))!.roleOf('ana'), GroupRole.read);
  });

  test('a reader makes no invitation, its pages would be refused', () async {
    final reader = await vault(withAna(GroupRole.read), 'ana');
    await reader.writeText('notes/a.typ', 'Lisbon');
    await expectLater(
      buildGroupInvite(reader, memberId: 'ana', now: now),
      throwsStateError,
    );
  });

  test('a file of changes from a reader changes no page', () async {
    final owner = await vault(withAna(GroupRole.read), 'teo');
    final reader = await vault(withAna(GroupRole.read), 'ana');
    await reader.writeText('notes/a.typ', 'From Ana');
    final sent = await buildGroupBundle(reader, memberId: 'ana', now: now);
    final result = await applyGroupBundle(owner, sent.zip, now: now);
    expect(result.refused, ['notes/a.typ']);
    expect(await owner.exists('notes/a.typ'), isFalse);
    // The same file counts once she may edit.
    await setGroupRole(owner, 'ana', GroupRole.edit, now: now);
    await applyGroupBundle(owner, sent.zip, now: now);
    expect(await owner.readText('notes/a.typ'), 'From Ana');
    await expectLater(
      setGroupRole(reader, 'teo', GroupRole.read, now: now),
      throwsStateError,
    );
  });

  test('a file of changes from a reader says only what is their own', () async {
    final real = edited(withAna(GroupRole.read), (json) {
      ((json['members'] as List)[0] as Map)['devices'] = {'a': 'Phone'};
    });
    Map<String, dynamic> member(Map<String, dynamic> json, int at) =>
        (json['members'] as List)[at] as Map<String, dynamic>;
    Future<GroupApplyResult> open(
      VaultStorage owner,
      void Function(Map<String, dynamic> json) change,
    ) async {
      final reader = await vault(real, 'ana');
      await write(reader, edited(real, change));
      final sent = await buildGroupBundle(reader, memberId: 'ana', now: now);
      return applyGroupBundle(owner, sent.zip, now: now);
    }

    for (final MapEntry(key: what, value: change)
        in <String, void Function(Map<String, dynamic>)>{
          'its role, as newer': (json) {
            member(json, 1)['role'] = 'edit';
            json['rolesAt'] = 9000000000000;
          },
          'a new person': (json) => (json['members'] as List).add({
            'id': 'eve',
            'name': 'Eve',
            'knowsRoles': true,
          }),
          "the owner's device": (json) =>
              (member(json, 0)['devices'] as Map)['e'] = 'Tablet',
          'that the owner left': (json) => member(json, 0)['leftAt'] = 9,
          'the end': (json) => json['endedAt'] = 9,
        }.entries) {
      // As it was agreed, and with news here that is joined.
      for (final news in [false, true]) {
        final owner = await vault(real, 'teo');
        if (news) await settleGroupRoles(owner, device: (id: 'b', name: 'Mac'));
        final before = await owner.readText(groupSpacePath);
        final result = await open(owner, change);
        expect(result.refused, [groupSpacePath], reason: what);
        expect(result.kept, isEmpty, reason: what);
        expect(await owner.readText(groupSpacePath), before, reason: what);
      }
    }

    // Nor does it take the list away.
    final owner = await vault(real, 'teo');
    final before = await owner.readText(groupSpacePath);
    final gone = GroupChange(
      path: groupSpacePath,
      base: sha256.convert(utf8.encode(before)).toString(),
      digest: null,
      author: 'ana',
      at: '',
    );
    final manifest = utf8.encode(
      jsonEncode({
        'schema': 1,
        'kind': 'anthorumsync',
        'space': 'trip',
        'from': 'ana',
        'changes': [gone.toJson()],
      }),
    );
    final zip = ZipEncoder().encode(
      Archive()
        ..addFile(ArchiveFile('manifest.json', manifest.length, manifest)),
    );
    final result = await applyGroupBundle(owner, zip, now: now);
    expect(result.refused, [groupSpacePath]);
    expect(await owner.readText(groupSpacePath), before);

    // What is its own counts.
    final own = await open(owner, (json) {
      member(json, 1)['devices'] = {'c': 'Tablet'};
      member(json, 1)['leftAt'] = 9;
    });
    expect(own.refused, isEmpty);
    final ana = (await readGroupSpace(owner))!.member('ana')!;
    expect(ana.devices, {'c': 'Tablet'});
    expect(ana.left, isTrue);
  });

  test("a reader's list in another order leaves nothing to send", () async {
    final real = withAna(GroupRole.read);
    final owner = await vault(real, 'teo'), reader = await vault(real, 'ana');
    await write(
      reader,
      edited(real, (json) {
        final members = json['members'] as List;
        (members[1] as Map)['devices'] = {'c': 'Tablet'};
        json['members'] = members.reversed.toList();
      }),
    );
    final sent = await buildGroupBundle(reader, memberId: 'ana', now: now);
    final result = await applyGroupBundle(owner, sent.zip, now: now);
    expect(result.applied, [groupSpacePath]);
    final here = (await readGroupSpace(owner))!;
    expect(here.member('ana')!.devices, {'c': 'Tablet'});
    expect(here.ownerId, 'teo');
    expect(
      await pendingGroupChanges(owner, memberId: 'teo', now: now),
      isEmpty,
    );
  });

  test("a reader's file with news of others too brings only their own, and "
      'renames nobody', () async {
    final real = withAna(GroupRole.read);
    final editor = await vault(
      edited(real, (json) {
        (json['members'] as List).add({
          'id': 'rui',
          'name': 'Rui',
          'knowsRoles': true,
        });
      }),
      'rui',
    );
    final agreed = (await readGroupSpace(editor))!;
    // Ana met the owner first: Eve is new.
    final reader = await vault(agreed, 'ana');
    await write(
      reader,
      edited(agreed, (json) {
        final members = json['members'] as List;
        members.add({'id': 'eve', 'name': 'Eve', 'knowsRoles': true});
        (members[0] as Map)['name'] = 'Not Teo';
        json['name'] = 'Not a trip';
      }),
    );
    await settleGroupRoles(reader, device: (id: 'c', name: 'Tablet'));
    await markGroupLeft(reader, 'ana', now: now);
    final sent = await buildGroupBundle(reader, memberId: 'ana', now: now);
    await markGroupBundleSent(reader, sent);

    final result = await applyGroupBundle(editor, sent.zip, now: now);
    expect(result.applied, [groupSpacePath]);
    expect(result.refused, [groupSpacePath]);
    var here = (await readGroupSpace(editor))!;
    expect(here.member('ana')!.left, isTrue);
    expect(here.member('ana')!.devices, {'c': 'Tablet'});
    expect(here.member('eve'), isNull);
    expect(here.member('teo')!.name, 'Teo');
    expect(here.name, 'Trip');

    // Once more: nothing new.
    final again = await applyGroupBundle(editor, sent.zip, now: now);
    expect(again.applied, isEmpty);
    expect(again.refused, [groupSpacePath]);

    // The editor's next file leaves Ana what she knows.
    await editor.writeText('notes/a.typ', 'Leave at noon');
    final back = await buildGroupBundle(editor, memberId: 'rui', now: now);
    await applyGroupBundle(reader, back.zip, now: now);
    final there = (await readGroupSpace(reader))!;
    expect(there.member('eve'), isNotNull);
    expect(there.member('ana')!.left, isTrue);

    // With Eve known here the same file is taken whole.
    await write(
      editor,
      edited(here, (json) {
        (json['members'] as List).add({
          'id': 'eve',
          'name': 'Eve',
          'knowsRoles': true,
        });
      }),
    );
    final whole = await applyGroupBundle(editor, sent.zip, now: now);
    expect(whole.refused, isEmpty);
    here = (await readGroupSpace(editor))!;
    expect(here.member('teo')!.name, 'Teo');
    expect(here.name, 'Trip');
  });

  test('fields of a newer app stay, and the owner stays the owner', () {
    final newer = edited(trip, (json) {
      json['later'] = 1;
      ((json['members'] as List).first as Map)['later'] = 2;
    });
    expect(newer.toJson()['later'], 1);
    expect((newer.toJson()['members'] as List).first, containsPair('later', 2));
    expect(
      () => trip.withRole('teo', GroupRole.read, now: now),
      throwsArgumentError,
    );
  });

  test('who left stays away until they come back', () async {
    final storage = await vault(withAna(), 'ana');
    final before = (await readGroupSpace(storage))!;
    // A clock that runs a day behind for coming back.
    await markGroupLeft(storage, 'ana', now: now);
    final gone = (await readGroupSpace(storage))!;
    expect(gone.people.map((m) => m.id), ['teo']);
    expect(gone.rolesOn, isTrue);
    for (final both in [merged(before, gone), merged(gone, before)]) {
      expect(both.member('ana')!.left, isTrue);
    }
    await write(storage, before);
    expect((await settleGroupRoles(storage))!.member('ana')!.left, isTrue);
    await markGroupLeft(
      storage,
      'ana',
      now: now.subtract(const Duration(days: 1)),
      back: true,
    );
    final back = (await readGroupSpace(storage))!;
    expect(back.member('ana')!.left, isFalse);
    expect(merged(gone, back).member('ana')!.left, isFalse);
  });

  test('only the owner ends it, and no older list brings it back', () async {
    final ana = await vault(withAna(), 'ana');
    await expectLater(endGroupSpace(ana, now: now), throwsStateError);
    expect((await readGroupSpace(ana))!.ended, isFalse);
    final teo = await vault(withAna(), 'teo');
    await endGroupSpace(teo, now: now);
    final over = (await readGroupSpace(teo))!;
    expect(over.ended, isTrue);
    expect(merged(withAna(), over).ended, isTrue);
    expect(merged(over, withAna()).ended, isTrue);
    await write(teo, withAna());
    expect((await settleGroupRoles(teo))!.ended, isTrue);
  });
}
