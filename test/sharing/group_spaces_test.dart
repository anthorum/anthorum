import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/group_spaces.dart';
import 'package:anthorum/p2p/pairing_code.dart';
import 'package:anthorum/sync_versions.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  final dirs = <Directory>[];
  tearDown(() async {
    for (final d in dirs) {
      await d.delete(recursive: true);
    }
    dirs.clear();
  });

  Future<Directory> temp(String name) async {
    final dir = await Directory.systemTemp.createTemp(name);
    dirs.add(dir);
    return dir;
  }

  test("a reader's own news is one change, not also one not taken", () {
    String summary({required List<String> applied}) => OpenedGroupBundle(
      const VaultEntry(id: 'trip', name: 'Trip', path: '/trip'),
      false,
      GroupApplyResult(
        applied: applied,
        skipped: const [],
        kept: const [],
        refused: const [groupSpacePath],
      ),
    ).summary(space: 'Trip', from: 'Ana');
    expect(summary(applied: [groupSpacePath]), '1 change from Ana');
    expect(summary(applied: []), contains('1 not taken'));
  });

  test('"Take theirs" keeps the replaced file in Kept copies', () async {
    final storage = LocalVaultStorage(await temp('group-copy-'));
    await storage.writeText('notes/plan.typ', 'mine');
    await storage.writeText('notes/plan (Ana).typ', 'theirs');
    await storage.writeText(
      '_system/group/conflicts.json',
      '{"notes/plan (Ana).typ": {"of": "notes/plan.typ", "from": "ana"}}',
    );
    final copy = (await groupCopies(storage)).single;
    await settleGroupCopy(storage, copy, takeTheirs: true);
    expect(await storage.readText('notes/plan.typ'), 'theirs');
    expect(await groupCopies(storage), isEmpty);
    final kept = (await listSyncVersions(storage)).single;
    expect(kept.path, 'notes/plan.typ');
    expect(await storage.readText(kept.copyPath), 'mine');
  });

  test('a code opens the vault it is for, or starts it once', () async {
    final support = await temp('group-code-');
    final registry = VaultRegistry(File('${support.path}/vaults.json'), [], '');
    await registry.createAppLocal('Trip', supportDirectory: support);
    const code = PairingCode('TYLOGx', vaultName: 'Trip', space: 'trip-1');
    expect(
      await vaultForCode(
        registry,
        code,
        askWho: (_, _) async => null,
        supportDirectory: support,
      ),
      isNull,
    );
    expect(registry.entries, hasLength(1));
    final made = await vaultForCode(
      registry,
      code,
      askWho: (space, people) async =>
          space == 'Trip' ? groupMemberNamed('Ana', people) : fail(space),
      supportDirectory: support,
    );
    // A private vault of the same name is not it.
    expect(registry.entries, hasLength(2));
    expect((await readGroupSpace(made!.storage))!.id, 'trip-1');
    expect(await readGroupMe(made.storage), 'ana');
    // The first sync may bring the news that this person left once: joining
    // is later.
    final me = (await readGroupSpace(made.storage))!.member('ana')!;
    expect(me.backAt, greaterThan(0));
    expect(me.copyWith(leftAt: me.backAt - 1).left, isFalse);
    final again = await vaultForCode(
      registry,
      code,
      askWho: (_, _) async => fail('this box is known'),
      supportDirectory: support,
    );
    expect(again!.id, made.id);
  });

  test('a code of a box that is not shared gets a new box each time', () async {
    final support = await temp('own-code-');
    final registry = VaultRegistry(File('${support.path}/vaults.json'), [], '');
    final mine = await registry.createAppLocal(
      'My notes',
      supportDirectory: support,
    );
    final made = await vaultForCode(
      registry,
      const PairingCode('TYLOGx', vaultName: 'My notes'),
      askWho: (_, _) async => fail('nobody is in it yet'),
      supportDirectory: support,
    );
    expect(made!.id, isNot(mine.id));
    expect(made.name, 'My notes');
    expect(await readGroupSpace(made.storage), isNull);
  });

  test('one person with two spellings and two devices is one person', () async {
    final hers = await temp('group-two-');
    Future<VaultEntry> open(
      String folder,
      AskWho askWho,
      List<int> file,
    ) async {
      final support = await Directory('${hers.path}/$folder').create();
      final opened = await openGroupBundle(
        VaultRegistry(File('${support.path}/vaults.json'), [], ''),
        Uint8List.fromList(file),
        peek: peekGroupBundle(file)!,
        askWho: askWho,
        supportDirectory: support,
      );
      return opened.entry;
    }

    final teo = await createGroupVault(
      VaultRegistry(File('${hers.path}/vaults.json'), [], ''),
      name: 'Trip',
      you: 'Teo',
      supportDirectory: hers,
    );
    Future<List<int>> invite(VaultEntry from, String who) async =>
        (await buildGroupInvite(
          from.storage,
          memberId: who,
          now: DateTime.now(),
        )).zip;
    // Typed on the phone; on the laptop she taps her name in the list, and the
    // laptop has her as "Ana Maria" in its other vaults.
    final phone = await open(
      'phone',
      (_, people) async => groupMemberNamed('ana maria ', people),
      await invite(teo, 'teo'),
    );
    await settleGroupRoles(
      phone.storage,
      mark: true,
      device: (id: groupDeviceId('phone-node'), name: 'Pixel'),
    );
    final laptop = await open('laptop', (space, people) async {
      expect(space, 'Trip');
      expect(people.map((p) => p.name), ['Teo', 'ana maria']);
      return people.last;
    }, await invite(phone, 'ana-maria'));
    await settleGroupRoles(
      laptop.storage,
      mark: true,
      device: (id: groupDeviceId('laptop-node'), name: 'MacBook'),
    );
    // Typing the other spelling is the same person too.
    final again = await open(
      'again',
      (_, people) async => groupMemberNamed('Ana Maria', people),
      await invite(laptop, 'ana-maria'),
    );
    final space = (await readGroupSpace(again.storage))!;
    expect(space.members, hasLength(2));
    expect(space.members.last.devices.values, ['Pixel', 'MacBook']);
    expect(space.rolesOn, isTrue);
  });

  test('start, invite, join, and changes come back', () async {
    final mySupport = await temp('group-me-');
    final mine = VaultRegistry(File('${mySupport.path}/vaults.json'), [], '');
    final entry = await createGroupVault(
      mine,
      name: 'UX group project',
      you: 'Teo',
      supportDirectory: mySupport,
    );
    final space = (await groupSpaces(mine.entries))[entry.id]!;
    expect(space.people.length, 1);
    await entry.storage.writeText('notes/plan.typ', '= Plan\n');
    final invite = await buildGroupInvite(
      entry.storage,
      memberId: 'teo',
      now: DateTime.utc(2026, 12, 15),
    );

    final herSupport = await temp('group-ana-');
    final hers = VaultRegistry(File('${herSupport.path}/vaults.json'), [], '');
    final joined = await openGroupBundle(
      hers,
      invite.zip,
      peek: peekGroupBundle(invite.zip)!,
      askWho: (_, people) async => groupMemberNamed('Ana', people),
      supportDirectory: herSupport,
    );
    expect(joined.joined, isTrue);
    expect(await joined.entry.storage.readText('notes/plan.typ'), '= Plan\n');

    final hello = await buildGroupBundle(
      joined.entry.storage,
      memberId: 'ana',
      now: DateTime.utc(2026, 12, 15, 1),
    );
    final back = await openGroupBundle(
      mine,
      hello.zip,
      peek: peekGroupBundle(hello.zip)!,
      askWho: (_, _) async => fail('no name needed for a known space'),
      supportDirectory: mySupport,
    );
    expect(back.joined, isFalse);
    expect(back.entry.id, entry.id);
    expect((await readGroupSpace(entry.storage))!.members.length, 2);
  });

  test('changes for a space never joined ask for an invite', () async {
    final support = await temp('group-none-');
    final source = await temp('group-src-');
    final storage = LocalVaultStorage(source);
    await createGroupSpace(
      storage,
      const GroupSpace(
        id: 'g',
        name: 'G',
        members: [GroupMember(id: 'a', name: 'A')],
      ),
    );
    await storage.writeText('notes/x.typ', '= X\n');
    final bundle = await buildGroupBundle(
      storage,
      memberId: 'a',
      now: DateTime.utc(2026),
    );
    final registry = VaultRegistry(File('${support.path}/vaults.json'), [], '');
    await expectLater(
      openGroupBundle(
        registry,
        bundle.zip,
        peek: peekGroupBundle(bundle.zip)!,
        askWho: (_, people) async => groupMemberNamed('B', people),
        supportDirectory: support,
      ),
      throwsStateError,
    );
  });
}
