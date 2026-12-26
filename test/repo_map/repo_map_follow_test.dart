import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/github_client.dart';
import 'package:anthorum_repo_map/src/repo_map_follow.dart';
import 'package:anthorum_repo_map/src/repo_map_service.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_core/anthorum_core.dart';

const _repo = GitHubRepoRef('me', 'demo');

class _GitHub extends GitHubClient {
  _GitHub({String? token = 't'}) : super(token);
  String head = 'aaaaaaa1';
  bool offline = false;
  void Function()? onDownload;
  int checks = 0, downloads = 0;
  @override
  Future<String> commitSha(String repo, String ref) async {
    checks++;
    if (offline) throw const SocketException('offline');
    return head;
  }

  @override
  Future<Uint8List> downloadZipball(String repo, String ref) async {
    downloads++;
    onDownload?.call();
    final archive = Archive()
      ..add(ArchiveFile.bytes('me-demo-x/a.py', utf8.encode('x = 1\n')));
    return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
  }
}

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  late VaultRegistry registry;
  late _GitHub github;
  late DateTime now;
  var allowed = true;
  var updates = 0;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('repo-map-follow');
    storage = LocalVaultStorage(Directory('${dir.path}/vault'));
    registry = VaultRegistry(File('${dir.path}/vaults.json'), [], '');
    github = _GitHub();
    now = DateTime(2026, 12, 22, 9);
    allowed = true;
    updates = 0;
  });
  tearDown(() => dir.delete(recursive: true));

  Future<String> savedMap() => storage.readText(repoMapPath(_repo));

  Future<void> mapIt() async {
    await updateRepoMap(storage, _GitHub(), _repo);
  }

  Future<void> follow({bool desktop = true}) =>
      RepoMapFollower(desktop: desktop, now: () => now).run(
        storage: storage,
        vaultId: 'v',
        prefs: () => registry.shelfPrefs,
        keepPrefs: registry.updateShelfPrefs,
        allowed: () => allowed,
        client: () async => github,
        update: (repo, client, head) async {
          updates++;
          await updateRepoMap(
            storage,
            client,
            repo,
            head: head,
            existingOnly: true,
          );
        },
      );

  test('no map: no request and no first map', () async {
    await follow();
    expect(github.checks, 0);
    expect(await storage.exists(repoMapPath(_repo)), isFalse);
  });

  test('same head: one request per 6 hours and no write', () async {
    await mapIt();
    final before = await savedMap();
    await follow();
    now = now.add(const Duration(hours: 5, minutes: 59));
    await follow();
    expect(github.checks, 1);
    expect(updates, 0);
    expect(await savedMap(), before);
    now = now.add(const Duration(minutes: 1));
    await follow();
    expect(github.checks, 2);
    expect(registry.shelfPrefs.keys, ['repoMap.checked.v|me/demo']);
  });

  test('new head: updated once, with one head request', () async {
    await mapIt();
    github.head = 'bbbbbbb2';
    await follow();
    await follow();
    expect((github.checks, github.downloads, updates), (1, 1, 1));
    expect(RepoMap.decode(await savedMap()).commit, 'bbbbbbb2');
  });

  test('an error is silent and waits for the next interval', () async {
    await mapIt();
    github
      ..head = 'bbbbbbb2'
      ..offline = true;
    await follow();
    github.offline = false;
    await follow();
    expect((github.checks, updates), (1, 0));
    now = now.add(RepoMapFollower.interval);
    await follow();
    expect(updates, 1);
  });

  test('not desktop, not allowed or signed out: nothing', () async {
    await mapIt();
    github.head = 'bbbbbbb2';
    await follow(desktop: false);
    allowed = false;
    await follow();
    allowed = true;
    github = _GitHub(token: null);
    await follow();
    expect((github.checks, updates), (0, 0));
    expect(registry.shelfPrefs, isEmpty);
  });

  test('a map changed on disk while downloading is kept', () async {
    await mapIt();
    final path = repoMapPath(_repo);
    final synced = (await savedMap()).replaceFirst('aaaaaaa1', 'ccccccc3');
    github
      ..head = 'bbbbbbb2'
      ..onDownload = () =>
          File('${dir.path}/vault/$path').writeAsStringSync(synced);
    await follow();
    expect(await savedMap(), synced);
  });

  test('nothing is written when a sync started meanwhile', () async {
    await mapIt();
    final before = await savedMap();
    github.head = 'bbbbbbb2';
    final (_, written) = await updateRepoMap(
      storage,
      github,
      _repo,
      mayWrite: () => false,
    );
    expect(written, isNull);
    expect(await savedMap(), before);
  });

  test('a map that is gone takes its last check with it', () async {
    await mapIt();
    await registry.updateShelfPrefs({
      'repoMap.checked.v|me/gone': '2026-12-01T00:00:00.000',
      'repoMap.checked.other|me/gone': '2026-12-01T00:00:00.000',
      'somethingElse': 'kept',
    });
    await follow();
    expect(registry.shelfPrefs.keys, {
      'repoMap.checked.other|me/gone',
      'somethingElse',
      'repoMap.checked.v|me/demo',
    });
  });
}
