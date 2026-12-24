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
              sha256.convert(await vault.storage.readBytes(remoteSnapshot))) {
        if (localSnapshot != null &&
            await vault.storage.exists(localSnapshot)) {
          await vault.storage.delete(localSnapshot);
        }
        await vault.storage.delete(remoteSnapshot);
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
Future<void> _discardConflictsForPath(Vault vault, String path) async {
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
    if (recordPath is! String || nfcPath(recordPath) != nfcPath(path)) {
      continue;
    }
    for (final key in const ['localSnapshot', 'remoteSnapshot']) {
      final snapshot = json[key] as String?;
      if (snapshot != null && await vault.storage.exists(snapshot)) {
        await vault.storage.delete(snapshot);
      }
    }
    await vault.storage.delete(entry.path);
  }
}

// ponytail: conflict records are rare, so one in-isolate queue is enough;
// use per-vault locks only if concurrent conflict throughput matters.
Future<void> _conflictWriteTail = Future.value();

Future<T> _serializeConflictWrite<T>(Future<T> Function() write) async {
  final previous = _conflictWriteTail;
  final done = Completer<void>();
  _conflictWriteTail = done.future;
  await previous;
  try {
    return await write();
  } finally {
    done.complete();
  }
}

/// [local]: see [SyncConflict.local].
Future<void> createSyncConflict(
  Vault vault,
  String path, {
  required List<int> localBytes,
  required List<int>? remoteBytes,
  bool local = false,
}) => _serializeConflictWrite(
  () => _createSyncConflictUnlocked(
    vault,
    path,
    localBytes: localBytes,
    remoteBytes: remoteBytes,
    local: local,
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
}) async {
  if (local && remoteBytes != null) {
    remoteBytes = await _withUndecidedText(vault, path, remoteBytes);
  }
  await _discardConflictsForPath(vault, path);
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
      'localSnapshot': '$base.local',
      if (remoteBytes != null) 'remoteSnapshot': '$base.remote',
    }),
  );
}

enum SyncConflictResolution { keepLocal, keepRemote, merge }

enum SyncAction {
  upload,
  download,
  rename,
  deleteLocal,
  deleteRemote,
  skip,
  conflict,
}

class SyncResult {
  const SyncResult({
    required this.trigger,
    required this.uploaded,
    required this.downloaded,
    required this.skipped,
    required this.conflicts,
    required this.remoteCount,
    int? uploadedContent,
    int? downloadedContent,
    this.downloadedReadingState = false,
    this.localContentChanged = false,
    this.repaired = 0,
    this.renamed = 0,
    this.deletedLocal = 0,
    this.deletedRemote = 0,
    this.skippedPaths = const [],
  }) : uploadedContent = uploadedContent ?? uploaded,
       downloadedContent = downloadedContent ?? downloaded;

  final String trigger;
  final int uploaded;

  /// The subset of [uploaded] that was real vault content — every upload that
  /// was not one of this device's own bookkeeping files. See
  /// [isDeviceScopedVaultPath].
  final int uploadedContent;
  final int downloaded;

  /// The subset of [downloaded] that was real vault content. A peer's reading
  /// file or index donor arriving says nothing about the vault's content.
  final int downloadedContent;

  /// A peer's `_system/reading/<device>.json` arrived, so cross-device reading
  /// progress needs reloading — on its own, without a rescan.
  final bool downloadedReadingState;
  final int skipped;
  final int conflicts;
  final int remoteCount;
  final int repaired;
  final int renamed;
  final int deletedLocal;
  final int deletedRemote;
  final List<String> skippedPaths;

  /// Local content written, deleted or renamed by sync, including repairs.
  final bool localContentChanged;

  /// Uploads change no local bytes. Editor saves track their own index revision.
  bool get requiresIndexRefresh =>
      localContentChanged || downloadedContent > 0 || deletedLocal > 0;

  @override
  String toString() =>
      'Sync($trigger): ↑$uploaded ↓$downloaded ↪$renamed =$skipped !$conflicts, remote $remoteCount';
}

class SyncCursor {
  const SyncCursor({
    this.remoteConfirmed = true,
    this.localMillis,
    this.recordedAt,
    this.localSize,
    this.remoteMillis,
    this.localSha256,
    this.uploadedSha256,
    this.remoteEtag,
  });

  // A PUT receipt alone cannot prove deletion after an origin rollback.
  final bool remoteConfirmed;
  final int? localMillis;
  final int? recordedAt;
  final int? localSize;
  final int? remoteMillis;
  final String? localSha256;
  final String? uploadedSha256;
  final String? remoteEtag;

  factory SyncCursor.fromJson(Map<String, Object?> json) => SyncCursor(
    remoteConfirmed: json['remoteConfirmed'] as bool? ?? true,
    recordedAt: (json['recordedAt'] as num?)?.toInt(),
    localMillis: (json['localMillis'] as num?)?.toInt(),
    localSize: (json['localSize'] as num?)?.toInt(),
    remoteMillis: (json['remoteMillis'] as num?)?.toInt(),
    localSha256: json['localSha256'] as String?,
    uploadedSha256:
        json['uploadedSha256'] as String? ?? json['localSha256'] as String?,
    remoteEtag: json['remoteEtag'] as String?,
  );

  Map<String, Object?> toJson() => {
    if (!remoteConfirmed) 'remoteConfirmed': false,
    if (recordedAt != null) 'recordedAt': recordedAt,
    'localMillis': localMillis,
    if (localSize != null) 'localSize': localSize,
    'remoteMillis': remoteMillis,
    if (localSha256 != null) 'localSha256': localSha256,
    if (uploadedSha256 != null) 'uploadedSha256': uploadedSha256,
    if (remoteEtag != null) 'remoteEtag': remoteEtag,
  };

  @override
  bool operator ==(Object other) =>
      other is SyncCursor &&
      other.remoteConfirmed == remoteConfirmed &&
      other.localMillis == localMillis &&
      other.recordedAt == recordedAt &&
      other.localSize == localSize &&
      other.remoteMillis == remoteMillis &&
      other.localSha256 == localSha256 &&
      other.uploadedSha256 == uploadedSha256 &&
      other.remoteEtag == remoteEtag;

  @override
  int get hashCode => Object.hash(
    remoteConfirmed,
    localMillis,
    recordedAt,
    localSize,
    remoteMillis,
    localSha256,
    uploadedSha256,
    remoteEtag,
  );
}

class SyncDecision {
  const SyncDecision({
    required this.path,
    required this.action,
    required this.reason,
    this.localMillis,
    this.remoteMillis,
  });

  final String path;
  final SyncAction action;
  final String reason;
  final int? localMillis;
  final int? remoteMillis;

  Map<String, Object?> toJson() => {
    'path': path,
    'action': action.name,
    'reason': reason,
    'localMillis': localMillis,
    'remoteMillis': remoteMillis,
  };
}
