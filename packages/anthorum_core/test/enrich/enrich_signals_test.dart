import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  const day = 'daily/2026/01/2026-01-05.typ';
  final now = DateTime.utc(2026, 1, 20);
  late Directory root;
  late LocalVaultStorage storage;
  NoteRef person(String id, String title) => NoteRef(
    id: id,
    title: title,
    kind: 'person',
    path: 'notes/$id.typ',
    outgoingLinks: const [],
  );
  final index = VaultIndex(
    notesByPath: {
      day: const NoteRef(
        id: 'day',
        title: 'Day',
        kind: 'daily',
        path: day,
        outgoingLinks: [],
      ),
      for (final note in [
        person('alice', 'Alice Example'),
        person('alicia', 'Alicia Sample'),
        person('bob', 'Bob'),
      ])
        note.path: note,
    },
    backlinksByTarget: const {},
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('enrich-signals-');
    storage = LocalVaultStorage(root);
  });
  tearDown(() => root.delete(recursive: true));

  Future<void> note(String text) async {
    await storage.createDirectory('daily/2026/01');
    await storage.writeText(day, text);
  }

  Future<void> ledger(
    String dir,
    List<EnrichFeedback> rows, [
    String device = 'mac',
  ]) async {
    await storage.createDirectory(dir);
    await storage.writeText(
      '$dir/$device.jsonl',
      rows.map((row) => '${jsonEncode(row)}\n').join(),
    );
  }

  EnrichFeedback row(
    String surface,
    String entity,
    String at, {
    bool accepted = true,
    bool shown = false,
    bool onScreen = true,
    bool linked = true,
    String? by,
  }) => EnrichFeedback(
    surface: surface,
    entity: entity,
    accepted: !shown && accepted,
    shown: shown,
    onScreen: shown && onScreen,
    linked: !shown && accepted && linked,
    note: day,
    at: at,
    proposedBy: by,
    origin: deviceOrigin,
  );

  Future<List<(String?, String)>> find([String device = 'mac']) async => [
    for (final s in await findEnrichSignals(
      storage,
      index,
      device: device,
      now: now,
    ))
      (s.signal, s.surface),
  ];

  group('ignored offers', () {
    final seen = row('Alice', 'alice', '2026-01-05T10:00:00Z', shown: true);
    final answer = row('Zed', 'bob', '2026-01-08T10:00:00Z', accepted: false);

    test('count after a week, once, and are no reject', () async {
      await note('- Met Alice\n');
      await ledger(enrichShownDir, [seen]);
      await ledger(enrichFeedbackDir, [answer]);
      final signals = await findEnrichSignals(
        storage,
        index,
        device: 'mac',
        now: now,
      );
      expect(signals.single.signal, enrichIgnored);
      expect(signals.single.origin, deviceOrigin);
      await ledger(enrichFeedbackDir, [answer, ...signals]);
      expect(await find(), isEmpty);
      expect((await loadEnrichFeedback(storage)).single.surface, 'Zed');
      expect((await loadEnrichSignals(storage)).single.surface, 'Alice');
    });

    test('do not count when nobody was there to answer', () async {
      await note('- Met Alice\n');
      await ledger(enrichShownDir, [seen]);
      expect(await find(), isEmpty);
      // The app linking something by itself is not the user being there.
      await ledger(enrichFeedbackDir, [
        row('Bob', 'bob', '2026-01-08T10:00:00Z', linked: false, by: 'auto'),
      ]);
      expect(await find(), isEmpty);
    });

    test('do not count when never on the screen, new, or settled', () async {
      await note('- Met Alice\n');
      await ledger(enrichFeedbackDir, [
        row('Zed', 'bob', '2026-01-19T10:00:00Z', accepted: false),
      ]);
      await ledger(enrichShownDir, [
        row(
          'Alice',
          'alice',
          '2026-01-05T10:00:00Z',
          shown: true,
          onScreen: false,
        ),
      ]);
      expect(await find(), isEmpty);
      await ledger(enrichShownDir, [
        row('Alice', 'alice', '2026-01-15T10:00:00Z', shown: true),
      ]);
      expect(await find(), isEmpty);
      await ledger(enrichShownDir, [seen]);
      expect(await find(), hasLength(1));
      // Another device's ledger is that device's to read.
      expect(await find('phone'), isEmpty);
      await note('- Met #anthorum.ref-note("alice")[Alice]\n');
      expect(await find(), isEmpty);
      await note('- Met Alice\n');
      // Answered on the phone, with another page.
      await ledger(enrichFeedbackDir, [
        row('Alice', 'alicia', '2026-01-06T10:00:00Z', linked: false),
      ], 'phone');
      expect(await find(), isEmpty);
    });
  });

  group('removed links', () {
    final accept = row('Alice', 'alice', '2026-01-05T10:00:00Z', by: 'llm');

    test('count when the words stay and the link is gone', () async {
      await ledger(enrichFeedbackDir, [accept]);
      await note('- Met #anthorum.ref-note("alice")[Alice]\n');
      expect(await find(), isEmpty);
      await note('- Met Alice\n');
      expect(await find(), [(enrichRemoved, 'Alice')]);
      final signals = await findEnrichSignals(
        storage,
        index,
        device: 'mac',
        now: now,
      );
      await ledger(enrichFeedbackDir, [accept, ...signals]);
      expect(await find(), isEmpty);
    });

    test('do not count without proof of a link that was there', () async {
      await note('- Met Alice\n');
      await ledger(enrichFeedbackDir, [
        row('Alice', 'alice', '2026-01-05T10:00:00Z', linked: false),
      ]);
      expect(await find(), isEmpty);
      // The line was rewritten, or the page the link named is gone.
      await ledger(enrichFeedbackDir, [accept]);
      await note('- Met nobody\n');
      expect(await find(), isEmpty);
      await note('- Met Carol\n');
      await ledger(enrichFeedbackDir, [
        row('Carol', 'carol', '2026-01-05T10:00:00Z'),
      ]);
      expect(await find(), isEmpty);
      // "Not this" already said it.
      await note('- Met Alice\n');
      await ledger(enrichFeedbackDir, [
        accept,
        row(
          'Alice',
          'alice',
          '2026-01-06T10:00:00Z',
          accepted: false,
          by: 'user',
        ),
      ]);
      expect(await find(), isEmpty);
    });
  });

  group('memory', () {
    EnrichDecision decide(List<EnrichFeedback> rows, String surface) =>
        resolveMentions(
          EnrichMentions(
            note: day,
            contentSha: '',
            mentions: [
              EnrichMention(surface: surface, type: 'person', line: 1),
            ],
          ),
          index.notesByPath[day]!,
          EnrichMemory.build(index, rows),
        ).single;
    EnrichFeedback signal(String surface, String entity, String kind, int at) =>
        EnrichFeedback(
          surface: surface,
          entity: entity,
          accepted: false,
          signal: kind,
          note: day,
          at: '2026-01-${'$at'.padLeft(2, '0')}',
        );

    test('a removed link is asked about, never made again by itself', () {
      expect(decide(const [], 'Bob').status, EnrichStatus.linked);
      final removed = signal('Bob', 'bob', enrichRemoved, 5);
      final asked = decide([removed], 'Bob');
      expect(asked.status, EnrichStatus.review);
      expect(asked.target!.id, 'bob');
      final again = row('Bob', 'bob', '2026-01-06');
      expect(decide([removed, again], 'Bob').status, EnrichStatus.linked);
      // By time, whichever device's file is read first.
      expect(decide([again, removed], 'Bob').status, EnrichStatus.linked);
    });

    test('ignored offers move down and never cause a link', () {
      final before = decide(const [], 'Alic').candidates;
      expect(
        before.map((c) => c.note.id),
        unorderedEquals(['alice', 'alicia']),
      );
      final first = before.first.note.id;
      final after = decide([
        for (var i = 1; i < 9; i++) signal('Alic', first, enrichIgnored, i),
      ], 'Alic');
      expect(after.candidates.last.note.id, first);
      expect(after.status, EnrichStatus.review);
    });
  });
}
