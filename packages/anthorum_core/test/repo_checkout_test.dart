import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;

  Future<String> git(List<String> args) async {
    final r = await Process.run('git', ['-C', dir.path, ...args]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    return (r.stdout as String).trim();
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('repo_checkout_');
    await git(['init', '-q']);
    await git(['config', 'user.email', 't@t']);
    await git(['config', 'user.name', 't']);
    await git(['remote', 'add', 'origin', 'git@github.com:me/app.git']);
    await File('${dir.path}/a.dart').writeAsString('void a() {}\n');
    await git(['add', '.']);
    await git(['commit', '-q', '-m', 'one']);
  });

  tearDown(() => dir.delete(recursive: true));

  Future<String> note() async {
    final map = buildRepoMap(
      {'a.dart': utf8.encode('void a() {}\n')},
      repo: 'me/app',
      commit: await git(['rev-parse', 'HEAD']),
    );
    final found = await findRepoCheckouts({'me/app': map}, [dir.path]);
    return repoCheckoutNote(map, found['me/app']);
  }

  test('fresh, then uncommitted edits, then a newer HEAD (GF.7b)', () async {
    expect(await note(), startsWith('fresh:'));
    await File('${dir.path}/a.dart').writeAsString('void a() { a(); }\n');
    expect(await note(), 'STALE: uncommitted edits to 1 mapped file (a.dart)');
    final mapped = await git(['rev-parse', 'HEAD']);
    await git(['commit', '-qam', 'two']);
    final map = buildRepoMap(
      {'a.dart': utf8.encode('void a() {}\n')},
      repo: 'me/app',
      commit: mapped,
    );
    final found = await findRepoCheckouts({'me/app': map}, [dir.path]);
    expect(
      repoCheckoutNote(map, found['me/app']),
      startsWith('STALE: checkout HEAD'),
    );
  });

  test('a staged rename of a mapped file away counts as an edit', () async {
    await git(['mv', 'a.dart', 'b.dart']);
    expect(await note(), 'STALE: uncommitted edits to 1 mapped file (a.dart)');
  });

  test('no checkout on disk: freshness not checked', () async {
    final map = buildRepoMap(const {}, repo: 'me/other', commit: 'abc1234');
    final found = await findRepoCheckouts({'me/other': map}, [dir.path]);
    expect(
      repoCheckoutNote(map, found['me/other']),
      'freshness not checked: no checkout of me/other on this disk',
    );
  });

  test('a named checkout, with edits that the map already has', () async {
    await File('${dir.path}/a.dart').writeAsString('void b() {}\n');
    final map = buildRepoMap(
      {'a.dart': utf8.encode('void b() {}\n')},
      repo: 'old/name',
      commit: await git(['rev-parse', 'HEAD']),
    );
    Future<String> said(String dir) async {
      final found = await findRepoCheckouts({'old/name': map}, [dir]);
      return repoCheckoutNote(map, found['old/name']);
    }

    expect(await said(dir.path), startsWith('freshness not checked'));
    expect(await said('old/name=${dir.path}'), startsWith('fresh:'));
  });
}
