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
    }) => EnrichFeedback(
      surface: surface,
      entity: 'person:$surface',
      note: 'note',
      at: at,
      shown: shown,
      accepted: accepted,
      proposedBy: by,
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
      offer('Cara', '2026-01-12T10:05:00Z'),
      offer('Dora', '2026-01-12T10:00:00Z', by: 'auto'),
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
        'median_minutes': 20.0,
        'repairs_applied': 1,
        'repairs_accepted': 1,
        'repairs_declined': 1,
        'repairs_undone': 1,
      },
      {
        'week': '2026-W03',
        'shown': 1,
        'decided': 1,
        'accepted': 1,
        'rejected': 0,
        'automatic': 1,
        'median_minutes': 5.0,
        'repairs_applied': 0,
        'repairs_accepted': 0,
        'repairs_declined': 0,
        'repairs_undone': 0,
      },
    ]);
  });
}

const _shown = enrichShownDir;
