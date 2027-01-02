// The role in the open box follows the list of people, whatever happens at the
// same moment.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/unsaved_text.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/memory_vault.dart';
import '../support/scan_inspector.dart';
import '../support/temp_dir.dart';

GroupSpace _trip(GroupRole ana) => GroupSpace(
  id: 'trip-1',
  name: 'Trip',
  rolesAt: 1,
  members: [
    const GroupMember(
      id: 'teo',
      name: 'Teo',
      role: GroupRole.owner,
      knowsRoles: true,
    ),
    GroupMember(id: 'ana', name: 'Ana', role: ana, knowsRoles: true),
  ],
);

class _Vault extends MemoryVault {
  /// Runs before each write and read of a file.
  Future<void> Function(String path)? onWrite, onRead;

  void role(GroupRole ana) =>
      files[groupSpacePath] = utf8.encode(jsonEncode(_trip(ana).toJson()));

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    await onWrite?.call(path);
    await super.writeBytes(path, bytes);
  }

  @override
  Future<Uint8List> readBytes(String path) async {
    await onRead?.call(path);
    return super.readBytes(path);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(WorkspaceController, _Vault)> open() async {
    final storage = _Vault();
    await Vault.withStorage(storage).ensureCreated();
    await createGroupSpace(storage, _trip(GroupRole.edit));
    await writeGroupMe(storage, 'ana');
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'trip', name: 'Trip', path: '/trip'),
      storage: storage,
    );
    expect(controller.groupReadOnly, isFalse);
    return (controller, storage);
  }

  test('no page is changed until a new device knows whose it is', () async {
    final storage = _Vault();
    await Vault.withStorage(storage).ensureCreated();
    await createGroupSpace(storage, _trip(GroupRole.read));
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    var asked = 0;
    controller.onGroupChanged = () => asked++;
    await controller.openVault(
      const VaultEntry(id: 'trip', name: 'Trip', path: '/trip'),
      storage: storage,
    );
    expect(controller.groupReadOnly, isTrue);
    expect(controller.readOnlyLine, WorkspaceController.whoLine);
    await pumpEventQueue();
    expect(asked, greaterThan(0));

    // The one who only reads goes on reading, the owner writes.
    await writeGroupMe(storage, 'ana');
    await controller.reloadGroupRole();
    expect(controller.readOnlyLine, WorkspaceController.readsOnlyLine);
    await writeGroupMe(storage, 'teo');
    await controller.reloadGroupRole();
    expect(controller.groupReadOnly, isFalse);

    // Where everyone edits, nobody has to say it first.
    await storage.delete(groupMePath);
    storage.role(GroupRole.edit);
    await controller.reloadGroupRole();
    expect(controller.groupReadOnly, isFalse);
  });

  test('a role given back while the page is saved counts', () async {
    final (controller, storage) = await open();
    storage.role(GroupRole.read);
    controller
      ..note = 'notes/b.typ'
      ..source = ''
      ..edit('typed');
    var given = false;
    storage.onWrite = (path) async {
      if (path != 'notes/b.typ' || given) return;
      given = true;
      storage.role(GroupRole.edit);
      await controller.reloadGroupRole();
    };
    await controller.reloadGroupRole();
    expect(given, isTrue);
    expect(controller.groupReadOnly, isFalse);
  });

  test(
    'a box that stays, as another did not open, reads the role again',
    () async {
      final (controller, storage) = await open();
      final folder = Directory.systemTemp.createTempSync('role-change-');
      addTearDown(() => deleteTempDir(folder));
      File('${folder.path}/file').createSync();
      controller.unsavedStore = UnsavedTextStore(
        Directory('${folder.path}/file/no-folder'),
      );
      final reads = <String>[];
      // The first opening reads it a second time, a moment later.
      await pumpEventQueue();
      final next = _Vault();
      await Vault.withStorage(next).ensureCreated();
      // Typed while the next folder is looked at, and no folder takes it.
      next.onRead = (_) async {
        if (controller.dirty) return;
        storage
          ..onRead = ((path) async => reads.add(path))
          ..role(GroupRole.read)
          ..full = true;
        controller
          ..note = 'notes/b.typ'
          ..source = ''
          ..edit('typed');
      };
      await controller.openVault(
        const VaultEntry(id: 'next', name: 'Next', path: '/next'),
        storage: next,
      );
      expect(controller.entry?.id, 'trip');
      expect(controller.dirty, isTrue);
      await pumpEventQueue();
      expect(reads, contains(groupSpacePath));
    },
  );
}
