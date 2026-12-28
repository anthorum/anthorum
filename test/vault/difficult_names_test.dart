import 'dart:io';

import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/group_spaces.dart';
import 'package:anthorum/import/vault_import.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/nfc.dart';
import 'package:anthorum/share_spaces.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/safe_file_name.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/difficult_names.dart';
import '../support/temp_dir.dart';
import '../sync/support/webdav_server.dart';

/// Each way a page leaves or enters a vault, with the names that go wrong.
/// The backup has the same round trip in `encrypted_backup_test.dart`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Directory temp(String name) {
    final dir = Directory.systemTemp.createTempSync('difficult-$name-');
    addTearDown(() => deleteTempDir(dir));
    return dir;
  }

  String page(int number, String title) => replaceNoteHeader(
    'Text of page $number\n',
    NoteMetadataDraft(id: 'page-$number', title: title, tags: ['shared']),
  );

  /// A vault with one page for each name.
  Future<Vault> vault() async {
    final vault = Vault(temp('vault'));
    await vault.ensureCreated();
    for (final (number, name) in difficultNames.indexed) {
      await vault.storage.writeText('notes/$name.typ', page(number, name));
    }
    return vault;
  }

  /// Path to text of all pages; a disk may spell an accent its own way.
  Future<Map<String, String>> pages(VaultStorage storage) async => {
    for (final entry in await storage.list(recursive: true))
      if (entry.path.startsWith('notes/') && entry.path.endsWith('.typ'))
        nfcPath(entry.path): await storage.readText(entry.path),
  };

  test('sync brings every page to the other device', () async {
    HttpOverrides.global = null; // the binding answers every request with 400
    final server = await webDavServer({});
    addTearDown(() => server.close(force: true));
    Future<void> sync(Vault vault) =>
        NextcloudSync(nextcloudConfig(server)).sync(vault);
    final here = await vault();
    final there = Vault(temp('there'));
    await there.ensureCreated();
    final all = await pages(here.storage);
    expect(all, hasLength(difficultNames.length));
    await sync(here);
    await sync(there);
    expect(await pages(there.storage), all);
    // And back: a change of each page.
    for (final path in [...all.keys]) {
      await there.saveNote(path, all[path] = '${all[path]}More\n');
    }
    await sync(there);
    await sync(here);
    expect(await pages(here.storage), all);
    expect(await loadSyncConflicts(here), isEmpty);
  });

  test('a share file holds every page', () async {
    final storage = (await vault()).storage;
    final file = await buildShareFile(
      storage,
      await scanVaultStorage(storage),
      newShareRecord(name: 'All', tags: ['shared']),
    );
    final support = temp('support');
    final opened = await openSharedPackage(
      VaultRegistry(File('${support.path}/vaults.json'), [], ''),
      await readShareFile(file.bytes, passphrase: file.passphrase),
      supportDirectory: support,
    );
    final index = await scanVaultStorage(opened.entry.storage);
    expect({
      for (final note in index.notes) note.title,
    }, containsAll(difficultNames));
    for (final (number, name) in difficultNames.indexed) {
      final note = index.notes.singleWhere((note) => note.title == name);
      expect(
        await opened.entry.storage.readText(note.path),
        contains('Text of page $number\n'),
      );
    }
  });

  test('a group invite holds every page', () async {
    final mine = temp('mine'), hers = temp('hers');
    final entry = await createGroupVault(
      VaultRegistry(File('${mine.path}/vaults.json'), [], ''),
      name: 'Group',
      you: 'Teo',
      supportDirectory: mine,
    );
    for (final (number, name) in difficultNames.indexed) {
      await entry.storage.writeText('notes/$name.typ', page(number, name));
    }
    final invite = await buildGroupInvite(
      entry.storage,
      memberId: 'teo',
      now: DateTime.utc(2026, 12, 15),
    );
    final joined = await openGroupBundle(
      VaultRegistry(File('${hers.path}/vaults.json'), [], ''),
      invite.zip,
      peek: peekGroupBundle(invite.zip)!,
      askWho: (_, people) async => groupMemberNamed('Ana', people),
      supportDirectory: hers,
    );
    expect(await pages(joined.entry.storage), await pages(entry.storage));
  });

  test('an import brings every page', () async {
    final source = LocalVaultStorage(temp('source'));
    final target = LocalVaultStorage(temp('target'));
    final database = AnthorumDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    for (final (number, name) in difficultNames.indexed) {
      await source.writeText('$name.md', 'Text of page $number');
    }
    // Stands in for the native library, which CI does not build.
    Future<ConvertedVaultNote?> convert(
      String dialect,
      String path,
      String markdown,
    ) async {
      final title = path.substring(0, path.length - 3);
      return (
        relPath: 'notes/${safeNoteFileName(title)}.typ',
        typst: replaceNoteHeader(
          '$markdown\n',
          NoteMetadataDraft(id: title, title: title),
        ),
        title: title,
        kind: 'note',
        date: null,
        aliases: <String>[],
        referencedAssets: <String>[],
        wikilinkTargets: <String>[],
        diagnostics: <String>[],
      );
    }

    await importVault(
      opened: Vault.withStorage(target),
      source: source,
      dialect: 'obsidian',
      database: database,
      notes: const [],
      onProgress: (_) {},
      cancelled: () => false,
      converter: convert,
    );
    final texts = (await pages(target)).values.toList();
    for (final (number, name) in difficultNames.indexed) {
      expect(
        texts.where((text) => text.contains('Text of page $number\n')),
        hasLength(1),
        reason: name,
      );
    }
  });

  test('a page takes every name, and its links follow', () async {
    final storage = LocalVaultStorage(temp('rename'));
    final opened = Vault.withStorage(storage);
    await opened.ensureCreated();
    final workspace = _Workspace()..vault = opened;
    addTearDown(workspace.dispose);
    for (final (number, name) in difficultNames.indexed) {
      await storage.writeText('notes/old.typ', page(number, 'Old'));
      await storage.writeText(
        'notes/link.typ',
        '#import "/_system/anthorum.typ" as anthorum\n'
            '#anthorum.ref-note("Old")[Old]\n',
      );
      workspace.index = await scanVaultStorage(storage);
      workspace.linkResolver = LinkResolver(workspace.index!.notes);
      final result = await workspace.renameNote('notes/old.typ', name);
      expect(result.succeeded, isTrue, reason: '$name: ${result.message}');
      expect(await storage.exists('notes/old.typ'), isFalse, reason: name);
      final text = await storage.readText(result.path!);
      expect(text, contains('Text of page $number\n'));
      expect(scanNote(result.path!, text).title, name.trim());
      final index = await scanVaultStorage(storage);
      expect(index.backlinksByTarget[result.path], [
        'notes/link.typ',
      ], reason: name);
      await storage.delete(result.path!);
    }
  });
}

class _Workspace extends WorkspaceController {
  _Workspace()
    : super(taskScheduler: TaskScheduler(), reconcileTasks: (_) async {});
  @override
  Future<void> refreshIndex({
    bool updateStatus = true,
    bool always = false,
  }) async {}
}
