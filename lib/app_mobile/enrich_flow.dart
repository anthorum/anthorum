import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show
        acceptLoan,
        acceptWaitingFact,
        AgentProposal,
        ClassReadiness,
        Decision,
        EnrichArticleTag,
        EnrichSkipped,
        HealOutcome,
        HealRecord,
        loadDecisions,
        loadEnrichLessons,
        loadOntology,
        mayAcceptAutomatically,
        recordFactDecision,
        runClusterStep,
        WaitingFact,
        waitingFacts;
import 'package:anthorum_core/enrich.dart';
import 'package:anthorum_core/page_format.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, compute, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../atlas.dart';
import '../connectors/olt_today.dart';
import '../date_format.dart';
import '../diagnostics/app_log.dart';
import '../ds/app_icons.dart';
import '../ds/app_sheet.dart';
import '../ds/constants.dart';
import '../ds/dialogs.dart';
import '../ds/guarded.dart';
import '../ds/loading.dart';
import '../ds/snack.dart';
import '../enrich_ledger_retry.dart';
import '../enrich_support.dart';
import '../graph.dart';
import '../incoming_writes.dart';
import '../models.dart';
import '../olt/olt_cache.dart';
import '../review_queue.dart';
import '../scanner.dart';
import '../surfaces.dart';
import '../vault.dart';
import '../widgets/agent_proposal_tile.dart';
import '../widgets/enrich_review.dart';
import '../widgets/fact_decision_tile.dart';
import '../widgets/format_fix_dialog.dart';
import '../widgets/heal_cards.dart';
import '../widgets/proposed_entities.dart';
import '../widgets/slm_card.dart';
import '../widgets/topic_change_tile.dart';
import 'home_flow.dart';

/// What the Mentions strip shows for one day.
typedef EnrichView = ({
  List<EnrichDecision> decisions,
  List<String> tags,
  List<EnrichMarkerOffer> markers,
  List<EnrichLoanOffer> loans,
  List<EnrichArticleTag> articleTags,
  String source,
});

const EnrichView _noEnrich = (
  decisions: [],
  tags: [],
  markers: [],
  loans: [],
  articleTags: [],
  source: '',
);

typedef ProposalData = ({
  List<ProposedEntity> proposals,
  List<ProposedEntity> candidates,
  Map<String, EnrichMentions> mentions,
  Map<String, List<ProposedMention>> lines,
});

const _notSaved = 'Nothing was saved. It is still here.';
const _stillSaving = 'Your last answer was still being saved. Tap again.';

/// What [EnrichFlow] needs from the home screen besides [HomeHost].
abstract interface class EnrichHost implements HomeHost {
  ActionableSidecarSummary get actionableSidecars;

  Future<void> appendIncomingDecision(Vault v, String device, Decision row);

  Future<NoteRef?> createEntity({
    String? initialName,
    String? initialKind,
    List<String> partOf,
  });

  Future<bool> decideAgentProposal(AgentProposal proposal, bool accept);

  Future<bool> decideAudioProposal(AudioProposal proposal, bool accept);

  Future<bool> decideFill(FillDraft draft, bool accept);

  Future<bool> decideIncoming(NoteRef note, String action);

  OltToday get olt;

  Future<bool> openNote(
    String path, {
    String? heading,
    String? passage,
    int? generation,
    bool rememberView,
    String? searchQuery,
    int? searchOffset,
  });

  void setEditorMode(String next);
}

/// Day-log enrichment in the app: reads the worker's mentions files,
/// resolves them with [EnrichMemory], and records decisions in the ledger.
class EnrichFlow extends HomeFlow<EnrichHost> {
  EnrichFlow(super.home);

  /// The proposals of one vault at one index revision, null after an answer.
  (Vault, int, Future<ProposalData>)? _proposalCache;

  /// The proposals the ledger already knows as shown, since the app started.
  final _proposalShown = <(Vault, String)>{};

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

  final _enrichAnswers = OneAnswerAtATime();

  final _enrichShown = <(Vault, String, String, String)>{};

  EnrichSkipped enrichSkipped = EnrichSkipped();

  Vault? _enrichSkippedVault;

  Future<void>? _enrichSkippedLoad;

  int _enrichSkippedGeneration = 0;

  Future<void> _enrichSkippedWrite = Future.value();

  Future<void> enrichLedgerWrite = Future.value();

  final _enrichRetry = EnrichLedgerRetry();

  Future<void> _loadEnrichSkipped(Vault v) {
    if (identical(_enrichSkippedVault, v)) return _enrichSkippedLoad!;
    _enrichSkippedVault = v;
    final generation = ++_enrichSkippedGeneration;
    enrichSkipped = EnrichSkipped();
    final device = vaultRegistry?.deviceId;
    return _enrichSkippedLoad = () async {
      if (device == null) return;
      await _enrichSkippedWrite;
      final loaded = await EnrichSkipped.load(v.storage, device);
      if (_enrichSkippedGeneration == generation) {
        enrichSkipped = loaded;
      } else if (identical(_enrichSkippedVault, v)) {
        await _enrichSkippedLoad;
      }
    }();
  }

  void _saveEnrichSkipped(Vault v) {
    final device = vaultRegistry?.deviceId;
    if (device == null) return;
    final contents = enrichSkipped.serialize();
    _enrichSkippedWrite = _enrichSkippedWrite.then((_) async {
      try {
        await v.storage.createDirectory(enrichSkippedDir);
        await v.storage.writeText('$enrichSkippedDir/$device.json', contents);
      } catch (error, stack) {
        AppLog.instance?.record('save skipped lines', error, stack);
      }
    });
  }

  void _pruneEnrichSkipped(Vault v, String path, EnrichView view) {
    final keys = enrichLineCards(
      decisions: view.decisions,
      loans: view.loans,
      lines: view.source.split('\n'),
    ).map((card) => card.key).toSet();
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
    final mentions = await _readMentions(v, path);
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
    final memory = await _enrichMemory(v, currentIndex);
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
      await appendEnrichLedger(
        v,
        enrichFeedbackDir,
        device,
        automaticFeedback(path, at, origin, links, written, tags),
      );
    }
    final latest = await _readMentions(v, path);
    if (latest == null || latest.contentSha != mentions.contentSha) return;
    await retargetMentions(v.storage, path, updated);
  }

  Future<void> _refreshEnrichment() async {
    final v = vault;
    final currentIndex = index;
    final currentIndexRevision = workspace.indexRevision;
    if (v == null || currentIndex == null) return;
    await _loadEnrichSkipped(v);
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
      final memory = await _enrichMemory(v, currentIndex);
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
      if (!identical(view, _noEnrich)) _pruneEnrichSkipped(v, path, view);
      rebuild(() => enrichDecisions = (path, view));
    } catch (error) {
      // Enrichment is advisory: never break opening a note.
      _enrichTrace('page error ${error.runtimeType}');
    }
  }

  Future<void> _recordEnrichSignals(Vault v, VaultIndex currentIndex) async {
    final device = vaultRegistry?.deviceId;
    if (device == null) return;
    await _writeWaitingAnswers(v, device);
    final signals = await dueEnrichSignals(v, currentIndex, device);
    if (signals.isEmpty || !mounted || !identical(vault, v)) return;
    await appendEnrichLedger(v, enrichFeedbackDir, device, signals);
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

  /// Rebuilt at most every 10 minutes or after a decision: ~30 ms on a Mac
  /// for 10k notes, several times that on a phone, and index revisions
  /// arrive on every save while the user types in the day note. Priors
  /// barely move between saves.
  // ponytail: time-based staleness; key on entity/link changes if new pages
  // must resolve within the 10 minutes.
  Future<EnrichMemory> _enrichMemory(Vault v, VaultIndex currentIndex) async {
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

  Future<EnrichMentions?> _readMentions(Vault v, String path) async {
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
      (await _applyEnrichmentPage(
        [path],
        memory,
        currentIndex,
        currentIndexRevision,
      ))[path] ??
      _noEnrich;

  Future<Map<String, EnrichView>> _applyEnrichmentPage(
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
        final mentions = await _readMentions(v, path);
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

  Future<void> _recordEnrichFeedback(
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
    final memory = await _enrichMemory(v, currentIndex);
    final mentions = await _readMentions(v, path);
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
    await appendEnrichLedger(v, enrichFeedbackDir, device, [event]);
    final cache = _enrichMemoryCache;
    if (cache != null &&
        identical(cache.$1, v) &&
        cache.$2 == workspace.indexRevision) {
      cache.$4.addFeedback(event);
      _enrichMemo.clear();
    }
  }

  Future<void> _recordEnrichShown(
    Vault v,
    String path,
    String surface,
    String entity,
  ) async {
    final device = vaultRegistry?.deviceId;
    final currentIndex = index;
    if (device == null || currentIndex == null) return;
    final memory = await _enrichMemory(v, currentIndex);
    final ref = currentIndex.notesByPath[path];
    if (!_enrichShown.add((v, path, surface, entity))) return;
    await appendEnrichLedger(v, enrichShownDir, device, [
      EnrichFeedback(
        surface: surface,
        entity: entity,
        accepted: false,
        shown: true,
        onScreen: true,
        origin: await mentionOrigin(v, path, await _readMentions(v, path)),
        note: path,
        at: DateTime.now().toUtc().toIso8601String(),
        context: ref == null
            ? const []
            : enrichFeatures(ref, memory.entityIdByTarget).toList(),
      ),
    ]);
  }

  Future<void> appendEnrichLedger(
    Vault v,
    String directory,
    String device,
    List<EnrichFeedback> events,
  ) {
    final id = vault == v ? workspace.entry?.id : null;
    // Keep ledger events in their original order.
    return enrichLedgerWrite = enrichLedgerWrite.then((_) async {
      var wrote = false;
      try {
        final ledger = '$directory/$device.jsonl';
        final error = await _enrichRetry.append(
          ledger,
          events,
          (row) async {
            await v.storage.createDirectory(directory);
            await v.storage.appendBytes(ledger, utf8.encode('$row\n'));
            wrote = true;
          },
          owner: _answerOwner(v, id),
          keep: id != null,
        );
        if (error != null) throw error;
      } catch (error, stack) {
        // Without new events nobody has just answered: only the log.
        if (events.isNotEmpty && context.mounted && vault == v) {
          showError(
            ScaffoldMessenger.of(context),
            'save your answer',
            error,
            stack: stack,
          );
        } else {
          AppLog.instance?.record('save your answer', error, stack);
        }
      }
      if (events.isEmpty && wrote) {
        _enrichMemoryCache = null;
        _enrichMemo.clear();
      }
    });
  }

  String _answerOwner(Vault v, String? id) => id ?? '${identityHashCode(v)}';

  /// Answers that an earlier try, or an earlier start, could not write.
  Future<void> _writeWaitingAnswers(Vault v, String device) async {
    for (final directory in [enrichFeedbackDir, enrichShownDir]) {
      await appendEnrichLedger(v, directory, device, const []);
    }
  }

  Future<void> _refreshEnrichDay(String path) async {
    if (path == note) await _refreshEnrichment();
  }

  Future<void> acceptEnrich(
    String path,
    EnrichMention mention,
    NoteRef target, {
    bool refresh = true,
  }) async {
    final v = vault;
    if (v == null) return;
    // The new or renamed page must be in the memory for the next pass. A batch
    // clears it once at the end: rebuilding it per mention cost ~1 s each.
    if (refresh) _enrichMemoryCache = null;
    final mentions = await _readMentions(v, path);
    final source = path == note
        ? workspace.source
        : await v.storage.readText(path);
    await _recordEnrichFeedback(
      mention,
      target.id,
      path: path,
      accepted: true,
      linked:
          mentions != null &&
          enrichContentSha(source) == mentions.contentSha &&
          linkMentionInline(source, mention, target) != source,
    );
    if (mentions != null && enrichContentSha(source) == mentions.contentSha) {
      final lines = source.split('\n');
      final offset = mention.line < 1 || mention.line > lines.length
          ? -1
          : lines
                .take(mention.line - 1)
                .fold<int>(0, (n, line) => n + line.length + 1);
      final calls = locateTypstCalls(
        source,
        names: const {'tylog.task'},
      ).where((call) => offset >= call.start && offset < call.end);
      var linked = source;
      if (calls.isNotEmpty) {
        final call = calls.first;
        final id = taskField(call.source, 'id');
        final isText = RegExp(
          r'^\s*text\s*:\s*"(?:\\.|[^"\\])*"\s*,?\s*$',
        ).hasMatch(lines[mention.line - 1]);
        if (id != null && isText) {
          if (mention.type.toLowerCase() == 'person' &&
              target.kind == 'person') {
            linked = addTaskAssignee(source, id, target.id);
          } else if (mention.type.toLowerCase() == 'equipment' &&
              target.kind == 'equipment') {
            linked = addTaskEquipment(source, id, target.id);
          }
        }
      } else {
        linked = linkMentionInline(source, mention, target);
      }
      // Only over the text we linked: anything typed since wins.
      if (linked != source &&
          await workspace.mutateNote(
            path,
            (current) => current == source ? linked : current,
          ) &&
          (path != note || workspace.source == linked)) {
        // Same lines, new text: move the mentions file along so the worker
        // does not pay a model call to rediscover what the user just did.
        await retargetMentions(v.storage, path, linked);
      }
    }
    // Learn the name itself: "Катя" becomes an alias of her page.
    final names = {
      for (final name in [target.title, target.id, ...target.aliases])
        enrichKey(name),
    };
    if (target.path != note && !names.contains(enrichKey(mention.surface))) {
      await workspace.mutateNote(target.path, (source) {
        final current = NoteMetadataDraft.fromNote(
          scanNote(target.path, source),
        );
        return replaceNoteHeader(
          source,
          NoteMetadataDraft(
            id: current.id,
            title: current.title,
            kind: current.kind,
            project: current.project,
            date: current.date,
            tags: current.tags,
            aliases: [...current.aliases, mention.surface],
            properties: current.properties,
          ),
        );
      });
    }
    if (refresh) {
      await _refreshEnrichDay(path);
      unawaited(workspace.refreshIndex(always: true));
    }
  }

  Future<void> rejectEnrich(
    String path,
    EnrichMention mention,
    NoteRef target,
  ) async {
    await _recordEnrichFeedback(
      mention,
      target.id,
      path: path,
      accepted: false,
    );
    await _refreshEnrichDay(path);
  }

  Future<void> _ignoreEnrich(String path, EnrichMention mention) async {
    await _recordEnrichFeedback(
      mention,
      enrichIgnoreEntity,
      path: path,
      accepted: false,
    );
    await _refreshEnrichDay(path);
  }

  Future<void> _acceptEnrichTag(String path, String tag) async {
    await _recordEnrichFeedback(
      EnrichMention(surface: tag, type: 'topic', line: 0),
      enrichTagEntity(tag),
      path: path,
      accepted: true,
    );
    await _editTagsKeepingMentions(
      path,
      (source) => updateNoteTags(source, add: [tag]),
    );
    await _refreshEnrichDay(path);
    unawaited(workspace.refreshIndex(always: true));
  }

  Future<void> _acceptEnrichArticleTag(
    String dayPath,
    EnrichArticleTag t,
  ) async {
    await _recordEnrichFeedback(
      EnrichMention(surface: t.tag, type: 'topic', line: t.line),
      enrichTagEntity(t.tag),
      path: dayPath,
      accepted: true,
    );
    await workspace.mutateNote(
      t.article.path,
      (current) => addEnrichHeaderTags(current, t.article.path, [t.tag]),
    );
    await _refreshEnrichDay(dayPath);
    unawaited(workspace.refreshIndex(always: true));
  }

  Future<void> _rejectEnrichArticleTag(
    String dayPath,
    EnrichArticleTag t,
  ) async {
    await _recordEnrichFeedback(
      EnrichMention(surface: t.tag, type: 'topic', line: t.line),
      enrichTagEntity(t.tag),
      path: dayPath,
      accepted: false,
    );
    await _refreshEnrichDay(dayPath);
  }

  /// A header tag edit is the user's own answer, not new text: re-stamp the
  /// mentions file so the day's other suggestions stay instead of waiting for
  /// the worker to re-read an "edited" day.
  Future<void> _editTagsKeepingMentions(
    String path,
    String Function(String source) edit,
  ) async {
    final v = vault;
    if (v == null) return;
    final before = path == note
        ? workspace.source
        : await v.storage.readText(path);
    final mentions = await _readMentions(v, path);
    final after = edit(before);
    if (after == before ||
        !await workspace.mutateNote(
          path,
          (current) => current == before ? after : edit(current),
        )) {
      return;
    }
    if (mentions == null || enrichContentSha(before) != mentions.contentSha) {
      return;
    }
    await retargetMentions(v.storage, path, after);
  }

  Future<void> _rejectEnrichTag(String path, String tag) async {
    await _recordEnrichFeedback(
      EnrichMention(surface: tag, type: 'topic', line: 0),
      enrichTagEntity(tag),
      path: path,
      accepted: false,
    );
    await _editTagsKeepingMentions(
      path,
      (source) => updateNoteTags(source, remove: tag),
    );
    await _refreshEnrichDay(path);
  }

  /// Files the line under the marker page (the user's own convention, e.g.
  /// fixit) and remembers it; the line text goes to the ledger so the worker
  /// can learn from it.
  Future<void> _acceptEnrichMarker(String path, EnrichMarkerOffer offer) async {
    final v = vault;
    if (v == null) return;
    await _recordEnrichFeedback(
      EnrichMention(surface: offer.text, type: 'topic', line: offer.line),
      enrichMarkerEntity(offer.marker.id),
      path: path,
      accepted: true,
    );
    final source = path == note
        ? workspace.source
        : await v.storage.readText(path);
    final mentions = await _readMentions(v, path);
    final marked = markLine(source, offer.line, offer.marker);
    if (marked != source &&
        await workspace.mutateNote(
          path,
          (current) => current == source ? marked : current,
        ) &&
        (path != note || workspace.source == marked) &&
        mentions != null &&
        enrichContentSha(source) == mentions.contentSha) {
      // Same lines: keep the worker from re-reading what the user just filed.
      await retargetMentions(v.storage, path, marked);
    }
    await _refreshEnrichDay(path);
  }

  Future<void> _rejectEnrichMarker(String path, EnrichMarkerOffer offer) async {
    await _recordEnrichFeedback(
      EnrichMention(surface: offer.text, type: 'topic', line: offer.line),
      enrichMarkerEntity(offer.marker.id),
      path: path,
      accepted: false,
    );
    await _refreshEnrichDay(path);
  }

  Future<bool> _acceptEnrichLoan(String path, EnrichLoanOffer offer) async {
    final v = vault;
    if (v == null) return false;
    final currentIndex = index;
    if (offer.channel == 'typed' && offer.equipment.isEmpty) return false;
    if (offer.isReturn) {
      final task = currentIndex == null
          ? null
          : openLoanFor(offer, openLoansByEquipment(currentIndex));
      if (task == null) return false;
      final source = path == note
          ? workspace.source
          : await v.storage.readText(path);
      final lines = source.split('\n');
      if (offer.line < 1 ||
          offer.line > lines.length ||
          lines[offer.line - 1].trim() != offer.text.trim()) {
        return false;
      }
      var returned = false;
      try {
        if (task.notePath == path) {
          final updated = await workspace.mutateNote(path, (current) {
            if (current != source) throw StateError('Note changed');
            return returnTypedLoan(
              current,
              offer,
              task,
              DateTime.now().toUtc(),
            );
          });
          if (!updated) return false;
        } else {
          final updated = await workspace.mutateNote(
            task.notePath,
            (current) => applyTaskStatus(
              current,
              task.id,
              'done',
              DateTime.now().toUtc(),
            ),
          );
          if (!updated) return false;
          returned = true;
          final removed = await workspace.mutateNote(path, (current) {
            if (current != source) throw StateError('Note changed');
            final result = current.split('\n')..removeAt(offer.line - 1);
            return result.join('\n');
          });
          if (!removed) throw StateError('Could not remove command');
        }
      } catch (_) {
        if (context.mounted) {
          showSnack(
            context,
            returned
                ? 'Loan returned, but the command could not be removed.'
                : 'Could not return that loan.',
          );
        }
        return false;
      }
      await _recordEnrichFeedback(
        EnrichMention(
          surface: offer.ledgerSurface,
          type: 'topic',
          line: offer.line,
        ),
        enrichLoanEntity,
        path: path,
        accepted: true,
      );
      await _refreshEnrichDay(path);
      return true;
    }
    final conflict = currentIndex == null
        ? null
        : openLoanFor(offer, openLoansByEquipment(currentIndex));
    final accepted = await acceptLoan(
      path: path,
      offer: offer,
      conflict: conflict,
      noteId: () => index?.notesByPath[path]?.id ?? path,
      now: DateTime.now,
      confirmDouble: (conflict) async {
        if (!context.mounted) return false;
        final confirmed = await showConfirmDialog(
          context,
          title: 'Already out',
          message:
              '${loanOutSinceText(conflict)}\n\nTrack another loan for the same equipment?',
          confirmLabel: 'Track anyway',
        );
        return confirmed && context.mounted && identical(vault, v);
      },
      recordFeedback: () => _recordEnrichFeedback(
        EnrichMention(
          surface: offer.ledgerSurface,
          type: 'topic',
          line: offer.line,
        ),
        enrichLoanEntity,
        path: path,
        accepted: true,
      ),
      readSource: () async =>
          path == note ? workspace.source : await v.storage.readText(path),
      readMentions: () => _readMentions(v, path),
      mutateNote: (transform) => workspace.mutateNote(path, transform),
      mutationIsCurrent: (tracked) =>
          path != note || workspace.source == tracked,
      readSidecar: () async =>
          await readEnrichRecord(v.storage, path) ??
          (throw StateError('No enrichment record for $path')),
      writeSidecar: (json) => writeEnrichRecord(v.storage, path, json),
    );
    if (accepted) await _refreshEnrichDay(path);
    return accepted;
  }

  Future<void> _rejectEnrichLoan(String path, EnrichLoanOffer offer) async {
    await _recordEnrichFeedback(
      EnrichMention(
        surface: offer.ledgerSurface,
        type: 'topic',
        line: offer.line,
      ),
      enrichLoanEntity,
      path: path,
      accepted: false,
    );
    await _refreshEnrichDay(path);
  }

  Future<void> enrichOnce(
    Future<void> Function() action, {
    bool wait = false,
    VoidCallback? onBusy,
  }) => _enrichAnswers.run(
    action,
    onBusy: wait
        ? null
        : onBusy ?? () => mounted ? showSnack(context, _stillSaving) : null,
  );

  Future<void> _createFromEnrich(String path, EnrichMention mention) async {
    final created = await home.createEntity(
      initialName: mention.surface,
      initialKind: mention.type,
    );
    if (created != null) await acceptEnrich(path, mention, created);
  }

  Future<ProposalData> loadProposals(Vault v, VaultIndex currentIndex) {
    final revision = workspace.indexRevision;
    final cached = _proposalCache;
    if (cached != null && identical(cached.$1, v) && cached.$2 == revision) {
      return cached.$3;
    }
    final future = () async {
      final (:mentions, :ledger) = await readProposalInputs(v.storage);
      final all = proposedEntities(mentions, currentIndex, ledger);
      final proposals = weeklyProposals(all, ledger, DateTime.now());
      final rejected = {
        for (final row in ledger)
          if (!row.shown && !row.accepted) row.entity,
      };
      final candidates = [
        for (final entity in all)
          if (!rejected.contains('proposed:${entity.key}')) entity,
      ];
      final lines = <String, List<ProposedMention>>{};
      for (final entity in candidates) {
        lines[entity.key] = await proposedLines(
          entity,
          mentions,
          currentIndex,
          (path) async =>
              path == note ? workspace.source : await v.storage.readText(path),
        );
      }
      return (
        proposals: proposals,
        candidates: candidates,
        mentions: mentions,
        lines: lines,
      );
    }();
    _proposalCache = (v, revision, future);
    // A failed read is tried again at the next look, not kept.
    future.ignore();
    unawaited(
      future.then<void>(
        (_) {},
        onError: (Object _) {
          if (identical(_proposalCache?.$3, future)) {
            _proposalCache = null;
          }
        },
      ),
    );
    return future;
  }

  Future<void> _recordProposal(
    Vault v,
    ProposedEntity entity, {
    required bool accepted,
    bool shown = false,
    String? type,
  }) async {
    final device = vaultRegistry?.deviceId;
    if (device == null) return;
    await appendEnrichLedger(
      v,
      shown ? enrichShownDir : enrichFeedbackDir,
      device,
      [
        EnrichFeedback(
          surface: entity.name,
          entity: 'proposed:${entity.key}',
          accepted: accepted,
          shown: shown,
          note: entity.notes.first,
          at: DateTime.now().toUtc().toIso8601String(),
          context: [
            if (type != null) 'type:$type',
            if (type != null)
              for (final source in entity.sources) 'src:$source',
          ],
        ),
      ],
    );
  }

  Future<bool> _createProposal(
    Vault v,
    ProposalData proposalData,
    ProposedEntity entity,
    String type,
  ) async {
    final created = await home.createEntity(
      initialName: entity.name,
      initialKind: type,
    );
    if (created == null || !identical(vault, v)) return false;
    final variants = entity.surfaces.map(enrichKey).toSet();
    final paths = entity.notes
        .where(
          (path) => (proposalData.mentions[path]?.mentions ?? <EnrichMention>[])
              .any((mention) => variants.contains(enrichKey(mention.surface))),
        )
        .toSet()
        .toList();
    // One snack for the whole run; closing and reopening per note trips
    // the Scaffold's snack bar queue assertion.
    final linking = ValueNotifier<int>(0);
    final progress = paths.isEmpty || !context.mounted
        ? null
        : showSnack(
            context,
            'Linking',
            content: ValueListenableBuilder<int>(
              valueListenable: linking,
              builder: (_, n, _) => Text('Linking $n of ${paths.length}'),
            ),
            duration: const Duration(days: 1),
          );
    try {
      await workspace.batchMutations(() async {
        for (var i = 0; i < paths.length; i++) {
          final path = paths[i];
          linking.value = i + 1;
          try {
            for (final mention in proposalData.mentions[path]!.mentions) {
              if (variants.contains(enrichKey(mention.surface))) {
                await acceptEnrich(path, mention, created, refresh: false);
              }
            }
          } on FileSystemException {
            // A note deleted since the proposal was built: skip it, link the rest.
          }
        }
      });
      _enrichMemoryCache = null;
      for (final path in paths) {
        await _refreshEnrichDay(path);
      }
    } finally {
      progress?.close();
      linking.dispose();
    }
    await _recordProposal(v, entity, accepted: true, type: type);
    _proposalCache = null;
    return true;
  }

  Future<void> _rejectProposal(Vault v, ProposedEntity entity) async {
    await _recordProposal(v, entity, accepted: false);
    _proposalCache = null;
  }

  Future<void> showProposalSheet(
    Vault v,
    ProposalData proposalData,
    ProposedEntity entity,
    BuildContext context, [
    Future<bool> Function(ProposedEntity, String)? createProposal,
  ]) => showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (sheetContext) => ProposedEntitySheet(
      entity: entity,
      mentions: proposalData.lines[entity.key] ?? const [],
      onCreate: (type) async {
        if (await (createProposal?.call(entity, type) ??
                _createProposal(v, proposalData, entity, type)) &&
            sheetContext.mounted) {
          Navigator.pop(sheetContext);
        }
      },
      onReject: () async {
        await _rejectProposal(v, entity);
        if (sheetContext.mounted) Navigator.pop(sheetContext);
      },
    ),
  );

  Future<void> showEnrichIncoming({String? day}) async {
    final v = vault;
    final currentIndex = index;
    if (v == null || currentIndex == null) return;
    await _loadEnrichSkipped(v);
    if (!context.mounted || !identical(vault, v)) return;
    var proposalData = (
      proposals: <ProposedEntity>[],
      candidates: <ProposedEntity>[],
      mentions: <String, EnrichMentions>{},
      lines: <String, List<ProposedMention>>{},
    );
    final removedProposals = <String>{};
    VoidCallback? updateProposals;

    Future<bool> createProposal(ProposedEntity entity, String type) async {
      removedProposals.add(entity.key);
      updateProposals?.call();
      var created = false;
      try {
        created = await _createProposal(v, proposalData, entity, type);
        return created;
      } finally {
        if (!created) {
          removedProposals.remove(entity.key);
          updateProposals?.call();
        }
      }
    }

    Future<void> rejectProposal(ProposedEntity entity) async {
      await _rejectProposal(v, entity);
      removedProposals.add(entity.key);
    }

    Future<void> showProposal(
      ProposedEntity entity,
      BuildContext context,
    ) async {
      await showProposalSheet(v, proposalData, entity, context, createProposal);
      if (_proposalCache == null) removedProposals.add(entity.key);
    }

    List<String>? paths;
    var cursor = 0;
    var more = false;
    var audioOffset = 0;
    var ocrOffset = 0;
    List<Decision>? decisionSnapshot;
    Object? loadError;
    String? problem;
    var unreadLogs = false;
    final views = <String, EnrichView>{};
    final decidedClusters = <String>{};
    final decidedFills = <String>{};
    // Pages whose format fixes were applied; hidden until the next report.
    final fixedHealth = <String>{};
    Future<Map<String, EnrichView>> load({
      bool next = false,
      String? refreshPath,
    }) async {
      final indexRevision = workspace.indexRevision;
      paths ??=
          currentIndex.notesByPath.keys
              .where(
                (path) => day == null ? path.startsWith('daily/') : day == path,
              )
              .toList()
            ..sort((a, b) => b.compareTo(a));
      final page = <String>[];
      if (next) {
        final end = (cursor + 7).clamp(0, paths!.length);
        page.addAll(paths!.sublist(cursor, end));
        cursor = end;
      }
      if (refreshPath != null) page.add(refreshPath);
      more = cursor < paths!.length;
      final eligiblePage = page
          .where((path) => currentIndex.notesByPath.containsKey(path))
          .toList();
      if (eligiblePage.isEmpty) {
        return {
          for (final path
              in views.keys.toList()..sort((a, b) => b.compareTo(a)))
            path: views[path]!,
        };
      }
      final memory = await _enrichMemory(v, currentIndex);
      if (workspace.indexRevision != indexRevision) return {};
      final pageViews = await _applyEnrichmentPage(
        eligiblePage,
        memory,
        currentIndex,
        indexRevision,
      );
      if (workspace.indexRevision != indexRevision) return {};
      for (final path in eligiblePage) {
        views.remove(path);
        final view = pageViews[path] ?? _noEnrich;
        if (!identical(vault, v)) return {};
        if (pageViews.containsKey(path)) _pruneEnrichSkipped(v, path, view);
        if (view.decisions.isEmpty &&
            view.tags.isEmpty &&
            view.markers.isEmpty &&
            view.loans.isEmpty) {
          continue;
        }
        views[path] = view;
      }
      final ordered = views.keys.toList()..sort((a, b) => b.compareTo(a));
      return {for (final path in ordered) path: views[path]!};
    }

    var healCards = (
      cards: <HealCard>[],
      recent: <HealRecord>[],
      refused: null as String?,
    );
    var slmCards = <ClassReadiness>[];
    var factCards = <WaitingFact>[];
    var agentEdits = <AgentEditRow>[];
    Future<
      (
        Map<String, EnrichView>,
        List<OcrReviewRow>,
        List<AudioProposal>,
        List<HealthFinding>,
        List<Map<String, dynamic>>,
        List<FillDraft>,
      )
    >
    loadQueue({bool next = false, String? refreshPath}) async {
      try {
        final device = vaultRegistry?.deviceId;
        if (device != null) await _writeWaitingAnswers(v, device);
        final proposalsFuture = loadProposals(v, currentIndex);
        final mentionsFuture = load(next: next, refreshPath: refreshPath);
        final decisionsFuture = decisionSnapshot == null
            ? loadDecisions(
                v.storage,
                includeEnrichment: false,
                onUnreadable: (_) => unreadLogs = true,
              )
            : Future.value(decisionSnapshot!);
        proposalData = await proposalsFuture;
        final shown = _proposalShown;
        for (final entity in proposalData.proposals) {
          if (!removedProposals.contains(entity.key) &&
              shown.add((v, entity.key))) {
            await _recordProposal(v, entity, accepted: false, shown: true);
          }
        }
        final mentions = await mentionsFuture;
        final decisions = await decisionsFuture;
        decisionSnapshot ??= decisions;
        final proposalRows = <Map<String, dynamic>>[];
        try {
          final proposalJson =
              jsonDecode(
                    await v.storage.readText('_system/clusters/proposals.json'),
                  )
                  as Map;
          for (final row in (proposalJson['changes'] as List? ?? const [])) {
            if (row is Map &&
                const {'rename', 'merge', 'split'}.contains(row['kind']) &&
                row['id'] is String &&
                !decidedClusters.contains(row['id'])) {
              proposalRows.add(Map<String, dynamic>.from(row));
            }
          }
        } catch (_) {}
        if (day != null) {
          return (
            mentions,
            <OcrReviewRow>[],
            <AudioProposal>[],
            <HealthFinding>[],
            proposalRows,
            <FillDraft>[],
          );
        }
        try {
          healCards = await workspace.loadHealCards();
        } catch (error, stack) {
          AppLog.instance?.record('load repair cards', error, stack);
          healCards = (
            cards: <HealCard>[],
            recent: <HealRecord>[],
            refused: null,
          );
        }
        try {
          slmCards = await loadSlmCards(v.storage, currentIndex);
        } catch (error, stack) {
          AppLog.instance?.record('load model cards', error, stack);
          slmCards = <ClassReadiness>[];
        }
        try {
          factCards = !workspace.shows(Surface.todayFactDecisions)
              ? []
              : await waitingFacts(v.storage);
        } catch (error, stack) {
          AppLog.instance?.record('load decisions', error, stack);
          factCards = [];
        }
        agentEdits = await waitingAgentEdits(v.storage).onError((error, stack) {
          AppLog.instance?.record('load agent suggestions', error!, stack);
          return <AgentEditRow>[];
        });
        final queue = await Future.wait<Object>([
          loadOcrReviewRows(
            v.storage,
            workspace.mounts.map((mount) => mount.id),
            decisions,
            offset: ocrOffset,
            summary: home.actionableSidecars,
          ),
          loadAudioProposals(
            v.storage,
            decisions,
            offset: audioOffset,
            summary: home.actionableSidecars,
          ),
          loadHealthFindings(v.storage).then(
            (all) =>
                withoutRepairCards(all, healCards.cards.map((c) => c.record)),
          ),
          loadFillDrafts(v.storage, decisions),
        ]);
        return (
          mentions,
          queue[0] as List<OcrReviewRow>,
          queue[1] as List<AudioProposal>,
          queue[2] as List<HealthFinding>,
          proposalRows,
          queue[3] as List<FillDraft>,
        );
      } catch (error, stack) {
        AppLog.instance?.record('load Incoming', error, stack);
        loadError = error;
        return (
          <String, EnrichView>{},
          <OcrReviewRow>[],
          <AudioProposal>[],
          <HealthFinding>[],
          <Map<String, dynamic>>[],
          <FillDraft>[],
        );
      }
    }

    var future = loadQueue(next: true);
    if (!context.mounted) return;
    await showAppSheet<void>(
      context,
      isScrollControlled: true,
      bare: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) {
          updateProposals = () {
            if (context.mounted) setSheetState(() {});
          };
          Future<bool> fill(FillDraft draft, bool accept) async {
            final done = await home.decideFill(draft, accept);
            if (done) decidedFills.add(draft.item);
            return done;
          }

          // An action that answers false was not done: its card stays.
          void decide(
            Future<void> Function() action, {
            String? path,
            Decision? decision,
          }) {
            unawaited(
              enrichOnce(
                onBusy: () {
                  problem = _stillSaving;
                  updateProposals?.call();
                },
                () async {
                  var notSaved = true;
                  var failed = _notSaved;
                  problem = null;
                  try {
                    final Future<Object?> done = action();
                    notSaved = await done == false;
                  } catch (error, stack) {
                    AppLog.instance?.record('incoming', error, stack);
                    if (error is DecisionNotRecorded) failed = pageChangedText;
                  }
                  if (notSaved) problem = failed;
                  if (decision case final row?
                      when !notSaved && row.device.isNotEmpty) {
                    decisionSnapshot = [...?decisionSnapshot, row];
                  }
                  if (context.mounted) {
                    setSheetState(() {
                      future = loadQueue(refreshPath: path);
                    });
                  }
                },
              ),
            );
          }

          Future<bool> decideCluster(String id, String action) async {
            final device = vaultRegistry?.deviceId;
            if (device == null) return false;
            await home.appendIncomingDecision(
              v,
              device,
              Decision(
                at: DateTime.now().toIso8601String(),
                device: device,
                item: id,
                source: 'clusters',
                action: action,
                target: id,
              ),
            );
            return decidedClusters.add(id);
          }

          void decideOcr(OcrReviewRow row, String action) {
            final decision = Decision(
              at: DateTime.now().toIso8601String(),
              device: vaultRegistry?.deviceId ?? '',
              item: row.id,
              source: 'ocr',
              action: action,
            );
            Future<bool> save() async {
              if (decision.device.isEmpty) return false;
              await home.appendIncomingDecision(v, decision.device, decision);
              return true;
            }

            decide(save, decision: decision);
          }

          // One scroll for the whole sheet: the controller below drives both
          // the content and the drag from 3/4 height up to the status bar.
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: .75,
            minChildSize: .5,
            maxChildSize: 1,
            snap: true,
            snapSizes: const [.75, 1],
            builder: (context, scrollController) => Material(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              clipBehavior: Clip.antiAlias,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(kRadiusExtraLarge),
                ),
              ),
              child:
                  FutureBuilder<
                    (
                      Map<String, EnrichView>,
                      List<OcrReviewRow>,
                      List<AudioProposal>,
                      List<HealthFinding>,
                      List<Map<String, dynamic>>,
                      List<FillDraft>,
                    )
                  >(
                    future: future,
                    builder: (context, snapshot) {
                      final views = snapshot.data?.$1;
                      final rows = snapshot.data?.$2 ?? <OcrReviewRow>[];
                      final audio = snapshot.data?.$3 ?? <AudioProposal>[];
                      final health = [
                        for (final finding
                            in snapshot.data?.$4 ?? <HealthFinding>[])
                          if (finding.format == null ||
                              !fixedHealth.contains(finding.path))
                            finding,
                      ];
                      final fills = (snapshot.data?.$6 ?? <FillDraft>[])
                          .where((d) => !decidedFills.contains(d.item))
                          .toList();
                      final clusters =
                          snapshot.data?.$5 ?? <Map<String, dynamic>>[];
                      final bookings = day == null
                          ? oltIncomingOnDay(
                              home.olt.cache,
                              home.olt.decided,
                              isoDay(DateTime.now()),
                              pending: true,
                            ).where((note) => note.kind == 'booking').toList()
                          : <NoteRef>[];
                      return ListView(
                        key: const ValueKey('enrich-sheet-scroll'),
                        controller: scrollController,
                        padding: EdgeInsets.only(
                          bottom: MediaQuery.viewPaddingOf(context).bottom,
                        ),
                        children: [
                          Center(
                            child: Container(
                              key: const ValueKey('enrich-sheet-handle'),
                              width: 32,
                              height: 4,
                              margin: const EdgeInsets.only(
                                top: kSpace12,
                                bottom: kSpace4,
                              ),
                              decoration: BoxDecoration(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant.withAlpha(100),
                                borderRadius: BorderRadius.circular(
                                  kRadiusSmall,
                                ),
                              ),
                            ),
                          ),
                          ListTile(
                            title: const Text('Incoming'),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'Regroup',
                                  icon: const Icon(Icons.hub),
                                  onPressed: () async {
                                    final currentIndex = index;
                                    if (currentIndex == null) {
                                      showSnack(
                                        context,
                                        'Still reading your pages. Try again soon.',
                                      );
                                      return;
                                    }
                                    await guarded(
                                      context,
                                      'regroup the topics',
                                      () async {
                                        await runClusterStep(
                                          v.storage,
                                          currentIndex,
                                          now: DateTime.now(),
                                        );
                                        await workspace.reloadClusterSnapshot();
                                        await workspace.refreshDerived();
                                        if (!context.mounted) return null;
                                        setSheetState(() {
                                          future = loadQueue();
                                        });
                                        showSnack(context, 'Topics regrouped');
                                        return null;
                                      },
                                    );
                                  },
                                ),
                                IconButton(
                                  tooltip: 'Run suggestions now',
                                  icon: const Icon(Icons.refresh),
                                  onPressed: () async {
                                    final asked = await requestSuggestions(
                                      v.storage,
                                    );
                                    if (!context.mounted) return;
                                    showSnack(
                                      context,
                                      asked
                                          ? 'Suggestions will update in a few minutes'
                                          : 'Could not ask for new suggestions. Try again.',
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                          if (problem case final text?)
                            ListTile(title: Text(text)),
                          if (_enrichRetry.waiting(
                            _answerOwner(v, workspace.entry?.id),
                            enrichFeedbackDir,
                          ))
                            const ListTile(title: Text(answerWaitsText)),
                          if (unreadLogs)
                            const ListTile(
                              title: Text(
                                'Some earlier answers could not be read, so '
                                'answered items may show again.',
                              ),
                            ),
                          for (final change in clusters)
                            TopicChangeTile(
                              change: change,
                              snapshot: workspace.clusterSnapshot,
                              onAccept: () => decide(
                                () => decideCluster(
                                  change['id'] as String,
                                  'accepted',
                                ),
                              ),
                              onReject: () => decide(
                                () => decideCluster(
                                  change['id'] as String,
                                  'rejected',
                                ),
                              ),
                            ),
                          // Agent memory decisions (ADR 0009, AMS.5): the
                          // same human decision row as `anthorum facts`.
                          for (final item in factCards)
                            FactDecisionTile(
                              fact: item.fact,
                              status: item.status,
                              now: item.now,
                              onAccept: () => decide(
                                () => acceptWaitingFact(v.storage, item),
                              ),
                              onRetract: () => decide(() async {
                                await recordFactDecision(
                                  v.storage,
                                  item.fact,
                                  'retracted',
                                );
                              }),
                            ),
                          // What agents suggest to change in pages (SL.8).
                          ...agentProposalTiles(
                            agentEdits,
                            (proposal, accept) => decide(
                              () => home.decideAgentProposal(proposal, accept),
                            ),
                          ),
                          if (loadError != null || snapshot.hasError)
                            ListTile(
                              title: const Text('Could not load suggestions'),
                              trailing: TextButton(
                                onPressed: () => setSheetState(() {
                                  decisionSnapshot = null;
                                  loadError = null;
                                  future = loadQueue();
                                }),
                                child: const Text('Try again'),
                              ),
                            )
                          else if (views == null)
                            const Center(child: LoadingIndicator())
                          else if (views.isEmpty &&
                              proposalData.proposals
                                  .where(
                                    (p) => !removedProposals.contains(p.key),
                                  )
                                  .isEmpty &&
                              rows.isEmpty &&
                              audio.isEmpty &&
                              fills.isEmpty &&
                              agentEdits.isEmpty &&
                              health.isEmpty &&
                              healCards.cards.isEmpty &&
                              healCards.recent.isEmpty &&
                              slmCards.isEmpty &&
                              bookings.isEmpty)
                            ListTile(
                              title: Text(
                                more
                                    ? 'No suggestions in these days'
                                    : 'No suggestions',
                              ),
                            ),
                          for (final type in reviewQueueTypes) ...[
                            if (type == ReviewQueueType.heal &&
                                (healCards.cards.isNotEmpty ||
                                    healCards.recent.isNotEmpty)) ...[
                              ListTile(title: Text(type.label)),
                              HealCardsPanel(
                                cards: healCards.cards,
                                recent: healCards.recent,
                                onOpen: (path) {
                                  Navigator.of(context).pop();
                                  unawaited(home.openNote(path));
                                },
                                titleOf: (path) =>
                                    currentIndex.notesByPath[path]?.title ??
                                    path
                                        .split('/')
                                        .last
                                        .replaceFirst('.typ', ''),
                                onAccept: (card) async => decide(
                                  () async =>
                                      await workspace.acceptHealCard(card) !=
                                      HealOutcome.failed,
                                ),
                                onDecline: (card) async => decide(
                                  () => workspace.declineHealCard(card),
                                ),
                                onLater: (card) async =>
                                    decide(() => workspace.laterHealCard(card)),
                                onUndo: (record) async => decide(
                                  () async =>
                                      await workspace.undoHealFix(record) !=
                                      HealOutcome.failed,
                                ),
                              ),
                            ],
                            if (type == ReviewQueueType.health &&
                                health.isNotEmpty) ...[
                              ListTile(title: Text(type.label)),
                              for (final (path, findings) in healthByPage(
                                splitProtected(health).open,
                              ))
                                if (path.startsWith('_system/'))
                                  ListTile(title: Text(healthLabels(findings)))
                                else
                                  ListTile(
                                    title: Text(path),
                                    subtitle: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(healthLabels(findings)),
                                        Wrap(
                                          spacing: kSpace8,
                                          children: [
                                            if (findings
                                                    .where(
                                                      (f) =>
                                                          f.format?.fix != null,
                                                    )
                                                    .toList()
                                                case final fixable
                                                when fixable.isNotEmpty)
                                              TextButton(
                                                onPressed: () async {
                                                  final formats = [
                                                    for (final f in fixable)
                                                      f.format!,
                                                  ];
                                                  if (!await confirmFormatFixes(
                                                        context,
                                                        path,
                                                        formats,
                                                      ) ||
                                                      !identical(vault, v)) {
                                                    return;
                                                  }
                                                  final applied =
                                                      await workspace
                                                          .applyFormatFixes(
                                                            path,
                                                            formats,
                                                          );
                                                  if (!context.mounted) return;
                                                  showSnack(
                                                    context,
                                                    applied == null
                                                        ? 'Could not fix $path'
                                                        : applied ==
                                                              formats.length
                                                        ? 'Fixed $applied'
                                                        : 'Fixed $applied; the rest changed since the check',
                                                  );
                                                  setSheetState(() {
                                                    if (applied != null) {
                                                      fixedHealth.add(path);
                                                    }
                                                    future = loadQueue();
                                                  });
                                                },
                                                child: Text(
                                                  'Fix ${fixable.length} ${fixable.length == 1 ? 'line' : 'lines'}',
                                                ),
                                              ),
                                            TextButton(
                                              onPressed: () async {
                                                Navigator.of(context).pop();
                                                await home.openNote(path);
                                              },
                                              child: const Text('Open page'),
                                            ),
                                            TextButton(
                                              onPressed: () async {
                                                Navigator.of(context).pop();
                                                if (await home.openNote(path) &&
                                                    mounted) {
                                                  home.setEditorMode('source');
                                                }
                                              },
                                              child: const Text('Edit source'),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                              if (splitProtected(health).protected
                                  case final protected
                                  when protected.isNotEmpty)
                                ExpansionTile(
                                  key: const ValueKey('health-protected-group'),
                                  title: Text(
                                    'Protected folder (${healthByPage(protected).length} page${healthByPage(protected).length == 1 ? '' : 's'})',
                                  ),
                                  subtitle: const Text(kProtectedHealthReason),
                                  children: [
                                    for (final (path, _) in healthByPage(
                                      protected,
                                    ))
                                      ListTile(
                                        title: Text(path),
                                        subtitle: Wrap(
                                          children: [
                                            TextButton(
                                              onPressed: () async {
                                                Navigator.of(context).pop();
                                                await home.openNote(path);
                                              },
                                              child: const Text('Open page'),
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                            ],
                            if (type == ReviewQueueType.mentions &&
                                proposalData.proposals.any(
                                  (p) => !removedProposals.contains(p.key),
                                ))
                              Column(
                                children: [
                                  const Text('New pages? · this week'),
                                  for (final entity in proposalData.proposals)
                                    if (!removedProposals.contains(entity.key))
                                      ProposedEntityCard(
                                        entity: entity,
                                        exampleLine:
                                            proposalData
                                                .lines[entity.key]
                                                ?.firstOrNull
                                                ?.line ??
                                            '',
                                        onCreate: () async {
                                          await createProposal(
                                            entity,
                                            entity.type,
                                          );
                                          if (context.mounted) {
                                            setSheetState(() {});
                                          }
                                        },
                                        onReject: () async {
                                          await rejectProposal(entity);
                                          if (context.mounted) {
                                            setSheetState(() {});
                                          }
                                        },
                                        onChangeType: () async {
                                          await showProposal(entity, context);
                                          if (context.mounted) {
                                            setSheetState(() {});
                                          }
                                        },
                                        onOpenInGraph: () async {
                                          const atlas = AtlasState(
                                            map: 'allFiles',
                                            allProposals: true,
                                          );
                                          final graph = buildAtlasMap(
                                            atlas,
                                            currentIndex,
                                            proposed: proposalData.proposals,
                                          );
                                          await Navigator.of(context).push(
                                            MaterialPageRoute<void>(
                                              builder: (graphContext) => Scaffold(
                                                appBar: AppBar(
                                                  title: const Text('Graph'),
                                                ),
                                                body: GraphView(
                                                  graph: graph,
                                                  atlas: atlas,
                                                  currentPath: null,
                                                  initialSelectedPath:
                                                      'proposed:${entity.key}',
                                                  onOpenPath: (path) =>
                                                      unawaited(openPath(path)),
                                                  onProposedTap: (path) {
                                                    final selected = proposalData
                                                        .proposals
                                                        .where(
                                                          (p) =>
                                                              'proposed:${p.key}' ==
                                                                  path &&
                                                              !removedProposals
                                                                  .contains(
                                                                    p.key,
                                                                  ),
                                                        )
                                                        .firstOrNull;
                                                    if (selected != null) {
                                                      unawaited(
                                                        showProposal(
                                                          selected,
                                                          graphContext,
                                                        ),
                                                      );
                                                    }
                                                  },
                                                ),
                                              ),
                                            ),
                                          );
                                          if (context.mounted) {
                                            setSheetState(() {});
                                          }
                                        },
                                      ),
                                ],
                              ),
                            if (type == ReviewQueueType.mentions &&
                                views != null &&
                                views.isNotEmpty) ...[
                              const ListTile(title: Text('Review')),
                              for (final entry in views.entries)
                                EnrichReview(
                                  onShown: (surface, entity) => unawaited(
                                    _recordEnrichShown(
                                      v,
                                      entry.key,
                                      surface,
                                      entity,
                                    ),
                                  ),
                                  dayLabel: enrichDayLabel(entry.key),
                                  decisions: entry.value.decisions,
                                  source: entry.value.source,
                                  pages: currentIndex.notesByPath.values
                                      .toList(),
                                  tags: entry.value.tags,
                                  markers: entry.value.markers,
                                  loans: entry.value.loans,
                                  articleTags: entry.value.articleTags,
                                  onAcceptArticleTag: (t) =>
                                      _acceptEnrichArticleTag(entry.key, t),
                                  onRejectArticleTag: (t) =>
                                      _rejectEnrichArticleTag(entry.key, t),
                                  openLoans: openLoansByEquipment(currentIndex),
                                  skipped:
                                      enrichSkipped.notes[entry.key] ??
                                      const {},
                                  onSkipLine: (key) => rebuild(() {
                                    if (!identical(vault, v)) return;
                                    enrichSkipped.skip(entry.key, key);
                                    _saveEnrichSkipped(v);
                                  }),
                                  batch: (body) =>
                                      enrichOnce(wait: true, () async {
                                        problem = null;
                                        try {
                                          await body();
                                        } catch (error, stack) {
                                          AppLog.instance?.record(
                                            'incoming',
                                            error,
                                            stack,
                                          );
                                          problem = _notSaved;
                                        }
                                        if (context.mounted) {
                                          setSheetState(() {
                                            future = loadQueue(
                                              refreshPath: entry.key,
                                            );
                                          });
                                        }
                                      }),
                                  onAcceptLoan: (offer) =>
                                      _acceptEnrichLoan(entry.key, offer),
                                  onRejectLoan: (offer) =>
                                      _rejectEnrichLoan(entry.key, offer),
                                  onAcceptMarker: (offer) =>
                                      _acceptEnrichMarker(entry.key, offer),
                                  onRejectMarker: (offer) =>
                                      _rejectEnrichMarker(entry.key, offer),
                                  onRejectTag: (tag) =>
                                      _rejectEnrichTag(entry.key, tag),
                                  onAcceptTag: (tag) =>
                                      _acceptEnrichTag(entry.key, tag),
                                  appliedTags:
                                      currentIndex.notesByPath[entry.key]?.tags
                                          .toSet() ??
                                      const {},
                                  onAccept: (mention, target) =>
                                      acceptEnrich(entry.key, mention, target),
                                  onReject: (mention, target) =>
                                      rejectEnrich(entry.key, mention, target),
                                  onIgnore: (mention) =>
                                      _ignoreEnrich(entry.key, mention),
                                  onCreate: (mention) =>
                                      _createFromEnrich(entry.key, mention),
                                ),
                            ],
                            if (type == ReviewQueueType.audio &&
                                audio.isNotEmpty) ...[
                              ListTile(title: Text(type.label)),
                              for (final proposal in audio)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: kSpace16,
                                    vertical: kSpace8,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(proposal.text),
                                      Text(
                                        '${proposal.note}${proposal.date == null ? '' : ' · ${proposal.date}'}',
                                        style: Theme.of(
                                          context,
                                        ).textTheme.bodySmall,
                                      ),
                                      Row(
                                        children: [
                                          ActionChip(
                                            label: Text(
                                              proposal.kind == 'agenda'
                                                  ? 'Add to agenda'
                                                  : proposal.kind == 'alias'
                                                  ? 'Set title'
                                                  : proposal.kind == 'tags'
                                                  ? 'Add tags'
                                                  : 'Add task',
                                            ),
                                            onPressed: () => decide(
                                              () => home.decideAudioProposal(
                                                proposal,
                                                true,
                                              ),
                                              decision: Decision(
                                                at: DateTime.now()
                                                    .toIso8601String(),
                                                device:
                                                    vaultRegistry?.deviceId ??
                                                    '',
                                                item: proposal.id,
                                                source: proposal.source,
                                                action: 'accepted',
                                              ),
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: 'Reject audio proposal',
                                            icon: const Icon(AppIcons.close),
                                            onPressed: () => decide(
                                              () => home.decideAudioProposal(
                                                proposal,
                                                false,
                                              ),
                                              decision: Decision(
                                                at: DateTime.now()
                                                    .toIso8601String(),
                                                device:
                                                    vaultRegistry?.deviceId ??
                                                    '',
                                                item: proposal.id,
                                                source: proposal.source,
                                                action: 'rejected',
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              if (audio.length == 20)
                                TextButton(
                                  onPressed: () => setSheetState(() {
                                    audioOffset += 20;
                                    future = loadQueue();
                                  }),
                                  child: const Text('Show older audio'),
                                ),
                            ],
                            if (type == ReviewQueueType.fill &&
                                fills.isNotEmpty) ...[
                              ListTile(title: Text(type.label)),
                              for (final draft in fills)
                                ListTile(
                                  key: ValueKey('fill-${draft.item}'),
                                  title: Text('Info for ${draft.title}'),
                                  subtitle: Text(
                                    [
                                      for (final entry
                                          in draft.properties.entries)
                                        '${entry.key}: ${entry.value}',
                                      for (final entry
                                          in draft.sections.entries)
                                        '${entry.key}: ${entry.value}',
                                    ].join('\n'),
                                    maxLines: 6,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: Wrap(
                                    children: [
                                      TextButton(
                                        onPressed: () =>
                                            decide(() => fill(draft, true)),
                                        child: const Text('Add to page'),
                                      ),
                                      TextButton(
                                        onPressed: () =>
                                            decide(() => fill(draft, false)),
                                        child: const Text('Reject'),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                            if (type == ReviewQueueType.ocr &&
                                rows.isNotEmpty) ...[
                              ListTile(title: Text(type.label)),
                              for (final row in rows)
                                ListTile(
                                  title: Text(row.dataset),
                                  subtitle: Text(row.fields),
                                  trailing: Wrap(
                                    children: [
                                      IconButton(
                                        tooltip: 'Accept',
                                        icon: const Icon(Icons.check),
                                        onPressed: () =>
                                            decideOcr(row, 'accepted'),
                                      ),
                                      IconButton(
                                        tooltip: 'Reject',
                                        icon: const Icon(AppIcons.close),
                                        onPressed: () =>
                                            decideOcr(row, 'rejected'),
                                      ),
                                    ],
                                  ),
                                ),
                              if (rows.length == 20)
                                TextButton(
                                  onPressed: () => setSheetState(() {
                                    ocrOffset += 20;
                                    future = loadQueue();
                                  }),
                                  child: const Text('Show older OCR'),
                                ),
                            ],
                            if (type == ReviewQueueType.bookings &&
                                bookings.isNotEmpty) ...[
                              ListTile(title: Text(type.label)),
                              for (final booking in bookings)
                                ListTile(
                                  title: Text(booking.title),
                                  subtitle: Text(
                                    '${booking.date ?? ''} · ${booking.properties['places'] ?? ''}',
                                  ),
                                  trailing: Wrap(
                                    children: [
                                      IconButton(
                                        tooltip: 'Accept booking',
                                        icon: const Icon(Icons.check),
                                        onPressed: () => decide(
                                          () => home.decideIncoming(
                                            booking,
                                            'accepted',
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Reject booking',
                                        icon: const Icon(AppIcons.close),
                                        onPressed: () => decide(
                                          () => home.decideIncoming(
                                            booking,
                                            'rejected',
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                            if (type == ReviewQueueType.slm &&
                                slmCards.isNotEmpty) ...[
                              ListTile(title: Text(type.label)),
                              for (final card in slmCards)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: kSpace16,
                                    vertical: kSpace8,
                                  ),
                                  child: SlmCard(
                                    key: ValueKey('slm-card-${card.kind}'),
                                    readiness: card,
                                    onAnswer: (answer) => decide(() async {
                                      final device = vaultRegistry?.deviceId;
                                      if (device == null) return;
                                      await answerSlmCard(
                                        v.storage,
                                        device,
                                        card.kind,
                                        answer,
                                      );
                                    }),
                                  ),
                                ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: kSpace16,
                                ),
                                child: Text(
                                  'Other classes appear here when they have '
                                  'enough decisions.',
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurfaceVariant,
                                      ),
                                ),
                              ),
                            ],
                          ],
                          if (views != null && more)
                            TextButton(
                              onPressed:
                                  snapshot.connectionState ==
                                      ConnectionState.done
                                  ? () => setSheetState(() {
                                      future = loadQueue(next: true);
                                    })
                                  : null,
                              child: const Text('Show older'),
                            ),
                        ],
                      );
                    },
                  ),
            ),
          );
        },
      ),
    );
  }
}
