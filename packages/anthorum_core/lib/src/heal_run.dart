import 'dart:convert';
import 'dart:io';

import 'heal_actions.dart';
import 'heal_apply.dart';
import 'heal_record.dart';
import 'storage.dart';
import 'scanner.dart' show withAnthorumImport;

const healerPath = '_system/heal/healer.json';

/// The healer's latest run, also one that fixed nothing or was refused: the
/// ledger only gets a line when something is repaired.
const healLastRunPath = '_system/heal/last-run.json';

/// Replaces [healLastRunPath]. A refused run is recorded, but `completed_at`
/// stays at the last run that did check the vault.
Future<void> writeHealRun(
  VaultStorage storage, {
  required String host,
  required DateTime now,
  int found = 0,
  int applied = 0,
  int undone = 0,
  String? refused,
}) async {
  final at = now.toUtc().toIso8601String();
  final completed = refused == null
      ? at
      : (await _readJson(storage, healLastRunPath))?['completed_at'];
  await storage.createDirectory('_system/heal');
  await storage.writeText(
    healLastRunPath,
    jsonEncode({
      'at': at,
      'host': host,
      'found': found,
      'applied': applied,
      'undone': undone,
      'refused': refused,
      'completed_at': completed,
    }),
  );
}

Future<Map<Object?, Object?>?> _readJson(
  VaultStorage storage,
  String path,
) async {
  try {
    if (!await storage.exists(path)) return null;
    final json = jsonDecode(await storage.readText(path));
    return json is Map ? json : null;
  } on FormatException {
    return null;
  }
}

/// `Last repair run: <when>, <result>`, followed by the healer's name when it
/// has not completed a run for two days. Null when there is no run and no
/// healer to name.
Future<String?> healRunLine(VaultStorage storage, {DateTime? now}) async {
  final run = await _readJson(storage, healLastRunPath);
  final claim = await _readJson(storage, healerPath);
  DateTime? time(Object? value) =>
      value is String ? DateTime.tryParse(value)?.toLocal() : null;
  String stamp(DateTime t) => t.toString().substring(0, 16);
  final host = claim?['host'];
  final at = time(run?['at']);
  final completed = time(run?['completed_at']);
  // A healer that never completed a run counts from when it was claimed.
  final since = completed ?? time(claim?['claimed_at']);
  final overdue =
      host is String &&
      since != null &&
      (now ?? DateTime.now()).difference(since) > const Duration(days: 2);
  if (at == null && !overdue) return null;
  final refused = run?['refused'];
  final result = refused != null
      ? 'refused: $refused (last completed run: ${completed == null ? 'none' : stamp(completed)})'
      : 'found ${run?['found']}, fixed ${run?['applied']}, undone ${run?['undone']}';
  return [
    at == null
        ? 'Last repair run: none recorded'
        : 'Last repair run: ${stamp(at)}, $result',
    if (overdue) 'Healer $host has not run for two days',
  ].join('. ');
}

/// This machine's name for the healer check.
///
/// On macOS `Platform.localHostname` follows the network: a claim made as
/// "Berlogas-MacBook-Pro.local" was refused the next morning as
/// "Berlogas-MBP" (W59.29). The Bonjour name set in Sharing does not move.
String healHost() => _healHost;

final String _healHost = () {
  if (Platform.isMacOS) {
    try {
      final result = Process.runSync('/usr/sbin/scutil', [
        '--get',
        'LocalHostName',
      ]);
      final name = '${result.stdout}'.trim();
      if (result.exitCode == 0 && name.isNotEmpty) return '$name.local';
    } on ProcessException {
      // Fall through to the network name.
    }
  }
  return Platform.localHostname;
}();

/// Writes `{"host": host, "claimed_at": now ISO}` to [healerPath] (creating `_system/heal/`).
Future<void> claimHealer(
  VaultStorage storage, {
  required String host,
  required DateTime now,
}) async {
  await storage.createDirectory('_system/heal');
  await storage.writeText(
    healerPath,
    jsonEncode({'host': host, 'claimed_at': now.toIso8601String()}),
  );
}

/// The claimed host, or null when the file is missing or malformed.
Future<String?> readHealer(VaultStorage storage) async {
  if (!await storage.exists(healerPath)) return null;
  try {
    final claim = jsonDecode(await storage.readText(healerPath));
    return claim is Map && claim['host'] is String
        ? claim['host'] as String
        : null;
  } on FormatException {
    return null;
  }
}

/// True when a process named TyLog runs (`pgrep -x 'Anthorum|TyLog'`); `ANTHORUM_HEAL_SKIP_APP_CHECK=1` in [environment] makes it false.
bool anthorumAppRunning({Map<String, String>? environment}) {
  if ((environment ?? Platform.environment)['ANTHORUM_HEAL_SKIP_APP_CHECK'] ==
      '1') {
    return false;
  }
  try {
    return (Process.runSync('pgrep', ['-x', 'Anthorum|TyLog']).stdout as String)
        .isNotEmpty;
  } on ProcessException {
    return false;
  }
}

/// Why `--apply` must not run, or null: `no healer host claimed`, `this host is not the healer host`, `Anthorum is running`
/// (checked in that order).
Future<String?> healApplyBlocker(
  VaultStorage storage, {
  required String host,
  required bool Function() appRunning,
}) async {
  final claimed = await readHealer(storage);
  if (claimed == null) return 'no healer host claimed';
  if (claimed != host) return 'this host is not the healer host';
  if (appRunning()) return 'Anthorum is running';
  return null;
}

class HealRunResult {
  const HealRunResult({
    required this.applied,
    required this.revertedFiles,
    required this.revertedRun,
    this.undone = 0,
    required this.brokenBefore,
    required this.brokenAfter,
  });
  final Map<String, int> applied; // detector -> records kept
  final int
  revertedFiles; // files put back because they compiled before and not after
  final bool revertedRun; // the broken-link count rose, everything was put back
  final int brokenBefore, brokenAfter;
  final int undone; // records applied and then put back
}

/// Applies the tier-1 [records] (others are skipped). Per file, highest edit first: compile check before,
/// copy the original bytes to `[backupDir]/<path>`, apply every record (ledger line first), compile check
/// after; then [reindex] (returns the broken-link count); a rise over [brokenBefore] undoes everything.
Future<HealRunResult> runHealApply({
  required VaultStorage storage,
  required List<HealRecord> records,
  required String device,
  required Directory backupDir,
  required Future<bool> Function(String path) compiles,
  required Future<int> Function() reindex,
  required int brokenBefore,
  DateTime? now,
}) async {
  for (final record in records) {
    for (final edit in record.edits) {
      validateVaultPath(edit.path);
      if (isHealProtectedPath(edit.path) ||
          edit.path != record.edits.first.path) {
        throw ArgumentError('Protected or mixed edit paths');
      }
    }
  }

  final files = <String, List<HealRecord>>{};
  for (final record in records) {
    if (record.tier == 1 && record.edits.isNotEmpty) {
      files.putIfAbsent(record.edits.first.path, () => []).add(record);
    }
  }
  final time = now ?? DateTime.now();
  final kept = <HealRecord>[];
  var revertedFiles = 0;
  var undone = 0;
  Future<String?> read(String path) async =>
      await storage.exists(path) ? storage.readText(path) : null;
  Future<bool> write(String path, String Function(String) transform) async {
    final current = await read(path) ?? '';
    final next = withAnthorumImport(path, transform(current));
    if (next != current) await storage.writeText(path, next);
    return true;
  }

  Future<void> append(List<HealRecord> rows) =>
      appendHealRecords(storage, device, rows);
  Future<void> undo(HealRecord record) async {
    await undoHealRecord(
      record,
      read: read,
      write: write,
      append: append,
      device: device,
      now: time,
    );
  }

  for (final entry in files.entries) {
    final path = entry.key;
    final before = await compiles(path);
    final backup = File('${backupDir.path}/$path');
    final bytes = await storage.readBytes(path);
    await backup.parent.create(recursive: true);
    await backup.writeAsBytes(bytes);
    final applied = <HealRecord>[];
    entry.value.sort(
      (a, b) => b.edits.first.start.compareTo(a.edits.first.start),
    );
    for (final record in entry.value) {
      HealRecord? appliedRow;
      final outcome = await applyHealRecord(
        record,
        read: read,
        write: write,
        append: (rows) async {
          await append(rows);
          for (final row in rows) {
            if (row.status == 'applied') appliedRow = row;
          }
        },
        status: 'applied',
        device: device,
        now: time,
      );
      if (outcome == HealOutcome.done) applied.add(appliedRow!);
    }
    if (before && !await compiles(path)) {
      for (final record in applied.reversed) {
        await undo(record);
      }
      undone += applied.length;
      revertedFiles++;
    } else {
      kept.addAll(applied);
    }
  }
  var brokenAfter = await reindex();
  final revertedRun = brokenAfter > brokenBefore;
  if (revertedRun) {
    for (final record in kept.reversed) {
      await undo(record);
    }
    undone += kept.length;
    kept.clear();
    brokenAfter = await reindex();
  }
  final counts = <String, int>{};
  for (final record in kept) {
    counts.update(record.detector, (count) => count + 1, ifAbsent: () => 1);
  }
  return HealRunResult(
    applied: counts,
    revertedFiles: revertedFiles,
    revertedRun: revertedRun,
    undone: undone,
    brokenBefore: brokenBefore,
    brokenAfter: brokenAfter,
  );
}

/// `typst compile --root <root> <root>/<path> <temp pdf>` exits 0. The vault needs `_system/tylog.typ`.
Future<bool> typstCompiles(
  Directory root,
  String path, {
  String executable = 'typst',
}) async {
  final temp = await Directory.systemTemp.createTemp('anthorum-heal-');
  try {
    final result = await Process.run(executable, [
      'compile',
      '--root',
      root.absolute.path,
      '${root.absolute.path}/$path',
      '${temp.path}/out.pdf',
    ]);
    return result.exitCode == 0;
  } on ProcessException {
    return false;
  } finally {
    await temp.delete(recursive: true);
  }
}
