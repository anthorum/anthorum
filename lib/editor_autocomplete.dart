/// Pure trigger-detection logic for the rich editor's inline "@"/"#"/"/"/"[["
/// autocomplete. Kept Flutter-widget-free so it can be unit tested without
/// pumping a widget tree.
library;

import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/scanner.dart' show PagePart;
import 'package:anthorum_core/anthorum_core.dart'
    show NameQuery, PageNames, firstPageField, parsePropertyLine, picturesField;
import 'package:anthorum_core/table.dart' show looksSecretKey;
import 'package:anthorum_core/values.dart' show foldAccents;

enum AutocompleteTriggerKind { mention, command, wikiLink, tag, detail }

/// What a wiki-link/mention candidate resolves to, so selection can emit the
/// right Typst — `#tylog.ref-note(...)` for a note, `#tylog.tag(...)` for a tag.
enum MentionKind { note, concept }

class AutocompleteTrigger {
  const AutocompleteTrigger({
    required this.kind,
    required this.query,
    required this.start,
  });

  /// Which popup this trigger should open.
  final AutocompleteTriggerKind kind;

  /// The text typed after the trigger character (e.g. "Fer" for "@Fer").
  final String query;

  /// Index of the trigger character (`@` or `/`) itself within the source
  /// text — the range `[start, caret)` is what gets replaced on selection.
  final int start;

  @override
  bool operator ==(Object other) =>
      other is AutocompleteTrigger &&
      kind == other.kind &&
      query == other.query &&
      start == other.start;

  @override
  int get hashCode => Object.hash(kind, query, start);

  @override
  String toString() =>
      'AutocompleteTrigger(kind: $kind, query: $query, start: $start)';
}

/// A minimal, Flutter-independent description of a mention candidate —
/// the rich editor only needs an id and a display title to build the
/// `#tylog.ref-note(...)` snippet via [applyMagicEdit].
class MentionSuggestion {
  const MentionSuggestion({
    required this.id,
    required this.title,
    this.kind = MentionKind.note,
    this.noteKind,
    this.subtitle,
    this.create = false,
    this.heading,
    this.label,
  });

  /// The section ([heading]) or marked passage ([label]) of the note that
  /// a `[[Page#part` row links to.
  final String? heading;
  final String? label;

  /// Row identity: the note id, plus the part it links to.
  String get key => heading != null
      ? '$id#$heading'
      : label != null
      ? '$id^$label'
      : id;

  /// For a note, its note id; for a concept, the tag key (what goes inside
  /// `#tylog.tag(...)`).
  final String id;
  final String title;

  /// What selecting this row *emits* — a note reference or a tag. Not the
  /// note's own kind; see [noteKind].
  final MentionKind kind;

  /// The referenced note's `kind` (`project`, `person`, `article`, …), for the
  /// row icon and, for a create row, the kind of page to create.
  final String? noteKind;

  /// One line under the title telling two same-titled notes apart — an
  /// article's source host, else its path. Falls back to [id] when null,
  /// which is all a concept has.
  final String? subtitle;

  /// This row creates the page instead of linking an existing one, the way
  /// Logseq materialises `[[X]]` on the spot.
  final bool create;

  @override
  bool operator ==(Object other) =>
      other is MentionSuggestion &&
      id == other.id &&
      title == other.title &&
      kind == other.kind &&
      noteKind == other.noteKind &&
      subtitle == other.subtitle &&
      create == other.create &&
      heading == other.heading &&
      label == other.label;

  @override
  int get hashCode =>
      Object.hash(id, title, kind, noteKind, subtitle, create, heading, label);
}

/// `Page#part` in a `[[` query, Obsidian's spelling of a section link: the
/// page text and the part filter; null without a page before the `#`.
({String page, String part})? wikiLinkPart(String query) {
  final hash = query.indexOf('#');
  if (hash <= 0) return null;
  return (
    page: query.substring(0, hash).trim(),
    part: query.substring(hash + 1).trim(),
  );
}

/// Rows for the sections and marked passages of [note] whose heading or
/// quote contains [part] (accents and case folded), in page order.
List<MentionSuggestion> partSuggestions(
  NoteRef note,
  List<PagePart> parts,
  String part,
) {
  final q = foldAccents(part);
  final rows = <MentionSuggestion>[];
  for (final p in parts) {
    final passage = p.passage;
    final text = passage?.quote ?? p.heading!;
    if (!foldAccents(text).contains(q)) continue;
    rows.add(
      MentionSuggestion(
        id: note.id,
        title: passage == null
            ? '${note.title} › ${p.heading}'
            : '${note.title}, p. ${passage.page}',
        noteKind: note.kind,
        subtitle: passage?.quote ?? note.path,
        heading: p.heading,
        label: passage?.id,
      ),
    );
  }
  return rows;
}

/// Notes matching the page portion of `[[Page#part`: exact title or alias
/// first, then up to five title prefixes ordered by shortest title.
List<NoteRef> pagesForPart(Iterable<NoteRef> notes, String page) {
  final folded = foldAccents(page.trim());
  final all = notes.toList();
  final exact = all.where(
    (note) =>
        foldAccents(note.title) == folded ||
        note.aliases.any((alias) => foldAccents(alias) == folded),
  );
  if (exact.isNotEmpty) return exact.toList();
  final prefixes =
      all.where((note) => foldAccents(note.title).startsWith(folded)).toList()
        ..sort((a, b) => a.title.length.compareTo(b.title.length));
  return prefixes.take(5).toList();
}

/// The tags of [notes] that contain [query], the most used first; with an
/// empty query the most used of all.
List<MentionSuggestion> tagSuggestions(Iterable<NoteRef> notes, String query) {
  final q = foldAccents(query.trim());
  final uses = <String, int>{};
  for (final note in notes) {
    for (final tag in note.tags) {
      uses[tag] = (uses[tag] ?? 0) + 1;
    }
  }
  final tags = uses.keys.where((tag) => foldAccents(tag).contains(q)).toList()
    ..sort((a, b) {
      final byUse = uses[b]!.compareTo(uses[a]!);
      return byUse != 0 ? byUse : a.compareTo(b);
    });
  return [
    for (final tag in tags.take(8))
      MentionSuggestion(id: tag, title: tag, kind: MentionKind.concept),
  ];
}

/// Fold note fields once per index snapshot, then score each match once.
class MentionQueryCache {
  VaultIndex? _index;
  int _revision = -1;
  List<PageNames> _fields = [];

  /// Yield during folding and matching so typing can cancel a large-vault scan.
  Future<List<NoteRef>> queryAsync(
    VaultIndex? index,
    String query,
    Map<String, int> recencyByPath, {
    Set<String> excludedIds = const {},
    int revision = 0,
    required bool Function() isCancelled,
  }) async {
    final wanted = NameQuery(query, recency: recencyByPath);
    if (wanted.isEmpty || isCancelled()) return [];
    var fields = _fields;
    if (!identical(index, _index) || revision != _revision) {
      fields = [];
      var count = 0;
      for (final note in index?.notes.toList() ?? const <NoteRef>[]) {
        if (count++ % 128 == 0) {
          await Future<void>.delayed(Duration.zero);
          if (isCancelled()) return [];
        }
        fields.add(PageNames(note));
      }
      if (isCancelled()) return [];
      _index = index;
      _revision = revision;
      _fields = fields;
    }
    // Keep only the eight best candidates; no large synchronous sort.
    final best = <({int score, NoteRef note})>[];
    var count = 0;
    for (final field in fields) {
      if (count++ % 128 == 0) {
        await Future<void>.delayed(Duration.zero);
        if (isCancelled()) return [];
      }
      if (excludedIds.contains(field.note.id)) continue;
      final score = wanted.score(field);
      if (score == 0) continue;
      best
        ..add((score: score, note: field.note))
        ..sort(NameQuery.compare);
      if (best.length > 8) best.removeLast();
    }
    return isCancelled() ? [] : best.map((match) => match.note).toList();
  }
}

/// The line under a mention row. A raw note id (`md-3b7a2305beedce32`) tells
/// the user nothing, and two scraped copies of the same page are otherwise
/// indistinguishable — so prefer the article's source host, then its path.
String mentionSubtitle(NoteRef note) {
  final url = note.properties['url'];
  if (url is String) {
    final host = Uri.tryParse(url)?.host;
    if (host != null && host.isNotEmpty) return '${note.kind} · $host';
  }
  if (note.kind == 'screenshot' && note.date != null) {
    return 'screenshot · ${note.date}';
  }
  return '${note.kind} · ${note.path}';
}

/// Scans backward from [caret] in [text] to see whether the caret is
/// currently positioned right after a `@word`, `#word`, or `/word` trigger.
///
/// Returns null when there is no active trigger:
/// - the trigger character must be at the very start of [text] or preceded
///   by whitespace/newline (or `(`/`[` for tags), so "a@b" or "x/y" never
///   trigger;
/// - any whitespace between the trigger character and the caret cancels
///   the trigger;
/// - the caret must sit at the end of the query word — if there are more
///   word characters immediately after the caret, the trigger is cancelled.
AutocompleteTrigger? detectTrigger(String text, int caret) {
  if (caret < 0 || caret > text.length) return null;
  final wiki = _detectWikiLink(text, caret);
  if (wiki != null) return wiki;
  final detail = _detectDetail(text, caret);
  if (detail != null) return detail;
  if (caret < text.length && _isWordChar(text.codeUnitAt(caret))) {
    // Caret sits inside a word, not at its end.
    return null;
  }
  var index = caret - 1;
  while (index >= 0 && _isWordChar(text.codeUnitAt(index))) {
    index--;
  }
  if (index < 0) return null;
  final triggerChar = text[index];
  if (triggerChar != '@' && triggerChar != '/' && triggerChar != '#') {
    return null;
  }
  final precedingIndex = index - 1;
  final precedingCode = precedingIndex < 0
      ? -1
      : text.codeUnitAt(precedingIndex);
  final precededByBoundary =
      precedingIndex < 0 ||
      _isWhitespace(precedingCode) ||
      (triggerChar == '#' && (precedingCode == 0x28 || precedingCode == 0x5b));
  if (!precededByBoundary) return null;
  return AutocompleteTrigger(
    kind: switch (triggerChar) {
      '@' => AutocompleteTriggerKind.mention,
      '#' => AutocompleteTriggerKind.tag,
      _ => AutocompleteTriggerKind.command,
    },
    query: text.substring(index + 1, caret),
    start: index,
  );
}

/// `word::` at the start of a line: the name of a detail being typed. The
/// range `[start, caret)` is the word and its `::`.
AutocompleteTrigger? _detectDetail(String text, int caret) {
  if (caret < 3 || !text.startsWith('::', caret - 2)) return null;
  final line = text.lastIndexOf('\n', caret - 1) + 1;
  final match = _detailWord.firstMatch(text.substring(line, caret));
  if (match == null) return null;
  return AutocompleteTrigger(
    kind: AutocompleteTriggerKind.detail,
    query: match[1]!,
    start: caret - 2 - match[1]!.length,
  );
}

final _detailWord = RegExp(
  r'^(?:[-*•]\s+)?(\p{L}[\p{L}\p{N}_-]*)::$',
  unicode: true,
);

/// The detail names of [notes] that start with [word], most used first.
List<String> detailNames(Iterable<NoteRef> notes, String word) {
  final wanted = word.toLowerCase().replaceAll('-', '_');
  final used = <String, int>{};
  for (final note in notes) {
    for (final key in note.properties.keys) {
      if (key.startsWith(wanted)) used[key] = (used[key] ?? 0) + 1;
    }
  }
  // Only names a typed line reads back, and none the app keeps for itself.
  used.removeWhere(
    (key, _) =>
        key == 'part_of' ||
        key == firstPageField ||
        key == picturesField ||
        looksSecretKey(key) ||
        parsePropertyLine('$key:: x')?.key != key,
  );
  return used.keys.toList()..sort((a, b) {
    final most = used[b]!.compareTo(used[a]!);
    return most != 0 ? most : a.compareTo(b);
  });
}

/// Whether [word], typed before `::`, is a whole detail name: one of [names],
/// or one that a page has without using it as a detail.
bool isDetailName(String word, List<String> names) {
  final name = word.toLowerCase().replaceAll('-', '_');
  return names.contains(name) ||
      const {
        'alias',
        'aliases',
        'date',
        'id',
        'journal_day',
        'kind',
        'part_of',
        'source',
        'tags',
        'title',
      }.contains(name);
}

/// Detects an open `[[` wiki-link the caret sits inside, e.g. `[[Home Ass`.
/// Unlike `@`/`/`, the query may contain spaces and Unicode (`[[игровые движки`),
/// so it is delimited structurally, not by a word-char class.
///
/// Returns null unless, scanning back from [caret] on the current line, an
/// unclosed `[[` is found first: a newline, a `]` (the link is closing/closed),
/// or a stray `[` inside the query cancels it. The replaced range is
/// `[start, caret)` where start is the `[[`.
AutocompleteTrigger? _detectWikiLink(String text, int caret) {
  for (var i = caret - 1; i >= 1; i--) {
    final code = text.codeUnitAt(i);
    if (code == 0x0a || code == 0x0d || code == 0x5d) return null; // \n \r ]
    if (code == 0x5b && text.codeUnitAt(i - 1) == 0x5b) {
      final query = text.substring(i + 1, caret);
      if (query.contains('[')) return null;
      return AutocompleteTrigger(
        kind: AutocompleteTriggerKind.wikiLink,
        query: query,
        start: i - 1,
      );
    }
  }
  return null;
}

/// Any Unicode letter or digit, plus `_`/`-`. The old ASCII-only class made
/// `@Илья` undetectable while `[[Илья` worked — two triggers for the same
/// job with different alphabets.
bool _isWordChar(int code) {
  if (code == 0x5f || code == 0x2d) return true; // _ -
  return _wordChar.hasMatch(String.fromCharCode(code));
}

final _wordChar = RegExp(r'[\p{L}\p{N}]', unicode: true);

bool _isWhitespace(int code) =>
    code == 0x20 || code == 0x09 || code == 0x0a || code == 0x0d;

/// Keep surviving results in place as the query narrows; creating comes last.
List<MentionSuggestion> orderMentionSuggestions(
  List<MentionSuggestion> items, {
  List<MentionSuggestion> previous = const [],
}) {
  final remaining = {
    for (final item in items.where((item) => !item.create)) item.key: item,
  };
  return [
    for (final item in previous)
      if (remaining.remove(item.key) case final MentionSuggestion survivor)
        survivor,
    ...remaining.values,
    ...items.where((item) => item.create),
  ];
}

const taskCommands = [
  'todo',
  'task',
  'doing',
  'done',
  'cancel',
  'a',
  'b',
  'c',
  'urgent',
  'due',
  'scheduled',
  'deadline',
  'repeat',
];
