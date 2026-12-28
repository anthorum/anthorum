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
