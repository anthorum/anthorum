// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/review_queue.dart';
import 'package:anthorum_core/anthorum_core.dart';

class _MemoryStorage extends VaultStorage {
  final Map<String, Uint8List> _files = {};
  final Set<String> _directories = {''};

  @override
  Future<void> createDirectory(String path) async {
    if (path.isEmpty) return;
    final parts = path.split('/');
    for (var i = 1; i <= parts.length; i++) {
      _directories.add(parts.take(i).join('/'));
    }
  }

  @override
  Future<void> delete(String path) async {
    _files.removeWhere((key, _) => key == path || key.startsWith('$path/'));
  }

  @override
  Future<bool> exists(String path) async =>
      _files.containsKey(path) || _directories.contains(path);

  @override
  Future<String> hash(String path) async => throw UnimplementedError();

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    final prefix = path.isEmpty ? '' : '$path/';
    bool included(String candidate) =>
        candidate.startsWith(prefix) &&
        candidate != path &&
        (recursive || !candidate.substring(prefix.length).contains('/'));
    return [
      for (final directory in _directories)
        if (included(directory))
          VaultStorageEntry(path: directory, isDirectory: true),
      for (final entry in _files.entries)
        if (included(entry.key))
          VaultStorageEntry(
            path: entry.key,
            isDirectory: false,
            size: entry.value.length,
          ),
    ];
  }

  @override
  Future<Uint8List> readBytes(String path) async => _files[path]!;

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final bytes = _files[path];
    if (bytes != null) {
      return VaultStorageEntry(
        path: path,
        isDirectory: false,
        size: bytes.length,
      );
    }
    return _directories.contains(path)
        ? VaultStorageEntry(path: path, isDirectory: true)
        : null;
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    final slash = path.lastIndexOf('/');
    if (slash > 0) await createDirectory(path.substring(0, slash));
    _files[path] = Uint8List.fromList(bytes);
  }
}

NoteRef _person(int number) => NoteRef(
  id: 'p$number',
  path: 'notes/p$number.typ',
  title: 'Person $number',
  kind: 'person',
  outgoingLinks: const [],
);

Future<_MemoryStorage> _readyStorage() async {
  final storage = _MemoryStorage();
  final events = [
    for (var i = 0; i < 101; i++)
      {
        'at': '2026-01-01T00:00:00.000Z',
        'decision': 'accept',
        'surface': 'Person $i',
        'entity': 'p${i % 21}',
        'note': 'daily/$i.typ',
      },
    for (var i = 0; i < 3; i++)
      {
        'at': '2026-01-01T00:00:00.000Z',
        'decision': 'reject',
        'surface': 'Person $i',
        'entity': 'p$i',
        'note': 'daily/reject-$i.typ',
      },
  ];
  await storage.writeText(
    '$enrichFeedbackDir/mac.jsonl',
    '${events.map(jsonEncode).join('\n')}\n',
  );
  return storage;
}

VaultIndex _index({int people = 22}) => VaultIndex(
  notesByPath: {for (var i = 0; i < people; i++) _person(i).path: _person(i)},
  backlinksByTarget: const {},
);

void main() {
  test('ready person class without an answer is offered', () async {
    final cards = await loadSlmCards(await _readyStorage(), _index());

    expect(cards, hasLength(1));
    expect(cards.single.kind, 'person');
  });

  for (final action in ['rejected', 'accepted']) {
    test('a $action answer removes the card', () async {
      final storage = await _readyStorage();
      await answerSlmCard(storage, 'mac', 'person', action);

      expect(await loadSlmCards(storage, _index()), isEmpty);
    });
  }

  test('seen leaves the card available', () async {
    final storage = await _readyStorage();
    await answerSlmCard(storage, 'mac', 'person', 'seen');

    expect(await loadSlmCards(storage, _index()), hasLength(1));
  });

  test('answer appends one decision row with an ISO timestamp', () async {
    final storage = _MemoryStorage();
    await answerSlmCard(storage, 'mac', 'person', 'rejected');
    final lines = const LineSplitter().convert(
      await storage.readText('$_decisionsDir/mac.jsonl'),
    );

    expect(lines, hasLength(1));
    final row = jsonDecode(lines.single) as Map<String, dynamic>;
    expect(row['source'], 'slm');
    expect(row['item'], 'slm:person');
    expect(row['action'], 'rejected');
    expect(DateTime.tryParse(row['at'] as String), isNotNull);
    expect((row['at'] as String), endsWith('Z'));
  });

  test('too few enrichment decisions produce no card', () async {
    final storage = _MemoryStorage();
    await storage.writeText(
      '$enrichFeedbackDir/mac.jsonl',
      jsonEncode({
        'at': '2026-01-01T00:00:00.000Z',
        'decision': 'accept',
        'surface': 'Person 0',
        'entity': 'p0',
        'note': 'daily/0.typ',
      }),
    );

    expect(await loadSlmCards(storage, _index()), isEmpty);
  });

  test('review queue exposes Small models last', () {
    expect(ReviewQueueType.values.map((type) => type.name), contains('slm'));
    expect(reviewQueueTypes.last.label, 'Small models');
  });
}

const _decisionsDir = '_system/decisions';
