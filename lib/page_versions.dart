import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:drift/drift.dart';

import 'database/anthorum_database.dart';
import 'database/note_persistence.dart';
import 'database/revision_publisher.dart';
import 'nextcloud_sync/conflict_merge.dart';

/// Marks a revision that the list always shows, whatever was saved right after
/// it: the page as it was before an older version came back.
const _keptKey = 'page-kept:';

/// Saves closer together than this are one version in the list.
const _together = Duration(minutes: 10);

/// One earlier state of a page's text, without its header: title, tags and the
/// other details of a page stay as they are when a version comes back.
class PageVersion {
  const PageVersion({
    required this.at,
    required this.body,
    this.before,
    this.split = false,
  });

  final DateTime at; // UTC
  final String body;

  /// The text of the version before it; null for the first one.
  final String? before;

  /// Written on another branch: two devices changed the page from the same
  /// text, and this side is not what the page went on from.
  final bool split;
}

/// Where the text of a page starts: after its import and its header.
int pageBodyStart(String source) {
  var at =
      noteHeaderEnd(source) ??
      RegExp(
        r'^(?:#import [^\n]*(?:\n|$)|[ \t]*\n)+',
      ).firstMatch(source)?.end ??
      0;
  while (at < source.length && '\r\n'.contains(source[at])) {
    at++;
  }
  return at;
}

String pageBody(String source) => source.substring(pageBodyStart(source));

/// [source] with [body] in place of its text.
String withPageBody(String source, String body) {
  final head = source.substring(0, pageBodyStart(source));
  return head.isEmpty || head.endsWith('\n') || body.isEmpty
      ? '$head$body'
      : '$head\n\n$body';
}

/// How many lines with text [version] added to and took from the one before.
({int added, int removed}) versionChange(PageVersion version) {
  var added = 0, removed = 0;
  for (final block in conflictBlocks(version.before ?? '', version.body)) {
    final count = _textLines(block.text).length;
    if (block.side == ConflictSide.remote) added += count;
    if (block.side == ConflictSide.local) removed += count;
  }
  return (added: added, removed: removed);
}

/// The versions of the page at [path], newest first. [now] is its present text.
///
/// Every save is a revision in [database]. The other side of a split is not:
/// receiving it only records that there was one, so those are read from the
/// revision files of the vault. [onUnread] is told of one that can't be read.
Future<List<PageVersion>> listPageVersions({
  required AnthorumDatabase database,
  required VaultStorage storage,
  required String path,
  required String now,
  void Function()? onUnread,
}) async {
  final nodeId = await _nodeId(database, path, now);
  if (nodeId == null) return const [];
  // A page that has the new name of the helper compares with old text, and
  // gets it back, under that name too.
  final renamed = now.contains('#anthorum.') || now.contains('anthorum.note');
  String? bodyOf(RevisionData revision) {
    final content = (jsonDecode(revision.payloadJson) as Map)['content'];
    if (content is! String || content.isEmpty) return null; // deleted
    final body = pageBody(content);
    return renamed && body.contains('tylog')
        ? renameHelperCalls(body, to: 'anthorum').text
        : body;
  }

  final rows = await _revisionsOf(database, nodeId);
  final kept = {
    for (final row in await (database.select(
      database.databaseMetadata,
    )..where((t) => t.key.like('$_keptKey%'))).get())
      row.key.substring(_keptKey.length),
  };
  final other = await _splitRevisions(database, storage, nodeId, {
    for (final row in rows) row.id,
  }, onUnread: onUnread);
  final byId = {for (final row in rows.followedBy(other)) row.id: row};
  final versions = [
    ..._joined(rows, bodyOf, kept, (first) => null, split: false),
    for (final branch in _branches(other))
      ..._joined(branch, bodyOf, kept, (first) {
        final parent = byId[first.parentRevisionId];
        return parent == null ? null : bodyOf(parent);
      }, split: true),
  ];
  return versions..sort((a, b) => b.at.compareTo(a.at));
}

/// [rows] of one branch, oldest first, as versions. Saves within ten minutes
/// are one, unless the next save lost lines: that is the text people look for.
List<PageVersion> _joined(
  List<RevisionData> rows,
  String? Function(RevisionData) bodyOf,
  Set<String> kept,
  String? Function(RevisionData first) beforeOf, {
  required bool split,
}) {
  final out = <PageVersion>[];
  var before = rows.isEmpty ? null : beforeOf(rows.first);
  ({RevisionData row, String body})? last;
  var started = 0;
  void close() {
    final done = last;
    if (done == null) return;
    out.add(
      PageVersion(
        at: DateTime.fromMillisecondsSinceEpoch(
          done.row.createdAtMs,
          isUtc: true,
        ),
        body: done.body,
        before: before,
        split: split,
      ),
    );
    before = done.body;
  }

  for (final row in rows) {
    final body = bodyOf(row);
    if (body == null) continue;
    final previous = last;
    if (previous == null) {
      if (body == before) continue;
      started = row.createdAtMs;
    } else {
      // Only the details in its header changed.
      if (body == previous.body) {
        if (kept.contains(row.id)) last = (row: row, body: body);
        continue;
      }
      if (row.createdAtMs - started >= _together.inMilliseconds ||
          kept.contains(previous.row.id) ||
          _losesLines(previous.body, body)) {
        close();
        started = row.createdAtMs;
      }
    }
    last = (row: row, body: body);
  }
  close();
  return out;
}

bool _losesLines(String from, String to) {
  final before = _textLines(from), after = _textLines(to);
  if (after.length < before.length) return true;
  final left = <String, int>{};
  for (final line in after) {
    left[line] = (left[line] ?? 0) + 1;
  }
  var lost = 0;
  for (final line in before) {
    final count = left[line] ?? 0;
    count == 0 ? lost++ : left[line] = count - 1;
  }
  return lost > 1; // one is the line being written
}

List<String> _textLines(String text) => [
  for (final line in const LineSplitter().convert(text))
    if (line.trim().isNotEmpty) line.trim(),
];

/// The page's id in the database, as [persistNoteSource] finds it.
Future<String?> _nodeId(
  AnthorumDatabase database,
  String path,
  String source,
) async {
  final mapped =
      await (database.select(database.importItems)
            ..where(
              (t) => t.targetPath.equals(path) & t.targetNodeId.isNotNull(),
            )
            ..orderBy([
              (t) => OrderingTerm.desc(t.updatedAtMs),
              (t) => OrderingTerm.desc(t.targetNodeId),
            ])
            ..limit(1))
          .getSingleOrNull();
  final id = mapped?.targetNodeId ?? scanNote(path, source).id;
  return id.isEmpty ? null : id;
}

/// Oldest first.
Future<List<RevisionData>> _revisionsOf(
  AnthorumDatabase database,
  String nodeId,
) =>
    (database.select(database.revisions)
          ..where(
            (t) => t.entityKind.equals('node') & t.entityId.equals(nodeId),
          )
          ..orderBy([
            (t) => OrderingTerm.asc(t.createdAtMs),
            (t) => OrderingTerm.asc(t.id),
          ]))
        .get();

/// The revisions of [nodeId] that only the vault's files have, oldest first.
///
/// A file is named after the first revision in it. So such a revision is in a
/// file whose name the database does not know, or in one that starts with a
/// revision of this page ([known]) and goes on differently.
Future<List<RevisionData>> _splitRevisions(
  AnthorumDatabase database,
  VaultStorage storage,
  String nodeId,
  Set<String> known, {
  void Function()? onUnread,
}) async {
  final ids = database.revisions.id;
  final all = {
    for (final row in await (database.selectOnly(
      database.revisions,
    )..addColumns([ids])).get())
      row.read(ids)!,
  };
  final paths = [
    for (final file in await storage.list(path: '_system/revisions'))
      if (!file.isDirectory && file.path.endsWith('.json'))
        if (file.path.split('/').last case final name)
          if (name.substring(0, name.length - 5) case final id
              when !all.contains(id) || known.contains(id))
            file.path,
  ];
  final found = <String, RevisionData>{};
  Future<void> read(String path) async {
    try {
      final bytes = await storage.readBytes(path);
      for (final (:revision, node: _, annotation: _)
          in RevisionPublisher.decodeEnvelopes(bytes)) {
        if (revision.entityKind == 'node' &&
            revision.entityId == nodeId &&
            !known.contains(revision.id)) {
          found[revision.id] = revision;
        }
      }
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('read a revision', error, stack));
      // Half written by a sync: the other versions are still shown.
      if (error is! FormatException) onUnread?.call();
    }
  }

  const atOnce = 8;
  for (var i = 0; i < paths.length; i += atOnce) {
    await Future.wait(
      paths.sublist(i, math.min(i + atOnce, paths.length)).map(read),
    );
  }
  return found.values.toList()..sort((a, b) {
    final byTime = a.createdAtMs.compareTo(b.createdAtMs);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  });
}

/// [rows], oldest first, as chains of parent and child.
List<List<RevisionData>> _branches(List<RevisionData> rows) {
  final out = <List<RevisionData>>[];
  final endingIn = <String, List<RevisionData>>{};
  for (final row in rows) {
    final branch = endingIn.remove(row.parentRevisionId) ?? <RevisionData>[];
    if (branch.isEmpty) out.add(branch);
    branch.add(row);
    endingIn[row.id] = branch;
  }
  return out;
}

/// Makes sure that [source], the page as it is, stays in the list when an older
/// version replaces it. A save within a minute of the last one would otherwise
/// take its place.
Future<void> keepPageVersion({
  required AnthorumDatabase database,
  required String path,
  required String source,
}) => database.transaction(() async {
  final nodeId = await _nodeId(database, path, source);
  if (nodeId == null) return;
  Future<RevisionData?> head() async =>
      (await _revisionsOf(database, nodeId)).lastOrNull;
  var last = await head();
  final saved = last == null
      ? null
      : (jsonDecode(last.payloadJson) as Map)['content'];
  if (saved != source) {
    last = (await persistNoteSource(
      database: database,
      path: path,
      source: source,
    )).revision;
  }
  await (database.delete(
    database.databaseMetadata,
  )..where((t) => t.key.equals('note-draft:${last!.id}'))).go();
  await database
      .into(database.databaseMetadata)
      .insertOnConflictUpdate(
        DatabaseMetadataData(
          key: '$_keptKey${last!.id}',
          value: '',
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
});

/// [now] with the [ticked] blocks of `conflictBlocks(now, then)` back in it,
/// everything else as it is.
///
/// A task or passage that the page still has, in another state, gets its old
/// state where it stands: two with one id would be one too many.
String bringBackBlocks(List<ConflictBlock> blocks, Set<int> ticked) {
  final now = [for (final block in blocks) block.localText].join();
  final present = {for (final call in identifiedCalls(now)) call.key};
  final changed = <String, String>{};
  final parts = <ConflictBlock>[];
  for (final (i, block) in blocks.indexed) {
    if (block.side != ConflictSide.remote) {
      parts.add(block);
      continue;
    }
    if (!ticked.contains(i)) continue;
    var text = block.remoteText;
    final calls = identifiedCalls(text).toList()
      ..sort((a, b) => b.call.start.compareTo(a.call.start));
    for (final item in calls) {
      if (!present.contains(item.key)) continue;
      changed[item.key] = item.call.source;
      final start = item.call.start;
      final from = start == 0 ? 0 : text.lastIndexOf('\n', start - 1) + 1;
      final end = text.indexOf('\n', item.call.end);
      text = text.replaceRange(from, end < 0 ? text.length : end + 1, '');
    }
    if (text.isNotEmpty) parts.add(ConflictBlock.remote(text));
  }
  var out = parts.any((part) => part.side == ConflictSide.remote)
      ? mergeConflictBlocks(parts)
      : now;
  final calls = identifiedCalls(out).toList()
    ..sort((a, b) => b.call.start.compareTo(a.call.start));
  for (final item in calls) {
    final old = changed[item.key];
    if (old != null) {
      out = out.replaceRange(item.call.start, item.call.end, old);
    }
  }
  return out;
}
