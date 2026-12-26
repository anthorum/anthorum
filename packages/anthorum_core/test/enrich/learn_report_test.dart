import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/src/enrich.dart';
import 'package:anthorum_core/src/heal_record.dart';
import 'package:anthorum_core/src/learn_report.dart';
import 'package:anthorum_core/src/storage.dart';
import 'package:test/test.dart';

void main() {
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
      bool shown = false,
      bool accepted = true,
      String? by,
      String? signal,
      String? origin,
    }) => EnrichFeedback(
      surface: surface,
      entity: 'person:$surface',
      note: 'note',
      at: at,
      shown: shown,
      accepted: accepted,
      proposedBy: by,
      signal: signal,
      origin: origin,
    ).toJson();
    await ledger('$_shown/device.jsonl', [
      offer('Alice', '2026-01-05T10:00:00Z', shown: true),
      offer('Bob', '2026-01-05T10:00:00Z', shown: true),
      offer('Cara', '2026-01-12T10:00:00Z', shown: true),
      'bad json',
    ]);
    await ledger('$enrichFeedbackDir/device.jsonl', [
      offer('Alice', '2026-01-05T10:10:00Z'),
      offer('Bob', '2026-01-05T10:30:00Z', accepted: false),
      offer('Cara', '2026-01-12T10:05:00Z', origin: 'share'),
      offer('Dora', '2026-01-12T10:00:00Z', by: 'auto', origin: 'device'),
      offer('Eve', '2026-01-05T11:00:00Z', signal: enrichIgnored),
      // The same signal from a second device is one signal.
      offer('Eve', '2026-01-06T11:00:00Z', signal: enrichIgnored),
      offer('Alice', '2026-01-13T11:00:00Z', signal: enrichRemoved),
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
        'shown': 2,
        'decided': 2,
        'accepted': 1,
        'rejected': 1,
        'automatic': 0,
        'accept_rate': 0.5,
        'ignored': 1,
        'removed': 0,
        'median_minutes': 20.0,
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
        'shown': 1,
        'decided': 1,
        'accepted': 1,
        'rejected': 0,
        'automatic': 1,
        'accept_rate': 1.0,
        'ignored': 0,
        'removed': 1,
        'median_minutes': 5.0,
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

  test('nearly all yes asks to check a sample again', () async {
    final root = await Directory.systemTemp.createTemp('learn-recheck-test-');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    final now = DateTime.utc(2026, 1, 20);
    Future<LearnRecheck?> check(int yes, int no, {int daysAgo = 3}) async {
      await storage.createDirectory(enrichFeedbackDir);
      await storage.writeText(
        '$enrichFeedbackDir/device.jsonl',
        [
          for (var i = 0; i < yes + no; i++)
            jsonEncode(
              EnrichFeedback(
                surface: 'Name$i',
                entity: 'p$i',
                note: 'note',
                at: now.subtract(Duration(days: daysAgo)).toIso8601String(),
                accepted: i < yes,
              ),
            ),
        ].join('\n'),
      );
      return learnRecheck(storage, now: now);
    }

    expect(await check(18, 2), isNull, reason: 'exactly 90%');
    expect(await check(19, 0), isNull, reason: 'too few answers');
    expect(await check(40, 0, daysAgo: 40), isNull, reason: 'long ago');
    final alarm = (await check(38, 2))!;
    expect((alarm.accepted, alarm.answered), (38, 40));
    expect(alarm.sample, hasLength(recheckSample));
    expect(alarm.sample.every((row) => row.accepted), isTrue);
    final again = (await learnRecheck(storage, now: now))!;
    expect(again.toJson(), alarm.toJson());
    final weeks = await learnReport(storage);
    expect(learnReportText(weeks, recheck: alarm), contains('Check again: 38'));
    expect(learnReportJson(weeks, recheck: alarm)['recheck'], isNotNull);
  });

  test('the second look names links only when there are some', () {
    const row = EnrichFeedback(
      surface: 'Ana', entity: 'ana', note: 'n', at: '', accepted: true);
    expect(const LearnRecheck(20, 20, []).line, isNot(contains('link')));
    expect(const LearnRecheck(20, 20, [row]).line, endsWith('Is this link right?'));
    expect(const LearnRecheck(20, 20, [row, row]).line, endsWith('Are these 2 links right?'));
  });
}

const _shown = enrichShownDir;
