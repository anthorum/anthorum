import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';
import 'support/webdav_server.dart';

/// A page deleted while a sync is sending it is no fault of that sync.
void main() {
  for (final known in [false, true]) {
    test('a page deleted while it is sent, known to the server: $known, '
        'does not fail the sync', () async {
      final remote = <String, RemoteFile>{};
      final server = await webDavServer(remote);
      final root = await Directory.systemTemp.createTemp('gone-while-sent-');
      addTearDown(() => server.close(force: true));
      addTearDown(() => deleteTempDir(root));
      final storage = _Vanishing(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      const gone = 'notes/gone.typ', other = 'notes/other.typ';
      if (known) {
        await vault.saveNote(gone, 'first');
        await NextcloudSync(nextcloudConfig(server)).sync(vault);
      }
      await vault.saveNote(gone, 'going away');
      await vault.saveNote(other, 'stays');

      storage.vanish = gone;
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(storage.vanish, isNull, reason: 'the page went during the sync');
      expect(utf8.decode(remote[other]!.bytes), 'stays');

      // The next sync takes the deletion along and leaves the rest alone.
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(await storage.exists(gone), isFalse);
      expect(remote.containsKey(gone), isFalse);
      expect(utf8.decode(remote[other]!.bytes), 'stays');
    });
  }
}

/// Deletes [vanish] in the moment it is read.
class _Vanishing extends LocalVaultStorage {
  _Vanishing(this.folder) : super(folder);

  final Directory folder;

  String? vanish;

  @override
  Future<Uint8List> readBytes(String path) async {
    if (path == vanish) {
      vanish = null;
      await File('${folder.path}/$path').delete();
    }
    return super.readBytes(path);
  }
}
