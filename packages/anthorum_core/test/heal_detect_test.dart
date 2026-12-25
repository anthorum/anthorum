import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/src/attention.dart';
import 'package:anthorum_core/src/heal_apply.dart';
import 'package:anthorum_core/src/heal_detect.dart';
import 'package:anthorum_core/src/heal_record.dart';
import 'package:anthorum_core/src/models.dart';
import 'package:anthorum_core/src/storage.dart';

import 'heal_test_support.dart';

void main() {
  final notes = [
    healNote('abc', 'notes/Rome Trip.typ', 'Paris', aliases: ['Bln']),
    healNote('l1', 'notes/Lyon1.typ', 'Lyon'),
    healNote('l2', 'notes/Lyon2.typ', 'Lyon'),
  ];

  test('healGroup follows the conservative classifier ladder', () {
    expect(healGroup('', notes), 'empty');
    expect(healGroup('#Setup', notes), 'anchor');
    expect(healGroup('Guide#Intro', notes), 'anchor');
    expect(healGroup('pages/Trip.md', notes), 'md_path');
    expect(healGroup('NOTES.MD', notes), 'md_path');
    expect(healGroup('2023-01-12', notes), 'date');
    expect(healGroup('abc-2', notes), 'suffix_id');
    expect(healGroup('xyz-2', notes), 'plain_name');
    expect(healGroup('paris', notes), 'case_only');
    expect(healGroup('bln', notes), 'case_only');
    expect(healGroup('rome trip', notes), 'case_only');
    expect(healGroup('LYON', notes), 'plain_name');
    expect(healGroup('a/b', notes), 'namespace');
    expect(healGroup('md-3f9a', notes), 'dead_id');
    expect(healGroup('obs-12ab', notes), 'dead_id');
    expect(healGroup('lsq-0', notes), 'dead_id');
    expect(healGroup('md-xyz', notes), 'plain_name');
    expect(healGroup('md-3f9a/x', notes), 'namespace');
    expect(healGroup('Some Page', notes), 'plain_name');
    expect(
      healGroup('2023-01-12', [
        ...notes,
        healNote('2023-01-12', 'daily/2023.typ', 'Day'),
      ]),
      'case_only',
    );
  });

  test(
    'healContextFor parses only supported problem rows and deduplicates',
    () {
      final input = VaultIndex(
        notesByPath: {'notes/a.typ': healNote('a', 'notes/a.typ', 'A')},
        backlinksByTarget: const {},
        problems: [
          const PkmsProblem(
            code: 'broken-link',
            severity: PkmsSeverity.warning,
            subject: 'notes/a.typ',
            message: 'unresolved link: Foo',
          ),
          const PkmsProblem(
            code: 'ambiguous-link',
            severity: PkmsSeverity.warning,
            subject: 'notes/a.typ',
            message: 'ambiguous link: Bar',
          ),
          const PkmsProblem(
            code: 'broken-link',
            severity: PkmsSeverity.warning,
            subject: 'notes/a.typ',
            message: 'unresolved link: ',
          ),
          const PkmsProblem(
            code: 'broken-link',
            severity: PkmsSeverity.warning,
            subject: 'notes/a.typ',
            message: 'unresolved link: a: b',
          ),
          const PkmsProblem(
            code: 'other',
            severity: PkmsSeverity.warning,
            subject: 'notes/a.typ',
            message: 'unresolved link: Ignored',
          ),
          const PkmsProblem(
            code: 'broken-link',
            severity: PkmsSeverity.warning,
            subject: 'notes/a.typ',
            message: 'not this shape',
          ),
          const PkmsProblem(
            code: 'broken-link',
            severity: PkmsSeverity.warning,
            subject: 'notes/a.typ',
            message: 'unresolved link: Foo',
          ),
          const PkmsProblem(
            code: 'broken-link',
            severity: PkmsSeverity.warning,
            subject: 'projects/thesis/x.typ',
            message: 'unresolved link: Thesis',
          ),
        ],
      );
      final ctx = healContextFor(
        input,
        (_) async => '',
        ledger: HealLedger(const []),
      );
      expect(
        ctx.problems.map((p) => (p.path, p.target, p.ambiguous)).toList(),
        [
          ('notes/a.typ', 'Foo', false),
          ('notes/a.typ', 'Bar', true),
          ('notes/a.typ', '', false),
          ('notes/a.typ', 'a: b', false),
        ],
      );
      expect(ctx.notes.map((n) => n.id), ['a']);
    },
  );

  test('degraded indexes are refused at the stated limits', () {
    VaultIndex make(int count, {bool held = false}) => VaultIndex(
      notesByPath: const {},
      backlinksByTarget: const {},
      problems: [
        for (var i = 0; i < count; i++)
          PkmsProblem(
            code: 'metadata-fallback',
            severity: PkmsSeverity.warning,
            subject: 'private/path/$i',
            message: 'x',
          ),
        if (held)
          const PkmsProblem(
            code: 'index-publish-held',
            severity: PkmsSeverity.error,
            subject: 'secret',
            message: 'x',
          ),
      ],
    );
    expect(
      () => healContextFor(make(101), (_) async => ''),
      throwsA(
        isA<HealRefused>().having(
          (e) => e.reason,
          'reason',
          '101 metadata-fallback problems',
        ),
      ),
    );
    expect(() => healContextFor(make(100), (_) async => ''), returnsNormally);
    expect(
      () => healContextFor(make(0, held: true), (_) async => ''),
      throwsA(
        isA<HealRefused>().having(
          (e) => e.reason,
          'reason',
          'index publish held',
        ),
      ),
    );
  });

  test(
    'redirectMap selects latest accepted redirect, with later row winning a tie',
    () {
      Decision row(
        String item,
        String source,
        String action,
        String at,
        String? target,
      ) => Decision(
        item: item,
        source: source,
        action: action,
        at: at,
        device: 'd',
        target: target,
      );
      expect(
        redirectMap([
          row('old', 'redirect', 'accepted', '2026-01-01', 'first'),
          row('old', 'redirect', 'accepted', '2026-01-02', 'latest'),
          row('old', 'redirect', 'accepted', '2026-01-02', 'tie-later'),
          row('gone', 'redirect', 'accepted', '2026-01-01', null),
          row('ignored', 'redirect', 'rejected', '2026-01-03', 'no'),
          row('ignored2', 'other', 'accepted', '2026-01-03', 'no'),
        ]),
        {'old': 'tie-later', 'gone': ''},
      );
    },
  );

  test('loadRedirects reads decision rows but not enrich feedback', () async {
    final dir = await Directory.systemTemp.createTemp('heal-redirect-');
    try {
      final storage = LocalVaultStorage(dir);
      await appendDecisions(storage, 'dev', [
        Decision(
          at: '2026-01-01',
          device: 'd',
          item: 'old',
          source: 'redirect',
          action: 'accepted',
          target: 'new',
        ),
      ]);
      await storage.appendBytes('_system/enrich/feedback.jsonl', [
        123,
        125,
        10,
      ]);
      expect(await loadRedirects(storage), {'old': 'new'});
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test(
    'empty-target makes records for each distinct call shape with exact spans',
    () async {
      const source =
          'See #tylog.ref-note("")[kept label] and #tylog.ref-note("")[] end. #tylog.ref-note("")[kept label]';
      final context = healCtx(
        notes: [healNote('a', 'notes/a.typ', 'A')],
        files: {'notes/a.typ': source},
        broken: [('notes/a.typ', '')],
      );
      final records = await run(detectEmptyTarget, context);
      expect(records, hasLength(2));
      final label = records.firstWhere(
        (r) => r.edits.first.before.endsWith('[kept label]'),
      );
      expect(label.detector, 'empty-target');
      expect(label.tier, 1);
      expect(label.status, 'proposed');
      expect(label.subject, 'notes/a.typ');
      expect(label.edits.map((e) => (e.before, e.after, e.start)).toList(), [
        (
          '#tylog.ref-note("")[kept label]',
          'kept label',
          source.indexOf('#tylog.ref-note("")[kept label]'),
        ),
        (
          '#tylog.ref-note("")[kept label]',
          'kept label',
          source.lastIndexOf('#tylog.ref-note("")[kept label]'),
        ),
      ]);
      final empty = records.firstWhere(
        (r) => r.edits.first.before.endsWith('[]'),
      );
      expect(empty.edits.single.before, '#tylog.ref-note("")[]');
      expect(empty.edits.single.after, '');
      expect(empty.edits.single.start, source.indexOf('#tylog.ref-note("")[]'));
      expect(label.shaBefore, {'notes/a.typ': healSha(source)});
      expect(label.evidence, {
        'problem': 'broken-link',
        'target': '',
        'by': 'heal/1',
      });
      expect(label.at, context.now.toIso8601String());
      expect(label.device, 'devA');
    },
  );

  test(
    'empty-target skips unmatched calls, extra arguments, and thesis paths before reading',
    () async {
      var reads = 0;
      Future<String> read(String path) async {
        reads++;
        return path == 'notes/a.typ'
            ? '#tylog.ref-note("x")[x]'
            : '#tylog.ref-note("", heading: "H")[x]';
      }

      final context = healContextFor(
        VaultIndex(
          notesByPath: const {},
          backlinksByTarget: const {},
          problems: [
            const PkmsProblem(
              code: 'broken-link',
              severity: PkmsSeverity.warning,
              subject: 'notes/a.typ',
              message: 'unresolved link: ',
            ),
            const PkmsProblem(
              code: 'broken-link',
              severity: PkmsSeverity.warning,
              subject: 'notes/b.typ',
              message: 'unresolved link: ',
            ),
            const PkmsProblem(
              code: 'broken-link',
              severity: PkmsSeverity.warning,
              subject: 'projects/thesis/t.typ',
              message: 'unresolved link: ',
            ),
          ],
        ),
        read,
        ledger: HealLedger(const []),
      );
      expect(await run(detectEmptyTarget, context), isEmpty);
      expect(reads, 2);
    },
  );

  test(
    'detectHeal filters, blocks ledger records, orders and caches reads',
    () async {
      const source = '#tylog.ref-note("")[Label]';
      final index = VaultIndex(
        notesByPath: const {},
        backlinksByTarget: const {},
        problems: [
          const PkmsProblem(
            code: 'broken-link',
            severity: PkmsSeverity.warning,
            subject: 'notes/b.typ',
            message: 'unresolved link: ',
          ),
          const PkmsProblem(
            code: 'broken-link',
            severity: PkmsSeverity.warning,
            subject: 'notes/a.typ',
            message: 'unresolved link: ',
          ),
          const PkmsProblem(
            code: 'broken-link',
            severity: PkmsSeverity.warning,
            subject: 'notes/a.typ',
            message: 'unresolved link: ',
          ),
        ],
      );
      final files = {'notes/a.typ': source, 'notes/b.typ': source};
      final counts = <String, int>{};
      Future<String> read(String path) async {
        counts[path] = (counts[path] ?? 0) + 1;
        return files[path]!;
      }

      final ledger = HealLedger(const []);
      final all = await detectHeal(index, read, ledger, only: {'empty-target'});
      expect(all.map((r) => r.subject), ['notes/a.typ', 'notes/b.typ']);
      expect(
        await detectHeal(index, read, ledger, only: {'journal-date'}),
        isEmpty,
      );
      expect(counts.values.every((n) => n == 1), isTrue);
      final rejected = all.first.copyWith(status: 'rejected');
      expect(
        await detectHeal(
          index,
          read,
          HealLedger([rejected]),
          only: {'empty-target'},
        ),
        hasLength(1),
      );
      expect(
        () => detectHeal(
          VaultIndex(
            notesByPath: const {},
            backlinksByTarget: const {},
            problems: [
              for (var i = 0; i < 101; i++)
                const PkmsProblem(
                  code: 'metadata-fallback',
                  severity: PkmsSeverity.warning,
                  subject: 'p',
                  message: 'x',
                ),
            ],
          ),
          read,
          ledger,
        ),
        throwsA(isA<HealRefused>()),
      );
    },
  );

  test(
    'custom detectors union and deduplicate by first edit in map order',
    () async {
      HealRecord record(String detector, int start) => HealRecord.proposed(
        detector: detector,
        tier: 1,
        at: 'now',
        device: 'd',
        subject: 's',
        edits: [
          HealEdit(
            path: 'notes/a.typ',
            start: start,
            before: 'same',
            after: detector,
          ),
        ],
      );
      Future<List<HealRecord>> first(HealContext _) async => [record('one', 2)];
      Future<List<HealRecord>> second(HealContext _) async => [
        record('two', 2),
        record('two', 9),
      ];
      final ctx = healCtx(notes: [], files: {}, broken: []);
      final detectors = {'one': first, 'two': second};
      final result = await detectHeal(
        ctx.index,
        ctx.read,
        ctx.ledger,
        detectors: detectors,
      );
      expect(result, hasLength(2));
      expect(result.first.detector, 'one');
      expect(result.last.edits.single.start, 9);
      expect(
        await detectHeal(
          ctx.index,
          ctx.read,
          ctx.ledger,
          only: {'two'},
          detectors: detectors,
        ),
        hasLength(2),
      );
    },
  );
}
