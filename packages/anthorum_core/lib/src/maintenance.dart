import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'index_donor.dart';
import 'models.dart';
import 'page_reads.dart';
import 'duplicate_ids.dart' show giveDuplicateIdsNewIds;
import 'graph_note_claims.dart' show NoteClaimsCache;
import 'scanner.dart';
import 'search_index.dart';
import 'storage.dart';
import 'validation.dart';
import 'vault.dart';

export 'vault.dart' show loadVaultIndex;

/// Whether [next], just built, must not replace [previous]: [previous] had at
/// least 10 notes and [next] has fewer than four fifths of them
/// (`next * 5 < previous * 4`). [previous] null is never held.
bool holdIndexPublish(VaultIndex? previous, VaultIndex next) =>
    previous != null &&
    previous.notesByPath.length >= 10 &&
    next.notesByPath.length * 5 < previous.notesByPath.length * 4;

/// Compare reused entries by identity and only serialize entries rebuilt by a scan.
bool sameIndexContents(VaultIndex previous, VaultIndex index) {
  bool sameList<T>(List<T> a, List<T> b, Object? Function(T) encode) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i]) &&
          jsonEncode(encode(a[i])) != jsonEncode(encode(b[i]))) {
        return false;
      }
    }
    return true;
  }

  return previous.version == index.version &&
      previous.queryVersion == index.queryVersion &&
      // Not kept, a stamp would make every later scan do its work again.
      previous.synonymsStamp == index.synonymsStamp &&
      jsonEncode(previous.supportStamps) == jsonEncode(index.supportStamps) &&
      previous.notesByPath.length == index.notesByPath.length &&
      index.notesByPath.entries.every((entry) {
        final before = previous.notesByPath[entry.key];
        return identical(before, entry.value) ||
            (before != null && jsonEncode(before) == jsonEncode(entry.value));
      }) &&
      sameList(previous.tasks, index.tasks, (task) => task) &&
      sameList(previous.problems, index.problems, (problem) => problem) &&
      sameList(previous.issues, index.issues, (issue) => issue) &&
      previous.issueLines.length == index.issueLines.length &&
      index.issueLines.entries.every((entry) {
        final before = previous.issueLines[entry.key];
        return before != null && sameList(before, entry.value, (line) => line);
      });
}

/// How often the app, which runs pass after pass, saves the index and the
/// shared copy of it. Everyone else saves at once.
const appIndexSaveEvery = Duration(minutes: 5);
const appDonorSaveEvery = Duration(minutes: 15);

/// The app saves a waiting index sooner when no pass ran for this long.
const appIndexSaveIdle = Duration(minutes: 1);

/// Quitting waits only a few seconds: an index that takes longer than this to
/// save is left to the next start.
const appIndexSaveOnClose = Duration(seconds: 1);

/// Everything a vault needs done after its files change, in one place.
///
/// Four processes write this vault — the UI isolate, the worker isolate, the
/// Android background service and the CLI — and each grew its own version of
/// the same routine. That is not a tidiness problem: the most frequent bug
/// shape in this codebase is a fix landing in one of the four and being
/// invisible in the other three. The identity guard that stops a no-op scan
/// rewriting twelve megabytes of gzip lived only in the worker for months; the
/// orphan sweep only in the UI, which is the process *least* likely to be
/// killed mid-write; the donor load only in the app, so the CLI — running on
/// the one machine fast enough to index in seconds — recompiled everything
/// every time and consumed nothing its peers had published.
///
/// So the routine lives here, and the genuine differences are parameters. A
/// stream rather than a future because the order matters and one step must not
/// gate another: the index is published the moment it exists, before validation
/// and the search build, which on a SAF vault read thousands of files and would
/// otherwise keep the Journal empty for minutes after the data was ready.
sealed class VaultMaintenanceEvent {
  const VaultMaintenanceEvent();
}

class MaintenanceProgress extends VaultMaintenanceEvent {
  const MaintenanceProgress(this.complete, this.total);

  final int complete;
  final int total;
}

/// The scan's result, emitted once the index is saved and donated, or queued for
/// a later save ([VaultMaintenance.indexSaveEvery]).
class MaintenanceIndexed extends VaultMaintenanceEvent {
  const MaintenanceIndexed(
    this.index, {
    required this.donorReuse,
    this.donorPublishError,
    this.parsedNotes = 0,
    this.durationMs = 0,
  });

  final VaultIndex index;
  final int parsedNotes;
  final int durationMs;

  /// What this scan took from other devices' donors.
  final DonorReuse donorReuse;

  /// Why this device could not share its own index, if it could not.
  final Object? donorPublishError;
}

class MaintenanceValidated extends VaultMaintenanceEvent {
  const MaintenanceValidated(this.report);

  final PkmsValidationReport report;
}

class MaintenanceSearchBuilt extends VaultMaintenanceEvent {
  const MaintenanceSearchBuilt(this.search, {required this.written});

  final PkmsSearchIndex search;

  /// Whether this stage wrote the cache, rather than deferring or skipping it.
  final bool written;
}

class MaintenanceSwept extends VaultMaintenanceEvent {
  const MaintenanceSwept(this.deleted);

  final int deleted;
}

/// Holds the caches that make a repeat pass cheap, so it is created once per
/// process and reused — not per call.
class VaultMaintenance {
  VaultMaintenance(
    this.storage, {
    bool? publishDonor,
    this.indexSaveEvery = Duration.zero,
    this.donorSaveEvery = Duration.zero,
    this.indexSaveIdle,
  }) : publishDonor = publishDonor ?? !(Platform.isAndroid || Platform.isIOS);

  /// The shortest time between two saves of the index by passes that are not
  /// forced; zero saves in every pass that changed it. [flushIndex] saves now.
  final Duration indexSaveEvery;

  /// The same for this device's shared copy in `_system/index/`.
  final Duration donorSaveEvery;

  /// Saves a waiting index before [indexSaveEvery] is over, when no pass ended
  /// for this long.
  final Duration? indexSaveIdle;

  final bool publishDonor;
  int parsedNotes = 0;
  int durationMs = 0;

  final VaultStorage storage;

  late final IndexDonorStore donors = IndexDonorStore(storage);

  /// The index this instance built last, saved or waiting in [_unsavedIndex],
  /// so the next pass never re-reads and re-decodes it.
  VaultIndex? _lastBuiltIndex;
  bool _indexPublishHeld = false;

  /// sha256 of the last index bytes written, so a pass that re-derives
  /// identical bytes skips the multi-megabyte rewrite.
  String? _lastIndexDigest;

  VaultIndex? _unsavedIndex;
  DateTime? _lastIndexSave;
  Duration _lastIndexSaveTook = Duration.zero;
  DateTime? _lastPass;

  /// Dirty markers of writes [_lastBuiltIndex] holds. They are deleted only
  /// once it is on disk: a process killed before that reads them again.
  final Set<String> _coveredMarkers = {};

  ({String deviceId, VaultIndex index, VaultIndex? previous})? _unsharedDonor;
  VaultIndex? _sharedIndex;
  DateTime? _lastDonorSave;

  Timer? _saveTimer;
  Future<void> _saving = Future.value();

  /// The search index this instance built last, so a warm pass skips the
  /// gzip-decode/jsonDecode round trip through disk.
  PkmsSearchIndex? _lastSearch;

  bool _searchDirty = false;
  bool _searchWritten = false;
  DateTime? _lastSearchWrite;
  Future<void>? _searchFlush;
  final Map<String, int> stageMillis = {};

  /// Each note's claims between scans (graph format GF.3c): a save resolves
  /// only the links of the notes it changed.
  final NoteClaimsCache claimsCache = NoteClaimsCache();

  /// The scan's support files, so a repeat pass reads only the changed ones.
  final SupportFilesCache supportFiles = SupportFilesCache();

  /// Set by the app before a pass that reads pages with the engine; null keeps
  /// no note (the command line).
  PageReads? pageReads;

  Future<PkmsSearchIndex> loadSearch() async {
    if (_lastSearch != null) return _lastSearch!;
    _lastSearchWrite =
        (await storage.stat(AnthorumVaultPaths.searchIndex))?.modified ??
        DateTime.now();
    try {
      return _lastSearch = await PkmsSearchIndex.loadStorage(
        storage,
        AnthorumVaultPaths.searchIndex,
      );
    } on FormatException {
      await storage.delete(AnthorumVaultPaths.searchIndex);
      return _lastSearch = PkmsSearchIndex.empty();
    }
  }

  /// Whether the on-disk cache is a search index this build can consume.
  Future<bool> hasValidSearchFile() async {
    if (!await storage.exists(AnthorumVaultPaths.searchIndex)) return false;
    try {
      final packed = await storage.readBytes(AnthorumVaultPaths.searchIndex);
      // The head only: unpacking and decoding the whole file for two numbers
      // took as long as a third of the load itself. loadSearch deletes a file
      // whose body is corrupt.
      final head = searchFileHead(packed);
      if (head != null) {
        return PkmsSearchIndex.canLoad(head.version) &&
            head.indexVersion == kVaultIndexVersion;
      }
      final json = jsonDecode(utf8.decode(gzip.decode(packed))) as Map;
      return PkmsSearchIndex.canLoad(json['version']) &&
          json['indexVersion'] == kVaultIndexVersion;
    } catch (_) {
      return false;
    }
  }

  /// The two version numbers that open a packed search file, read from its
  /// first bytes. Null when the file does not begin with them.
  static ({int version, int indexVersion})? searchFileHead(List<int> packed) {
    final out = BytesBuilder(copy: false);
    // Never closed: the rest of the file is not given to it.
    gzip.decoder
        .startChunkedConversion(_Bytes(out))
        .add(packed.length > 2048 ? packed.sublist(0, 2048) : packed);
    final bytes = out.takeBytes();
    final match = _searchHead.firstMatch(
      latin1.decode(bytes.length > 80 ? bytes.sublist(0, 80) : bytes),
    );
    if (match == null) return null;
    return (
      version: int.parse(match.group(1)!),
      indexVersion: int.parse(match.group(2)!),
    );
  }

  static final _searchHead = RegExp(
    r'^\{"version":(\d+),"indexVersion":(\d+),',
  );

  Future<PkmsSearchIndex> buildSearch(
    VaultIndex index, {
    bool rebuildSearch = false,
    bool flush = true,
    bool Function()? isCancelled,
  }) async {
    _searchWritten = false;
    final timer = Stopwatch()..start();
    final cached = rebuildSearch ? _lastSearch : await loadSearch();
    stageMillis['load-search'] = timer.elapsedMilliseconds;
    timer.reset();
    final search = await PkmsSearchIndex.buildStorage(
      storage,
      index,
      previous: rebuildSearch ? null : cached,
      isCancelled: isCancelled,
    );
    stageMillis['build-search'] = timer.elapsedMilliseconds;
    if (isCancelled?.call() ?? false) throw const IndexBuildCancelled();
    _lastSearch = search;
    timer.reset();
    final missing = !await storage.exists(AnthorumVaultPaths.searchIndex);
    _searchDirty |= !identical(search, cached) || missing;
    // [flush] false: the caller writes the file when nobody waits for it.
    if (flush &&
        (rebuildSearch ||
            missing ||
            DateTime.now().difference(_lastSearchWrite!) >=
                const Duration(minutes: 5))) {
      await flushSearch();
    }
    stageMillis['write-search'] = timer.elapsedMilliseconds;
    if (isCancelled?.call() ?? false) throw const IndexBuildCancelled();
    return search;
  }

  /// The file is a cache: stale/missing documents are re-derived on launch.
  /// Keep dirty state on failure, and serialize lifecycle flushes.
  Future<void> flushSearch() async {
    final pending = _searchFlush;
    if (pending != null) {
      await pending;
      return flushSearch();
    }
    if (!_searchDirty) return;
    final search = _lastSearch!;
    final write = search.saveStorage(storage, AnthorumVaultPaths.searchIndex);
    _searchFlush = write;
    try {
      await write;
      _searchWritten = true;
      _lastSearchWrite = DateTime.now();
      if (identical(search, _lastSearch)) _searchDirty = false;
    } finally {
      _searchFlush = null;
    }
  }

  /// Release the derived search cache after a background warm build.
  bool discardSearch() {
    if (_searchDirty) return false;
    _lastSearch = null;
    _lastSearchWrite = null;
    return true;
  }

  /// When this instance last swept, so a long-lived process does not walk the
  /// whole vault on every incremental refresh.
  DateTime? _lastSweep;

  /// How often the sweep is worth running. Not a guess: a `.tmp` is only
  /// removable once it is [orphanTempGrace] old, so a second sweep inside that
  /// window cannot find anything the first one left. It costs a full recursive
  /// listing — 22 s on an A24 without the SAF listing cache — and the worker
  /// refreshes many times an hour.
  static const sweepInterval = orphanTempGrace;

  /// What the last donor load actually reused, for the status line.
  DonorReuse get donorReuse => donors.lastReuse;

  /// True after a [buildIndex] that was held by [holdIndexPublish]; false after any build that published.
  bool get indexPublishHeld => _indexPublishHeld;

  /// Why the last donor publish failed, or null if it succeeded.
  Object? get donorPublishError => donors.lastPublishError;

  VaultIndex? get lastBuiltIndex => _lastBuiltIndex;

  /// Scan and write the local index. Consumers reuse donors younger than 24 h;
  /// publishers accept donors up to 14 days old and share their own shard.
  Future<VaultIndex> buildIndex({
    List<VaultStorageEntry>? entries,
    int? scanStartedAt,
    TypstInspector? inspector,
    bool force = false,
    String? deviceId,
    Set<String> stale = const {},
    Set<String>? hashStale,
    void Function(int complete, int total)? onProgress,
    bool Function()? isCancelled,
    bool syntaxOnly = false,
    Set<String> keepIds = const {},
  }) async {
    final scanStarted = scanStartedAt ?? DateTime.now().microsecondsSinceEpoch;
    final timer = Stopwatch()..start();
    final stage = Stopwatch()..start();
    if (entries == null) {
      entries = await storage.list(recursive: true);
      stageMillis['list-stat'] = stage.elapsedMilliseconds;
    }
    stage.reset();
    final dirtyMarkers = <String, String>{};
    final committedMarkers = <String>[];
    for (final entry in entries) {
      if (!entry.isDirectory &&
          entry.path.startsWith('$indexDirtyPath/') &&
          // A stop in the middle of a write leaves its temporary file here.
          entry.path.endsWith('.json') &&
          // Already in the last built index, only not saved yet.
          !_coveredMarkers.contains(entry.path)) {
        String markerText;
        try {
          markerText = await storage.readText(entry.path);
        } catch (_) {
          if (!await storage.exists(entry.path)) continue;
          rethrow;
        }
        final Object? marker;
        try {
          marker = jsonDecode(markerText);
          dirtyMarkers[entry.path] = marker is String
              ? marker
              : (marker as Map)['path'] as String;
        } catch (_) {
          // Nobody can say which note it meant, so all are read again. It must
          // not stop this scan and every later one.
          force = true;
          committedMarkers.add(entry.path);
          continue;
        }
        if (marker is Map &&
            marker['committedAt'] is int &&
            (marker['committedAt'] as int) < scanStarted) {
          committedMarkers.add(entry.path);
        } else if (_markerMicros(entry.path) case final written?
            when written < scanStarted - _abandonedMarkerAge.inMicroseconds) {
          // A write killed before its commit left this marker for good, and
          // one note was re-parsed and the index re-encoded on every launch
          // (P30). This scan re-reads the file, which is all it asked for.
          committedMarkers.add(entry.path);
        }
      }
    }
    stageMillis['dirty-markers'] = stage.elapsedMilliseconds;
    stage.reset();
    final hashStaleNow = {...stale, ...?hashStale, ...dirtyMarkers.values};
    final knownHashesNow = await _syncedHashes(storage, entries, hashStaleNow);
    stageMillis['sync-receipts'] = stage.elapsedMilliseconds;
    stage.reset();
    final staleNow = {...stale, ...hashStaleNow};
    parsedNotes = 0;
    final previous = _lastBuiltIndex ?? await loadVaultIndex(storage);
    stageMillis['load-index'] = stage.elapsedMilliseconds;
    stage.reset();
    // Only *our own* last index says anything about what our donor holds; a
    // peer's donated index does not, so it must not suppress a republish.
    final ownPrevious = previous?.version == kVaultIndexVersion
        ? previous
        : null;
    final donor = await donors.load(
      deviceId,
      maxAge: publishDonor
          ? IndexDonorStore.readableDonorAge
          : IndexDonorStore.freshDonorAge,
      // Another version is read again from the donor, whatever changed.
      unless: force || ownPrevious == null
          ? null
          : (notes) => _nothingToAdopt(
              notes,
              entries!,
              ownPrevious,
              staleNow,
              knownHashesNow,
            ),
    );
    stageMillis['donor-load'] = stage.elapsedMilliseconds;
    stage.reset();
    var reusedNotes = 0;
    var reusedTasks = 0;
    Future<VaultIndex> scan(
      VaultIndex? previous,
      Set<String> stale, {
      bool force = false,
      Map<String, String>? knownHashes,
    }) => scanVaultStorage(
      storage,
      entries: entries,
      stageMillis: stageMillis,
      inspector: inspector,
      previous: previous,
      donor: publishDonor && force ? null : donor,
      knownHashes: knownHashes ?? knownHashesNow,
      onParsed: () => parsedNotes++,
      onDonorReused: (tasks) {
        reusedNotes++;
        reusedTasks += tasks;
      },
      force: force,
      claimsCache: claimsCache,
      supportFiles: supportFiles,
      pageReads: pageReads,
      stale: stale,
      onProgress: onProgress,
      isCancelled: isCancelled,
      syntaxOnly: syntaxOnly,
    );
    var index = await scan(previous, staleNow, force: force);
    // A note that arrived with another note's id gets its own (GF.3c); the
    // notes it rewrote are read again.
    if (!syntaxOnly) {
      final renamed = await giveDuplicateIdsNewIds(
        storage,
        index,
        keep: keepIds,
      );
      if (renamed.isNotEmpty) {
        index = await scan(
          index,
          renamed.toSet(),
          knownHashes: {...knownHashesNow}
            ..removeWhere((path, _) => renamed.contains(path)),
        );
      }
    }
    stageMillis['scan'] =
        stage.elapsedMilliseconds -
        (stageMillis['support-files'] ?? 0) -
        (stageMillis['support-publish'] ?? 0) -
        (stageMillis['recover-writes'] ?? 0) -
        (stageMillis['tag-synonyms'] ?? 0) -
        (stageMillis['scan-prepare'] ?? 0) -
        (stageMillis['scan-finalize'] ?? 0) -
        (stageMillis['note-hash'] ?? 0) -
        (stageMillis['note-parse'] ?? 0);
    stage.reset();
    // A cold worker has a disk index but no _lastBuiltIndex. Comparing only
    // the latter re-encoded/gzipped the cache on the P30's 9–10 s fresh scan.
    // Identity includes metadata upgrades and fingerprint changes; content
    // hashes alone would hide those even when the note bytes stayed equal.
    final unchanged =
        previous != null &&
        sameIndexContents(previous, index) &&
        await storage.exists(AnthorumVaultPaths.index);
    if (unchanged) index = previous;
    _indexPublishHeld =
        !force && !unchanged && holdIndexPublish(previous, index);
    if (_indexPublishHeld) index = previous!;
    stageMillis['index-check'] = stage.elapsedMilliseconds;
    stage.reset();
    stageMillis['encode-index'] = 0;
    stageMillis['write-index'] = 0;
    // Before any save: the next pass must compare with this index even if
    // writing it fails, because its markers are not read again.
    _lastBuiltIndex = index;
    if (!_indexPublishHeld) {
      if (!unchanged) _unsavedIndex = index;
      _coveredMarkers.addAll(committedMarkers);
    }
    await _saveIndex(
      now:
          force ||
          _due(_lastIndexSave, indexSaveEvery) ||
          !await storage.exists(AnthorumVaultPaths.index),
      timings: stageMillis,
    );
    stage.reset();
    // A syntax-only index holds 'deferred' source parses: peers must not adopt
    // them, so the donor waits for the next full scan.
    if (!_indexPublishHeld &&
        !syntaxOnly &&
        publishDonor &&
        deviceId != null &&
        deviceId.isNotEmpty) {
      _unsharedDonor = (
        deviceId: deviceId,
        index: index,
        previous: ownPrevious,
      );
      if (force || _due(_lastDonorSave, donorSaveEvery)) await _saveDonor();
    }
    stageMillis['donor-publish'] = stage.elapsedMilliseconds;
    _lastPass = DateTime.now();
    _scheduleSave();
    donors.lastReuse = DonorReuse(
      notes: reusedNotes,
      tasks: reusedTasks,
      devices: reusedNotes > 0 ? 1 : 0,
      skipped: donors.lastReuse.skipped,
    );
    durationMs = timer.elapsedMilliseconds;
    return index;
  }

  /// Whether this scan would take nothing from a donor with [notes]: each file
  /// holds other bytes than the donor's, or [previous] has read the same bytes
  /// as well as the donor did.
  Future<bool> _nothingToAdopt(
    DonorNotes notes,
    List<VaultStorageEntry> entries,
    VaultIndex previous,
    Set<String> stale,
    Map<String, String> knownHashes,
  ) async {
    for (final entry in entries) {
      final theirs = notes[entry.path];
      if (theirs == null || entry.isDirectory) continue;
      final ours = previous.notesByPath[entry.path];
      final untouched =
          ours != null &&
          !stale.contains(entry.path) &&
          ours.fingerprint == noteFingerprint(entry);
      final String hash;
      try {
        hash =
            knownHashes[entry.path] ??
            (untouched ? ours.contentHash : null) ??
            await storage.hash(entry.path);
      } on FileSystemException {
        // Gone or not readable since the listing: the scan decides.
        return false;
      }
      if (hash != theirs.hash) continue;
      if (ours?.contentHash != hash ||
          ours!.metadataSource != 'typst-query' &&
              ours.metadataSource != theirs.source) {
        return false;
      }
    }
    return true;
  }

  static bool _due(DateTime? last, Duration every) =>
      last == null || DateTime.now().difference(last) >= every;

  /// Saves whatever a pass left for later: on closing the vault or leaving
  /// the app.
  ///
  /// With [within], nothing is saved when the last save took longer: the
  /// process is about to end and would be stopped halfway. The dirty markers
  /// stay, so the next start reads the changed notes again, as after a kill.
  Future<void> flushIndex({Duration? within}) async {
    _saveTimer?.cancel();
    if (within != null && _lastIndexSaveTook > within) return;
    try {
      await _saveIndex(now: true);
      await _saveDonor();
    } finally {
      _scheduleSave();
    }
  }

  /// One save at a time: a timer or a flush can arrive during a pass.
  Future<void> _serialized(Future<void> Function() save) {
    final run = _saving.then((_) => save());
    _saving = run.then((_) {}, onError: (Object _) {});
    return run;
  }

  /// Writes the unsaved index when [now], then deletes the markers it covers.
  /// With nothing unsaved the markers go at once.
  Future<void> _saveIndex({required bool now, Map<String, int>? timings}) =>
      _serialized(() async {
        final index = _unsavedIndex;
        if (index != null && !now) return;
        final markers = _coveredMarkers.toList();
        final timer = Stopwatch()..start();
        final took = Stopwatch()..start();
        if (index != null) {
          final (bytes: encoded, :digest) = await packVaultIndex(index);
          timings?['encode-index'] = timer.elapsedMilliseconds;
          timer.reset();
          if (digest != _lastIndexDigest ||
              !await storage.exists(AnthorumVaultPaths.index)) {
            await storage.writeBytes(AnthorumVaultPaths.index, encoded);
            _lastIndexDigest = digest;
          }
          _lastIndexSave = DateTime.now();
          _lastIndexSaveTook = took.elapsed;
          if (identical(index, _unsavedIndex)) _unsavedIndex = null;
          timings?['write-index'] = timer.elapsedMilliseconds;
        }
        timer.reset();
        for (final marker in markers) {
          try {
            await storage.delete(marker);
          } catch (_) {
            if (await storage.exists(marker)) rethrow;
          }
          _coveredMarkers.remove(marker);
        }
        timings?['delete-markers'] = timer.elapsedMilliseconds;
      });

  Future<void> _saveDonor() => _serialized(() async {
    final donor = _unsharedDonor;
    if (donor == null) return;
    await donors.publish(
      donor.deviceId,
      donor.index,
      previous: _sharedIndex ?? donor.previous,
    );
    _lastDonorSave = DateTime.now();
    // A failed publish stays queued.
    if (donors.lastPublishError != null) return;
    _sharedIndex = donor.index;
    if (identical(donor.index, _unsharedDonor?.index)) _unsharedDonor = null;
  });

  /// When the waiting index is to be saved: [indexSaveEvery] after the last
  /// save, or sooner once passes have paused for [indexSaveIdle].
  DateTime _indexSaveAt() {
    final due = (_lastIndexSave ?? DateTime.now()).add(indexSaveEvery);
    final idle = indexSaveIdle;
    final pass = _lastPass;
    if (idle == null || pass == null) return due;
    final quiet = pass.add(idle);
    return quiet.isBefore(due) ? quiet : due;
  }

  /// Saves what is left when its time comes, though no further pass runs.
  void _scheduleSave() {
    _saveTimer?.cancel();
    final now = DateTime.now();
    final waits = [
      if (_unsavedIndex != null && indexSaveEvery > Duration.zero)
        (_indexSaveAt(), indexSaveEvery),
      if (_unsharedDonor != null && donorSaveEvery > Duration.zero)
        ((_lastDonorSave ?? now).add(donorSaveEvery), donorSaveEvery),
    ];
    Duration? soonest;
    for (final (at, every) in waits) {
      var wait = at.difference(now);
      // Overdue means the last try failed: wait a full turn, not a busy loop.
      if (wait <= Duration.zero) wait = every;
      if (soonest == null || wait < soonest) soonest = wait;
    }
    if (soonest == null) return;
    // Timer drops the part of a millisecond and would fire just before the
    // time: nothing saved, then overdue, so a full turn of waiting.
    _saveTimer = Timer(soonest + const Duration(milliseconds: 1), () async {
      try {
        if (!_indexSaveAt().isAfter(DateTime.now())) {
          await _saveIndex(now: true);
        }
        if (_due(_lastDonorSave, donorSaveEvery)) await _saveDonor();
      } catch (_) {
        // Still queued: the next pass, flush or turn retries.
      }
      _scheduleSave();
    });
  }

  /// The whole routine: index, validate, search, sweep.
  ///
  /// Every step after the index is opt-out rather than opt-in, so a new context
  /// gets the complete pass by default and has to say what it is dropping. The
  /// four that existed before this each opted *in*, one step at a time, and
  /// between them managed to skip every step at least once.
  ///
  /// [syntaxOnly] skips every Typst compile (battery mode on phones): changed
  /// notes are parsed from source and re-queried by the next full scan.
  ///
  /// [extraProblems] is for validation this package cannot do — task recurrence
  /// rules are parsed with `rrule`, which lives in the app layer — and for a
  /// context reporting its own degradations (a dead Typst engine) through the
  /// same list.
  Stream<VaultMaintenanceEvent> run({
    TypstInspector? inspector,
    bool force = false,
    String? deviceId,
    Set<String> stale = const {},
    Set<String>? hashStale,
    bool Function()? isCancelled,
    bool validate = true,
    bool buildSearch = true,
    bool flushSearchOnFinish = false,
    bool sweep = true,
    bool syntaxOnly = false,
    List<PkmsProblem> Function(VaultIndex index)? extraProblems,

    /// Paths whose shared id stays as it is.
    Set<String> keepIds = const {},
  }) {
    final out = StreamController<VaultMaintenanceEvent>();
    out.onListen = () async {
      Object? failure;
      StackTrace? failureStack;
      try {
        stageMillis
          ..clear()
          ..addAll({
            'support-files': 0,
            'validate': 0,
            'load-search': 0,
            'build-search': 0,
            'write-search': 0,
          });
        final scanStarted = DateTime.now().microsecondsSinceEpoch;
        final timer = Stopwatch()..start();
        // A view, not a copy: a copy is one array of the whole vault again
        // (see ChunkedList).
        final entries = UnmodifiableListView<VaultStorageEntry>(
          await storage.list(recursive: true),
        );
        stageMillis['list-stat'] = timer.elapsedMilliseconds;
        final index = await buildIndex(
          entries: entries,
          scanStartedAt: scanStarted,
          inspector: inspector,
          force: force,
          deviceId: deviceId,
          stale: stale,
          hashStale: hashStale,
          onProgress: (complete, total) {
            if (!out.isClosed) out.add(MaintenanceProgress(complete, total));
          },
          isCancelled: isCancelled,
          syntaxOnly: syntaxOnly,
          keepIds: keepIds,
        );
        const scanStages = [
          'list-stat',
          'dirty-markers',
          'sync-receipts',
          'load-index',
          'donor-load',
          'support-files',
          'support-publish',
          'recover-writes',
          'tag-synonyms',
          'scan-prepare',
          'scan-finalize',
          'note-hash',
          'note-parse',
          'scan',
          'index-check',
          'encode-index',
          'write-index',
          'delete-markers',
          'donor-publish',
        ];
        final scanDuration = timer.elapsedMilliseconds;
        stageMillis['other'] =
            scanDuration -
            scanStages.fold<int>(
              0,
              (sum, key) => sum + (stageMillis[key] ?? 0),
            );
        out.add(
          MaintenanceIndexed(
            index,
            donorReuse: donorReuse,
            parsedNotes: parsedNotes,
            durationMs: scanDuration,
            donorPublishError: donorPublishError,
          ),
        );
        if (isCancelled?.call() ?? false) throw const IndexBuildCancelled();

        if (validate) {
          final validateTimer = Stopwatch()..start();
          final report = await validatePkmsStorage(
            storage,
            index,
            entries: entries,
            isCancelled: isCancelled,
          );
          if (isCancelled?.call() ?? false) throw const IndexBuildCancelled();
          report.problems.addAll(extraProblems?.call(index) ?? const []);
          report.problems.addAll(donorProblems(index));
          stageMillis['validate'] = validateTimer.elapsedMilliseconds;
          out.add(MaintenanceValidated(report));
        }

        if (buildSearch) {
          final search = await this.buildSearch(
            index,
            rebuildSearch: force,
            isCancelled: isCancelled,
          );
          out.add(MaintenanceSearchBuilt(search, written: _searchWritten));
        }

        if (isCancelled?.call() ?? false) throw const IndexBuildCancelled();
        final lastSweep = _lastSweep;
        if (sweep &&
            (lastSweep == null ||
                DateTime.now().difference(lastSweep) >= sweepInterval)) {
          _lastSweep = DateTime.now();
          out.add(
            MaintenanceSwept(
              await sweepVaultLeftovers(storage, entries: entries),
            ),
          );
          if (isCancelled?.call() ?? false) throw const IndexBuildCancelled();
        }
      } catch (error, stack) {
        failure = error;
        failureStack = stack;
      } finally {
        try {
          if (flushSearchOnFinish) {
            final timer = Stopwatch()..start();
            await flushSearch();
            stageMillis['write-search'] =
                (stageMillis['write-search'] ?? 0) + timer.elapsedMilliseconds;
          }
        } catch (error, stack) {
          failure ??= error;
          failureStack ??= stack;
        }
        // Short-lived consumers may exit as soon as the stream reports an error.
        if (failure != null) out.addError(failure, failureStack);
        await out.close();
      }
    };
    return out.stream;
  }

  /// Problems about the donor mechanism itself — the channel by which one
  /// device saves every other device a full recompile.
  List<PkmsProblem> donorProblems(VaultIndex index) {
    final problems = <PkmsProblem>[];
    if (_indexPublishHeld) {
      problems.add(
        PkmsProblem(
          code: 'index-publish-held',
          severity: PkmsSeverity.warning,
          subject: AnthorumVaultPaths.index,
          message:
              'The last scan found far fewer pages than before, so the saved index was kept.',
          fix:
              'Check that the vault folder is fully synced and mounted; a deliberate mass delete is accepted by a forced rebuild.',
        ),
      );
    }
    final publishError = donorPublishError;
    if (publishError != null) {
      problems.add(
        PkmsProblem(
          code: 'donor-publish-failed',
          severity: PkmsSeverity.warning,
          subject: AnthorumVaultPaths.indexDonors,
          message:
              'This device could not share its index with your other devices, '
              'so they will each rebuild it from scratch.',
          fix:
              'Usually a full disk or a vault folder this app cannot write to. '
              'Check free space and the folder permission.',
          detail: '$publishError',
        ),
      );
    }
    final reuse = donorReuse;
    // Only when *nothing* was usable. A fleet mid-upgrade always has some
    // skipped donors while peers catch up, and that is a healthy, self-healing
    // state — raising it every scan for a week would be noise, and validation's
    // summary puts warnings in the status line.
    if (reuse.skipped > 0 && reuse.devices == 0) {
      problems.add(
        PkmsProblem(
          code: 'donor-skipped',
          severity: PkmsSeverity.info,
          subject: AnthorumVaultPaths.indexDonors,
          message:
              'None of your other devices shared a usable index, so this one '
              'rebuilt everything itself.',
          fix:
              'Normal right after an update — it clears once the other devices '
              'reindex. Persisting means their format never caught up.',
          detail: 'skipped ${reuse.skipped} donor(s)',
        ),
      );
    }
    return problems;
  }
}

// ── Leftovers ────────────────────────────────────────────────────────────────

/// Deletes what interrupted writes and SAF rename collisions leave behind:
/// `.backup` orphans, forked vault locks, and `.tmp` files old enough to prove
/// no write is still using them.
///
/// Returns how many it removed. Every item is attempted on its own — one locked
/// file used to abort the whole pass through a single `catch (_)` around the
/// loop, so an unlucky third file out of 11,610 meant nothing after it was ever
/// swept, silently, on every open forever.
Future<int> sweepVaultLeftovers(
  VaultStorage storage, {
  List<VaultStorageEntry>? entries,
}) async {
  final tempCutoff = DateTime.now().subtract(orphanTempGrace);
  var deleted = 0;
  List<VaultStorageEntry> items;
  try {
    items = entries ?? await storage.list(recursive: true);
  } catch (_) {
    return 0;
  }
  for (final item in items) {
    if (item.isDirectory) continue;
    final backup =
        isSafBackupPath(item.path) || isForkedVaultLockPath(item.path);
    // An unknown mtime is never old enough.
    final modified = item.modified;
    final staleTemp =
        isOrphanedTempPath(item.path) &&
        modified != null &&
        modified.isBefore(tempCutoff);
    if (!backup && !staleTemp) continue;
    try {
      final copy = _safWriteCopy.firstMatch(item.path);
      if (copy != null &&
          !await storage.exists(
            item.path.substring(0, copy.start) +
                copy.group(1)! +
                copy.group(2)!,
          )) {
        continue; // The scanner must recover this copy first.
      }
      await storage.delete(item.path);
      deleted++;
    } catch (_) {
      // This one is in use or gone; the rest of the sweep still runs.
    }
  }
  return deleted;
}

/// Orphan of an interrupted SAF atomic replace: `.<name>.tylog-<nanos>.backup`.
bool isSafBackupPath(String path) {
  final name = path.split('/').last;
  return name.startsWith('.') &&
      name.endsWith('.backup') &&
      name.contains('.tylog-');
}

/// A temp file from an interrupted atomic write: `<name>.<nanos>.tmp`.
bool isOrphanedTempPath(String path) =>
    _orphanTempPattern.hasMatch(path.split('/').last);

final _safWriteCopy = RegExp(r'(^|/)\.(.+)\.tylog-\d+\.(tmp|backup)$');

final RegExp _orphanTempPattern = RegExp(r'\.(?:tylog-)?\d+\.tmp$');

/// How long a `.tmp` must sit untouched before the sweep will remove it. The
/// background service is a separate process writing the same vault, so a temp
/// file created seconds ago may be an atomic write still in flight.
const orphanTempGrace = Duration(hours: 1);

/// A vault lock forked by a SAF rename collision: `.anthorum/vault (1).lock`.
bool isForkedVaultLockPath(String path) => _forkedVaultLock.hasMatch(path);

final RegExp _forkedVaultLock = RegExp(r'^\.anthorum/vault \(\d+\)\.lock$');

/// Device-local sync receipts are usable only while the listing still matches.
Future<Map<String, String>> _syncedHashes(
  VaultStorage storage,
  List<VaultStorageEntry>? entries,
  Set<String> stale,
) async {
  if (entries == null) return const {};
  try {
    const receiptPath = '.anthorum/sync_state.json';
    final state = jsonDecode(await storage.readText(receiptPath));
    if (state is! Map || state['schema'] != 2 || state['cursors'] is! Map) {
      return const {};
    }
    final cursors = state['cursors'] as Map;
    final hashes = <String, String>{};
    final validHash = RegExp(r'^[a-f0-9]{64}$');
    for (final entry in entries) {
      if (stale.contains(entry.path) || !entry.path.endsWith('.typ')) {
        continue;
      }
      final cursor = cursors[entry.path];
      if (cursor is! Map || entry.modified == null || entry.size == null) {
        continue;
      }
      // Only this file's receipt can prove its timestamp was already stable.
      final recordedAt = cursor['recordedAt'];
      if (recordedAt is! int ||
          recordedAt - entry.modified!.millisecondsSinceEpoch < 2000) {
        stale.add(entry.path);
        continue;
      }
      final hash = cursor['localSha256'];
      if (hash is String &&
          validHash.hasMatch(hash) &&
          cursor['localMillis'] == entry.modified!.millisecondsSinceEpoch &&
          cursor['localSize'] == entry.size) {
        hashes[entry.path] = hash;
      }
    }
    return hashes;
  } catch (_) {
    return const {};
  }
}

/// No note write takes this long; older uncommitted markers were abandoned.
const _abandonedMarkerAge = Duration(minutes: 10);

/// Write time from a marker name (`<micros>-<random>.json`).
int? _markerMicros(String path) =>
    int.tryParse(path.split('/').last.split('-').first);

class _Bytes implements Sink<List<int>> {
  _Bytes(this.to);
  final BytesBuilder to;

  @override
  void add(List<int> data) => to.add(data);

  @override
  void close() {}
}
