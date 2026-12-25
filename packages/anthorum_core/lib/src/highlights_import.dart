/// Highlights from e-readers: Kindle's `My Clippings.txt`, KOReader's JSON
/// export and Readwise's CSV become one page per book with the marked
/// passages (ID.44; comparison in docs/research/2026-12-24-highlights-import.md).
///
/// Importing the same file again adds only what is new. What was imported is
/// remembered in [highlightsSeenPath], beside the page, so a passage the reader
/// rewrote or deleted there stays that way.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'enrich.dart' show enrichKey;
import 'models.dart' show NoteRef;
import 'scanner.dart' show NoteMetadataDraft, replaceNoteHeader;
import 'table/csv_codec.dart' show CsvDocument;
import 'values.dart' show escapeProse;

/// The kind of a page that holds a book.
const bookKind = 'book';

/// A marked passage, a note on one, or a note on its own ([text] empty).
class BookHighlight {
  BookHighlight({
    required this.text,
    this.note = '',
    this.place = '',
    this.start,
    this.end,
    this.replaces = const [],
  });

  final String text;

  /// [text] on one line, to compare passages by.
  late final _line = _oneLine(text);

  /// What the reader wrote about it.
  String note;

  /// Where it stands, for people: `p. 12`, `loc. 170`.
  final String place;

  /// The same in numbers, to sort by and to find a note's passage.
  final int? start, end;

  /// Earlier versions of this passage: a Kindle adds a line for each change
  /// of a highlight and keeps the old one.
  final List<String> replaces;
}

class HighlightedBook {
  HighlightedBook(this.title, this.author);

  final String title, author;
  final List<BookHighlight> highlights = [];

  /// The page's note id, the same on every import.
  late final id = 'book-${_hash('${_titleKey(title)}|${enrichKey(author)}')}';
}

/// [enrichKey], or the title itself when it has no letter or digit ("!!!").
String _titleKey(String title) {
  final key = enrichKey(title);
  return key.isEmpty ? title : key;
}

/// What an export held. [cut] counts passages the store withheld because the
/// book's copying limit was reached.
typedef HighlightsFile = ({List<HighlightedBook> books, int cut});

/// Where the vault remembers what it imported for the book [id].
String highlightsSeenPath(String id) => '_system/highlights/$id.json';

Set<String> readHighlightsSeen(String json) {
  try {
    final decoded = jsonDecode(json);
    final seen = decoded is Map ? decoded['seen'] : null;
    return {if (seen is List) ...seen.whereType<String>()};
  } on FormatException {
    return {};
  }
}

String writeHighlightsSeen(Set<String> seen) =>
    '${jsonEncode({'schema': 1, 'seen': seen.toList()..sort()})}\n';

/// Reads an export; its content says which reader made it. Throws
/// [FormatException] for any other file.
HighlightsFile parseHighlights(String source) {
  final text = source.replaceAll('\ufeff', '').replaceAll('\r\n', '\n');
  final HighlightsFile file;
  if (text.trimLeft().startsWith('{')) {
    file = _koreader(text);
  } else if (RegExp(r'^={8,}[ \t]*$', multiLine: true).hasMatch(text)) {
    file = _kindle(text);
  } else {
    file = _csv(text);
  }
  for (final book in file.books) {
    // Sorted by place; the file's order decides between equal places, and
    // passages without one go last.
    const last = 1 << 52;
    final order = {for (final (i, h) in book.highlights.indexed) h: i};
    book.highlights.sort((a, b) {
      final by = (a.start ?? last).compareTo(b.start ?? last);
      return by != 0 ? by : order[a]!.compareTo(order[b]!);
    });
  }
  return (
    books: [
      for (final book in file.books)
        if (book.highlights.isNotEmpty) book,
    ],
    cut: file.cut,
  );
}

class _Books {
  final _byId = <String, HighlightedBook>{};
  Iterable<HighlightedBook> get all => _byId.values;

  HighlightedBook of(String title, String author) {
    final book = HighlightedBook(
      _oneLine(title).isEmpty ? 'Untitled book' : _oneLine(title),
      _oneLine(author),
    );
    return _byId.putIfAbsent(book.id, () => book);
  }
}

// Kindle.

// At most nine digits: a damaged file can hold a number no int takes.

// Kindle writes its own words in the device's language. A line in a language
// not listed here is taken for a highlight, which most lines are.
final _bookmarkWord = RegExp(
  r'bookmark|marcador|signet|lesezeichen|segnalibro|bladwijzer|закладка|ブックマーク|书签|書籤',
  caseSensitive: false,
);
final _noteWord = RegExp(
  r'\bnote\b|\bnota\b|\bnotiz\b|\bnotitie\b|заметка|メモ|笔记|筆記',
  caseSensitive: false,
);
final _pageWord = RegExp(
  r'(?:\bpage|\bpágina|\bpagina|\bseite|страниц\S*|第)\s*(\d{1,9})(?:-(\d{1,9}))?|(\d{1,9})(?:-(\d{1,9}))?\s*ページ',
  caseSensitive: false,
);
final _range = RegExp(r'(\d{1,9})(?:-(\d{1,9}))?');

HighlightsFile _kindle(String text) {
  final books = _Books();
  final notes = <(HighlightedBook, BookHighlight)>[];
  var cut = 0;
  for (final entry in text.split(RegExp(r'^={8,}[ \t]*$', multiLine: true))) {
    final lines = entry.trim().split('\n');
    if (lines.length < 3 || !lines[1].trimLeft().startsWith('-')) continue;
    final body = _paragraphs(lines.skip(2).join('\n'));
    final info = lines[1].trimLeft().substring(1).replaceAll('–', '-');
    // The last part is the date.
    final parts = info.split('|');
    final where = parts.length > 1
        ? parts.take(parts.length - 1).join('|')
        : info;
    if (body.isEmpty || _bookmarkWord.hasMatch(where)) continue;
    // "<You have reached the clipping limit for this item>"
    if (RegExp(r'^<[^<>]+>$').hasMatch(body)) {
      cut++;
      continue;
    }
    final (title, author) = _kindleTitle(lines[0]);
    final book = books.of(title, author);

    final page = _pageWord.firstMatch(where);
    final rest = page == null
        ? where
        : where.replaceRange(page.start, page.end, ' ');
    final location = _range.firstMatch(rest);
    final pageStart = page?.group(1) ?? page?.group(3);
    final (start, end) = location != null
        ? _span(location.group(1)!, location.group(2))
        : pageStart != null
        ? _span(pageStart, page!.group(2) ?? page.group(4))
        : (null, null);
    final place = [
      if (pageStart != null) 'p. ${int.parse(pageStart)}',
      if (location != null) 'loc. $start',
    ].join(', ');

    if (_noteWord.hasMatch(where)) {
      notes.add((
        book,
        BookHighlight(
          text: '',
          note: body,
          place: place,
          start: start,
          end: end,
        ),
      ));
    } else {
      _addPassage(book, body, place, start, end);
    }
  }
  for (final (book, note) in notes) {
    // A note stands at the end of the passage it is about. A changed note is
    // written again, so the last one counts.
    final at = note.end;
    final about = at == null
        ? null
        : book.highlights
              .where((h) => (h.start ?? at + 1) <= at && at <= (h.end ?? at))
              .lastOrNull;
    if (about == null) {
      book.highlights.add(note);
    } else {
      about.note = note.note;
    }
  }
  return (books: [...books.all], cut: cut);
}

/// Adds a passage, or puts it in place of the version it changes: one that
/// overlaps it and has the same first or last words. A word marked inside a
/// marked sentence is a passage of its own.
void _addPassage(
  HighlightedBook book,
  String text,
  String place,
  int? start,
  int? end,
) {
  final words = _oneLine(text);
  final old = book.highlights.indexWhere((h) {
    if (start != null && h.start != null) {
      if (start > h.end! || end! < h.start!) return false;
    }
    final other = h._line;
    final (long, short) = other.length > words.length
        ? (other, words)
        : (words, other);
    return long.startsWith(short) || long.endsWith(short);
  });
  final before = old < 0 ? null : book.highlights.removeAt(old);
  book.highlights.add(
    BookHighlight(
      text: text,
      place: place,
      start: start,
      end: end,
      replaces: [
        if (before != null)
          for (final text in {...before.replaces, before.text})
            if (_oneLine(text) != words) text,
      ],
    ),
  );
}

/// `170-72` is short for 170 to 172.
(int, int) _span(String from, String? to) {
  final start = int.parse(from);
  if (to == null) return (start, start);
  final end = int.parse(
    to.length < from.length
        ? '${from.substring(0, from.length - to.length)}$to'
        : to,
  );
  return (start, end < start ? start : end);
}

/// `Title (Series, 2) (Surname, Name;Surname, Name)`: the last bracket holds
/// the authors.
(String, String) _kindleTitle(String line) {
  final text = _oneLine(line);
  if (!text.endsWith(')')) return (text, '');
  var depth = 0;
  for (var i = text.length - 1; i > 0; i--) {
    if (text[i] == ')') depth++;
    if (text[i] == '(' && --depth == 0) {
      final authors = text.substring(i + 1, text.length - 1).split(';');
      return (
        text.substring(0, i).trim(),
        authors.map(_firstNameFirst).where((a) => a.isNotEmpty).join(', '),
      );
    }
  }
  return (text, '');
}

String _firstNameFirst(String name) {
  final parts = name.split(',').map((part) => part.trim()).toList();
  return parts.length == 2 && parts.every((part) => part.isNotEmpty)
      ? '${parts[1]} ${parts[0]}'
      : name.trim();
}

// KOReader.

HighlightsFile _koreader(String text) {
  final json = jsonDecode(text);
  final documents = json is Map ? json['documents'] ?? [json] : null;
  if (documents is! List ||
      !documents.any((doc) => doc is Map && doc['entries'] is List)) {
    throw const FormatException('Not a KOReader export');
  }
  final books = _Books();
  for (final doc in documents) {
    if (doc is! Map || doc['entries'] is! List) continue;
    final book = books.of(
      '${doc['title'] ?? ''}',
      '${doc['author'] ?? ''}'.trim().replaceAll(RegExp(r'\s*\n\s*'), ', '),
    );
    for (final entry in doc['entries'] as List) {
      if (entry is! Map) continue;
      final page = _oneLine('${entry['page'] ?? ''}');
      _add(
        book,
        text: '${entry['text'] ?? ''}',
        note: '${entry['note'] ?? ''}',
        place: [
          _oneLine('${entry['chapter'] ?? ''}'),
          if (page.isNotEmpty) 'p. $page',
        ].where((part) => part.isNotEmpty).join(', '),
        start: int.tryParse(page),
      );
    }
  }
  return (books: [...books.all], cut: 0);
}

// Readwise, and any table with a Highlight and a Title column.

HighlightsFile _csv(String text) {
  final table = CsvDocument.parse(text);
  final header = [for (final name in table.header) name.trim().toLowerCase()];
  int column(List<String> names) =>
      header.indexWhere((name) => names.contains(name));
  final passage = column(['highlight']);
  final title = column(['book title', 'title']);
  if (passage < 0 || title < 0) {
    throw const FormatException('Not a file with highlights');
  }
  final author = column(['book author', 'author']);
  final note = column(['note']);
  final location = column(['location']);
  final locationType = column(['location type']);
  final books = _Books();
  for (final row in table.rows) {
    String at(int column) => column < 0 ? '' : row[column].trim();
    if (at(passage).isEmpty && at(note).isEmpty) continue;
    // A location is a page, a Kindle location or, for articles, a mere order.
    final where = at(location);
    final prefix = switch (at(locationType).toLowerCase()) {
      'page' => 'p. ',
      'location' => 'loc. ',
      _ => null,
    };
    _add(
      books.of(at(title), at(author)),
      text: at(passage),
      note: at(note),
      place: where.isEmpty || prefix == null ? '' : '$prefix$where',
      start: int.tryParse(where),
    );
  }
  return (books: [...books.all], cut: 0);
}

void _add(
  HighlightedBook book, {
  required String text,
  required String note,
  required String place,
  required int? start,
}) {
  final passage = _paragraphs(text);
  final remark = _paragraphs(note);
  if (passage.isEmpty && remark.isEmpty) return;
  book.highlights.add(
    BookHighlight(
      text: passage,
      note: remark,
      place: place,
      start: start,
      end: start,
    ),
  );
}

// Pages.

/// The page [book] belongs to: the one an earlier import made, or a book page
/// with its title that the reader already has. A page of another author's book
/// or of a shared vault is not it.
NoteRef? bookPage(Iterable<NoteRef> notes, HighlightedBook book) {
  final title = _titleKey(book.title);
  NoteRef? named;
  for (final note in notes) {
    if (note.path.startsWith('ext/')) continue;
    if (note.id == book.id) return note;
    if (note.kind == bookKind &&
        _titleKey(note.title) == title &&
        _sameAuthor('${note.properties['author'] ?? ''}', book.author)) {
      named ??= note;
    }
  }
  return named;
}

/// Whether two spellings can be one author: every full word of one is in the
/// other ("J. Velmar", "Velmar, Jona"), or no author given. A given name or a
/// family name in common is not enough when both have more words than that.
bool _sameAuthor(String a, String b) {
  ({Set<String> words, Set<String> initials}) parts(String name) {
    final words = <String>{}, initials = <String>{};
    for (final part in name.split(RegExp(r'[^\p{L}\p{M}]+', unicode: true))) {
      final key = enrichKey(part);
      if (key.isNotEmpty) (key.length > 1 ? words : initials).add(key);
    }
    return (words: words, initials: initials);
  }

  final one = parts(a), other = parts(b);
  if (one.words.isEmpty || other.words.isEmpty) return true;
  final (short, long) = one.words.length <= other.words.length
      ? (one, other)
      : (other, one);
  if (!long.words.containsAll(short.words)) return false;
  // "T. Reel" is not Ona Reel.
  final rest = long.words.difference(short.words);
  return short.initials.isEmpty ||
      rest.isEmpty ||
      short.initials.any((i) => rest.any((word) => word.startsWith(i)));
}

/// The passages an import wrote. The same words elsewhere on the page are the
/// reader's own, and an import never touches them.
final _quote = RegExp(
  r'#quote\(block: true(?:, attribution: \[(?:[^\]\\]|\\[^])*\])?\)'
  r'(\[(?:[^\]\\]|\\[^])*\])',
);

/// Whether [block] stands in [page] up to the end of a line.
bool _hasBlock(String page, String block) =>
    RegExp('${RegExp.escape(block)}[ \\t\\r]*(?:\\n|\$)').hasMatch(page);

/// [source], the book's page (null: it has none yet), with the highlights that
/// are not in [seen]. [added] counts them; at 0 the page is returned unchanged.
({String source, Set<String> seen, int added}) addHighlights(
  String? source,
  HighlightedBook book,
  Set<String> seen,
) {
  var page =
      source ??
      replaceNoteHeader(
        '',
        NoteMetadataDraft(
          id: book.id,
          title: book.title,
          kind: bookKind,
          properties: {if (book.author.isNotEmpty) 'author': book.author},
        ),
      );
  // A page that is gone starts again with everything.
  final after = {if (source != null) ...seen};
  final blocks = <String>[];
  final quoted = {for (final m in _quote.allMatches(page)) m[1]!};
  (int, int)? passage(String body) {
    if (!quoted.contains(body)) return null;
    for (final m in _quote.allMatches(page)) {
      if (m[1] == body) return (m.end - body.length, m.end);
    }
    return null;
  }

  var added = 0;
  for (final h in book.highlights) {
    final textKey = _hash(_oneLine(h.text));
    final body = '[${escapeProse(h.text)}]';
    // Two passages can have the same remark, so it goes with its passage.
    final about = h.text.isEmpty ? h.place : _oneLine(h.text);
    final noteKey = _hash('note|$about|${_oneLine(h.note)}');
    // On the page although not remembered: the import was cut off in between.
    final hasText =
        h.text.isEmpty || after.contains(textKey) || quoted.contains(body);
    final hasNote =
        h.note.isEmpty ||
        after.contains(noteKey) ||
        _hasBlock(
          page,
          h.text.isEmpty
              ? _noteBlock(h.note, place: h.place)
              : '$body\n\n${_noteBlock(h.note)}',
        );
    after.addAll([
      if (h.text.isNotEmpty) textKey,
      if (h.note.isNotEmpty) noteKey,
      for (final old in h.replaces) _hash(_oneLine(old)),
    ]);
    if (hasText && hasNote) continue;
    added++;

    var stands = h.text.isNotEmpty && hasText;
    if (!hasText) {
      for (final old in h.replaces) {
        final oldBody = '[${escapeProse(old)}]';
        final at = passage(oldBody);
        if (at == null) continue;
        page = page.replaceRange(at.$1, at.$2, body);
        quoted.add(body);
        stands = true;
        break;
      }
    }
    if (stands) {
      if (hasNote) continue;
      final at = passage(body);
      if (at != null) {
        // The reader may have written on after the passage, on its line.
        final line = page.indexOf(RegExp(r'\r?\n'), at.$2);
        final end = line < 0 ? page.length : line;
        page = page.replaceRange(end, end, '\n\n${_noteBlock(h.note)}');
        continue;
      }
    }
    blocks.addAll([
      if (!hasText)
        '#quote(block: true'
            '${h.place.isEmpty ? '' : ', attribution: [${escapeProse(h.place)}]'}'
            ')$body',
      if (!hasNote) _noteBlock(h.note, place: hasText ? h.place : ''),
    ]);
  }
  if (blocks.isNotEmpty) page = _append(page, blocks.join('\n\n'));
  return (
    source: added == 0 ? source ?? page : page,
    seen: after,
    added: added,
  );
}

String _noteBlock(String note, {String place = ''}) =>
    '*Note${place.isEmpty ? '' : ' (${escapeProse(place)})'}:* ${escapeProse(note)}';

/// Puts [text] at the end of the page's Highlights section.
String _append(String page, String text) {
  final heading = RegExp(
    r'^== Highlights[ \t\r]*$',
    multiLine: true,
  ).firstMatch(page);
  if (heading == null) {
    return '${page.trimRight()}\n\n== Highlights\n\n$text\n';
  }
  // The generated Related block starts with its marker, not its heading.
  final next = RegExp(
    r'^(?:={1,2} |// \w+:auto-related)',
    multiLine: true,
  ).allMatches(page, heading.end).firstOrNull;
  final end = next?.start ?? page.length;
  final rest = page.substring(end);
  return '${page.substring(0, end).trimRight()}\n\n$text\n'
      '${rest.isEmpty ? '' : '\n$rest'}';
}

String _oneLine(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// [text] with one space between words and one empty line between paragraphs.
String _paragraphs(String text) => text
    .split('\n')
    .map(_oneLine)
    .where((line) => line.isNotEmpty)
    .join('\n\n');

String _hash(String text) =>
    sha256.convert(utf8.encode(text)).toString().substring(0, 12);
