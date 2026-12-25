import 'dart:convert';
import 'dart:io';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/vault.dart';
import 'package:flutter_test/flutter_test.dart';

import '../sync_hard/dav.dart';

/// Folder names that mean something in an address: a space, letters outside
/// ASCII, `#`, `?`, `:` and `%`.
void main() {
  Future<(Dav, Vault, Future<SyncResult> Function())> open(
    String remoteFolder,
  ) async {
    final server = Dav(root: '/remote.php/dav/files/alice/$remoteFolder/');
    await server.start();
    final dir = await Directory.systemTemp.createTemp('folder-names-');
    addTearDown(() async {
      await server.server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    return (
      server,
      vault,
      () => NextcloudSync(
        NextcloudConfig(
          serverUrl: 'http://127.0.0.1:${server.port}',
          username: 'alice',
          password: 'x',
          remoteFolder: remoteFolder,
        ),
      ).sync(vault),
    );
  }

  for (final folder in ['My Vault', 'Diário']) {
    test('a vault syncs with the cloud folder "$folder"', () async {
      final (server, vault, sync) = await open(folder);
      server.folders['notes'] = '"n"';
      server.put('notes/there.typ', utf8.encode('= There'));
      await vault.saveNote('notes/here.typ', '= Here');

      await sync();
      await sync();

      expect(await vault.readText('notes/there.typ'), '= There');
      expect(utf8.decode(server.files['notes/here.typ']!.bytes), '= Here');
    });
  }

  for (final folder in ['C# notes', 'why?', 'Re: trip', '50% off']) {
    test('a note in a new folder "$folder" reaches the server', () async {
      final (server, vault, sync) = await open('TyLogVault');
      final path = 'notes/$folder/deep/a.typ';
      await vault.saveNote(path, '= A');
      await vault.saveNote('$folder/top.typ', '= Top');

      await sync();

      expect(utf8.decode(server.files[path]!.bytes), '= A');
      expect(
        server.folders.keys,
        containsAll(['notes/$folder', 'notes/$folder/deep']),
      );
    });
  }
}
