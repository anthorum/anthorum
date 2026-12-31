import 'dart:convert';
import 'dart:io';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/nextcloud_sync/day_join.dart';
import 'package:anthorum/vault.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/dav.dart';

/// Two new vaults that each have a page for today, at their first sync.
void main() {
  const path = 'daily/2026/12/2026-12-27.typ';
  final start = emptyDailyTemplate(path)!;
  final head = start.trimRight();

  String? join(String mine, String theirs) => switch (joinDayPages(
    local: utf8.encode(mine),
    remote: utf8.encode(theirs),
    path: path,
  )) {
    final bytes? => utf8.decode(bytes),
    null => null,
  };

  test('both typed lines stay, a blank line between', () {
    expect(
      join('${start}Buy milk\n', '${start}Call Ann\n'),
      '$head\n\nBuy milk\n\nCall Ann\n',
    );
  });

  test('empty lines on one side ask nothing', () {
    expect(join('$start\n\n', '${start}Call Ann'), '$head\n\nCall Ann\n');
  });

  test('a changed first line is left to the person', () {
    expect(
      join('${start}Buy milk\n', '${start.replaceFirst('= 2', '= Day 2')}x\n'),
      isNull,
    );
  });

  test('two copies of one page are not put below each other', () {
    // Paired again, or a sync record that was lost: the last line was changed
    // on one device, and both added one.
    expect(
      join(
        '${start}Slept well\n\nBuy milk and eggs\n',
        '${start}Slept well\n\nBuy milk today\n',
      ),
      isNull,
    );
  });

  test('two tasks may share the lines of their call', () {
    String task(String id) =>
        '#tylog.task(\n  id: "$id",\n  status: "todo",\n)[Do $id]\n';
    expect(
      join('$start${task('t1')}', '$start${task('t2')}'),
      '$head\n\n${task('t1')}\n${task('t2')}',
    );
  });

  Future<(Dav, Vault, Future<void> Function())> served(String text) async {
    final server = Dav();
    await server.start();
    final dir = await Directory.systemTemp.createTemp('day-join-');
    addTearDown(() async {
      await server.server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    final parts = path.split('/');
    for (var i = 1; i < parts.length; i++) {
      server.folders.putIfAbsent(parts.take(i).join('/'), server.tag);
    }
    server.put(path, utf8.encode(text));
    return (
      server,
      vault,
      () => NextcloudSync(
        NextcloudConfig(
          serverUrl: 'http://127.0.0.1:${server.port}',
          username: 'alice',
          password: 'x',
        ),
      ).sync(vault),
    );
  }

  test('a line corrected on both sides of a day page that came by download is '
      'asked about, not put in twice', () async {
    final (server, vault, sync) = await served('${start}Buy milk\n');
    await sync();
    await sync();
    expect(await vault.readText(path), '${start}Buy milk\n');

    await vault.storage.writeText(path, '${start}Buy milk and eggs\n');
    server.put(path, utf8.encode('${start}Buy oat milk\n'));
    await sync();

    expect(await vault.readText(path), '${start}Buy milk and eggs\n');
    expect((await loadSyncConflicts(vault)).single.path, path);
  });

  test('the first sync of two day pages asks nothing', () async {
    final (server, vault, sync) = await served('${start}Call Ann\n');
    await vault.storage.writeText(path, '${start}Buy milk\n');
    await sync();
    await sync();

    expect(await loadSyncConflicts(vault), isEmpty);
    expect(await vault.readText(path), '$head\n\nBuy milk\n\nCall Ann\n');
    expect(
      utf8.decode(server.files[path]!.bytes),
      '$head\n\nBuy milk\n\nCall Ann\n',
    );
  });
}
