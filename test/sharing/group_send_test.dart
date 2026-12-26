import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/group_spaces.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

void main() {
  test('changes count as sent only when the file left the app', () async {
    final dir = await Directory.systemTemp.createTemp('group-send-');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    await createGroupSpace(
      storage,
      const GroupSpace(
        id: 'ux-group',
        name: 'UX group',
        members: [GroupMember(id: 'ines', name: 'Ines')],
      ),
    );
    await storage.writeText('notes/plan.typ', '= Plan\n');
    Future<int> pending() async => (await pendingGroupChanges(
      storage,
      memberId: 'ines',
      now: DateTime.now(),
    )).length;
    Future<void> send(GroupFile file, Future<bool> Function() share) =>
        sendGroupFile(
          storage,
          file,
          memberId: 'ines',
          share: (_) => share(),
        );

    await send(GroupFile.changes, () async => false);
    expect(await pending(), 1);
    await expectLater(
      send(GroupFile.changes, () => throw const FileSystemException('full')),
      throwsA(isA<FileSystemException>()),
    );
    expect(await pending(), 1);
    await send(GroupFile.changes, () async => true);
    expect(await pending(), 0);
    var again = 0;
    await send(GroupFile.lastChanges, () async => ++again > 0);
    expect(again, 1);
  });
}
