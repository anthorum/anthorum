import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/vault.dart';

import '../support/temp_dir.dart';
import '../sync/support/webdav_server.dart';

void main() {
  test('unrelated new files do not protect a deleted synced article', () async {
    final s = await _scenario('articles/a.typ', 'article');
    await s.vault.storage.delete('articles/a.typ');
    await s.vault.storage.writeText('daily/2026/12/d.typ', 'daily');
    await s.vault.storage.writeText('_system/revisions/note-x.json', '{}');
    await s.vault.storage.writeText('screenshots/s.typ', 'screenshot');
    final result = await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault);
    expect(result.conflicts, 0);
    expect(s.remote, isNot(contains('articles/a.typ')));
  });

  test(
    'unrelated new files do not protect a locally edited then deleted article',
    () async {
      final s = await _scenario('articles/a.typ', 'article');
      await s.vault.storage.writeText('articles/a.typ', 'edited locally');
      await s.vault.storage.delete('articles/a.typ');
      await s.vault.storage.writeText('daily/2026/12/d.typ', 'daily');
      await s.vault.storage.writeText('_system/revisions/note-x.json', '{}');
      await s.vault.storage.writeText('screenshots/s.typ', 'screenshot');
      final result = await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault);
      expect(result.conflicts, 0);
      expect(s.remote, isNot(contains('articles/a.typ')));
    },
  );

  test('same-folder new file keeps possible rename conflict', () async {
    final s = await _scenario('notes/old.typ', 'old body');
    await s.vault.storage.delete('notes/old.typ');
    await s.vault.storage.writeText('notes/new.typ', 'edited body');
    final result = await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault);
    expect(result.conflicts, 1);
    expect(s.remote, contains('notes/old.typ'));
    expect(utf8.decode(s.remote['notes/old.typ']!.bytes), 'old body');
    expect(utf8.decode(s.remote['notes/new.typ']!.bytes), 'edited body');
  });

  test('changed server copy conflicts with local deletion', () async {
    final s = await _scenario('articles/a.typ', 'original');
    s.remote['articles/a.typ'] = remoteText('changed on server');
    await s.vault.storage.delete('articles/a.typ');
    final result = await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault);
    expect(result.conflicts, 1);
    expect(s.remote, contains('articles/a.typ'));
    expect(utf8.decode(s.remote['articles/a.typ']!.bytes), 'changed on server');
  });
}

class _Scenario {
  _Scenario(this.remote, this.server, this.dir) : vault = Vault(dir);
  final Map<String, RemoteFile> remote;
  final HttpServer server;
  final Directory dir;
  final Vault vault;
  Future<void> close() async {
    await server.close(force: true);
    await deleteTempDir(dir);
  }
}

Future<_Scenario> _scenario(String path, String body) async {
  final remote = <String, RemoteFile>{};
  final server = await webDavServer(remote);
  final dir = await Directory.systemTemp.createTemp('w62_delete_rename_');
  final scenario = _Scenario(remote, server, dir);
  addTearDown(scenario.close);
  await scenario.vault.ensureCreated();
  await scenario.vault.storage.writeText(path, body);
  await NextcloudSync(nextcloudConfig(server)).sync(scenario.vault);
  return scenario;
}
