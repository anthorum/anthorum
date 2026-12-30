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

  for (final during in [false, true]) {
    for (final joins in [false, true]) {
      test('a page ${joins ? 'joined and renamed' : 'renamed'} in the app '
          '${during ? 'while a sync runs' : 'before a sync'} leaves no old page '
          'and no question', () async {
        final remote = <String, RemoteFile>{};
        Future<void> Function()? atListing;
        final server = await webDavServer(
          remote,
          intercept: (request, path) async {
            if (request.method == 'PROPFIND') {
              final change = atListing;
              atListing = null;
              await change?.call();
            }
            return false;
          },
        );
        final dir = await Directory.systemTemp.createTemp('rename-sync-');
        final vault = Vault(dir);
        final storage = vault.storage;
        final workspace = _Workspace()..vault = vault;
        addTearDown(() async {
          workspace.dispose();
          await server.close(force: true);
          await deleteTempDir(dir);
        });
        Future<void> index() async {
          workspace
            ..index = await scanVaultStorage(storage)
            ..linkResolver = LinkResolver(workspace.index!.notes);
        }

        Future<SyncResult> sync() =>
            NextcloudSync(nextcloudConfig(server)).sync(vault);

        await vault.ensureCreated();
        await storage.writeText('notes/Old.typ', _page('p1', 'Old', 'One'));
        await storage.writeText('notes/Two.typ', _page('p2', 'Two', 'Second'));
        await sync();
        await index();

        Future<void> change() async {
          if (joins) {
            await workspace.mergeDuplicate(
              await workspace.previewDuplicateMerge(
                'notes/Two.typ',
                'notes/Old.typ',
              ),
            );
            await index();
          }
          final renamed = await workspace.renameNote(
            joins ? 'notes/Two.typ' : 'notes/Old.typ',
            'New',
          );
          expect(renamed.succeeded, isTrue, reason: renamed.message);
        }

        if (during) {
          atListing = change;
        } else {
          await change();
        }
        expect((await sync()).conflicts, 0);
        expect(atListing, isNull);
        expect((await sync()).conflicts, 0);
        expect(await loadSyncConflicts(vault), isEmpty);
        expect(
          remote.keys.where((path) => path.startsWith('notes/')),
          unorderedEquals(['notes/New.typ', if (!joins) 'notes/Two.typ']),
        );
        final text = utf8.decode(remote['notes/New.typ']!.bytes);
        expect(scanNote('notes/New.typ', text).id, joins ? 'p2' : 'p1');
        expect(text, contains('One'));
        if (joins) expect(text, contains('Second'));
      });
    }
  }
}
