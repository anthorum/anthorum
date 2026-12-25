import 'dart:math';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

class _MemoryStorage extends VaultStorage {
  final files = <String, Uint8List>{};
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
  }) async => [
    for (final key in files.keys.toList().reversed)
      if (key.startsWith('$path/') &&
          (recursive || !key.substring(path.length + 1).contains('/')))
        VaultStorageEntry(path: key, isDirectory: false),
  ];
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

void main() {
  const notePath = 'daily/2026/10/2026-10-01.typ';
  final notes = [
    for (final (id, title, kind, path) in [
      ('day', 'Day', 'daily', notePath),
      ('silva', 'André Silva', 'person', 'notes/silva.typ'),
      ('costa', 'André Costa', 'person', 'notes/costa.typ'),
    ])
      NoteRef(
        id: id,
        title: title,
        kind: kind,
        path: path,
        outgoingLinks: const [],
      ),
  ];
  final index = VaultIndex(
    notesByPath: {for (final n in notes) n.path: n},
    backlinksByTarget: const {},
  );
  late _MemoryStorage storage;
  final gold = jsonEncode({
    'note': notePath,
    'surface': 'André',
    'entity': 'silva',
  });

  Future<void> ledger(String note) => storage.writeText(
    '$enrichFeedbackDir/device.jsonl',
    [
      for (final (entity, decision) in [
        ('silva', 'accept'),
        ('costa', 'reject'),
      ])
        jsonEncode({
          'note': note,
          'surface': 'André',
          'entity': entity,
          'decision': decision,
          'at': '2026-10-01',
          'context': [],
        }),
    ].join('\n'),
  );

  setUp(() async {
    storage = _MemoryStorage();
    await storage.writeBytes(
      AnthorumVaultPaths.index,
      encodeVaultIndexBytes(index),
    );
    await storage.writeText(
      enrichMentionsPath(notePath),
      jsonEncode({
        'schema': 1,
        'note': notePath,
        'content_sha': 'fixture',
        'mentions': [
          {'surface': 'André', 'type': 'person', 'line': 1},
          {'surface': 'André', 'type': 'person', 'line': 2},
          {'surface': 'Nobody', 'type': 'person', 'line': 3},
          {'surface': 'André Silva', 'type': 'person', 'line': 4},
        ],
      }),
    );
  });

  test('held-out ledger turns ambiguous review into a correct link', () async {
    await ledger('daily/other.typ');
    final report = await evaluateLinks(storage, index, gold);
    expect(
      report,
      contains('| Empty ledger | 1 | 0 | 0 | 1 | 0 | n/a | 0.0000 | 0.0000 |'),
    );
    expect(
      report,
      contains(
        '| Held-out ledger | 1 | 1 | 0 | 0 | 0 | 1.0000 | 1.0000 | 1.0000 |',
      ),
    );
  });

  test(
    'links written by accepted mentions do not leak into the empty arm',
    () async {
      NoteRef ref(
        String id,
        String title,
        String kind,
        String path, [
        List<String> links = const [],
      ]) => NoteRef(
        id: id,
        title: title,
        kind: kind,
        path: path,
        outgoingLinks: links,
        tags: kind == 'daily' ? const ['lab', 'kpi', 'farm'] : const [],
      );
      // Two people named Anna; on earlier days with the same tags Anna->anna2
      // was accepted and written back as a link: only the ledger favours anna2.
      final days = [
        for (final d in [2, 3, 4, 5, 6])
          ref('d$d', 'D$d', 'daily', 'daily/2026/09/2026-09-0$d.typ', [
            'anna2',
          ]),
      ];
      final annaIndex = VaultIndex(
        notesByPath: {
          for (final n in [
            ref('day', 'Day', 'daily', notePath),
            ref('anna1', 'Anna', 'person', 'notes/anna1.typ'),
            ref('anna2', 'Anna', 'person', 'notes/anna2.typ'),
            ...days,
          ])
            n.path: n,
        },
        backlinksByTarget: const {},
      );
      await storage.writeText(
        enrichMentionsPath(notePath),
        jsonEncode({
          'schema': 1,
          'note': notePath,
          'content_sha': 'fixture',
          'mentions': [
            {'surface': 'Anna', 'type': 'person', 'line': 1},
          ],
        }),
      );
      await storage.writeText(
        '$enrichFeedbackDir/device.jsonl',
        [
          for (final n in days)
            jsonEncode({
              'note': n.path,
              'surface': 'Anna',
              'entity': 'anna2',
              'decision': 'accept',
              'at': '2026-09-0${n.id.substring(1)}',
              'context': ['t:lab', 't:kpi', 't:farm'],
            }),
        ].join('\n'),
      );
      const annaGold =
          '{"note":"daily/2026/10/2026-10-01.typ","surface":"Anna","entity":"anna2"}';
      final report = await evaluateLinks(storage, annaIndex, annaGold);
      expect(
        report,
        contains(
          '| Empty ledger | 1 | 0 | 0 | 1 | 0 | n/a | 0.0000 | 0.0000 |',
        ),
      );
      expect(report, contains('| Held-out ledger | 1 | 1 | 0 | 0 | 0 |'));
    },
  );

  test(
    'perSource keeps another source\'s ledger out of the silo arm',
    () async {
      // André->silva was accepted on a screenshot, not in the journal.
      await ledger('screenshots/2026/shot-1.typ');
      final withShot = VaultIndex(
        notesByPath: {
          for (final n in notes) n.path: n,
          'screenshots/2026/shot-1.typ': NoteRef(
            id: 'shot-1',
            title: 'Shot',
            kind: 'screenshot',
            path: 'screenshots/2026/shot-1.typ',
            outgoingLinks: const [],
          ),
        },
        backlinksByTarget: const {},
      );
      expect(
        await evaluateLinks(storage, withShot, gold),
        contains('| Held-out ledger | 1 | 1 | 0 | 0 | 0 |'),
      );
      expect(
        await evaluateLinks(storage, withShot, gold, perSource: true),
        contains('| Per-source held-out ledger | 1 | 0 | 0 | 1 | 0 |'),
      );
    },
  );

  test('ledgerBefore drops feedback recorded on or after the cutoff', () async {
    await ledger('daily/other.typ');
    final report = await evaluateLinks(
      storage,
      index,
      gold,
      ledgerBefore: '2026-10-01',
    );
    expect(report, contains('| Held-out ledger | 1 | 0 | 0 | 1 | 0 |'));
    expect(
      await evaluateLinks(storage, index, gold, ledgerBefore: '2026-10-02'),
      contains('| Held-out ledger | 1 | 1 | 0 | 0 | 0 |'),
    );
  });

  test('held-out top-1 counts contested rows using resolver ranking', () async {
    final anna1 = NoteRef(
      id: 'anna1',
      title: 'Anna',
      kind: 'person',
      path: 'notes/anna1.typ',
      outgoingLinks: const [],
    );
    final anna2 = NoteRef(
      id: 'anna2',
      title: 'Anna',
      kind: 'person',
      path: 'notes/anna2.typ',
      outgoingLinks: const [],
    );
    final annaIndex = VaultIndex(
      notesByPath: {
        notePath: notes.first,
        anna1.path: anna1,
        anna2.path: anna2,
      },
      backlinksByTarget: const {},
    );
    const annaGold =
        '{"note":"daily/2026/10/2026-10-01.typ","surface":"Anna","entity":"anna2"}';
    await storage.writeText(
      enrichMentionsPath(notePath),
      jsonEncode({
        'schema': 1,
        'note': notePath,
        'content_sha': 'fixture',
        'mentions': [
          {'surface': 'Anna', 'type': 'person', 'line': 1},
        ],
      }),
    );

    final withoutFeedback = await evaluateLinks(storage, annaIndex, annaGold);
    final storedTop = [anna1, anna2].first.id;
    expect(
      withoutFeedback,
      contains(
        'Top-1 on rows with 2+ candidates (held-out ledger): '
        '${storedTop == 'anna2' ? '1/1' : '0/1'}',
      ),
    );
    await storage.writeText(
      '$enrichFeedbackDir/device.jsonl',
      jsonEncode({
        'note': 'daily/other.typ',
        'surface': 'Anna',
        'entity': 'anna2',
        'decision': 'accept',
        'at': '2026-10-01',
        'context': [],
      }),
    );
    final withFeedback = await evaluateLinks(storage, annaIndex, annaGold);
    expect(
      withFeedback,
      contains('Top-1 on rows with 2+ candidates (held-out ledger): 1/1'),
    );
  });

  test(
    'own note+surface feedback is excluded, including folded surfaces',
    () async {
      await ledger(notePath);
      final report = await evaluateLinks(storage, index, gold);
      expect(report, contains('| Held-out ledger | 1 | 0 | 0 | 1 | 0 |'));
      await storage.writeText(
        '$enrichFeedbackDir/second.jsonl',
        jsonEncode({
          'note': notePath,
          'surface': 'ANDRE',
          'entity': 'silva',
          'decision': 'accept',
        }),
      );
      expect(
        await evaluateLinks(storage, index, gold),
        contains('| Held-out ledger | 1 | 0 | 0 | 1 | 0 |'),
      );
    },
  );

  test(
    'shown ledger is excluded from feedback, eval-links and samples',
    () async {
      final report = await evaluateLinks(storage, index, gold);
      final samples = await sampleLinks(storage, index, 3);
      await storage.writeText(
        '$enrichShownDir/device.jsonl',
        jsonEncode({
          'note': 'daily/other.typ',
          'surface': 'André',
          'entity': 'silva',
          'decision': 'shown',
        }),
      );
      expect(await loadEnrichFeedback(storage), isEmpty);
      expect((await loadEnrichShown(storage)).single.shown, isTrue);
      expect(await evaluateLinks(storage, index, gold), report);
      expect(await sampleLinks(storage, index, 3), samples);
    },
  );

  test('none, proposals, empty gold and unlabelled rows', () async {
    final rows = [
      {'note': notePath, 'surface': 'Nobody', 'entity': 'none'},
      {'note': notePath, 'surface': 'André Silva', 'entity': 'none'},
    ];
    expect(
      await evaluateLinks(storage, index, rows.map(jsonEncode).join('\n')),
      contains(
        '| Empty ledger | 2 | 0 | 1 | 0 | 1 | 0.0000 | 0.5000 | 0.0000 |',
      ),
    );
    expect(
      await evaluateLinks(storage, index, ''),
      contains('| Empty ledger | 0 | 0 | 0 | 0 | 0 | n/a | n/a | n/a |'),
    );
    await expectLater(
      evaluateLinks(
        storage,
        index,
        jsonEncode({'note': notePath, 'surface': 'André', 'entity': null}),
      ),
      throwsFormatException,
    );
    await expectLater(
      evaluateLinks(storage, index, gold.replaceFirst('André', 'Missing')),
      throwsFormatException,
    );
  });

  test(
    'ambiguous samples keep close two-candidate rows, closest first',
    () async {
      final rows = await sampleLinks(storage, index, 10, ambiguous: true);
      expect(rows, isNotEmpty);
      for (final row in rows) {
        expect((row['candidates'] as List).length, greaterThanOrEqualTo(2));
        expect(row['gap'] as double, lessThan(log(4)));
      }
      expect(rows.map((r) => r['surface']), contains('André'));
      final gaps = [for (final r in rows) r['gap'] as double];
      expect(gaps, [...gaps]..sort());
    },
  );

  test(
    'samples are deterministic, unique, labelled null, and contain candidates',
    () async {
      final first = await sampleLinks(storage, index, 3);
      final entries = storage.files.entries.toList().reversed.toList();
      storage.files
        ..clear()
        ..addEntries(entries);
      expect(await sampleLinks(storage, index, 3), first);
      expect(first.map((r) => r['surface']).toSet(), hasLength(3));
      final andre = first.singleWhere((r) => r['surface'] == 'André');
      expect(andre, {
        'note': notePath,
        'surface': 'André',
        'type': 'person',
        'line': 1,
        'context': '', // the note file is not in this storage
        'candidates': ['silva', 'costa'],
        'entity': null,
      });
      await expectLater(sampleLinks(storage, index, 4), throwsStateError);
    },
  );

  test(
    'questions are only the rows whose answer can tell the arms apart',
    () async {
      await storage.writeText(
        notePath,
        '= Day\nLunch in town\n\n- Nobody came\n- André Silva called\n',
      );
      await storage.writeText('notes/costa.typ', '= André Costa\nThe baker\n');
      await storage.writeText(
        '$enrichFeedbackDir/device.jsonl',
        [
          for (final day in ['01', '02', '03'])
            jsonEncode({
              'note': 'daily/other$day.typ',
              'surface': 'André',
              'entity': 'silva',
              'decision': 'accept',
              'at': '2026-10-$day',
              'context': [],
            }),
        ].join('\n'),
      );
      final set = [
        for (final surface in ['André', 'André Silva', '2026-10-27', 'Gone'])
          jsonEncode({'note': notePath, 'surface': surface, 'entity': null}),
      ].join('\n');
      // Without the ledger "André" is a tie, and the first page wins it.
      final off = await linkQuestions(
        storage,
        index,
        set,
        ledgerBefore: '2026-10-01',
      );
      expect(off.rows, isEmpty);
      expect(off.leftOut, {
        'same first suggestion with and without learning': 2,
        'only a date or a number': 1,
        'no longer in the vault': 1,
      });
    },
  );

  test('a question shows its text and names its pages', () async {
    await storage.writeText(notePath, 'Lunch with André\nSaw them\nAt noon\n');
    await storage.writeText('notes/costa.typ', '= André Costa\nThe baker\n');
    await storage.writeText(
      '$enrichFeedbackDir/device.jsonl',
      jsonEncode({
        'note': 'daily/other.typ',
        'surface': 'André',
        'entity': 'costa',
        'decision': 'accept',
        'at': '2026-10-01',
        'context': [],
      }),
    );
    final (:rows, :leftOut) = await linkQuestions(storage, index, gold);
    expect(leftOut, isEmpty);
    final row = rows.single;
    expect(row['context'], 'Lunch with André');
    expect(row['after'], 'Saw them\nAt noon');
    expect(row['entity'], isNull);
    expect(row['candidates'], ['costa', 'silva']);
    expect((row['choices'] as List).first, {
      'id': 'costa',
      'title': 'André Costa',
      'kind': 'person',
      'path': 'notes/costa.typ',
      'about': 'The baker',
    });
  });

  test('a name that the text does not show is not asked about', () async {
    await storage.writeText(
      notePath,
      '#show: tylog.note.with(id: "day", title: "André")\n\nLunch in town\n',
    );
    await storage.writeText(
      '$enrichFeedbackDir/device.jsonl',
      jsonEncode({
        'note': 'daily/other.typ',
        'surface': 'André',
        'entity': 'costa',
        'decision': 'accept',
        'at': '2026-10-01',
        'context': [],
      }),
    );
    final (:rows, :leftOut) = await linkQuestions(storage, index, gold);
    expect(rows, isEmpty);
    expect(leftOut, {'the name is not in the text shown': 1});
  });

  test('samples carry mention line and plain line context', () async {
    const noteText =
        '= Day\n- Met André at lunch\n- Nobody came\n- André Silva called\n';
    await storage.writeText(notePath, noteText);
    final lines = const LineSplitter().convert(noteText);
    final rows = await sampleLinks(storage, index, 3);

    for (final row in rows) {
      expect(row['line'], isA<int>());
      expect(row['context'], isA<String>());
      final line = row['line'] as int;
      expect(row['context'], enrichPlainLine(lines[line - 1]).trim());
    }
    expect(rows.singleWhere((r) => r['surface'] == 'André')['line'], 1);
    expect(
      rows.singleWhere((r) => r['surface'] == 'André Silva')['context'],
      'André Silva called',
    );
  });

  test('sample context is limited to 200 characters', () async {
    await storage.writeText(notePath, List.filled(5, 'x' * 250).join('\n'));
    final rows = await sampleLinks(storage, index, 1);
    expect(rows.single['context'], hasLength(200));
  });

  test(
    'missing and out-of-range note lines have empty sample context',
    () async {
      final missing = await sampleLinks(storage, index, 1);
      expect(missing.single['context'], '');

      await storage.writeText(notePath, '= Day\n');
      await storage.writeText(
        enrichMentionsPath(notePath),
        jsonEncode({
          'schema': 1,
          'note': notePath,
          'content_sha': 'fixture',
          'mentions': [
            {'surface': 'André', 'type': 'person', 'line': 2},
          ],
        }),
      );
      expect((await sampleLinks(storage, index, 1)).single['context'], '');
    },
  );

  test(
    'sample rows retain old values, order, and evaluate as gold rows',
    () async {
      const noteText =
          '= Day\n- Met André at lunch\n- Nobody came\n- André Silva called\n';
      await storage.writeText(notePath, noteText);
      final first = await sampleLinks(storage, index, 3);
      final second = await sampleLinks(storage, index, 3);
      expect(second, first);
      for (final row in first) {
        expect(row, containsPair('note', notePath));
        expect(row, contains('surface'));
        expect(row, containsPair('type', 'person'));
        expect(row['candidates'], isA<List<String>>());
        expect(row, containsPair('entity', null));
      }

      final sampledGold = [
        (await sampleLinks(
          storage,
          index,
          3,
        )).singleWhere((row) => row['surface'] == 'André'),
      ]..single['entity'] = 'silva';
      expect(
        await evaluateLinks(
          storage,
          index,
          sampledGold.map(jsonEncode).join('\n'),
        ),
        await evaluateLinks(storage, index, gold),
      );
    },
  );

  test('duplicate note and surface uses first mention line', () async {
    const noteText =
        '= Day\n- Met André at lunch\n- Nobody came\n- André Silva called\n';
    await storage.writeText(notePath, noteText);
    final rows = await sampleLinks(storage, index, 3);
    expect(rows.where((r) => r['surface'] == 'André'), hasLength(1));
    expect(rows.singleWhere((r) => r['surface'] == 'André')['line'], 1);
  });

  test(
    'CLI dispatch samples without reading gold and evaluates a saved index',
    () async {
      final root = await Directory.systemTemp.createTemp('eval_links_');
      addTearDown(() => root.delete(recursive: true));
      for (final entry in storage.files.entries) {
        final file = File('${root.path}/${entry.key}');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(entry.value);
      }
      final out = '${root.path}/labels.jsonl';
      final sample = await Process.run(Platform.resolvedExecutable, [
        'run',
        'bin/anthorum.dart',
        'eval-links',
        '--vault',
        root.path,
        '--gold',
        'does-not-exist',
        '--sample',
        '2',
        '--out',
        out,
      ]);
      expect(sample.exitCode, 0, reason: '${sample.stderr}');
      expect(
        const LineSplitter().convert(await File(out).readAsString()),
        hasLength(2),
      );
      await File(out).writeAsString(gold);
      final eval = await Process.run(Platform.resolvedExecutable, [
        'run',
        'bin/anthorum.dart',
        'eval-links',
        '--vault',
        root.path,
        '--gold',
        out,
      ]);
      expect(eval.exitCode, 0, reason: '${eval.stderr}');
      expect(eval.stdout, contains('| Empty ledger | 1 | 0 | 0 | 1 |'));
    },
  );
}
