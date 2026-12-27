import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart'
    show acceptLoan, EnrichArticleTag;
import 'package:anthorum_core/enrich.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../enrich_support.dart';
import 'package:anthorum_core/models.dart';
import '../scanner.dart';
import '../vault.dart';
import 'enrich_view.dart';
import 'home_flow.dart';

/// What [EnrichAnswersFlow] needs from the home screen besides [HomeHost].
abstract interface class EnrichAnswersHost implements HomeHost {
  Future<NoteRef?> createEntity({
    String? initialName,
    String? initialKind,
    List<String> partOf,
  });

  void forgetEnrichMemory({bool pages});

  Future<EnrichMentions?> readMentions(Vault v, String path);

  Future<void> recordEnrichFeedback(
    EnrichMention mention,
    String entity, {
    required String path,
    required bool accepted,
    bool linked,
  });

  Future<void> refreshEnrichDay(String path);
}

/// What a yes or no to a found link, tag, loan or marker changes in the page.
class EnrichAnswersFlow extends HomeFlow<EnrichAnswersHost> {
  EnrichAnswersFlow(super.home);

  final _enrichAnswers = OneAnswerAtATime();

  /// False when no link was made; in a batch (without [refresh]) the caller
  /// says so.
  Future<bool> acceptEnrich(
    String path,
    EnrichMention mention,
    NoteRef target, {
    bool refresh = true,
  }) async {
    final v = vault;
    if (v == null) return false;
    // The new or renamed page must be in the memory for the next pass. A batch
    // clears it once at the end: rebuilding it per mention cost ~1 s each.
    if (refresh) home.forgetEnrichMemory();
    final mentions = await home.readMentions(v, path);
    final source = path == note
        ? workspace.source
        : await v.storage.readText(path);
    await home.recordEnrichFeedback(
      mention,
      target.id,
      path: path,
      accepted: true,
      linked:
          mentions != null &&
          enrichContentSha(source) == mentions.contentSha &&
          linkMentionInline(source, mention, target) != source,
    );
    var changed = false;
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
            changed = linked == source; // On the task already.
          } else if (mention.type.toLowerCase() == 'equipment' &&
              target.kind == 'equipment') {
            linked = addTaskEquipment(source, id, target.id);
            // A loan stays as it was lent, with or without this one.
            changed = switch (taskProperties(call.source)['equipment']) {
              final List<Object?> there => there.contains(target.id),
              _ => false,
            };
          }
        }
      } else {
        linked = linkMentionInline(source, mention, target);
      }
      // Only over the text we linked: anything typed since wins.
      var same = false;
      if (linked != source) {
        final written = await workspace.mutateNote(path, (current) {
          same = current == source;
          return same ? linked : current;
        });
        changed = written && same;
      }
      if (linked != source &&
          changed &&
          (path != note || workspace.source == linked)) {
        // Same lines, new text: move the mentions file along so the worker
        // does not pay a model call to rediscover what the user just did.
        await retargetMentions(v.storage, path, linked);
      }
    }
    if (!changed && refresh && context.mounted) {
      showSnack(
        context,
        'Remembered. No link was made: the page changed, or a link would '
        'break this line.',
      );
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
      await home.refreshEnrichDay(path);
      unawaited(workspace.refreshIndex(always: true));
    }
    return changed;
  }

  Future<void> rejectEnrich(
    String path,
    EnrichMention mention,
    NoteRef target,
  ) async {
    await home.recordEnrichFeedback(
      mention,
      target.id,
      path: path,
      accepted: false,
    );
    await home.refreshEnrichDay(path);
  }

  Future<void> ignoreEnrich(String path, EnrichMention mention) async {
    await home.recordEnrichFeedback(
      mention,
      enrichIgnoreEntity,
      path: path,
      accepted: false,
    );
    await home.refreshEnrichDay(path);
  }

  Future<void> acceptEnrichTag(String path, String tag) async {
    await home.recordEnrichFeedback(
      EnrichMention(surface: tag, type: 'topic', line: 0),
      enrichTagEntity(tag),
      path: path,
      accepted: true,
    );
    await _editTagsKeepingMentions(
      path,
      (source) => updateNoteTags(source, add: [tag]),
    );
    await home.refreshEnrichDay(path);
    unawaited(workspace.refreshIndex(always: true));
  }

  Future<void> acceptEnrichArticleTag(
    String dayPath,
    EnrichArticleTag t,
  ) async {
    await home.recordEnrichFeedback(
      EnrichMention(surface: t.tag, type: 'topic', line: t.line),
      enrichTagEntity(t.tag),
      path: dayPath,
      accepted: true,
    );
    await workspace.mutateNote(
      t.article.path,
      (current) => addEnrichHeaderTags(current, t.article.path, [t.tag]),
    );
    await home.refreshEnrichDay(dayPath);
    unawaited(workspace.refreshIndex(always: true));
  }

  Future<void> rejectEnrichArticleTag(
    String dayPath,
    EnrichArticleTag t,
  ) async {
    await home.recordEnrichFeedback(
      EnrichMention(surface: t.tag, type: 'topic', line: t.line),
      enrichTagEntity(t.tag),
      path: dayPath,
      accepted: false,
    );
    await home.refreshEnrichDay(dayPath);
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
    final mentions = await home.readMentions(v, path);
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

  Future<void> rejectEnrichTag(String path, String tag) async {
    await home.recordEnrichFeedback(
      EnrichMention(surface: tag, type: 'topic', line: 0),
      enrichTagEntity(tag),
      path: path,
      accepted: false,
    );
    await _editTagsKeepingMentions(
      path,
      (source) => updateNoteTags(source, remove: tag),
    );
    await home.refreshEnrichDay(path);
  }

  /// Files the line under the marker page (the user's own convention, e.g.
  /// fixit) and remembers it; the line text goes to the ledger so the worker
  /// can learn from it.
  Future<void> acceptEnrichMarker(String path, EnrichMarkerOffer offer) async {
    final v = vault;
    if (v == null) return;
    await home.recordEnrichFeedback(
      EnrichMention(surface: offer.text, type: 'topic', line: offer.line),
      enrichMarkerEntity(offer.marker.id),
      path: path,
      accepted: true,
    );
    final source = path == note
        ? workspace.source
        : await v.storage.readText(path);
    final mentions = await home.readMentions(v, path);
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
    await home.refreshEnrichDay(path);
  }

  Future<void> rejectEnrichMarker(String path, EnrichMarkerOffer offer) async {
    await home.recordEnrichFeedback(
      EnrichMention(surface: offer.text, type: 'topic', line: offer.line),
      enrichMarkerEntity(offer.marker.id),
      path: path,
      accepted: false,
    );
    await home.refreshEnrichDay(path);
  }

  Future<bool> acceptEnrichLoan(String path, EnrichLoanOffer offer) async {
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
      await home.recordEnrichFeedback(
        EnrichMention(
          surface: offer.ledgerSurface,
          type: 'topic',
          line: offer.line,
        ),
        enrichLoanEntity,
        path: path,
        accepted: true,
      );
      await home.refreshEnrichDay(path);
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
      recordFeedback: () => home.recordEnrichFeedback(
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
      readMentions: () => home.readMentions(v, path),
      mutateNote: (transform) => workspace.mutateNote(path, transform),
      mutationIsCurrent: (tracked) =>
          path != note || workspace.source == tracked,
      readSidecar: () async =>
          await readEnrichRecord(v.storage, path) ??
          (throw StateError('No enrichment record for $path')),
      writeSidecar: (json) => writeEnrichRecord(v.storage, path, json),
    );
    if (accepted) await home.refreshEnrichDay(path);
    return accepted;
  }

  Future<void> rejectEnrichLoan(String path, EnrichLoanOffer offer) async {
    await home.recordEnrichFeedback(
      EnrichMention(
        surface: offer.ledgerSurface,
        type: 'topic',
        line: offer.line,
      ),
      enrichLoanEntity,
      path: path,
      accepted: false,
    );
    await home.refreshEnrichDay(path);
  }

  Future<void> enrichOnce(
    Future<void> Function() action, {
    bool wait = false,
    VoidCallback? onBusy,
  }) => _enrichAnswers.run(
    action,
    onBusy: wait
        ? null
        : onBusy ??
              () => mounted ? showSnack(context, enrichStillSaving) : null,
  );

  Future<void> createFromEnrich(String path, EnrichMention mention) async {
    final created = await home.createEntity(
      initialName: mention.surface,
      initialKind: mention.type,
    );
    if (created != null) await acceptEnrich(path, mention, created);
  }
}
