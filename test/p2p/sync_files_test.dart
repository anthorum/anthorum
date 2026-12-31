import 'dart:io';

import 'package:anthorum/p2p/sync_files.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

final _sync = DateTime.utc(2026, 1, 1, 12);

SyncFile _file(String path, int minutes) =>
    (path: path, size: 1, modified: _sync.add(Duration(minutes: minutes)));

void main() {
  test('only the files a vault syncs are listed', () async {
    final root = await Directory.systemTemp.createTemp('sync-files-');
    addTearDown(() => deleteTempDir(root));
    final storage = Vault(root).storage;
    await storage.writeText('notes/a.typ', 'four');
    await storage.writeText('.anthorum/sync_history.jsonl', 'x');
    await storage.writeText('_index/index.json', 'x');
    final files = (await listSyncFiles(storage))!;
    expect(
      [for (final file in files) (file.path, file.size)],
      [('notes/a.typ', 4)],
    );
    // The open vault comes wrapped, with its extensions.
    final open = CompositeVaultStorage(storage, {});
    expect(await listSyncFiles(open), files);
    expect(localVaultFolder(open), same(storage));
  });

  test('a file copied in with its old date waits', () {
    final files = [_file('notes/a.typ', -5), _file('assets/old.jpg', -500)];
    expect(filesWaiting(files, lastSync: _sync, known: {'notes/a.typ': null}), {
      'assets/old.jpg',
    });
  });

  test('a file changed after the last sync waits, however it changed', () {
    final files = [_file('notes/old.typ', -5), _file('notes/new.typ', 5)];
    expect(filesWaiting(files, lastSync: _sync), {'notes/new.typ'});
    expect(filesWaiting(files, lastSync: null), isEmpty);
    expect(filesWaiting(files, lastSync: _sync, pending: {'notes/old.typ'}), {
      'notes/old.typ',
      'notes/new.typ',
    });
  });

  test('what the device sent or took does not wait until it changes', () {
    final file = _file('notes/a.typ', 5);
    Set<String> waiting(DateTime at) => filesWaiting(
      [file],
      lastSync: _sync,
      pending: {'notes/a.typ'},
      exchanged: {'notes/a.typ': at},
    );
    expect(waiting(file.modified), isEmpty);
    expect(waiting(_sync.add(const Duration(minutes: 4))), {'notes/a.typ'});
  });

  test('a file deleted here waits, also one it had taken before', () {
    Set<String> waiting(Map<String, DateTime> exchanged) => filesWaiting(
      const [],
      lastSync: _sync,
      pending: {'notes/gone.typ', '_system/index/x.json'},
      exchanged: exchanged,
    );
    expect(waiting(const {}), {'notes/gone.typ'});
    expect(waiting({'notes/gone.typ': _sync}), {'notes/gone.typ'});
    // Deleted by another program: only the record of the last run knows.
    expect(filesWaiting(const [], lastSync: _sync, known: {'notes/x.typ': 1}), {
      'notes/x.typ',
    });
  });
}
