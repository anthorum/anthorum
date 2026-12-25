// Measures whether a correction reaches a reader (SL.9). See
// docs/research/2026-12-25-corrections-measure.md.
//
//   dart run tool/measure_corrections.dart            made-up vault, two devices
//   dart run tool/measure_corrections.dart <vault>    totals from its logs
//
// The made-up run asks the same `recall` agents use, on the device where the
// person corrects and on a second one that got the files. "Checks off" is the
// same recall over decisions without a fingerprint, so both answers have the
// same layout. It measures what an agent is given, not what a model says.
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';

import '../bin/mcp.dart' show callMcpTool;

const _corrections = 30, _deletions = 10, _elsewhere = 30, _untouched = 30;
const _all = _corrections + _deletions + _elsewhere + _untouched;

Future<void> main(List<String> args) async {
  if (args.isNotEmpty) return _logs(LocalVaultStorage(Directory(args.single)));
  stdout.writeln(
    '$_corrections paragraphs corrected, $_deletions notes deleted, '
    '$_elsewhere notes edited elsewhere, $_untouched left alone',
  );
  stdout.writeln(
    'checks  device  stale given  held without need  leftovers  ms to answer',
  );
  for (final checks in [true, false]) {
    final temp = await Directory.systemTemp.createTemp('measure-corrections');
    try {
      final first = Directory('${temp.path}/first');
      final second = Directory('${temp.path}/second');
      await _seed(first, checks: checks);
      await _copy(first, second);
      await _correct(first);
      await _copy(first, second);
      for (final (name, root) in [('first ', first), ('second', second)]) {
        final timer = Stopwatch()..start();
        final given = await _given(root);
        final ms = timer.elapsedMilliseconds;
        bool wrong(int i) => i < _corrections + _deletions;
        final stale = given.where(wrong).length;
        final kept = given.where((i) => !wrong(i)).length;
        final left = (await correctionLeftovers(
          LocalVaultStorage(root),
        )).where((l) => l.kind == 'use').length;
        stdout.writeln(
          '${checks ? 'on ' : 'off'}     $name  '
          '${'$stale of ${_corrections + _deletions}'.padRight(12)} '
          '${'${_elsewhere + _untouched - kept} of ${_elsewhere + _untouched}'.padRight(18)} '
          '${'$left'.padRight(10)} $ms',
        );
      }
    } finally {
      await temp.delete(recursive: true);
    }
  }
}

String _page(int i, String value) =>
    '#show: tylog.note.with(id: "n$i", title: "Room $i", kind: "note")\n\n'
    'The lamp in room $i has the number $value today.\n\nThe floor is dry.\n';

Future<void> _seed(Directory root, {required bool checks}) async {
  final storage = LocalVaultStorage(root);
  for (final dir in ['.anthorum', 'notes', factRecordsFolder]) {
    await storage.createDirectory(dir);
  }
  await storage.writeText('.anthorum/settings.json', '{"version":5}');
  for (var i = 0; i < _all; i++) {
    final source = _page(i, '1000');
    await storage.writeText('notes/n$i.typ', source);
    await writeEnrichRecord(storage, 'notes/n$i.typ', {
      'items': [notePassages(source).first],
    });
    final sha = passageSha(notePassages(source).first);
    await storage.writeText(
      '$factRecordsFolder/fact-$i.typ',
      '#show: tylog.note.with(id: "fact-$i", title: "f", kind: "fact", '
          'properties: ("statement": "Lamp $i is number 1000", '
          '"cites": ("note:n$i",), '
          '"cite_shas": ("${checks ? sha : ''}",),))\n',
    );
  }
  for (final fact in await readFactRecords(storage)) {
    await recordFactDecision(storage, fact, 'accepted');
  }
}

Future<void> _correct(Directory root) async {
  final storage = LocalVaultStorage(root);
  for (var i = 0; i < _corrections + _deletions + _elsewhere; i++) {
    final path = 'notes/n$i.typ';
    if (i < _corrections) {
      await storage.writeText(path, _page(i, '2000'));
    } else if (i < _corrections + _deletions) {
      final source = await storage.readText(path);
      await storage.delete(path);
      await recordDeletion(storage, path: path, source: source, device: 'a');
    } else {
      await storage.writeText(
        path,
        _page(i, '1000').replaceAll('dry', 'wet, so take care'),
      );
    }
  }
}

/// The second device's files, as a sync leaves them.
Future<void> _copy(Directory from, Directory to) async {
  if (await to.exists()) await to.delete(recursive: true);
  await for (final entry in from.list(recursive: true)) {
    if (entry is! File) continue;
    final file = File('${to.path}${entry.path.substring(from.path.length)}');
    await file.parent.create(recursive: true);
    await entry.copy(file.path);
  }
}

/// Numbers of the decisions an agent is given.
Future<Set<int>> _given(Directory root) async {
  final result =
      await callMcpTool(root, {
            'name': 'recall',
            'arguments': {'query': 'lamp', 'budget': 40000},
          })
          as Map;
  final text = (result['content'] as List).single['text'] as String;
  if (text.contains('(budget reached)')) throw StateError('answer cut off');
  return {
    for (final m in RegExp(r'Lamp (\d+) is number 1000').allMatches(text))
      int.parse(m[1]!),
  };
}

/// Totals from a vault's own logs: numbers only, no ids and no text.
Future<void> _logs(VaultStorage storage) async {
  final receipts = await readDeletionReceipts(storage);
  final minutes = <double>[];
  if (await storage.exists(correctionsDir)) {
    for (final file in await storage.list(path: correctionsDir)) {
      if (!file.path.endsWith('.jsonl')) continue;
      for (final line in const LineSplitter().convert(
        await storage.readText(file.path),
      )) {
        final Object? row;
        try {
          row = jsonDecode(line);
        } catch (_) {
          continue;
        }
        if (row case {
          'at': final String at,
          'seen': final String seen,
        } when seen.startsWith('deleted:')) {
          final from = DateTime.tryParse(seen.split('@').last);
          final to = DateTime.tryParse(at);
          if (from != null && to != null) {
            minutes.add(to.difference(from).inSeconds / 60);
          }
        }
      }
    }
  }
  minutes.sort();
  final decisions = await readFactDecisions(storage);
  final facts = await readFactRecords(storage);
  // A second acceptance of the same decision is "Still holds".
  final again = [
    for (final fact in facts)
      decisions
              .where((d) => d.fact == fact.id && d.decision == 'accepted')
              .length -
          1,
  ].where((n) => n > 0).fold(0, (a, b) => a + b);
  final left = await correctionLeftovers(storage);
  stdout.writeln('deletions with a receipt: ${receipts.length}');
  stdout.writeln(
    'minutes until another device met a deletion: ${minutes.isEmpty ? 'none yet' : 'median ${minutes[minutes.length ~/ 2].toStringAsFixed(1)}, longest ${minutes.last.toStringAsFixed(1)} (${minutes.length})'}',
  );
  stdout.writeln(
    'held back now: ${(await waitingFacts(storage)).where((w) => w.now.isNotEmpty).length}',
  );
  stdout.writeln('said to still hold: $again');
  stdout.writeln(
    'leftovers in use: ${left.where((l) => l.kind == 'use').length}, '
    'as history: ${left.where((l) => l.kind == 'history').length}',
  );
}
