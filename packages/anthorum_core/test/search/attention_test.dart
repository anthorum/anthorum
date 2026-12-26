import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

class _MemoryStorage extends VaultStorage {
  final files = <String, Uint8List>{};
  final listed = <String>[];

  @override
  Future<bool> exists(String path) async => files.containsKey(path);
  @override
  Future<Uint8List> readBytes(String path) async => files[path]!;
  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    files[path] = Uint8List.fromList(bytes);
  }

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    listed.add(path);
    return [
      for (final key in files.keys)
        if (key.startsWith('$path/') &&
            (recursive || !key.substring(path.length + 1).contains('/')))
          VaultStorageEntry(path: key, isDirectory: false),
    ];
  }

  @override
  Future<void> createDirectory(String path) async {}
  @override
  Future<void> delete(String path) async {
    files.remove(path);
  }

  @override
  Future<VaultStorageEntry?> stat(String path) async => null;
  @override
  Future<String> hash(String path) => throw UnimplementedError();
}

NoteRef _note(String kind, [Map<String, Object?> properties = const {}]) =>
    NoteRef(
      id: 'item',
      path: 'item.typ',
      title: 'Item',
      kind: kind,
      outgoingLinks: const [],
      properties: properties,
    );

Future<LocalVaultStorage> _localStorage() async {
  final directory = await Directory.systemTemp.createTemp('attention-test-');
  addTearDown(() => directory.delete(recursive: true));
  return LocalVaultStorage(directory);
}

/// One log that can't be read, as while a sync writes it.
class _OneBroken extends _MemoryStorage {
  @override
  Future<Uint8List> readBytes(String path) async =>
      path.endsWith('/broken.jsonl')
      ? throw const FileSystemException('locked')
      : super.readBytes(path);
}

void main() {
  test('a log that cannot be read costs only its own rows', () async {
    final storage = _OneBroken();
    Decision row(String item) => Decision(
      at: '2026-12-25T10:00:00Z',
      device: 'mac',
      item: item,
      source: 'ocr',
      action: 'accepted',
    );
    await storage.writeText(
      '$decisionsDir/a.jsonl',
      encodeDecisions([row('1')]),
    );
    await storage.writeText('$decisionsDir/broken.jsonl', 'x');
    await storage.writeText(
      '$decisionsDir/z.jsonl',
      encodeDecisions([row('2')]),
    );
    final feedback = jsonEncode({
      'at': '2026-12-25T10:00:00Z',
      'decision': 'accept',
      'surface': 'Kit',
      'entity': 'kit',
      'note': 'daily/a.typ',
    });
    await storage.writeText('$enrichFeedbackDir/broken.jsonl', 'x');
    await storage.writeText('$enrichFeedbackDir/z.jsonl', '$feedback\n');
    final unread = <String>[];
    final all = await loadDecisions(storage, onUnreadable: unread.add);
    expect(all.map((d) => d.item), ['1', '2', 'daily/a.typ']);
    expect(unread, ['$decisionsDir/broken.jsonl']);
  });

  test('storage fallback appends to missing and existing files', () async {
    final storage = _MemoryStorage();
    await storage.appendBytes('events.jsonl', utf8.encode('one\n'));
    await storage.appendBytes('events.jsonl', utf8.encode('two\n'));
    expect(await storage.readText('events.jsonl'), 'one\ntwo\n');
  });

  test('attention maps screenshot statuses', () {
    for (final (status, expected) in <(Object?, String)>[
      (null, 'new'),
      ('inbox', 'new'),
      ('kept', 'kept'),
      ('acted', 'acted'),
      ('archived', 'archived'),
    ]) {
      expect(attentionOf(_note('screenshot', {'status': status})), expected);
    }
  });

  test('attention maps idea statuses', () {
    for (final (status, expected) in <(Object?, String)>[
      (null, 'new'),
      ('new', 'new'),
      ('approved', 'kept'),
      ('archived', 'archived'),
    ]) {
      expect(attentionOf(_note('idea', {'status': status})), expected);
    }
  });

  test('audio attention uses explicit value or defaults to new', () {
    expect(attentionOf(_note('audio')), 'new');
    expect(attentionOf(_note('audio', {'status': 'transcribed'})), 'new');
    expect(attentionOf(_note('audio', {'attention': 'acted'})), 'acted');
  });

  test('explicit valid attention wins and other kinds stay separate', () {
    expect(
      attentionOf(
        _note('screenshot', {'status': 'inbox', 'attention': 'kept'}),
      ),
      'kept',
    );
    expect(attentionOf(_note('screenshot', {'attention': 'unknown'})), 'new');
    for (final kind in ['daily', 'note', 'article', 'task', 'project']) {
      expect(attentionOf(_note(kind, {'status': 'new'})), isNull);
    }
  });

  test('decision log round trips optional fields', () {
    const row = Decision(
      at: '2026-10-29T10:00:00Z',
      device: 'phone',
      item: 'daily/today.typ',
      source: 'enrich',
      action: 'accepted',
      target: 'person/ana.typ',
      context: 'Ana',
    );
    expect(
      Decision.parseLog(encodeDecisions([row])).single.toJson(),
      row.toJson(),
    );
    expect(encodeDecisions([row]), endsWith('\n'));
  });

  test('appendDecisions creates and writes the named ledger', () async {
    final storage = await _localStorage();
    const d1 = Decision(
      at: '2026-10-29T10:00:00Z',
      device: 'phone',
      item: 'daily/today.typ',
      source: 'today',
      action: 'scheduled',
    );

    await appendDecisions(storage, 'github', [d1]);

    expect(
      await storage.readText('$decisionsDir/github.jsonl'),
      encodeDecisions([d1]),
    );
  });

  test('appendDecisions appends rows in order', () async {
    final storage = await _localStorage();
    const d1 = Decision(
      at: 'one',
      device: 'phone',
      item: 'item/one.typ',
      source: 'github',
      action: 'seen',
    );
    const d2 = Decision(
      at: 'two',
      device: 'phone',
      item: 'item/two.typ',
      source: 'github',
      action: 'accepted',
    );
    const d3 = Decision(
      at: 'three',
      device: 'phone',
      item: 'item/three.typ',
      source: 'github',
      action: 'rejected',
    );

    await appendDecisions(storage, 'github', [d1]);
    await appendDecisions(storage, 'github', [d2, d3]);

    final text = await storage.readText('$decisionsDir/github.jsonl');
    expect(text, encodeDecisions([d1]) + encodeDecisions([d2, d3]));
    expect(
      Decision.parseLog(text).map((row) => row.toJson()),
      [d1, d2, d3].map((row) => row.toJson()),
    );
  });

  test('appendDecisions does nothing for empty rows', () async {
    final storage = await _localStorage();

    await appendDecisions(storage, 'github', []);
    expect(await storage.exists(decisionsDir), isFalse);
    expect(await storage.exists('$decisionsDir/github.jsonl'), isFalse);

    await storage.createDirectory(decisionsDir);
    await storage.writeText('$decisionsDir/github.jsonl', 'existing\n');
    await appendDecisions(storage, 'github', []);

    expect(await storage.readText('$decisionsDir/github.jsonl'), 'existing\n');
  });

  test(
    'appendDecisions uses the file name and loadDecisions reads ledgers',
    () async {
      final storage = await _localStorage();
      const github = Decision(
        at: 'one',
        device: 'phone',
        item: 'issue/one',
        source: 'github',
        action: 'sent',
      );
      const device = Decision(
        at: 'two',
        device: 'laptop',
        item: 'issue/two',
        source: 'manual',
        action: 'ignored',
      );

      await appendDecisions(storage, 'dev-1', [github]);
      await appendDecisions(storage, 'other-device', [device]);

      expect(await storage.exists('$decisionsDir/dev-1.jsonl'), isTrue);
      expect(
        (await loadDecisions(
          storage,
          includeEnrichment: false,
        )).map((row) => row.toJson()),
        unorderedEquals([github.toJson(), device.toJson()]),
      );
    },
  );

  test('decision parser skips malformed and unknown action rows', () {
    final valid = const Decision(
      at: '',
      device: '',
      item: 'x',
      source: 'manual',
      action: 'ignored',
    );
    expect(
      Decision.parseLog(
        [
          '{bad json}',
          jsonEncode({...valid.toJson(), 'action': 'invented'}),
          jsonEncode(valid.toJson()),
        ].join('\n'),
      ).map((d) => d.toJson()),
      [valid.toJson()],
    );
  });

  test('loadDecisions merges decision and enrichment ledgers', () async {
    final storage = _MemoryStorage();
    const manual = Decision(
      at: 'now',
      device: 'tablet',
      item: 'idea/one.typ',
      source: 'today',
      action: 'scheduled',
    );
    await storage.writeText(
      '$decisionsDir/device.jsonl',
      encodeDecisions([manual]),
    );
    await storage.writeText(
      '$enrichFeedbackDir/device.jsonl',
      jsonEncode({
        'at': 'then',
        'decision': 'accept',
        'surface': 'Ana',
        'entity': 'ana',
        'note': 'daily/day.typ',
      }),
    );
    await storage.writeText(
      '$enrichShownDir/device.jsonl',
      jsonEncode({
        'at': 'before',
        'decision': 'shown',
        'surface': 'Bob',
        'entity': 'bob',
        'note': 'daily/day.typ',
      }),
    );

    final rows = await loadDecisions(storage);
    expect(rows.map((row) => row.action), ['scheduled', 'accepted', 'seen']);
    expect(rows[1].toJson(), {
      'at': 'then',
      'device': '',
      'item': 'daily/day.typ',
      'source': 'enrich',
      'action': 'accepted',
      'target': 'ana',
      'context': 'Ana',
    });
    expect(rows[2].action, 'seen');
  });

  test(
    'queue decisions can skip enrichment ledgers already used by mentions',
    () async {
      final storage = _MemoryStorage();
      const audio = Decision(
        at: 'now',
        device: 'phone',
        item: 'audio:1',
        source: 'audio',
        action: 'rejected',
      );
      await storage.writeText(
        '$decisionsDir/device.jsonl',
        encodeDecisions([audio]),
      );
      await storage.writeText(
        '$enrichFeedbackDir/device.jsonl',
        '{"at":"then","decision":"accept","surface":"Ana","entity":"ana","note":"daily/day.typ"}',
      );
      await storage.writeText(
        '$enrichShownDir/device.jsonl',
        '{"at":"before","decision":"shown","surface":"Bob","entity":"bob","note":"daily/day.typ"}',
      );

      final rows = await loadDecisions(storage, includeEnrichment: false);

      expect(rows.map((row) => row.toJson()), [audio.toJson()]);
      expect(storage.listed, [decisionsDir]);
    },
  );
}
