import 'dart:async';
import 'dart:io';
import 'dart:math' show max;
import 'dart:convert';
import 'package:crypto/crypto.dart';

import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/safe_file_name.dart';
import 'package:anthorum_core/index_donor.dart';
import 'package:anthorum_core/maintenance.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/vault.dart';
import 'package:anthorum_core/daily_note.dart';
import 'package:anthorum_core/values.dart' show slugify;
import 'flutter_typst_inspector.dart';
import 'package:anthorum_ui/date_format.dart';
import 'anthorum_assets.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'marking_storage.dart';
import 'write_turns.dart';
import 'package:anthorum_ui/vault_storage.dart' show deviceLocalStorage;

export 'package:anthorum_core/daily_note.dart';

export 'package:anthorum_core/vault.dart'
    show VaultStorageInspection, VaultStorageKind, inspectVaultStorage;

class Vault {
  Vault(Directory root)
    : storage = LocalVaultStorage(root),
      deferIndexSaves = false;
  Vault.withStorage(this.storage, {this.deferIndexSaves = false});

  final VaultStorage storage;

  /// [storage] for a screen that writes files itself: every write waits for
  /// sync, as one made with [saveNote] does.
  late final VaultStorage markedStorage = MarkingVaultStorage(
    storage,
    _notePendingWrite,
  );

  /// Set by the long-running app, whose passes follow each other: the index
  /// files are then saved every few minutes and on
  /// [VaultMaintenance.flushIndex].
  final bool deferIndexSaves;

  // Session-only: a newly opened vault must always get a full sync scan.
  DateTime? lastFullSyncScan;

  /// What the last full run with each remote left different on the two sides:
  /// a conflict, or a file that waits for a faster line.
  final leftBySync = <String?, Set<String>>{};
  // ponytail: in-memory, so each process prunes once on its first sync.
  DateTime? lastRevisionPrune;

  bool get syncScanIsFresh =>
      lastFullSyncScan != null &&
      DateTime.now().difference(lastFullSyncScan!) <
          const Duration(minutes: 10);

  /// Notes written through [saveNote] since the last completed scan. The scan
  /// cache keys on mtime+size, which SAF reports at second granularity, so a
  /// same-size edit landing in the same second would otherwise be skipped.
  final _staleNotes = <String>{};

  /// Snapshot of the pending stale paths. The worker isolate scans through its
  /// *own* [Vault] instance, which never saw this one's [saveNote] calls, so the
  /// set has to travel with the rebuild command — see [rebuildIndex]'s `stale`.
  Set<String> get staleNotes => Set<String>.of(_staleNotes);

  /// Drops paths a completed scan covered. Only the ones it was handed: a save
  /// landing mid-scan must stay queued for the next one.
  void clearStaleNotes(Iterable<String> paths) => _staleNotes.removeAll(paths);

  bool isStaleNote(String path) => _staleNotes.contains(path);

  /// Notes written since the last sync pass considered them.
  ///
  /// Deliberately a *second* set rather than a reader of [staleNotes]: the scan
  /// clears those when the index catches up, which says nothing about whether
  /// the bytes reached the server. Sync's no-change shortcut compares mtime and
  /// size, and SAF reports mtime at second granularity — so a same-size edit
  /// landing in the same second as the cursor's recorded mtime is invisible to
  /// it, and permanently, because the shortcut writes nothing and the cursor is
  /// therefore never updated. The scanner has carried a set for exactly this
  /// hazard since the beginning; sync had none.
  final _pendingSyncWrites = <String>{};

  /// The same, per paired P2P peer (keyed by peer id). Each remote clears only
  /// its own set: a Nextcloud pass covering a write says nothing about whether
  /// a peer has seen it, and the no-change shortcut would skip it for good.
  final _peerPendingWrites = <String, Set<String>>{};

  /// Every user write this run, never cleared: seeds a peer set created after
  /// the write, so a peer paired or first synced mid-run still sees it.
  final _writesThisRun = <String>{};

  /// How many local writes this run touched [path]: part of the P2P DAV
  /// server's ETag, because size + mtime misses a same-size edit within one
  /// second on SAF (see `VaultDavServer`).
  int writeGeneration(String path) => _writeGenerations[path] ?? 0;
  final _writeGenerations = <String, int>{};

  void _notePendingWrite(String path) {
    _writeGenerations[path] = writeGeneration(path) + 1;
    _pendingSyncWrites.add(path);
    _writesThisRun.add(path);
    for (final pending in _peerPendingWrites.values) {
      pending.add(path);
    }
  }

  Set<String> _pendingFor(String? remote) => remote == null
      ? _pendingSyncWrites
      : _peerPendingWrites.putIfAbsent(remote, () => {..._writesThisRun});

  /// Whether a local write is waiting for a sync pass to look at it.
  bool get hasPendingSyncWrites => pendingSyncWrites.isNotEmpty;

  /// Snapshot of user writes; derived indexes and sync bookkeeping do not
  /// invalidate the local tree scan. Donors are picked up by the periodic scan.
  Set<String> get pendingSyncWrites => pendingSyncWritesFor(null);

  /// [pendingSyncWrites] for one remote: null is Nextcloud/WebDAV, otherwise a
  /// peer id.
  Set<String> pendingSyncWritesFor(String? remote) => _pendingFor(remote)
      .where(
        (path) =>
            !path.startsWith('.anthorum/') &&
            !path.startsWith('.tylog/') &&
            !path.startsWith('_index/') &&
            !(path.startsWith('$indexDonorsPath/') && path.endsWith('.json')),
      )
      .toSet();

  /// Records a local write this app made outside [saveNote] — a sync download.
  ///
  /// The scan cache keys on mtime+size at second granularity, and a peer's edit
  /// arriving as a download is the write *most* likely to collide: a daily note
  /// that changed by a few bytes, landing in the same second as the listing.
  /// The stale set was fed only by the editor, so exactly that write was the
  /// one it could not see.
  ///
  /// Deliberately not added to the sync-pending set: sync itself produced these
  /// bytes, so there is nothing to send back.
  void markLocallyWritten(String path) => _staleNotes.add(path);

  /// Whether this path was written since a sync pass last considered it.
  bool isPendingSyncWrite(String path) => _pendingSyncWrites.contains(path);

  void restoreWriteMarkers(
    String path, {
    required bool stale,
    required bool pendingSync,
  }) {
    stale ? _staleNotes.add(path) : _staleNotes.remove(path);
    pendingSync ? _notePendingWrite(path) : _pendingSyncWrites.remove(path);
  }

  /// Drops paths a completed sync pass covered, for [remote] only (null is
  /// Nextcloud/WebDAV, otherwise a peer id).
  void clearPendingSyncWrites(Iterable<String> paths, {String? remote}) =>
      _pendingFor(remote).removeAll(paths);

  /// Indexing, validation, search and the orphan sweep — the routine all four
  /// contexts share, and the caches that make a repeat pass cheap. Lives in
  /// anthorum_core so the CLI and the background service run the same steps in the
  /// same order rather than each keeping their own subset.
  late final VaultMaintenance maintenance = VaultMaintenance(
    storage,
    indexSaveEvery: deferIndexSaves ? appIndexSaveEvery : Duration.zero,
    donorSaveEvery: deferIndexSaves ? appDonorSaveEvery : Duration.zero,
    indexSaveIdle: deferIndexSaves ? appIndexSaveIdle : null,
  );

  static const indexPath = AnthorumVaultPaths.index;
  static const searchIndexPath = AnthorumVaultPaths.searchIndex;
  static const helperPath = AnthorumVaultPaths.helper;
  static const themePath = AnthorumVaultPaths.theme;
  static const exportPath = AnthorumVaultPaths.export;
  static const bibliographyPath = AnthorumVaultPaths.bibliography;
  static const zoteroBibPath = AnthorumVaultPaths.zoteroBib;
  static const settingsPath = AnthorumVaultPaths.settings;
  static const indexDonorsPath = AnthorumVaultPaths.indexDonors;

  Future<void> ensureCreated({bool createIfMissing = true}) async {
    final bundled = await AnthorumAssets.load();
    await initializeVaultStorage(
      storage,
      managedFiles: bundled.managedVaultFiles,
      currentHelper: bundled.text('typst/vault/tylog.typ'),
      legacyHelper: bundled.text('typst/vault/legacy-v5-tylog.typ'),
      createIfMissing: createIfMissing,
    );
    await _writeSyncExcludes();
    if (Platform.isAndroid) await writeNoMedia(storage);
  }

  /// Keeps the device-local caches out of a desktop client's upload.
  ///
  /// `_index/` is derived data — the note index, the search index, the tag
  /// embeddings — and Anthorum never syncs it: it is not in `isSyncableVaultPath`.
  Future<void> _writeSyncExcludes() async {
    final error = await writeSyncExcludes(storage);
    if (error != null) {
      unawaited(AppLog.instance?.record('sync-exclude list', error, null));
    }
  }

  Future<String> todayNote([DateTime? now]) async {
    final instant = now ?? DateTime.now();
    final day = isoDay(instant);
    final month =
        'daily/${instant.year.toString().padLeft(4, '0')}/${instant.month.toString().padLeft(2, '0')}';
    return '$month/$day.typ';
  }

  Future<String> page(
    String title, {
    String kind = 'note',
    String? id,
    String? template,
    String? eventPath,
    NoteMetadataDraft? metadata,
    DateTime? now,
    Set<String>? knownIds,
  }) async {
    final safe = safeNoteFileName(title.trim());
    if (title.trim().isEmpty) throw ArgumentError('Page title is empty');
    final path = eventPath ?? '${pageFolder(kind)}/$safe.typ';
    if (!await storage.exists(path)) {
      final noteId =
          metadata?.id ??
          id ??
          await nextNoteId(title, now: now, knownIds: knownIds);
      final source = template == null
          ? starterNoteSource(id: noteId, title: title.trim(), kind: kind)
          : replaceNoteHeader(
              await storage.readText(template),
              NoteMetadataDraft(id: noteId, title: title.trim(), kind: kind),
            );
      await storage.createDirectory(path.substring(0, path.lastIndexOf('/')));
      await createInTurn(storage, path, () async {
        await storage.writeText(
          path,
          withAnthorumImport(
            path,
            metadata == null ? source : replaceNoteHeader(source, metadata),
          ),
        );
        _staleNotes.add(path);
        _notePendingWrite(path);
      });
    }
    return path;
  }

  /// Copies each of [paths] as it is right now under `.anthorum/undo/<stamp>/`,
  /// and returns that directory.
  ///
  /// The safety net for bulk rewrites. Anthorum has no vault-level undo — the
  /// editor's history is an in-memory stack cleared on every note switch — so
  /// a maintenance pass over 3,351 notes was previously recoverable only from
  /// the server's own versioning.
  ///
  /// Throws if any copy fails. A caller that cannot snapshot must not write:
  /// the copy exists precisely so that it is there *before* anything is
  /// overwritten. `.anthorum/` is outside the sync allowlist, so snapshots stay on
  /// the device that made them.
  Future<String> snapshotNotes(Iterable<String> paths, {DateTime? now}) async {
    final stamp = (now ?? DateTime.now()).toUtc().toIso8601String().replaceAll(
      ':',
      '-',
    );
    final directory = '.anthorum/undo/$stamp';
    for (final path in paths) {
      final parent = path.lastIndexOf('/');
      await storage.createDirectory(
        parent < 0 ? directory : '$directory/${path.substring(0, parent)}',
      );
      await storage.writeText('$directory/$path', await storage.readText(path));
    }
    return directory;
  }

  /// Has [maintenance] keep the engine from a page whose read ended the app
  /// (see [PageReads]). [counts] is false where an end says nothing about the
  /// page, as in the background service.
  Future<void> trackPageReads({bool counts = true}) async {
    try {
      maintenance.pageReads ??= PageReads(
        await deviceLocalStorage(storage),
        counts: counts,
      );
    } on Exception catch (_) {
      // The pass goes on without the list.
    }
  }

  /// "Try again" on pages that are kept from the engine.
  Future<void> retryPageReads(List<String> paths) async {
    if (paths.isEmpty) return;
    await PageReads(
      await deviceLocalStorage(storage),
      counts: false,
    ).retry(paths);
  }

  /// [deviceId] enables the cross-device cache: this device's notes are
  /// published to `_system/index/<deviceId>.json` after the scan, and a scan
  /// that has no usable local index seeds itself from the other devices'
  /// donors instead of re-querying Typst for every note. Omit it and the
  /// rebuild is purely local.
  ///
  /// [stale] overrides this instance's own pending set, for the worker isolate:
  /// it holds a different [Vault] than the one whose [saveNote] recorded the
  /// edits, so the caller passes the snapshot in and clears it via
  /// [clearStaleNotes] once the scan reports back.
  Future<VaultIndex> rebuildIndex({
    TypstInspector? inspector,
    bool force = false,
    String? deviceId,
    Set<String>? stale,
    void Function(int complete, int total)? onProgress,
    bool Function()? isCancelled,
    bool syntaxOnly = false,
  }) async {
    final staleNow = stale ?? Set<String>.of(_staleNotes);
    FlutterTypstInspector? ownedInspector;
    if (inspector == null && !syntaxOnly) {
      try {
        ownedInspector = await FlutterTypstInspector.create();
        inspector = ownedInspector;
      } catch (_) {
        // Native Typst is optional in unit tests; core safely falls back.
      }
    }
    if (inspector != null) await trackPageReads();
    final VaultIndex index;
    try {
      index = await maintenance.buildIndex(
        inspector: inspector,
        force: force,
        deviceId: deviceId,
        stale: staleNow,
        hashStale: pendingSyncWrites,
        onProgress: onProgress,
        isCancelled: isCancelled,
        syntaxOnly: syntaxOnly,
      );
    } finally {
      ownedInspector?.dispose();
    }
    // Only the paths this scan actually covered; a save landing mid-scan stays
    // queued for the next one. A no-op when `stale` came from outside — that
    // caller owns the clearing.
    _staleNotes.removeAll(staleNow);
    return index;
  }

  /// What the last donor load actually reused, for the status line.
  DonorReuse get donorReuse => maintenance.donorReuse;

  /// Why the last donor publish failed, or null if it succeeded.
  ///
  /// A device that stops publishing makes every peer recompile the whole vault
  /// from scratch. The store has recorded this since the failure stopped being
  /// swallowed silently; nothing read it, so the channel ended in a field.
  Object? get donorPublishError => maintenance.donorPublishError;

  Future<VaultIndex?> loadIndex() => loadVaultIndex(storage);

  final _allocatedNoteIds = <String>{};

  /// [knownIds] lets a caller creating several notes at once own the id
  /// namespace for the whole batch. Without it each call re-reads the on-disk
  /// index, which cannot know about the note written a millisecond ago — and
  /// since the slug drops every non-ASCII character, a run of Cyrillic titles
  /// collapses to the bare second-resolution timestamp and mints *the same id*
  /// every time. Ids chosen here are added back to the set, the way
  /// [nextTaskId] uses `reserved`.
  String allocateNoteId(
    String title, {
    DateTime? now,
    required Set<String> knownIds,
  }) {
    knownIds.addAll(_allocatedNoteIds);
    final id = reserveNoteId(_idPrefix(title, now ?? DateTime.now()), knownIds);
    _allocatedNoteIds.add(id);
    return id;
  }

  Future<String> nextNoteId(
    String title, {
    DateTime? now,
    Set<String>? knownIds,
  }) async => allocateNoteId(
    title,
    now: now,
    knownIds:
        knownIds ??
        (await loadIndex())?.notes.map((note) => note.id).toSet() ??
        <String>{},
  );

  String _idPrefix(String text, DateTime instant) {
    final stamp =
        '${instant.year.toString().padLeft(4, '0')}'
        '${instant.month.toString().padLeft(2, '0')}'
        '${instant.day.toString().padLeft(2, '0')}-'
        '${instant.hour.toString().padLeft(2, '0')}'
        '${instant.minute.toString().padLeft(2, '0')}'
        '${instant.second.toString().padLeft(2, '0')}';
    final slug = slugify(text);
    return slug.isEmpty ? stamp : '$stamp-$slug';
  }

  Future<String> nextTaskId(
    String text, {
    DateTime? now,
    Set<String> reserved = const {},
    Set<String>? knownIds,
  }) async {
    final base = _idPrefix(text, now ?? DateTime.now());
    final ids = {
      ...?knownIds ?? (await loadIndex())?.tasks.map((task) => task.id),
      ...reserved,
    };
    var id = base;
    var suffix = 2;
    while (ids.contains(id)) {
      id = '$base-${suffix++}';
    }
    return id;
  }

  String _historyPath(String path) =>
      '.anthorum/local-history/${sha256.convert(utf8.encode(path))}';

  /// Notes up to this size keep their text in the receipt, so sync can use
  /// it as the common base of a three-way merge.
  static const receiptTextLimit = 256 * 1024;

  /// Records [hash] as a text of [path] this device held. With [bytes] (the
  /// text itself, up to [receiptTextLimit]) the receipt also keeps the text,
  /// which [localRevisionBytes] gives back as a merge base.
  Future<void> rememberLocalRevision(
    String path,
    String hash, {
    List<int>? bytes,
  }) async {
    // Equal to our last upload (cursor) or any of the newest 32 local hashes is never a conflict.
    final directory = _historyPath(path);
    var stamp = DateTime.now().microsecondsSinceEpoch;
    for (final receipt in await storage.list(path: directory)) {
      if (_isNoReceipt(receipt)) continue;
      final previous = _receiptOrder(receipt);
      if (previous >= stamp) stamp = previous + 1;
    }
    final keep =
        bytes != null &&
        bytes.isNotEmpty &&
        bytes.length <= receiptTextLimit &&
        sha256.convert(bytes).toString() == hash;
    await storage.writeBytes(
      '$directory/$hash-$stamp',
      keep ? bytes : const <int>[],
    );
    await _pruneReceiptDirectory(directory);
  }

  /// Up to this size [rememberSyncedText] keeps a note.
  static const syncedTextLimit = 2 * 1024 * 1024;

  String _basePath(String path) => '${_historyPath(path)}/base';

  /// Keeps [bytes], the text of [path] that this device and another now both
  /// have, as the base of the next merge: one file per note, replaced at each
  /// sync. For what a receipt can't hold: a text that came from the other side
  /// is no text this device wrote ([hasLocalRevision] must not know it), and a
  /// long note would fill 32 receipts.
  Future<void> rememberSyncedText(String path, List<int> bytes) async {
    if (!path.endsWith('.typ') ||
        bytes.isEmpty ||
        bytes.length > syncedTextLimit) {
      return;
    }
    await storage.writeBytes(_basePath(path), bytes);
  }

  String _sharedPath(String path, String remote) =>
      '${_historyPath(path)}/shared-$remote';

  /// Keeps [text] as what this device and [remote] (a server or a paired
  /// device) both had of a list the app keeps, when sync knew of [after] before
  /// (null for nothing). Without it a thing removed here comes back from there.
  /// A text too long or broken is not kept, and the one before is no longer true.
  Future<void> rememberSharedList(
    String path,
    List<int> text, {
    required String remote,
    required String? after,
  }) async {
    final kept = _sharedPath(path, remote);
    try {
      if (text.length <= syncedTextLimit) {
        final json = jsonEncode({'after': after, 'text': utf8.decode(text)});
        return await storage.writeText(kept, json);
      }
    } on FormatException {
      // No text: it can't be joined either.
    }
    if (await storage.exists(kept)) await storage.delete(kept);
  }

  /// Deletes what [rememberSharedList] kept for [remote].
  static Future<void> forgetSharedLists(
    VaultStorage storage,
    String remote,
  ) async {
    const history = '.anthorum/local-history';
    if (!await storage.exists(history)) return;
    for (final entry in await storage.list(path: history, recursive: true)) {
      if (entry.path.endsWith('/shared-$remote')) {
        await storage.delete(entry.path);
      }
    }
  }

  Future<bool> knowsSharedList(String path, String remote) =>
      storage.exists(_sharedPath(path, remote));

  Future<({String? after, List<int> text})?> _readShared(
    String path,
    String remote,
  ) async {
    final kept = _sharedPath(path, remote);
    if (!await storage.exists(kept)) return null;
    try {
      if (jsonDecode(await storage.readText(kept)) case {
        'after': final String? after,
        'text': final String text,
      }) {
        return (after: after, text: utf8.encode(text));
      }
    } on FormatException {
      // Half written: as if nothing was kept.
    }
    return null;
  }

  /// The text kept by [rememberSharedList], when sync last knew of [hash]: that
  /// text itself, or the one after it when the app stopped before it was noted.
  Future<List<int>?> sharedList(
    String path,
    String? hash, {
    required String remote,
  }) async => switch (await _readShared(path, remote)) {
    (:final after, :final text)
        when after == hash || sha256.convert(text).toString() == hash =>
      text,
    _ => null,
  };

  /// Whether this device had another text of a list after [hash], the last that
  /// sync knows of: a list that is [hash] again was changed here since.
  Future<bool> sharedSince(
    String path,
    String hash, {
    required String remote,
  }) async => switch (await _readShared(path, remote)) {
    (:final after, :final text) =>
      after == hash && sha256.convert(text).toString() != hash,
    null => false,
  };

  String _receivedPath(String path) => '${_historyPath(path)}/received';

  /// Writes down that a paired device ([peerId]) gave this one the text of
  /// [path] with the sha256 [hash].
  Future<void> rememberReceived(String path, String hash, String peerId) =>
      storage.writeText(
        _receivedPath(path),
        jsonEncode({'sha256': hash, 'peerId': peerId}),
      );

  /// The paired device that gave this one the text [hash] of [path]; null when
  /// it came another way, was typed here, or was put back here later.
  Future<String?> receivedFrom(String path, String hash) async {
    if (!path.endsWith('.typ') || !await storage.exists(_receivedPath(path))) {
      return null;
    }
    try {
      final row = jsonDecode(await storage.readText(_receivedPath(path)));
      if (row case {
        'sha256': final String received,
        'peerId': final String peerId,
      } when received == hash && !await hasLocalRevision(path, hash)) {
        return peerId;
      }
    } on FormatException {
      // Not known: the person is asked, as before.
    }
    return null;
  }

  /// The hashes of the texts of [path] that were replaced or sent here after
  /// [time]. Each was on this device since then.
  Future<Set<String>> localRevisionsSince(String path, DateTime time) async => {
    for (final entry in await storage.list(path: _historyPath(path)))
      if (!entry.isDirectory &&
          !_isNoReceipt(entry) &&
          _receiptOrder(entry) >= time.microsecondsSinceEpoch)
        entry.path.split('/').last.split('-').first,
  };

  /// The base, the shared lists and the received mark stand beside the receipts.
  static bool _isNoReceipt(VaultStorageEntry entry) =>
      entry.path.endsWith('/base') ||
      entry.path.endsWith('/received') ||
      entry.path.contains('/shared-');

  /// The text of [path] whose sha256 is [hash], when a receipt of this
  /// device or [rememberSyncedText] kept it; null otherwise.
  Future<List<int>?> localRevisionBytes(String path, String hash) async {
    if (!path.endsWith('.typ')) return null;
    for (final entry in await storage.list(path: _historyPath(path))) {
      if (entry.isDirectory ||
          entry.path.split('/').last.split('-').first != hash) {
        continue;
      }
      final bytes = await storage.readBytes(entry.path);
      if (bytes.isNotEmpty && sha256.convert(bytes).toString() == hash) {
        return bytes;
      }
    }
    if (await storage.exists(_basePath(path))) {
      final bytes = await storage.readBytes(_basePath(path));
      if (sha256.convert(bytes).toString() == hash) return bytes;
    }
    return null;
  }

  Future<void> _pruneReceiptDirectory(String directory) async {
    final receipts =
        (await storage.list(path: directory))
            .where((entry) => !entry.isDirectory && !_isNoReceipt(entry))
            .toList()
          ..sort((a, b) {
            final compared = _receiptOrder(b).compareTo(_receiptOrder(a));
            return compared != 0 ? compared : b.path.compareTo(a.path);
          });
    final hashes = <String>{};
    for (final receipt in receipts) {
      final hash = receipt.path.split('/').last.split('-').first;
      if (hashes.contains(hash) || hashes.length == 32) {
        await storage.delete(receipt.path);
      } else {
        hashes.add(hash);
      }
    }
  }

  int _receiptOrder(VaultStorageEntry receipt) =>
      (receipt.path.split('/').last.contains('-')
          ? int.tryParse(receipt.path.split('-').last)
          : null) ??
      receipt.modified?.microsecondsSinceEpoch ??
      0;

  Future<void> pruneLocalRevisions(
    Iterable<String> cursorPaths, {
    Iterable<String> knownPaths = const [],
  }) async {
    final directories = await storage.list(path: '.anthorum/local-history');
    final retained = cursorPaths.map(_historyPath).toSet();
    final known = {
      for (final path in {...knownPaths, ...pendingSyncWrites})
        _historyPath(path): path,
    };
    var listed = false;
    for (final entry in directories) {
      if (!entry.isDirectory) continue;
      if (!retained.contains(entry.path)) {
        final path = known[entry.path];
        if (path != null) {
          if (await storage.exists(path)) retained.add(entry.path);
        } else if (!listed) {
          for (final local in await storage.list(recursive: true)) {
            // Lists too: what a stopped sync shared of one has no cursor yet.
            if (!local.isDirectory &&
                (local.path.endsWith('.typ') ||
                    local.path.startsWith('_system/'))) {
              retained.add(_historyPath(local.path));
            }
          }
          listed = true;
        }
      }
      if (retained.contains(entry.path)) {
        await _pruneReceiptDirectory(entry.path);
      } else {
        await storage.delete(entry.path);
      }
    }
  }

  /// Whether this device itself held [hash] as the text of [path]: a receipt
  /// written when a local save replaced it or when it was uploaded.
  ///
  /// Only receipts count. `_system/revisions` used to count too, for edits
  /// older than receipts (0.12.1), but those envelopes sync in from every
  /// device: a peer's newer text was found there, taken for this device's own
  /// earlier text, and overwritten by a stale local write (AU.1, 2026-12-10).
  Future<bool> hasLocalRevision(String path, String hash) async {
    if (!path.endsWith('.typ')) return false;
    for (final entry in await storage.list(path: _historyPath(path))) {
      if (!entry.isDirectory &&
          entry.path.split('/').last.split('-').first == hash) {
        return true;
      }
    }
    return false;
  }

  /// Whether [path] here had the text [hash] after the text [before]: both are
  /// among its receipts, in that order. What is here now then came after it.
  Future<bool> hadLocalRevisionAfter(
    String path,
    String hash,
    String before,
  ) async {
    if (!path.endsWith('.typ') || hash == before) return false;
    int? had, first;
    for (final entry in await storage.list(path: _historyPath(path))) {
      if (entry.isDirectory) continue;
      final name = entry.path.split('/').last.split('-').first;
      if (name == hash) had = max(had ?? 0, _receiptOrder(entry));
      if (name == before) first = max(first ?? 0, _receiptOrder(entry));
    }
    return had != null && first != null && had > first;
  }

  Future<void> saveNote(String path, String text) async {
    if (path.endsWith('.typ') && text.trim().isEmpty) {
      // Refusing the write protects a real note from being blanked. It also
      // used to strand the exact case that produced it: a stray character
      // typed into the Today editor materialises the daily file, and removing
      // that character then fails forever. The 2-byte file stays on disk with
      // nothing able to clean it up, and — because `dirty` only clears on a
      // successful save — the editor stays dirty, which in turn disables idle
      // maintenance and the midnight rollover. One keystroke, permanently.
      //
      // So: if what is on disk was never a real note, emptying it removes it.
      // Anything carrying a note header is real content and still refuses.
      if (await _isDisposableNote(path)) {
        await storage.delete(path);
        _staleNotes.add(path);
        _notePendingWrite(path);
        return;
      }
      throw ArgumentError('An Anthorum note cannot be empty');
    }
    if (path.endsWith('.typ') && await storage.exists(path)) {
      final previous = await storage.readBytes(path);
      await rememberLocalRevision(
        path,
        sha256.convert(previous).toString(),
        bytes: previous,
      );
    }
    final template = emptyDailyTemplate(path);
    if (template != null) {
      if (await storage.exists(path) &&
          !hasNoteHeader(await storage.readText(path))) {
        await snapshotNotes([path]);
      }
      if (!hasNoteHeader(text)) text = '$template$text';
    }
    await storage.writeText(path, withAnthorumImport(path, text));
    _staleNotes.add(path);
    _notePendingWrite(path);
  }

  /// Writes an older copy of [path] back, byte for byte, as an edit of this
  /// device, so it syncs like one. Unlike [saveNote] it adds nothing to the
  /// text and takes files that are not notes.
  Future<void> writeRestored(String path, List<int> bytes) async {
    if (path.endsWith('.typ') && await storage.exists(path)) {
      final previous = await storage.readBytes(path);
      await rememberLocalRevision(
        path,
        sha256.convert(previous).toString(),
        bytes: previous,
      );
    }
    await storage.writeBytes(path, bytes);
    _staleNotes.add(path);
    _notePendingWrite(path);
  }

  Future<void> deleteNote(String path) async {
    // Before too: a sync that lists the folder right after must know that the
    // app did this.
    _notePendingWrite(path);
    await storage.delete(path);
    _staleNotes.add(path);
    _notePendingWrite(path);
  }

  /// Whether the note at [path] holds nothing worth keeping: absent, blank, an
  /// untouched starter daily.
  /// Headerless dailies may contain lost captures. Unreadable is not disposable —
  /// never delete on the strength of a failed read.
  Future<bool> _isDisposableNote(String path) async {
    try {
      if (!await storage.exists(path)) return true;
      final source = await storage.readText(path);
      return source.trim().isEmpty || isPristineStarterNote(path, source);
    } catch (_) {
      return false;
    }
  }

  Future<String> readText(String path) async {
    final template = emptyDailyTemplate(path);
    if (template != null && !await storage.exists(path)) return template;
    return storage.readText(path);
  }

  Future<List<int>> readBytes(String path) => storage.readBytes(path);
  Future<bool> exists(String path) => storage.exists(path);
}

/// The folder a new page of [kind] goes to.
String pageFolder(String kind) => switch (kind) {
  'article' => 'articles',
  'screenshot' => 'screenshots',
  _ => 'notes',
};

/// The file name of a page without `.typ`.
String pageStem(String path) =>
    path.split('/').last.replaceFirst(RegExp(r'\.typ$'), '');

Directory defaultVaultDirectory(
  Directory appDocuments, {
  Map<String, String>? environment,
  bool? desktop,
}) {
  final env = environment ?? Platform.environment;
  final configured = env['ANTHORUM_VAULT_DIR']?.trim();
  if (configured != null && configured.isNotEmpty) return Directory(configured);

  final home = env['HOME'];
  if ((desktop ?? (Platform.isMacOS || Platform.isLinux)) && home != null) {
    final direct = Directory('$home/Nextcloud');
    if (direct.existsSync()) return _vaultIn(direct.path);

    final cloudStorage = Directory('$home/Library/CloudStorage');
    if (cloudStorage.existsSync()) {
      for (final entry in cloudStorage.listSync()) {
        if (entry is Directory &&
            entry.path.split('/').last.toLowerCase().contains('nextcloud')) {
          return _vaultIn(entry.path);
        }
      }
    }
  }

  return _vaultIn(appDocuments.path);
}

/// `Anthorum` for a new vault; a `TyLogVault` made before the rename stays.
Directory _vaultIn(String parent) {
  final legacy = Directory('$parent/TyLogVault');
  return legacy.existsSync() ? legacy : Directory('$parent/Anthorum');
}
