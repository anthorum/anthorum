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

  Future<ProposalData> loadProposals(Vault v, VaultIndex currentIndex) {
    final revision = workspace.indexRevision;
    final cached = _proposalCache;
    if (cached != null && identical(cached.$1, v) && cached.$2 == revision) {
      return cached.$3;
    }
    final future = () async {
      final (:mentions, :ledger) = await readProposalInputs(v.storage);
      final all = proposedEntities(mentions, currentIndex, ledger);
      final proposals = weeklyProposals(all, ledger);
      final rejected = {
        for (final row in ledger)
          if (!row.accepted) row.entity,
      };
      final candidates = [
        for (final entity in all)
          if (!entity.keys.any((key) => rejected.contains('proposed:$key')))
            entity,
      ];
      // One line of each name that is offered: a vault can have thousands of
      // candidates on thousands of pages, and Incoming waits for this.
      final examples = <String, String>{};
      for (final entity in proposals) {
        final lines = await _readLines(
          v,
          entity,
          mentions,
          currentIndex,
          limit: 1,
        );
        if (lines.firstOrNull case final first?) {
          examples[entity.key] = first.line;
        }
      }
      return (
        proposals: proposals,
        candidates: candidates,
        mentions: mentions,
        examples: examples,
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

  Future<List<ProposedMention>> _readLines(
    Vault v,
    ProposedEntity entity,
    Map<String, EnrichMentions> mentions,
    VaultIndex currentIndex, {
    int? limit,
  }) => proposedLines(
    entity,
    mentions,
    currentIndex,
    (path) async =>
        path == note ? workspace.source : await v.storage.readText(path),
    limit: limit,
  );

  /// Whether a proposal was answered since the last [loadProposals].
  bool get proposalAnswered => _proposalCache == null;

  Future<void> _recordProposal(
    Vault v,
    ProposedEntity entity, {
    required bool accepted,
    String? type,
  }) async {
    final device = vaultRegistry?.deviceId;
    if (device == null) return;
    await home.appendEnrichLedger(v, enrichFeedbackDir, device, [
      EnrichFeedback(
        surface: entity.name,
        entity: 'proposed:${entity.key}',
        accepted: accepted,
        note: entity.notes.first,
        at: DateTime.now().toUtc().toIso8601String(),
        context: [
          if (type != null) 'type:$type',
          if (type != null)
            for (final source in entity.sources) 'src:$source',
        ],
      ),
    ]);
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
    final lines = await _readLines(
      v,
      entity,
      proposalData.mentions,
      index ?? VaultIndex(notesByPath: {}, backlinksByTarget: {}),
    );
    if (!context.mounted) return;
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
          mentions: lines,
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
