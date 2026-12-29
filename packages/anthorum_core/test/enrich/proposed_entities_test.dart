import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

EnrichMentions mentions(String path, List<EnrichMention> values) =>
    EnrichMentions(note: path, contentSha: '', mentions: values);

EnrichMention mention(String surface, [String type = 'person']) =>
    EnrichMention(surface: surface, type: type, line: 1);

ProposedEntity proposal(
  String key, {
  String type = 'person',
  Set<String> notes = const {'a', 'b'},
  Set<String> sources = const {'daily', 'screenshots'},
  Set<String> days = const {'2026-12-01'},
}) => ProposedEntity(
  key: key,
  name: key,
  type: type,
  typeVotes: {type: 1},
  notes: notes,
  sources: sources,
  days: days,
  surfaces: [key],
  score: 0,
);

EnrichFeedback proposalFeedback(
  String key, {
  required bool accepted,
  required String at,
  List<String> context = const [],
}) => EnrichFeedback(
  surface: key,
  entity: 'proposed:$key',
  accepted: accepted,
  note: '',
  at: at,
  context: context,
);

VaultIndex indexOf([List<NoteRef> notes = const []]) => VaultIndex(
  notesByPath: {for (final note in notes) note.path: note},
  backlinksByTarget: const {},
);

void main() {
  test('a plain name has the key that the full folding gives', () {
    for (final name in ['Ana Example', 'IADE-2 (Lab)', "O'Neil", ' x9 ', '']) {
      // A letter outside ASCII takes the long way.
      expect('${enrichKey(name)}é'.replaceAll('é', 'e'), enrichKey('${name}é'));
    }
    expect(enrichKey('Kátia Z.'), 'katiaz');
  });

  test('page code that a model gave as a name is no name', () {
    for (final code in [
      '#tylog.ref-note',
      'tylog.ref-note',
      '#anthorum.task(id: "x"',
      'tylog.typ',
      '#link("https://example.org")',
    ]) {
      expect(enrichIsCode(code), isTrue, reason: code);
    }
    for (final name in [
      '#Blender',
      'anthorum.org',
      'flowgroove.app',
      'Anthorum',
      'tylog.tagger',
    ]) {
      expect(enrichIsCode(name), isFalse, reason: name);
    }
    final read = EnrichMentions.tryParse({
      'schema': 1,
      'note': 'daily/a.typ',
      'content_sha': 'x',
      'mentions': [
        {'surface': '#tylog.ref-note', 'type': 'project', 'line': 1},
        {'surface': '#Blender', 'type': 'software', 'line': 1},
      ],
    })!;
    expect(read.mentions.single.surface, '#Blender');
  });

  group('weekly proposals', () {
    test('never returns a rejected key', () {
      final rejected = proposal('rejected');
      final result = weeklyProposals(
        [rejected, proposal('kept')],
        [
          proposalFeedback(
            rejected.key,
            accepted: false,
            at: '2026-12-06T12:00:00Z',
          ),
        ],
      );

      expect(result.map((entity) => entity.key), isNot(contains('rejected')));
    });

    test('orders by score consistently across runs', () {
      final candidates = [
        proposal('zeta'),
        proposal('alpha'),
        proposal('middle', notes: {'a', 'b', 'c', 'd'}),
      ];

      final first = weeklyProposals(candidates, const []);
      final second = weeklyProposals(candidates, const []);

      expect(first.map((entity) => entity.key), ['middle', 'alpha', 'zeta']);
      expect(second.map((entity) => entity.key), first.map((e) => e.key));
    });

    test('accepted person from screenshots lifts an equal daily person', () {
      final screenshotPerson = proposal('screenshots-person');
      final dailyPerson = proposal('daily-person', sources: {'daily', 'notes'});
      final result = weeklyProposals(
        [dailyPerson, screenshotPerson],
        [
          // An earlier accepted proposal of the same type and source.
          proposalFeedback(
            'earlier-person',
            accepted: true,
            at: '2026-12-06T12:00:00Z',
            context: ['type:person', 'src:screenshots'],
          ),
        ],
      );

      expect(result.first.key, screenshotPerson.key);
      expect(result.first.score, greaterThan(result.last.score));
    });

    test('an accepted pattern of another type does not lift', () {
      final screenshotPerson = proposal('screenshots-person');
      final dailyPerson = proposal('daily-person', sources: {'daily', 'notes'});
      final result = weeklyProposals(
        [dailyPerson, screenshotPerson],
        [
          proposalFeedback(
            'earlier-place',
            accepted: true,
            at: '2026-12-06T12:00:00Z',
            context: ['type:place', 'src:screenshots'],
          ),
        ],
      );

      expect(result.first.key, dailyPerson.key);
    });

    test('returns at most ten candidates', () {
      final result = weeklyProposals([
        for (var i = 0; i < 12; i++) proposal('candidate-$i'),
      ], const []);

      expect(result, hasLength(10));
    });
  });

  test('groups transliterated surfaces across notes', () {
    final result = proposedEntities(
      {
        'daily/2026/12/2026-12-01.typ': mentions('a', [mention('Stravinsky')]),
        'notes/music.typ': mentions('b', [mention('Stravinsky')]),
        'screenshots/concert.typ': mentions('c', [mention('Стравинский')]),
      },
      indexOf(),
      const [],
    );

    expect(result, hasLength(1));
    final entity = result.single;
    expect(entity.notes, hasLength(3));
    expect(entity.type, 'person');
    expect(entity.name, 'Stravinsky');
    expect(entity.sources, {'daily', 'notes', 'screenshots'});
    expect(entity.days, contains('2026-12-01'));
    expect(entity.surfaces, containsAll(['Stravinsky', 'Стравинский']));
  });

  test('a dismissed page stays away when another spelling comes first', () {
    final all = proposedEntities(
      {
        'articles/tour.typ': mentions('a', [mention('Стравинский')]),
        'daily/2026/12/2026-12-01.typ': mentions('b', [mention('Stravinsky')]),
      },
      indexOf(),
      const [],
    );
    expect(all.single.keys, hasLength(2));
    for (final key in all.single.keys) {
      expect(
        weeklyProposals(all, [
          proposalFeedback(key, accepted: false, at: '2026-12-01T10:00:00Z'),
        ]),
        isEmpty,
      );
    }
  });

  test('does not propose an existing page alias', () {
    const note = NoteRef(
      id: 'composer',
      path: 'notes/composer.typ',
      title: 'Igor Stravinsky',
      aliases: ['Stravinsky'],
      outgoingLinks: [],
    );
    final result = proposedEntities(
      {
        'daily/2026-12-01.typ': mentions('a', [mention('Stravinsky')]),
        'notes/music.typ': mentions('b', [mention('Stravinsky')]),
      },
      indexOf([note]),
      const [],
    );

    expect(result, isEmpty);
  });

  test('requires repeated notes or sources', () {
    final daily = mentions('a', [mention('Ada')]);
    expect(
      proposedEntities({'daily/2026-12-01.typ': daily}, indexOf(), const []),
      isEmpty,
    );
    final result = proposedEntities(
      {
        'daily/2026-12-01.typ': daily,
        'screenshots/one.typ': mentions('b', [mention('Ada')]),
      },
      indexOf(),
      const [],
    );
    expect(result, hasLength(1));
    expect(result.single.sources, {'daily', 'screenshots'});
    expect(result.single.notes, hasLength(2));
  });

  test('chooses the type with the most votes', () {
    final result = proposedEntities(
      {
        'notes/one.typ': mentions('a', [
          mention('Acme', 'organization'),
          mention('Acme', 'project'),
        ]),
        'notes/two.typ': mentions('b', [mention('Acme', 'organization')]),
      },
      indexOf(),
      const [],
    );

    expect(result, hasLength(1));
    expect(result.single.type, 'organization');
    expect(result.single.typeVotes, {'organization': 2, 'project': 1});
  });

  group('first-name aliases in the same note', () {
    const page = NoteRef(
      id: 'orlov',
      path: 'people/orlov.typ',
      title: 'Орлов Степан Ильич',
      aliases: ['orlovstudio', 'Stepan Orlov'],
      outgoingLinks: [],
    );

    Map<String, EnrichMentions> pairedNotes() => {
      'screenshots/a.typ': mentions('a', [
        mention('Stepan'),
        mention('orlovstudio'),
      ]),
      'screenshots/b.typ': mentions('b', [
        mention('Stepan'),
        mention('orlovstudio'),
      ]),
    };

    Map<String, EnrichMentions> firstNameOnlyNotes() => {
      'notes/c.typ': mentions('c', [mention('Stepan')]),
      'notes/d.typ': mentions('d', [mention('Stepan')]),
    };

    test('resolves a first name paired with another alias on each note', () {
      final result = proposedEntities(pairedNotes(), indexOf([page]), const []);

      expect(result.where((entity) => entity.key == 'stepan'), isEmpty);
    });

    test('proposes first name mentions without another page alias', () {
      final result = proposedEntities(
        firstNameOnlyNotes(),
        indexOf([page]),
        const [],
      );

      final entity = result.singleWhere((entity) => entity.key == 'stepan');
      expect(entity.notes, {'notes/c.typ', 'notes/d.typ'});
    });

    test('paired notes do not contribute to the remaining proposal', () {
      final result = proposedEntities(
        {...pairedNotes(), ...firstNameOnlyNotes()},
        indexOf([page]),
        const [],
      );

      final entity = result.singleWhere((entity) => entity.key == 'stepan');
      expect(entity.notes, {'notes/c.typ', 'notes/d.typ'});
    });
  });

  group('load all mention sidecars', () {
    test(
      'loads recursive sidecars, derives note keys, and skips broken JSON',
      () async {
        final root = await Directory.systemTemp.createTemp('mentions-');
        try {
          Future<void> writeSidecar(
            String path,
            String note,
            String surface,
          ) async {
            final file = File('${root.path}/$path');
            await file.parent.create(recursive: true);
            await file.writeAsString(
              jsonEncode({
                'schema': 1,
                'note': note,
                'content_sha': 'sha',
                'mentions': [
                  {'surface': surface, 'type': 'person', 'line': 1},
                ],
              }),
            );
          }

          await writeSidecar(
            '_system/enrich/mentions/daily/2026/12/2026-12-01.json',
            'daily/2026/12/2026-12-01.typ',
            'Ada Lovelace',
          );
          await writeSidecar(
            '_system/enrich/mentions/notes/person.json',
            'notes/person.typ',
            'Grace Hopper',
          );
          final broken = File(
            '${root.path}/_system/enrich/mentions/daily/broken.json',
          );
          await broken.parent.create(recursive: true);
          await broken.writeAsString('{broken');

          final result = await loadAllEnrichMentions(LocalVaultStorage(root));
          expect(result.keys.toSet(), {
            'daily/2026/12/2026-12-01.typ',
            'notes/person.typ',
          });
          expect(
            result['daily/2026/12/2026-12-01.typ']!.mentions.single.surface,
            'Ada Lovelace',
          );
          expect(
            result['notes/person.typ']!.mentions.single.surface,
            'Grace Hopper',
          );
        } finally {
          await root.delete(recursive: true);
        }
      },
    );

    test('returns an empty map when the mentions folder is absent', () async {
      final root = await Directory.systemTemp.createTemp('mentions-empty-');
      try {
        expect(await loadAllEnrichMentions(LocalVaultStorage(root)), isEmpty);
      } finally {
        await root.delete(recursive: true);
      }
    });
  });
}
