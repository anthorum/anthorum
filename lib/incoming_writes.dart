import 'dart:async';
import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/values.dart';

import 'controlled_editor.dart' show taskSnippet;
import 'review_queue.dart';
import 'vault.dart';
import 'workspace_controller.dart';

/// What an agent suggests to change (SL.8), and whether it still fits into its
/// pages as they are now.
typedef AgentEditRow = ({AgentProposal proposal, bool open});

Future<List<AgentEditRow>> waitingAgentEdits(VaultStorage storage) async => [
  for (final proposal in await waitingAgentProposals(storage))
    (
      proposal: proposal,
      open: await planAgentProposal(storage, proposal) != null,
    ),
];

/// Writes an agent's suggestion into its pages through [workspace], so an open
/// editor and the sync see it, or drops it. False when it no longer fits.
Future<bool> decideAgentEdit(
  Vault vault,
  WorkspaceController workspace,
  AgentProposal proposal, {
  required bool accept,
  required String device,
}) async {
  final storage = vault.storage;
  if (!accept) {
    await decideAgentProposal(storage, proposal, 'rejected', device: device);
    return true;
  }
  final done = await acceptAgentProposal(
    storage,
    proposal,
    device: device,
    write: (path, text, edit) async {
      if (!await storage.exists(path)) {
        await storage.createDirectory(path.substring(0, path.lastIndexOf('/')));
        await vault.saveNote(path, text);
        return true;
      }
      var fits = true;
      final saved = await workspace.mutateNote(path, (current) {
        final next = edit(current);
        fits = next != null;
        return next ?? current;
      });
      return saved && fits;
    },
  );
  if (done) {
    unawaited(workspace.refreshIndex(updateStatus: false, always: true));
  }
  return done;
}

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

/// [source] with the accepted tags or the accepted other name of [proposal]
/// in its header. A page that has another name already keeps it.
String withProposedNames(String source, AudioProposal proposal) {
  if (proposal.kind == 'tags') {
    return addEnrichHeaderTags(source, proposal.note, [
      for (final tag in proposal.text.split(','))
        if (tag.trim().isNotEmpty) tag.trim(),
    ]);
  }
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
