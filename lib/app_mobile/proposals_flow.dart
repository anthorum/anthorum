import 'dart:async';

import 'package:anthorum_core/enrich.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../enrich_support.dart';
import '../incoming_writes.dart' show DecisionNotRecorded, afterPageWrite;
import 'package:anthorum_core/models.dart';
import '../vault.dart';
import '../widgets/enrich_review.dart';
import 'package:anthorum_ui/widgets/proposed_entities.dart';
import 'enrich_view.dart';
import 'home_flow.dart';

/// What [ProposalsFlow] needs from the home screen besides [HomeHost].
abstract interface class ProposalsHost implements HomeHost {
  Future<bool> acceptEnrich(
    String path,
    EnrichMention mention,
    NoteRef target, {
    bool refresh,
  });

  Future<void> appendEnrichLedger(
    Vault v,
    String directory,
    String device,
    List<EnrichFeedback> events,
  );

  Future<NoteRef?> createEntity({
    String? initialName,
    String? initialKind,
    List<String> partOf,
  });

  void forgetEnrichMemory({bool pages});

  Future<void> refreshEnrichDay(String path);
}

/// New pages the enrich worker proposes: loads them, makes or drops them.
class ProposalsFlow extends HomeFlow<ProposalsHost> {
  ProposalsFlow(super.home);

  /// The proposals of one vault at one index revision, null after an answer.
  (Vault, int, Future<ProposalData>)? _proposalCache;

  /// The proposals the ledger already knows as shown, since the app started.
  final _proposalShown = <(Vault, String)>{};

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
          if (!entity.keys.any((key) => rejected.contains('proposed:$key')))
            entity,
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

  /// Whether a proposal was answered since the last [loadProposals].
  bool get proposalAnswered => _proposalCache == null;

  /// Writes to the ledger that [entity] was on the screen, once.
  Future<void> recordProposalShown(Vault v, ProposedEntity entity) async {
    if (!_proposalShown.add((v, entity.key))) return;
    await _recordProposal(v, entity, accepted: false, shown: true);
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
    await home.appendEnrichLedger(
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

  Future<bool> createProposedPage(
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
    var notLinked = 0;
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
            var all = true;
            for (final mention in proposalData.mentions[path]!.mentions) {
              if (variants.contains(enrichKey(mention.surface)) &&
                  !await home.acceptEnrich(
                    path,
                    mention,
                    created,
                    refresh: false,
                  )) {
                all = false;
              }
            }
            if (!all) notLinked++;
          } catch (error, stack) {
            // The page is made: link the rest. A note deleted since the
            // proposal was built is no fault.
            if (await v.storage.exists(path)) notLinked++;
            unawaited(AppLog.instance?.record('link $path', error, stack));
          }
        }
      });
      home.forgetEnrichMemory();
      for (final path in paths) {
        await home.refreshEnrichDay(path);
      }
    } finally {
      progress?.close();
      linking.dispose();
    }
    if (notLinked > 0 && context.mounted) {
      showSnack(
        context,
        'Could not link ${entity.name} in $notLinked '
        '${notLinked == 1 ? 'page' : 'pages'}',
      );
    }
    _proposalCache = null;
    await afterPageWrite(
      _recordProposal(v, entity, accepted: true, type: type),
    );
    return true;
  }

  Future<void> rejectProposedPage(Vault v, ProposedEntity entity) async {
    await _recordProposal(v, entity, accepted: false);
    _proposalCache = null;
  }

  /// What an answer threw comes once the sheet is closed: to the caller that
  /// brings [createProposal], else on the screen.
  Future<void> showProposalSheet(
    Vault v,
    ProposalData proposalData,
    ProposedEntity entity,
    BuildContext context, [
    Future<bool> Function(ProposedEntity, String)? createProposal,
  ]) async {
    (Object, StackTrace)? fault;
    var closed = false;
    void tell(Object error, StackTrace stack) {
      if (error is DecisionNotRecorded && home.context.mounted) {
        unawaited(AppLog.instance?.record('note the answer', error, stack));
        showSnack(home.context, pageChangedText);
      } else {
        failed('answer ${entity.name}', error, stack);
      }
    }

    await showAppSheet<void>(
      context,
      isScrollControlled: true,
      builder: (sheetContext) {
        Future<void> answer(Future<bool> Function() action) async {
          var close = true;
          try {
            close = await action();
          } catch (error, stack) {
            // The person closed the sheet while it was written.
            if (closed) return tell(error, stack);
            fault = (error, stack);
          }
          if (close && sheetContext.mounted) Navigator.pop(sheetContext);
        }

        return ProposedEntitySheet(
          entity: entity,
          mentions: proposalData.lines[entity.key] ?? const [],
          onCreate: (type) => unawaited(
            answer(
              () =>
                  createProposal?.call(entity, type) ??
                  createProposedPage(v, proposalData, entity, type),
            ),
          ),
          onReject: () => unawaited(
            answer(() async {
              await rejectProposedPage(v, entity);
              return true;
            }),
          ),
        );
      },
    );
    closed = true;
    if (fault case (final error, final stack)?) {
      if (createProposal != null) Error.throwWithStackTrace(error, stack);
      tell(error, stack);
    }
  }
}
