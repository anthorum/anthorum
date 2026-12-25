/// What Anthorum learned from the owner's answers, as lines a person can read
/// and forget (SL.10). Forgetting deletes nothing: it adds a row to the
/// feedback ledger that cancels the answers before it, so it syncs like any
/// answer and can be taken back.
library;

import 'dart:convert';

import 'enrich.dart';
import 'loan.dart' show enrichLoanEntity;
import 'models.dart';
import 'storage.dart';

/// Every answer and signal that still teaches: the ledgers without what was
/// forgotten. What builds an [EnrichMemory] reads this; history and reports
/// read [loadEnrichFeedback], where a forgotten answer still happened.
Future<List<EnrichFeedback>> loadEnrichLessons(VaultStorage storage) async =>
    withoutForgotten([
      ...await loadEnrichFeedback(storage),
      ...await loadEnrichSignals(storage),
      ...await loadEnrichForgotten(storage),
    ]);

/// [rows] without the forget rows and the rows they cancel, oldest first.
List<EnrichFeedback> withoutForgotten(Iterable<EnrichFeedback> rows) {
  final live = <String, List<(int, EnrichFeedback)>>{};
  final forgotten = <String, List<(int, EnrichFeedback)>>{};
  for (final (i, row) in _byTime(rows).indexed) {
    final key = '${enrichKey(row.surface)}\n${row.entity}';
    switch (row.signal) {
      case enrichForgotten:
        (forgotten[key] ??= []).addAll(live.remove(key) ?? const []);
      case enrichRecalled:
        (live[key] ??= []).addAll(forgotten.remove(key) ?? const []);
      default:
        (live[key] ??= []).add((i, row));
    }
  }
  final kept = [for (final rows in live.values) ...rows]
    ..sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, row) in kept) row];
}

List<EnrichFeedback> _byTime(Iterable<EnrichFeedback> rows) {
  final sorted = rows.indexed.toList()
    ..sort((a, b) {
      final order = a.$2.at.compareTo(b.$2.at);
      return order != 0 ? order : a.$1.compareTo(b.$1);
    });
  return [for (final (_, row) in sorted) row];
}

enum LessonKind {
  /// A name that means a page, accepted and not the page's own name.
  name,

  /// A pair the owner said no to: never offered again.
  declined,

  /// A link the owner took out of the text: asked about, never made by itself.
  takenOut,
}

/// One thing learned: [surfaces] (its spellings, the latest first) and what
/// they mean, or do not mean.
class Lesson {
  const Lesson({
    required this.kind,
    required this.surfaces,
    required this.entity,
    required this.at,
    this.page,
    this.times = 1,
    this.automatic = false,
  });

  final LessonKind kind;
  final List<String> surfaces;

  /// A page id, or what else was declined: `tag:…`, `marker:…`, `proposed:…`,
  /// a loan or [enrichIgnoreEntity].
  final String entity;

  /// The page [entity] names (for a marker, the page it files under).
  final NoteRef? page;

  /// The latest answer.
  final String at;

  /// How often a name was accepted.
  final int times;

  /// Every accept came from the app itself.
  final bool automatic;
}

class _Pair {
  final spellings = <String, String>{}; // folded -> as last written
  int accepts = 0;
  bool rejected = false, takenOut = false, automatic = true;
  String at = '';
}

/// The lessons in [rows] ([loadEnrichLessons]), latest first. Left out: a page
/// that is gone, and a name that is simply the page's own name, because that
/// is read from the page and forgetting it would change nothing.
List<Lesson> enrichLessons(VaultIndex index, Iterable<EnrichFeedback> rows) {
  final pages = {for (final note in index.notesByPath.values) note.id: note};
  final owners = <String, Set<String>>{};
  for (final note in pages.values) {
    for (final name in [note.title, note.id, ...note.aliases]) {
      (owners[enrichKey(name)] ??= {}).add(note.id);
    }
  }
  final pairs = <String, Map<String, _Pair>>{};
  for (final row in _byTime(rows)) {
    if (row.shown) continue;
    final surface = enrichKey(row.surface);
    if (surface.isEmpty) continue;
    final pair = (pairs[row.entity] ??= {}).putIfAbsent(surface, _Pair.new);
    if (row.signal == enrichIgnored) continue;
    pair
      ..spellings[surface] = row.surface
      ..at = row.at;
    if (row.signal == enrichRemoved) {
      pair.takenOut = true;
      if (pair.accepts > 0) pair.accepts--;
    } else if (row.accepted) {
      pair
        ..accepts += 1
        ..rejected = false
        ..takenOut = false
        ..automatic = pair.automatic && row.proposedBy == 'auto';
    } else {
      pair.rejected = true;
    }
  }

  final lessons = <Lesson>[];
  for (final MapEntry(key: entity, value: bySurface) in pairs.entries) {
    final special = _isSpecial(entity);
    final page =
        pages[entity.startsWith('marker:') ? entity.substring(7) : entity];
    if (page == null && (!special || entity.startsWith('marker:'))) continue;
    final groups = <(LessonKind, List<(String, _Pair)>)>[];
    for (final MapEntry(key: surface, value: pair) in bySurface.entries) {
      final LessonKind kind;
      if (pair.rejected) {
        kind = LessonKind.declined;
      } else if (pair.takenOut) {
        kind = LessonKind.takenOut;
      } else if (pair.accepts > 0 && !special) {
        final named = owners[surface];
        if (named != null && named.length == 1 && named.contains(entity)) {
          continue;
        }
        kind = LessonKind.name;
      } else {
        continue;
      }
      // Case forms of one person's name work as one, and so do the names of
      // one declined page: they are forgotten as one.
      final proposal = entity.startsWith('proposed:');
      final same = proposal || page?.kind == 'person' && !special
          ? groups
                .where(
                  (g) =>
                      g.$1 == kind &&
                      (proposal ||
                          g.$2.any((s) => enrichSameStem(s.$1, surface))),
                )
                .firstOrNull
          : null;
      if (same == null) {
        groups.add((kind, [(surface, pair)]));
      } else {
        same.$2.add((surface, pair));
      }
    }
    for (final (kind, members) in groups) {
      members.sort((a, b) => b.$2.at.compareTo(a.$2.at));
      lessons.add(
        Lesson(
          kind: kind,
          surfaces: [for (final (key, pair) in members) pair.spellings[key]!],
          entity: entity,
          page: page,
          at: members.first.$2.at,
          times: members.fold(0, (sum, m) => sum + m.$2.accepts),
          automatic: members.every((m) => m.$2.automatic),
        ),
      );
    }
  }
  return lessons..sort((a, b) => b.at.compareTo(a.at));
}

bool _isSpecial(String entity) =>
    entity == enrichIgnoreEntity ||
    entity == enrichLoanEntity ||
    RegExp('^(tag|marker|proposed):').hasMatch(entity);

/// Forgets [lesson] on every device: the next suggestion is made as if the
/// question had never been answered. Links already in notes stay. [recall]
/// takes the forgetting back.
Future<void> forgetLesson(
  VaultStorage storage,
  Lesson lesson, {
  required String device,
  required DateTime now,
  bool recall = false,
}) async {
  final at = now.toUtc().toIso8601String();
  await storage.createDirectory(enrichFeedbackDir);
  await storage.appendBytes(
    '$enrichFeedbackDir/$device.jsonl',
    utf8.encode(
      [
        for (final surface in lesson.surfaces)
          '${jsonEncode(EnrichFeedback(surface: surface, entity: lesson.entity, accepted: false, signal: recall ? enrichRecalled : enrichForgotten, note: '', at: at, proposedBy: 'user'))}\n',
      ].join(),
    ),
  );
}
