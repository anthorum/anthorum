import 'dart:convert';
import 'dart:io';

import 'app_paths.dart' show RunProcess;
import 'heal_actions.dart';
import 'heal_apply.dart';
import 'heal_record.dart';
import 'proposal_origin.dart';
import 'storage.dart';
import 'typst_run.dart';
import 'scanner.dart' show withAnthorumImport;
import 'write_turns.dart';

const healerPath = '_system/heal/healer.json';

/// A phone's own claim, made when nobody chose a healer. A file of its own, so
/// that a phone that has not synced yet can never replace the owner's choice.
const autoHealerPath = '_system/heal/auto-healer.json';

/// The healer's latest run, also one that fixed nothing or was refused: the
/// ledger only gets a line when something is repaired or asked.
const healLastRunPath = '_system/heal/last-run.json';

/// Replaces [healLastRunPath]. A refused run is recorded, but `completed_at`,
/// `completed_by` and the counts stay those of the last run that did check the
/// vault. [by] is `app` or `job` (the command line).
Future<void> writeHealRun(
  VaultStorage storage, {
  required String host,
  required DateTime now,
  int found = 0,
  int applied = 0,
  int undone = 0,
  String? refused,
  String? by,
}) async {
  final at = now.toUtc().toIso8601String();
  final last = refused == null
      ? null
      : await _readJson(storage, healLastRunPath);
  // A refusal written before `by` has zeros, not the counts of a run.
  final counted =
      last != null && (last['refused'] == null || last.containsKey('by'));
  Object? completedBy = by;
  if (refused != null) {
    completedBy = null;
    if (last != null) {
      // The first refusal after a finished run finds its name in `by`.
      completedBy = last['refused'] == null ? last['by'] : last['completed_by'];
    }
  }
  await storage.createDirectory('_system/heal');
  await storage.writeText(
    healLastRunPath,
    jsonEncode({
      'at': at,
      'host': host,
      'by': by,
      'found': refused == null ? found : (counted ? last['found'] : null),
      'applied': refused == null ? applied : (counted ? last['applied'] : null),
      'undone': refused == null ? undone : (counted ? last['undone'] : null),
      'refused': refused,
      'completed_at': refused == null ? at : last?['completed_at'],
      'completed_by': completedBy,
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

/// `Last repair run: <when> by <who>, <counts>` of the last finished run,
/// followed by a later refusal, and by the healer's name when it has not
/// completed a run for two days. Null when there is no run and no
/// healer to name.
Future<String?> healRunLine(VaultStorage storage, {DateTime? now}) async {
  final run = await _readJson(storage, healLastRunPath);
  final claim = await readHealerClaim(storage);
  DateTime? time(Object? value) =>
      value is String ? DateTime.tryParse(value)?.toLocal() : null;
  String stamp(DateTime t) => t.toString().substring(0, 16);
  final at = time(run?['at']);
  final completed = time(run?['completed_at']);
  // A healer that never completed a run counts from when it was claimed.
  final since = completed ?? claim?.claimedAt;
  final overdue =
      claim != null &&
      !claim.off &&
      since != null &&
      (now ?? DateTime.now()).difference(since) > const Duration(days: 2);
  if (at == null && !overdue) return null;
  final refused = run?['refused'];
  String who(Object? by) => switch (by) {
    'app' => ' by the app',
    'job' => ' by the background job',
    _ => '',
  };
  final counted =
      run != null &&
      (refused == null || run.containsKey('by')) &&
      run['found'] != null;
  final finished = completed == null
      ? null
      : [
          // A finished run is its own time: the two are written as one.
          '${stamp(refused == null && at != null ? at : completed)}${who(run?['completed_by'])}',
          if (counted)
            'found ${run['found']}, fixed ${run['applied']}, undone ${run['undone']}',
        ].join(', ');
  final none = at == null ? 'none recorded' : 'none finished';
  return [
    'Last repair run: ${finished ?? none}',
    if (at != null && refused != null)
      'Tried ${stamp(at)}${who(run?['by'])}, refused: $refused',
    if (overdue) 'Healer ${claim.name} has not run for two days',
  ].join('. ');
}

/// This machine's name for the healer check.
///
/// On macOS `Platform.localHostname` follows the network: a claim made as
/// "Anas-MacBook-Pro.local" was refused the next morning as
/// "Anas-MBP" (W59.29). The Bonjour name set in Sharing does not move.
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

/// Who repairs by itself in this vault.
class HealerClaim {
  const HealerClaim({
    required this.host,
    required this.name,
    this.claimedAt,
    this.auto = false,
    this.off = false,
  });

  /// [healHost] of a computer, the device id of a phone.
  final String host;

  /// What the owner reads.
  final String name;
  final DateTime? claimedAt;

  /// Taken by a phone itself, not chosen by the owner.
  final bool auto;

  /// The owner turned automatic repairs off.
  final bool off;
}

/// Makes [host] the healer (creating `_system/heal/`), or with [off] turns
/// automatic repairs off. [auto] is a phone's own claim.
Future<void> claimHealer(
  VaultStorage storage, {
  required String host,
  required DateTime now,
  String? name,
  bool auto = false,
  bool off = false,
}) async {
  await storage.createDirectory('_system/heal');
  await storage.writeText(
    auto ? autoHealerPath : healerPath,
    jsonEncode({
      'host': host,
      'name': ?name,
      // UTC: sync keeps the newer of two claims.
      'claimed_at': now.toUtc().toIso8601String(),
      if (off) 'off': true,
    }),
  );
}

/// The owner's choice, else a phone's own claim, else null. A choice that is
/// there but can't be read counts as off: it may have been "off".
Future<HealerClaim?> readHealerClaim(VaultStorage storage) async {
  for (final path in [healerPath, autoHealerPath]) {
    final claim = await _readJson(storage, path);
    final host = claim?['host'];
    if (claim == null || host is! String) {
      if (path == healerPath && await storage.exists(path)) {
        return const HealerClaim(host: '', name: '', off: true);
      }
      continue;
    }
    final name = claim['name'];
    final at = claim['claimed_at'];
    return HealerClaim(
      host: host,
      name: name is String && name.isNotEmpty ? name : host,
      claimedAt: at is String ? DateTime.tryParse(at) : null,
      auto: path == autoHealerPath,
      off: claim['off'] == true,
    );
  }
  return null;
}

/// The host the owner chose, or null when nobody was chosen, repairs are off or
/// the file is malformed.
Future<String?> readHealer(VaultStorage storage) async {
  final claim = await readHealerClaim(storage);
  return claim == null || claim.auto || claim.off ? null : claim.host;
}

/// How old a phone's own claim must be before it repairs: another phone's
/// claim, or the owner's choice, can arrive by sync first.
const autoHealerWait = Duration(minutes: 10);

/// After this long without a finished run another phone takes over.
const autoHealerStale = Duration(days: 7);

/// Whether the phone [device] may repair now. It takes the job itself when
/// nobody was chosen, then waits [autoHealerWait]. With [syncs] it also waits
/// for a sync after its claim ([syncedAt]): only that brings another claim.
Future<bool> phoneMayHeal(
  VaultStorage storage, {
  required String device,
  required String name,
  required DateTime now,
  bool syncs = false,
  DateTime? syncedAt,
}) async {
  final claim = await readHealerClaim(storage);
  if (claim != null && (claim.off || !claim.auto)) {
    return !claim.off && claim.host == device;
  }
  final at = claim?.claimedAt;
  if (claim != null && claim.host == device) {
    if (at == null) return true;
    if (now.difference(at) < autoHealerWait) return false;
    return !syncs || (syncedAt?.isAfter(at) ?? false);
  }
  if (claim != null) {
    final run = await _readJson(storage, healLastRunPath);
    // Only its own runs keep a claim: a lost phone's claim must end.
    final done = run?['host'] == claim.host ? run!['completed_at'] : null;
    final last = done is String ? DateTime.tryParse(done) : null;
    final seen = last != null && (at == null || last.isAfter(at)) ? last : at;
    if (seen != null && now.difference(seen) < autoHealerStale) return false;
  }
  await claimHealer(storage, host: device, name: name, now: now, auto: true);
  return false;
}

/// Whether the app runs on this computer, also when that can't be found out;
/// `ANTHORUM_HEAL_SKIP_APP_CHECK=1` in [environment] makes it false.
///
/// On Linux and Windows the command line has the app's name, so the name is not
/// enough: the app has Flutter's files beside it, or its library loaded.
bool anthorumAppRunning({
  Map<String, String>? environment,
  String? os,
  RunProcess run = Process.runSync,
}) {
  if ((environment ?? Platform.environment)['ANTHORUM_HEAL_SKIP_APP_CHECK'] ==
      '1') {
    return false;
  }
  try {
    switch (os ?? Platform.operatingSystem) {
      case 'windows':
        final result = run('tasklist', [
          '/M',
          'flutter_windows.dll',
          '/FO',
          'CSV',
          '/NH',
        ]);
        return result.exitCode != 0 ||
            RegExp(
              '"(anthorum|tylog)[.]exe"',
              caseSensitive: false,
            ).hasMatch('${result.stdout}');
      case 'linux':
        final found = run('pgrep', ['-x', '[Aa]nthorum|[Tt]y[Ll]og']);
        return const LineSplitter()
            .convert('${found.stdout}')
            .map((line) => line.trim())
            .any((id) => id.isNotEmpty && _isLinuxApp(id));
      default:
        final found = run('pgrep', ['-x', 'Anthorum|TyLog']);
        return '${found.stdout}'.trim().isNotEmpty;
    }
  } on ProcessException {
    return true;
  }
}

/// Whether process [id] is the app and not the command line. A program that was
/// replaced while it runs shows as `<path> (deleted)`.
bool _isLinuxApp(String id) {
  try {
    final program = Link('/proc/$id/exe').targetSync();
    final folder = File(program).parent.path;
    return Directory('$folder/data/flutter_assets').existsSync();
  } on FileSystemException {
    return true; // Another user's, or gone just now.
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

/// [records] with an automatic repair turned into a card where other people
/// write: a shared or group space, a mounted folder, a review (SL.11).
Future<List<HealRecord>> askForOutsideText(
  VaultStorage storage,
  List<HealRecord> records,
) async {
  final own = <String, bool>{};
  return [
    for (final record in records)
      if (record.tier == 1 &&
          !(own[record.subject] ??= mayAcceptAutomatically(
            await proposalOrigin(storage, record.subject),
          )))
        record.copyWith(tier: 2)
      else
        record,
  ];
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
  Future<bool> write(String path, String Function(String) transform) =>
      inWriteTurn(storage, path, () async {
        final current = await read(path) ?? '';
        final next = withAnthorumImport(path, transform(current));
        if (next != current) await storage.writeText(path, next);
        return true;
      });

  Future<void> append(List<HealRecord> rows) =>
      appendHealRecords(storage, device, rows);
  // What could not be taken back is still in the file: it counts as applied.
  Future<bool> undo(HealRecord record) async {
    final outcome = await undoHealRecord(
      record,
      read: read,
      write: write,
      append: append,
      device: device,
      now: time,
    );
    if (outcome == HealOutcome.done) undone++;
    return outcome == HealOutcome.done;
  }

  for (final entry in files.entries) {
    final path = entry.key;
    final before = await compiles(path);
    final backup = File('${backupDir.path}/$path');
    final bytes = await storage.readBytes(path);
    await writeFileAtomic(backup, bytes);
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
        if (!await undo(record)) kept.add(record);
      }
      revertedFiles++;
    } else {
      kept.addAll(applied);
    }
  }
  var brokenAfter = await reindex();
  final revertedRun = brokenAfter > brokenBefore;
  if (revertedRun) {
    for (final record in kept.reversed.toList()) {
      if (await undo(record)) kept.remove(record);
    }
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
    final result = await runTypst([
      'compile',
      '--root',
      root.absolute.path,
      '${root.absolute.path}/$path',
      '${temp.path}/out.pdf',
    ], executable: executable);
    return result.exitCode == 0;
  } on ProcessException {
    return false;
  } finally {
    await temp.delete(recursive: true);
  }
}
