import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show
        AgentProposal,
        Decision,
        decisionsDir,
        encodeDecisions,
        loadDecisions,
        mayAcceptAutomatically,
        proposalOrigin,
        withDecisionOrigin;
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/guarded.dart';
import '../enrich_support.dart';
import '../bot_vault/decisions.dart';
import '../calendar_feeds.dart';
import 'package:anthorum_ui/extension.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../incoming_day.dart';
import '../incoming_writes.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/ds/day_picker.dart';
import '../review_queue.dart';
import '../screenshot_events.dart';
import '../vault.dart';
import '../write_turns.dart';
import 'home_flow.dart';

/// What [IncomingFlow] needs from the home screen besides [HomeHost].
abstract interface class IncomingHost implements HomeHost {
  ActionableSidecarSummary get actionableSidecars;

  bool get enrichAutoWrite;

  Future<void> get enrichLedgerWrite;

  set enrichLedgerWrite(Future<void> value);

  ExtensionLife get extensions;
}

/// Decisions on what programs and screenshots propose.
class IncomingFlow extends HomeFlow<IncomingHost> {
  IncomingFlow(super.home);

  final _screenshotEventsSeen = <(Vault, String)>{};

  bool _addingScreenshotEvents = false;

  /// Writes an agent's suggestion into its pages, or drops it (SL.8).
  Future<bool> decideAgentProposal(AgentProposal proposal, bool accept) async {
    final v = vault;
    final device = vaultRegistry?.deviceId;
    if (v == null || device == null) return false;
    final done = await decideAgentEdit(v, workspace, device, proposal, accept);
    if (!done && context.mounted) {
      showSnack(context, 'Could not change ${proposal.title}');
    }
    return done;
  }

  /// Accept adds the draft to its page (missing properties, new sections and
  /// sources); either way the decision goes to the ledger. False when the page
  /// did not take it: the draft waits then.
  Future<bool> decideFill(FillDraft draft, bool accept) async {
    final v = vault;
    final device = vaultRegistry?.deviceId;
    if (v == null || device == null) return false;
    if (accept &&
        !await workspace.mutateNote(
          draft.note,
          (source) => applyFillDraft(source, draft),
        )) {
      if (context.mounted) {
        showSnack(context, 'Could not update ${draft.title}');
      }
      return false;
    }
    final recorded = appendIncomingDecision(
      v,
      device,
      incomingDecision(
        device,
        draft.item,
        source: 'fill',
        accept: accept,
        target: draft.note,
      ),
    );
    await (accept ? afterPageWrite(recorded) : recorded);
    if (accept) {
      unawaited(workspace.refreshIndex(updateStatus: false, always: true));
    }
    return true;
  }

  Future<bool> decideAudioProposal(AudioProposal proposal, bool accept) async {
    final v = vault;
    final device = vaultRegistry?.deviceId;
    final sourceNote = index?.notesByPath[proposal.note];
    if (v == null || device == null) return false;
    // Rejecting needs no page: it can be deleted by now.
    if (accept &&
        (sourceNote == null ||
            sourceNote.kind !=
                (proposal.source == 'screenshot' ? 'screenshot' : 'audio') ||
            !await writeAudioProposal(workspace, proposal, sourceNote))) {
      if (context.mounted) showSnack(context, 'Could not update that page.');
      return false;
    }
    final recorded = appendIncomingDecision(
      v,
      device,
      incomingDecision(
        device,
        proposal.id,
        source: proposal.source,
        accept: accept,
        target: proposal.note,
      ),
    );
    await (accept ? afterPageWrite(recorded) : recorded);
    if (accept) {
      unawaited(workspace.refreshIndex(updateStatus: false, always: true));
    }
    return true;
  }

  /// Puts events found in screenshots into the calendar without asking and
  /// without a message; the Incoming of the screenshot's day lists them. What
  /// [automaticEventDate] is not sure about stays an Incoming suggestion.
  ///
  /// Only on a computer, which is also where screenshots are read: a second
  /// device adding from a half-synced vault would bring back removed events.
  Future<void> addScreenshotEvents() async {
    final v = vault;
    final device = vaultRegistry?.deviceId;
    if (v == null ||
        device == null ||
        index == null ||
        !home.enrichAutoWrite ||
        _addingScreenshotEvents) {
      return;
    }
    _addingScreenshotEvents = true;
    try {
      bool unseen(AudioProposal proposal) =>
          !_screenshotEventsSeen.contains((v, proposal.id)) &&
          index?.notesByPath[proposal.note]?.kind == 'screenshot';
      // The ledger is read only when a sidecar holds something new.
      if (!(await home.actionableSidecars.undecided(
        v.storage,
        const [],
        only: 'screenshot',
      )).any(unseen)) {
        return;
      }
      final open = (await home.actionableSidecars.undecided(
        v.storage,
        await loadDecisions(v.storage, includeEnrichment: false),
        only: 'screenshot',
      )).where(unseen).toList();
      final added = <FeedEvent>[];
      for (final proposal in open) {
        if (!mounted || !identical(vault, v)) return;
        final shot = index?.notesByPath[proposal.note];
        if (shot == null) continue;
        final origin = await proposalOrigin(v.storage, proposal.note);
        if (!mayAcceptAutomatically(origin)) {
          _screenshotEventsSeen.add((v, proposal.id));
          continue;
        }
        final source = await v.storage.readText(proposal.note);
        final captured = screenshotCapturedAt(shot);
        final date = automaticEventDate(
          proposal,
          captured: captured,
          text: source.split(RegExp(r'^== Text\s*$', multiLine: true)).last,
        );
        if (!mounted || !identical(vault, v)) return;
        if (date != null) {
          final event = screenshotEvent(
            proposal,
            date: date,
            from: shot.id,
            foundOn: shot.date ?? isoDay(captured!),
          );
          final known =
              added
                  .where(
                    (e) => sameEvent(
                      event,
                      e.title,
                      e.date,
                      e.properties['start'],
                    ),
                  )
                  .firstOrNull
                  ?.path ??
              workspace.feedEvents
                  .where(
                    (e) => sameEvent(
                      event,
                      e.title,
                      e.date,
                      e.properties['start'],
                    ),
                  )
                  .firstOrNull
                  ?.path ??
              index?.notes
                  .where(
                    (n) =>
                        n.kind == 'event' &&
                        sameEvent(
                          event,
                          n.title,
                          n.date,
                          n.properties['start'],
                        ),
                  )
                  .firstOrNull
                  ?.path;
          if (known == null) {
            await workspace.createPage(
              event.title,
              kind: 'event',
              event: event,
            );
            added.add(event);
          }
          await appendIncomingDecision(
            v,
            device,
            Decision(
              at: DateTime.now().toIso8601String(),
              device: device,
              item: proposal.id,
              source: 'screenshot',
              action: 'accepted',
              target: known ?? event.path,
              context: 'auto',
              origin: origin,
            ),
          );
        }
        _screenshotEventsSeen.add((v, proposal.id));
      }
      if (added.isNotEmpty) {
        unawaited(workspace.refreshIndex(updateStatus: false, always: true));
      }
    } catch (error) {
      // Tried again with the next index change.
      debugPrint('Could not add screenshot events: $error');
    } finally {
      _addingScreenshotEvents = false;
    }
  }

  /// Removes an event the app added by itself; Undo writes it back as it was.
  Future<void> _removeFoundEvent(Vault v, String device, NoteRef note) async {
    final source = await v.storage.readText(note.path);
    Future<void> record(String action) => appendIncomingDecision(
      v,
      device,
      Decision(
        at: DateTime.now().toIso8601String(),
        device: device,
        item: '${note.properties[kEventProposal]}',
        source: 'screenshot',
        action: action,
        target: note.path,
      ),
    );
    if (!await workspace.deleteNote(note.path, over: source)) {
      if (context.mounted) showSnack(context, 'Could not remove ${note.title}');
      return;
    }
    try {
      await record('rejected');
    } catch (error) {
      // The event is gone: Undo has to come up all the same.
      debugPrint('Could not note the removed event: $error');
    }
    unawaited(workspace.refreshIndex(updateStatus: false, always: true));
    if (!context.mounted) return;
    showUndoSnack(context, 'Removed ${note.title}', () {
      unawaited(
        _putBackEvent(v, note.path, source, record).then(
          (put) {
            if (put || !context.mounted) return;
            showSnack(
              context,
              '${note.title} is there again with other text. '
              'Nothing was changed.',
            );
          },
          onError: (Object error, StackTrace stack) =>
              failed('put back ${note.title}', error, stack),
        ),
      );
    });
  }

  /// False when another page stands at [path] by now, which stays as it is.
  Future<bool> _putBackEvent(
    Vault v,
    String path,
    String source,
    Future<void> Function(String action) record,
  ) async {
    final put = await inWriteTurn(v.storage, path, () async {
      if (await v.storage.exists(path)) {
        return await v.storage.readText(path) == source;
      }
      await v.storage.writeText(path, source);
      return true;
    });
    if (!put) return false;
    // Another vault is open by now: this one reads the page on opening.
    if (identical(vault, v)) await workspace.persistCreatedNote(path);
    await record('accepted');
    if (identical(vault, v)) {
      await workspace.refreshIndex(updateStatus: false, always: true);
    }
    return true;
  }

  /// [decideIncoming] for a place that shows no result of its own: a failure is
  /// said.
  Future<void> answerIncoming(NoteRef note, String action) =>
      guarded(context, 'save your answer', () async {
        try {
          final done = await decideIncoming(note, action);
          // The others say themselves why nothing was decided.
          if (note.kind == 'github-conflict') return done;
        } on DecisionNotRecorded {
          if (context.mounted) showSnack(context, pageChangedText);
        }
        return true;
      });

  /// False when nothing was decided or a page did not take it.
  Future<bool> decideIncoming(NoteRef note, String action) async {
    final v = vault;
    final device = vaultRegistry?.deviceId;
    if (v == null || device == null) return false;
    if (action == 'removed') {
      await _removeFoundEvent(v, device, note);
      return true;
    }
    if (RegExp(
          r'^ext/([^/]+)/items/(item-[a-zA-Z0-9_-]+)\.typ$',
        ).firstMatch(note.path)
        case final botMatch?) {
      if (!{'accepted', 'rejected'}.contains(action)) return false;
      final mount = workspace.mounts
          .where((mount) => mount.id == botMatch[1])
          .firstOrNull;
      if (mount?.source.extra['botVault'] != true ||
          mount?.source.path == null) {
        return false;
      }
      try {
        await BotVaultDecisions(
          Directory(mount!.source.path!),
        ).record(botMatch[2]!, action);
      } on BotItemAnswered catch (answered) {
        if (context.mounted) showSnack(context, answered.message);
      }
      unawaited(workspace.refreshIndex(updateStatus: false, always: true));
      return true;
    }
    if (note.kind == 'github-conflict') {
      final entry = workspace.githubConflicts
          .where(
            (entry) =>
                note.path == 'github-conflict:${entry.mountId}/${entry.id}',
          )
          .firstOrNull;
      if (entry == null ||
          !await workspace.resolveGitHubConflict(entry, action)) {
        return false;
      }
      await appendIncomingDecision(
        v,
        device,
        Decision(
          at: DateTime.now().toIso8601String(),
          device: device,
          item: note.id,
          source: 'github',
          action: action,
        ),
      );
      return true;
    }
    if (note.properties['source'] == 'lab') {
      await home.extensions.decided(note);
      await appendIncomingDecision(
        v,
        device,
        Decision(
          at: DateTime.now().toIso8601String(),
          device: device,
          item: note.id,
          source: 'lab',
          action: action,
        ),
      );
      return true;
    }
    var targetDay = isoDay(DateTime.now());
    if (action == 'scheduled') {
      final selected = await pickDay(
        context,
        firstDate: DateTime(1900),
        lastDate: DateTime(2200),
        initialDate: DateTime.now(),
      );
      if (selected == null || !context.mounted) return false;
      targetDay = isoDay(selected);
    }
    final external = note.path.startsWith('olt:');
    if (!await writeIncoming(workspace, note, action, targetDay)) {
      if (context.mounted) showSnack(context, 'Could not save ${note.title}');
      return false;
    }
    if (external) {
      await home.extensions.decided(note);
    }
    final row = Decision(
      at: DateTime.now().toIso8601String(),
      device: device,
      item: note.id,
      source: external ? 'openlabtwin' : note.kind,
      action: action,
      target: action == 'scheduled' ? targetDay : null,
    );
    final recorded = appendIncomingDecision(v, device, row);
    // A lab item that was only dismissed changed no page.
    final paged = !external || action != 'dismissed';
    await (paged ? afterPageWrite(recorded) : recorded);
    unawaited(workspace.refreshIndex(updateStatus: false, always: true));
    return true;
  }

  Future<void> appendIncomingDecision(Vault v, String device, Decision row) {
    final write = home.enrichLedgerWrite.then((_) async {
      row = await withDecisionOrigin(v.storage, row);
      final ledger = '$decisionsDir/$device.jsonl';
      await v.storage.createDirectory(decisionsDir);
      await v.storage.appendBytes(ledger, utf8.encode(encodeDecisions([row])));
    });
    // One write that fails must not stop the ones after it.
    home.enrichLedgerWrite = write.catchError((_) {});
    return write;
  }
}
