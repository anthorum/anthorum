import 'dart:async';
import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart'
    show
        acceptWaitingFact,
        AgentProposal,
        ClassReadiness,
        Decision,
        EnrichArticleTag,
        HealOutcome,
        HealRecord,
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
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../enrich_support.dart';
import 'package:anthorum_ui/graph.dart';
import '../incoming_writes.dart';
import 'package:anthorum_core/models.dart';
import '../review_queue.dart';
import 'package:anthorum_ui/surfaces.dart';
import '../vault.dart';
import '../widgets/agent_proposal_tile.dart';
import '../widgets/enrich_review.dart';
import '../widgets/fact_decision_tile.dart';
import '../widgets/format_fix_dialog.dart';
import '../widgets/heal_cards.dart';
import 'package:anthorum_ui/widgets/proposed_entities.dart';
import '../widgets/slm_card.dart';
import '../widgets/topic_change_tile.dart';
import 'enrich_view.dart';
import 'home_flow.dart';

/// What [IncomingSheetFlow] needs from the home screen besides [HomeHost].
abstract interface class IncomingSheetHost implements HomeHost {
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
}

/// The Incoming sheet: everything that waits for a yes or no, by kind.
class IncomingSheetFlow extends HomeFlow<IncomingSheetHost> {
  IncomingSheetFlow(super.home);

  Future<void> showEnrichIncoming({String? day}) async {
    final v = vault;
    final currentIndex = index;
    if (v == null || currentIndex == null) return;
    await home.loadEnrichSkipped(v);
    if (!context.mounted || !identical(vault, v)) return;
    await _IncomingSheet(home, v, currentIndex, day).show();
  }
}

/// What the sheet shows, read together.
typedef _Queue = ({
  Map<String, EnrichView> mentions,
  List<OcrReviewRow> ocr,
  List<AudioProposal> audio,
  List<HealthFinding> health,
  List<Map<String, dynamic>> clusters,
  List<FillDraft> fills,
});

/// One opening of the Incoming sheet: what it loaded and what was answered.
class _IncomingSheet extends HomeFlow<IncomingSheetHost> {
  _IncomingSheet(super.home, this.v, this.currentIndex, this.day);

  final Vault v;
  final VaultIndex currentIndex;

  /// The only day to show, or null for all of them.
  final String? day;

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
  ({List<HealCard> cards, List<HealRecord> recent, String? refused}) healCards =
      (cards: <HealCard>[], recent: <HealRecord>[], refused: null);
  var slmCards = <ClassReadiness>[];
  var factCards = <WaitingFact>[];
  var agentEdits = <AgentEditRow>[];

  late Future<_Queue> future;

  /// The open sheet, null before its first build.
  BuildContext? _sheet;
  late StateSetter _setSheet;

  void _update() {
    if (_sheet?.mounted ?? false) _setSheet(() {});
  }

  Future<void> show() async {
    future = loadQueue(next: true);
    if (!context.mounted) return;
    await showAppSheet<void>(
      context,
      isScrollControlled: true,
      bare: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) {
          _sheet = context;
          _setSheet = setSheetState;
          return _build(context);
        },
      ),
    );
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
            .where(
              (path) => day == null ? path.startsWith('daily/') : day == path,
            )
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
      // What is on the sheet stays.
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
      if (pageViews.containsKey(path)) home.pruneEnrichSkipped(v, path, view);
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
      if (device != null) await home.writeWaitingAnswers(v, device);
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
        if (!removedProposals.contains(entity.key)) {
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
      if (day != null) {
        return (
          mentions: mentions,
          ocr: <OcrReviewRow>[],
          audio: <AudioProposal>[],
          health: <HealthFinding>[],
          clusters: proposalRows,
          fills: <FillDraft>[],
        );
      }
      try {
        healCards = await workspace.loadHealCards();
      } catch (error, stack) {
        AppLog.instance?.record('load repair cards', error, stack);
        problem ??= suggestionsNotAllRead;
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
            if (context.mounted) {
              showSnack(context, 'The last check of the pages can’t be read');
            }
          },
        ).then(
          (all) =>
              withoutRepairCards(all, healCards.cards.map((c) => c.record)),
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
          if (_sheet?.mounted ?? false) {
            _setSheet(() {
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

  Widget _header(BuildContext context) => ListTile(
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
              showSnack(context, 'Still reading your pages. Try again soon.');
              return;
            }
            await guarded(context, 'regroup the topics', () async {
              await runClusterStep(
                v.storage,
                currentIndex,
                now: DateTime.now(),
              );
              await workspace.reloadClusterSnapshot();
              await workspace.refreshDerived();
              if (!context.mounted) return null;
              _setSheet(() {
                future = loadQueue();
              });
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
      ],
    ),
  );

  Widget _build(BuildContext context) {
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
        child: FutureBuilder<_Queue>(
          future: future,
          builder: (context, snapshot) {
            final views = snapshot.data?.mentions;
            final rows = snapshot.data?.ocr ?? <OcrReviewRow>[];
            final audio = snapshot.data?.audio ?? <AudioProposal>[];
            final health = [
              for (final finding in snapshot.data?.health ?? <HealthFinding>[])
                if (finding.format == null ||
                    !fixedHealth.contains(finding.path))
                  finding,
            ];
            final fills = (snapshot.data?.fills ?? <FillDraft>[])
                .where((d) => !decidedFills.contains(d.item))
                .toList();
            final clusters =
                snapshot.data?.clusters ?? <Map<String, dynamic>>[];
            final bookings = day == null
                ? home.extensions
                      .incoming(isoDay(DateTime.now()), pending: true)
                      .where((note) => note.kind == 'booking')
                      .toList()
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
                      borderRadius: BorderRadius.circular(kRadiusSmall),
                    ),
                  ),
                ),
                _header(context),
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
                for (final change in clusters)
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
                  (proposal, accept) =>
                      decide(() => home.decideAgentProposal(proposal, accept)),
                ),
                if (loadError != null || snapshot.hasError)
                  ListTile(
                    title: const Text('Could not load suggestions'),
                    trailing: TextButton(
                      onPressed: () => _setSheet(() {
                        decisionSnapshot = null;
                        loadError = null;
                        future = loadQueue(next: _taken != null);
                      }),
                      child: const Text('Try again'),
                    ),
                  )
                else if (views == null)
                  const Center(child: LoadingIndicator())
                else if (views.isEmpty &&
                    proposalData.proposals
                        .where((p) => !removedProposals.contains(p.key))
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
                      more ? 'No suggestions in these days' : 'No suggestions',
                    ),
                  ),
                for (final type in reviewQueueTypes)
                  ...switch (type) {
                    ReviewQueueType.heal => _heal(context),
                    ReviewQueueType.health => _health(context, health),
                    ReviewQueueType.mentions => [
                      ..._proposals(context),
                      ..._mentions(context, views),
                    ],
                    ReviewQueueType.audio => _audio(context, audio),
                    ReviewQueueType.fill => _fill(context, fills),
                    ReviewQueueType.ocr => _ocr(context, rows),
                    ReviewQueueType.bookings => _bookings(context, bookings),
                    ReviewQueueType.slm => _slm(context),
                  },
                if (views != null && more)
                  TextButton(
                    onPressed: snapshot.connectionState == ConnectionState.done
                        ? () => _setSheet(() {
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
  }

  /// Repairs.
  List<Widget> _heal(BuildContext context) => [
    if (healCards.cards.isNotEmpty || healCards.recent.isNotEmpty) ...[
      ListTile(title: Text(ReviewQueueType.heal.label)),
      HealCardsPanel(
        cards: healCards.cards,
        recent: healCards.recent,
        onOpen: (path) {
          Navigator.of(context).pop();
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
        onUndo: (record) async => decide(
          () async => await workspace.undoHealFix(record) != HealOutcome.failed,
        ),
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
                          _setSheet(() {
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
                            // The page opens under the graph and this sheet.
                            Navigator.of(graphContext).pop();
                            if (context.mounted) Navigator.of(context).pop();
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
                  if (context.mounted) {
                    _setSheet(() {});
                  }
                },
              ),
        ],
      ),
  ];

  /// What was found in each day.
  List<Widget> _mentions(
    BuildContext context,
    Map<String, EnrichView>? views,
  ) => [
    if (views != null && views.isNotEmpty) ...[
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
          onSkipLine: (key) => home.skipLine(v, entry.key, key),
          batch: (body) => home.enrichOnce(wait: true, () async {
            problem = null;
            try {
              await body();
            } catch (error, stack) {
              AppLog.instance?.record('incoming', error, stack);
              problem = enrichNotSaved;
            }
            if (context.mounted) {
              _setSheet(() {
                future = loadQueue(refreshPath: entry.key);
              });
            }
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
          onPressed: () => _setSheet(() {
            audioOffset += 20;
            future = loadQueue();
          }),
          child: const Text('Show older audio'),
        ),
    ],
  ];

  /// Info for pages that miss it.
  List<Widget> _fill(BuildContext context, List<FillDraft> fills) => [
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
  List<Widget> _ocr(BuildContext context, List<OcrReviewRow> rows) => [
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
          onPressed: () => _setSheet(() {
            ocrOffset += 20;
            future = loadQueue();
          }),
          child: const Text('Show older OCR'),
        ),
    ],
  ];

  /// OpenLabTwin bookings of today.
  List<Widget> _bookings(BuildContext context, List<NoteRef> bookings) => [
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
