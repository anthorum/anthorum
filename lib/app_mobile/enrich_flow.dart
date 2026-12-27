import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart'
    show EnrichSkipped, loadEnrichLessons, loadOntology, mayAcceptAutomatically;
import 'package:anthorum_core/enrich.dart';
import 'package:anthorum_core/page_format.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, compute, defaultTargetPlatform;

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../enrich_support.dart';
import 'package:anthorum_core/models.dart';
import '../review_queue.dart';
import '../scanner.dart';
import '../vault.dart';
import '../widgets/format_fix_dialog.dart';
import 'enrich_view.dart';
import 'home_flow.dart';

/// What [EnrichFlow] needs from the home screen besides [HomeHost].
abstract interface class EnrichHost implements HomeHost {
  Future<void> appendEnrichLedger(
    Vault v,
    String directory,
    String device,
    List<EnrichFeedback> events,
  );

  Future<void> writeWaitingAnswers(Vault v, String device);
}

/// Day-log enrichment in the app: reads the worker's mentions files,
/// resolves them with [EnrichMemory], and records decisions in the ledger.
class EnrichFlow extends HomeFlow<EnrichHost> {
  EnrichFlow(super.home);

  /// The cached review-status enrich decision behind a proposed graph edge.
  EnrichDecision? pendingEnrichDecision(String from, String to) {
    final view = enrichDecisions;
    if (view == null || view.$1 != from) return null;
    for (final decision in view.$2.decisions) {
      if (decision.status == EnrichStatus.review &&
          decision.target?.path == to) {
        return decision;
      }
    }
    return null;
  }

  /// Last (vault, note, index revision) enrichment ran for, the vault whose
  /// recent days got their blocks, and the open day's decisions.
  Object? _enrichRevision;

  (Vault, int, DateTime, EnrichMemory)? _enrichMemoryCache;

  final _enrichMemo = <String, (Object, EnrichView)>{};

  (String, EnrichView)? enrichDecisions;

  /// The latest health report, loaded at most every 10 minutes per vault.
  List<HealthFinding> healthFindings = const [];

  Object? _healthFindingsVault;

  DateTime? _healthFindingsAt;

  final _enrichShown = <(Vault, String, String, String)>{};

  EnrichSkipped enrichSkipped = EnrichSkipped();

  Vault? _enrichSkippedVault;

  Future<void>? _enrichSkippedLoad;

  int _enrichSkippedGeneration = 0;

  Future<void> _enrichSkippedWrite = Future.value();

  bool _enrichSkippedUnread = false;

  Future<void> loadEnrichSkipped(Vault v) {
    if (identical(_enrichSkippedVault, v)) return _enrichSkippedLoad!;
    _enrichSkippedVault = v;
    final generation = ++_enrichSkippedGeneration;
    enrichSkipped = EnrichSkipped();
    final device = vaultRegistry?.deviceId;
    return _enrichSkippedLoad = () async {
      if (device == null) return;
      await _enrichSkippedWrite;
      final EnrichSkipped loaded;
      try {
        loaded = await EnrichSkipped.load(v.storage, device);
        _enrichSkippedUnread = false;
      } on Object catch (error, stack) {
        _enrichSkippedUnread = true;
        AppLog.instance?.record('read skipped lines', error, stack);
        return;
      }
      if (_enrichSkippedGeneration == generation) {
        enrichSkipped = loaded;
      } else if (identical(_enrichSkippedVault, v)) {
        await _enrichSkippedLoad;
      }
    }();
  }

  /// The lines of the day [path] the person skipped.
  Set<String> skippedLines(String path) =>
      enrichSkipped.notes[path] ?? const {};

  /// Skips a line of the day [path], for good.
  void skipLine(Vault v, String path, String key) => rebuild(() {
    if (!identical(vault, v)) return;
    enrichSkipped.skip(path, key);
    _saveEnrichSkipped(v);
  });

  void _saveEnrichSkipped(Vault v) {
    final device = vaultRegistry?.deviceId;
    if (device == null) return;
    final skipped = enrichSkipped;
    _enrichSkippedWrite = _enrichSkippedWrite.then((_) async {
      try {
        if (_enrichSkippedUnread) {
          // What was skipped before is still in the file.
          skipped.addBefore(await EnrichSkipped.load(v.storage, device));
          _enrichSkippedUnread = false;
        }
        final contents = skipped.serialize();
        await v.storage.createDirectory(enrichSkippedDir);
        await v.storage.writeText('$enrichSkippedDir/$device.json', contents);
      } catch (error, stack) {
        // Skipped until the app closes; the next skip saves this one too.
        failed('save what you skipped', error, stack);
      }
    });
  }

  void pruneEnrichSkipped(Vault v, String path, EnrichView view) {
    final skipped = enrichSkipped.notes[path];
    if (skipped == null) return;
    // By the lines, not by the cards: after an edit there are no cards until
    // the worker has read the day again, and the skipped ones would come back.
    final lines = {
      for (final line in view.source.split('\n')) '${enrichLineText(line)}|',
    };
    final keys = {
      for (final key in skipped)
        if (lines.any(key.startsWith)) key,
    };
    if (enrichSkipped.prune(path, keys)) _saveEnrichSkipped(v);
  }

  bool get enrichAutoWrite =>
      defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS;

  /// Called on every workspace change; does work only when the open note or
  /// the index changed.
  void queueEnrichRefresh() {
    final key = (vault, note, workspace.indexRevision);
    if (_enrichRevision == key) return;
    final previous = _enrichRevision;
    _enrichRevision = key;
    if (enrichAutoWrite) {
      if (previous case (final Vault oldVault, final String? oldPath, _)
          when identical(oldVault, vault) &&
              oldPath != null &&
              oldPath.startsWith('daily/') &&
              oldPath != note) {
        unawaited(
          _applyClosedDayEnrichment(oldVault, oldPath, key).catchError((
            Object error,
            StackTrace stack,
          ) {
            _enrichTrace('auto-write error ${error.runtimeType}');
          }),
        );
      }
    }
    unawaited(_refreshEnrichment());
  }

  Future<void> _applyClosedDayEnrichment(
    Vault v,
    String path,
    (Vault?, String?, int) navigation,
  ) async {
    final currentIndex = index;
    if (currentIndex == null ||
        !identical(vault, v) ||
        note == path ||
        _enrichRevision != navigation) {
      return;
    }
    final ref = currentIndex.notesByPath[path];
    if (ref == null) return;
    final mentions = await readMentions(v, path);
    if (mentions == null ||
        !identical(vault, v) ||
        note == path ||
        _enrichRevision != navigation ||
        workspace.indexRevision != navigation.$3) {
      return;
    }
    final source = await v.storage.readText(path);
    if (enrichContentSha(source) != mentions.contentSha) return;
    final origin = await mentionOrigin(v, path, mentions);
    if (!mayAcceptAutomatically(origin)) return;
    final memory = await enrichMemory(v, currentIndex);
    if (!identical(vault, v) ||
        note == path ||
        _enrichRevision != navigation ||
        workspace.indexRevision != navigation.$3) {
      return;
    }
    final resolution = (await compute(resolveEnrichPage, (
      [(path: path, ref: ref, source: source, mentions: mentions)],
      memory,
      currentIndex,
    ))).single;
    final links = resolution.decisions
        .where((decision) => decision.status == EnrichStatus.linked)
        .toList();
    final tags = resolution.tags;
    if (links.isEmpty && tags.isEmpty) return;

    var updated = source;
    final written = <EnrichDecision>{};
    for (final decision in links) {
      final before = updated;
      updated = linkMentionInline(updated, decision.mention, decision.target!);
      if (updated != before) written.add(decision);
    }
    updated = updateNoteTags(updated, add: tags);
    if (updated == source) return;
    var applied = false;
    final saved = await workspace.mutateNote(path, (current) {
      if (!identical(vault, v) ||
          note == path ||
          _enrichRevision != navigation ||
          current != source) {
        return current;
      }
      applied = true;
      return updated;
    });
    if (!saved || !applied) return;
    final device = vaultRegistry?.deviceId;
    if (device != null) {
      final at = DateTime.now().toUtc().toIso8601String();
      await home.appendEnrichLedger(
        v,
        enrichFeedbackDir,
        device,
        automaticFeedback(path, at, origin, links, written, tags),
      );
    }
    final latest = await readMentions(v, path);
    if (latest == null || latest.contentSha != mentions.contentSha) return;
    await retargetMentions(v.storage, path, updated);
  }

  Future<void> _refreshEnrichment() async {
    final v = vault;
    final currentIndex = index;
    final currentIndexRevision = workspace.indexRevision;
    if (v == null || currentIndex == null) return;
    await loadEnrichSkipped(v);
    if (!mounted || !identical(vault, v)) return;
    unawaited(_refreshHealthFindings(v));
    unawaited(_recordEnrichSignals(v, currentIndex));
    final path = note;
    if (path == null) {
      if (enrichDecisions != null) rebuild(() => enrichDecisions = null);
      return;
    }
    final clock = Stopwatch()..start();
    try {
      final memory = await enrichMemory(v, currentIndex);
      final memoryMs = clock.elapsedMilliseconds;
      if (workspace.indexRevision != currentIndexRevision) return;
      final view = await _applyEnrichment(
        path,
        memory,
        currentIndex,
        currentIndexRevision,
      );
      _enrichTrace(
        'decisions=${view.decisions.length} '
        'tags=${view.tags.length} markers=${view.markers.length} '
        'memoryMs=$memoryMs '
        'ms=${clock.elapsedMilliseconds}',
      );
      if (!mounted ||
          vault != v ||
          note != path ||
          workspace.indexRevision != currentIndexRevision) {
        return;
      }
      if (!identical(view, noEnrich)) pruneEnrichSkipped(v, path, view);
      rebuild(() => enrichDecisions = (path, view));
    } catch (error) {
      // Enrichment is advisory: never break opening a note.
      _enrichTrace('page error ${error.runtimeType}');
    }
  }

  Future<void> _recordEnrichSignals(Vault v, VaultIndex currentIndex) async {
    final device = vaultRegistry?.deviceId;
    if (device == null) return;
    await home.writeWaitingAnswers(v, device);
    final signals = await dueEnrichSignals(v, currentIndex, device);
    if (signals.isEmpty || !mounted || !identical(vault, v)) return;
    await home.appendEnrichLedger(v, enrichFeedbackDir, device, signals);
    _enrichMemoryCache = null;
    _enrichMemo.clear();
  }

  Future<void> _refreshHealthFindings(Vault v) async {
    final at = _healthFindingsAt;
    if (identical(_healthFindingsVault, v) &&
        at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 10)) {
      return;
    }
    _healthFindingsVault = v;
    _healthFindingsAt = DateTime.now();
    try {
      final findings = await loadHealthFindings(v.storage);
      if (!mounted || !identical(vault, v)) return;
      rebuild(() => healthFindings = findings);
    } catch (error) {
      // Advisory, like enrichment: a broken report never blocks a note.
      _enrichTrace('health report error ${error.runtimeType}');
    }
  }

  Future<void> fixDayFormat(
    String path,
    List<PageFormatFinding> findings,
  ) async {
    if (!await confirmFormatFixes(context, path, findings) ||
        !context.mounted) {
      return;
    }
    final applied = await workspace.applyFormatFixes(path, findings);
    if (!context.mounted) return;
    showSnack(
      context,
      applied == null
          ? 'Could not fix $path'
          : applied == findings.length
          ? 'Fixed $applied'
          : 'Fixed $applied; the rest changed since the check',
    );
    rebuild(() {});
  }

  /// Logcat is the only way to see on a phone what enrichment did. Counts,
  /// times and error types only: paths and error texts name pages and people.
  void _enrichTrace(String message) {
    // ignore: avoid_print
    print('ANTHORUM_ENRICH $message');
  }

  /// The next look reads the ledger again, with [pages] also each page.
  void forgetEnrichMemory({bool pages = false}) {
    _enrichMemoryCache = null;
    if (pages) _enrichMemo.clear();
  }

  /// Made again for each index revision, on another isolate: a scan is also the
  /// only sign that answers of other devices or new lessons came in.
  Future<EnrichMemory> enrichMemory(Vault v, VaultIndex currentIndex) async {
    final currentIndexRevision = workspace.indexRevision;
    final cached = _enrichMemoryCache;
    if (cached != null &&
        identical(cached.$1, v) &&
        cached.$2 == currentIndexRevision &&
        DateTime.now().difference(cached.$3) < const Duration(minutes: 10)) {
      return cached.$4;
    }
    final events = await loadEnrichLessons(v.storage);
    _enrichShown.addAll(
      (await loadEnrichShown(
        v.storage,
      )).where((e) => e.onScreen).map((e) => (v, e.note, e.surface, e.entity)),
    );
    final memory = await compute(buildEnrichMemory, (
      currentIndex,
      events,
      (await loadOntology(v.storage)).ontology,
    ));
    _enrichMemoryCache = (v, currentIndexRevision, DateTime.now(), memory);
    return memory;
  }

  Future<EnrichMentions?> readMentions(Vault v, String path) async {
    try {
      final record = await readEnrichRecord(v.storage, path);
      return record == null ? null : EnrichMentions.tryParse(record);
    } catch (_) {
      return null;
    }
  }

  /// Suggestions for one page; none when it can't be read.
  Future<EnrichView> _applyEnrichment(
    String path,
    EnrichMemory memory,
    VaultIndex currentIndex,
    int currentIndexRevision,
  ) async =>
      (await applyEnrichmentPage(
        [path],
        memory,
        currentIndex,
        currentIndexRevision,
      ))[path] ??
      noEnrich;

  Future<Map<String, EnrichView>> applyEnrichmentPage(
    List<String> paths,
    EnrichMemory memory,
    VaultIndex currentIndex,
    int currentIndexRevision,
  ) async {
    final results = <String, EnrichView>{};
    final pending = <(Object, EnrichPageWork)>[];
    for (final path in paths) {
      try {
        final ref = currentIndex.notesByPath[path];
        final v = vault;
        if (v == null || ref == null) continue;
        final mentions = await readMentions(v, path);
        final source = path == note
            ? workspace.source
            : await v.storage.readText(path);
        // Suggestions only for the text the worker read, not a changed one.
        if (mentions == null ||
            enrichContentSha(source) != mentions.contentSha) {
          results[path] = enrichView(ref, source, null, memory, currentIndex);
          continue;
        }
        // Index revisions arrive every sync poll; most change nothing here.
        final key = (source, mentions.contentSha, memory, currentIndexRevision);
        if (_enrichMemo[path] case (final old, final view) when old == key) {
          results[path] = view;
        } else {
          pending.add((
            key,
            (path: path, ref: ref, source: source, mentions: mentions),
          ));
        }
      } catch (error) {
        _enrichTrace('page error ${error.runtimeType}');
      }
    }
    if (pending.isEmpty) return results;
    final List<EnrichDayResolution> resolutions;
    try {
      resolutions = await compute(resolveEnrichPage, (
        [for (final (_, work) in pending) work],
        memory,
        currentIndex,
      ));
    } catch (error) {
      _enrichTrace('page resolution error ${error.runtimeType}');
      if (pending.length == 1) return results;
      // One bad page must not take the others with it.
      for (final (_, work) in pending) {
        results[work.path] = await _applyEnrichment(
          work.path,
          memory,
          currentIndex,
          currentIndexRevision,
        );
      }
      return results;
    }
    for (final (i, (key, work)) in pending.indexed) {
      final view = enrichView(
        work.ref,
        work.source,
        resolutions[i],
        memory,
        currentIndex,
      );
      _enrichMemo[work.path] = (key, view);
      results[work.path] = view;
    }
    return results;
  }

  Future<void> recordEnrichFeedback(
    EnrichMention mention,
    String entity, {
    required String path,
    required bool accepted,
    bool linked = false,
  }) async {
    final v = vault;
    final device = vaultRegistry?.deviceId;
    final currentIndex = index;
    if (v == null || device == null || currentIndex == null) {
      return;
    }
    final ref = currentIndex.notesByPath[path];
    final memory = await enrichMemory(v, currentIndex);
    final mentions = await readMentions(v, path);
    final event = EnrichFeedback(
      surface: mention.surface,
      entity: entity,
      accepted: accepted,
      note: path,
      at: DateTime.now().toUtc().toIso8601String(),
      proposedBy: mentions?.model == null ? 'llm' : 'llm:${mentions!.model}',
      reviewed: mentions?.requestSha,
      linked: linked,
      origin: await mentionOrigin(v, path, mentions),
      context: ref == null
          ? const []
          : enrichFeatures(ref, memory.entityIdByTarget).toList(),
    );
    await home.appendEnrichLedger(v, enrichFeedbackDir, device, [event]);
    final cache = _enrichMemoryCache;
    if (cache != null &&
        identical(cache.$1, v) &&
        cache.$2 == workspace.indexRevision) {
      cache.$4.addFeedback(event);
      _enrichMemo.clear();
    }
  }

  Future<void> recordEnrichShown(
    Vault v,
    String path,
    String surface,
    String entity,
  ) async {
    final device = vaultRegistry?.deviceId;
    final currentIndex = index;
    if (device == null || currentIndex == null) return;
    final memory = await enrichMemory(v, currentIndex);
    final ref = currentIndex.notesByPath[path];
    if (!_enrichShown.add((v, path, surface, entity))) return;
    await home.appendEnrichLedger(v, enrichShownDir, device, [
      EnrichFeedback(
        surface: surface,
        entity: entity,
        accepted: false,
        shown: true,
        onScreen: true,
        origin: await mentionOrigin(v, path, await readMentions(v, path)),
        note: path,
        at: DateTime.now().toUtc().toIso8601String(),
        context: ref == null
            ? const []
            : enrichFeatures(ref, memory.entityIdByTarget).toList(),
      ),
    ]);
  }

  Future<void> refreshEnrichDay(String path) async {
    if (path == note) await _refreshEnrichment();
  }
}
