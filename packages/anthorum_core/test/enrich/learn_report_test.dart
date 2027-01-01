import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/src/enrich.dart';
import 'package:anthorum_core/src/eval_links.dart';
import 'package:anthorum_core/src/heal_record.dart';
import 'package:anthorum_core/src/learn_report.dart';
import 'package:anthorum_core/src/storage.dart';
import 'package:test/test.dart';

void main() {
  test('a yes to all is counted apart, and the names it moved', () async {
    final root = await Directory.systemTemp.createTemp('learn-report-test-');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    const day = 'daily/2026/01/2026-01-05.typ';
    // The page that the answers do not choose comes first.
    final notes = [
      for (final (id, title, kind, path) in [
        ('day', 'Day', 'daily', day),
        ('costa', 'André Costa', 'person', 'notes/costa.typ'),
        ('silva', 'André Silva', 'person', 'notes/silva.typ'),
        ('alves', 'Jo Alves', 'person', 'notes/alves.typ'),
        ('brito', 'Jo Brito', 'person', 'notes/brito.typ'),
        ('lima', 'Rui Lima', 'person', 'notes/lima.typ'),
      ])
        NoteRef(
          id: id,
          title: title,
          kind: kind,
          path: path,
          outgoingLinks: const [],
        ),
    ];
    await Directory('${root.path}/.tylog').create(recursive: true);
    for (final path in [
      AnthorumVaultPaths.index,
      enrichMentionsPath(day),
      '$enrichFeedbackDir/device.jsonl',
    ]) {
      await File('${root.path}/$path').parent.create(recursive: true);
    }
    await storage.writeBytes(
      AnthorumVaultPaths.index,
      encodeVaultIndexBytes(
        VaultIndex(
          notesByPath: {for (final note in notes) note.path: note},
          backlinksByTarget: const {},
        ),
      ),
    );
    await storage.writeText(
      enrichMentionsPath(day),
      jsonEncode({
        'schema': 1,
        'note': day,
        'content_sha': 'fixture',
        'mentions': [
          for (final (i, name) in ['André', 'Jo'].indexed)
            {'surface': name, 'type': 'person', 'line': i + 1},
        ],
      }),
    );

    Map<String, Object?> row(
      String surface,
      String entity,
      String note,
      String at, {
      bool accepted = true,
      bool? bulk,
    }) => EnrichFeedback(
      surface: surface,
      entity: entity,
      note: note,
      at: at,
      accepted: accepted,
      bulk: bulk,
    ).toJson();
    await storage.writeText(
      '$enrichFeedbackDir/device.jsonl',
      [
        // 30 marked by Accept all, 20 old ones on 20 pages in one minute.
        for (var i = 0; i < 30; i++)
          row('m$i', 'x', 'marked$i', '2026-01-06T09:00:00Z', bulk: true),
        for (var i = 0; i < 20; i++)
          row('o$i', 'x', 'old$i', '2026-01-06T10:00:${10 + i}Z'),
        // 5 single ones; four old pages in a minute are still singles.
        row('André', 'silva', 'a', '2026-01-07T10:00:00Z'),
        row('Jo', 'brito', 'b', '2026-01-07T10:00:10Z'),
        row('Rui Lima', 'lima', 'c', '2026-01-07T10:00:20Z'),
        row('Rui', 'lima', 'd', '2026-01-07T10:00:30Z'),
        row('Rui', 'costa', 'e', '2026-01-07T11:00:00Z', accepted: false),
      ].map(jsonEncode).join('\n'),
    );

    final week = (await learnReport(storage)).single;
    expect((week.accepted, week.acceptedBulk, week.rejected), (4, 50, 1));
    expect(week.acceptRate, 0.8);
    expect(await namesMovedByAnswers(storage), ['André', 'Jo']);
    expect(
      learnReportText([week], ['André', 'Jo']),
      contains('because of answers: 2 (André, Jo)'),
    );
  });

  test('rows written in answeredInBulk are marked', () async {
    expect(answeringInBulk, isFalse);
    await answeredInBulk(() async {
      await Future<void>.delayed(Duration.zero);
      expect(answeringInBulk, isTrue);
    });
    final rows = EnrichFeedback.parseLedger(
      [
        for (final bulk in [true, false, null])
          jsonEncode(
            EnrichFeedback(
              surface: 's',
              entity: 'e',
              accepted: true,
              note: 'n',
              at: '',
              bulk: bulk,
            ).toJson(),
          ),
      ].join('\n'),
    );
    expect(rows.map((row) => row.bulk), [true, false, null]);
  });

  test('weekly counts survive a bad ledger line', () async {
    final root = await Directory.systemTemp.createTemp('learn-report-test-');
    addTearDown(() => root.delete(recursive: true));
    Future<void> ledger(String path, List<Object> rows) async {
      final file = File('${root.path}/$path');
      await file.parent.create(recursive: true);
      await file.writeAsString(
        rows.map((r) => r is String ? r : jsonEncode(r)).join('\n'),
      );
    }

    Map<String, Object?> offer(
      String surface,
      String at, {
      bool accepted = true,
      String? by,
      String? origin,
    }) => EnrichFeedback(
      surface: surface,
      entity: 'person:$surface',
      note: 'note',
      at: at,
      accepted: accepted,
      proposedBy: by,
      origin: origin,
    ).toJson();
    await ledger('$enrichFeedbackDir/device.jsonl', [
      offer('Alice', '2026-01-05T10:10:00Z'),
      offer('Bob', '2026-01-05T10:30:00Z', accepted: false),
      offer('Cara', '2026-01-12T10:05:00Z', origin: 'share'),
      offer('Dora', '2026-01-12T10:00:00Z', by: 'auto', origin: 'device'),
      // Rows that 0.51.0 wrote are no answers.
      for (final kind in ['ignored', 'removed'])
        {...offer('Eve', '2026-01-05T11:00:00Z'), 'decision': kind},
    ]);
    Map<String, Object?> decision(String source, String action) => {
      'at': '2026-01-05T09:00:00Z',
      'device': 'd',
      'item': 'i',
      'source': source,
      'action': action,
    };
    await ledger('_system/decisions/device.jsonl', [
      decision('agent-edit', 'accepted'),
      decision('agent-edit', 'rejected'),
      decision('agent-edit', 'seen'),
      // Not an answer to a suggestion.
      decision('mcp', 'accepted'),
      decision('redirect', 'accepted'),
    ]);
    final repair = HealRecord.proposed(
      detector: 'test',
      tier: 1,
      at: '2026-01-05T12:00:00Z',
      device: 'test',
      subject: 'note',
      edits: [],
    );
    await ledger('$healDir/device.jsonl', [
      for (final status in ['applied', 'accepted', 'rejected', 'reverted'])
        repair.copyWith(status: status).toJson(),
      'bad json',
    ]);
    final report = await learnReport(LocalVaultStorage(root));
    expect(report.map((w) => w.toJson()).toList(), [
      {
        'week': '2026-W02',
        'accepted': 1,
        'accepted_bulk': 0,
        'rejected': 1,
        'automatic': 0,
        'accept_rate': 0.5,
        'repairs_applied': 1,
        'repairs_accepted': 1,
        'repairs_declined': 1,
        'repairs_undone': 1,
        'by_origin': {
          'unknown': {'accepted': 1, 'rejected': 1, 'automatic': 0},
          'agent': {'accepted': 1, 'rejected': 1, 'automatic': 0},
        },
      },
      {
        'week': '2026-W03',
        'accepted': 1,
        'accepted_bulk': 0,
        'rejected': 0,
        'automatic': 1,
        'accept_rate': 1.0,
        'repairs_applied': 0,
        'repairs_accepted': 0,
        'repairs_declined': 0,
        'repairs_undone': 0,
        'by_origin': {
          'share': {'accepted': 1, 'rejected': 0, 'automatic': 0},
          'device': {'accepted': 0, 'rejected': 0, 'automatic': 1},
        },
      },
    ]);
  });
}
