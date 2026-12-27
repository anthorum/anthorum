import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/platform_file_actions.dart';
import '../support/temp_dir.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('SAF note imports validate the exact bytes sent to storage', () async {
    final dir = await Directory.systemTemp.createTemp('anthorum_import_guard_');
    addTearDown(() => deleteTempDir(dir));
    final source = File('${dir.path}/source.typ');
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        AndroidTreeVaultStorage.channel,
        null,
      ),
    );
    final storage = AndroidTreeVaultStorage(
      uri: 'content://test/tree',
      name: 'Test',
    );
    await source.writeAsString(
      '{"revision":{"id":"note-1"},"node":{"content":"note"}}',
    );
    await expectLater(
      importPlatformFile(storage, 'notes/a.typ', source),
      throwsFormatException,
    );
    expect(calls, isEmpty);
    await source.writeAsString('Headerless legacy note');
    await importPlatformFile(storage, 'notes/a.typ', source);
    final write = calls.singleWhere(
      (call) =>
          call.method == 'write' && call.arguments['path'] == 'notes/a.typ',
    );
    expect(
      utf8.decode(write.arguments['bytes'] as List<int>),
      'Headerless legacy note',
    );
    calls.clear();
    await importPlatformFile(storage, 'assets/a.bin', source);
    expect(calls.single.method, 'import');
  });

  test(
    'revision JSON cannot replace a daily note through local or SAF storage',
    () async {
      final dir = await Directory.systemTemp.createTemp('anthorum_guard_');
      addTearDown(() => deleteTempDir(dir));
      final local = LocalVaultStorage(dir);
      const path = 'daily/2026/11/2026-11-02.typ';
      const note = '#import "/_system/tylog.typ" as tylog\n\nExisting note';
      const revision =
          '{"revision":{"id":"note-1"},"history":[],"node":{"content":"Existing note"}}';
      await local.writeText(path, note);
      await expectLater(local.writeText(path, revision), throwsFormatException);
      expect(await local.readText(path), note);
      await local.writeText('_system/revisions/note-1.json', revision);

      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
        call,
      ) async {
        calls.add(call);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          AndroidTreeVaultStorage.channel,
          null,
        ),
      );
      final saf = AndroidTreeVaultStorage(
        uri: 'content://test/tree',
        name: 'Test',
      );
      await expectLater(saf.writeText(path, revision), throwsFormatException);
      expect(calls, isEmpty);
    },
  );

  test(
    'partial node revisions with a generated id cannot replace notes',
    () async {
      final dir = await Directory.systemTemp.createTemp('anthorum_partial_id_');
      addTearDown(() => deleteTempDir(dir));
      final local = LocalVaultStorage(dir);
      const path = 'notes/a.typ';
      const original = 'Existing note';
      final id = 'note-${'a' * 64}';
      final record = jsonEncode({
        'revision': {'id': id, 'entityKind': 'node', 'entityId': 'n1'},
      });
      await local.writeText(path, original);
      await expectLater(local.writeText(path, record), throwsFormatException);
      expect(await local.readText(path), original);
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
        call,
      ) async {
        calls.add(call);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          AndroidTreeVaultStorage.channel,
          null,
        ),
      );
      final saf = AndroidTreeVaultStorage(
        uri: 'content://test/tree',
        name: 'Test',
      );
      await expectLater(saf.writeText(path, record), throwsFormatException);
      expect(calls, isEmpty);
      for (final revision in [
        {'id': 'note-draft', 'entityKind': 'node', 'entityId': 'n1'},
        {'id': id, 'entityKind': 'other', 'entityId': 'n1'},
        {'id': id, 'entityKind': 'node'},
      ]) {
        final legacy = jsonEncode({'revision': revision});
        await local.writeText(path, legacy);
        expect(await local.readText(path), legacy);
      }
    },
  );

  test('incomplete revision records cannot replace notes', () async {
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_partial_revision_',
    );
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    const path = 'notes/a.typ';
    const original = 'Existing note';
    await storage.writeText(path, original);
    for (final record in [
      '{"revision":{"id":"note-1"},"history":[],"node":{}}',
      '{"revision":{"id":"note-1"},"history":[]}',
    ]) {
      await expectLater(storage.writeText(path, record), throwsFormatException);
      expect(await storage.readText(path), original);
    }
    const legacy = '{"revision":{"id":"draft"},"history":[],"node":{}}';
    await storage.writeText(path, legacy);
    expect(await storage.readText(path), legacy);
  });

  test('revision records missing an id cannot replace notes', () async {
    final dir = await Directory.systemTemp.createTemp('anthorum_revision_no_id_');
    addTearDown(() => deleteTempDir(dir));
    final local = LocalVaultStorage(dir);
    const path = 'notes/a.typ';
    const original = 'Existing note';
    const record =
        '{"revision":{"entityKind":"node","entityId":"n1",'
        '"payloadJson":"{}","createdAtMs":1},"history":[],'
        '"node":{"content":"Existing note"}}';
    const noHistory =
        '{"revision":{"entityKind":"node","entityId":"n1",'
        '"payloadJson":"{}","createdAtMs":1},'
        '"node":{"content":"Existing note"}}';
    await local.writeText(path, original);
    const metadataOnly =
        '{"revision":{"entityKind":"node","entityId":"n1",'
        '"payloadJson":"{}","createdAtMs":1}}';
    for (final value in [record, noHistory, metadataOnly]) {
      await expectLater(local.writeText(path, value), throwsFormatException);
      expect(await local.readText(path), original);
    }
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        AndroidTreeVaultStorage.channel,
        null,
      ),
    );
    final saf = AndroidTreeVaultStorage(
      uri: 'content://test/tree',
      name: 'Test',
    );
    for (final value in [record, noHistory, metadataOnly]) {
      await expectLater(saf.writeText(path, value), throwsFormatException);
    }
    expect(calls, isEmpty);
    const legacy = '{"revision":{},"history":[],"node":{"content":"draft"}}';
    await local.writeText(path, legacy);
    expect(await local.readText(path), legacy);
  });

  test(
    'revision metadata and history cannot replace notes without id or node',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_revision_history_',
      );
      addTearDown(() => deleteTempDir(dir));
      final local = LocalVaultStorage(dir);
      const path = 'notes/a.typ';
      const original = 'Existing note';
      const record =
          '{"revision":{"entityKind":"node","entityId":"n1",'
          '"payloadJson":"{}","createdAtMs":1},"history":[]}';
      await local.writeText(path, original);
      await expectLater(local.writeText(path, record), throwsFormatException);
      expect(await local.readText(path), original);
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
        call,
      ) async {
        calls.add(call);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          AndroidTreeVaultStorage.channel,
          null,
        ),
      );
      final saf = AndroidTreeVaultStorage(
        uri: 'content://test/tree',
        name: 'Test',
      );
      await expectLater(saf.writeText(path, record), throwsFormatException);
      expect(calls, isEmpty);
      const legacy =
          '{"revision":{"entityKind":"node","entityId":"n1"},"history":[]}';
      await local.writeText(path, legacy);
      expect(await local.readText(path), legacy);
    },
  );

  test('note revision metadata without node cannot replace notes', () async {
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_revision_metadata_',
    );
    addTearDown(() => deleteTempDir(dir));
    final local = LocalVaultStorage(dir);
    const path = 'notes/a.typ';
    const original = 'Existing note';
    const record =
        '{"revision":{"id":"note-1","entityKind":"node",'
        '"entityId":"n1","payloadJson":"{}","createdAtMs":1}}';
    await local.writeText(path, original);
    await expectLater(local.writeText(path, record), throwsFormatException);
    expect(await local.readText(path), original);
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        AndroidTreeVaultStorage.channel,
        null,
      ),
    );
    final saf = AndroidTreeVaultStorage(
      uri: 'content://test/tree',
      name: 'Test',
    );
    await expectLater(saf.writeText(path, record), throwsFormatException);
    expect(calls, isEmpty);
    const legacy = '{"revision":{"id":"note-1","entityKind":"node"}}';
    await local.writeText(path, legacy);
    expect(await local.readText(path), legacy);
  });

  test(
    'note writes and appends reject invalid UTF-8 and preserve legacy text',
    () async {
      final dir = await Directory.systemTemp.createTemp('anthorum_guard_extra_');
      addTearDown(() => deleteTempDir(dir));
      final storage = LocalVaultStorage(dir);
      const path = 'notes/legacy.typ';
      const legacy = 'A headerless legacy note with {braces}.\n';
      await storage.writeText(path, legacy);
      await expectLater(storage.writeBytes(path, [255]), throwsFormatException);
      expect(await storage.readText(path), legacy);
      const other = 'notes/append.typ';
      await expectLater(
        storage.appendBytes(other, [255]),
        throwsFormatException,
      );
      expect(await storage.exists(other), isFalse);
      await storage.writeText(other, '{"legacy": true}');
      expect(await storage.readText(other), '{"legacy": true}');
      await storage.appendBytes(path, utf8.encode('More text.\n'));
      expect(
        await storage.readText(path),
        '$legacy'
        'More text.\n',
      );
    },
  );

  test(
    'JSON-shaped legacy notes are writable through local and SAF storage',
    () async {
      final dir = await Directory.systemTemp.createTemp('anthorum_legacy_json_');
      addTearDown(() => deleteTempDir(dir));
      const text = '{"revision":{},"node":{}}';
      final local = LocalVaultStorage(dir);
      await local.writeText('notes/legacy.typ', text);
      expect(await local.readText('notes/legacy.typ'), text);

      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
        call,
      ) async {
        calls.add(call);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          AndroidTreeVaultStorage.channel,
          null,
        ),
      );
      final saf = AndroidTreeVaultStorage(
        uri: 'content://test/tree',
        name: 'Test',
      );
      await saf.writeText('notes/legacy.typ', text);
      expect(
        calls.any(
          (call) =>
              call.method == 'write' &&
              call.arguments['path'] == 'notes/legacy.typ',
        ),
        isTrue,
      );
    },
  );

  test('SAF append validates note bytes before sending the append', () async {
    final calls = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
      call,
    ) async {
      calls.add(call.method);
      if (call.method == 'exists') return false;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        AndroidTreeVaultStorage.channel,
        null,
      ),
    );
    final storage = AndroidTreeVaultStorage(
      uri: 'content://test/tree',
      name: 'Test',
    );
    await expectLater(
      storage.appendBytes('notes/a.typ', [255]),
      throwsFormatException,
    );
    expect(calls, ['exists']);
  });

  test(
    'concurrent SAF appends survive a provider without append mode',
    () async {
      var content = 'start\n';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
        call,
      ) async {
        switch (call.method) {
          case 'append':
            throw PlatformException(code: 'unsupported');
          case 'exists':
            return true;
          case 'read':
            final snapshot = content;
            await Future<void>.delayed(const Duration(milliseconds: 20));
            return Uint8List.fromList(utf8.encode(snapshot));
          case 'write':
            content = utf8.decode(
              (call.arguments as Map)['bytes'] as Uint8List,
            );
            return null;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          AndroidTreeVaultStorage.channel,
          null,
        ),
      );
      final first = AndroidTreeVaultStorage(
        uri: 'content://test/tree',
        name: 'Test',
      );
      final second = AndroidTreeVaultStorage(
        uri: 'content://test/tree',
        name: 'Test',
      );
      await Future.wait([
        first.appendBytes('logs/events.jsonl', utf8.encode('one\n')),
        second.appendBytes('logs/events.jsonl', utf8.encode('two\n')),
      ]);
      expect(content, 'start\none\ntwo\n');
    },
  );

  test('a later SAF append waits for a timed-out provider call', () async {
    final originalTimeout = AndroidTreeVaultStorage.safCallTimeout;
    AndroidTreeVaultStorage.safCallTimeout = const Duration(milliseconds: 50);
    addTearDown(() => AndroidTreeVaultStorage.safCallTimeout = originalTimeout);
    final pending = Completer<Object?>();
    var calls = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (call) {
      if (call.method == 'append') {
        calls++;
        return calls == 1 ? pending.future : Future.value(null);
      }
      return Future.value(null);
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        AndroidTreeVaultStorage.channel,
        null,
      ),
    );
    final storage = AndroidTreeVaultStorage(
      uri: 'content://test/timeout-queue',
      name: 'Test',
    );
    const path = 'logs/events.jsonl';
    await expectLater(
      storage.appendBytes(path, utf8.encode('one\n')),
      throwsA(isA<PlatformException>()),
    );
    // It is told in time that nothing was written.
    await expectLater(
      storage.appendBytes(path, utf8.encode('two\n')),
      throwsA(isA<PlatformException>()),
    );
    final third = storage.appendBytes(path, utf8.encode('three\n'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(calls, 1);
    pending.complete();
    await third;
    expect(calls, 2);
  });

  test('late successful note write commits its index marker', () async {
    final originalTimeout = AndroidTreeVaultStorage.safCallTimeout;
    AndroidTreeVaultStorage.safCallTimeout = const Duration(milliseconds: 50);
    addTearDown(() => AndroidTreeVaultStorage.safCallTimeout = originalTimeout);
    final pending = Completer<Object?>();
    final committed = Completer<void>();
    final markers = <Map<String, dynamic>>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
      call,
    ) async {
      if (call.method == 'write') {
        if (call.arguments['path'] == 'notes/a.typ') return pending.future;
        final value =
            jsonDecode(utf8.decode(call.arguments['bytes'] as Uint8List))
                as Map<String, dynamic>;
        markers.add(value);
        if (value.containsKey('committedAt')) committed.complete();
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        AndroidTreeVaultStorage.channel,
        null,
      ),
    );
    final storage = AndroidTreeVaultStorage(
      uri: 'content://test/write-late',
      name: 'Test',
    );
    await expectLater(
      storage.writeText('notes/a.typ', 'hello'),
      throwsA(isA<PlatformException>()),
    );
    expect(markers.single, {'path': 'notes/a.typ'});
    pending.complete();
    await committed.future.timeout(const Duration(seconds: 1));
    expect(markers.last['path'], 'notes/a.typ');
  });

  test('late failed note write leaves its index marker dirty', () async {
    final originalTimeout = AndroidTreeVaultStorage.safCallTimeout;
    AndroidTreeVaultStorage.safCallTimeout = const Duration(milliseconds: 50);
    addTearDown(() => AndroidTreeVaultStorage.safCallTimeout = originalTimeout);
    final pending = Completer<Object?>();
    final markers = <Map<String, dynamic>>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
      call,
    ) async {
      if (call.method == 'write') {
        if (call.arguments['path'] == 'notes/a.typ') return pending.future;
        markers.add(
          jsonDecode(utf8.decode(call.arguments['bytes'] as Uint8List))
              as Map<String, dynamic>,
        );
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        AndroidTreeVaultStorage.channel,
        null,
      ),
    );
    final storage = AndroidTreeVaultStorage(
      uri: 'content://test/write-failure',
      name: 'Test',
    );
    await expectLater(
      storage.writeText('notes/a.typ', 'hello'),
      throwsA(isA<PlatformException>()),
    );
    pending.completeError(PlatformException(code: 'write_failed'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(markers, [
      {'path': 'notes/a.typ'},
    ]);
  });

  test('late successful note append commits its index marker', () async {
    final originalTimeout = AndroidTreeVaultStorage.safCallTimeout;
    AndroidTreeVaultStorage.safCallTimeout = const Duration(milliseconds: 50);
    addTearDown(() => AndroidTreeVaultStorage.safCallTimeout = originalTimeout);
    final pending = Completer<Object?>();
    final committed = Completer<void>();
    final markers = <Map<String, dynamic>>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
      call,
    ) async {
      if (call.method == 'exists') return false;
      if (call.method == 'append') return pending.future;
      if (call.method == 'write') {
        final value =
            jsonDecode(utf8.decode(call.arguments['bytes'] as Uint8List))
                as Map<String, dynamic>;
        markers.add(value);
        if (value.containsKey('committedAt')) committed.complete();
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        AndroidTreeVaultStorage.channel,
        null,
      ),
    );
    final storage = AndroidTreeVaultStorage(
      uri: 'content://test/late',
      name: 'Test',
    );
    await expectLater(
      storage.appendBytes('notes/a.typ', utf8.encode('hello')),
      throwsA(isA<PlatformException>()),
    );
    expect(markers.single, {'path': 'notes/a.typ'});
    pending.complete();
    await committed.future.timeout(const Duration(seconds: 1));
    expect(markers.last['path'], 'notes/a.typ');
  });

  test('a timed-out SAF fallback write keeps later appends queued', () async {
    final originalTimeout = AndroidTreeVaultStorage.safCallTimeout;
    AndroidTreeVaultStorage.safCallTimeout = const Duration(milliseconds: 50);
    addTearDown(() => AndroidTreeVaultStorage.safCallTimeout = originalTimeout);
    final pending = Completer<Object?>();
    var content = 'start\n';
    var writes = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
      call,
    ) async {
      switch (call.method) {
        case 'append':
          throw PlatformException(code: 'unsupported');
        case 'exists':
          return true;
        case 'read':
          return Uint8List.fromList(utf8.encode(content));
        case 'write':
          writes++;
          final next = utf8.decode(call.arguments['bytes'] as Uint8List);
          if (writes == 1) await pending.future;
          content = next;
          return null;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        AndroidTreeVaultStorage.channel,
        null,
      ),
    );
    final storage = AndroidTreeVaultStorage(
      uri: 'content://test/fallback-timeout',
      name: 'Test',
    );
    const path = 'logs/events.jsonl';
    await expectLater(
      storage.appendBytes(path, utf8.encode('one\n')),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'saf_timeout'),
      ),
    );
    final second = storage.appendBytes(path, utf8.encode('two\n'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(writes, 1);
    pending.complete();
    await second;
    expect(content, 'start\none\ntwo\n');
  });

  test('vault paths reject aliases and control characters', () {
    for (final path in ['assets/./a.bin', 'assets/../a.bin', 'assets/a\nbin']) {
      expect(() => validateVaultPath(path), throwsArgumentError);
    }
    expect(validateVaultPath('assets/a.bin'), 'assets/a.bin');
  });

  test(
    'a stalled SAF call surfaces as a PlatformException instead of hanging',
    () async {
      final originalTimeout = AndroidTreeVaultStorage.safCallTimeout;
      AndroidTreeVaultStorage.safCallTimeout = const Duration(milliseconds: 50);
      addTearDown(
        () => AndroidTreeVaultStorage.safCallTimeout = originalTimeout,
      );
      const channel = MethodChannel('org.anthorum.app/saf');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (call) => Completer<Object?>().future,
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final storage = AndroidTreeVaultStorage(
        uri: 'content://test/tree',
        name: 'Test',
      );

      await expectLater(
        storage.exists('notes/a.typ'),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'saf_timeout',
          ),
        ),
      );
    },
  );

  test(
    'a timed-out SAF append does not retry an operation still in flight',
    () async {
      final originalTimeout = AndroidTreeVaultStorage.safCallTimeout;
      AndroidTreeVaultStorage.safCallTimeout = const Duration(milliseconds: 50);
      addTearDown(
        () => AndroidTreeVaultStorage.safCallTimeout = originalTimeout,
      );
      final calls = <String>[];
      final pending = Completer<Object?>();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
        call,
      ) {
        calls.add(call.method);
        return call.method == 'append' ? pending.future : Future.value(null);
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          AndroidTreeVaultStorage.channel,
          null,
        ),
      );

      final storage = AndroidTreeVaultStorage(
        uri: 'content://test/tree',
        name: 'Test',
      );
      await expectLater(
        storage.appendBytes('logs/events.jsonl', utf8.encode('row\n')),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'saf_timeout'),
        ),
      );
      expect(calls, ['append']);
      pending.complete();
    },
  );

  test(
    'storage contract sees external edits and preserves binary files',
    () async {
      for (final simulatedSaf in [false, true]) {
        final directory = await Directory.systemTemp.createTemp(
          'anthorum_storage_',
        );
        addTearDown(() => deleteTempDir(directory));
        final storage = simulatedSaf
            ? _SimulatedSafStorage(directory)
            : LocalVaultStorage(directory);

        await storage.createDirectory('notes');
        await storage.writeText('notes/a.typ', 'first');
        await storage.writeBytes('assets/data.bin', [0, 1, 2, 255]);
        expect(await storage.readText('notes/a.typ'), 'first');
        expect(await storage.readBytes('assets/data.bin'), [0, 1, 2, 255]);
        expect(
          (await storage.list(recursive: true)).map((entry) => entry.path),
          containsAll(['notes/a.typ', 'assets/data.bin']),
        );

        await File('${directory.path}/notes/a.typ').writeAsString('external');
        expect(await storage.readText('notes/a.typ'), 'external');
        await storage.writeText('notes/a.typ', 'atomic');
        expect(
          await File('${directory.path}/notes/a.typ.tmp').exists(),
          isFalse,
        );
      }
    },
  );

  test('concurrent local appends preserve both complete lines', () async {
    final directory = await Directory.systemTemp.createTemp('anthorum_append_');
    addTearDown(() => deleteTempDir(directory));
    final storage = LocalVaultStorage(directory);
    await Future.wait([
      storage.appendBytes('logs/events.jsonl', utf8.encode('one\n')),
      storage.appendBytes('logs/events.jsonl', utf8.encode('two\n')),
    ]);
    expect(
      (await storage.readText('logs/events.jsonl')).split('\n'),
      anyOf(equals(['one', 'two', '']), equals(['two', 'one', ''])),
    );
  });

  test(
    'composite append routes writes and respects mount permissions',
    () async {
      final main = await Directory.systemTemp.createTemp('anthorum_main_');
      final mount = await Directory.systemTemp.createTemp('anthorum_mount_');
      addTearDown(() async {
        await main.delete(recursive: true);
        await mount.delete(recursive: true);
      });
      final storage = CompositeVaultStorage(
        LocalVaultStorage(main),
        {'archive': LocalVaultStorage(mount)},
        writableMounts: {'archive'},
      );
      await storage.appendBytes('ext/archive/a.jsonl', utf8.encode('row\n'));
      expect(await File('${mount.path}/a.jsonl').readAsString(), 'row\n');
      storage.writableMounts.clear();
      await expectLater(
        storage.appendBytes('ext/archive/a.jsonl', [1]),
        throwsUnsupportedError,
      );
    },
  );

  test('SAF append uses the append channel', () async {
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        AndroidTreeVaultStorage.channel,
        null,
      ),
    );
    final storage = AndroidTreeVaultStorage(
      uri: 'content://test/tree',
      name: 'Test',
    );
    await storage.appendBytes(
      '_system/decisions/a.jsonl',
      utf8.encode('row\n'),
    );
    expect(calls.single.method, 'append');
    expect(calls.single.arguments['bytes'], utf8.encode('row\n'));
  });

  test('concurrent overwrites are atomic and leave no temp files', () async {
    final directory = await Directory.systemTemp.createTemp('anthorum_atomic_');
    addTearDown(() => deleteTempDir(directory));
    final storage = LocalVaultStorage(directory);

    await storage.writeText('notes/a.typ', 'one');
    // Unique temp names: two in-flight writes to the same path must not
    // collide, and the target must never be deleted before the rename.
    await Future.wait([
      storage.writeText('notes/a.typ', 'two'),
      storage.writeText('notes/a.typ', 'three'),
    ]);

    expect(['two', 'three'], contains(await storage.readText('notes/a.typ')));
    final leftovers = await directory
        .list(recursive: true)
        .where((entity) => entity.path.endsWith('.tmp'))
        .toList();
    expect(leftovers, isEmpty);
  });

  test(
    'vault migration copies durable state, verifies hashes, and keeps source',
    () async {
      final sourceDir = await Directory.systemTemp.createTemp('anthorum_source_');
      final destinationDir = await Directory.systemTemp.createTemp(
        'anthorum_destination_',
      );
      addTearDown(() => deleteTempDir(sourceDir));
      addTearDown(() => deleteTempDir(destinationDir));
      final source = LocalVaultStorage(sourceDir);
      final destination = _SimulatedSafStorage(destinationDir);
      final vault = Vault.withStorage(source);
      await vault.ensureCreated();
      await source.writeText('notes/a.typ', 'keep me');
      await source.writeText('.anthorum/sync_state.json', '{"cursors":{}}');
      await source.writeText('_index/index.json', 'cache');

      await copyVaultStorage(source, destination);

      expect(await destination.readText('notes/a.typ'), 'keep me');
      expect(await destination.exists('.anthorum/sync_state.json'), isTrue);
      expect(await destination.exists('_index/index.json'), isFalse);
      expect(await source.readText('notes/a.typ'), 'keep me');
    },
  );

  test('failed migration does not modify the source vault', () async {
    final sourceDir = await Directory.systemTemp.createTemp('anthorum_source_');
    final destinationDir = await Directory.systemTemp.createTemp(
      'anthorum_destination_',
    );
    addTearDown(() => deleteTempDir(sourceDir));
    addTearDown(() => deleteTempDir(destinationDir));
    final source = LocalVaultStorage(sourceDir);
    final vault = Vault.withStorage(source);
    await vault.ensureCreated();
    await source.writeText('notes/a.typ', 'original');

    await expectLater(
      copyVaultStorage(source, _CorruptingStorage(destinationDir)),
      throwsStateError,
    );
    expect(await source.readText('notes/a.typ'), 'original');
  });

  test('simulated SAF storage surfaces permission loss', () async {
    final directory = await Directory.systemTemp.createTemp('anthorum_revoked_');
    addTearDown(() => deleteTempDir(directory));
    final storage = _RevocableSafStorage(directory);
    await storage.writeText('notes/a.typ', 'available');

    storage.revoke();

    await expectLater(storage.readText('notes/a.typ'), throwsStateError);
    expect(() => storage.writeText('notes/a.typ', 'blocked'), throwsStateError);
  });
}

class _SimulatedSafStorage extends LocalVaultStorage {
  _SimulatedSafStorage(super.root);
}

class _CorruptingStorage extends _SimulatedSafStorage {
  _CorruptingStorage(super.root);

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    await super.writeBytes(path, bytes);
    await super.writeBytes(path, utf8.encode('corrupt'));
  }
}

class _RevocableSafStorage extends _SimulatedSafStorage {
  _RevocableSafStorage(super.root);

  bool _revoked = false;

  void revoke() => _revoked = true;

  void _checkPermission() {
    if (_revoked) throw StateError('Persisted tree permission was revoked');
  }

  @override
  Future<Uint8List> readBytes(String path) {
    _checkPermission();
    return super.readBytes(path);
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) {
    _checkPermission();
    return super.writeBytes(path, bytes);
  }
}
