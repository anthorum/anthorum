import 'dart:convert';
import 'dart:io';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';
import '../sync/support/webdav_server.dart';

class _Workspace extends WorkspaceController {
  _Workspace()
    : super(taskScheduler: TaskScheduler(), reconcileTasks: (_) async {});
  @override
  Future<void> refreshIndex({
    bool updateStatus = true,
    bool always = false,
  }) async {}
}

String _page(String id, String title, String body) =>
    replaceNoteHeader('$body\n', NoteMetadataDraft(id: id, title: title));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  for (final joins in [false, true]) {
    test('sync takes a page ${joins ? 'joined' : 'renamed'} in the app without '
        'a question', () async {
      final remote = <String, RemoteFile>{};
      final server = await webDavServer(remote);
      final dir = await Directory.systemTemp.createTemp('rename-sync-');
      final vault = Vault(dir);
      final workspace = _Workspace()..vault = vault;
      addTearDown(() async {
        workspace.dispose();
        await server.close(force: true);
        await deleteTempDir(dir);
      });
      await vault.ensureCreated();
      await vault.storage.writeText('notes/Old.typ', _page('p1', 'Old', 'One'));
      await vault.storage.writeText('notes/Two.typ', _page('p2', 'Two', 'Two'));
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      workspace
        ..index = await scanVaultStorage(vault.storage)
        ..linkResolver = LinkResolver(workspace.index!.notes);
      if (joins) {
        await workspace.mergeDuplicate(
          await workspace.previewDuplicateMerge(
            'notes/Two.typ',
            'notes/Old.typ',
          ),
        );
      }
      final from = joins ? 'notes/Two.typ' : 'notes/Old.typ';
      if (joins) {
        workspace
          ..index = await scanVaultStorage(vault.storage)
          ..linkResolver = LinkResolver(workspace.index!.notes);
      }
      final renamed = await workspace.renameNote(from, 'New');
      expect(renamed.succeeded, isTrue, reason: renamed.message);
      final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(result.conflicts, 0);
      expect(await loadSyncConflicts(vault), isEmpty);
      expect(remote, isNot(contains('notes/Old.typ')));
      expect(
        utf8.decode(remote['notes/New.typ']!.bytes),
        contains(joins ? 'p2' : 'p1'),
      );
    });
  }
}
