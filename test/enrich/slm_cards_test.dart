// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/review_queue.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/memory_vault.dart';

NoteRef _person(int number) => NoteRef(
  id: 'p$number',
  path: 'notes/p$number.typ',
  title: 'Person $number',
  kind: 'person',
  outgoingLinks: const [],
);

Future<MemoryVault> _readyStorage() async {
  final storage = MemoryVault();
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
  notesByPath: {
    for (var i = 0; i < people; i++) _person(i).path: _person(i),
  },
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
    final storage = MemoryVault();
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
    final storage = MemoryVault();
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
