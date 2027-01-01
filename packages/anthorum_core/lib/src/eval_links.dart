/// Gold-set evaluation of the Links resolver without writing to the vault.
library;

import 'dart:convert';
import 'dart:math';

import 'enrich.dart';
import 'lessons.dart';
import 'models.dart';
import 'ontology.dart';
import 'origin.dart';
import 'scanner.dart';
import 'storage.dart';
import 'vault.dart';

Future<EnrichMentions> _readMentions(
  VaultStorage storage,
  String notePath,
) async {
  final record = await readEnrichRecord(storage, notePath);
  final mentions = record == null ? null : EnrichMentions.tryParse(record);
  if (mentions == null) throw FormatException('Invalid mentions: $notePath');
  return mentions;
}

EnrichDecision? _resolve(
  EnrichMentions extracted,
  EnrichMention mention,
  VaultIndex index,
  EnrichMemory memory,
) {
  final note = index.notesByPath[extracted.note];
  if (note == null) {
    throw StateError('Note absent from index: ${extracted.note}');
  }
  return resolveMentions(
    EnrichMentions(
      note: extracted.note,
      contentSha: extracted.contentSha,
      mentions: [mention],
    ),
    note,
    memory,
  ).firstOrNull;
}

/// Sorted input plus a fixed seed makes repeated labelling samples reproducible.
/// Gold identifies mentions by note+surface, so repeated occurrences use the first.
/// [ambiguous] keeps only rows whose top two candidates score within the
/// resolver's margin (log 4), closest first, with the gap as `gap`: the rows a
/// ledger can move. It returns up to [count] rows.
Future<List<Map<String, Object?>>> sampleLinks(
  VaultStorage storage,
  VaultIndex index,
  int count, {
  bool ambiguous = false,
}) async {
  if (count <= 0) throw ArgumentError.value(count, 'count', 'must be positive');
  final records = await loadAllEnrichRecords(storage);
  final notes = records.keys.toList()..sort();
  final memory = EnrichMemory.build(index, await loadEnrichLessons(storage));
  final rows = <Map<String, Object?>>[];
  final seen = <(String, String)>{};
  for (final notePath in notes) {
    final extracted = EnrichMentions.tryParse(records[notePath]);
    if (extracted == null) {
      throw FormatException('Invalid mentions: $notePath');
    }
    // A mentions file can outlive its note (renamed or deleted day).
    if (!index.notesByPath.containsKey(extracted.note)) continue;
    var lines = <String>[];
    try {
      if (await storage.exists(extracted.note)) {
        lines = const LineSplitter().convert(
          await storage.readText(extracted.note),
        );
      }
    } catch (_) {
      // A note may be unreadable even when its mentions remain available.
    }
    for (final mention in extracted.mentions) {
      if (!seen.add((extracted.note, mention.surface))) continue;
      final decision = _resolve(extracted, mention, index, memory);
      var context = mention.line > 0 && mention.line <= lines.length
          ? enrichPlainLine(lines[mention.line - 1]).trim()
          : '';
      if (context.length > 200) context = context.substring(0, 200);
      final ranked = decision?.candidates ?? const <EnrichCandidate>[];
      final gap = ranked.length < 2 ? null : ranked[0].score - ranked[1].score;
      if (ambiguous && (gap == null || gap >= log(4))) continue;
      rows.add({
        'note': extracted.note,
        'surface': mention.surface,
        'type': mention.type,
        'line': mention.line,
        'context': context,
        'candidates': [
          for (final c in decision?.candidates ?? <EnrichCandidate>[])
            c.note.id,
        ],
        'entity': null,
        if (ambiguous) 'gap': gap,
      });
    }
  }
  if (ambiguous) {
    rows.sort((a, b) => (a['gap'] as double).compareTo(b['gap'] as double));
    return rows.take(count).toList();
  }
  if (count > rows.length) {
    throw StateError(
      'Requested $count mentions; only ${rows.length} available',
    );
  }
  rows.shuffle(Random(42));
  return rows.take(count).toList();
}

/// The names whose first suggestion is another one because of the answers,
/// sorted; null without a readable index. Both sides resolve every mentions
/// file of the box, without the links that accepts wrote into pages.
Future<List<String>?> namesMovedByAnswers(VaultStorage storage) async {
  final scanned = await loadVaultIndex(storage);
  if (scanned == null) return null;
  final answers = await loadEnrichLessons(storage);
  final index = _withoutLedgerLinks(scanned, answers);
  final ontology = (await loadOntology(storage)).ontology;
  final without = EnrichMemory.build(index, const [], ontology);
  final learned = EnrichMemory.build(index, answers, ontology);
  final moved = <String, String>{};
  for (final record in (await loadAllEnrichRecords(storage)).values) {
    final mentions = EnrichMentions.tryParse(record);
    final note = index.notesByPath[mentions?.note];
    if (mentions == null || note == null) continue;
    Map<EnrichMention, String?> first(EnrichMemory memory) => {
      for (final d in resolveMentions(mentions, note, memory))
        d.mention: d.target?.id,
    };
    final was = first(without);
    final now = first(learned);
    for (final mention in mentions.mentions) {
      if (was[mention] != now[mention]) {
        moved[enrichKey(mention.surface)] = mention.surface;
      }
    }
  }
  return moved.values.toList()..sort();
}

/// The index without the links that accepted mentions wrote back into notes.
///
/// Write-back turns an accept into an inline link, so both arms would learn the
/// ledger from the index as context; the held-out arm gets it back from the
/// ledger itself. A link the user also typed by hand is dropped too: the cost
/// is a slightly poorer baseline, never a leak.
VaultIndex _withoutLedgerLinks(
  VaultIndex index,
  Iterable<EnrichFeedback> ledger,
) {
  final accepted = <String, Set<String>>{};
  for (final event in ledger) {
    if (event.accepted) {
      accepted.putIfAbsent(event.note, () => {}).add(event.entity);
    }
  }
  if (accepted.isEmpty) return index;
  final resolver = LinkResolver(index.notesByPath.values);
  String? idOf(String target) => switch (resolver.resolve(target).path) {
    final path? => index.notesByPath[path]?.id,
    null => null,
  };
  return VaultIndex(
    notesByPath: {
      for (final MapEntry(key: path, value: note) in index.notesByPath.entries)
        path: switch (accepted[path]) {
          final ids? => note.copyWith(
            outgoingLinks: [
              for (final target in note.outgoingLinks)
                if (!ids.contains(idOf(target))) target,
            ],
          ),
          null => note,
        },
    },
    backlinksByTarget: index.backlinksByTarget,
  );
}

/// Only feedback recorded before the cutoff may teach the held-out arm.
List<EnrichFeedback> _before(List<EnrichFeedback> ledger, String? cutoff) => [
  for (final event in ledger)
    if (cutoff == null || event.at.compareTo(cutoff) < 0) event,
];

/// A mention that is only a date, a time or a number names no page.
bool _isOnlyDigits(String surface) =>
    !RegExp(r'\p{L}', unicode: true).hasMatch(surface);

/// The text of [line] (1-based) and up to [around] lines with words before and
/// after it; empty when the note has no such line.
Map<String, String> _surroundings(List<String> lines, int line, int around) {
  String plain(int i) {
    final text = _plain(lines[i]);
    return text.length > 300 ? '${text.substring(0, 300)}…' : text;
  }

  if (line < 1 || line > lines.length) return const {};
  List<String> near(Iterable<int> places) => [
    for (final i in places)
      if (i >= 0 && i < lines.length && _hasWords(plain(i))) plain(i),
  ].take(around).toList();
  return {
    'before': near([
      for (var i = line - 2; i >= line - 12; i--) i,
    ]).reversed.join('\n'),
    'context': plain(line - 1),
    'after': near([for (var i = line; i < line + 10; i++) i]).join('\n'),
  };
}

String _plain(String line) =>
    enrichPlainLine(line.replaceFirst(RegExp(r'^\s*=+\s+'), '')).trim();

bool _hasWords(String text) =>
    !text.startsWith('#') && RegExp(r'\p{L}{2}', unicode: true).hasMatch(text);

/// The rows of [goldJsonl] worth asking a person about, and why the others are
/// left out.
///
/// Whether the ledger helps is read from the rows where the first suggestion
/// with it differs from the one without it ([signTest]). A row where both are
/// the same cannot change that, whatever its answer, so it is not asked. The
/// rules never look at an answer. Every row kept shows its text and names its
/// pages (`choices`), without telling which arm suggested which.
Future<({List<Map<String, Object?>> rows, Map<String, int> leftOut})>
linkQuestions(
  VaultStorage storage,
  VaultIndex index,
  String goldJsonl, {
  String? ledgerBefore,
}) async {
  final ledger = await loadEnrichLessons(storage);
  index = _withoutLedgerLinks(index, ledger);
  final feedback = _before(ledger, ledgerBefore);
  final baseline = EnrichMemory.build(index, const []);
  // Most rows have no feedback of their own to hold back: they share this one.
  final everything = EnrichMemory.build(index, feedback);
  final byId = {for (final note in index.notesByPath.values) note.id: note};
  final rows = <Map<String, Object?>>[];
  final leftOut = <String, int>{};
  void leave(String reason) => leftOut[reason] = (leftOut[reason] ?? 0) + 1;

  Future<List<String>> linesOf(String path) async => await storage.exists(path)
      ? const LineSplitter().convert(await storage.readText(path))
      : [];

  for (final text in const LineSplitter().convert(goldJsonl)) {
    if (text.trim().isEmpty) continue;
    final row = (jsonDecode(text) as Map).cast<String, Object?>();
    final note = row['note'] as String;
    final surface = row['surface'] as String;
    if (_isOnlyDigits(surface)) {
      leave('only a date or a number');
      continue;
    }
    EnrichMentions? extracted;
    if (index.notesByPath.containsKey(note)) {
      try {
        extracted = await _readMentions(storage, note);
      } on FormatException {
        // The mentions went with the note, or were read again since.
      }
    }
    final mention = extracted?.mentions
        .where((m) => m.surface == surface)
        .firstOrNull;
    if (extracted == null || mention == null) {
      leave('no longer in the vault');
      continue;
    }
    final others = _notItsOwn(feedback, note, surface).toList();
    final learned = others.length == feedback.length
        ? everything
        : EnrichMemory.build(index, others);
    final arms = [
      for (final memory in [baseline, learned])
        [
          ...?_resolve(
            extracted,
            mention,
            index,
            memory,
          )?.candidates.map((c) => c.note.id),
        ],
    ];
    if (arms[0].firstOrNull == arms[1].firstOrNull) {
      leave('same first suggestion with and without learning');
      continue;
    }
    final lines = await linesOf(note);
    final header = noteHeaderEnd(lines.join('\n'));
    if (header != null) {
      // The settings at the top of a note say nothing about a name in it.
      final end = '\n'.allMatches(lines.join('\n').substring(0, header)).length;
      lines.fillRange(0, end + 1, '');
    }
    final around = _surroundings(lines, mention.line, 3);
    if (!enrichKey(around['context'] ?? '').contains(enrichKey(surface))) {
      leave('the name is not in the text shown');
      continue;
    }
    // Both first suggestions are always among the buttons; the order is by
    // title, so it does not tell which one the ledger prefers.
    List<String> byTitle(Iterable<String> ids) =>
        ids.toSet().toList()
          ..sort((a, b) => byId[a]!.title.compareTo(byId[b]!.title));
    final top = byTitle([for (final arm in arms) ...arm.take(4)]);
    final candidates = [
      ...top,
      ...byTitle(arms.expand((arm) => arm).where((id) => !top.contains(id))),
    ];
    rows.add({
      'note': note,
      'surface': surface,
      'type': mention.type,
      'line': mention.line,
      ...around,
      'candidates': candidates,
      'choices': [
        for (final id in candidates)
          {
            'id': id,
            'title': byId[id]!.title,
            'kind': byId[id]!.kind,
            'path': byId[id]!.path,
            if (top.contains(id)) 'about': await _about(linesOf, byId[id]!),
          },
      ],
      'entity': null,
    });
  }
  return (rows: rows, leftOut: leftOut);
}

/// The first words a page says about itself, for telling two pages apart.
Future<String> _about(
  Future<List<String>> Function(String path) linesOf,
  NoteRef note,
) async {
  final words = <String>[];
  final source = (await linesOf(note.path)).join('\n');
  for (final line in source.substring(noteHeaderEnd(source) ?? 0).split('\n')) {
    final plain = _plain(line);
    if (!_hasWords(plain) || plain == note.title) continue;
    words.add(plain);
    if (words.join(' ').length > 140) break;
  }
  final text = words.join(' ');
  return text.length > 160 ? '${text.substring(0, 160)}…' : text;
}

/// A row's own feedback never teaches the arm that is asked about it.
Iterable<EnrichFeedback> _notItsOwn(
  Iterable<EnrichFeedback> feedback,
  String note,
  String surface,
) => feedback.where(
  (event) =>
      event.note != note || enrichKey(event.surface) != enrichKey(surface),
);

/// Each gold row is evaluated in isolation; its own feedback never trains it.
/// Links written back by accepted mentions are removed from the index first,
/// and [ledgerBefore] (an ISO date) keeps later feedback out of the held-out arm.
///
/// With an [ontology] the resolver sees domain classes and prefers candidates
/// of the mention's type; without one it is the unconstrained resolver. Two
/// runs give the with/without comparison.
///
/// Rows whose entity is still null are not labelled yet and are left out, so a
/// part of the set can be measured. The rows on which the two arms differ say
/// whether the ledger helps: [signTest] is the chance of a split this uneven
/// if it did nothing.
Future<String> evaluateLinks(
  VaultStorage storage,
  VaultIndex index,
  String goldJsonl, {
  Ontology? ontology,
  String? ledgerBefore,
  bool perSource = false,
}) async {
  final ledger = await loadEnrichLessons(storage);
  index = _withoutLedgerLinks(index, ledger);
  final feedback = _before(ledger, ledgerBefore);
  final unified = index;
  // Per-source (silo) arm: a row sees only notes and feedback of its own
  // origin; entity pages stay as targets in every silo.
  final silos = <NoteOrigin, VaultIndex>{};
  VaultIndex siloOf(NoteOrigin origin) => silos.putIfAbsent(
    origin,
    () => VaultIndex(
      notesByPath: {
        for (final MapEntry(key: path, value: note)
            in unified.notesByPath.entries)
          if (originOf(note) == origin ||
              const {'equipment', 'thing'}.contains(note.kind) ||
              entityNoteKinds.contains(note.kind))
            path: note,
      },
      backlinksByTarget: unified.backlinksByTarget,
    ),
  );
  final baselines = <VaultIndex, EnrichMemory>{};
  EnrichMemory baselineOf(VaultIndex index) => baselines.putIfAbsent(
    index,
    () =>
        EnrichMemory.build(index, const [], ontology)
          ..preferMentionType = ontology != null,
  );
  final baseline = baselineOf(unified);
  // Most rows have no feedback of their own to hold back: they share this one.
  final memories = <VaultIndex, (List<EnrichFeedback>, EnrichMemory)>{};
  (List<EnrichFeedback>, EnrichMemory) learnedFrom(VaultIndex index) =>
      memories.putIfAbsent(index, () {
        final events = [
          for (final event in feedback)
            if (!perSource || index.notesByPath.containsKey(event.note)) event,
        ];
        return (
          events,
          EnrichMemory.build(index, events, ontology)
            ..preferMentionType = ontology != null,
        );
      });
  final counts = [List<int>.filled(4, 0), List<int>.filled(4, 0)];
  var n = 0;
  var unlabelled = 0;
  var better = 0;
  var worse = 0;
  final baselineTop1 = [0, 0];
  var top1Rows = 0;
  var top1Hits = 0;
  for (final line in const LineSplitter().convert(goldJsonl)) {
    if (line.trim().isEmpty) continue;
    final row = jsonDecode(line);
    if (row is Map && row.containsKey('entity') && row['entity'] == null) {
      unlabelled++;
      continue;
    }
    if (row is! Map ||
        row['note'] is! String ||
        (row['note'] as String).isEmpty ||
        row['surface'] is! String ||
        (row['surface'] as String).isEmpty ||
        row['entity'] is! String ||
        (row['entity'] as String).isEmpty) {
      throw FormatException(
        'Gold line ${n + 1} requires note, surface and a filled entity',
      );
    }
    final note = row['note'] as String;
    final surface = row['surface'] as String;
    final entity = row['entity'] as String;
    if (entity != 'none' && !baseline.entities.containsKey(entity)) {
      throw FormatException('Unknown gold entity: $entity');
    }
    final extracted = await _readMentions(storage, note);
    if (extracted.note != note) {
      throw FormatException('Mentions note mismatch: $note');
    }
    final mention = extracted.mentions
        .where((m) => m.surface == surface)
        .firstOrNull;
    if (mention == null) {
      throw FormatException('Mention absent: $note / $surface');
    }
    final goldNote = unified.notesByPath[note];
    final index = perSource && goldNote != null
        ? siloOf(originOf(goldNote))
        : unified;
    final (events, everything) = learnedFrom(index);
    final others = _notItsOwn(events, note, surface).toList();
    final learned = others.length == events.length
        ? everything
        : (EnrichMemory.build(index, others, ontology)
            ..preferMentionType = ontology != null);
    final first = <bool>[];
    for (final (i, memory) in [baselineOf(index), learned].indexed) {
      final decision = _resolve(extracted, mention, index, memory);
      final hit = decision?.candidates.firstOrNull?.note.id == entity;
      first.add(hit);
      if (decision != null && decision.candidates.length >= 2) {
        if (i == 0) {
          baselineTop1[0]++;
          if (hit) baselineTop1[1]++;
        } else {
          top1Rows++;
          if (hit) top1Hits++;
        }
      }
      final bucket = switch (decision?.status) {
        EnrichStatus.linked => decision!.target?.id == entity ? 0 : 1,
        EnrichStatus.review => 2,
        // Non-page types can be suppressed by the resolver; still count them.
        EnrichStatus.propose || null => 3,
      };
      counts[i][bucket]++;
    }
    if (first[1] && !first[0]) better++;
    if (first[0] && !first[1]) worse++;
    n++;
  }
  if (n == 0 && unlabelled > 0) {
    throw FormatException('None of the $unlabelled gold rows has a label');
  }
  String ratio(int numerator, int denominator) =>
      denominator == 0 ? 'n/a' : (numerator / denominator).toStringAsFixed(4);
  return [
    '# Links gold evaluation',
    '',
    '| Memory | n | linked-correct | linked-wrong | review (abstained) | propose | precision | coverage | accuracy |',
    '| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |',
    for (final (i, c) in counts.indexed)
      '| ${perSource ? 'Per-source ${i == 0 ? 'empty' : 'held-out'}' : (i == 0 ? 'Empty' : 'Held-out')} ledger | $n | ${c[0]} | ${c[1]} | ${c[2]} | ${c[3]} | ${ratio(c[0], c[0] + c[1])} | ${ratio(c[0] + c[1], n)} | ${ratio(c[0], n)} |',
    '',
    'Top-1 on rows with 2+ candidates (held-out ledger): $top1Hits/$top1Rows',
    'Top-1 on rows with 2+ candidates (empty ledger): ${baselineTop1[1]}/${baselineTop1[0]}',
    'First suggestion right only with the ledger: $better; only without it: $worse '
        '(two-sided sign test p = ${signTest(better, worse).toStringAsFixed(4)})',
    if (unlabelled > 0) 'Rows without a label, left out: $unlabelled',
    '',
    'Precision = correct / (correct + wrong); coverage = (correct + wrong) / n; accuracy = linked-correct / n.',
    'Gold "none" is never a correct link; review and propose count as abstentions for accuracy.',
    '',
  ].join('\n');
}

/// The exact two-sided sign test: how likely a split at least as uneven as
/// [a] against [b] is when each side has the same chance.
double signTest(int a, int b) {
  final n = a + b;
  if (n == 0) return 1;
  var term = pow(0.5, n).toDouble();
  var tail = 0.0;
  for (var k = 0; k <= min(a, b); k++) {
    tail += term;
    term = term * (n - k) / (k + 1);
  }
  return min(1, 2 * tail);
}
