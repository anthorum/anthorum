import 'dart:async';
import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/values.dart';

import 'controlled_editor.dart' show taskSnippet;
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'review_queue.dart';
import 'screenshot_events.dart';
import 'vault.dart';
import 'workspace_controller.dart';
import 'write_turns.dart';

/// What an agent suggests to change (SL.8), and whether it still fits into its
/// pages as they are now.
typedef AgentEditRow = ({AgentProposal proposal, bool open});

Future<List<AgentEditRow>> waitingAgentEdits(VaultStorage storage) async => [
  for (final proposal in await waitingAgentProposals(storage))
    (proposal: proposal, open: await _fits(storage, proposal)),
];

/// False as well when a page can't be read: one bad page must not hide the
/// suggestions for the others.
Future<bool> _fits(VaultStorage storage, AgentProposal proposal) async {
  try {
    return await planAgentProposal(storage, proposal) != null;
  } catch (error, stack) {
    AppLog.instance?.record('agent suggestion', error, stack);
    return false;
  }
}

/// The page has the accepted change, the decision ledger does not say so.
class DecisionNotRecorded implements Exception {
  DecisionNotRecorded(this.cause);
  final Object cause;

  @override
  String toString() => 'Decision not recorded: $cause';
}

/// [record] writes a decision whose page is written already.
Future<void> afterPageWrite(Future<void> record) => record.onError(
  (Object error, stack) =>
      Error.throwWithStackTrace(DecisionNotRecorded(error), stack),
);

/// Writes an agent's suggestion into its pages through [workspace], so an open
/// editor and the sync see it, or drops it. False when it no longer fits.
Future<bool> decideAgentEdit(
  Vault vault,
  WorkspaceController workspace,
  String device,
  AgentProposal proposal,
  bool accept,
) async {
  final storage = vault.storage;
  if (!accept) {
    await decideAgentProposal(storage, proposal, 'rejected', device: device);
    return true;
  }
  var written = false;
  Future<bool> write(
    String path,
    String text,
    String? Function(String) edit,
  ) async {
    if (!await storage.exists(path)) {
      await storage.createDirectory(path.substring(0, path.lastIndexOf('/')));
      if (await createInTurn(storage, path, () => vault.saveNote(path, text))) {
        return true;
      }
    }
    var fits = false;
    final saved = await workspace.mutateNote(path, (current) {
      final next = edit(current);
      fits = next != null;
      return next ?? current;
    });
    // In the editor but not saved yet: the page saves it by itself later.
    final held =
        identical(workspace.vault, vault) &&
        workspace.note == path &&
        workspace.dirty;
    return fits && (saved || held);
  }

  final bool done;
  try {
    done = await acceptAgentProposal(
      storage,
      proposal,
      device: device,
      write: write,
      onWritten: () => written = true,
    );
  } catch (error, stack) {
    // Every page took its text: only the yes is missing.
    if (!written) rethrow;
    Error.throwWithStackTrace(DecisionNotRecorded(error), stack);
  }
  if (done) {
    unawaited(workspace.refreshIndex(updateStatus: false, always: true));
  }
  return done;
}

/// Puts an accepted [proposal] into the calendar or its page. [from] is the
/// page it was found in. False when nothing was written.
Future<bool> writeAudioProposal(
  WorkspaceController workspace,
  AudioProposal proposal,
  NoteRef from,
) async {
  if (proposal.source == 'screenshot' &&
      proposal.kind == 'agenda' &&
      proposal.date != null) {
    // A dated item is an event entity of its own, shown in Calendar.
    return _written(() async {
      await workspace.createPage(
        proposal.title,
        kind: 'event',
        event: screenshotEvent(proposal, date: proposal.date!, from: from.id),
      );
      return true;
    });
  }
  // Written through the guarded writer; the title and the file name are never
  // touched.
  final names = proposal.kind == 'alias';
  return _written(
    () => workspace.mutateNote(
      proposal.note,
      (source) => names
          ? withProposedNames(source, proposal)
          : withProposedTask(
              source,
              proposal,
              isPerson: (id) =>
                  workspace.index?.notes.any(
                    (note) =>
                        note.id == id &&
                        (note.kind == 'person' || note.kind == 'note'),
                  ) ??
                  false,
            ),
    ),
  );
}

/// A write that throws was not made, like one that answers false.
Future<bool> _written(Future<bool> Function() write) async {
  try {
    return await write();
  } catch (_) {
    return false;
  }
}

/// Writes what [action] does with an item of Incoming: a link on [day] for
/// "today" and "scheduled", a page for a lab item, and the item's own state.
/// False when one of them was not written; asking again repeats none.
Future<bool> writeIncoming(
  WorkspaceController workspace,
  NoteRef note,
  String action,
  String day,
) => _written(() async {
  final planned = action == 'added-to-today' || action == 'scheduled';
  if (planned) {
    final path = await workspace.ensureTodayNote(DateTime.parse(day));
    final linked = await workspace.mutateNote(path, (source) {
      final link = 'ref-note(${typstString(note.id)})';
      if (source.contains(link)) return source;
      return appendAboveAutoBlock(
        source,
        '- #$helperName.$link[${escapeMarkup(note.title)}]',
      );
    });
    if (!linked) return false;
  }
  if (note.path.startsWith('olt:')) {
    if (!planned) return true;
    // A page left by a try that failed half way is used, not made again.
    final recent = workspace.recentNotePaths[note.id];
    final path =
        recent != null &&
            await workspace.vault!.storage.exists(recent) &&
            scanNote(recent, await workspace.readNote(recent)).id == note.id
        ? recent
        : await workspace.createPage(
            note.title,
            kind: note.kind,
            id: note.id,
            exclusive: true,
          );
    return workspace.mutateNote(
      path,
      (source) => replaceNoteHeader(
        source,
        NoteMetadataDraft(
          id: note.id,
          title: note.title,
          kind: note.kind,
          properties: {
            'source': 'openlabtwin',
            'derivation': 'institutional',
            'attention': 'acted',
            for (final key in const ['starts_at', 'ends_at'])
              key: ?note.properties[key],
          },
        ),
      ),
    );
  }
  final attention = action == 'dismissed' ? 'archived' : 'acted';
  return workspace.mutateNote(note.path, (source) {
    var out = replaceNoteProperty(source, 'attention', attention);
    // The screenshot shelf reads its own status vocabulary.
    if (note.kind == 'screenshot') {
      out = replaceNoteProperty(out, 'status', attention);
    }
    return out;
  });
});

/// [source] with the accepted task of [proposal] above the generated block;
/// unchanged when the task is there already. The sender is the last "From:"
/// link that [isPerson] knows.
String withProposedTask(
  String source,
  AudioProposal proposal, {
  required bool Function(String id) isPerson,
}) {
  final id = proposal.id.replaceFirst('audio:', 'audio-').replaceAll(':', '-');
  if (source.contains('id: ${typstString(id)}')) return source;
  final marker = source.indexOf('// tylog:auto-entities');
  final offset = marker < 0 ? source.length : marker;
  final before = source.substring(0, offset);
  final separator = before.isEmpty || before.endsWith('\n') ? '' : '\n';
  String? sender;
  final fromLinks = RegExp(
    r'^From:[ \t]*#(?:tylog|anthorum)\.ref-note\([ \t]*("(?:\\["\\/bfnrt]|\\u[0-9a-fA-F]{4}|[^"\\\r\n])*")[ \t]*\)',
    multiLine: true,
  ).allMatches(before);
  for (final match in fromLinks) {
    final person = jsonDecode(match[1]!) as String;
    if (isPerson(person)) sender = person;
  }
  return '$before$separator${taskSnippet(id: id, text: proposal.text, due: proposal.date, assignee: sender)}\n${source.substring(offset)}';
}

/// [source] with the accepted other name of [proposal] in its header. A page
/// that has another name already keeps it.
String withProposedNames(String source, AudioProposal proposal) {
  final m = scanNote(proposal.note, source);
  if (m.aliases.isNotEmpty) return source;
  return replaceNoteHeader(
    source,
    NoteMetadataDraft(
      id: m.id,
      title: m.title,
      kind: m.kind,
      project: m.project,
      date: m.date,
      tags: m.tags,
      aliases: [proposal.text.trim()],
      properties: m.properties,
    ),
  );
}

/// [source], the page at [path], with [names] as other names in its header;
/// the names it has already are not added.
String withOtherNames(String source, String path, Iterable<String> names) {
  final page = scanNote(path, source);
  final known = {
    for (final name in [page.title, page.id, ...page.aliases]) enrichKey(name),
  };
  final added = [
    for (final name in names)
      if (known.add(enrichKey(name))) name,
  ];
  if (added.isEmpty) return source;
  return replaceNoteHeader(
    source,
    NoteMetadataDraft(
      id: page.id,
      title: page.title,
      kind: page.kind,
      project: page.project,
      date: page.date,
      tags: page.tags,
      aliases: [...page.aliases, ...added],
      properties: page.properties,
    ),
  );
}

/// [source] without the other names [names] in its header: the undo of
/// [withOtherNames].
String withoutOtherNames(String source, String path, Iterable<String> names) {
  final page = scanNote(path, source);
  final gone = {for (final name in names) enrichKey(name)};
  final kept = [
    for (final name in page.aliases)
      if (!gone.contains(enrichKey(name))) name,
  ];
  if (kept.length == page.aliases.length) return source;
  return replaceNoteHeader(
    source,
    NoteMetadataDraft(
      id: page.id,
      title: page.title,
      kind: page.kind,
      project: page.project,
      date: page.date,
      tags: page.tags,
      aliases: kept,
      properties: page.properties,
    ),
  );
}

/// [current] without the links to [target] that were made in a line of
/// [before]. A line changed since keeps its link.
String withoutNewLinks(String current, String before, String target) {
  // How often each line was there, and for each place of a line, by its words,
  // whether it was plain there: a page can have it both linked and not.
  final had = <String, int>{};
  final places = <String, List<bool>>{};
  for (final line in before.split('\n')) {
    had[line] = (had[line] ?? 0) + 1;
    final plain = unlinkRefNote(line, target);
    (places[plain] ??= []).add(line == plain);
  }
  final lines = current.split('\n');
  // The copies of a linked line that were not there before.
  final extra = <String, int>{};
  for (final line in lines) {
    extra[line] = (extra[line] ?? -(had[line] ?? 0)) + 1;
  }
  final seen = <String, int>{};
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final plain = unlinkRefNote(line, target);
    final at = seen[plain] = (seen[plain] ?? -1) + 1;
    final was = places[plain];
    if (was == null || !was.contains(true) || extra[line]! <= 0) continue;
    if (line != plain && (at >= was.length || was[at])) {
      lines[i] = plain;
      extra[line] = extra[line]! - 1;
    }
  }
  return lines.join('\n');
}

/// The log row of one accepted or rejected suggestion.
Decision incomingDecision(
  String device,
  String item, {
  required String source,
  required bool accept,
  required String target,
}) => Decision(
  at: DateTime.now().toIso8601String(),
  device: device,
  item: item,
  source: source,
  action: accept ? 'accepted' : 'rejected',
  target: target,
);
