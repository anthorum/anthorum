// W62.B4 acceptance: the A24 case (2026-12-04) against the real Nextcloud.
// A device edits an article, deletes it, and has a new note in another folder
// in the same sync: the deletion goes up with no conflict and is not
// resurrected by the other device. A same-folder rename still keeps content.
// Uses a scratch remote folder, never the production vault folder. Runs only
// with NC_URL/NC_USER/NC_PW set.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/vault.dart';
import '../support/temp_dir.dart';

final _env = Platform.environment;
final _configured = [
  'NC_URL',
  'NC_USER',
  'NC_PW',
].every((key) => (_env[key] ?? '').isNotEmpty);

const _article = 'articles/habr.com - test article.typ';

void main() {
  late NextcloudConfig config;

  setUp(() {
    final folder =
        'AnthorumW62Scratch-${DateTime.now().millisecondsSinceEpoch}';
    config = NextcloudConfig(
      serverUrl: _env['NC_URL'] ?? '',
      username: _env['NC_USER'] ?? '',
      password: _env['NC_PW'] ?? '',
      remoteFolder: folder,
    );
    addTearDown(() => _deleteRemote(config, folder));
  });

  Future<Vault> device() async {
    final dir = await Directory.systemTemp.createTemp('anthorum_w62_');
    addTearDown(() => deleteTempDir(dir));
    final vault = Vault(dir);
    await vault.ensureCreated();
    return vault;
  }

  test(
    'edit, delete and a new note elsewhere: clean delete, no resurrection',
    () async {
      final phone = await device();
      final mac = await device();
      await phone.storage.writeText(_article, 'rating: none\nbody\n');
      expect((await NextcloudSync(config).sync(phone)).conflicts, 0);
      expect((await NextcloudSync(config).sync(mac)).conflicts, 0);
      expect(await mac.storage.exists(_article), isTrue);

      // The phone writes the rating, syncs, then deletes the article and
      // captures a new note in another folder before the next sync.
      await phone.storage.writeText(_article, 'rating: shit\nbody\n');
      expect((await NextcloudSync(config).sync(phone)).conflicts, 0);
      await phone.storage.delete(_article);
      await phone.storage.writeText('notes/new idea.typ', 'new\n');
      final up = await NextcloudSync(config).sync(phone);
      expect(up.conflicts, 0);
      expect(up.deletedRemote, 1);

      final down = await NextcloudSync(config).sync(mac);
      expect(down.conflicts, 0);
      expect(await mac.storage.exists(_article), isFalse);
      expect(await mac.storage.readText('notes/new idea.typ'), 'new\n');

      // Neither device brings it back on later passes.
      expect((await NextcloudSync(config).sync(mac)).conflicts, 0);
      expect((await NextcloudSync(config).sync(phone)).conflicts, 0);
      expect(await phone.storage.exists(_article), isFalse);
      expect(await mac.storage.exists(_article), isFalse);
    },
    skip: !_configured,
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'a rename in the same folder keeps the content on both devices',
    () async {
      final phone = await device();
      final mac = await device();
      await phone.storage.writeText('notes/old name.typ', 'keep me\n');
      expect((await NextcloudSync(config).sync(phone)).conflicts, 0);
      expect((await NextcloudSync(config).sync(mac)).conflicts, 0);

      await phone.storage.writeText('notes/new name.typ', 'keep me\n');
      await phone.storage.delete('notes/old name.typ');
      await NextcloudSync(config).sync(phone);
      await NextcloudSync(config).sync(mac);

      expect(await mac.storage.readText('notes/new name.typ'), 'keep me\n');
      expect(await phone.storage.readText('notes/new name.typ'), 'keep me\n');
    },
    skip: !_configured,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

Future<void> _deleteRemote(NextcloudConfig config, String folder) async {
  if (config.serverUrl.isEmpty) return;
  final client = HttpClient();
  try {
    final base = config.serverUrl.replaceAll(RegExp(r'/+$'), '');
    final request = await client.deleteUrl(
      Uri.parse('$base/remote.php/dav/files/${config.username}/$folder'),
    );
    request.headers
      ..set(
        HttpHeaders.authorizationHeader,
        'Basic ${base64Encode(utf8.encode('${config.username}:${config.password}'))}',
      )
      ..set(HttpHeaders.userAgentHeader, 'Mozilla/5.0 (TyLog W62 test)');
    await (await request.close()).drain<void>();
  } finally {
    client.close(force: true);
  }
}
