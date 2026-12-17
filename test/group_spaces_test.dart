import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/group_spaces.dart';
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

  test('start, invite, join, and changes come back', () async {
    final mySupport = await temp('group-me-');
    final mine = VaultRegistry(File('${mySupport.path}/vaults.json'), [], '');
    final entry = await createGroupVault(
      mine,
      name: 'UX group project',
      you: 'Andre',
      supportDirectory: mySupport,
    );
    final space = (await groupSpaces(mine.entries))[entry.id]!;
    expect(groupSpaceSubtitle(space), 'Group space · 1 member');
    await entry.storage.writeText('notes/plan.typ', '= Plan\n');
    final invite = await buildGroupInvite(
      entry.storage,
      memberId: 'andre',
      now: DateTime.utc(2026, 12, 15),
    );

    final herSupport = await temp('group-ana-');
    final hers = VaultRegistry(File('${herSupport.path}/vaults.json'), [], '');
    final joined = await openGroupBundle(
      hers,
      invite.zip,
      peek: peekGroupBundle(invite.zip)!,
      askName: () async => 'Ana',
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
      askName: () async => fail('no name needed for a known space'),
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
        askName: () async => 'B',
        supportDirectory: support,
      ),
      throwsStateError,
    );
  });
}
