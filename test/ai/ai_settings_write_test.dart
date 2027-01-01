import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:anthorum/ai/ai_settings.dart';
import 'package:anthorum_core/anthorum_core.dart';
import '../support/temp_dir.dart';

class _FailingReadStorage extends LocalVaultStorage {
  _FailingReadStorage(super.root);

  bool failReads = false;

  @override
  Future<String> readText(String path) {
    if (failReads && path.endsWith('ai.json')) {
      throw const FileSystemException('transient read failure');
    }
    return super.readText(path);
  }
}

void main() {
  test(
    'writeAiSettings does not overwrite the file when reading it fails',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('anthorum_ai_write_');
      addTearDown(() => deleteTempDir(dir));
      final storage = _FailingReadStorage(dir);

      await storage.createDirectory('_system/settings');
      const original = '{"keep":"me","tasks":{"enrich":{"model":"x"}}}';
      await storage.writeText('_system/settings/ai.json', original);

      storage.failReads = true;
      await expectLater(
        writeAiSettings(storage, const AiSettings()),
        throwsA(isA<FileSystemException>()),
      );

      storage.failReads = false;
      expect(await storage.readText('_system/settings/ai.json'), original);
    },
  );

  test('what another device changed meanwhile stays', () {
    const a = AiConnection(id: 'a', label: 'A', url: 'http://localhost:1');
    const b = AiConnection(id: 'b', label: 'B', url: 'http://localhost:2');
    const c = AiConnection(id: 'c', label: 'C', url: 'http://localhost:3');
    const was = AiSettings(
      connections: [a, b],
      priority: {
        'translate': ['a', 'b'],
      },
    );
    final now = was
        .upsertConnection(c)
        .copyWith(articles: const AiServerTask(connection: 'c'));
    final mine = was
        .removeConnection('b')
        .copyWith(transcribe: was.transcribe.copyWith(quality: 'fast'));
    final whole = mine.changedOn(now, was: was);
    expect([for (final it in whole.connections) it.id], ['a', 'c']);
    expect(whole.transcribe.quality, 'fast');
    expect(whole.articles.connection, 'c');
    expect(whole.priority['translate'], ['a']);
    expect(mine.changedOn(was, was: was).toJson(), mine.toJson());
  });

  test('two devices change different fields of one server', () {
    const a = AiConnection(id: 'a', label: 'A', url: 'http://localhost:1');
    const was = AiSettings(connections: [a]);
    final now = was.upsertConnection(a.copyWith(label: 'Desk'));
    final mine = was.upsertConnection(a.copyWith(url: 'http://localhost:9'));
    final whole = mine.changedOn(now, was: was).connections.single;
    expect(whole.label, 'Desk');
    expect(whole.url, 'http://localhost:9');
  });

  test('a server keeps what only the workers know', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('anthorum_ai_write_');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    await storage.createDirectory('_system/settings');
    await storage.writeText(
      '_system/settings/ai.json',
      '{"connections":[{"id":"a","url":"http://localhost:1","model":"big"}]}',
    );
    await writeAiSettings(storage, await readAiSettings(storage));
    expect(
      await storage.readText('_system/settings/ai.json'),
      contains('"model":"big"'),
    );
  });
}
