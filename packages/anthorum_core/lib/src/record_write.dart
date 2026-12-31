// How agents' tools write notes and records (`anthorum mcp`, `anthorum call`,
// `anthorum facts`), and the log of what they did.

import 'dart:convert';
import 'dart:io';

import 'agent_edits.dart';
import 'attention.dart';
import 'enrich.dart' show appendAboveAutoBlock;
import 'helper_name.dart';
import 'markdown_typst.dart' show markdownToTypst;
import 'note_edit.dart';
import 'note_files.dart';
import 'scanner.dart';
import 'storage.dart';
import 'values.dart' show escapeMarkup;

/// The log of what agents wrote: [Decision] rows, one file for all of them.
const agentLogPath = '_system/decisions/mcp.jsonl';

/// Refuses to go on when the log's path holds a link.
Future<void> checkAgentLog(Directory root) => checkVaultPath(
  root,
  agentLogPath,
  mayBeMissing: true,
  what: 'decision ledger',
);

/// Logs that an agent's tool did [action] on [item]. The note is changed by
/// then, so a log that can't be written is no error of the tool: the agent
/// would do its work again.
Future<void> logAgentWrite(
  VaultStorage storage, {
  required String item,
  required String action,
  required String target,
  String? context,
}) async {
  final row = utf8.encode(
    encodeDecisions([
      Decision(
        at: DateTime.now().toUtc().toIso8601String(),
        device: 'mcp',
        item: item,
        source: 'mcp',
        action: action,
        target: target,
        context: context,
      ),
    ]),
  );
  for (var left = 1; ; left--) {
    try {
      return await storage.appendBytes(agentLogPath, row);
    } on FileSystemException catch (error) {
      if (left > 0) continue;
      return stderr.writeln('The log of agents missed "$action": $error');
    }
  }
}

/// Where a tool's note changes go: into the notes, or, when agents only
/// propose here (SL.8), into one proposal for the user.
class NoteWrites {
  NoteWrites(
    this.storage,
    this.tool, {
    required this.client,
    required this.propose,
  });

  final LocalVaultStorage storage;
  final String tool, client;
  final bool propose;
  final edits = <AgentEdit>[];

  /// Changes the note at [path] from [before] (null: new) to [after]. Throws
  /// when the note no longer holds [before]: the app or a sync wrote it.
  Future<void> note(String path, String? before, String after) async {
    if (propose) {
      edits.add(AgentEdit.between(path, before, after));
    } else {
      await replaceNoteIfUnchanged(storage, path, before, after);
    }
  }

  /// Saves the collected changes as one proposal; returns the tool's answer.
  Future<String> send(String title) async {
    final proposal = await saveAgentProposal(
      storage,
      tool: tool,
      client: client,
      title: title,
      edits: edits,
    );
    return jsonEncode({
      'proposed': proposal.id,
      'path': proposal.path,
      'state':
          'Waiting for the user in Incoming. Nothing has changed yet, so do '
          'not send it again.',
    });
  }
}

/// Makes the note at [path]. Exclusive: never over a file that another program
/// made since the caller looked. The text goes in as one atomic write; when
/// that fails, no empty page stays.
Future<void> createNote(Directory root, String path, String source) async {
  final file = File('${root.path}/$path');
  await file.create(exclusive: true);
  var written = false;
  try {
    await LocalVaultStorage(root).writeText(path, source);
    written = true;
  } finally {
    try {
      if (!written && await file.length() == 0) await file.delete();
    } on FileSystemException {
      // The write's own error says more.
    }
  }
}

/// Adds [text] (Markdown) to the end of the note with [id], or puts it in place
/// of what stands under [heading]. The header stays as it is. Returns the
/// note's path and title; throws with a reason.
Future<({String path, String title})> editNoteText(
  Directory root,
  String id,
  String text,
  NoteWrites writes, {
  required NoteLookup notes,
  String? heading,
}) async {
  final (:path, :source) = await notes.single(id);
  await checkAgentLog(root);
  guardNoteWrite(path, utf8.encode(source));
  final header = noteHeaderCall.firstMatch(source);
  final before = scanNote(path, source);
  if (header == null || before.id != id) {
    throw const FormatException('Target is not a note');
  }
  final updated = heading == null
      ? appendAboveAutoBlock(
          source,
          '\n${markdownToTypst(text, headingOffset: 1)}',
        )
      : replaceNoteSection(
          source,
          heading,
          markdownToTypst(
            text,
            headingOffset: noteSectionLevel(source, heading) ?? 2,
          ),
          headerEnd: header.end,
        );
  final after = scanNote(path, updated);
  if (!updated.startsWith(source.substring(0, header.end)) ||
      after.id != before.id ||
      after.kind != before.kind ||
      after.title != before.title) {
    throw const FormatException('The edit would change the note header');
  }
  guardNoteWrite(path, utf8.encode(updated));
  await writes.note(path, source, updated);
  if (!writes.propose) {
    await logAgentWrite(
      LocalVaultStorage(root),
      item: id,
      action: heading == null ? 'appended-to-note' : 'replaced-section',
      target: path,
    );
  }
  return (path: path, title: before.title);
}

/// A note that a program owns: `notes/records/<kind>/<id>.typ`.
class VaultRecord {
  const VaultRecord({
    required this.kind,
    required this.id,
    required this.title,
    required this.owner,
    required this.properties,
    this.body,
  });

  final String kind, id, title, owner;
  /// A null value takes that field off the page.
  final Map<Object?, Object?> properties;

  /// Null keeps the text of a page that exists.
  final String? body;

  String get path => 'notes/records/$kind/$id.typ';

  bool get isValid {
    final identifier = RegExp(r'^[a-z0-9][a-z0-9._-]{0,79}$');
    final controls = RegExp(r'[\x00-\x1f\x7f-\x9f]');
    bool value(Object? v) => v is String && !controls.hasMatch(v);
    return identifier.hasMatch(kind) &&
        identifier.hasMatch(id) &&
        title.trim().isNotEmpty &&
        value(title) &&
        owner.trim().isNotEmpty &&
        value(owner) &&
        !(body ?? '').contains('\x00') &&
        properties.entries.every(
          (entry) =>
              entry.key is String &&
              RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(entry.key as String) &&
              switch (entry.value) {
                null => true,
                final List<Object?> list => list.every(value),
                final other => value(other),
              },
        );
  }
}

/// Makes or updates [record] and returns its path. An existing page must have
/// the same owner; what the user added to it stays. Throws with a reason.
///
/// With [create] the record is a new one: a [PathExistsException] says that the
/// path is taken, also when another writer took it a moment ago.
Future<String> writeRecord(
  Directory root,
  VaultRecord record,
  NoteWrites writes, {
  required NoteLookup notes,
  bool create = false,
}) async {
  final VaultRecord(:kind, :id, :title, :owner, :path) = record;
  if (!record.isValid) throw const FormatException('Invalid record');
  if (await FileSystemEntity.type('${root.path}/notes', followLinks: false) !=
      FileSystemEntityType.directory) {
    throw const FileSystemException('Unsafe path');
  }
  await checkAgentLog(root);
  await checkVaultPath(root, path, mayBeMissing: true, what: 'record path');
  if ((await notes.ids()).entries.any((n) => n.key != path && n.value == id)) {
    throw const FormatException('Note ID already exists');
  }
  final file = File('${root.path}/$path');
  final before = !create && await file.exists()
      ? await file.readAsString()
      : null;
  final merged = <String, Object?>{};
  if (before != null) {
    guardNoteWrite(path, utf8.encode(before));
    final note = scanNote(path, before);
    if (note.id != id || note.properties['owner'] != owner) {
      throw const FormatException('Record owner or ID does not match');
    }
    merged.addAll(note.properties);
  }
  merged.addAll(record.properties.cast<String, Object?>());
  merged.removeWhere((_, value) => value == null);
  merged['owner'] = owner;
  final text = record.body;
  final String source;
  if (before == null) {
    final header = serializeNoteHeader(
      NoteMetadataDraft(id: id, title: title, kind: kind, properties: merged),
    );
    source =
        '#import "/_system/$helperName.typ" as $helperName\n\n$header\n\n${escapeMarkup(text ?? '')}\n';
  } else {
    // Tags, other names, project and date are the user's; without a body
    // the text of the page is too.
    final now = NoteMetadataDraft.fromNote(scanNote(path, before));
    final changed = replaceNoteHeader(
      before,
      NoteMetadataDraft(
        id: id,
        title: title,
        kind: kind,
        project: now.project,
        date: now.date,
        tags: now.tags,
        aliases: now.aliases,
        properties: merged,
      ),
    );
    source = text == null
        ? changed
        : replaceNoteBody(changed, '${escapeMarkup(text)}\n');
  }
  guardNoteWrite(path, utf8.encode(source));
  if (before != null || writes.propose) {
    await writes.note(path, before, source);
  } else {
    await file.parent.create(recursive: true);
    await createNote(root, path, source);
  }
  if (!writes.propose) {
    await logAgentWrite(
      LocalVaultStorage(root),
      item: id,
      action: before == null ? 'created-record' : 'updated-record',
      target: path,
      context: '$kind, $owner',
    );
  }
  return path;
}
