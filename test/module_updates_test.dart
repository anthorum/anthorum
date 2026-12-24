import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/github/github_client.dart';
import 'package:anthorum/github/module_updates.dart';
import 'package:anthorum_core/anthorum_core.dart';

class FakeClient extends GitHubClient {
  FakeClient(this.tag, this.assets, this.bytes);
  final String tag;
  final List<({String name, String url})> assets;
  final Uint8List bytes;
  int downloads = 0;
  @override
  Future<({String tag, List<({String name, String url})> assets})>
  latestRelease(String repo) async => (tag: tag, assets: assets);
  @override
  Future<Uint8List> downloadAsset(String url) async {
    downloads++;
    return bytes;
  }

  String? askedTag;
  @override
  Future<({String tag, List<({String name, String url})> assets})> releaseByTag(
    String repo,
    String tag,
  ) async => (tag: askedTag = tag, assets: assets);
}

Uint8List packBytes({String id = 'course', String version = '1.10.0'}) {
  final content = utf8.encode('lesson');
  final manifest = utf8.encode(
    jsonEncode({
      'schema': 1,
      'id': id,
      'version': version,
      'files': [
        {'path': 'notes/a.typ', 'sha256': sha256.convert(content).toString()},
      ],
    }),
  );
  final archive = Archive()
    ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
    ..addFile(ArchiveFile('notes/a.typ', content.length, content));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

/// The market: one repository with a release for each pack.
class MarketClient extends FakeClient {
  MarketClient(Uint8List bytes, this.version)
    : super('other-pack-3.0.0', const [
        (name: 'course.tylogpack', url: 'asset'),
      ], bytes);
  final String version;

  @override
  Future<({String sha, Uint8List bytes})> getContent(
    String repo,
    String path,
    String ref,
  ) async => (
    sha: '',
    bytes: Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'schema': 1,
          'entries': [
            {
              'id': 'course',
              'kind': 'pack',
              'name': 'Course',
              'repo': extensionMarketRepo,
              'tag': 'course-$version',
              'version': version,
            },
          ],
        }),
      ),
    ),
  );
}

void main() {
  test('a market pack finds its update in the market list', () async {
    const installed = InstalledModule(
      id: 'course',
      name: 'Course',
      version: '1.0.0',
      github: extensionMarketRepo,
    );
    final client = MarketClient(packBytes(), '1.10.0');
    expect((await checkModuleUpdate(client, installed))?.version, '1.10.0');
    expect(client.askedTag, 'course-1.10.0');
    expect(
      (await downloadGitHubModuleUpdate(client, installed)).version,
      '1.10.0',
    );
    final same = MarketClient(packBytes(), '1.0.0');
    expect(await checkModuleUpdate(same, installed), isNull);
    expect(same.downloads, 0);
  });

  test('registry download follows the tag and matches the entry', () async {
    const assets = [(name: 'course.tylogpack', url: 'asset')];
    final bytes = packBytes();
    final digest = sha256.convert(bytes).toString();
    RegistryEntry entry({
      String id = 'course',
      String kind = 'pack',
      String? tag,
      String? hash,
    }) => RegistryEntry(
      id: id,
      kind: kind,
      name: 'Course',
      summary: '',
      repo: 'owner/repo',
      tag: tag,
      sha256: hash,
    );
    final client = FakeClient('v1.10.0', assets, bytes);
    expect((await downloadRegistryPack(client, entry())).id, 'course');
    expect(client.askedTag, isNull);
    await downloadRegistryPack(client, entry(tag: 'v1', hash: digest));
    expect(client.askedTag, 'v1');
    for (final bad in [
      entry(hash: '0' * 64),
      entry(id: 'other'),
      entry(kind: 'vault'),
    ]) {
      await expectLater(
        downloadRegistryPack(client, bad),
        throwsFormatException,
      );
    }
    await expectLater(
      downloadRegistryPack(FakeClient('v1', [], bytes), entry()),
      throwsFormatException,
    );
  });
  test('downloaded update must match installed id and be newer', () async {
    const module = InstalledModule(
      id: 'course',
      name: 'Course',
      version: '1.2.0',
      github: 'owner/repo',
    );
    const assets = [(name: 'course.anthorumpack', url: 'asset')];
    for (final bytes in [
      packBytes(id: 'other'),
      packBytes(version: '1.2.0'),
      packBytes(version: '1.0.0'),
    ]) {
      await expectLater(
        downloadGitHubModuleUpdate(FakeClient('v2.0.0', assets, bytes), module),
        throwsFormatException,
      );
    }
    expect(
      (await downloadGitHubModuleUpdate(
        FakeClient('v2.0.0', assets, packBytes()),
        module,
      )).id,
      'course',
    );
  });
  test('compares semantic versions and v prefix', () {
    expect(compareModuleVersions('1.2.0', '1.10.0'), lessThan(0));
    expect(compareModuleVersions('v1.2.0', '1.2.0'), 0);
  });
  test('checks newer releases only and handles missing assets', () async {
    const module = InstalledModule(
      id: 'course',
      name: 'Course',
      version: '1.2.0',
      github: 'owner/repo',
    );
    const assets = [(name: 'course.anthorumpack', url: 'asset')];
    for (final tag in ['v1.2.0', 'v1.1.0']) {
      final client = FakeClient(tag, assets, packBytes());
      expect(await checkModuleUpdate(client, module), isNull);
      expect(client.downloads, 0);
    }
    final missing = FakeClient('v1.10.0', [], packBytes());
    expect(await checkModuleUpdate(missing, module), isNull);
    expect(missing.downloads, 0);
    final newer = FakeClient('v1.10.0', assets, packBytes());
    expect((await checkModuleUpdate(newer, module))!.version, '1.10.0');
    expect(newer.downloads, 1);
  });
  test(
    'GitHub pack installs files and preserves source and unknown keys',
    () async {
      final dir = await Directory.systemTemp.createTemp('module_update_');
      try {
        final storage = LocalVaultStorage(dir);
        await storage.writeText(
          moduleRecordPath('course'),
          jsonEncode({
            'files': {},
            'extra': 42,
            'source': {'other': true},
          }),
        );
        final client = FakeClient('v1.10.0', [
          (name: 'course.anthorumpack', url: 'asset'),
        ], packBytes());
        final pack = await downloadGitHubModule(client, 'owner/repo');
        await installModule(
          storage,
          pack,
          DateTime(2026),
          github: 'owner/repo',
        );
        expect(await storage.readText('projects/course/a.typ'), 'lesson');
        await installModule(storage, pack, DateTime(2026));
        final record =
            jsonDecode(await storage.readText(moduleRecordPath('course')))
                as Map;
        expect(record['extra'], 42);
        expect(record['source'], {'github': 'owner/repo', 'other': true});
        expect(
          (await listInstalledModules(storage)).single.github,
          'owner/repo',
        );
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );
}
