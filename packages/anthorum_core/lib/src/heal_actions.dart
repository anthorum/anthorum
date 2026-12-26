import 'heal_apply.dart';
import 'heal_record.dart';

typedef HealRead = Future<String?> Function(String path);
typedef HealWrite =
    Future<bool> Function(
      String path,
      String Function(String current) transform,
    );
typedef HealAppend = Future<void> Function(List<HealRecord> rows);

/// Whether [rows] are in the ledger. Without its first row a repair is not made:
/// nobody could undo it.
Future<bool> _logged(HealAppend append, List<HealRecord> rows) async {
  try {
    await append(rows);
    return true;
  } on Object {
    return false;
  }
}

enum HealOutcome { done, outdated, cannotUndo, failed }

/// [status] is 'applied' (tier 1) or 'accepted' (a card the user accepted).
Future<HealOutcome> applyHealRecord(
  HealRecord r, {
  required HealRead read,
  required HealWrite write,
  required HealAppend append,
  required String status,
  required String device,
  required DateTime now,
}) async {
  final row = r.copyWith(at: now.toIso8601String(), device: device);
  if (r.edits.isEmpty) return HealOutcome.outdated;
  final path = r.edits.first.path;
  final current = await read(path);
  final done = applyEditsWithLines(current ?? '', r);
  final next = done?.text;
  final create =
      r.edits.length == 1 &&
      r.edits.first.before.isEmpty &&
      r.edits.first.start == 0;
  if ((current == null && !create) || next == null) {
    await _logged(append, [row.copyWith(status: 'outdated')]);
    return HealOutcome.outdated;
  }
  final logged = await _logged(append, [
    row.copyWith(
      status: status,
      shaBefore: {path: healSha(current ?? '')},
      shaAfter: {path: healSha(next)},
      evidence: {
        ...r.evidence,
        if (done!.lines.isNotEmpty) 'lines': done.lines,
      },
    ),
  ]);
  if (!logged) return HealOutcome.failed;
  var stale = false;
  final written = await write(path, (c) {
    final result = applyEdits(c, r);
    if (result == null) stale = true;
    return result ?? c;
  });
  if (stale) {
    await _logged(append, [row.copyWith(status: 'outdated')]);
    return HealOutcome.outdated;
  }
  if (!written) {
    await _logged(append, [
      row.copyWith(
        status: 'reverted',
        evidence: {...r.evidence, 'reason': 'write-failed'},
      ),
    ]);
    return HealOutcome.failed;
  }
  return HealOutcome.done;
}

Future<HealOutcome> undoHealRecord(
  HealRecord r, {
  required HealRead read,
  required HealWrite write,
  required HealAppend append,
  required String device,
  required DateTime now,
}) async {
  if (r.edits.isEmpty) return HealOutcome.cannotUndo;
  final path = r.edits.first.path;
  final current = await read(path);
  final next = revertEdits(current ?? '', r);
  if (current == null || next == null) return HealOutcome.cannotUndo;
  final row = r.copyWith(
    status: 'reverted',
    at: now.toIso8601String(),
    device: device,
    shaBefore: {path: healSha(current)},
    shaAfter: {path: healSha(next)},
  );
  if (!await _logged(append, [row])) return HealOutcome.failed;
  var stale = false;
  final written = await write(path, (c) {
    final result = revertEdits(c, r);
    if (result == null) stale = true;
    return result ?? c;
  });
  if (stale) {
    await _logged(append, [row.copyWith(status: 'outdated')]);
    return HealOutcome.outdated;
  }
  if (!written) {
    await _logged(append, [
      row.copyWith(
        status: 'reverted',
        evidence: {...r.evidence, 'reason': 'write-failed'},
      ),
    ]);
    return HealOutcome.failed;
  }
  return HealOutcome.done;
}

/// [status] is 'rejected' (Decline) or 'ignored' (Later).
Future<void> declineHealRecord(
  HealRecord r,
  HealAppend append, {
  required String status,
  required String device,
  required DateTime now,
}) => append([
  r.copyWith(status: status, at: now.toIso8601String(), device: device),
]);
