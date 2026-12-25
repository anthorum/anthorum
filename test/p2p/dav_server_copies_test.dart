import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/sync_versions.dart';
import 'package:anthorum/vault.dart';

import '../support/temp_dir.dart';

/// What a paired device's write replaces on this device stays in Older
/// versions, and a move never loses the file it moves.
void main() {
  late Vault vault;
  late int port;

  setUp(() async {
    final root = await Directory.systemTemp.createTemp('dav-copies-');
    addTearDown(() => deleteTempDir(root));
    vault = Vault(root);
    await vault.ensureCreated();
    final server = VaultDavServer(
      storage: vault.storage,
      password: 'secret',
      generation: vault.writeGeneration,
      onWritten: (path) =>
          vault.restoreWriteMarkers(path, stale: true, pendingSync: true),
    );
    port = await server.start();
    addTearDown(server.close);
  });

  Future<int> send(
    String method,
    String path, {
    String? body,
    Map<String, String> headers = const {},
  }) async {
    final client = HttpClient();
    try {
      final request = await client.openUrl(
        method,
        Uri.parse('http://127.0.0.1:$port${VaultDavServer.rootPath}$path'),
      );
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Basic ${base64Encode(utf8.encode('peer:secret'))}',
      );
      headers.forEach(request.headers.set);
      if (body != null) request.add(utf8.encode(body));
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    } finally {
      client.close();
    }
  }

  Future<int> move(String from, String to, {bool overwrite = true}) => send(
    'MOVE',
    from,
    headers: {
      'Destination': 'http://127.0.0.1:$port${VaultDavServer.rootPath}$to',
      if (!overwrite) 'Overwrite': 'F',
    },
  );

  Future<List<String>> kept(String path) async => [
    for (final v in await listSyncVersions(vault.storage))
      if (v.path == path) await vault.storage.readText(v.copyPath),
  ];

  test('a note a paired device replaces is kept as an older version', () async {
    await vault.storage.writeText('notes/a.typ', 'mine');
    expect(await send('PUT', 'notes/a.typ', body: 'theirs'), 204);
    expect(await vault.storage.readText('notes/a.typ'), 'theirs');
    expect(await kept('notes/a.typ'), ['mine']);
  });

  test('a note moved onto itself stays', () async {
    await vault.storage.writeText('notes/a.typ', 'mine');
    expect(await move('notes/a.typ', 'notes/a.typ'), 403);
    expect(await vault.storage.readText('notes/a.typ'), 'mine');
  });

  test('a note that a moved one replaces is kept', () async {
    await vault.storage.writeText('notes/a.typ', 'moved');
    await vault.storage.writeText('notes/b.typ', 'mine');
    expect(await move('notes/a.typ', 'notes/b.typ'), 204);
    expect(await vault.storage.readText('notes/b.typ'), 'moved');
    expect(await kept('notes/b.typ'), ['mine']);
  });

  test('a paired device that writes on in one note leaves one copy', () async {
    await vault.storage.writeText('notes/a.typ', 'mine');
    for (final text in ['t', 'th', 'the']) {
      expect(await send('PUT', 'notes/a.typ', body: text), 204);
    }
    expect(await kept('notes/a.typ'), ['mine']);
    // What is written here in between is kept again.
    await vault.saveNote('notes/a.typ', 'mine again');
    expect(await send('PUT', 'notes/a.typ', body: 'theirs'), 204);
    expect(await kept('notes/a.typ'), ['mine again', 'mine']);
  });

  test('a new spelling of a name never deletes the note', () async {
    await vault.storage.writeText('notes/a.typ', 'mine');
    final free = !await vault.storage.exists('notes/A.typ');
    expect(await move('notes/a.typ', 'notes/A.typ'), free ? 201 : 412);
    expect(await vault.storage.readText('notes/A.typ'), 'mine');
  });
}
