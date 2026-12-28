import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart'
    show
        acceptWaitingFact,
        AgentProposal,
        ClassReadiness,
        Decision,
        EnrichArticleTag,
        PageFormatFinding,
        HealOutcome,
        loadDecisions,
        recordFactDecision,
        runClusterStep,
        WaitingFact,
        waitingFacts;
import 'package:anthorum_core/enrich.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum_ui/extension.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../enrich_support.dart';
import 'package:anthorum_ui/graph.dart';
import '../incoming_day.dart';
import '../incoming_writes.dart';
import 'package:anthorum_core/models.dart';
import '../processing_jobs.dart';
import '../review_queue.dart';
import 'package:anthorum_ui/surfaces.dart';
import '../vault.dart';
import '../widgets/agent_proposal_tile.dart';
import '../widgets/enrich_review.dart';
import '../widgets/fact_decision_tile.dart';
import '../widgets/format_fix_dialog.dart';
import '../widgets/heal_cards.dart';
import '../widgets/incoming/did_by_itself.dart';
import '../widgets/incoming/duplicate_cards.dart';
import '../widgets/incoming/incoming_screen.dart';
import '../widgets/incoming/learned_list.dart';
import '../widgets/incoming/processing_list.dart';
import '../widgets/screenshot_strip.dart';
import '../widgets/settings_sheet.dart' show kSettingsRoute;
import 'package:anthorum_ui/widgets/proposed_entities.dart';
import '../widgets/slm_card.dart';
import '../widgets/topic_change_tile.dart';
import 'enrich_view.dart';
import 'home_flow.dart';

/// What [IncomingScreenFlow] needs from the home screen besides [HomeHost].
abstract interface class IncomingScreenHost implements HomeHost {
  Future<bool> acceptEnrich(
    String path,
    EnrichMention mention,
    NoteRef target, {
    bool refresh,
  });

  Future<void> acceptEnrichArticleTag(String dayPath, EnrichArticleTag t);

  Future<bool> acceptEnrichLoan(String path, EnrichLoanOffer offer);

  Future<void> acceptEnrichMarker(String path, EnrichMarkerOffer offer);

  Future<void> acceptEnrichTag(String path, String tag);

  ActionableSidecarSummary get actionableSidecars;

  /// Writes the answer to something of the day and says when it could not.
  Future<void> answerIncoming(NoteRef note, String action);

  bool answersWait(Vault v);

  Future<void> appendIncomingDecision(Vault v, String device, Decision row);

  Future<Map<String, EnrichView>> applyEnrichmentPage(
    List<String> paths,
    EnrichMemory memory,
    VaultIndex currentIndex,
    int currentIndexRevision,
  );

  Future<void> createFromEnrich(String path, EnrichMention mention);

  Future<bool> createProposedPage(
    Vault v,
    ProposalData proposalData,
    ProposedEntity entity,
    String type,
  );

  Future<bool> decideAgentProposal(AgentProposal proposal, bool accept);

  Future<bool> decideAudioProposal(AudioProposal proposal, bool accept);

  Future<bool> decideFill(FillDraft draft, bool accept);

  Future<bool> decideIncoming(NoteRef note, String action);

  Future<EnrichMemory> enrichMemory(Vault v, VaultIndex currentIndex);

  Future<void> enrichOnce(
    Future<void> Function() action, {
    bool wait,
    VoidCallback? onBusy,
  });

  Future<void> ignoreEnrich(String path, EnrichMention mention);

  Future<void> loadEnrichSkipped(Vault v);

  Future<ProposalData> loadProposals(Vault v, VaultIndex currentIndex);

  ExtensionLife get extensions;

  Future<bool> openNote(
    String path, {
    String? heading,
    String? passage,
    int? generation,
    bool rememberView,
    String? searchQuery,
    int? searchOffset,
  });

  bool get proposalAnswered;

  void pruneEnrichSkipped(Vault v, String path, EnrichView view);

  Future<void> recordEnrichShown(
    Vault v,
    String path,
    String surface,
    String entity,
  );

  Future<void> recordProposalShown(Vault v, ProposedEntity entity);

  Future<void> rejectEnrich(String path, EnrichMention mention, NoteRef target);

  Future<void> rejectEnrichArticleTag(String dayPath, EnrichArticleTag t);

  Future<void> rejectEnrichLoan(String path, EnrichLoanOffer offer);

  Future<void> rejectEnrichMarker(String path, EnrichMarkerOffer offer);

  Future<void> rejectEnrichTag(String path, String tag);

  Future<void> rejectProposedPage(Vault v, ProposedEntity entity);

  void setEditorMode(String next);

  Future<void> showProposalSheet(
    Vault v,
    ProposalData proposalData,
    ProposedEntity entity,
    BuildContext context, [
    Future<bool> Function(ProposedEntity, String)? createProposal,
  ]);

  void skipLine(Vault v, String path, String key);

  Set<String> skippedLines(String path);

  Future<void> writeWaitingAnswers(Vault v, String device);

  /// Asks, then removes what an import left in the pages.
  Future<void> cleanImportedPages();

  /// Fires when [dayNotes] or [dayFixes] may have changed.
  Listenable get dayChanges;

  /// What programs, conflicts and bots put on [day], besides its pages.
  List<NoteRef> dayNotes(String day);

  /// The formatting fixes of the open page, when it is the page of [day].
  List<PageFormatFinding> dayFixes(String day);

  Future<void> fixDayFormat(String path, List<PageFormatFinding> findings);

  /// How many rows the Problems view has.
  int get problemCount;

  Future<void> showProblems();

  int get primaryDestination;

  ProcessingJobs get processingJobs;

  /// The job at [path] was queued again.
  void processingJobWritten(Vault currentVault, String path);

  Future<Uint8List?> readAsset(String path);

  /// Shows the two versions of each page that has them, one after another.
  Future<void> reviewSyncConflicts();
}

/// The Incoming screen: what waits for an answer, what the app did by itself
/// and what it remembers.
class IncomingScreenFlow extends HomeFlow<IncomingScreenHost> {
  IncomingScreenFlow(super.home);

  /// How many questions wait in the open vault, for the row in More.
  final waiting = ValueNotifier<int>(0);

  /// The vault and index [waiting] was counted for, and when.
  (Vault, int)? _counted;
  DateTime? _countedAt;
  bool _counting = false;

  void dispose() => waiting.dispose();

  /// Counts again when the vault changed since the last time. More does not
  /// wait for it; a big vault is not read again within [_countAge].
  Future<void> count({bool always = false}) async {
    final v = vault;
    if (v == null || index == null || _counting) return;
    final now = (v, workspace.indexRevision);
    if (!identical(_counted?.$1, v)) waiting.value = 0;
    if (!always &&
        identical(_counted?.$1, v) &&
        (_counted == now ||
            DateTime.now().difference(_countedAt!) < _countAge)) {
      return;
    }
    _counting = true;
    final duplicates = DuplicateGroups(workspace);
    final asks = _Asks(home, duplicates, quiet: true);
    try {
      await duplicates.loaded;
      await asks.start();
      if (mounted &&
          identical(vault, v) &&
          asks.ready &&
          asks.loadError == null) {
        waiting.value = asks.count;
        _counted = now;
        _countedAt = DateTime.now();
      }
    } finally {
      asks.dispose();
      duplicates.dispose();
      _counting = false;
    }
  }

  static const _countAge = Duration(minutes: 5);

  /// Opens the screen at [start]. [day] is the day whose own rows come first,
  /// today when null, and [page] the page of that day.
  Future<void> show({
    IncomingPart start = IncomingPart.asks,
    String? day,
    String? page,
  }) async {
    final v = vault;
    if (v == null) return;
    await home.loadEnrichSkipped(v);
    if (!context.mounted || !identical(vault, v)) return;
    unawaited(home.processingJobs.refresh(v.storage));
    final duplicates = DuplicateGroups(workspace);
    final learned = Learned(workspace, did: didByItself(workspace));
    final asks = _Asks(home, duplicates, day: day, page: page);
    unawaited(asks.start());
    void counted() {
      if (asks.ready) waiting.value = asks.count;
    }

    asks.addListener(counted);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: const RouteSettings(name: kIncomingRoute),
        builder: (_) => IncomingScreen(
          start: start,
          waiting: waiting,
          // An answer in one part shows in another.
          onShown: (part) {
            if (part != IncomingPart.asks) unawaited(learned.load());
          },
          onRefresh: () => home.processingJobs.refresh(v.storage),
          actions: (context, part) => switch (part) {
            IncomingPart.asks => asks.actions(context),
            IncomingPart.did => [
              IconButton(
                tooltip: 'Refresh processing',
                icon: const Icon(Icons.refresh),
                onPressed: () => home.processingJobs.refresh(v.storage),
              ),
            ],
            IncomingPart.remembers => const [],
          },
          part: (context, part) => switch (part) {
            IncomingPart.asks => ListenableBuilder(
              listenable: asks,
              builder: (context, _) => asks.build(context),
            ),
            IncomingPart.did => DidPart(
              workspace: workspace,
              learned: learned,
              jobs: home.processingJobs,
              job: asks.job,
              onOpenPath: (path) => asks.leaveTo(context, path),
            ),
            IncomingPart.remembers => RemembersPart(
              learned: learned,
              onOpenPath: (path) => asks.leaveTo(context, path),
            ),
          },
        ),
      ),
    );
    if (asks.ready) {
      _counted = (v, workspace.indexRevision);
      _countedAt = DateTime.now();
    }
    // The screen still draws while it leaves.
    await WidgetsBinding.instance.endOfFrame;
    asks.dispose();
    learned.dispose();
    duplicates.dispose();
  }
}

/// What the questions are made of, read together.
typedef _Queue = ({
  Map<String, EnrichView> mentions,
  List<OcrReviewRow> ocr,
  List<AudioProposal> audio,
  List<HealthFinding> health,
  List<Map<String, dynamic>> clusters,
  List<FillDraft> fills,
});

/// The part "Asks you" of one opening of Incoming: what it loaded and what was
/// answered. It lives as long as the screen, also while another part shows.
class _Asks extends HomeFlow<IncomingScreenHost> with ChangeNotifier {
  _Asks(super.home, this.duplicates, {this.day, this.page, this.quiet = false})
    : v = home.workspace.vault!,
      currentIndex =
          home.workspace.index ??
          VaultIndex(notesByPath: {}, backlinksByTarget: {}) {
    if (!quiet) _around.addListener(_changedAround);
  }

  final Vault v;
  final DuplicateGroups duplicates;
  VaultIndex currentIndex;

  /// The day whose own rows come first, null for today.
  final String? day;

  /// A page to look at besides the last days.
  final String? page;

  /// Only counts: writes nothing and says nothing.
  final bool quiet;

  bool _disposed = false;

  /// What else this part shows.
  late final _around = Listenable.merge([
    workspace,
    home.dayChanges,
    home.processingJobs,
    duplicates,
  ]);

  @override
  void dispose() {
    _disposed = true;
    _around.removeListener(_changedAround);
    super.dispose();
  }

  void _changedAround() {
    if (!_started) unawaited(start());
    _update();
  }

  ProposalData proposalData = (
    proposals: <ProposedEntity>[],
    candidates: <ProposedEntity>[],
    mentions: <String, EnrichMentions>{},
    lines: <String, List<ProposedMention>>{},
  );
  final removedProposals = <String>{};
  List<String>? paths;
  int cursor = 0;
  bool more = false;
  int audioOffset = 0;
  int ocrOffset = 0;
  List<Decision>? decisionSnapshot;
  Object? loadError;
  String? problem;
  bool unreadLogs = false;
  final views = <String, EnrichView>{};
  final decidedClusters = <String>{};
  final decidedFills = <String>{};
  // Pages whose format fixes were applied; hidden until the next report.
  final fixedHealth = <String>{};
  var healCards = <HealCard>[];
  var slmCards = <ClassReadiness>[];
  var factCards = <WaitingFact>[];
  var agentEdits = <AgentEditRow>[];

  _Queue? data;
  bool _loading = false;
  bool _started = false;
  int _asked = 0;

  /// The questions were read once, so they can be counted.
  bool get ready => data != null;

  void _update() {
    if (!_disposed) notifyListeners();
  }

  /// Reads the questions once the pages are read.
  Future<void> start() async {
    if (_started || index == null) return;
    _started = true;
    await _load(next: true, refreshPath: page);
  }

  /// Reads the questions again; those on the screen stay until it is done.
  Future<void> _load({bool next = false, String? refreshPath}) async {
    if (_disposed || !identical(vault, v)) return;
    final asked = ++_asked;
    _loading = true;
    _update();
    currentIndex = index ?? currentIndex;
    final loaded = await loadQueue(next: next, refreshPath: refreshPath);
    if (_disposed || asked != _asked) return;
    data = loaded;
    _loading = false;
    _update();
  }

  Future<bool> createProposal(ProposedEntity entity, String type) async {
    removedProposals.add(entity.key);
    _update();
    var created = false;
    try {
      created = await home.createProposedPage(v, proposalData, entity, type);
      return created;
    } on DecisionNotRecorded {
      created = true; // the page is made: its card stays away
      rethrow;
    } finally {
      if (!created) {
        removedProposals.remove(entity.key);
        _update();
      }
    }
  }

  /// Runs an answer to a new-page card and says at the top when it failed.
  Future<void> answerProposal(Future<void> Function() action) async {
    problem = null;
    try {
      await action();
    } catch (error, stack) {
      AppLog.instance?.record('incoming', error, stack);
      problem = error is DecisionNotRecorded ? pageChangedText : enrichNotSaved;
    }
    _update();
  }

  Future<void> rejectProposal(ProposedEntity entity) async {
    await home.rejectProposedPage(v, entity);
    removedProposals.add(entity.key);
  }

  Future<void> showProposal(ProposedEntity entity, BuildContext context) async {
    await home.showProposalSheet(
      v,
      proposalData,
      entity,
      context,
      createProposal,
    );
    if (home.proposalAnswered) removedProposals.add(entity.key);
  }

  Future<Map<String, EnrichView>> load({
    bool next = false,
    String? refreshPath,
    int tries = 0,
  }) async {
    final indexRevision = workspace.indexRevision;
    paths ??=
        currentIndex.notesByPath.keys
            .where((path) => path.startsWith('daily/'))
            .toList()
          ..sort((a, b) => b.compareTo(a));
    final page = <String>[];
    final from = cursor;
    if (next) _taken = from;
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
        for (final path in views.keys.toList()..sort((a, b) => b.compareTo(a)))
          path: views[path]!,
      };
    }
    // The days were not looked at: the next load takes them. The one just
    // answered is looked at again now, or its answered row would stay.
    Future<Map<String, EnrichView>> again() async {
      if (refreshPath != null && !next && tries < 5) {
        return load(refreshPath: refreshPath, tries: tries + 1);
      }
      cursor = from;
      more = cursor < paths!.length;
      // What is on the screen stays.
      return {
        for (final path in views.keys.toList()..sort((a, b) => b.compareTo(a)))
          if (path != refreshPath) path: views[path]!,
      };
    }

    final memory = await home.enrichMemory(v, currentIndex);
    if (workspace.indexRevision != indexRevision) return again();
    final pageViews = await home.applyEnrichmentPage(
      eligiblePage,
      memory,
      currentIndex,
      indexRevision,
    );
    if (workspace.indexRevision != indexRevision) return again();
    for (final path in eligiblePage) {
      views.remove(path);
      final view = pageViews[path] ?? noEnrich;
      if (!identical(vault, v)) return {};
      if (pageViews.containsKey(path) && !quiet) {
        home.pruneEnrichSkipped(v, path, view);
      }
      if (nothingFound(view)) continue;
      views[path] = view;
    }
    final ordered = views.keys.toList()..sort((a, b) => b.compareTo(a));
    return {for (final path in ordered) path: views[path]!};
  }

  /// Where the last page of days began, until it is loaded.
  int? _taken;

  Future<_Queue> loadQueue({bool next = false, String? refreshPath}) async {
    try {
      final device = vaultRegistry?.deviceId;
      if (device != null && !quiet) {
        await home.writeWaitingAnswers(v, device);
      }
      final proposalsFuture = home.loadProposals(v, currentIndex);
      final mentionsFuture = load(next: next, refreshPath: refreshPath);
      final decisionsFuture = decisionSnapshot == null
          ? loadDecisions(
              v.storage,
              includeEnrichment: false,
              onUnreadable: (_) => unreadLogs = true,
            )
          : Future.value(decisionSnapshot!);
      proposalData = await proposalsFuture;
      for (final entity in proposalData.proposals) {
        if (!quiet && !removedProposals.contains(entity.key)) {
          await home.recordProposalShown(v, entity);
        }
      }
      final mentions = await mentionsFuture;
      _taken = null;
      final decisions = await decisionsFuture;
      decisionSnapshot ??= decisions;
      final proposalRows = <Map<String, dynamic>>[];
      // The file keeps answered ones until the topics are made again.
      final answered = {
        ...decidedClusters,
        for (final decision in decisions)
          if (decision.source == 'clusters') ?decision.target,
      };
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
              !answered.contains(row['id'])) {
            proposalRows.add(Map<String, dynamic>.from(row));
          }
        }
      } catch (_) {}
      try {
        healCards = (await workspace.loadHealCards()).cards;
      } catch (error, stack) {
        AppLog.instance?.record('load repair cards', error, stack);
        problem ??= suggestionsNotAllRead;
        healCards = [];
      }
      try {
        slmCards = await loadSlmCards(v.storage, currentIndex);
      } catch (error, stack) {
        AppLog.instance?.record('load model cards', error, stack);
        problem ??= suggestionsNotAllRead;
        slmCards = <ClassReadiness>[];
      }
      try {
        factCards = !workspace.shows(Surface.todayFactDecisions)
            ? []
            : await waitingFacts(v.storage);
      } catch (error, stack) {
        AppLog.instance?.record('load decisions', error, stack);
        problem ??= suggestionsNotAllRead;
        factCards = [];
      }
      agentEdits = await waitingAgentEdits(v.storage).onError((error, stack) {
        AppLog.instance?.record('load agent suggestions', error!, stack);
        problem ??= suggestionsNotAllRead;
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
        loadHealthFindings(
          v.storage,
          onUnreadable: () {
            if (context.mounted && !quiet) {
              showSnack(context, 'The last check of the pages can’t be read');
            }
          },
        ).then(
          (all) => withoutRepairCards(all, healCards.map((c) => c.record)),
        ),
        loadFillDrafts(
          v.storage,
          decisions,
          onUnreadable: () => problem ??= suggestionsNotAllRead,
        ),
      ]);
      return (
        mentions: mentions,
        ocr: queue[0] as List<OcrReviewRow>,
        audio: queue[1] as List<AudioProposal>,
        health: queue[2] as List<HealthFinding>,
        clusters: proposalRows,
        fills: queue[3] as List<FillDraft>,
      );
    } catch (error, stack) {
      AppLog.instance?.record('load Incoming', error, stack);
      loadError = error;
      // Try again takes these days once more.
      if (_taken case final from?) cursor = from;
      return (
        mentions: <String, EnrichView>{},
        ocr: <OcrReviewRow>[],
        audio: <AudioProposal>[],
        health: <HealthFinding>[],
        clusters: <Map<String, dynamic>>[],
        fills: <FillDraft>[],
      );
    }
  }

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
      home.enrichOnce(
        onBusy: () {
          problem = enrichStillSaving;
          _update();
        },
        () async {
          var notSaved = true;
          var failed = enrichNotSaved;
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
          unawaited(_load(refreshPath: path));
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

  /// Leaves Incoming, and what it was opened from, before a page opens.
  void _leave(BuildContext context) {
    // Search closes by itself, and comes back with Back.
    final searching = home.primaryDestination == 3;
    Navigator.of(context).popUntil((route) {
      final name = route.settings.name ?? '';
      return route.isFirst ||
          searching &&
              name != kIncomingRoute &&
              !name.startsWith(kSettingsRoute);
    });
  }

  void leaveTo(BuildContext context, String path) {
    _leave(context);
    unawaited(openPath(path));
  }

  List<Widget> actions(BuildContext context) => [
    IconButton(
      tooltip: 'Regroup',
      icon: const Icon(Icons.hub),
      onPressed: () async {
        final currentIndex = index;
        if (currentIndex == null) {
          showSnack(context, 'Still reading your pages. Try again soon.');
          return;
        }
        await guarded(context, 'regroup the topics', () async {
          await runClusterStep(v.storage, currentIndex, now: DateTime.now());
          await workspace.reloadClusterSnapshot();
          await workspace.refreshDerived();
          if (!context.mounted) return null;
          unawaited(_load());
          showSnack(context, 'Topics regrouped');
          return null;
        });
      },
    ),
    IconButton(
      tooltip: 'Run suggestions now',
      icon: const Icon(Icons.refresh),
      onPressed: () async {
        final asked = await requestSuggestions(v.storage);
        if (!context.mounted) return;
        showSnack(
          context,
          asked
              ? 'Suggestions will update in a few minutes'
              : 'Could not ask for new suggestions. Try again.',
        );
      },
    ),
  ];

  List<HealthFinding> get _healthRows => [
    for (final finding in data?.health ?? const <HealthFinding>[])
      if (finding.format == null || !fixedHealth.contains(finding.path))
        finding,
  ];

  List<FillDraft> get _fills => [
    for (final draft in data?.fills ?? const <FillDraft>[])
      if (!decidedFills.contains(draft.item)) draft,
  ];

  List<NoteRef> get _bookingRows => [
    for (final note in home.extensions.incoming(
      isoDay(DateTime.now()),
      pending: true,
    ))
      if (note.kind == 'booking') note,
  ];

  Iterable<ProposedEntity> get _openProposals =>
      proposalData.proposals.where((p) => !removedProposals.contains(p.key));

  String get _day => day ?? isoDay(DateTime.now());

  List<ProcessingJob> get _failedJobs => sortedJobs(home.processingJobs).failed;

  /// How many lines, tags and markers [view] of the page [path] asks about.
  int _linesOf(String path, EnrichView view) {
    final skipped = home.skippedLines(path);
    final lines = enrichLineCards(
      decisions: view.decisions,
      loans: view.loans,
      lines: view.source.split('\n'),
      openLoans: const {},
    ).where((card) => !skipped.contains(card.key)).length;
    return lines +
        view.tags.length +
        view.markers.length +
        view.articleTags.length;
  }

  /// The questions on this part. The offer to clean up imported pages is not
  /// one: it stays after it was used.
  int get count {
    final notes = home.dayNotes(_day);
    final shown = {for (final note in notes) note.path};
    return (home.dayFixes(_day).isEmpty ? 0 : 1) +
        incomingOnDay(index, _day).length +
        notes.length +
        (data?.clusters.length ?? 0) +
        factCards.length +
        agentEdits.length +
        _openProposals.length +
        views.entries.fold<int>(0, (sum, e) => sum + _linesOf(e.key, e.value)) +
        (data?.audio.length ?? 0) +
        _fills.length +
        (data?.ocr.length ?? 0) +
        _bookingRows.where((note) => !shown.contains(note.path)).length +
        healthByPage(splitProtected(_healthRows).open).length +
        healCards.length +
        slmCards.length +
        (home.problemCount > 0 ? 1 : 0) +
        (workspace.syncConflicts.isEmpty ? 0 : 1) +
        duplicates.groups.length +
        _failedJobs.length;
  }

  Widget build(BuildContext context) {
    final conflicts = workspace.syncConflicts.length;
    final clean = hasImportedPages(index?.notes ?? const []);
    final failed = _failedJobs;
    final empty =
        ready &&
        count == 0 &&
        views.isEmpty &&
        _healthRows.isEmpty &&
        loadError == null;
    return SliverMainAxisGroup(
      slivers: [
        SliverList.list(
          children: [
            if (problem case final text?) ListTile(title: Text(text)),
            if (home.answersWait(v))
              const ListTile(title: Text(answerWaitsText)),
            if (unreadLogs)
              const ListTile(
                title: Text(
                  'Some earlier answers could not be read, so '
                  'answered items may show again.',
                ),
              ),
            if (empty)
              AppEmptyState(
                icon: Icons.check_circle_outline,
                title: 'Nothing waits for you',
                hint: more ? 'No suggestions in these days' : '',
              ),
            ..._dayRows(context),
            for (final change
                in data?.clusters ?? const <Map<String, dynamic>>[])
              TopicChangeTile(
                change: change,
                snapshot: workspace.clusterSnapshot,
                onAccept: () => decide(
                  () => decideCluster(change['id'] as String, 'accepted'),
                ),
                onReject: () => decide(
                  () => decideCluster(change['id'] as String, 'rejected'),
                ),
              ),
            // Agent memory decisions (ADR 0009, AMS.5): the
            // same human decision row as `anthorum facts`.
            for (final item in factCards)
              FactDecisionTile(
                fact: item.fact,
                status: item.status,
                now: item.now,
                onAccept: () =>
                    decide(() => acceptWaitingFact(v.storage, item)),
                onRetract: () => decide(() async {
                  await recordFactDecision(v.storage, item.fact, 'retracted');
                }),
              ),
            // What agents suggest to change in pages (SL.8).
            ...agentProposalTiles(
              agentEdits,
              (proposal, accept) =>
                  decide(() => home.decideAgentProposal(proposal, accept)),
            ),
            if (loadError != null)
              ListTile(
                title: const Text('Could not load suggestions'),
                trailing: TextButton(
                  onPressed: () {
                    decisionSnapshot = null;
                    loadError = null;
                    unawaited(_load(next: _taken != null));
                  },
                  child: const Text('Try again'),
                ),
              )
            else if (!ready)
              _waitingForIndex(),
            for (final type in reviewQueueTypes)
              ...switch (type) {
                ReviewQueueType.heal => _heal(context),
                ReviewQueueType.health => _health(context, _healthRows),
                ReviewQueueType.mentions => [
                  ..._proposals(context),
                  ..._mentions(context),
                ],
                ReviewQueueType.audio => _audio(
                  context,
                  data?.audio ?? const [],
                ),
                ReviewQueueType.fill => _fill(_fills),
                ReviewQueueType.ocr => _ocr(data?.ocr ?? const []),
                ReviewQueueType.bookings => _bookings(_bookingRows),
                ReviewQueueType.slm => _slm(context),
              },
            if (ready && more)
              TextButton(
                onPressed: _loading ? null : () => unawaited(_load(next: true)),
                child: const Text('Show older'),
              ),
            if (home.problemCount case final problems when problems > 0)
              AskCard(
                title: problems == 1 ? '1 problem' : '$problems problems',
                subtitle: 'Pages and links that need a look',
                button: 'Problems',
                onTap: () {
                  _leave(context);
                  unawaited(home.showProblems());
                },
              ),
            if (conflicts > 0)
              AskCard(
                title: conflicts == 1
                    ? '1 page has two versions'
                    : '$conflicts pages have two versions',
                subtitle: 'Nothing is lost: you see both versions',
                button: 'Review one by one',
                onTap: () => unawaited(home.reviewSyncConflicts()),
              ),
          ],
        ),
        DuplicateCards(duplicates: duplicates),
        SliverList.list(
          children: [
            if (clean)
              AskCard(
                title: 'Clean up imported pages',
                subtitle: 'Remove empty Logseq drawers and trailing blanks',
                button: 'Clean up',
                onTap: () => unawaited(home.cleanImportedPages()),
              ),
            if (failed.isNotEmpty) ...[
              const AppSectionHeader(title: 'Processing'),
              for (final row in failed)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: kSpace12),
                  child: job(row),
                ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _waitingForIndex() {
    if (index != null || workspace.awaitingIndex) {
      return const Center(child: LoadingIndicator());
    }
    if (!workspace.status.startsWith('Index refresh failed:')) {
      return const AppEmptyState(
        icon: Icons.hourglass_empty,
        title: 'No index available',
        hint: '',
      );
    }
    return ListTile(
      title: const Text('Index could not be loaded'),
      trailing: TextButton(
        onPressed: () => workspace.rebuildIndex(),
        child: const Text('Retry'),
      ),
    );
  }

  Widget job(ProcessingJob job) => ProcessingJobCard(
    job: job,
    jobs: home.processingJobs,
    onQueued: (path) => home.processingJobWritten(v, path),
    titleForPath: (path) => index?.notesByPath[path]?.title,
  );

  /// What came in on the day: fixes for its page, then what programs, bots and
  /// other people put on it.
  List<Widget> _dayRows(BuildContext context) {
    final fixes = home.dayFixes(_day);
    return [
      if (fixes.isNotEmpty)
        // Surface: lineHints
        ListTile(
          key: const ValueKey('format-fixes'),
          title: Text(
            '${fixes.length} formatting ${fixes.length == 1 ? 'fix' : 'fixes'}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => unawaited(home.fixDayFormat(note!, fixes)),
        ),
      ScreenshotStrip(
        index: index,
        day: _day,
        onOpenPath: (path) => leaveTo(context, path),
        imageResolver: home.readAsset,
        incoming: true,
        external: home.dayNotes(_day),
        onDecide: (note, action) async {
          await home.answerIncoming(note, action);
          _update();
        },
      ),
    ];
  }

  /// Repairs.
  List<Widget> _heal(BuildContext context) => [
    if (healCards.isNotEmpty) ...[
      ListTile(title: Text(ReviewQueueType.heal.label)),
      HealCardsPanel(
        cards: healCards,
        onOpen: (path) {
          _leave(context);
          unawaited(home.openNote(path));
        },
        titleOf: (path) =>
            currentIndex.notesByPath[path]?.title ??
            path.split('/').last.replaceFirst('.typ', ''),
        onAccept: (card) async => decide(
          () async =>
              await workspace.acceptHealCard(card) != HealOutcome.failed,
        ),
        onDecline: (card) async =>
            decide(() => workspace.declineHealCard(card)),
        onLater: (card) async => decide(() => workspace.laterHealCard(card)),
      ),
    ],
  ];

  /// Vault health.
  List<Widget> _health(BuildContext context, List<HealthFinding> health) => [
    if (health.isNotEmpty) ...[
      ListTile(title: Text(ReviewQueueType.health.label)),
      for (final (path, findings) in healthByPage(splitProtected(health).open))
        if (path.startsWith('_system/'))
          ListTile(title: Text(healthLabels(findings)))
        else
          ListTile(
            title: Text(path),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(healthLabels(findings)),
                Wrap(
                  spacing: kSpace8,
                  children: [
                    if (findings.where((f) => f.format?.fix != null).toList()
                        case final fixable when fixable.isNotEmpty)
                      TextButton(
                        onPressed: () async {
                          final formats = [for (final f in fixable) f.format!];
                          if (!await confirmFormatFixes(
                                context,
                                path,
                                formats,
                              ) ||
                              !identical(vault, v)) {
                            return;
                          }
                          final applied = await workspace.applyFormatFixes(
                            path,
                            formats,
                          );
                          if (!context.mounted) return;
                          showSnack(
                            context,
                            applied == null
                                ? 'Could not fix $path'
                                : applied == formats.length
                                ? 'Fixed $applied'
                                : 'Fixed $applied; the rest changed since the check',
                          );
                          if (applied != null) fixedHealth.add(path);
                          unawaited(_load());
                        },
                        child: Text(
                          'Fix ${fixable.length} ${fixable.length == 1 ? 'line' : 'lines'}',
                        ),
                      ),
                    TextButton(
                      onPressed: () async {
                        _leave(context);
                        await home.openNote(path);
                      },
                      child: const Text('Open page'),
                    ),
                    TextButton(
                      onPressed: () async {
                        _leave(context);
                        if (await home.openNote(path) && mounted) {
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
      if (splitProtected(health).protected case final protected
          when protected.isNotEmpty)
        ExpansionTile(
          key: const ValueKey('health-protected-group'),
          title: Text(
            'Protected folder (${healthByPage(protected).length} page${healthByPage(protected).length == 1 ? '' : 's'})',
          ),
          subtitle: const Text(kProtectedHealthReason),
          children: [
            for (final (path, _) in healthByPage(protected))
              ListTile(
                title: Text(path),
                subtitle: Wrap(
                  children: [
                    TextButton(
                      onPressed: () async {
                        _leave(context);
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
  ];

  /// New pages the worker proposes this week.
  List<Widget> _proposals(BuildContext context) => [
    if (proposalData.proposals.any((p) => !removedProposals.contains(p.key)))
      Column(
        children: [
          const Text('New pages? · this week'),
          for (final entity in proposalData.proposals)
            if (!removedProposals.contains(entity.key))
              ProposedEntityCard(
                entity: entity,
                exampleLine:
                    proposalData.lines[entity.key]?.firstOrNull?.line ?? '',
                onCreate: () => unawaited(
                  answerProposal(() => createProposal(entity, entity.type)),
                ),
                onReject: () =>
                    unawaited(answerProposal(() => rejectProposal(entity))),
                onChangeType: () => unawaited(
                  answerProposal(() => showProposal(entity, context)),
                ),
                onOpenInGraph: () async {
                  const atlas = AtlasState(map: 'allFiles', allProposals: true);
                  final graph = buildAtlasMap(
                    atlas,
                    currentIndex,
                    proposed: proposalData.proposals,
                  );
                  await Navigator.of(context).push(
                    // Surface: moreGraph
                    MaterialPageRoute<void>(
                      builder: (graphContext) => Scaffold(
                        appBar: AppBar(title: const Text('Graph')),
                        body: GraphView(
                          graph: graph,
                          atlas: atlas,
                          currentPath: null,
                          initialSelectedPath: 'proposed:${entity.key}',
                          onOpenPath: (path) {
                            // The page opens under the graph and Incoming.
                            Navigator.of(graphContext).pop();
                            if (context.mounted) _leave(context);
                            unawaited(openPath(path));
                          },
                          onProposedTap: (path) {
                            final selected = proposalData.proposals
                                .where(
                                  (p) =>
                                      'proposed:${p.key}' == path &&
                                      !removedProposals.contains(p.key),
                                )
                                .firstOrNull;
                            if (selected != null) {
                              unawaited(
                                answerProposal(
                                  () => showProposal(selected, graphContext),
                                ),
                              );
                            }
                          },
                        ),
                      ),
                    ),
                  );
                  _update();
                },
              ),
        ],
      ),
  ];

  /// What was found in each day.
  List<Widget> _mentions(BuildContext context) => [
    if (data?.mentions case final views? when views.isNotEmpty) ...[
      const ListTile(title: Text('Review')),
      for (final entry in views.entries)
        EnrichReview(
          onShown: (surface, entity) =>
              unawaited(home.recordEnrichShown(v, entry.key, surface, entity)),
          dayLabel: enrichDayLabel(entry.key),
          decisions: entry.value.decisions,
          source: entry.value.source,
          pages: currentIndex.notesByPath.values.toList(),
          tags: entry.value.tags,
          markers: entry.value.markers,
          loans: entry.value.loans,
          articleTags: entry.value.articleTags,
          onAcceptArticleTag: (t) => home.acceptEnrichArticleTag(entry.key, t),
          onRejectArticleTag: (t) => home.rejectEnrichArticleTag(entry.key, t),
          openLoans: openLoansByEquipment(currentIndex),
          skipped: home.skippedLines(entry.key),
          onSkipLine: (key) {
            home.skipLine(v, entry.key, key);
            _update();
          },
          batch: (body) => home.enrichOnce(wait: true, () async {
            problem = null;
            try {
              await body();
            } catch (error, stack) {
              AppLog.instance?.record('incoming', error, stack);
              problem = enrichNotSaved;
            }
            unawaited(_load(refreshPath: entry.key));
          }),
          onAcceptLoan: (offer) => home.acceptEnrichLoan(entry.key, offer),
          onRejectLoan: (offer) => home.rejectEnrichLoan(entry.key, offer),
          onAcceptMarker: (offer) => home.acceptEnrichMarker(entry.key, offer),
          onRejectMarker: (offer) => home.rejectEnrichMarker(entry.key, offer),
          onRejectTag: (tag) => home.rejectEnrichTag(entry.key, tag),
          onAcceptTag: (tag) => home.acceptEnrichTag(entry.key, tag),
          appliedTags:
              currentIndex.notesByPath[entry.key]?.tags.toSet() ?? const {},
          onAccept: (mention, target) =>
              home.acceptEnrich(entry.key, mention, target),
          onReject: (mention, target) =>
              home.rejectEnrich(entry.key, mention, target),
          onIgnore: (mention) => home.ignoreEnrich(entry.key, mention),
          onCreate: (mention) => home.createFromEnrich(entry.key, mention),
        ),
    ],
  ];

  /// Tasks and dates heard in audio.
  List<Widget> _audio(BuildContext context, List<AudioProposal> audio) => [
    if (audio.isNotEmpty) ...[
      ListTile(title: Text(ReviewQueueType.audio.label)),
      for (final proposal in audio)
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: kSpace16,
            vertical: kSpace8,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(proposal.text),
              Text(
                '${proposal.note}${proposal.date == null ? '' : ' · ${proposal.date}'}',
                style: Theme.of(context).textTheme.bodySmall,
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
                      () => home.decideAudioProposal(proposal, true),
                      decision: Decision(
                        at: DateTime.now().toIso8601String(),
                        device: vaultRegistry?.deviceId ?? '',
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
                      () => home.decideAudioProposal(proposal, false),
                      decision: Decision(
                        at: DateTime.now().toIso8601String(),
                        device: vaultRegistry?.deviceId ?? '',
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
          onPressed: () {
            audioOffset += 20;
            unawaited(_load());
          },
          child: const Text('Show older audio'),
        ),
    ],
  ];

  /// Info for pages that miss it.
  List<Widget> _fill(List<FillDraft> fills) => [
    if (fills.isNotEmpty) ...[
      ListTile(title: Text(ReviewQueueType.fill.label)),
      for (final draft in fills)
        ListTile(
          key: ValueKey('fill-${draft.item}'),
          title: Text('Info for ${draft.title}'),
          subtitle: Text(
            [
              for (final entry in draft.properties.entries)
                '${entry.key}: ${entry.value}',
              for (final entry in draft.sections.entries)
                '${entry.key}: ${entry.value}',
            ].join('\n'),
            maxLines: 6,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Wrap(
            children: [
              TextButton(
                onPressed: () => decide(() => fill(draft, true)),
                child: const Text('Add to page'),
              ),
              TextButton(
                onPressed: () => decide(() => fill(draft, false)),
                child: const Text('Reject'),
              ),
            ],
          ),
        ),
    ],
  ];

  /// Rows read from pictures.
  List<Widget> _ocr(List<OcrReviewRow> rows) => [
    if (rows.isNotEmpty) ...[
      ListTile(title: Text(ReviewQueueType.ocr.label)),
      for (final row in rows)
        ListTile(
          title: Text(row.dataset),
          subtitle: Text(row.fields),
          trailing: Wrap(
            children: [
              IconButton(
                tooltip: 'Accept',
                icon: const Icon(Icons.check),
                onPressed: () => decideOcr(row, 'accepted'),
              ),
              IconButton(
                tooltip: 'Reject',
                icon: const Icon(AppIcons.close),
                onPressed: () => decideOcr(row, 'rejected'),
              ),
            ],
          ),
        ),
      if (rows.length == 20)
        TextButton(
          onPressed: () {
            ocrOffset += 20;
            unawaited(_load());
          },
          child: const Text('Show older OCR'),
        ),
    ],
  ];

  /// OpenLabTwin bookings of today.
  List<Widget> _bookings(List<NoteRef> bookings) => [
    if (bookings.isNotEmpty) ...[
      ListTile(title: Text(ReviewQueueType.bookings.label)),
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
                onPressed: () =>
                    decide(() => home.decideIncoming(booking, 'accepted')),
              ),
              IconButton(
                tooltip: 'Reject booking',
                icon: const Icon(AppIcons.close),
                onPressed: () =>
                    decide(() => home.decideIncoming(booking, 'rejected')),
              ),
            ],
          ),
        ),
    ],
  ];

  /// Small models that have enough decisions.
  List<Widget> _slm(BuildContext context) => [
    if (slmCards.isNotEmpty) ...[
      ListTile(title: Text(ReviewQueueType.slm.label)),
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
              await answerSlmCard(v.storage, device, card.kind, answer);
            }),
          ),
        ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: kSpace16),
        child: Text(
          'Other classes appear here when they have '
          'enough decisions.',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    ],
  ];
}
