import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/database/anthorum_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('anthorum_vault_db_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          pathProvider,
          (call) async => call.method == 'getApplicationSupportDirectory'
              ? directory.path
              : null,
        );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('claimVault persists one owner and rejects another', () async {
    final database = AnthorumDatabase(NativeDatabase.memory());
    addTearDown(database.close);

    expect(await database.claimVault('vault-a'), isTrue);
    expect(await database.claimVault('vault-a'), isTrue);
    expect(await database.claimVault('vault-b'), isFalse);
    expect(
      (await database.select(database.databaseMetadata).getSingle()).value,
      'vault-a',
    );
  });

  test(
    'vault opener keeps the first vault in legacy DB and isolates others',
    () async {
      final first = await openDatabaseForVault('vault-a');
      await first.commitNodeEdit(
        node: _node('same-node', 'first'),
        revision: _revision('first-revision', 'first'),
      );
      await first.close();

      final second = await openDatabaseForVault('vault-b');
      expect(await second.select(second.nodes).get(), isEmpty);
      await second.commitNodeEdit(
        node: _node('same-node', 'second'),
        revision: _revision('second-revision', 'second'),
      );
      expect((await second.select(second.nodes).getSingle()).title, 'second');
      await second.close();

      expect(await File('${directory.path}/tylog.db').exists(), isTrue);
      final files = await directory
          .list()
          .where((entity) => entity is File)
          .cast<File>()
          .map((file) => file.uri.pathSegments.last)
          .where((name) => name.startsWith('tylog-') && name.endsWith('.db'))
          .toList();
      expect(files, hasLength(1));
    },
  );

  test('a disconnected vault leaves no index behind (J-005)', () async {
    // vault-a owns the shared tylog.db, vault-b gets its own file.
    final shared = await openDatabaseForVault('vault-a');
    await shared.commitNodeEdit(
      node: _node('same-node', 'secret page'),
      revision: _revision('first-revision', 'secret page'),
    );
    final own = await openDatabaseForVault('vault-b');
    await own.commitNodeEdit(
      node: _node('same-node', 'other'),
      revision: _revision('second-revision', 'other'),
    );
    await own.close();

    expect(await shared.ownedBy('vault-a'), isTrue);
    expect(await shared.ownedBy('vault-b'), isFalse);
    await shared.eraseForNewOwner();
    expect(await shared.select(shared.nodes).get(), isEmpty);
    expect(await shared.select(shared.revisions).get(), isEmpty);
    expect(await shared.ownedBy('vault-a'), isFalse);
    // The erased database works and can be claimed again, guards included.
    expect(await shared.claimVault('vault-c'), isTrue);
    await shared.commitNodeEdit(
      node: _node('same-node', 'fresh'),
      revision: _revision('third-revision', 'fresh'),
    );
    await expectLater(
      shared.customStatement('DELETE FROM revisions'),
      throwsA(anything),
    );
    await shared.close();
    final bytes = await File('${directory.path}/tylog.db').readAsBytes();
    expect(String.fromCharCodes(bytes).contains('secret page'), isFalse);

    await deleteVaultDatabaseFile('vault-b');
    final left = await directory
        .list()
        .map((entity) => entity.uri.pathSegments.last)
        .where((name) => name.startsWith('tylog-'))
        .toList();
    expect(left, isEmpty);
  });

  test(
    'a vault with a file of its own leaves a new shared one alone',
    () async {
      await (await openDatabaseForVault('vault-a')).close();
      final own = await openDatabaseForVault('vault-b');
      await own.writeMetadata('mark', 'kept');
      await own.close();
      // The shared one is damaged and set aside: the new one has no owner.
      final shared = File('${directory.path}/tylog.db');
      await shared.writeAsString('not a database any more, ' * 100);

      final primary = await openDatabase();
      addTearDown(primary.close);
      expect(await primary.claimVault('vault-b'), isFalse);
      final again = await openDatabaseForVault('vault-b');
      addTearDown(again.close);
      expect(await again.readMetadata('mark'), 'kept');
      expect(await again.claimVault('vault-b'), isTrue);
      expect(await primary.claimVault('vault-a'), isTrue);
    },
  );

  test('empty vault ids are rejected before opening a database', () async {
    await expectLater(openDatabaseForVault(''), throwsArgumentError);
  });
}

NodeData _node(String id, String content) => NodeData(
  id: id,
  type: 'note',
  title: content,
  content: content,
  attributesJson: '{}',
  eventStartMs: null,
  eventEndMs: null,
  createdAtMs: 1,
  updatedAtMs: 1,
);

RevisionData _revision(String id, String content) => RevisionData(
  id: id,
  entityKind: 'node',
  entityId: 'same-node',
  parentRevisionId: null,
  payloadJson: '{"content":"$content"}',
  createdAtMs: 1,
);
