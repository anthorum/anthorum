part of '../nextcloud_sync.dart';

class SyncConflict {
  const SyncConflict({
    required this.id,
    required this.path,
    required this.recordPath,
    required this.createdAt,
    required this.localExists,
    required this.remoteExists,
    this.localSnapshot,
    this.remoteSnapshot,
    this.localModified,
    this.remoteModified,
    this.remoteEtag,
    this.peerId,
    this.local = false,
    this.unsaved = false,
    this.waitsFor,
  });

  final String id;
  final String path;
  final String recordPath;
  final DateTime createdAt;
  final bool localExists;
  final bool remoteExists;
  final String? localSnapshot;
  final String? remoteSnapshot;
  final DateTime? localModified;
  final DateTime? remoteModified;
  final String? remoteEtag;

  /// The paired device whose copy is the other side, or null for Nextcloud
  /// (and for records written before peer conflicts were tagged).
  final String? peerId;

  /// The second text was found in the vault folder on this device, not on a
  /// server: another program wrote it. A sync knows nothing about that text, so
  /// it leaves the page alone until the person has decided.
  final bool local;

  /// The second text is what was typed here before the app was closed.
  final bool unsaved;

  /// The paired device that gave this one the text here. Nobody typed it here,
  /// so for a day that device can end the question: its next sync says whether
  /// the server's copy came later.
  final String? waitsFor;

  /// Whether the person is asked by now.
  bool asks([DateTime? now]) =>
      waitsFor == null ||
      (now ?? DateTime.now()).difference(createdAt) >= const Duration(days: 1);

  bool get isText => isTextSyncPath(path);
}

/// Coalesced envelopes keep their first revision's filename. Compare the
/// current revision and its immutable ancestry, never the filename or snapshots.
SyncConflictResolution? revisionEnvelopeWinner({
  required List<int> local,
  required List<int> remote,
}) {
  try {
    Map envelope(List<int> bytes) {
      final value = jsonDecode(utf8.decode(bytes)) as Map;
      final revision = value['revision'] as Map;
      final id = revision['id'];
      if (id is! String || id.isEmpty) throw const FormatException();
      final parent = revision['parentRevisionId'];
      if (parent != null && (parent is! String || parent.isEmpty)) {
        throw const FormatException();
      }
      for (final row in (value['history'] as List? ?? const [])) {
        final id = (row as Map)['id'];
        if (id is! String || id.isEmpty) throw const FormatException();
      }
      return value;
    }

    final left = envelope(local);
    final right = envelope(remote);
    final leftId = left['revision']['id'];
    final rightId = right['revision']['id'];
    if (leftId == rightId) return SyncConflictResolution.keepRemote;
    bool contains(Map value, String id) =>
        value['revision']['parentRevisionId'] == id ||
        (value['history'] as List? ?? const []).any((row) => row['id'] == id);
    final localDescends = contains(left, rightId as String);
    final remoteDescends = contains(right, leftId as String);
    if (localDescends == remoteDescends) return null;
    return localDescends
        ? SyncConflictResolution.keepLocal
        : SyncConflictResolution.keepRemote;
  } catch (_) {
    return null; // Diverged or invalid envelopes still require review.
  }
}

/// Whether a both-sides-changed record is an agent's, so the server's copy
/// wins without asking. An agent (the News desk bot, any MCP `upsert_record`
/// writer) owns `notes/records/<kind>/<id>.typ`: the record's properties say `"owner": "<agent>"`, the
/// app never edits it (decisions go through the outbox), and the agent's new
/// versions reach the vault one way, through the server. A device that got an
/// older copy another way (a paired device that had stopped syncing) is the
/// stale side by definition. Both copies must name the same owner, so a record
/// a person took over still asks.
bool agentRecordFromServer({
  required List<int> local,
  required List<int> remote,
  required String path,
}) {
  if (!path.startsWith('notes/records/') || !path.endsWith('.typ')) {
    return false;
  }
  String? owner(List<int> bytes) {
    final text = utf8.decode(
      bytes.length > 8192 ? bytes.sublist(0, 8192) : bytes,
      allowMalformed: true,
    );
    return RegExp(r'"owner":\s*"([^"\n]+)"').firstMatch(text)?.group(1);
  }

  final mine = owner(local);
  return mine != null && mine == owner(remote);
}

/// The newer of two copies of an agent's record, by the latest time written in
/// it; the other device's copy when neither says. Only for a vault without a
/// server, where the agent's next version cannot settle it.
SyncConflictResolution newerAgentRecord({
  required List<int> local,
  required List<int> remote,
}) {
  DateTime? latest(List<int> bytes) {
    DateTime? newest;
    for (final match in _recordTime.allMatches(
      utf8.decode(bytes, allowMalformed: true),
    )) {
      final time = DateTime.tryParse(match.group(1)!);
      if (time != null && (newest == null || time.isAfter(newest))) {
        newest = time;
      }
    }
    return newest;
  }

  final mine = latest(local);
  final theirs = latest(remote);
  return mine != null && (theirs == null || mine.isAfter(theirs))
      ? SyncConflictResolution.keepLocal
      : SyncConflictResolution.keepRemote;
}

final _recordTime = RegExp(r'"(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}[^"\n]*)"');

/// Which side to keep when one copy is byte-for-byte the other plus more
/// appended — an append-only edit, where keeping the longer side is lossless
/// by definition. Null when neither extends the other.
///
/// This is most of what a vault with a live producer generates: the A24's
/// `daily/2026-08-19.typ` was remote 184 bytes against local 294, identical up
/// to an appended `== Reading` block, and it still stopped the user for a
/// decision that had only one safe answer.
///
/// Text only. A truncated binary is a prefix of the whole file too, and
/// keeping the longer side there is luck rather than a merge.
SyncConflictResolution? fastForwardWinner({
  required List<int> local,
  required List<int> remote,
  required String path,
}) {
  final template = emptyDailyTemplate(path);
  if (template != null &&
      (local.isEmpty || listEquals(local, utf8.encode(template)))) {
    return SyncConflictResolution.keepRemote;
  }
  // Note IDs hash entity, parent and content; envelopes also carry local
  // timestamps and node metadata, so identical revisions can differ in bytes.
  if (RegExp(r'^_system/revisions/note-[a-f0-9]{64}\.json$').hasMatch(path)) {
    try {
      final id = path.split('/').last.replaceFirst('.json', '');
      final left = jsonDecode(utf8.decode(local)) as Map;
      final right = jsonDecode(utf8.decode(remote)) as Map;
      if (left['revision']['id'] == id && right['revision']['id'] == id) {
        return SyncConflictResolution.keepRemote;
      }
    } catch (_) {
      // Invalid envelopes still require review.
    }
  }
  if (!isTextSyncPath(path)) return null;
  // The same text with CRLF on one side and LF on the other (AU.10: a Windows
  // device's `_system/theme.typ` against the server's). Keep the LF copy, so
  // the vault converges on the line endings the app writes.
  if (_sameTextModuloCrlf(local, remote)) {
    if (!remote.contains(_cr)) return SyncConflictResolution.keepRemote;
    if (!local.contains(_cr)) return SyncConflictResolution.keepLocal;
    return null;
  }
  if (local.length == remote.length) return null;
  final shorter = local.length < remote.length ? local : remote;
  final longer = local.length < remote.length ? remote : local;
  for (var i = 0; i < shorter.length; i++) {
    if (shorter[i] != longer[i]) return null;
  }
  return identical(longer, local)
      ? SyncConflictResolution.keepLocal
      : SyncConflictResolution.keepRemote;
}

const _cr = 13;
const _lf = 10;

/// Whether [a] and [b] differ only in CRLF versus LF line endings (and are not
/// byte-identical).
bool _sameTextModuloCrlf(List<int> a, List<int> b) {
  if (listEquals(a, b)) return false;
  if (!a.contains(_cr) && !b.contains(_cr)) return false;
  List<int> lf(List<int> bytes) => [
    for (var i = 0; i < bytes.length; i++)
      if (!(bytes[i] == _cr && i + 1 < bytes.length && bytes[i + 1] == _lf))
        bytes[i],
  ];
  return listEquals(lf(a), lf(b));
}

Future<List<SyncConflict>> loadSyncConflicts(Vault vault) async {
  final conflicts = <SyncConflict>[];
  for (final entry in await vault.storage.list(path: '.anthorum/conflicts')) {
    if (entry.isDirectory || !entry.path.endsWith('.json')) continue;
    try {
      final json = (jsonDecode(await vault.storage.readText(entry.path)) as Map)
          .cast<String, Object?>();
      final path = json['path'] as String?;
      if (path != null && !isSyncableVaultPath(path)) {
        await vault.storage.delete(entry.path);
        continue;
      }
      final localSnapshot = json['localSnapshot'] as String?;
      final remoteSnapshot = json['remoteSnapshot'] as String?;
      // A record that says the remote is gone keeps its snapshot as evidence,
      // not as a side to compare. Self-healing on snapshot equality there would
      // delete a real delete-vs-edit conflict without anyone deciding it.
      // Self-heal compares the **live file** against the remote snapshot, not
      // the two frozen snapshots against each other.
      //
      // localSnapshot is frozen when the record is written; the file keeps
      // moving. Comparing the frozen pair answered "were these two copies once
      // equal", which is not the question — and it deleted live conflicts:
      // record written (local A / remote B), user edits to C, a peer uploads A,
      // the remote snapshot refreshes to A, frozen A == frozen A, record gone,
      // while C never reached the server. The right question is whether the
      // file on disk now equals the remote, in which case there is genuinely
      // nothing left to review.
      //
      // A record whose remote is gone keeps its snapshot only as evidence, so
      // it is never a candidate.
      if (json['remoteExists'] != false &&
          path != null &&
          !isMachineRevisionPath(path) &&
          remoteSnapshot != null &&
          await vault.storage.exists(remoteSnapshot) &&
          await vault.storage.exists(path) &&
          sha256.convert(await vault.storage.readBytes(path)) ==
              sha256.convert(await vault.storage.readBytes(remoteSnapshot)) &&
          !(json['local'] == true &&
              await _holdsMore(vault, localSnapshot, remoteSnapshot))) {
        await _deleteRecord(vault, entry.path, json);
        continue;
      }
      // Older versions removed the two texts first, and were closed before the
      // record went: nobody can answer it. The next sync compares again.
      if (json['remoteExists'] != false &&
          remoteSnapshot != null &&
          !await vault.storage.exists(remoteSnapshot) &&
          (localSnapshot == null ||
              !await vault.storage.exists(localSnapshot))) {
        await vault.storage.delete(entry.path);
        continue;
      }
      conflicts.add(conflictFromRecordJson(json, entry.path));
    } catch (_) {
      // A damaged record remains in diagnostics but cannot block every sync.
    }
  }
  conflicts.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  return conflicts;
}

/// Whether [local] differs from [remote]. A record of a text from outside is
/// made just before the page is written over that text. Closed in between, the
/// app leaves a page that equals the outside text, and [local] is the only copy
/// of what was typed.
Future<bool> _holdsMore(Vault vault, String? local, String remote) async =>
    local != null &&
    await vault.storage.exists(local) &&
    sha256.convert(await vault.storage.readBytes(local)) !=
        sha256.convert(await vault.storage.readBytes(remote));

/// Builds a [SyncConflict] from one record's JSON.
///
/// Shared by the directory scan and by the single-record read, so the two can
/// never drift on which keys they honour — the field sets the three writers
/// emit already differ, and a parser that disagreed with them would be silent.
SyncConflict conflictFromRecordJson(
  Map<String, Object?> json,
  String recordPath,
) => SyncConflict(
  id: json['id']! as String,
  path: json['path']! as String,
  recordPath: recordPath,
  createdAt: DateTime.parse(json['createdAt']! as String),
  localExists: json['localExists']! as bool,
  remoteExists: json['remoteExists']! as bool,
  localSnapshot: json['localSnapshot'] as String?,
  remoteSnapshot: json['remoteSnapshot'] as String?,
  localModified: json['localModified'] == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(
          (json['localModified'] as num).toInt(),
        ),
  remoteModified: json['remoteModified'] == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(
          (json['remoteModified'] as num).toInt(),
        ),
  remoteEtag: json['remoteEtag'] as String?,
  peerId: json['peerId'] as String?,
  local: json['local'] == true,
  unsaved: json['unsaved'] == true,
  waitsFor: json['waitsFor'] as String?,
);

/// Ends the conflict of [path]: its page holds what the person chose, and the
/// next sync has to look at it again.
Future<void> endSyncConflict(Vault vault, String path) async {
  await _serializeConflictWrite(() => _discardConflictsForPath(vault, path));
  vault.restoreWriteMarkers(path, stale: true, pendingSync: true);
}

/// Deletes any existing unresolved conflict record (and its snapshots) for
/// [path] so a fresh record replaces it instead of stacking. Conflicts are
/// per-path: only the newest divergence is ever worth the user's review.
///
/// [except]: the id of the fresh record, already written. [keepFound]: another
/// program's text stays, unless its record is [known] to whoever settled it.
Future<void> _discardConflictsForPath(
  Vault vault,
  String path, {
  String? except,
  bool keepFound = false,
  SyncConflict? known,
}) async {
  for (final entry in await vault.storage.list(path: '.anthorum/conflicts')) {
    if (entry.isDirectory || !entry.path.endsWith('.json')) continue;
    Map<String, Object?> json;
    try {
      json = (jsonDecode(await vault.storage.readText(entry.path)) as Map)
          .cast<String, Object?>();
    } catch (_) {
      continue;
    }
    final recordPath = json['path'];
    if (except != null && json['id'] == except) continue;
    if (keepFound && json['local'] == true && json['id'] != known?.id) continue;
    if (recordPath is! String || nfcPath(recordPath) != nfcPath(path)) {
      continue;
    }
    await _deleteRecord(vault, entry.path, json);
  }
}

/// The record goes first: closed in between, the app leaves a text that
/// nothing names, not a question without its texts.
Future<void> _deleteRecord(
  Vault vault,
  String recordPath,
  Map<String, Object?> json,
) async {
  await vault.storage.delete(recordPath);
  for (final key in const ['localSnapshot', 'remoteSnapshot']) {
    final snapshot = json[key] as String?;
    if (snapshot != null && await vault.storage.exists(snapshot)) {
      await vault.storage.delete(snapshot);
    }
  }
}

// ponytail: conflict records are rare, so one in-isolate queue is enough;
// use per-vault locks only if concurrent conflict throughput matters.
// Null when idle: a finished future stays tied to the zone that made it.
Future<void>? _conflictWriteTail;

Future<T> _serializeConflictWrite<T>(Future<T> Function() write) async {
  final previous = _conflictWriteTail;
  final done = Completer<void>();
  _conflictWriteTail = done.future;
  if (previous != null) await previous;
  try {
    return await write();
  } finally {
    done.complete();
    if (identical(_conflictWriteTail, done.future)) _conflictWriteTail = null;
  }
}

/// [local] and [unsaved]: see [SyncConflict].
Future<void> createSyncConflict(
  Vault vault,
  String path, {
  required List<int> localBytes,
  required List<int>? remoteBytes,
  bool local = false,
  bool unsaved = false,
}) => _serializeConflictWrite(
  () => _createSyncConflictUnlocked(
    vault,
    path,
    localBytes: localBytes,
    remoteBytes: remoteBytes,
    local: local,
    unsaved: unsaved,
  ),
);

/// [remote] with the lines an undecided conflict of [path] still holds: another
/// program changed the page again, and one record keeps both of its texts.
Future<List<int>> _withUndecidedText(
  Vault vault,
  String path,
  List<int> remote,
) async {
  for (final conflict in await loadSyncConflicts(vault)) {
    final earlier = conflict.remoteSnapshot;
    if (nfcPath(conflict.path) != nfcPath(path) ||
        !conflict.isText ||
        !conflict.remoteExists ||
        earlier == null ||
        !await vault.storage.exists(earlier)) {
      continue;
    }
    return utf8.encode(
      mergeConflictBlocks(
        conflictBlocks(
          await vault.storage.readText(earlier),
          utf8.decode(remote, allowMalformed: true),
        ),
        remoteName: path.endsWith('.typ') ? 'another app or device' : null,
      ),
    );
  }
  return remote;
}

Future<void> _createSyncConflictUnlocked(
  Vault vault,
  String path, {
  required List<int> localBytes,
  required List<int>? remoteBytes,
  required bool local,
  required bool unsaved,
}) async {
  if (local && remoteBytes != null) {
    remoteBytes = await _withUndecidedText(vault, path, remoteBytes);
  }
  final id = sha256
      .convert(utf8.encode('$path:${DateTime.now().microsecondsSinceEpoch}'))
      .toString()
      .substring(0, 20);
  final base = '.anthorum/conflicts/$id';
  await vault.storage.writeBytes('$base.local', localBytes);
  if (remoteBytes != null) {
    await vault.storage.writeBytes('$base.remote', remoteBytes);
  }
  await vault.storage.writeText(
    '$base.json',
    jsonEncode({
      'id': id,
      'path': path,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'localExists': true,
      'remoteExists': remoteBytes != null,
      if (local) 'local': true,
      if (unsaved) 'unsaved': true,
      'localSnapshot': '$base.local',
      if (remoteBytes != null) 'remoteSnapshot': '$base.remote',
    }),
  );
  await _discardConflictsForPath(vault, path, except: id);
}

/// This device's side of a conflict as it was shown; null [bytes]: no file.
typedef ShownCopy = ({List<int>? bytes});

enum SyncConflictResolution { keepLocal, keepRemote, merge }
