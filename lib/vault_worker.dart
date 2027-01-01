import 'dart:async';
import 'dart:isolate';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:anthorum_core/anthorum_core.dart' show leftoverProblems;
import 'package:anthorum_core/graph.dart';
import 'package:anthorum_core/index_donor.dart';
import 'package:anthorum_core/maintenance.dart';
import 'package:anthorum_core/storage.dart';

import 'package:anthorum_ui/error_text.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/validation.dart';
import 'scanner.dart';
import 'package:anthorum_core/search_index.dart';
import 'task_scheduler.dart';
import 'vault.dart';
import 'vault_registry.dart';
import 'package:anthorum_ui/desktop.dart';

/// The vault worker: everything expensive about indexing, on its own isolate.
///
/// Before this existed the scan loop, `sha256`, the per-note flutter_rust_bridge
/// serialisation, a ~2 MB `jsonEncode`, the search-index gzip and community
/// detection all ran on the root isolate, so a rebuild rendered no frames — see
/// the `% 32` yield in `anthorum_core`'s scanner, which was the only thing letting
/// the UI breathe at all. Now the root isolate only sends commands and receives
/// finished data.
///
/// One command at a time, by design: [VaultWorkerClient.run] awaits a terminal
/// event before the next command goes out, which is what lets the worker keep a
/// single Typst engine and skip request-id plumbing entirely.
///
/// Native Typst genuinely works here — `RustLib.init()` is per-isolate over a
/// process-wide FRB handler, pinned by
/// `integration_test/ci/vault_worker_test.dart`.

// ── Boot ─────────────────────────────────────────────────────────────────────

class VaultWorkerBoot {
  const VaultWorkerBoot({
    required this.entry,
    required this.commands,
    required this.events,
    required this.searchIdleTimeout,
    this.searchWriteDelay = const Duration(seconds: 3),
    this.deviceId,
    this.rootIsolateToken,
  });

  /// Plain data, and [VaultEntry.storage] rebuilds the backend from it — so the
  /// worker needs no storage descriptor of its own.
  final VaultEntry entry;
  final SendPort commands;
  final SendPort events;
  final String? deviceId;
  final Duration searchIdleTimeout;

  /// How long after the last question the changed search file is written.
  final Duration searchWriteDelay;

  /// Non-null on every platform — it is a property of being spawned from a root
  /// isolate, not of Android. Only *Android* has anything to use it for: there
  /// `VaultEntry.storage` returns an `AndroidTreeVaultStorage`, so every vault
  /// read is a SAF `MethodChannel` call that a background isolate cannot make
  /// without it. Elsewhere the worker gets a `LocalVaultStorage`, which is pure
  /// `dart:io` and needs no channel, so passing the token is harmless ballast.
  ///
  /// Nullable only so a caller can deliberately withhold it.
  final RootIsolateToken? rootIsolateToken;
}

// ── Commands (UI → worker) ───────────────────────────────────────────────────

sealed class VaultWorkerCommand {
  const VaultWorkerCommand();
}

/// [force] discards the scan cache and re-compiles every note.
class RebuildIndexCommand extends VaultWorkerCommand {
  const RebuildIndexCommand({
    required this.stale,
    this.mountPaths = const {},
    this.hashStale,
    this.force = false,
    this.syntaxOnly = false,
  });

  final bool force;

  /// Battery mode: no Typst compile in this pass (see [scanVaultStorage]).
  final bool syntaxOnly;
  final Map<String, String> mountPaths;

  /// The root isolate's pending [Vault.staleNotes] — the worker's own `Vault`
  /// never saw those saves.
  final Set<String> stale;

  /// Unsynced local edits cannot trust a same-mtime/size sync receipt.
  final Set<String>? hashStale;
}

class CancelWorkCommand extends VaultWorkerCommand {
  const CancelWorkCommand();
}

/// A full-text query, answered from the worker's own [PkmsSearchIndex].
///
/// Replies on [replyTo] rather than the event relay, and that is not a detail:
/// [VaultWorkerClient.run] forwards *every* relay event into the in-flight
/// command's stream, so a result arriving there would be delivered into a running
/// rebuild and hit its `switch`. A private port keeps the two protocols apart.
class SearchCommand extends VaultWorkerCommand {
  const SearchCommand({
    required this.query,
    required this.replyTo,
    this.tag,
    this.status,
    this.limit = 50,
    this.someWords = false,
  });

  final String query;
  final String? tag;
  final String? status;
  final int limit;
  final bool someWords;
  final SendPort replyTo;
}

class FlushSearchCommand extends VaultWorkerCommand {
  const FlushSearchCommand(this.replyTo);
  final SendPort replyTo;
}

class ShutdownCommand extends VaultWorkerCommand {
  const ShutdownCommand();
}

class SearchResidentCommand extends VaultWorkerCommand {
  const SearchResidentCommand(this.replyTo);
  final SendPort replyTo;
}

class CommunitiesCommand extends VaultWorkerCommand {
  const CommunitiesCommand(this.replyTo);
  final SendPort replyTo;
}

// ── Events (worker → UI) ─────────────────────────────────────────────────────

sealed class VaultWorkerEvent {
  const VaultWorkerEvent();
}

/// A cached index with mounts cannot be published, but its local tasks can.
class CachedTasksEvent extends VaultWorkerEvent {
  const CachedTasksEvent(this.tasks);
  final List<TaskRef> tasks;
}

List<TaskRef> localTasks(VaultIndex index) => [
  for (final task in index.tasks)
    if (!task.notePath.startsWith('ext/')) task,
];

class IndexProgressEvent extends VaultWorkerEvent {
  const IndexProgressEvent(this.complete, this.total);

  final int complete;
  final int total;
}

/// The scan's own result. Sent before the slower passes below so the UI can
/// render notes while validation and the search index are still building — on
/// SAF vaults that build reads many files and must never gate Journal/Library.
class IndexBuiltEvent extends VaultWorkerEvent {
  const IndexBuiltEvent(
    this.index, {
    this.donorReuse,
    this.donorPublishError,
    this.parsedNotes = 0,
    this.durationMs = 0,
    this.fromCache = false,
    this.stageMillis = const {},
  });

  final VaultIndex index;
  final int parsedNotes;
  final int durationMs;
  final bool fromCache;
  final Map<String, int> stageMillis;

  /// What this scan took from other devices' donors, when it consulted them.
  /// Reported so "the laptop did the work" is observable instead of a silent
  /// fallback to recompiling everything locally.
  final DonorReuse? donorReuse;

  /// Why this device could not share its own index, if it could not. Already a
  /// string: the error object itself does not cross an isolate port.
  final String? donorPublishError;
}

/// Validation results only. The search index deliberately stays in the worker and
/// is queried with [SearchCommand]: shipping it cost ~71 ms of root-isolate time
/// per rebuild on a P30 — ~40 ms to deserialize 1806 documents and ~1M term
/// entries, then ~31 ms for `replaceWith` to rebuild 107k posting Sets that the
/// receiving constructor had *already* built once.
class PkmsBuiltEvent extends VaultWorkerEvent {
  const PkmsBuiltEvent(this.report);

  final PkmsValidationReport report;
}

/// Sent only after the worker has atomically replaced its search index.
class SearchReadyEvent extends VaultWorkerEvent {
  const SearchReadyEvent(this.revision);

  final int revision;
}

class WorkDoneEvent extends VaultWorkerEvent {
  const WorkDoneEvent({this.stageMillis = const {}});
  final Map<String, int> stageMillis;
}

class WorkFailedEvent extends VaultWorkerEvent {
  const WorkFailedEvent(this.message, {this.cancelled = false, this.line});

  /// The same for the person ([failedLine]); null when there is no more to say.
  final String? line;

  final String message;
  final bool cancelled;
}

// ── Worker isolate ───────────────────────────────────────────────────────────

@pragma('vm:entry-point')
Future<void> vaultWorkerMain(VaultWorkerBoot boot) async {
  final token = boot.rootIsolateToken;
  if (token != null) {
    // Must precede any platform-channel use, i.e. any SAF read.
    BackgroundIsolateBinaryMessenger.ensureInitialized(token);
  }
  final worker = _VaultWorker(boot);
  await worker.serve();
  // serve drains the active command and disposes the inspector. Flutter's
  // background messenger retains a receive port, so returning alone cannot
  // terminate this isolate. Exit only after all platform/native awaits finish.
  Isolate.exit();
}

class _VaultWorker {
  _VaultWorker(this._boot)
    : _vault = Vault.withStorage(
        CompositeVaultStorage(_boot.entry.storage, {}),
        deferIndexSaves: true,
      );

  final VaultWorkerBoot _boot;
  final Vault _vault;
  final ReceivePort _commands = ReceivePort();
  final Completer<void> _stopped = Completer<void>();

  /// Kept across commands: `FlutterTypstInspector.create()` allocates a native
  /// engine, and re-creating one per incremental refresh would undo the point.
  FlutterTypstInspector? _inspector;

  /// The search index lives here instead of crossing the port. Empty until the
  /// first rebuild finishes, which mirrors what the UI used to hold in that
  /// window anyway (`PkmsSearchIndex.empty()` from openVault).
  PkmsSearchIndex _search = PkmsSearchIndex.empty();
  // Monotonic successful-build generation for this worker lifetime.
  int _searchRevision = 0;
  int _indexGeneration = 0;
  int _searchGeneration = -1;
  VaultIndex? _currentIndex;
  Future<void>? _searchLoad;
  Future<void>? _searchWarmup;
  Timer? _searchIdleTimer;
  Timer? _searchWriteTimer;
  bool _searchLoaded = false;

  final List<SendPort> _flushReplies = [];

  Future<void> _flushSearch() async {
    final replies = _flushReplies.toList();
    _flushReplies.clear();
    try {
      await _flushFiles();
      for (final reply in replies) {
        reply.send(null);
      }
    } catch (error) {
      for (final reply in replies) {
        reply.send(error.toString());
      }
    }
  }

  /// The search cache, then the index: search is the quicker one and has no
  /// markers to repair it. One failing must not skip the other.
  Future<void> _flushFiles({Duration? indexWithin}) async {
    try {
      await _vault.maintenance.flushSearch();
    } finally {
      await _vault.maintenance.flushIndex(within: indexWithin);
    }
  }

  bool _cancelled = false;
  bool _busy = false;
  bool _indexSent = false;
  bool _shutdownRequested = false;

  Future<void> serve() async {
    _boot.commands.send(_commands.sendPort);
    // Sync listener on purpose: a Cancel arriving mid-scan has to be observed
    // *while* the scan runs, and it only can be if handling it never awaits.
    // The scanner's per-32-note yield is what gives this listener its turn.
    _commands.listen((message) {
      switch (message) {
        case CancelWorkCommand():
          _cancelled = true;
        case FlushSearchCommand(:final replyTo):
          _flushReplies.add(replyTo);
          if (!_busy) unawaited(_flushSearch());
        case ShutdownCommand():
          _cancelled = true;
          _shutdownRequested = true;
          // At once: the app may be gone before a long read is over.
          unawaited(_vault.maintenance.pageReads?.quit());
          if (!_busy && !_stopped.isCompleted) _stopped.complete();
        case SearchResidentCommand(:final replyTo):
          replyTo.send(_searchLoaded);
        case CommunitiesCommand(:final replyTo):
          final index = _currentIndex;
          if (index == null) {
            replyTo.send(null);
          } else {
            // This isolate owns the index. Compute here so the UI isolate does
            // not serialize the complete index merely to move it to an isolate.
            replyTo.send(computeCommunities(index));
          }
        case final SearchCommand command:
          // Loading the cache is deliberately async so rebuild startup does
          // not pay that cost. A query may still arrive while a scan runs.
          unawaited(_answerSearch(command));
        case final RebuildIndexCommand command:
          if (_busy) {
            _send(const WorkFailedEvent('worker busy'));
            return;
          }
          unawaited(_rebuild(command));
        default:
          _send(WorkFailedEvent('unknown command: $message'));
      }
    });
    await _stopped.future;
    _searchIdleTimer?.cancel();
    _searchWriteTimer?.cancel();
    await _flushFiles(indexWithin: appIndexSaveOnClose);
    await _vault.maintenance.pageReads?.quit();
    _commands.close();
    _inspector?.dispose();
  }

  void _send(VaultWorkerEvent event) => _boot.events.send(event);

  VaultIndex? _searchIndexSource;

  List<PkmsProblem> _lastLeftovers = const [];
  Stopwatch? _leftoversAge;

  /// What still uses a deleted page. It reads the decision logs, and after a
  /// deletion more, so a scan within ten minutes repeats the answer.
  Future<List<PkmsProblem>> _leftovers({required bool force}) async {
    final age = _leftoversAge;
    if (!force && age != null && age.elapsed < const Duration(minutes: 10)) {
      return _lastLeftovers;
    }
    try {
      var unread = false;
      _lastLeftovers = await leftoverProblems(
        _vault.storage,
        scanned: _currentIndex,
        onUnread: (_) => unread = true,
      );
      // A file that could not be read is looked at again after the next scan.
      _leftoversAge = unread ? null : (Stopwatch()..start());
    } on Exception {
      // Asked again after the next scan.
    }
    return _lastLeftovers;
  }

  Future<void> _rebuild(RebuildIndexCommand command) async {
    _busy = true;
    _cancelled = false;
    VaultWorkerEvent terminal = const WorkDoneEvent();
    try {
      (_vault.storage as CompositeVaultStorage).replaceMounts({
        for (final e in command.mountPaths.entries)
          e.key: ReadOnlyVaultStorage(LocalVaultStorage(Directory(e.value))),
      });
      if (!_indexSent) {
        final cached = await _vault.loadIndex();
        if (cached != null && cached.version == kVaultIndexVersion) {
          if (cached.notesByPath.keys.any((p) => p.startsWith('ext/'))) {
            _send(CachedTasksEvent(localTasks(cached)));
          } else {
            _send(IndexBuiltEvent(cached, fromCache: true));
            _currentIndex = cached;
            _indexSent = true;
          }
        }
      }
      // Battery mode leaves the native engine unstarted until a full scan.
      if (!command.syntaxOnly) _inspector ??= await _createInspector();
      await _vault.trackPageReads();
      // One routine, shared with the background service and the CLI. What used
      // to be inlined here — the index write, the donor publish, the donor
      // problems, the search identity guard, the orphan sweep — is the same
      // code in all three now, so a fix to any of it can no longer land in one
      // context and be missing from the others.
      await for (final event in _vault.maintenance.run(
        inspector: _inspector,
        syntaxOnly: command.syntaxOnly,
        force: command.force,
        deviceId: _boot.deviceId,
        stale: command.stale,
        hashStale: command.hashStale,
        // The UI answers its first keyword query from SQLite FTS. Keep the
        // worker cache lazy; the first worker query loads/builds it.
        buildSearch: false,
        isCancelled: () => _cancelled,
        extraProblems: (index) => [
          // Unparseable task recurrence rules — rrule lives in the app layer,
          // not anthorum_core — into the same Problems report the UI shows.
          ...validateTaskRecurrences(index.tasks),
          ...?_engineProblem(),
        ],
      )) {
        switch (event) {
          case MaintenanceProgress(:final complete, :final total):
            // Throttled here rather than on the far side so the ticks the UI
            // would have discarded never cross the port at all.
            if (complete % 100 == 0 || complete == total) {
              _send(IndexProgressEvent(complete, total));
            }
          case MaintenanceIndexed(
            :final index,
            :final donorReuse,
            :final donorPublishError,
            :final parsedNotes,
            :final durationMs,
          ):
            _currentIndex = index;
            _send(
              IndexBuiltEvent(
                index,
                donorReuse: donorReuse,
                parsedNotes: parsedNotes,
                durationMs: durationMs,
                stageMillis: Map.of(_vault.maintenance.stageMillis),
                donorPublishError: donorPublishError?.toString(),
              ),
            );
            _indexSent = true;
            _indexGeneration++;
            _searchIndexSource = index;
          case MaintenanceValidated(:final report):
            report.problems.addAll(await _leftovers(force: command.force));
            _send(PkmsBuiltEvent(report));
          case MaintenanceSearchBuilt():
          case MaintenanceSwept():
            break;
        }
      }
      if (_cancelled) throw const IndexBuildCancelled();
      if (_searchLoaded) await _ensureSearch();
    } on IndexBuildCancelled {
      terminal = const WorkFailedEvent('cancelled', cancelled: true);
    } catch (error) {
      terminal = WorkFailedEvent(
        '$error',
        line: failedLine('Index refresh failed', error),
      );
    } finally {
      final timer = Stopwatch()..start();
      while (_flushReplies.isNotEmpty) {
        await _flushSearch();
      }
      _vault.maintenance.stageMillis['write-search'] =
          (_vault.maintenance.stageMillis['write-search'] ?? 0) +
          timer.elapsedMilliseconds;
      _busy = false;
      if (!_shutdownRequested) _scheduleSearchWarmup();
      _send(
        terminal is WorkDoneEvent
            ? WorkDoneEvent(stageMillis: Map.of(_vault.maintenance.stageMillis))
            : terminal,
      );
      if (_shutdownRequested && !_stopped.isCompleted) {
        _stopped.complete();
      }
    }
  }

  Future<void> _answerSearch(SearchCommand command) async {
    try {
      await _ensureSearch();
      command.replyTo.send(
        _search.search(
          command.query,
          tag: command.tag,
          status: command.status,
          limit: command.limit,
          someWords: command.someWords,
        ),
      );
      _restartSearchIdleTimer();
      // Typing goes on: the file waits for a pause.
      if (_searchWriteTimer != null) _writeSearchSoon();
    } catch (error) {
      command.replyTo.send('$error');
    }
  }

  /// Writes the search file once no question has come for a moment. An idle
  /// release and the close of the worker write it too.
  void _writeSearchSoon() {
    _searchWriteTimer?.cancel();
    _searchWriteTimer = Timer(_boot.searchWriteDelay, () {
      _searchWriteTimer = null;
      if (_busy || _searchLoad != null) return _writeSearchSoon();
      unawaited(
        _vault.maintenance.flushSearch().catchError((Object _) {
          // A cache; the next flush or warmup retries.
        }),
      );
    });
  }

  void _restartSearchIdleTimer() {
    _searchIdleTimer?.cancel();
    _searchIdleTimer = Timer(
      _boot.searchIdleTimeout,
      () => unawaited(_releaseSearchIfIdle()),
    );
  }

  Future<void> _releaseSearchIfIdle() async {
    _searchIdleTimer = null;
    if (_busy || _searchLoad != null || _searchWarmup != null) {
      _restartSearchIdleTimer();
      return;
    }
    // The persisted file must hold every change before memory is dropped.
    await _vault.maintenance.flushSearch();
    if (_busy || _searchLoad != null || _searchWarmup != null) {
      _restartSearchIdleTimer();
      return;
    }
    if (!_vault.maintenance.discardSearch()) {
      _restartSearchIdleTimer();
      return;
    }
    _search = PkmsSearchIndex.empty();
    _searchGeneration = -1;
    _searchLoaded = false;
  }

  Future<void> _ensureSearch() {
    if (_searchGeneration == _indexGeneration) return Future.value();
    final existing = _searchLoad;
    if (existing != null) return existing;
    final warmup = _searchWarmup;
    if (warmup != null) {
      _searchLoaded = true;
      return warmup.then((_) => _ensureSearch());
    }
    final generation = _indexGeneration;
    final index = _searchIndexSource;
    final load = () async {
      if (index == null) {
        _search = await _vault.maintenance.loadSearch();
        _searchLoaded = await _vault.maintenance.hasValidSearchFile();
      } else {
        _search = await _vault.maintenance.buildSearch(index, flush: false);
        // A query must make its result durable; otherwise every new worker
        // pays the full build again. But not before the answer: packing the
        // file (24 MB on 15,000 notes, over 2 s) runs in one piece on this
        // isolate, so even an unawaited write held every answer back.
        _writeSearchSoon();
        _searchLoaded = true;
      }
      _searchGeneration = generation;
      _send(SearchReadyEvent(++_searchRevision));
    }();
    _searchLoad = load;
    return load.whenComplete(() {
      if (identical(_searchLoad, load)) _searchLoad = null;
    });
  }

  void _scheduleSearchWarmup() {
    if (_searchLoaded || _searchWarmup != null) return;
    final index = _searchIndexSource;
    if (index == null) return;
    final generation = _indexGeneration;
    final warmup = Future<void>.delayed(const Duration(seconds: 1), () async {
      try {
        if (_searchLoaded || await _vault.maintenance.hasValidSearchFile()) {
          return;
        }
        final search = await _vault.maintenance.buildSearch(index);
        await _vault.maintenance.flushSearch();
        if (_searchLoaded) {
          _search = search;
          _searchGeneration = generation;
          _send(SearchReadyEvent(++_searchRevision));
        } else {
          _vault.maintenance.discardSearch();
        }
      } catch (_) {
        // Search is an optimization; a query can retry the failed warmup.
      }
    });
    _searchWarmup = warmup;
    warmup.whenComplete(() {
      if (identical(_searchWarmup, warmup)) _searchWarmup = null;
    });
  }

  List<PkmsProblem>? _engineProblem() {
    final error = _inspectorError;
    if (error == null) return null;
    // Same channel as every other degradation, so it needs no new event, no
    // controller plumbing and no UI: Problems already renders this list.
    return [
      PkmsProblem(
        code: 'typst-engine-unavailable',
        severity: PkmsSeverity.error,
        subject: '_system',
        message:
            'A part of Anthorum did not start, so some details of your pages '
            'may be missing.',
        fix:
            'Close Anthorum and open it again. If this stays, install the '
            'newest version.',
        // For a developer: a missing or mismatched native library.
        detail: 'Typst did not start (make setup-native): $error',
      ),
    ];
  }

  /// Why native Typst is unavailable, if it is. Reported as a problem rather than
  /// swallowed: without it, a failed `RustLib.init()` — a stale or mismatched
  /// `.so` is the usual cause — degrades every note to `metadataSource:
  /// 'fallback'` with nothing anywhere to say so. macOS and Android are covered by
  /// tests; iOS and Linux are not, so silence there would be indistinguishable
  /// from working.
  String? _inspectorError;

  Future<FlutterTypstInspector?> _createInspector() async {
    try {
      final inspector = await FlutterTypstInspector.create();
      _inspectorError = null;
      return inspector;
    } catch (error) {
      // Native Typst stays optional — the scanner falls back to source parsing —
      // but the degradation is now visible in the Problems report.
      _inspectorError = '$error';
      return null;
    }
  }
}

// ── UI-side handle ───────────────────────────────────────────────────────────

/// The worker died before it answered.
class VaultWorkerStopped implements Exception {
  const VaultWorkerStopped();
  @override
  String toString() => 'The vault worker stopped';
}

class VaultWorkerClient {
  VaultWorkerClient._(
    this._isolate,
    this._commands,
    this._events,
    this._errors,
  );

  /// How long the worker keeps the search index in memory after the last
  /// query. Reloading it took about 2 s on a 14,000-note vault, so desktops,
  /// which have the memory, keep it for 10 minutes. Phones freed it after 60 s
  /// and so read the file again for almost every search; they keep it 5 minutes.
  static final searchIdleTimeout = isDesktopPlatform
      ? const Duration(minutes: 10)
      : const Duration(minutes: 5);

  final Isolate _isolate;

  /// The isolate ended or [dispose] was called: [run] can't be used again.
  bool get stopped => _disposed || _exited.isCompleted;

  @visibleForTesting
  Future<void> kill() {
    _isolate.kill(priority: Isolate.immediate);
    return _exited.future;
  }

  final SendPort _commands;
  final ReceivePort _events;
  final ReceivePort _errors;

  /// A `ReceivePort` is single-subscription, and every rebuild after the first
  /// would need a second `listen` on it. So it is listened to exactly once, here,
  /// and each [run] subscribes to this instead.
  late final Stream<VaultWorkerEvent> _stream = _relay.stream;
  final StreamController<VaultWorkerEvent> _relay =
      StreamController<VaultWorkerEvent>.broadcast();

  void _startRelay() {
    _events.listen((message) {
      if (message is VaultWorkerEvent && !_relay.isClosed) _relay.add(message);
    });
    // A worker that dies mid-command (a Rust panic aborts the whole process, but
    // a Dart-level crash or a kill does not) would otherwise hang the caller
    // forever. `onExit` also lands here, with a null message.
    _errors.listen((message) {
      if (message == null) {
        if (!_exited.isCompleted) _exited.complete();
        _finishRunning(const WorkFailedEvent('worker stopped'));
        _events.close();
        _errors.close();
        unawaited(_relay.close());
        return;
      }
      if (_disposed || _relay.isClosed) return;
      _disposed = true;
      _finishRunning(WorkFailedEvent('worker stopped: $message'));
    });
  }

  static Future<VaultWorkerClient> spawn({
    required VaultEntry entry,
    String? deviceId,
    Duration? searchIdleTimeout,
    Duration? searchWriteDelay,
  }) async {
    final events = ReceivePort('anthorum-vault-worker-events');
    final errors = ReceivePort('anthorum-vault-worker-errors');
    final handshake = ReceivePort('anthorum-vault-worker-handshake');
    final isolate = await Isolate.spawn(
      vaultWorkerMain,
      VaultWorkerBoot(
        entry: entry,
        commands: handshake.sendPort,
        events: events.sendPort,
        deviceId: deviceId,
        searchIdleTimeout:
            searchIdleTimeout ?? VaultWorkerClient.searchIdleTimeout,
        searchWriteDelay: searchWriteDelay ?? const Duration(seconds: 3),
        rootIsolateToken: RootIsolateToken.instance,
      ),
      onError: errors.sendPort,
      onExit: errors.sendPort,
      debugName: 'anthorum-vault-worker',
    );
    final commands = await handshake.first as SendPort;
    handshake.close();
    return VaultWorkerClient._(isolate, commands, events, errors)
      .._startRelay();
  }

  @visibleForTesting
  Future<bool> get searchResident async {
    final reply = ReceivePort();
    try {
      _commands.send(SearchResidentCommand(reply.sendPort));
      return await reply.first as bool;
    } finally {
      reply.close();
    }
  }

  /// Derives communities beside the worker-owned index without copying that
  /// index through the root isolate.
  Future<CommunityMap?> communities() async {
    if (stopped) return null;
    try {
      return await _ask(CommunitiesCommand.new) as CommunityMap?;
    } on Exception {
      return null; // the caller works them out itself
    }
  }

  /// Sends a command and waits for its answer, but not for ever: a worker can
  /// die with the question.
  Future<Object?> _ask(
    VaultWorkerCommand Function(SendPort replyTo) command, {
    Duration limit = const Duration(seconds: 60),
  }) async {
    final reply = ReceivePort('anthorum-vault-worker-reply');
    try {
      _commands.send(command(reply.sendPort));
      return await Future.any<Object?>([
        reply.first,
        _exited.future.then((_) => throw const VaultWorkerStopped()),
      ]).timeout(limit);
    } finally {
      reply.close();
    }
  }

  /// Runs one command, yielding its events until a terminal one.
  ///
  /// Single-flight, and enforced rather than assumed: every [run] subscribes to
  /// the same relay, so two overlapping runs would each receive the *other's*
  /// events and both mis-report. Throwing here turns that into an obvious bug at
  /// the call site instead of silent cross-talk.
  Stream<VaultWorkerEvent> run(VaultWorkerCommand command) {
    if (stopped) {
      throw StateError('VaultWorkerClient.run called after disposal');
    }
    if (_running) {
      throw StateError(
        'VaultWorkerClient.run is single-flight; a command is '
        'already in flight',
      );
    }
    _running = true;
    // Buffered (non-broadcast) on purpose: the command goes out before the
    // caller has listened, so early events must queue rather than be dropped.
    final out = StreamController<VaultWorkerEvent>();
    late final StreamSubscription<VaultWorkerEvent> events;
    events = _stream.listen((event) {
      out.add(event);
      if (event is WorkDoneEvent || event is WorkFailedEvent) {
        _running = false;
        unawaited(events.cancel());
        unawaited(out.close());
      }
    });
    _commands.send(command);
    return out.stream;
  }

  bool _running = false;
  bool _disposed = false;
  Future<void>? _disposeFuture;
  final Completer<void> _exited = Completer<void>();

  void _finishRunning(WorkFailedEvent event) {
    if (!_running || _relay.isClosed) return;
    _running = false;
    _relay.add(event);
  }

  /// Cooperative — observed at the scanner's per-32-note yield.
  void cancel() => _commands.send(const CancelWorkCommand());

  /// Queries the worker's search index.
  ///
  /// Deliberately not routed through [run]: that is single-flight and would throw
  /// during a rebuild, and its stream carries the rebuild's events. A per-query
  /// port keeps this independent, so a search issued mid-rebuild is answered at
  /// the scanner's next yield instead of waiting minutes for the scan to end.
  ///
  /// Throws when it can't answer: an empty list means that nothing matches.
  Future<List<PkmsSearchResult>> search(
    String query, {
    String? tag,
    String? status,
    int limit = 50,
    bool someWords = false,
  }) async {
    if (_disposeFuture != null) return const [];
    if (stopped) throw const VaultWorkerStopped();
    final Object? results;
    try {
      results = await _ask(
        (replyTo) => SearchCommand(
          query: query,
          tag: tag,
          status: status,
          limit: limit,
          someWords: someWords,
          replyTo: replyTo,
        ),
      );
      // A liveness guard, not a latency budget. The worker answers from its
      // command listener without awaiting, and a scan in progress leaves that
      // isolate idle between notes (the Typst compile is awaited, so the Rust
      // work does not block Dart) — so a reply normally lands in milliseconds
      // even mid-rebuild. This exists only so a worker killed with a query in
      // flight cannot leave the caller hanging forever.
      // 60 s, not 5: the first query now also loads the search index, which
      // takes 7-20 s on a phone; 5 s returned an empty first result (A24).
    } on VaultWorkerStopped {
      if (_disposeFuture != null) return const []; // the vault closed
      rethrow;
    }
    if (results is List<PkmsSearchResult>) return results;
    throw StateError('$results');
  }

  Future<void> flushSearch() async {
    if (stopped) return;
    // A large vault on a slow phone writes for minutes.
    final error = await _ask(
      FlushSearchCommand.new,
      limit: const Duration(minutes: 5),
    );
    if (error != null) throw StateError('$error');
  }

  Future<void> dispose() {
    final existing = _disposeFuture;
    if (existing != null) return existing;
    _disposed = true;
    _finishRunning(const WorkFailedEvent('worker disposed', cancelled: true));
    _commands.send(const ShutdownCommand());
    // Keep the isolate alive while its current storage/native await drains.
    // SAF replies target this isolate's platform-message port; killing it here
    // makes a later result.success/error fatal in the engine. A permanently
    // wedged native call leaves a detached isolate by design; there is no safe
    // timeout kill for a platform reply whose port may still be in flight.
    return _disposeFuture = Future.wait([
      _relay.close(),
      _exited.future,
    ]).then((_) {});
  }
}
