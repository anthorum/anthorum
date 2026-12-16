import 'dart:convert';
import 'dart:math' as math;

import 'enrich.dart';
import 'models.dart';
import 'search_index.dart';
import 'storage.dart';

class ProposedEntity {
  const ProposedEntity({
    required this.key,
    required this.name,
    required this.type,
    required this.typeVotes,
    required this.notes,
    required this.sources,
    required this.days,
    required this.surfaces,
    required this.score,
  });

  final String key;
  final String name;
  final String type;
  final Map<String, int> typeVotes;
  final Set<String> notes;
  final Set<String> sources;
  final Set<String> days;
  final List<String> surfaces;
  final double score;
}

Future<Map<String, EnrichMentions>> loadAllEnrichMentions(
  VaultStorage storage,
) async {
  final mentionsByNote = <String, EnrichMentions>{};
  try {
    for (final file in await storage.list(
      path: enrichMentionsDir,
      recursive: true,
    )) {
      if (file.isDirectory || !file.path.endsWith('.json')) continue;
      try {
        final value = jsonDecode(await storage.readText(file.path));
        final mentions = EnrichMentions.tryParse(value);
        if (mentions == null) continue;
        final relativePath = file.path.substring(enrichMentionsDir.length + 1);
        final notePath = '${relativePath.substring(0, relativePath.length - 5)}.typ';
        mentionsByNote[notePath] = mentions;
      } catch (_) {
        // A missing or malformed sidecar should not prevent loading others.
      }
    }
  } catch (_) {
    // Missing or unavailable mentions directory means there are no mentions.
  }
  return mentionsByNote;
}

bool _firstWordResolved(
  Set<String> keys,
  Map<String, Set<String>> firstWordPages,
  Set<String> fullyNamed,
) {
  for (final key in keys) {
    final ids = firstWordPages[key];
    if (ids != null && ids.any((id) => fullyNamed.contains(id))) return true;
  }
  return false;
}

List<ProposedEntity> proposedEntities(
  Map<String, EnrichMentions> mentionsByNote,
  VaultIndex index,
  List<EnrichFeedback> ledger, {
  DateTime? now,
}) {
  final existing = <String>{
    for (final note in index.notesByPath.values) ...[
      enrichKey(note.title),
      for (final alias in note.aliases) enrichKey(alias),
    ],
  };
  // firstWord -> page ids: every first word of a multi-word title or alias.
  final firstWordPages = <String, Set<String>>{};
  // fullKey -> page ids: every full title or alias.
  final fullKeyPages = <String, Set<String>>{};
  for (final note in index.notesByPath.values) {
    for (final name in [note.title, ...note.aliases]) {
      final key = enrichKey(name);
      final fullIds = fullKeyPages.putIfAbsent(key, () => <String>{});
      fullIds.add(note.id);
      final words = name.trim().split(RegExp(r'\s+'));
      if (words.length >= 2) {
        final firstIds = firstWordPages.putIfAbsent(
          enrichKey(words.first),
          () => <String>{},
        );
        firstIds.add(note.id);
      }
    }
  }
  final parents = <int>[];
  final keys = <String, int>{};
  final occurrences = <(int, String, EnrichMention)>[];

  int root(int id) {
    while (parents[id] != id) {
      parents[id] = parents[parents[id]];
      id = parents[id];
    }
    return id;
  }

  for (final entry in mentionsByNote.entries) {
    // Page ids this note's mentions fully name: a mention whose surface is
    // a full title or alias of a page.
    final fullyNamed = <String>{};
    for (final mention in entry.value.mentions) {
      for (final variant in transliterationVariants(mention.surface)) {
        final ids = fullKeyPages[enrichKey(variant)];
        if (ids != null) fullyNamed.addAll(ids);
      }
    }
    for (final mention in entry.value.mentions) {
      final variants = {
        for (final variant in transliterationVariants(mention.surface))
          enrichKey(variant),
      };
      if (variants.any(existing.contains)) continue;
      // A first-word mention is resolved when the same note fully names the
      // page that the first word belongs to.
      if (_firstWordResolved(variants, firstWordPages, fullyNamed)) continue;
      final id = parents.length;
      parents.add(id);
      for (final key in variants) {
        final previous = keys[key];
        if (previous != null) {
          final a = root(id);
          final b = root(previous);
          if (a != b) parents[a] = b;
        }
        keys[key] = id;
      }
      occurrences.add((id, entry.key, mention));
    }
  }

  final groups = <int, List<(String, EnrichMention)>>{};
  for (final (id, path, mention) in occurrences) {
    (groups[root(id)] ??= []).add((path, mention));
  }
  final result = <ProposedEntity>[];
  final dailyDate = RegExp(r'\d{4}-\d{2}-\d{2}');
  for (final group in groups.values) {
    final votes = <String, int>{};
    final names = <String, int>{};
    final notes = <String>{};
    final sources = <String>{};
    final days = <String>{};
    for (final (path, mention) in group) {
      votes.update(mention.type, (n) => n + 1, ifAbsent: () => 1);
      names.update(mention.surface, (n) => n + 1, ifAbsent: () => 1);
      notes.add(path);
      sources.add(path.split('/').first);
      final date =
          (path.startsWith('daily/')
              ? dailyDate.firstMatch(path)?.group(0)
              : null) ??
          index.notesByPath[path]?.date;
      if (date != null) days.add(date);
    }
    if (notes.length < 2 && sources.length < 2) continue;
    final type = votes.keys.reduce(
      (a, b) =>
          votes[a]! > votes[b]! || (votes[a] == votes[b] && a.compareTo(b) < 0)
          ? a
          : b,
    );
    final name = names.keys.reduce((a, b) => names[a]! >= names[b]! ? a : b);
    result.add(
      ProposedEntity(
        key: enrichKey(group.first.$2.surface),
        name: name,
        type: type,
        typeVotes: votes,
        notes: notes,
        sources: sources,
        days: days,
        surfaces: names.keys.toList(),
        score: notes.length.toDouble(),
      ),
    );
  }
  return result;
}

List<ProposedEntity> weeklyProposals(
  List<ProposedEntity> all,
  List<EnrichFeedback> ledger,
  DateTime now,
) {
  final byKey = <String, List<EnrichFeedback>>{};
  for (final row in ledger) {
    if (!row.entity.startsWith('proposed:')) continue;
    final key = row.entity.substring('proposed:'.length);
    (byKey[key] ??= []).add(row);
  }

  // (type, source) pairs of proposals the user accepted earlier.
  final accepted = <String>{
    for (final row in ledger)
      if (row.accepted && !row.shown && row.entity.startsWith('proposed:'))
        for (final type in row.context.where((f) => f.startsWith('type:')))
          for (final src in row.context.where((f) => f.startsWith('src:')))
            '${type.substring(5)}|${src.substring(4)}',
  };
  final ranked = <(ProposedEntity, double)>[];
  for (final entity in all) {
    final rows = byKey[entity.key] ?? const <EnrichFeedback>[];
    if (rows.any((row) => !row.shown && !row.accepted)) continue;

    final decisions = rows.where((row) => !row.shown).toList();
    if (decisions.isEmpty) {
      final showings = rows.where((row) => row.shown).toList();
      if (showings.length >= 3) {
        DateTime? lastShown;
        for (final row in showings) {
          final at = DateTime.tryParse(row.at);
          if (at != null && (lastShown == null || at.isAfter(lastShown))) {
            lastShown = at;
          }
        }
        if (lastShown != null &&
            now.isBefore(lastShown.add(const Duration(days: 30)))) {
          continue;
        }
      }
    }

    final base =
        entity.notes.length *
        (1 + math.log(1 + entity.days.length)) *
        entity.sources.length;
    final lifted = entity.sources.any(
      (source) => accepted.contains('${entity.type}|$source'),
    );
    ranked.add((entity, base * (lifted ? 1.5 : 1)));
  }

  ranked.sort((a, b) {
    final scoreOrder = b.$2.compareTo(a.$2);
    return scoreOrder != 0 ? scoreOrder : a.$1.key.compareTo(b.$1.key);
  });
  return [
    for (final (e, score) in ranked.take(10))
      ProposedEntity(
        key: e.key,
        name: e.name,
        type: e.type,
        typeVotes: e.typeVotes,
        notes: e.notes,
        sources: e.sources,
        days: e.days,
        surfaces: e.surfaces,
        score: score,
      ),
  ];
}
