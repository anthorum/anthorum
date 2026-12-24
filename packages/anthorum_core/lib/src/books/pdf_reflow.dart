/// Turns the letters of a PDF, which only say where they stand, back into
/// headings, paragraphs, lists and footnotes (ID.48). What can't be read as
/// text, tables and drawings, is left to the app as a [PdfRegion] to take a
/// picture of.
///
/// No PDF engine here: the app hands over each letter with its box. The rules
/// and what others do: docs/research/2026-12-24-book-import.md.
library;

import 'dart:math';

import 'book_source.dart';

/// A box on a page in points, from the page's lower left corner.
typedef PdfBox = ({double left, double top, double right, double bottom});

typedef PdfPageLetters = ({
  double width,
  double height,

  /// One UTF-16 unit for each of [boxes]; spaces and line ends included.
  String text,
  List<PdfBox> boxes,
});

/// An entry of the PDF's outline; [page] counts from 0.
typedef PdfOutlineEntry = ({String title, int page, int depth});

/// A part of a page to keep as a picture named [key], if it isn't blank.
typedef PdfRegion = ({String key, int page, PdfBox box});

class PdfReflow {
  const PdfReflow(this.docs, this.toc, this.regions);

  final List<BookDoc> docs;
  final List<BookTocEntry> toc;
  final List<PdfRegion> regions;
}

/// Reads [pages]. Throws [BookProblem] when they hold no text, as scans do.
PdfReflow reflowPdf(
  List<PdfPageLetters> pages, {
  List<PdfOutlineEntry> outline = const [],
}) => _Reflow(pages, outline).run();

/// Letters that stand together on one line.
class _Piece {
  final text = StringBuffer();

  /// The size of its letters and the line they stand on: what most of them
  /// say, so that a slash or a bracket doesn't count.
  double size = 0, base = 0;
  double left = double.infinity, right = 0;
  double top = 0, bottom = double.infinity;

  final _sizes = <double>[], _bases = <double>[];

  void add(String letter, PdfBox box, {bool raised = false}) {
    text.write(letter);
    left = min(left, box.left);
    right = max(right, box.right);
    if (raised) return;
    top = max(top, box.top);
    bottom = min(bottom, box.bottom);
    final share = _share(letter);
    if (share != null && box.top > box.bottom) {
      _sizes.add((box.top - box.bottom) / share);
      if (!_deep.contains(letter)) _bases.add(box.bottom);
      // The first letters settle it; later ones only refine.
      if (_sizes.length < 12) settle(size);
    }
    if (size == 0) {
      size = 10;
      base = box.bottom;
    }
  }

  /// [other] is a size to take when no letter of this piece tells one.
  void settle(double other) {
    double? middle(List<double> values) =>
        values.isEmpty ? null : ([...values]..sort())[values.length ~/ 2];
    size = middle(_sizes) ?? (other > 0 ? other : 10);
    base = middle(_bases) ?? bottom + (_sizes.isEmpty ? 0 : size * 0.21);
  }
}

const _deep = 'gjpqyçşруфцщдQJ';

/// How much of the font size a letter's box is high; null for signs, and for
/// letters that differ much between fonts.
double? _share(String letter) {
  if ('acemnorsuvwxzgpqyасеоргкмнптвилшэюязьъыжхчу'.contains(letter)) {
    return 'gpqyру'.contains(letter) ? 0.67 : 0.46;
  }
  return RegExp(r'[A-ZА-Я0-9bdhkl]').hasMatch(letter) && letter != 'J'
      ? 0.68
      : null;
}

class _Line {
  _Line(this.pieces) {
    left = pieces.map((p) => p.left).reduce(min);
    right = pieces.map((p) => p.right).reduce(max);
    top = pieces.map((p) => p.top).reduce(max);
    bottom = pieces.map((p) => p.bottom).reduce(min);
    final widest = pieces.reduce(
      (a, b) => a.text.length >= b.text.length ? a : b,
    );
    size = widest.size;
    base = widest.base;
    text = pieces.map((p) => '${p.text}'.trim()).join(' ').trim();
  }

  final List<_Piece> pieces;
  late final double left, right, top, bottom, size, base;

  /// Raised numbers are wrapped in [_up] and [_down].
  late final String text;

  String get plain => text.replaceAll(RegExp('[$_up$_down]'), '');

  /// Whether wide gaps part it, as the cells of a table.
  bool get gapped => pieces.length > 1;
}

/// The lines of one column, or of the part of a page above or below columns.
class _Column {
  _Column(this.page, this.lines) {
    final lefts = [for (final line in lines) line.left]..sort();
    final rights = [for (final line in lines) line.right]..sort();
    left = lefts[lefts.length ~/ 10];
    right = rights[(rights.length * 9) ~/ 10];
  }

  final int page;
  final List<_Line> lines;
  late final double left, right;
}

const _up = '\uE010', _down = '\uE011';

/// How PDFium writes the hyphen of a word cut at a line end.
final _softHyphen = RegExp('[\u0002\u00AD\uFFFE]');

final _bullet = RegExp(r'^[•●○◦▪■‣∙·–—*-]\s+(?=\S)');
final _numbered = RegExp(r'^(?:\(?\d{1,3}[.)]|\(?[a-z][.)])\s+\S');
final _dots = RegExp(r'(?:\.\s?){4,}\s*[\divxlc]+$');
final _pageNumber = RegExp(
  r'^\W*(?:page\s+)?(?:\d{1,4}|[ivxlc]+)(?:\s*(?:/|of|de)\s*\d+)?\W*$',
  caseSensitive: false,
);

class _Reflow {
  _Reflow(this.pages, this.outline);

  final List<PdfPageLetters> pages;
  final List<PdfOutlineEntry> outline;

  final _regions = <PdfRegion>[];
  final _dropped = <int, Set<_Line>>{};
  final _toc = <BookTocEntry>[];

  /// The size of plain text and the distance from line to line.
  late double _body, _pitch;
  final _words = <String>{};

  PdfReflow run() {
    final found = [
      for (final (at, page) in pages.indexed) _columns(at, _pieces(page)),
    ];
    _dropRunningLines(found);
    final all = [
      for (final page in found)
        for (final column in page) ...column.lines,
    ];
    final letters = all.fold(0, (sum, line) => sum + line.text.length);
    if (letters < 25 * pages.length) {
      throw const BookProblem(
        'The pages of this PDF are pictures, so there is no text to convert',
      );
    }
    _measure(found, all);
    final docs = <BookDoc>[];
    for (final (at, page) in found.indexed) {
      final name = 'page-${at + 1}';
      docs.add((name: name, body: BookNode('body', children: _page(at, page))));
    }
    _joinAcrossPages(docs);
    return PdfReflow(docs, _toc, _regions);
  }

  // Letters to lines.

  static List<_Piece> _pieces(PdfPageLetters page) {
    final out = <_Piece>[];
    _Piece? now;
    var gap = false, raised = false, last = '';
    void lower() {
      if (raised) now?.text.write(_down);
      raised = false;
    }

    final length = min(page.text.length, page.boxes.length);
    for (var i = 0; i < length; i++) {
      final letter = page.text[i], box = page.boxes[i];
      if (letter.trim().isEmpty) {
        gap = true;
        continue;
      }
      if (_softHyphen.hasMatch(letter)) {
        now?.text.write('\u00AD');
        continue;
      }
      final height = box.top - box.bottom;
      // Text set sideways, and marks outside the page.
      if (box.right <= 0 || box.left >= page.width || box.top <= 0) continue;
      final share = _share(letter);
      final piece = now;
      if (piece != null) {
        final middle = (box.top + box.bottom) / 2;
        final near =
            middle > piece.base - piece.size * 0.35 &&
            middle < piece.base + piece.size * 1.05;
        final step = box.left - piece.right;
        if (near && step > -piece.size * 0.8 && step < piece.size * 1.1) {
          final up =
              share != null &&
              height / share < piece.size * 0.82 &&
              box.bottom > piece.base + piece.size * 0.15;
          if (up != raised) {
            if (up) {
              piece.text.write(_up);
              raised = true;
            } else {
              lower();
            }
          }
          // Books that place each word leave spaces out of the text; those
          // that place each letter put some in that nobody sees.
          final letters = _word.hasMatch(letter) && _word.hasMatch(last);
          if (!up &&
              (step > piece.size * (letters ? 0.3 : 0.5) ||
                  gap && step > piece.size * 0.15)) {
            piece.text.write(' ');
          }
          piece.add(letter, box, raised: up);
          gap = false;
          last = letter;
          continue;
        }
      }
      lower();
      now = _Piece()..add(letter, box);
      out.add(now);
      gap = false;
      last = letter;
    }
    lower();
    for (final piece in out) {
      piece.settle(0);
    }
    return out;
  }

  static final _word = RegExp(r'\p{L}', unicode: true);

  /// The page's lines in reading order: around and down two columns, if it
  /// has them.
  List<_Column> _columns(int at, List<_Piece> pieces) {
    pieces = [
      for (final piece in pieces)
        if ('${piece.text}'.trim().isNotEmpty) piece,
    ];
    if (pieces.isEmpty) return [];
    pieces.sort((a, b) => b.base.compareTo(a.base));
    final gutter = _gutter(pages[at].width, pieces);
    if (gutter == null) return [_Column(at, _lines(pieces))];
    final out = <_Column>[];
    var left = <_Piece>[], right = <_Piece>[], wide = <_Piece>[];
    void close(List<_Piece> side) {
      if (side.isNotEmpty) out.add(_Column(at, _lines(side)));
    }

    for (final piece in pieces) {
      if (piece.left < gutter - 2 && piece.right > gutter + 2) {
        close(left);
        close(right);
        left = [];
        right = [];
        wide.add(piece);
        continue;
      }
      close(wide);
      wide = [];
      (piece.right <= gutter + 2 ? left : right).add(piece);
    }
    close(wide);
    close(left);
    close(right);
    return out;
  }

  static double? _gutter(double width, List<_Piece> pieces) {
    if (pieces.length < 16) return null;
    double? best;
    var least = pieces.length;
    for (var x = width * 0.35; x < width * 0.65; x += 2) {
      var crossing = 0, before = 0, after = 0;
      var beforeWide = 0.0, afterWide = 0.0;
      for (final piece in pieces) {
        if (piece.right <= x) {
          before++;
          beforeWide += piece.right - piece.left;
        } else if (piece.left >= x) {
          after++;
          afterWide += piece.right - piece.left;
        } else {
          crossing++;
        }
      }
      // Both sides hold lines of text, not the short cells of a table.
      if (before < 8 ||
          after < 8 ||
          crossing > pieces.length * 0.2 ||
          beforeWide / before < width * 0.2 ||
          afterWide / after < width * 0.2) {
        continue;
      }
      if (crossing < least) {
        least = crossing;
        best = x;
      }
    }
    return best;
  }

  static List<_Line> _lines(List<_Piece> pieces) {
    final out = <_Line>[];
    var row = <_Piece>[];
    void close() {
      if (row.isEmpty) return;
      row.sort((a, b) => a.left.compareTo(b.left));
      out.add(_Line(_merge(row)));
      row = [];
    }

    for (final piece in pieces) {
      if (row.isNotEmpty &&
          row.first.base - piece.base >
              min(row.first.size, piece.size) * 0.45) {
        close();
      }
      row.add(piece);
    }
    close();
    return out;
  }

  /// Pieces of a line that only a word's space parts are one.
  static List<_Piece> _merge(List<_Piece> row) {
    final out = [row.first];
    for (final piece in row.skip(1)) {
      final last = out.last;
      if (piece.left - last.right > max(last.size, piece.size) * 1.1) {
        out.add(piece);
        continue;
      }
      last
        ..text.write(' ${piece.text}')
        ..right = max(last.right, piece.right)
        ..top = max(last.top, piece.top)
        ..bottom = min(last.bottom, piece.bottom);
    }
    return out;
  }

  // What repeats on every page.

  static String _pattern(String text) =>
      text.replaceAll(RegExp(r'\d+|\b[ivxlc]+\b'), '#').toLowerCase();

  void _dropRunningLines(List<List<_Column>> found) {
    final seen = <String, int>{}, heights = <int, int>{};
    Iterable<_Line> edges(int page) {
      final lines = [for (final column in found[page]) ...column.lines]
        ..sort((a, b) => b.base.compareTo(a.base));
      return {...lines.take(2), ...lines.skip(max(0, lines.length - 2))};
    }

    bool outer(int page, _Line line) =>
        line.base > pages[page].height * 0.88 ||
        line.base < pages[page].height * 0.12;
    for (var page = 0; page < found.length; page++) {
      for (final line in edges(page)) {
        if (!outer(page, line)) continue;
        final key = _pattern(line.plain);
        seen[key] = (seen[key] ?? 0) + 1;
        final height = line.base.round();
        heights[height] = (heights[height] ?? 0) + 1;
      }
    }
    final often = max(3, pages.length ~/ 12);
    for (var page = 0; page < found.length; page++) {
      final lines = [for (final column in found[page]) ...column.lines]
        ..sort((a, b) => b.base.compareTo(a.base));
      final drop = <_Line>{
        for (final line in edges(page))
          if (outer(page, line) &&
              (_pageNumber.hasMatch(line.plain) ||
                  seen[_pattern(line.plain)]! >= often ||
                  _apart(line, lines) &&
                      _near(heights, line.base.round()) >
                          max(3, pages.length * 0.4)))
            line,
      };
      if (drop.isEmpty) continue;
      _dropped[page] = drop;
      found[page] = [
        for (final column in found[page])
          if (column.lines.any((line) => !drop.contains(line)))
            _Column(page, [
              for (final line in column.lines)
                if (!drop.contains(line)) line,
            ]),
      ];
    }
  }

  static int _near(Map<int, int> heights, int at) =>
      (heights[at - 1] ?? 0) + (heights[at] ?? 0) + (heights[at + 1] ?? 0);

  /// Whether more than a line's space is between [line] and the others.
  static bool _apart(_Line line, List<_Line> lines) => lines.every((other) {
    if (identical(other, line)) return true;
    final step = (other.base - line.base).abs();
    return step < 2 || step > line.size * 1.7;
  });

  void _measure(List<List<_Column>> found, List<_Line> all) {
    final sizes = <int, int>{}, steps = <double>[];
    for (final line in all) {
      final size = (line.size * 2).round();
      sizes[size] = (sizes[size] ?? 0) + line.text.length;
      for (final word in line.plain.split(' ')) {
        _words.add(_bare(word));
      }
    }
    // Sizes are measured from letters, so neighbours count as one.
    var best = 20, most = 0;
    for (final size in sizes.keys) {
      final sum = [
        for (var i = size - 1; i <= size + 1; i++) sizes[i] ?? 0,
      ].reduce((a, b) => a + b);
      if (sum > most || sum == most && size < best) {
        most = sum;
        best = size;
      }
    }
    _body = best / 2;
    for (final page in found) {
      for (final column in page) {
        for (var i = 1; i < column.lines.length; i++) {
          final step = column.lines[i - 1].base - column.lines[i].base;
          if (step > _body * 0.8 && step < _body * 3) steps.add(step);
        }
      }
    }
    steps.sort();
    _pitch = steps.isEmpty ? _body * 1.2 : steps[steps.length ~/ 2];
  }

  static String _bare(String word) => word.toLowerCase().replaceAll(
    RegExp(r'^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$', unicode: true),
    '',
  );

  // Lines to blocks.

  static String _fold(String text) => text.toLowerCase().replaceAll(
    RegExp(r'[^\p{L}\p{N}]+', unicode: true),
    '',
  );

  List<BookNode> _page(int page, List<_Column> columns) {
    final out = <BookNode>[];
    if (columns.isEmpty) {
      final (:width, :height, text: _, boxes: _) = pages[page];
      final key = 'page-${page + 1}-${_regions.length + 1}';
      _regions.add((
        key: key,
        page: page,
        box: (left: 0, top: height, right: width, bottom: 0),
      ));
      out.add(
        BookNode(
          'p',
          children: [
            BookNode('img', attrs: {'src': key}),
          ],
        ),
      );
    }
    final marks = [
      for (final (index, entry) in outline.indexed)
        if (entry.page == page) (index: index, entry: entry),
    ];
    final placed = <int>{};
    final notes = <String>{};
    for (final column in columns) {
      final lines = column.lines;
      final from = _notesFrom(page, lines);
      for (final line in lines.skip(from)) {
        if (_noteStart(line) case final number?) notes.add(number);
      }
      out.addAll(
        _blocks(page, column, lines.sublist(0, from), (line, next) {
          // The outline knows a heading by name, whatever its size.
          for (final (:index, :entry) in marks) {
            if (placed.contains(index)) continue;
            final title = _fold(entry.title);
            if (title.isEmpty) continue;
            final own = _fold(line.plain);
            final bare = _fold(
              entry.title.replaceFirst(RegExp(r'^[\dA-Z][\d.]*\s+'), ''),
            );
            final both = next == null ? own : '$own${_fold(next.plain)}';
            bool same(String text) =>
                text == title ||
                text == bare ||
                text.length < title.length + 12 && text.endsWith(title);
            final one = same(own);
            if (!one &&
                !(title.startsWith(own) && own.length > 3 && same(both))) {
              continue;
            }
            placed.add(index);
            return (index: index, depth: entry.depth, lines: one ? 1 : 2);
          }
          return null;
        }, _room(page, columns, column)),
      );
      out.addAll(_notes(page, lines.sublist(from)));
    }
    // An entry whose heading was not found starts with its page.
    final missing = <BookNode>[];
    for (final (:index, :entry) in marks) {
      final id = 'entry-$index';
      if (!placed.contains(index)) {
        missing.add(BookNode('a', attrs: {'id': id}));
      }
      _toc.add((
        title: entry.title,
        target: 'page-${page + 1}#$id',
        depth: entry.depth,
      ));
    }
    if (notes.isNotEmpty) {
      for (final node in out) {
        _linkNotes(page, node, notes);
      }
    }
    return [...missing, ...out];
  }

  /// What of the page's height [column] could fill: up to the text above and
  /// below it, else as far as the text of the other columns goes.
  ({double top, double bottom}) _room(
    int page,
    List<_Column> columns,
    _Column column,
  ) {
    final height = pages[page].height;
    double? above, below;
    var top = 0.0, bottom = height;
    for (final other in columns) {
      if (identical(other, column)) continue;
      final over = other.left < column.right && other.right > column.left;
      top = max(top, other.lines.first.top);
      bottom = min(bottom, other.lines.last.bottom);
      if (over && other.lines.last.base > column.lines.first.base) {
        above = min(above ?? height, other.lines.last.bottom);
      }
      if (over && other.lines.first.base < column.lines.last.base) {
        below = max(below ?? 0, other.lines.first.top);
      }
    }
    if (columns.length == 1) {
      // A page often starts low or ends early for no picture.
      final first = column.lines.first.top, last = column.lines.last.bottom;
      return (
        top: height - first > height * 0.3 ? height * 0.93 : first,
        bottom: last > height * 0.45 && page + 1 < pages.length
            ? height * 0.08
            : last,
      );
    }
    return (top: above ?? top, bottom: below ?? bottom);
  }

  String? _noteStart(_Line line) => RegExp(
    '^$_up?(\\d{1,3}|[*†‡])[$_down.)\\s]*\\S',
  ).firstMatch(line.text)?[1];

  /// Where the footnotes of a column start: small lines at its foot, the first
  /// with a number that also stands raised in the text above.
  int _notesFrom(int page, List<_Line> lines) {
    var from = lines.length;
    while (from > 0 &&
        lines[from - 1].size < _body * 0.93 &&
        !lines[from - 1].gapped) {
      from--;
    }
    while (from < lines.length) {
      final number = _noteStart(lines[from]);
      if (number != null &&
          lines
              .take(from)
              .any((line) => line.text.contains('$_up$number$_down'))) {
        return from;
      }
      from++;
    }
    return from;
  }

  List<BookNode> _notes(int page, List<_Line> lines) {
    final out = <BookNode>[];
    var text = <_Line>[];
    String? number;
    void close() {
      if (number == null || text.isEmpty) return;
      out.add(
        BookNode(
          'aside',
          attrs: {'id': 'note-$number'},
          children: [BookNode.text(_join(text))],
        ),
      );
      text = [];
    }

    for (final line in lines) {
      final start = _noteStart(line);
      if (start != null && (number == null || _after(number, start))) {
        close();
        number = start;
      }
      text.add(line);
    }
    close();
    return out;
  }

  static bool _after(String number, String next) {
    final a = int.tryParse(number), b = int.tryParse(next);
    return a == null || b == null ? number != next : b == a + 1;
  }

  /// Raised numbers with a note on this page become links to it.
  void _linkNotes(int page, BookNode node, Set<String> notes) {
    for (var i = 0; i < node.children.length; i++) {
      final child = node.children[i];
      if (child.tag == 'sup' && notes.contains(child.plain)) {
        node.children[i] = BookNode(
          'a',
          attrs: {
            'href': 'page-${page + 1}#note-${child.plain}',
            'role': 'doc-noteref',
          },
          children: child.children,
        );
      } else {
        _linkNotes(page, child, notes);
      }
    }
  }

  int _headingLevel(String title, double size) {
    // `3.5.2` says it better than the size.
    final number = RegExp(r'^\d+(?:\.\d+)*(?=\.?\s)').firstMatch(title)?[0];
    if (number != null) return number.split('.').length.clamp(1, 6);
    if (RegExp(r'^chapter\s+\w+', caseSensitive: false).hasMatch(title)) {
      return 1;
    }
    return size >= _body * 1.7
        ? 1
        : size >= _body * 1.35
        ? 2
        : 3;
  }

  List<BookNode> _blocks(
    int page,
    _Column column,
    List<_Line> lines,
    ({int index, int depth, int lines})? Function(_Line, _Line?) entryFor,
    ({double top, double bottom}) room,
  ) {
    final out = <BookNode>[];
    var paragraph = <_Line>[];
    void close() {
      if (paragraph.isEmpty) return;
      final text = _inline(_join(paragraph));
      final bullet = _bullet.firstMatch(paragraph.first.plain);
      if (bullet != null) {
        final item = BookNode(
          'li',
          children: _inline(_join(paragraph).replaceFirst(_bullet, '')),
        );
        if (out.isNotEmpty && out.last.tag == 'ul') {
          out.last.children.add(item);
        } else {
          out.add(BookNode('ul', children: [item]));
        }
      } else {
        out.add(BookNode('p', children: text));
      }
      paragraph = [];
    }

    void picture(double top, double bottom) {
      final size = pages[page];
      // Running lines are no part of a picture.
      for (final line in _dropped[page] ?? const <_Line>{}) {
        if (line.base > size.height / 2) {
          top = min(top, line.base - line.size * 0.4);
        } else {
          bottom = max(bottom, line.base + line.size);
        }
      }
      if (top - bottom < 8) return;
      final key = 'page-${page + 1}-${_regions.length + 1}';
      _regions.add((
        key: key,
        page: page,
        box: (
          left: max(0, column.left - 4),
          top: min(size.height, top),
          right: min(size.width, column.right + 4),
          bottom: max(0, bottom),
        ),
      ));
      close();
      out.add(
        BookNode(
          'p',
          children: [
            BookNode('img', attrs: {'src': key}),
          ],
        ),
      );
    }

    final height = pages[page].height;
    for (var i = 0; i < lines.length;) {
      final line = lines[i];
      final before = i == 0 ? null : lines[i - 1];
      // Space where text could stand: maybe a drawing.
      if (before != null && before.bottom - line.top > height * 0.11) {
        picture(before.bottom - 2, line.top + 2);
      } else if (before == null && room.top - line.top > height * 0.11) {
        picture(room.top, line.top + 2);
      }
      if (_dots.hasMatch(line.plain)) {
        // The printed list of contents; the outline or the headings say it.
        close();
        i++;
        continue;
      }
      var end = i;
      while (end < lines.length &&
          (lines[end].gapped ||
              end > i &&
                  end + 1 < lines.length &&
                  lines[end + 1].gapped &&
                  lines[end - 1].gapped) &&
          (end == i || lines[end - 1].base - lines[end].base < _pitch * 2.5)) {
        end++;
      }
      if (end - i >= 3 &&
          lines.sublist(i, end).where((l) => l.gapped).length >= 3 &&
          !_bullet.hasMatch(line.plain) &&
          !_numbered.hasMatch(line.plain)) {
        final table = _table(lines.sublist(i, end));
        if (table == null) {
          picture(line.top + 3, lines[end - 1].bottom - 3);
        } else {
          close();
          out.add(table);
        }
        i = end;
        continue;
      }

      final entry = entryFor(line, i + 1 < lines.length ? lines[i + 1] : null);
      if (entry != null) {
        close();
        // `CHAPTER` and `TWO` on lines of their own above the title.
        while (out.isNotEmpty &&
            out.last.tag.startsWith('h') &&
            !out.last.attrs.containsKey('id') &&
            out.last.plain.length < 13) {
          out.removeLast();
        }
        out.add(
          BookNode(
            'h${(entry.depth + 1).clamp(1, 6)}',
            attrs: {'id': 'entry-${entry.index}'},
            children: [
              BookNode.text(
                _join(
                  lines.sublist(i, i + entry.lines),
                ).replaceAll(RegExp('[$_up$_down]'), ''),
              ),
            ],
          ),
        );
        i += entry.lines;
        continue;
      }
      if (line.size > _body * 1.16 &&
          line.plain.length > 1 &&
          (before == null ||
              paragraph.isEmpty ||
              before.base - line.base > max(_pitch, line.size) * 1.15)) {
        close();
        var stop = i + 1;
        while (stop < lines.length &&
            (lines[stop].size - line.size).abs() < line.size * 0.08 &&
            lines[stop - 1].base - lines[stop].base < line.size * 1.7) {
          stop++;
        }
        final title = _join(
          lines.sublist(i, stop),
        ).replaceAll(RegExp('[$_up$_down]'), '');
        // A long text in a big font is a text.
        out.add(
          title.length > 200
              ? BookNode('p', children: [BookNode.text(title)])
              : BookNode(
                  // Below the outline's own headings.
                  'h${(_headingLevel(title, line.size) + (outline.isEmpty ? 0 : 3)).clamp(1, 6)}',
                  children: [BookNode.text(title)],
                ),
        );
        i = stop;
        continue;
      }
      if (before == null || _startsParagraph(before, line, column)) close();
      paragraph.add(line);
      i++;
    }
    close();
    if (lines.isNotEmpty && lines.last.bottom - room.bottom > height * 0.11) {
      picture(lines.last.bottom - 2, room.bottom);
    }
    return out;
  }

  /// The rows of [lines] when their cells stand in clear columns.
  BookNode? _table(List<_Line> lines) {
    final bands = <({double left, double right})>[];
    for (final line in lines) {
      if (!line.gapped) continue;
      for (final piece in line.pieces) {
        var left = piece.left, right = piece.right;
        bands.removeWhere((band) {
          if (band.right < left - 1 || band.left > right + 1) return false;
          left = min(left, band.left);
          right = max(right, band.right);
          return true;
        });
        bands.add((left: left, right: right));
      }
    }
    if (bands.length < 2 || bands.length > 8) return null;
    bands.sort((a, b) => a.left.compareTo(b.left));
    final rows = <List<String>>[];
    for (final line in lines) {
      final row = List.filled(bands.length, '');
      for (final piece in line.pieces) {
        final at = bands.lastIndexWhere((b) => b.left <= piece.left + 1);
        // A line across several columns: not a plain table.
        if (at < 0 || piece.right > bands[at].right + 1) return null;
        row[at] = '${piece.text}'.trim();
      }
      // A second line of the cells above.
      if (rows.isNotEmpty && row.first.isEmpty) {
        for (final (at, text) in row.indexed) {
          if (text.isEmpty) continue;
          final above = rows.last[at];
          rows.last[at] = above.isEmpty ? text : _append(above, text);
        }
        continue;
      }
      rows.add(row);
    }
    return BookNode(
      'table',
      children: [
        for (final row in rows)
          BookNode(
            'tr',
            children: [
              for (final cell in row)
                BookNode(
                  'td',
                  children: _inline(cell.replaceAll('\u00AD', '')),
                ),
            ],
          ),
      ],
    );
  }

  bool _startsParagraph(_Line before, _Line line, _Column column) {
    final step = before.base - line.base;
    if (step > _pitch * 1.35 || step < 0) return true;
    if ((before.size - line.size).abs() > _body * 0.16) return true;
    if (_bullet.hasMatch(line.plain) || _numbered.hasMatch(line.plain)) {
      return true;
    }
    final wide = column.right - column.left;
    final indent = line.left - before.left;
    // Set in at the first line only: the line before starts further left.
    if (indent > _body * 0.8 &&
        indent < wide * 0.25 &&
        !_bullet.hasMatch(before.plain) &&
        !_numbered.hasMatch(before.plain) &&
        RegExp(r'[.!?:”"’»)]$').hasMatch(before.plain)) {
      return true;
    }
    // The line before ends early although the next word had room.
    final word = line.plain.split(' ').first.length * _body * 0.5;
    return column.right - before.right > word + wide * 0.08 &&
        RegExp(r'[.!?:;”"’»)]$').hasMatch(before.plain);
  }

  /// [lines] as one text; a word cut at a line end is whole again.
  String _join(List<_Line> lines) {
    var out = lines.first.text;
    for (final line in lines.skip(1)) {
      out = _append(out, line.text);
    }
    return out.replaceAll('\u00AD', '');
  }

  String _append(String before, String after) {
    final cut = RegExp('[-\u2010\u00AD]\$').hasMatch(before);
    // A path or an address goes on in the next line.
    if (before.endsWith('/') && !before.endsWith(' /')) return '$before$after';
    if (!cut) return '$before $after';
    final head = before.substring(0, before.length - 1);
    if (!RegExp(r'^\p{Ll}', unicode: true).hasMatch(after) ||
        !RegExp(r'\p{L}$', unicode: true).hasMatch(head)) {
      return before.endsWith('\u00AD') ? '$head-$after' : '$before$after';
    }
    final left = _bare(head.split(' ').last);
    final right = _bare(after.split(' ').first);
    // A hyphen of its own, when the book writes the word with one elsewhere.
    return _words.contains('$left-$right') && !_words.contains('$left$right')
        ? '$head-$after'
        : '$head$after';
  }

  static List<BookNode> _inline(String text) {
    final out = <BookNode>[];
    var at = 0;
    for (final match in RegExp('$_up([^$_down]*)$_down').allMatches(text)) {
      if (match.start > at) {
        out.add(BookNode.text(text.substring(at, match.start)));
      }
      out.add(BookNode('sup', children: [BookNode.text(match[1]!)]));
      at = match.end;
    }
    if (at < text.length) out.add(BookNode.text(text.substring(at)));
    return out;
  }

  /// A paragraph that runs on over the page's end is one paragraph.
  void _joinAcrossPages(List<BookDoc> docs) {
    BookNode? open;
    for (final (name: _, :body) in docs) {
      // A picture guessed at the page's end stays behind the text.
      final text = body.children.where(
        (node) =>
            node.tag != 'aside' &&
            !(node.tag == 'p' && node.children.first.tag == 'img'),
      );
      final start = text.firstOrNull;
      if (open != null &&
          start != null &&
          start.tag == 'p' &&
          start.children.isNotEmpty &&
          start.children.first.isText &&
          open.children.last.isText) {
        final before = open.children.last.text;
        final after = start.children.first.text;
        final runsOn =
            RegExp(r'^\p{Ll}', unicode: true).hasMatch(after) &&
            !RegExp(r'[.!?:]["”’)»]?$').hasMatch(before);
        if (runsOn) {
          open.children
            ..removeLast()
            ..add(BookNode.text(_append(before, after)))
            ..addAll(start.children.skip(1));
          body.children.remove(start);
          // Its links point at notes of this page, which stay here.
          if (text.isEmpty) continue;
        }
      }
      final end = text.lastOrNull;
      if (end != null) {
        open = switch (end.tag) {
          'p' => end,
          'ul' => end.children.last,
          _ => null,
        };
      }
      if (open?.children.isEmpty ?? false) open = null;
    }
  }
}
