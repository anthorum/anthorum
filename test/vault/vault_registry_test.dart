import 'dart:io';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/p2p/sync_overview.dart';
import 'package:anthorum/vault_p2p.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import '../support/temp_dir.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // In-memory stand-in for the OS keystore (no platform channel in unit tests).
  final secureStore = <String, String>{};
  setUp(() {
    secureStore.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async {
            final args =
                (call.arguments as Map?)?.cast<String, Object?>() ?? const {};
            switch (call.method) {
              case 'write':
                secureStore[args['key'] as String] = args['value'] as String;
                return null;
              case 'read':
                return secureStore[args['key'] as String];
              case 'delete':
                secureStore.remove(args['key'] as String);
                return null;
              case 'containsKey':
                return secureStore.containsKey(args['key'] as String);
              case 'readAll':
                return secureStore;
              case 'deleteAll':
                secureStore.clear();
                return null;
            }
            return null;
          },
        );
  });
  test('a closed vault still says when Nextcloud last synced', () {
    final at = DateTime.utc(2026, 12, 30, 12);
    final kept = VaultEntry.fromJson(
      (jsonDecode(
                jsonEncode(
                  VaultEntry(
                    id: 'closed',
                    name: 'Shed',
                    path: '/vault',
                    cloud: const NextcloudConfig(
                      serverUrl: 'https://cloud.example.org',
                      username: 'ana',
                      password: 'x',
                      remoteFolder: 'Notes',
                    ),
                    cloudSyncedAt: at,
                  ).toJson(),
                ),
              )
              as Map)
          .cast<String, Object?>(),
    );
    final entry = kept.copyWith(cloud: kept.cloud!.withPassword('x'));
    final overview = withKeptCloudTimes(
      SyncOverview.build([entry], activeId: 'open'),
      [entry],
    );
    expect(overview.lastSyncOf('closed'), at);
  });

  test('seenArticles round trips while preserving null and empty', () {
    const entry = VaultEntry(
      id: 'vault',
      name: 'Vault',
      path: '/vault',
      seenArticles: ['a', 'b'],
    );
    VaultEntry restore(VaultEntry value) => VaultEntry.fromJson(
      (jsonDecode(jsonEncode(value.toJson())) as Map).cast<String, Object?>(),
    );

    expect(restore(entry).seenArticles, ['a', 'b']);
    expect(
      restore(
        const VaultEntry(id: 'null', name: 'Vault', path: '/vault'),
      ).seenArticles,
      isNull,
    );
    expect(
      restore(
        const VaultEntry(
          id: 'empty',
          name: 'Vault',
          path: '/vault',
          seenArticles: [],
        ),
      ).seenArticles,
      [],
    );
  });

  test('app-local round trips and bypasses Android tree migration', () {
    const entry = VaultEntry(
      id: 'app',
      name: 'Private',
      path: '/app/support/vaults/private',
      storageKind: 'app-local',
    );
    final restored = VaultEntry.fromJson(
      (jsonDecode(jsonEncode(entry.toJson())) as Map).cast<String, Object?>(),
    );
    expect(restored.storageKind, 'app-local');
    expect(restored.path, entry.path);
    expect(restored.storage, isA<LocalVaultStorage>());
    expect(vaultNeedsAndroidTreeMigration(restored, android: true), isFalse);
  });

  test('new app-local vault uses a safe absolute support path', () async {
    final base = await Directory.systemTemp.createTemp('app-local-create-');
    addTearDown(() => deleteTempDir(base));
    final registry = VaultRegistry(File('${base.path}/vaults.json'), [], '');
    final entry = await registry.createAppLocal(
      '../My box',
      supportDirectory: base,
    );
    expect(entry.name, '../My box');
    expect(entry.storageKind, 'app-local');
    expect(entry.path, startsWith('${base.path}/vaults/___My_box-'));
    expect(await entry.storage.exists('.anthorum/settings.json'), isTrue);
  });

  test(
    'copy preserves hidden bytes and mtimes, skips index and lock, reports progress',
    () async {
      final base = await Directory.systemTemp.createTemp('vault-copy-');
      addTearDown(() => deleteTempDir(base));
      final source = LocalVaultStorage(Directory('${base.path}/source'));
      final destination = LocalVaultStorage(
        Directory('${base.path}/destination'),
      );
      final modified = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      final paths = [
        'notes/a.typ',
        '.anthorum/sync_state.json',
        '.other/nested/data',
      ];
      for (final path in [...paths, '_index/cache', '.anthorum/vault.lock']) {
        await source.writeText(path, 'original $path');
        await File('${base.path}/source/$path').setLastModified(modified);
      }
      for (final item in await source.list(recursive: true)) {
        if (!item.isDirectory) {
          await File(
            '${base.path}/source/${item.path}',
          ).setLastModified(modified);
        }
      }
      final expected = (await source.list(recursive: true))
          .where(
            (item) =>
                !item.isDirectory &&
                !item.path.startsWith('_index/') &&
                item.path != '.anthorum/vault.lock',
          )
          .map((item) => item.path)
          .toSet();
      final progress = <(int, int)>[];
      await copyVaultStorage(
        source,
        destination,
        onProgress: (done, total) => progress.add((done, total)),
      );
      expect(progress, [
        for (var i = 0; i <= expected.length; i++) (i, expected.length),
      ]);
      expect(
        (await destination.list(
          recursive: true,
        )).where((e) => !e.isDirectory).map((e) => e.path).toSet(),
        expected,
      );
      for (final path in expected) {
        expect(await destination.readBytes(path), await source.readBytes(path));
        expect((await destination.stat(path))!.modified, modified);
      }
      await verifyMatchingVaultStorage(source, destination);
      expect(await destination.exists('_index/cache'), isFalse);
      expect(await destination.exists('.anthorum/vault.lock'), isFalse);
    },
  );

  for (final failure in ['copy', 'verification', 'open', 'none']) {
    test('move to app storage transaction: $failure', () async {
      final base = await Directory.systemTemp.createTemp('vault-move-');
      addTearDown(() => deleteTempDir(base));
      final source = LocalVaultStorage(Directory('${base.path}/source'));
      await source.writeText('notes/a.typ', 'original');
      await source.writeText('.anthorum/sync_state.json', 'cursor');
      final before = await source.hash('notes/a.typ');
      const channel = MethodChannel('org.anthorum.app/saf');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = (call.arguments as Map).cast<String, Object?>();
            final path = args['path'] as String? ?? '';
            Map<String, Object?> encode(VaultStorageEntry e) => {
              'path': e.path,
              'isDirectory': e.isDirectory,
              'size': e.size,
              'modified': e.modified?.millisecondsSinceEpoch,
            };
            switch (call.method) {
              case 'acquireSync':
              case 'releaseSync':
                return null;
              case 'exists':
              case 'existsNow':
                return source.exists(path);
              case 'read':
              case 'readNow':
                return source.readBytes(path);
              case 'write':
                await source.writeBytes(
                  path,
                  (args['bytes'] as List).cast<int>(),
                );
                return null;
              case 'delete':
                await source.delete(path);
                return null;
              case 'hash':
                if (failure == 'verification') return 'bad-hash';
                return source.hash(path);
              case 'list':
                return (await source.list(
                  path: path,
                  recursive: args['recursive'] as bool,
                )).map(encode).toList();
            }
            throw StateError('Unexpected SAF call: ${call.method}');
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      const cloud = NextcloudConfig(
        serverUrl: 'https://cloud.example',
        username: 'alice',
        password: 'secret',
      );
      final entry = VaultEntry(
        id: 'same-id',
        name: '../My box',
        path: '',
        storageKind: 'android-tree',
        treeUri: 'content://test/tree',
        cloud: cloud,
        peers: [
          PeerEntry(nodeId: 'pc', name: 'Laptop', pairedAt: DateTime(2026)),
        ],
        shareRecipients: [
          PeerEntry(nodeId: 'ana', name: 'Ana', pairedAt: DateTime(2026)),
        ],
        seenArticles: const ['a'],
      );
      final registry = VaultRegistry(File('${base.path}/vaults.json'), [
        entry,
      ], entry.id);
      await registry.save();
      Future<VaultEntry> move() => registry.moveToAppStorage(
        entry,
        supportDirectory: Directory('${base.path}/support'),
        onProgress: (done, total) {
          if (failure == 'copy' && done == 1) throw StateError('copy failed');
        },
        onOpen: (_) async {
          if (failure == 'open') throw StateError('open failed');
        },
      );
      if (failure == 'none') {
        final moved = await move();
        expect(moved.id, entry.id);
        expect(moved.cloud, same(cloud));
        expect(moved.peers, entry.peers);
        expect(moved.shareRecipients, entry.shareRecipients);
        expect(moved.seenArticles, entry.seenArticles);
        expect(moved.backupPath, entry.treeUri);
        expect(moved.treeUri, isNull);
        expect(moved.storageKind, 'app-local');
        expect(moved.path, startsWith('${base.path}/support/vaults/'));
        await verifyMatchingVaultStorage(source, moved.storage);
      } else {
        await expectLater(move(), throwsStateError);
        expect(registry.active, same(entry));
        final saved = jsonDecode(await registry.file.readAsString()) as Map;
        expect(
          (saved['vaults'] as List).single['storage']['kind'],
          'android-tree',
        );
        expect(
          await Directory('${base.path}/support/vaults').list().toList(),
          isEmpty,
        );
      }
      expect(await source.hash('notes/a.typ'), before);
      expect(await source.readText('.anthorum/sync_state.json'), 'cursor');
      expect(await source.exists('.anthorum/vault.lock'), isFalse);
    });
  }

  test(
    'vault registry switches, keeps cloud settings separate, and forgets',
    () async {
      final base = await Directory.systemTemp.createTemp('anthorum_registry_');
      addTearDown(() => deleteTempDir(base));
      final first = await Directory('${base.path}/first').create();
      final second = await Directory('${base.path}/second').create();
      final file = File('${base.path}/vaults.json');
      final registry = VaultRegistry(file, [], '');

      final a = await registry.add(first.path);
      final b = await registry.add(second.path);
      await registry.select(b);
      const cloud = NextcloudConfig(
        serverUrl: 'https://cloud.example',
        username: 'alice',
        password: 'secret',
      );
      await registry.setCloud(b, cloud);

      expect(registry.activeId, b.id);
      expect(
        registry.entries.singleWhere((entry) => entry.id == a.id).cloud,
        isNull,
      );
      expect(registry.active.cloud?.username, 'alice');

      await registry.forget(a);
      expect(await first.exists(), isTrue);
      expect(registry.entries, hasLength(1));
    },
  );

  test('delete removes files before removing the vault entry', () async {
    final base = await Directory.systemTemp.createTemp('anthorum_delete_');
    addTearDown(() async {
      if (await base.exists()) await base.delete(recursive: true);
    });
    final root = await Directory('${base.path}/doomed').create();
    await File('${root.path}/note.typ').writeAsString('keep until confirmed');
    final registry = VaultRegistry(File('${base.path}/vaults.json'), [], '');
    final entry = await registry.add(root.path);

    await registry.delete(entry);

    expect(await root.exists(), isFalse);
    expect(registry.entries, isEmpty);
  });

  test('Android tree deletion removes the root before forgetting it', () async {
    final base = await Directory.systemTemp.createTemp('anthorum_tree_delete_');
    addTearDown(() => deleteTempDir(base));
    const channel = MethodChannel('org.anthorum.app/saf');
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    const entry = VaultEntry(
      id: 'tree',
      name: 'Tygo',
      path: '',
      storageKind: 'android-tree',
      treeUri: 'content://provider/tree/Tygo',
    );
    final registry = VaultRegistry(File('${base.path}/vaults.json'), [
      entry,
    ], entry.id);

    await registry.delete(entry);

    expect(calls, ['deleteRoot', 'releaseAccess']);
    expect(registry.entries, isEmpty);
  });

  test('failed Android tree deletion keeps the vault registered', () async {
    final base = await Directory.systemTemp.createTemp(
      'anthorum_tree_failure_',
    );
    addTearDown(() => deleteTempDir(base));
    const channel = MethodChannel('org.anthorum.app/saf');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(code: 'unsupported', message: 'kept');
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    const entry = VaultEntry(
      id: 'tree',
      name: 'Tygo',
      path: '',
      storageKind: 'android-tree',
      treeUri: 'content://provider/tree/Tygo',
    );
    final registry = VaultRegistry(File('${base.path}/vaults.json'), [
      entry,
    ], entry.id);

    await expectLater(
      registry.delete(entry),
      throwsA(isA<PlatformException>()),
    );

    expect(registry.entries, [entry]);
  });

  test('forgetting an active Android vault only releases its grant', () async {
    final base = await Directory.systemTemp.createTemp('anthorum_tree_forget_');
    addTearDown(() => deleteTempDir(base));
    const channel = MethodChannel('org.anthorum.app/saf');
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final keptDirectory = await Directory('${base.path}/kept').create();
    const forgotten = VaultEntry(
      id: 'tree',
      name: 'Tygo',
      path: '',
      storageKind: 'android-tree',
      treeUri: 'content://provider/tree/Tygo',
    );
    final kept = VaultEntry(id: 'kept', name: 'Kept', path: keptDirectory.path);
    final registry = VaultRegistry(File('${base.path}/vaults.json'), [
      forgotten,
      kept,
    ], forgotten.id);

    await registry.forget(forgotten);

    expect(calls, ['releaseAccess']);
    expect(registry.activeId, kept.id);
    expect(await keptDirectory.exists(), isTrue);
  });

  test('re-adding a moved vault\'s old folder gets its own id', () async {
    final base = await Directory.systemTemp.createTemp('anthorum_readd_');
    addTearDown(() => deleteTempDir(base));
    const uri = 'content://provider/tree/Tygo';
    // What moveToAppStorage leaves: the app copy keeps the folder's id.
    final registry = VaultRegistry(File('${base.path}/vaults.json'), [], '');
    final original = await registry.addTree(
      const AndroidTreeSelection(uri: uri, name: 'Tygo'),
    );
    final moved = VaultEntry(
      id: original.id,
      name: 'Tygo',
      path: '${base.path}/app',
      storageKind: 'app-local',
      backupPath: uri,
    );
    registry.entries[0] = moved;
    registry.activeId = moved.id;

    final readded = await registry.addTree(
      const AndroidTreeSelection(uri: uri, name: 'Tygo'),
    );

    expect(readded.id, isNot(moved.id));
    expect(registry.entries.map((entry) => entry.id).toSet(), hasLength(2));
  });

  test('an inline sync password stays until the keychain took it', () async {
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final base = await Directory.systemTemp.createTemp('anthorum_inline_');
    addTearDown(() => deleteTempDir(base));
    final root = await Directory('${base.path}/v').create();
    final file = File('${base.path}/vaults.json');
    await file.writeAsString(
      jsonEncode({
        'active': 'v',
        'deviceId': 'd',
        'vaults': [
          {
            'id': 'v',
            'name': 'V',
            'path': root.path,
            'nextcloud': {
              'serverUrl': 'https://cloud.example.org',
              'username': 'ana',
              'password': 'app-pass',
            },
          },
        ],
      }),
    );
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'locked'),
    );
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(
      pathProvider,
      (call) async =>
          call.method == 'getApplicationDocumentsDirectory' ? base.path : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(pathProvider, null));
    var registry = await VaultRegistry.load();
    await registry.save();
    expect(await file.readAsString(), contains('app-pass'));

    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = (call.arguments as Map).cast<String, Object?>();
      final key = args['key'] as String;
      if (call.method == 'read') return secureStore[key];
      if (call.method == 'write') secureStore[key] = args['value'] as String;
      return null;
    });
    registry = await VaultRegistry.load();
    await registry.save();
    expect(secureStore.values, contains('app-pass'));
    expect(registry.entries.single.cloud!.password, 'app-pass');
    expect(await file.readAsString(), isNot(contains('app-pass')));
  });

  test('forget still removes the vault when the keystore fails', () async {
    // macOS keychain access can throw (entitlement/signature mismatch);
    // forgetting must not depend on the secret being deletable.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async {
            if (call.method == 'delete') {
              throw PlatformException(code: 'keystore_unavailable');
            }
            return null;
          },
        );
    final base = await Directory.systemTemp.createTemp('anthorum_forget_');
    addTearDown(() => deleteTempDir(base));
    final first = await Directory('${base.path}/first').create();
    final second = await Directory('${base.path}/second').create();
    final file = File('${base.path}/vaults.json');
    final registry = VaultRegistry(file, [], '');
    final a = await registry.add(first.path);
    await registry.add(second.path);

    await registry.forget(a);

    expect(registry.entries, hasLength(1));
    expect(await file.readAsString(), isNot(contains(a.id)));
  });

  test(
    'forgetting the last vault empties the registry and active id',
    () async {
      final base = await Directory.systemTemp.createTemp(
        'anthorum_forget_last_',
      );
      addTearDown(() => deleteTempDir(base));
      final root = await Directory('${base.path}/only').create();
      final file = File('${base.path}/vaults.json');
      final registry = VaultRegistry(file, [], '');
      final entry = await registry.add(root.path);

      await registry.forget(entry);

      expect(registry.entries, isEmpty);
      expect(registry.activeId, '');
      expect(await root.exists(), isTrue); // forget keeps files
      final json =
          jsonDecode(await file.readAsString()) as Map<String, Object?>;
      expect(json['vaults'], isEmpty);
      expect(json['active'], '');
    },
  );

  test('first-run onboarding completion is persisted', () async {
    final base = await Directory.systemTemp.createTemp('anthorum_onboarding_');
    addTearDown(() => deleteTempDir(base));
    final file = File('${base.path}/vaults.json');
    final registry = VaultRegistry(file, [], '', onboardingComplete: false);

    await registry.completeOnboarding();

    expect(registry.onboardingComplete, isTrue);
    expect(await file.readAsString(), contains('"onboardingComplete":true'));
  });

  for (final contents in [
    'garbage',
    '',
    '{"boxes":[{"id":"a"',
    '[]',
    '{"boxes":{}}',
    '{"readingNightMode":true,"boxes":[{"id":7}]}',
  ]) {
    test('corrupt registry is quarantined: $contents', () async {
      final base = await Directory.systemTemp.createTemp('anthorum_corrupt_');
      addTearDown(() => deleteTempDir(base));
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            pathProvider,
            (call) async => call.method == 'getApplicationDocumentsDirectory'
                ? base.path
                : null,
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pathProvider, null),
      );
      final file = File('${base.path}/vaults.json');
      final corrupt = File('${file.path}.corrupt');
      await corrupt.writeAsString('older corrupt registry');
      await file.writeAsString(contents);

      final registry = await VaultRegistry.load();

      // A computer goes on with the default folder at once; a phone asks.
      expect(registry.entries, hasLength(Platform.isAndroid ? 0 : 1));
      expect(registry.active.path, defaultVaultDirectory(base).absolute.path);
      expect(
        registry.loadWarning,
        allOf(
          contains('The list of boxes could not be read'),
          contains('No box was changed'),
          contains('New box'),
          isNot(contains('Exception')),
          isNot(contains('type ')),
        ),
      );
      expect(registry.readingNightMode, isFalse);
      expect(registry.readingFontScale, 1);
      expect(await corrupt.readAsString(), 'older corrupt registry');
      final kept = [
        for (final f in base.listSync().whereType<File>())
          if (f.path.contains('.corrupt-')) await f.readAsString(),
      ];
      expect(kept, [contents]);
      expect(await file.readAsString(), contains(registry.activeId));
    });
  }

  Future<File> registryIn(String name) async {
    final base = await Directory.systemTemp.createTemp(name);
    addTearDown(() => deleteTempDir(base));
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          pathProvider,
          (call) async => call.method == 'getApplicationDocumentsDirectory'
              ? base.path
              : null,
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProvider, null),
    );
    return File('${base.path}/vaults.json');
  }

  group('the Anthorum folder is at another place', () {
    late Directory base;
    late File file;
    setUp(() async {
      file = await registryIn('anthorum_moved_');
      base = file.parent;
      final before = VaultRegistry.anthorumFolder;
      VaultRegistry.anthorumFolder = () => '${base.path}/restored';
      addTearDown(() => VaultRegistry.anthorumFolder = before);
      for (final name in [
        'Anthorum/Vault',
        'restored/Vault',
        'restored/My/Second',
        'outside/Vault',
      ]) {
        Directory('${base.path}/$name').createSync(recursive: true);
      }
    });

    Future<List<String>> paths({
      required bool saved,
      required List<String> vaults,
    }) async {
      await file.writeAsString(
        jsonEncode({
          'version': 3,
          'deviceId': 'this-device',
          if (saved) 'folder': '${base.path}/Anthorum',
          'active': 'v0',
          'vaults': [
            for (final (i, path) in vaults.indexed)
              {
                'id': 'v$i',
                'name': 'V$i',
                'storage': {'kind': 'local-path', 'path': '${base.path}/$path'},
              },
          ],
        }),
      );
      final registry = await VaultRegistry.load();
      expect(registry.active.id, 'v0', reason: 'the id stays');
      expect(
        jsonDecode(await file.readAsString())['folder'],
        '${base.path}/restored',
      );
      return [
        for (final entry in registry.entries)
          entry.path.substring(base.path.length + 1),
      ];
    }

    test('vaults inside it are opened there', () async {
      const vaults = [
        'Anthorum/Vault',
        'Anthorum/My/Second',
        'Anthorum/Not in the copy',
        'outside/Vault',
      ];
      const moved = [
        'restored/Vault',
        'restored/My/Second',
        'Anthorum/Not in the copy',
        'outside/Vault',
      ];
      // The old folder is still there, and then it is gone.
      expect(await paths(saved: true, vaults: vaults), moved);
      Directory('${base.path}/Anthorum').deleteSync(recursive: true);
      expect(await paths(saved: true, vaults: vaults), moved);
    });

    test('an older list: only a vault that is gone', () async {
      expect(await paths(saved: false, vaults: ['Anthorum/Vault']), [
        'Anthorum/Vault',
      ]);
      Directory('${base.path}/Anthorum').deleteSync(recursive: true);
      expect(await paths(saved: false, vaults: ['Anthorum/Vault']), [
        'restored/Vault',
      ]);
      // A disk that is not connected is no moved folder.
      expect(await paths(saved: false, vaults: ['disk/Vault']), ['disk/Vault']);
    });

    test('a folder from Windows', () {
      expect(
        vaultPathInHome(
          r'C:\Users\ana\Documents\Anthorum\Vault',
          home: '${base.path}/restored',
          savedHome: r'C:\Users\ana\Documents\Anthorum',
        ),
        [base.path, 'restored', 'Vault'].join(Platform.pathSeparator),
      );
    }, skip: Platform.isWindows);
  });

  List<String> keptCopies(File file) => [
    for (final f in file.parent.listSync().whereType<File>())
      if (f.path.contains('.corrupt')) f.readAsStringSync(),
  ];

  test('one bad value costs that value, not the vault list', () async {
    final file = await registryIn('anthorum_bad_value_');
    final text = jsonEncode({
      'version': 3,
      'active': 'good',
      'deviceId': 'this-device',
      'themeMode': 7,
      'vaults': [
        {
          'id': 'good',
          'name': 'Good',
          'storage': {'kind': 'local-path', 'path': '/good'},
          'recent': [
            {'path': 'notes/a.typ', 'openedAt': 'yesterday'},
            {'path': 'notes/b.typ', 'openedAt': '2026-12-01T10:00:00Z'},
          ],
        },
        {'name': 'No id'},
      ],
    });
    await file.writeAsString(text);

    final registry = await VaultRegistry.load();
    expect(registry.entries.single.id, 'good');
    expect(registry.entries.single.recent.single.path, 'notes/b.typ');
    expect(registry.deviceId, 'this-device');
    expect(registry.themeMode, 'system');
    // The vault that could not be read is not lost with the next save.
    expect(registry.loadWarning, isNotNull);
    await registry.save();
    expect(keptCopies(file), contains(text));
  });

  test('a second unreadable vaults.json keeps the first copy', () async {
    final file = await registryIn('anthorum_two_corrupt_');
    for (final text in ['{first', '{second']) {
      await file.writeAsString(text);
      await VaultRegistry.load();
    }
    expect(keptCopies(file), unorderedEquals(['{first', '{second']));
  });

  test('a new vault gets a folder of its own beside the old one', () async {
    final file = await registryIn('anthorum_beside_');
    final path = '${file.parent.path}/mine';
    await Directory('$path-2').create(recursive: true);
    final old = VaultEntry(id: 'mine', name: 'Mine', path: path);
    final registry = VaultRegistry(file, [old], old.id);
    final made = await registry.addBeside(old);
    expect(made.path, Directory('$path-3').absolute.path);
    expect(await File('$path-3/${Vault.settingsPath}').exists(), isTrue);
    expect(registry.entries, [old, made]);
  });

  test('with every vault forgotten the settings stay', () async {
    final file = await registryIn('anthorum_no_vaults_');
    await file.writeAsString(
      jsonEncode({
        'version': 3,
        'deviceId': 'this-device',
        'themeMode': 'dark',
        'batteryMode': 'on',
        'deviceTags': {
          'node': ['family'],
        },
        'pausedDevices': ['node'],
        'syncPaces': {'roaming': 'day'},
        'syncWindowAt': '2027-01-01T14:30:00.000Z',
        'vaults': <Object>[],
      }),
    );
    final registry = await VaultRegistry.load();
    expect(registry.deviceId, 'this-device');
    expect(registry.themeMode, 'dark');
    expect(registry.batteryMode, 'on');
    expect(registry.deviceTags, {
      'node': ['family'],
    });
    expect(registry.pausedDevices, ['node']);
    expect(registry.syncPaces, {'roaming': 'day'});
    expect(registry.syncWindowAt, DateTime.utc(2027, 1, 1, 14, 30));

    // Tags that could not be saved don't come back with the next save.
    await file.delete();
    await Directory(file.path).create();
    await File('${file.path}/x').writeAsString('x');
    await expectLater(
      registry.setDeviceTags('node', ['lab']),
      throwsA(isA<FileSystemException>()),
    );
    expect(registry.deviceTags['node'], ['family']);
    for (final change in [
      () => registry.setDevicePaused('node', false),
      () => registry.setVaultPaused('vault', true),
      () => registry.renameDevice('node', 'New'),
    ]) {
      await expectLater(change(), throwsA(isA<FileSystemException>()));
    }
    expect(registry.pausedDevices, ['node']);
    expect(registry.pausedVaults, isEmpty);
    expect([
      for (final entry in registry.entries)
        for (final peer in entry.peers) peer.name,
    ], isNot(contains('New')));
  });

  test('reading preferences use legacy defaults and survive reload', () async {
    final base = await Directory.systemTemp.createTemp(
      'anthorum_reading_prefs_',
    );
    addTearDown(() => deleteTempDir(base));
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          pathProvider,
          (call) async => call.method == 'getApplicationDocumentsDirectory'
              ? base.path
              : null,
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProvider, null),
    );

    final vault = await Directory('${base.path}/vault').create();
    final file = File('${base.path}/vaults.json');
    final entry = VaultEntry(id: 'vault', name: 'Vault', path: vault.path);
    await file.writeAsString(
      jsonEncode({
        'version': 2,
        'active': entry.id,
        'onboardingComplete': true,
        'vaults': [entry.toJson()],
      }),
    );

    final legacy = await VaultRegistry.load();
    expect(legacy.readingFontScale, 1);
    expect(legacy.readingNightMode, isFalse);

    await legacy.updateReadingPreferences(fontScale: -1, nightMode: false);
    expect(legacy.readingFontScale, 0.8);
    await legacy.updateReadingPreferences(fontScale: 2.4, nightMode: true);
    final saved = jsonDecode(await file.readAsString()) as Map<String, Object?>;
    expect(saved['version'], 3);
    expect(saved['readingFontScale'], 2);
    expect(saved['readingNightMode'], isTrue);

    final restored = await VaultRegistry.load();
    expect(restored.readingFontScale, 2);
    expect(restored.readingNightMode, isTrue);
  });

  test('article-shelf prefs persist through save and reload', () async {
    final base = await Directory.systemTemp.createTemp('anthorum_shelf_prefs_');
    addTearDown(() => deleteTempDir(base));
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          pathProvider,
          (call) async => call.method == 'getApplicationDocumentsDirectory'
              ? base.path
              : null,
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProvider, null),
    );

    final vault = await Directory('${base.path}/vault').create();
    final file = File('${base.path}/vaults.json');
    final entry = VaultEntry(id: 'vault', name: 'Vault', path: vault.path);
    await file.writeAsString(
      jsonEncode({
        'version': 3,
        'active': entry.id,
        'onboardingComplete': true,
        'vaults': [entry.toJson()],
      }),
    );

    final registry = await VaultRegistry.load();
    expect(registry.shelfPrefs, isEmpty);
    await registry.updateShelfPrefs({'status': 'unread', 'sort': 'relevance'});

    final restored = await VaultRegistry.load();
    expect(restored.shelfPrefs, {'status': 'unread', 'sort': 'relevance'});
  });

  test('update preferences default on and survive reload', () async {
    final base = await Directory.systemTemp.createTemp(
      'anthorum_update_prefs_',
    );
    addTearDown(() => deleteTempDir(base));
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          pathProvider,
          (call) async => call.method == 'getApplicationDocumentsDirectory'
              ? base.path
              : null,
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProvider, null),
    );

    final vault = await Directory('${base.path}/vault').create();
    final entry = VaultEntry(id: 'vault', name: 'Vault', path: vault.path);
    await File('${base.path}/vaults.json').writeAsString(
      jsonEncode({
        'version': 3,
        'active': entry.id,
        'vaults': [entry.toJson()],
      }),
    );

    final registry = await VaultRegistry.load();
    expect(registry.autoUpdate, isTrue);
    expect(registry.updateCheckedAt, isNull);
    final checked = DateTime.utc(2026, 12, 14, 23);
    await registry.setAutoUpdate(false);
    await registry.markUpdateChecked(checked);

    final restored = await VaultRegistry.load();
    expect(restored.autoUpdate, isFalse);
    expect(restored.updateCheckedAt, checked);
  });

  test(
    'registry reads legacy paths and writes typed Android tree locations',
    () {
      final legacy = VaultEntry.fromJson({
        'id': 'legacy',
        'name': 'Legacy',
        'path': '/old/vault',
      });
      expect(legacy.storageKind, 'local-path');
      expect(legacy.path, '/old/vault');

      const tree = VaultEntry(
        id: 'tree',
        name: 'TyLog',
        path: '',
        storageKind: 'android-tree',
        treeUri: 'content://provider/tree/primary%3ADocuments%2FTyLog',
        backupPath: '/private/TyLogVault',
      );
      final restored = VaultEntry.fromJson(
        (jsonDecode(jsonEncode(tree.toJson())) as Map).cast<String, Object?>(),
      );
      expect(restored.storageKind, 'android-tree');
      expect(restored.treeUri, tree.treeUri);
      expect(restored.backupPath, '/private/TyLogVault');
    },
  );

  test('Android uses SAF vaults and never creates a private replacement', () {
    const local = VaultEntry(
      id: 'local',
      name: 'Local',
      path: '/private/TyLog',
    );
    const tree = VaultEntry(
      id: 'tree',
      name: 'Tree',
      path: '',
      storageKind: 'android-tree',
      treeUri: 'content://provider/tree/primary%3ATyLog',
    );

    expect(vaultNeedsAndroidTreeMigration(local, android: true), isTrue);
    expect(vaultNeedsAndroidTreeMigration(tree, android: true), isFalse);
    expect(vaultNeedsAndroidTreeMigration(local, android: false), isFalse);
    expect(
      shouldCreateDefaultReplacementVault(entriesEmpty: true, android: true),
      isFalse,
    );
    expect(
      shouldCreateDefaultReplacementVault(entriesEmpty: true, android: false),
      isTrue,
    );
  });

  test('iOS vault paths follow the current app container', () {
    expect(
      rebaseIosVaultPath(
        '/var/mobile/Containers/Data/Application/OLD/Documents/TyLogVault',
        '/var/mobile/Containers/Data/Application/NEW/Documents',
        ios: true,
      ),
      '/var/mobile/Containers/Data/Application/NEW/Documents/TyLogVault',
    );
    expect(
      rebaseIosVaultPath('/external/TyLogVault', '/new/Documents', ios: true),
      '/external/TyLogVault',
    );
  });

  test(
    'deviceId is generated once, persisted, and honored when supplied',
    () async {
      final base = await Directory.systemTemp.createTemp('anthorum_registry_');
      addTearDown(() => deleteTempDir(base));
      final file = File('${base.path}/vaults.json');

      final generated = VaultRegistry(file, [], '');
      expect(generated.deviceId, matches(RegExp(r'^[0-9a-f]{16}$')));
      await generated.save();
      final stored =
          jsonDecode(await file.readAsString()) as Map<String, Object?>;
      expect(stored['deviceId'], generated.deviceId);

      final restored = VaultRegistry(
        file,
        [],
        '',
        deviceId: stored['deviceId'] as String,
      );
      expect(restored.deviceId, generated.deviceId);

      // Two fresh installs never collide on the same id.
      expect(VaultRegistry(file, [], '').deviceId, isNot(generated.deviceId));
    },
  );

  test('a list of vaults that is no text is quarantined too', () async {
    final file = await registryIn('anthorum_bytes_');
    await file.writeAsBytes([0x7b, 0xff, 0xfe, 0x00]);
    final registry = await VaultRegistry.load();
    expect(registry.loadWarning, contains('could not be read'));
    expect(await file.readAsString(), contains(registry.activeId));
  });

  test('the time of a sync goes to the disk every five minutes', () async {
    final root = await Directory.systemTemp.createTemp('cloud-time-');
    addTearDown(() => root.delete(recursive: true));
    final file = File('${root.path}/vaults.json');
    final registry = VaultRegistry(file, [
      VaultEntry(id: 'v', name: 'V', path: root.path),
    ], 'v');
    final at = DateTime.utc(2026, 12, 31, 10);
    Future<String?> kept() async =>
        ((jsonDecode(await file.readAsString()) as Map)['vaults'] as List)
                .cast<Map<String, Object?>>()
                .single['cloudSyncedAt']
            as String?;
    await registry.setCloudSynced('v', at);
    expect(await kept(), at.toIso8601String());
    final soon = at.add(const Duration(seconds: 20));
    await registry.setCloudSynced('v', soon);
    expect(registry.entries.single.cloudSyncedAt, soon);
    expect(await kept(), at.toIso8601String());
    final later = at.add(const Duration(minutes: 6));
    await registry.setCloudSynced('v', later);
    expect(await kept(), later.toIso8601String());
  });
}
