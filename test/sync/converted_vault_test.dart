import 'dart:convert';
import 'dart:io';
import 'package:anthorum_core/anthorum_core.dart' show renameVaultHelper;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/vault.dart';
import '../support/dav.dart';
import 'support/big_sync.dart';

/// One device converted its notes (`anthorum rename-helper`) while Nextcloud
/// got newer versions of some under the old name, and a program keeps writing.
/// Every edit must survive, without a question, and end the same everywhere.
void main() {
  test('a converted vault meets newer notes with the old name', () async {
    const count = 150; // Run with 1500 on 24 Dec 2026.
    final d = Dav()..gzipGets = true;
    await d.start();
    final tmp = await Directory.systemTemp.createTemp('hard-convert');
    addTearDown(() async {
      await d.server.close(force: true);
      await tmp.delete(recursive: true);
    });
    final mac = Vault(Directory('${tmp.path}/mac'));
    final phone = Vault(Directory('${tmp.path}/phone'));
    await mac.ensureCreated();
    await phone.ensureCreated();
    // The conversion rewrites every note, so the sync asks once.
    Future<SyncResult> sync(Vault v) => syncSayingYes(
      v,
      () => NextcloudSync(
        NextcloudConfig(
          serverUrl:
              'http://127.0.0.1:${d.port}/remote.php/dav/files/alice/TyLogVault',
          username: 'alice',
          password: 'x',
        ),
      ),
    );

    String news(int i, int version, {bool owner = false}) =>
        '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(\n  id: "news-$i",\n  kind: "news-item",\n'
        '  properties: ("seen": "$version",${owner ? ' "owner": "news-bot",' : ''}),\n)\n'
        'Version $version of item $i #tylog.tag("news")\n';
    String note(int i, String body) =>
        '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(id: "n$i", title: "N$i")\n$body';
    String item(int i) => 'notes/records/news-item/news-$i.typ';
    // Both devices got every note from the server, so neither has kept the
    // text they last agreed on.
    for (final folder in [
      'notes',
      'notes/records',
      'notes/records/news-item',
    ]) {
      d.folders[folder] = d.tag();
    }
    for (var i = 0; i < count; i++) {
      d.put('notes/n$i.typ', utf8.encode(note(i, 'text $i\nsecond line\n')));
    }
    for (var i = 0; i < 40; i++) {
      d.put(item(i), utf8.encode(news(i, 1, owner: i >= 20)));
    }
    for (final v in [mac, phone, mac, phone]) {
      expect((await sync(v)).conflicts, 0);
    }

    // Nextcloud moves on under the old name.
    for (var i = 0; i < 31; i++) {
      d.put(item(i), utf8.encode(news(i, 2, owner: i >= 20)));
    }
    d.put('notes/n1.typ', utf8.encode(note(1, 'text changed\nsecond line\n')));
    d.put('notes/n2.typ', utf8.encode(note(2, 'text 2\n')));
    await renameVaultHelper(
      Directory('${tmp.path}/mac'),
      backup: Directory('${tmp.path}/backup'),
    );
    // The phone wrote too, and has not synced since.
    await phone.storage.writeText(
      'notes/n3.typ',
      note(3, 'text of the phone\nsecond line\n'),
    );
    // The news program writes during the upload.
    var puts = 0;
    d.before = (method, path) {
      if (method != 'PUT' || path.contains('.anthorum')) return;
      if (++puts % 10 == 0) {
        final i = (puts ~/ 10) % 40;
        d.put(item(i), utf8.encode(news(i, 2 + puts, owner: i >= 20)));
      }
    };
    var conflicts = 0;
    for (var pass = 0; pass < 2; pass++) {
      try {
        conflicts += (await sync(mac)).conflicts;
      } on HttpException catch (error) {
        // Written between the listing and the download: the next pass's work.
        expect(error.message, contains('checksum mismatch'));
      }
    }
    d.before = null;
    for (final v in [phone, mac, phone, mac, phone]) {
      conflicts += (await sync(v)).conflicts;
    }
    expect(conflicts, 0);
    expect(await loadSyncConflicts(mac), isEmpty);
    expect(await loadSyncConflicts(phone), isEmpty);

    for (final path in [
      for (var i = 0; i < count; i++) 'notes/n$i.typ',
      for (var i = 0; i < 40; i++) item(i),
    ]) {
      final server = utf8.decode(d.files[path]!.bytes);
      expect(await mac.storage.readText(path), server, reason: path);
      expect(await phone.storage.readText(path), server, reason: path);
      // One name in one note, whichever it is.
      expect(
        server.contains('#import "/_system/tylog.typ" as tylog') &&
                !server.contains('anthorum') ||
            !server.contains('tylog'),
        isTrue,
        reason: server,
      );
    }
    Future<String> read(String path) => mac.storage.readText(path);
    expect(await read('notes/n0.typ'), contains('#anthorum.note'.substring(1)));
    expect(await read('notes/n1.typ'), contains('text changed'));
    expect(await read('notes/n2.typ'), isNot(contains('second line')));
    expect(await read('notes/n3.typ'), contains('text of the phone'));
    for (var i = 0; i < 31; i++) {
      expect(await read(item(i)), isNot(contains('Version 1 ')), reason: '$i');
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
