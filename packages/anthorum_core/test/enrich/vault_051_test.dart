import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

/// A vault as 0.51.0 left it (SIM.2): its answers count, and what the app only
/// noticed (`ignored`, `removed`, `shown`) no longer moves a suggestion.
void main() {
  const day = 'daily/2026/12/2026-12-20.typ';
  const text =
      '= 2026-12-20\n'
      'Met Alic and Bob.\n'
      'Zuzu sent the plan to Rosa.\n'
      'Lunch with Kit.\n'
      'Stravinsky again.\n';
  late Directory root;
  late LocalVaultStorage storage;

  NoteRef page(String id, String title, [String kind = 'person']) => NoteRef(
    id: id,
    title: title,
    kind: kind,
    path: 'notes/$id.typ',
    outgoingLinks: const [],
  );
  final index = VaultIndex(
    notesByPath: {
      for (final note in [
        const NoteRef(
          id: 'day',
          title: '2026-12-20',
          kind: 'daily',
          path: day,
          outgoingLinks: [],
        ),
        page('alice', 'Alice Example'),
        page('alicia', 'Alicia Sample'),
        page('bob', 'Bob'),
        page('ekaterina', 'Ekaterina Sample'),
        page('rosa', 'Rosa'),
        page('kit', 'Kit'),
      ])
        note.path: note,
    },
    backlinksByTarget: const {},
  );

  // Every kind of row, in the words 0.51.0 wrote them.
  const answers = [
    '{"at":"2026-12-01T10:00:00.000Z","decision":"accept","surface":"Zuzu","entity":"ekaterina","note":"daily/a.typ","context":["t:work"],"proposed_by":"llm:m","confidence":0.8,"reviewed":"sha","linked":true,"origin":"device"}',
    '{"at":"2026-12-01T10:01:00.000Z","decision":"reject","surface":"Rosa","entity":"rosa","note":"daily/a.typ","context":[],"proposed_by":"user"}',
    '{"at":"2026-12-01T10:02:00.000Z","decision":"accept","surface":"Bob","entity":"bob","note":"daily/a.typ","context":[],"proposed_by":"auto","linked":true,"origin":"device"}',
    '{"at":"2026-12-02T10:00:00.000Z","decision":"reject","surface":"Kit","entity":"kit","note":"daily/a.typ","context":[]}',
    '{"at":"2026-12-03T10:00:00.000Z","decision":"forgotten","surface":"Kit","entity":"kit","note":"","context":[],"proposed_by":"user"}',
    '{"at":"2026-12-04T10:00:00.000Z","decision":"forgotten","surface":"Zuzu","entity":"ekaterina","note":"","context":[],"proposed_by":"user"}',
    '{"at":"2026-12-04T10:01:00.000Z","decision":"recalled","surface":"Zuzu","entity":"ekaterina","note":"","context":[],"proposed_by":"user"}',
  ];
  String noticed(String kind, String surface, String entity, int day) =>
      '{"at":"2026-12-${'$day'.padLeft(2, '0')}T10:00:00.000Z",'
      '"decision":"$kind","surface":"$surface","entity":"$entity",'
      '"note":"daily/a.typ","context":[],"origin":"device"}';

  Future<List<Object?>> suggestions() async {
    final memory = EnrichMemory.build(index, await loadEnrichLessons(storage));
    final mentions = EnrichMentions.tryParse(
      (await readEnrichRecord(storage, day))!,
    )!;
    return [
      for (final d in resolveMentions(
        mentions,
        index.notesByPath[day]!,
        memory,
      ))
        (
          d.mention.surface,
          d.status,
          [
            for (final c in d.candidates) (c.note.id, c.score, c.strong),
          ].toString(),
        ),
    ];
  }

  Future<void> noteIt(Iterable<String> extra) => storage.writeText(
    '$enrichFeedbackDir/mac.jsonl',
    [...answers, ...extra].map((row) => '$row\n').join(),
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('vault-051-');
    storage = LocalVaultStorage(root);
    await storage.createDirectory(enrichFeedbackDir);
    await storage.createDirectory('daily/2026/12');
    await storage.writeText(day, text);
    await writeEnrichRecord(storage, day, {
      'schema': 1,
      'note': day,
      'content_sha': enrichContentSha(text),
      'mentions': [
        for (final (surface, line) in [
          ('Alic', 2),
          ('Bob', 2),
          ('Zuzu', 3),
          ('Rosa', 3),
          ('Kit', 4),
        ])
          {'surface': surface, 'type': 'person', 'line': line},
      ],
    });
    await noteIt(const []);
  });
  tearDown(() => root.delete(recursive: true));

  test('ignored, taken-out and shown rows change no suggestion', () async {
    final before = await suggestions();
    final first = resolveMentions(
      EnrichMentions(
        note: day,
        contentSha: '',
        mentions: [
          const EnrichMention(surface: 'Alic', type: 'person', line: 2),
        ],
      ),
      index.notesByPath[day]!,
      EnrichMemory.build(index),
    ).single.target!.id;
    final gold = [
      for (final (surface, entity) in [
        ('Alic', 'alicia'),
        ('Bob', 'bob'),
        ('Zuzu', 'ekaterina'),
        ('Rosa', 'none'),
        ('Kit', 'kit'),
      ])
        jsonEncode({'note': day, 'surface': surface, 'entity': entity}),
    ].join('\n');
    // The measure of SL.5: with and without the answers, and where they differ.
    Future<List<Object?>> measure() async {
      final asked = await linkQuestions(storage, index, gold);
      return [
        await evaluateLinks(storage, index, gold),
        jsonEncode(asked.rows),
        asked.leftOut,
        await sampleLinks(storage, index, 5),
      ];
    }

    final measured = await measure();
    // Each row did count in 0.51.0: the first page for "Alic" went down, and
    // Bob, taken out after his accept, was asked about instead of linked.
    await noteIt([
      for (var i = 5; i < 15; i++) noticed('ignored', 'Alic', first, i),
      noticed('removed', 'Bob', 'bob', 15),
      noticed('removed', 'Zuzu', 'ekaterina', 16),
    ]);
    await storage.createDirectory('_system/enrich/shown');
    await storage.writeText(
      '_system/enrich/shown/mac.jsonl',
      [
        for (var i = 1; i < 9; i++)
          '${noticed('shown', 'Alic', first, i).replaceFirst('}', ',"on_screen":true}')}\n',
      ].join(),
    );
    expect(await suggestions(), before);
    expect(await measure(), measured);
    expect(
      before.map((s) => (s as (String, EnrichStatus, String)).$2).toList(),
      [
        EnrichStatus.review,
        EnrichStatus.linked,
        EnrichStatus.linked,
        EnrichStatus.propose,
        EnrichStatus.linked,
      ],
    );
  });

  test('a page shown three times is still suggested as new', () async {
    const entity = ProposedEntity(
      key: 'stravinsky',
      name: 'Stravinsky',
      type: 'person',
      typeVotes: {'person': 2},
      notes: {day, 'notes/music.typ'},
      sources: {'daily', 'notes'},
      days: {'2026-12-20'},
      surfaces: ['Stravinsky'],
      score: 0,
    );
    await noteIt([
      for (var i = 1; i < 5; i++)
        noticed('shown', 'Stravinsky', 'proposed:stravinsky', i),
    ]);
    final ledger = await loadEnrichLessons(storage);
    expect(weeklyProposals([entity], ledger), hasLength(1));
  });

  test('a vault from 0.51.0 keeps every answer and every byte', () async {
    await noteIt([
      noticed('ignored', 'Alic', 'alice', 5),
      noticed('removed', 'Bob', 'bob', 15),
      'not json',
    ]);
    await storage.createDirectory('_system/enrich/shown');
    const shown = '_system/enrich/shown/mac.jsonl';
    await storage.writeText(shown, '${noticed('shown', 'Bob', 'bob', 1)}\n');
    final files = {
      for (final path in ['$enrichFeedbackDir/mac.jsonl', shown])
        path: await storage.readText(path),
    };

    expect(
      [
        for (final row in await loadEnrichFeedback(storage))
          (row.surface, row.entity, row.accepted),
      ],
      [
        ('Zuzu', 'ekaterina', true),
        ('Rosa', 'rosa', false),
        ('Bob', 'bob', true),
        ('Kit', 'kit', false),
      ],
    );
    expect(await loadEnrichForgotten(storage), hasLength(3));
    final lessons = enrichLessons(index, await loadEnrichLessons(storage));
    expect(
      [for (final l in lessons) (l.kind, l.surfaces.single)],
      [(LessonKind.declined, 'Rosa'), (LessonKind.name, 'Zuzu')],
    );
    final memory = EnrichMemory.build(index, await loadEnrichLessons(storage));
    expect(memory.isRejected('Rosa', 'rosa'), isTrue, reason: 'a no stays');
    expect(memory.isRejected('Kit', 'kit'), isFalse, reason: 'forgotten');
    expect(memory.acceptedCount('Zuzu', 'ekaterina'), 1, reason: 'recalled');
    // Forgetting still works on this vault, and only adds.
    await forgetLesson(
      storage,
      lessons.last,
      device: 'mac',
      now: DateTime.utc(2026, 12, 28),
    );
    for (final MapEntry(key: path, value: old) in files.entries) {
      expect(await storage.readText(path), startsWith(old));
    }
    expect(await storage.readText(shown), files[shown]);
    expect(
      enrichLessons(index, await loadEnrichLessons(storage)).single.kind,
      LessonKind.declined,
    );
  });
}
