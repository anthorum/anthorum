/// Turns a [BookSource] into notes: one page for the book, one per chapter
/// (ID.48; comparison in docs/research/2026-12-24-book-import.md).
///
/// A page per chapter, because a whole novel in one note is too long to edit,
/// preview or sync well. Pictures go to `assets/books/<book id>/`.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:xml/xml.dart';

import '../../safe_file_name.dart';
import '../helper_name.dart';
import '../highlights_import.dart' show HighlightedBook, bookKind;
import '../scanner.dart' show NoteMetadataDraft, replaceNoteHeader;
import '../table/cell_codec.dart' show entityLinkText;
import '../values.dart';
import 'book_source.dart';

/// The kind of a page that holds a chapter's text.
const chapterKind = 'chapter';

/// Above this a chapter is cut in parts.
const _maxChars = 60000;

/// A part of the book (Part One, with its chapters below it in the table of
/// contents) longer than this is cut at those chapters.
const _splitPartChars = 12000;

/// Entries of the table of contents that hold less on average are sections.
const _minChapterChars = 4000;

class BookChapter {
  const BookChapter(this.id, this.title, this.body);

  final String id, title;

  /// Typst, without the page's header.
  final String body;
}

class BookPages {
  BookPages._({
    required this.source,
    required this.id,
    required this.contents,
    required this.pictures,
    required this.coverPath,
    required this.left,
    required this.tooLarge,
  });

  final BookSource source;

  /// The book page's note id; the same book's highlights use it too.
  final String id;

  /// Chapters, and the bare titles of parts that hold no text of their own.
  final List<({String title, BookChapter? chapter})> contents;

  /// What the pages show, by path in the vault.
  final Map<String, Uint8List> pictures;

  final String? coverPath;

  /// Pictures the app can't show, which were left out.
  final int left;

  /// The file names of pictures left out because of their size.
  final List<String> tooLarge;

  List<BookChapter> get chapters => [
    for (final entry in contents) ?entry.chapter,
  ];

  String get _fileStem => exportFileStem(source.title, fallback: id);

  /// The name of the folder in `notes/books/` for this book's chapters.
  String get folderName => _fileStem;

  /// Where chapter [index] goes, below that folder.
  String chapterFile(int index) {
    final digits = '${chapters.length}'.length.clamp(2, 9);
    return '${'${index + 1}'.padLeft(digits, '0')} '
        '${exportFileStem(chapters[index].title, fallback: 'Chapter')}.typ';
  }

  /// A name for the kept original.
  String originalPath(String extension) =>
      '${bookAssets(id)}/$_fileStem.$extension';

  /// Whether [source] is the page of chapter [index], however edited since.
  bool isChapter(String source, int index) =>
      source.contains('id: ${typstString(chapters[index].id)}');

  /// The source of chapter [index]; [parentId] and [parentTitle] name the
  /// page it belongs to.
  String chapterSource(int index, String parentId, String parentTitle) {
    final chapter = chapters[index];
    final next = index + 1 < chapters.length ? chapters[index + 1] : null;
    return replaceNoteHeader(
      '= ${escapeProse(chapter.title, lineStarts: false)}\n\n'
      '${chapter.body}\n'
      '${next == null ? '' : '\nNext: ${_ref(next.id, next.title)}\n'}',
      NoteMetadataDraft(
        id: chapter.id,
        title: chapter.title,
        kind: chapterKind,
        properties: {
          'part_of': [entityLinkText(parentId, parentTitle)],
        },
      ),
    );
  }

  /// [page], the book's own page (null: it has none yet), with the original
  /// file, the cover and the list of chapters. Highlights that are there stay
  /// below them. [place] is given only what is added, never the page.
  String bookSource(
    String? page, {
    String? original,
    String kind = bookKind,
    String Function(String added)? place,
  }) {
    final source =
        page ??
        replaceNoteHeader(
          '= ${escapeProse(this.source.title, lineStarts: false)}\n',
          NoteMetadataDraft(
            id: id,
            title: this.source.title,
            kind: kind,
            properties: {
              if (this.source.author.isNotEmpty) 'author': this.source.author,
              if (this.source.language.isNotEmpty)
                'language': this.source.language,
            },
          ),
        );
    final added = [
      if (coverPath case final path?)
        '#image(${typstString('/$path')}, height: 8cm)',
      if (original != null && !source.contains(typstString('/$original')))
        '#$helperName.attachment(${typstString('/$original')}, kind: "file")'
            '[Original ${original.split('.').last.toUpperCase()}]',
      '== Chapters',
      [
        for (final (:title, :chapter) in contents)
          chapter == null
              ? '- ${escapeProse(title)}'
              : '- ${_ref(chapter.id, title)}',
      ].join('\n'),
    ].join('\n\n');
    final blocks = place?.call(added) ?? added;
    final below = RegExp(
      r'^={1,2} (?:Highlights|Marked passages)[ \t]*$',
      multiLine: true,
    ).firstMatch(source);
    if (below == null) return '${source.trimRight()}\n\n$blocks\n';
    return '${source.substring(0, below.start).trimRight()}\n\n$blocks\n\n'
        '${source.substring(below.start)}';
  }
}

String bookAssets(String id) =>
    'assets/books/${exportFileStem(id, fallback: 'book')}';

String _ref(String id, String title) =>
    '#$helperName.ref-note(${typstString(id)})[${escapeProse(title)}]';

/// The pages of [source]. [id] is the page the text belongs to, when there is
/// one already; else the book gets the id its highlights go by.
BookPages bookPages(BookSource source, {String? id}) {
  if (id == null) {
    id = HighlightedBook(source.title, source.author).id;
    // Without an author the title alone can't tell two books apart.
    if (source.author.isEmpty) id = '$id-t${_textMark(source)}';
  }
  final writer = _Writer(source, id)..run();
  final contents = _chapters(source, id, writer);
  final cover = source.cover;
  return BookPages._(
    source: source,
    id: id,
    contents: contents,
    coverPath: cover == null ? null : writer.picture(cover),
    pictures: writer.pictures,
    left: writer.left.length,
    tooLarge: [
      for (final key in {...source.tooLarge, ...writer.tooLarge})
        key.split('/').last,
    ],
  );
}

String _textMark(BookSource source) => getCrc32(
  utf8.encode([for (final doc in source.docs) doc.body.plain].join('\n')),
).toRadixString(16).padLeft(8, '0');

/// [pages], the pages of [source], as they go on [page], a page that has the
/// book's title; null when a book without an author finds another book there.
/// A page imported before such books were told apart keeps its old id, when
/// its chapters are these.
BookPages? pagesOnPage(BookSource source, BookPages pages, String page) {
  if (source.author.isNotEmpty) return pages;
  final base = HighlightedBook(source.title, source.author).id;
  final marks = {
    for (final match in RegExp('$base-t[0-9a-f]{8}').allMatches(page)) match[0],
  };
  if (marks.isNotEmpty) return marks.contains(pages.id) ? pages : null;
  if (!page.contains('ref-note("$base-001")')) return pages;
  final old = bookPages(source, id: base);
  final same = old.chapters.every(
    (chapter) => page.contains(
      'ref-note(${typstString(chapter.id)})[${escapeProse(chapter.title)}]',
    ),
  );
  return same ? old : null;
}

class _Block {
  _Block(this.typst, {this.level = 0, this.title = '', required this.places});

  final String typst;

  /// 1 to 6 for a heading, then with its text in [title].
  final int level;
  final String title;

  /// Places of the book that start here.
  final List<String> places;
}

/// Quotes and lists inside one another that are still shown as such.
const _maxNesting = 8;

const _skipped = {'head', 'script', 'style', 'title', 'template', 'rp', 'rt'};

const _blockTags = {
  ...{'address', 'article', 'aside', 'blockquote', 'body', 'center', 'dd'},
  ...{'details', 'div', 'dl', 'dt', 'fieldset', 'figcaption', 'figure'},
  ...{'footer', 'form', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'header', 'hr'},
  ...{'html', 'li', 'main', 'nav', 'ol', 'p', 'pre', 'section', 'summary'},
  ...{'table', 'tbody', 'td', 'tfoot', 'th', 'thead', 'tr', 'ul'},
};

// Marks inside a paragraph while it is put together, from the private use
// area. The last pass turns them into Typst.
const _emOn = '\uE000', _emOff = '\uE001';
const _boldOn = '\uE002', _boldOff = '\uE003';
const _linkOn = '\uE004', _linkText = '\uE005', _linkOff = '\uE006';
const _callEnd = '\uE007';
final _marks = RegExp('[\uE000-\uE007]');

/// Reads the book into [blocks].
class _Writer {
  _Writer(this.book, this.id);

  final BookSource book;
  final String id;
  final blocks = <_Block>[];
  final pictures = <String, Uint8List>{};

  /// Pictures that were left out.
  final left = <String>{};
  final tooLarge = <String>{};

  final _paths = <String, String?>{};
  final _pending = <String>[];

  /// Footnotes by their place, and the elements that are not repeated in the
  /// text because they are one.
  final _notes = <String, BookNode>{};
  final _noteNodes = Set<BookNode>.identity();

  late String _doc;

  /// Quotes and lists around the block being read, and the footnotes being
  /// written inside one another. Typst gives up on deep nesting.
  var _depth = 0;
  final _openNotes = Set<BookNode>.identity();
  var _inLink = false;

  void run() {
    _findNotes();
    for (final (:name, :body) in book.docs) {
      _doc = name;
      _pending.add(name);
      blocks.addAll(_flow(body.children));
    }
    if (_pending.isNotEmpty && blocks.isNotEmpty) {
      blocks.last.places.addAll(_pending);
    }
  }

  // Footnotes.

  /// Finds the notes that links point at, before any text is written.
  void _findNotes() {
    final byPlace = <String, BookNode>{};
    final parents = Map<BookNode, BookNode>.identity();
    for (final (:name, :body) in book.docs) {
      void walk(BookNode node) {
        if (node.attrs['id'] case final key?) byPlace['$name#$key'] = node;
        for (final child in node.children) {
          parents[child] = node;
          walk(child);
        }
      }

      walk(body);
    }
    for (final (:name, :body) in book.docs) {
      for (final link in body.all.where((node) => node.tag == 'a')) {
        final target = link.attrs['href'];
        if (target == null || _notes.containsKey(target)) continue;
        var note = byPlace[target];
        if (note == null || !_isNoteLink(link)) continue;
        // A bare anchor between paragraphs marks the one that follows.
        if (note.children.isEmpty && !_blockTags.contains(note.tag)) {
          final beside = parents[note]?.children ?? const <BookNode>[];
          final next = beside
              .skip(beside.indexOf(note) + 1)
              .skipWhile(
                (node) => node.isText
                    ? node.text.trim().isEmpty
                    : node.children.isEmpty,
              )
              .firstOrNull;
          if (next != null && _blockTags.contains(next.tag)) note = next;
        }
        // `<p><a id="n1"></a>1. Text</p>`: the note is the paragraph. A list
        // item or an aside around that paragraph is the whole note.
        while (!_blockTags.contains(note!.tag) || note.tag == 'dt') {
          final up = parents[note];
          if (up == null) break;
          note = up;
        }
        final around = parents[note];
        if (note.tag == 'p' &&
            around != null &&
            const {'li', 'aside', 'dd'}.contains(around.tag)) {
          note = around;
        }
        if (const {'body', 'html', 'td', 'tr'}.contains(note.tag)) continue;
        if (note.all.contains(link)) continue;
        final text = note.plain;
        if (text.isEmpty || text.length > 4000) continue;
        final own = link.attrs['id'] ?? parents[link]?.attrs['id'];
        final marker = _marker(link.plain);
        final declared = _declared(link) || _declared(note);
        // A contents list links to a chapter called "I" in the same way.
        if (!declared && _startsWithHeading(note)) continue;
        final back = note.all.any(
          (node) => node.tag == 'a' && node.attrs['href'] == '$name#$own',
        );
        if (!declared && !back && _marker(text.split(' ').first) != marker) {
          continue;
        }
        _notes[target] = note;
        _noteNodes.add(note);
      }
    }
  }

  static bool _isHeading(BookNode node) =>
      RegExp(r'^h[1-6]$').hasMatch(node.tag);

  static bool _startsWithHeading(BookNode node) {
    if (_isHeading(node)) return true;
    final first = node.children
        .where((c) => c.plain.isNotEmpty || c.all.any(_isHeading))
        .firstOrNull;
    return first != null && !first.isText && _startsWithHeading(first);
  }

  static bool _declared(BookNode node) {
    final type = '${node.attrs['epub:type']} ${node.attrs['role']}';
    return type.contains('noteref') || type.contains('note');
  }

  /// `1`, `[1]`, `*`: what a link to a note looks like.
  static bool _isNoteLink(BookNode link) {
    final text = link.plain;
    return text.length < 12 &&
        (_declared(link) ||
            RegExp(
              r'^[\[({]?(\d{1,4}|[a-z]|[ivxl]+|[*†‡§]+)[\])}.]?$',
            ).hasMatch(text.toLowerCase()));
  }

  static String _marker(String text) => text.toLowerCase().replaceAll(
    RegExp(r'[^\p{L}\p{N}*†‡§]', unicode: true),
    '',
  );

  String _footnote(BookNode note, BookNode link) {
    final marker = _marker(link.plain);
    // Its own number and the arrow back to the text.
    bool isBack(BookNode node) =>
        node.tag == 'a' &&
        (node.attrs['href'] ?? '').contains('#') &&
        !node.attrs['href']!.contains('://') &&
        (_marker(node.plain) == marker ||
            _marker(node.plain).isEmpty ||
            '${node.attrs['epub:type']}${node.attrs['role']}'.contains(
              'backlink',
            ));
    BookNode strip(BookNode node) => node.isText
        ? node
        : BookNode(
            node.tag,
            attrs: {...node.attrs}..remove('id'),
            children: [
              for (final child in node.children)
                if (!isBack(child)) strip(child),
            ],
          );
    final linked = _inLink;
    _inLink = false;
    var body = _paragraph([strip(note)]);
    _inLink = linked;
    if (marker.isNotEmpty) {
      // Brackets come escaped: each goes with its backslash, or stays.
      // The first letters of a word or of a year are not the number.
      final alone = RegExp(r'\d$').hasMatch(marker)
          ? r'(?!\d|[.,]\d|(?:st|nd|rd|th)\b)'
          : RegExp(r'[a-z]$').hasMatch(marker)
          ? r'(?![a-z\u00df-\u00f6\u00f8-\u00ff])'
          : '';
      final number =
          r'(?:\\?[\[(])*'
          '(?:${RegExp.escape(escapeProse(marker))}$alone'
          '|${_smallDigits(marker, below: false) ?? r'(?!)'})'
          r'(?:\\?[\])])*';
      // A raised number goes whole or stays: half of `#super[1.]` won't do.
      body = body.replaceFirst(
        RegExp(
          '^(?:#super\\[$number(?:\\\\?[.:])*\\]|$number)'
          '(?:\\\\?[.:)]|$_callEnd|\\s|\\\\(?=\\s))*(?=\\s|\\S)',
        ),
        '',
      );
    }
    body = body.replaceFirst(RegExp(r'^[\s.\])↩]+'), '');
    return body.isEmpty ? '' : '#footnote[$body]$_callEnd';
  }

  // Blocks.

  bool _hidden(BookNode node) =>
      _skipped.contains(node.tag) ||
      node.tag == 'nav' ||
      _noteNodes.contains(node) ||
      _classes(node).any(book.hidden.contains);

  static Iterable<String> _classes(BookNode node) =>
      node.attrs['class']?.split(bookSpace) ?? const [];

  final _blockInside = Map<BookNode, bool>.identity();

  /// Whether [node] can't be part of a line of text.
  bool _isBlock(BookNode node) => _blockInside[node] ??=
      _blockTags.contains(node.tag) ||
      node.children.any((child) => _isBlock(child));

  List<_Block> _flow(List<BookNode> nodes) {
    final out = <_Block>[];
    var line = <BookNode>[];

    void add(String typst, {int level = 0, String title = ''}) {
      if (typst.isEmpty) return;
      out.add(_Block(typst, level: level, title: title, places: [..._pending]));
      _pending.clear();
    }

    void flush() {
      if (line.isEmpty) return;
      final run = line;
      line = [];
      if (_length(run) > _maxChars) {
        for (final part in _cutText(run)) {
          out.addAll(_flow(part));
        }
        return;
      }
      final shown = [for (final node in run) ..._bigPictures(node)];
      // Text and pictures of one paragraph, in their order.
      var text = <BookNode>[];
      for (final (:node, :picture) in shown) {
        if (picture == null) {
          text.add(node);
          continue;
        }
        add(_paragraph(text));
        text = [];
        add('#image(${typstString('/$picture')})');
      }
      add(_paragraph(text));
    }

    for (final node in nodes) {
      if (_hidden(node)) continue;
      if (!_isBlock(node)) {
        line.add(node);
        continue;
      }
      flush();
      if (node.attrs['id'] case final key?) _pending.add('$_doc#$key');
      switch (node.tag) {
        case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
          final pictures = [for (final item in node.all) ?_pictureOf(item)];
          _places(node);
          final title = node.plain;
          final heading = _paragraph([node], flat: true);
          if (heading.isNotEmpty) {
            add(heading, level: int.parse(node.tag[1]), title: title);
          }
          for (final path in pictures) {
            add('#image(${typstString('/$path')})');
          }
        case 'hr':
          add('#line(length: 100%)');
        case 'pre':
          _places(node);
          for (final part in _cutLines(_raw(node))) {
            add(part);
          }
        case 'ul' || 'ol' when _depth < _maxNesting:
          _places(node);
          _depth++;
          final items = _list(node);
          _depth--;
          // An index is one list as long as a book part: it goes in pieces
          // that can stand on two pages.
          for (final part in _depth == 0 ? _cutList(items) : [items]) {
            add(part.join('\n'));
          }
        case 'blockquote' when _depth < _maxNesting:
          _places(node);
          // Old Kindle books indent with one quote in another.
          var quote = node;
          while (_only(quote)?.tag == 'blockquote') {
            quote = _only(quote)!;
          }
          _depth++;
          final inner = _nested(quote.children);
          _depth--;
          if (inner.isNotEmpty) {
            // One for each paragraph: the editor ends a quote at an empty line.
            for (final block in inner) {
              add('#quote(block: true)[$block]');
            }
          }
        case 'table':
          _places(node);
          final table = _table(node);
          if (table != null) {
            add(table);
          } else {
            for (final block in _flow(node.children)) {
              out.add(block);
            }
          }
        case 'figcaption':
          _places(node);
          final caption = _paragraph([BookNode('em', children: node.children)]);
          add(caption);
        case 'dt':
          _places(node);
          add(_paragraph([BookNode('b', children: node.children)]));
        case 'p' when _isItalic(node) || _isBold(node):
          out.addAll(
            _flow([
              BookNode(_isItalic(node) ? 'i' : 'b', children: node.children),
            ]),
          );
        default:
          out.addAll(_flow(node.children));
      }
    }
    flush();
    return out;
  }

  static int _length(List<BookNode> nodes) => nodes.fold(
    0,
    (sum, node) => node.all.fold(sum, (sum, item) => sum + item.text.length),
  );

  /// A paragraph too long for one page, in parts of half a page: cut at a
  /// space, with what is around the text (italic, a link) in each part.
  static List<List<BookNode>> _cutText(List<BookNode> nodes) {
    const most = _maxChars ~/ 2;
    final parts = <List<BookNode>>[[]];
    var length = 0;
    void add(BookNode node, int size) {
      if (length > 0 && length + size > most) {
        parts.add([]);
        length = 0;
      }
      parts.last.add(node);
      length += size;
    }

    for (final node in nodes) {
      final size = _length([node]);
      if (size <= most) {
        add(node, size);
      } else if (node.isText) {
        var text = node.text;
        while (text.length > most) {
          var end = text.lastIndexOf(bookSpace, most);
          // One endless word: anywhere but inside a character.
          if (end <= 0) {
            end = most;
            if (text.codeUnitAt(end) & 0xFC00 == 0xDC00) end--;
          }
          add(BookNode.text(text.substring(0, end)), end);
          text = text.substring(end);
        }
        add(BookNode.text(text), text.length);
      } else {
        for (final (at, inner) in _cutText(node.children).indexed) {
          add(
            BookNode(
              node.tag,
              // A place is in the book once.
              attrs: at == 0 ? node.attrs : ({...node.attrs}..remove('id')),
              children: inner,
            ),
            _length(inner),
          );
        }
      }
    }
    return parts;
  }

  /// [raw], text from [_raw], in parts that fit on a page.
  static List<String> _cutLines(String raw) {
    if (raw.length <= _maxChars) return [raw];
    const most = _maxChars ~/ 2;
    final lines = raw.split('\n');
    final fence = lines.first;
    final parts = <String>[];
    var part = StringBuffer();
    void end() {
      if (part.isNotEmpty) parts.add('$fence\n$part$fence');
      part = StringBuffer();
    }

    for (var line in lines.sublist(1, lines.length - 1)) {
      if (part.length + line.length > most) end();
      while (line.length > most) {
        final cut = line.codeUnitAt(most) & 0xFC00 == 0xDC00 ? most - 1 : most;
        parts.add('$fence\n${line.substring(0, cut)}\n$fence');
        line = line.substring(cut);
      }
      part.writeln(line);
    }
    end();
    return parts;
  }

  /// The blocks of [nodes] as text, for a block that holds others. Places
  /// inside were noted for the outer block.
  List<String> _nested(List<BookNode> nodes) {
    final outer = [..._pending];
    _pending.clear();
    final inner = [
      for (final block in _flow(nodes))
        block.level > 0 ? _strong(_unbold(block.typst)) : block.typst,
    ];
    _pending
      ..clear()
      ..addAll(outer);
    return inner;
  }

  /// `*/` and `/*` would be comment marks.
  static String _strong(String text) {
    final shown = _shown(text);
    return shown.startsWith('/') ||
            shown.startsWith(r'\/') ||
            shown.endsWith('/')
        ? '#strong[${_content(text)}]$_callEnd'
        : '*$text*';
  }

  /// [text] as it will read: without marks and the places links name.
  static String _shown(String text) => text
      .replaceAll(RegExp('$_linkOn[^$_linkText]*$_linkText'), '')
      .replaceAll(_marks, '');

  // A star after an even number of backslashes is a mark, not a letter.
  static String _unbold(String text) =>
      text.replaceAllMapped(RegExp(r'(?<!\\)((?:\\\\)*)\*'), (m) => m[1]!);

  void _places(BookNode node) {
    for (final item in node.all.skip(1)) {
      if (item.attrs['id'] case final key?) _pending.add('$_doc#$key');
    }
  }

  /// The one element [node] holds, when it holds nothing else.
  static BookNode? _only(BookNode node) {
    final inner = node.children.where(
      (child) => !child.isText || child.text.trim().isNotEmpty,
    );
    return inner.length == 1 && !inner.first.isText ? inner.first : null;
  }

  /// [items] of a list in runs of at most half a page. A numbered run starts
  /// with its number.
  static List<List<String>> _cutList(List<String> items) {
    final parts = <List<String>>[];
    var length = 0;
    for (final (i, item) in items.indexed) {
      if (parts.isEmpty || length + item.length > _maxChars ~/ 2) {
        parts.add([
          i > 0 && item.startsWith('+ ')
              ? '${i + 1}. ${item.substring(2)}'
              : item,
        ]);
        length = item.length;
      } else {
        parts.last.add(item);
        length += item.length;
      }
    }
    return parts;
  }

  List<String> _list(BookNode node) {
    final mark = node.tag == 'ol' ? '+' : '-';
    final items = <String>[];
    for (final item in node.children) {
      if (item.isText || _hidden(item)) continue;
      var holder = item;
      while (_only(holder)?.tag == 'blockquote') {
        holder = _only(holder)!;
      }
      final inner = _nested(
        holder.tag == 'li' || holder != item ? holder.children : [item],
      );
      if (inner.isEmpty) continue;
      final text = StringBuffer(inner.first);
      for (final block in inner.skip(1)) {
        text.write(RegExp(r'^[-+] ').hasMatch(block) ? '\n' : '\n\n');
        text.write(block);
      }
      items.add('$mark ${'$text'.replaceAll(RegExp(r'\n(?!\n)'), '\n  ')}');
    }
    return items;
  }

  static String _raw(BookNode node) {
    final out = StringBuffer();
    void walk(BookNode item) {
      if (item.isText) out.write(item.text);
      if (item.tag == 'br') out.write('\n');
      item.children.forEach(walk);
    }

    walk(node);
    final text = '$out'
        .replaceAll('\r\n', '\n')
        .replaceAll(RegExp(r'^\n+|\s+$'), '');
    if (text.isEmpty) return '';
    var longest = 2;
    for (final run in RegExp('`+').allMatches(text)) {
      if (run[0]!.length > longest) longest = run[0]!.length;
    }
    final fence = '`' * (longest + 1);
    return '$fence\n$text\n$fence';
  }

  /// Null for a table that only lays out its content.
  String? _table(BookNode node) {
    final rows = <BookNode>[];
    var nested = false;
    void walk(BookNode item) {
      for (final child in item.children) {
        if (child.tag == 'table') nested = true;
        if (child.tag == 'tr' && !_hidden(child)) rows.add(child);
        walk(child);
      }
    }

    walk(node);
    if (nested || rows.isEmpty) return null;
    int span(BookNode cell, String name) =>
        (int.tryParse(cell.attrs[name] ?? '') ?? 1).clamp(1, 200);
    // Which cells of the rows to come a tall cell already fills.
    final filled = <int, Set<int>>{};
    final grid = <List<String>>[];
    var columns = 0, header = false;
    final widths = <int>[];
    for (final (at, row) in rows.indexed) {
      final taken = filled[at] ?? const <int>{};
      final line = <String>[];
      var column = 0, heads = 0, cells = 0;
      for (final cell in row.children) {
        if (cell.tag != 'td' && cell.tag != 'th') continue;
        while (taken.contains(column)) {
          column++;
        }
        var across = span(cell, 'colspan');
        // A wide cell ends where a tall one from above stands.
        for (var i = 1; i < across; i++) {
          if (taken.contains(column + i)) across = i;
        }
        final down = span(cell, 'rowspan').clamp(1, rows.length - at);
        for (var i = 1; i < down; i++) {
          (filled[at + i] ??= {}).addAll([
            for (var j = 0; j < across; j++) column + j,
          ]);
        }
        column += across;
        cells++;
        if (cell.tag == 'th') heads++;
        final text = '[${_nested(cell.children).join('\n\n')}]';
        line.add(
          across == 1 && down == 1
              ? text
              : 'table.cell(${[if (across > 1) 'colspan: $across', if (down > 1) 'rowspan: $down'].join(', ')})$text',
        );
      }
      for (final last in taken) {
        if (last >= column) column = last + 1;
      }
      if (at == 0) {
        header =
            cells > 0 && heads == cells && filled.isEmpty && rows.length > 1;
      }
      if (column > columns) columns = column;
      widths.add(column);
      grid.add(line);
    }
    if (columns < 2) return null;
    for (final (at, line) in grid.indexed) {
      line.addAll([for (var i = widths[at]; i < columns; i++) '[]']);
    }
    return [
      '#table(',
      '  columns: $columns,',
      for (final (at, line) in grid.indexed)
        if (line.isNotEmpty)
          at == 0 && header
              ? '  table.header(${line.join(', ')}),'
              : '  ${line.join(', ')},',
      ')',
    ].join('\n');
  }

  // Pictures.

  /// The path of the picture [key] in the vault; null when it can't be shown.
  String? picture(String key) => _paths.putIfAbsent(key, () {
    final bytes = book.pictures[key];
    if (bytes != null && bytes.length > maxBookPictureBytes) {
      tooLarge.add(key);
      return null;
    }
    final type = bytes == null ? null : pictureType(bytes);
    if (type == null) {
      if (bytes != null) left.add(key);
      return null;
    }
    final stem = exportFileStem(
      key.split('/').last.replaceFirst(RegExp(r'\.\w+$'), ''),
      fallback: 'picture',
    );
    final folder = bookAssets(id);
    var path = '$folder/$stem.$type';
    final taken = {for (final path in pictures.keys) path.toLowerCase()};
    for (var number = 2; taken.contains(path.toLowerCase()); number++) {
      path = '$folder/$stem-$number.$type';
    }
    pictures[path] = bytes!;
    return path;
  });

  String? _pictureOf(BookNode node) {
    if (node.tag != 'img' && node.tag != 'image') return null;
    final key = node.attrs['src'] ?? node.attrs['href'];
    return key == null || key.isEmpty ? null : picture(key);
  }

  /// [node], cut around the pictures that stand on their own.
  Iterable<({BookNode node, String? picture})> _bigPictures(
    BookNode node,
  ) sync* {
    if (_pictureOf(node) case final path?) {
      yield _small(path)
          ? (node: node, picture: null)
          : (node: node, picture: path);
      return;
    }
    if (node.isText ||
        !node.all.any((item) {
          final path = _pictureOf(item);
          return path != null && !_small(path);
        })) {
      yield (node: node, picture: null);
      return;
    }
    if (_hidden(node)) return;
    for (final child in node.children) {
      for (final part in _bigPictures(child)) {
        yield part.picture != null
            ? part
            : (
                node: BookNode(
                  node.tag,
                  attrs: node.attrs,
                  children: [part.node],
                ),
                picture: null,
              );
      }
    }
  }

  /// A sign in the text, such as a drawn letter or a formula.
  bool _small(String path) => (_pictureHeight(pictures[path]!) ?? 1000) <= 40;

  // Text.

  bool _isItalic(BookNode node) =>
      const {'em', 'i', 'cite', 'dfn', 'var'}.contains(node.tag) ||
      _classes(node).any(book.italic.contains) ||
      (node.attrs['style'] ?? '').contains(RegExp(r'font-style:\s*italic'));

  bool _isBold(BookNode node) =>
      const {'strong', 'b'}.contains(node.tag) ||
      _classes(node).any(book.bold.contains) ||
      (node.attrs['style'] ?? '').contains(
        RegExp(r'font-weight:\s*(?:bold|[6-9]00)'),
      );

  String _paragraph(List<BookNode> nodes, {bool flat = false}) {
    if (nodes.isEmpty) return '';
    var out = StringBuffer();
    void write(BookNode node, bool em, bool bold) {
      if (node.isText) {
        final text = escapeProse(
          node.text
              .replaceAll('\u00AD', '')
              .replaceAll(_marks, '')
              .replaceAll(bookSpace, ' '),
          lineStarts: false,
        );
        out.write(_apart(text));
        return;
      }
      if (_hidden(node)) return;
      if (node.attrs['id'] case final key?) _pending.add('$_doc#$key');
      void inside({bool em_ = false, bool bold_ = false}) {
        for (final child in node.children) {
          write(child, em || em_, bold || bold_);
        }
      }

      switch (node.tag) {
        case 'br':
          out.write(flat ? ' ' : ' \\\n');
          return;
        case 'img' || 'image':
          final path = _pictureOf(node);
          if (path != null) {
            out.write(
              '#box(image(${typstString('/$path')}, height: 1em))$_callEnd',
            );
          }
          return;
        case 'code' || 'tt' || 'kbd' || 'samp':
          final code = node.all.map((item) => item.text).join();
          final text = oneLine(code);
          if (text.isNotEmpty) {
            if (code.startsWith(' ')) out.write(' ');
            out.write(
              text.contains('`') || '$out'.endsWith('`')
                  ? '#raw(${typstString(text)})$_callEnd'
                  : '`$text`',
            );
          }
          if (code.endsWith(' ')) out.write(' ');
          return;
        case 'sub' || 'sup' when !node.all.any((item) => item.tag == 'a'):
          final text = node.plain;
          final small = _smallDigits(text, below: node.tag == 'sub');
          if (small != null) {
            out.write(small);
          } else if (text.isNotEmpty) {
            out.write(
              '#${node.tag == 'sub' ? 'sub' : 'super'}'
              '[${escapeProse(text)}]$_callEnd',
            );
          }
          return;
        case 'math':
          final text = node.plain.isEmpty
              ? node.attrs['alttext'] ?? ''
              : node.plain;
          out.write(_apart(escapeProse(text, lineStarts: false)));
          return;
        // A link inside a link stays its text.
        case 'a' when !_inLink:
          final target = node.attrs['href'] ?? '';
          if (_notes[target] case final note?) {
            // Two notes can point at each other: then the number stays.
            if (_openNotes.length < 2 && _openNotes.add(note)) {
              // The space before a raised number would part it from its word.
              out.write(_footnote(note, node));
              _openNotes.remove(note);
              return;
            }
          } else if (RegExp(r'^(?:https?|mailto):').hasMatch(target)) {
            out.write('#link(${typstString(target)})[');
            final outer = out;
            out = StringBuffer();
            _inLink = true;
            inside();
            _inLink = false;
            // A content block starts a line: `[/ x]` would be a term.
            outer.write('${_content('$out')}]$_callEnd');
            out = outer;
            return;
          } else if (target.isNotEmpty) {
            out.write('$_linkOn$target$_linkText');
            final before = out.length;
            _inLink = true;
            inside();
            _inLink = false;
            // An empty link leaves nothing to click.
            if (out.length == before) {
              final kept = '$out'.substring(
                0,
                before - '$_linkOn$target$_linkText'.length,
              );
              out = StringBuffer(kept);
              return;
            }
            out.write(_linkOff);
            return;
          }
      }
      final italic = !em && _isItalic(node), heavy = !bold && _isBold(node);
      if (_blockTags.contains(node.tag) && out.isNotEmpty) out.write(' ');
      if (italic) out.write(_emOn);
      if (heavy) out.write(_boldOn);
      inside(em_: italic, bold_: heavy);
      if (heavy) out.write(_boldOff);
      if (italic) out.write(_emOff);
    }

    for (final node in nodes) {
      write(node, false, flat);
    }
    return _finish('$out');
  }

  /// With a slash before it, from another element, [text] would be a comment.
  static String _apart(String text) => text.startsWith('/') ? '\\$text' : text;

  /// Puts emphasis marks right at the words and makes every line start text.
  static String _finish(String text) {
    var out = text;
    for (final (on, off) in const [(_emOn, _emOff), (_boldOn, _boldOff)]) {
      out = out.replaceAllMapped(RegExp('$off( +)$on'), (m) => m[1]!);
      out = out.replaceAll('$off$on', '');
    }
    // Spaces and line breaks move out of the marks.
    final space = r'(?: |\\\n)+';
    for (var before = ''; before != out;) {
      before = out;
      out = out
          .replaceAllMapped(
            RegExp('([$_emOn$_boldOn])($space)'),
            (m) => '${m[2]}${m[1]}',
          )
          .replaceAllMapped(
            RegExp('($space)([$_emOff$_boldOff])'),
            (m) => '${m[2]}${m[1]}',
          )
          .replaceAll('$_emOn$_emOff', '')
          .replaceAll('$_boldOn$_boldOff', '');
    }
    out = out
        .replaceAll(RegExp(' {2,}'), ' ')
        .replaceAll(RegExp(r'(?: *\\\n *)+'), ' \\\n')
        .replaceAll(RegExp(r'^(?:\s|\\\n)+|(?:\s|(?<=^|\s)\\\n)+$'), '')
        // A lone one is a line break; `\\` at the end is a backslash.
        .replaceAll(RegExp(r'(?<=^|\s)\\$'), '')
        .trimRight();
    out = _emphasis(out, _emOn, _emOff, '_', 'emph');
    out = _emphasis(out, _boldOn, _boldOff, '*', 'strong');
    out = escapeProseLines(out);
    // A link's text can start the line too.
    out = out.replaceAllMapped(
      RegExp('^($_linkOn[^$_linkText\n]*$_linkText)(.*)\$', multiLine: true),
      (m) => '${m[1]}${escapeProseLines(m[2]!)}',
    );
    return out;
  }

  static String _emphasis(
    String text,
    String on,
    String off,
    String mark,
    String call,
  ) {
    final word = RegExp(r'[\p{L}\p{N}]', unicode: true);
    return text.replaceAllMapped(RegExp('$on([^$on$off]*)$off'), (m) {
      final inner = m[1]!;
      final before = _shown(text.substring(0, m.start));
      final after = _shown(text.substring(m.end));
      final within = _shown(inner);
      // Inside a word the short mark is a plain character.
      final tight =
          before.isNotEmpty && word.hasMatch(before[before.length - 1]) ||
          after.isNotEmpty && (word.hasMatch(after[0]) || after[0] == '/') ||
          // `*/` and `/*` are comment marks.
          before.endsWith('/') ||
          within.startsWith('/') ||
          within.startsWith(r'\/') ||
          within.endsWith('/');
      return tight
          // A content block starts a line: `[/ x]` would be a term.
          ? '#$call[${_content(inner)}]$_callEnd'
          : '$mark$inner$mark';
    });
  }
}

/// [text] for between `[` and `]`, which starts a line: `[ / x]` would be a
/// term.
String _content(String text) {
  final from = text.length - text.trimLeft().length;
  return text.substring(0, from) + escapeProseLines(text.substring(from));
}

/// The type Typst shows [bytes] as; null also for a cut or damaged picture,
/// which would stop its page from compiling.
String? pictureType(Uint8List bytes) {
  bool starts(List<int> magic, [int at = 0]) =>
      bytes.length > at + magic.length &&
      [
        for (var i = 0; i < magic.length; i++) i,
      ].every((i) => bytes[at + i] == magic[i]);
  if (starts([0x89, 0x50, 0x4E, 0x47])) return _wholePng(bytes) ? 'png' : null;
  if (starts([0xFF, 0xD8, 0xFF])) return _wholeJpg(bytes) ? 'jpg' : null;
  if (starts([0x47, 0x49, 0x46, 0x38])) return _wholeGif(bytes) ? 'gif' : null;
  if (starts([0x52, 0x49, 0x46, 0x46]) && starts([0x57, 0x45, 0x42, 0x50], 8)) {
    final size = ByteData.sublistView(bytes).getUint32(4, Endian.little);
    return size > 4 && bytes.length >= size + 8 ? 'webp' : null;
  }
  final text = String.fromCharCodes(bytes.take(1000));
  if (!text.contains('<svg')) return null;
  try {
    final svg = XmlDocument.parse(utf8.decode(bytes, allowMalformed: true));
    // A picture it names by file is looked for beside it, and isn't there.
    final linked = svg.descendantElements.any(
      (element) =>
          element.name.local == 'image' &&
          element.attributes.any(
            (a) => a.name.local == 'href' && !a.value.startsWith('data:'),
          ),
    );
    return svg.rootElement.name.local == 'svg' && !linked ? 'svg' : null;
  } on XmlException {
    return null;
  }
}

/// Every needed chunk is there, to the end, with its checksum.
bool _wholePng(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  var pixels = false;
  for (var at = 8; at + 8 <= bytes.length;) {
    final length = data.getUint32(at);
    final name = String.fromCharCodes(bytes, at + 4, at + 8);
    if (name == 'IEND') return pixels;
    final end = at + 8 + length;
    if (end + 4 > bytes.length) return false;
    if (name == 'IHDR' &&
        (length < 13 ||
            data.getUint32(at + 8) == 0 ||
            data.getUint32(at + 12) == 0)) {
      return false;
    }
    pixels |= name == 'IDAT';
    // Chunks with a capital are the ones a reader must understand.
    if (bytes[at + 4] & 0x20 == 0 &&
        getCrc32(Uint8List.sublistView(bytes, at + 4, end)) !=
            data.getUint32(end)) {
      return false;
    }
    at = end + 4;
  }
  return false;
}

/// The header reaches the picture's data, and that reaches its end mark.
bool _wholeJpg(Uint8List bytes) {
  var size = false;
  for (var at = 2; at + 4 <= bytes.length && bytes[at] == 0xFF;) {
    final marker = bytes[at + 1];
    if (marker == 0xFF) {
      at++;
      continue;
    }
    if (marker == 0xDA) {
      if (!size) return false;
      // Some cameras write more after the end.
      final data = at + 2 + (bytes[at + 2] << 8 | bytes[at + 3]);
      for (var end = bytes.length - 2; end > data; end--) {
        if (bytes[end] == 0xFF && bytes[end + 1] == 0xD9) return true;
      }
      return false;
    }
    size |=
        marker >= 0xC0 &&
        marker <= 0xCF &&
        !const {0xC4, 0xC8, 0xCC}.contains(marker);
    final length = bytes[at + 2] << 8 | bytes[at + 3];
    if (length < 2) return false;
    at += 2 + length;
  }
  return false;
}

/// The first picture's blocks reach their end.
bool _wholeGif(Uint8List bytes) {
  if (bytes.length < 13) return false;
  int table(int flags) => flags & 0x80 == 0 ? 0 : 3 << (flags & 7) + 1;
  var at = 13 + table(bytes[10]);
  while (at < bytes.length) {
    final block = bytes[at];
    if (block == 0x21) {
      at += 2;
    } else if (block == 0x2C && at + 10 <= bytes.length) {
      at += 11 + table(bytes[at + 9]);
    } else {
      return false;
    }
    while (at < bytes.length && bytes[at] != 0) {
      at += bytes[at] + 1;
    }
    if (at >= bytes.length) return false;
    at++;
    if (block == 0x2C) return true;
  }
  return false;
}

int? _pictureHeight(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  switch (pictureType(bytes)) {
    case 'png' when bytes.length > 24:
      return data.getUint32(20);
    case 'gif' when bytes.length > 10:
      return data.getUint16(8, Endian.little);
    case 'jpg':
      var at = 2;
      while (at + 9 < bytes.length && bytes[at] == 0xFF) {
        final marker = bytes[at + 1];
        if (marker >= 0xC0 &&
            marker <= 0xCF &&
            !const {0xC4, 0xC8, 0xCC}.contains(marker)) {
          return data.getUint16(at + 5);
        }
        at += 2 + data.getUint16(at + 2);
      }
  }
  return null;
}

// Chapters.

String _fold(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

List<String> _words(String text) => [
  for (final word in text.split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)))
    if (word.isNotEmpty) word.toLowerCase(),
];

/// Whether [heading] stands in [title] as whole words. They are used up: a
/// section called "1" under "Chapter 1" is a heading of its own.
bool _takeWords(List<String> title, List<String> heading) {
  if (heading.isEmpty) return true;
  if (heading.join() == title.join()) {
    title.clear();
    return true;
  }
  for (var at = 0; at + heading.length <= title.length; at++) {
    if ([
      for (var i = 0; i < heading.length; i++) title[at + i] == heading[i],
    ].every((same) => same)) {
      title.removeRange(at, at + heading.length);
      return true;
    }
  }
  return false;
}

final _contentsName = RegExp(
  r'^(?:(?:table of )?contents|índice|sumário|содержание|оглавление)$',
  caseSensitive: false,
);

/// Whether most of [text] is links to places in the book.
bool _isContents(String text) {
  var links = 0, linked = 0;
  for (final match in RegExp(
    '$_linkText([^$_linkOff]*)$_linkOff',
  ).allMatches(text)) {
    links++;
    linked += match[1]!.length;
  }
  final shown = text.replaceAll(RegExp('$_linkOn[^$_linkText]*'), '');
  return links > 2 && linked > shown.length * 0.6;
}

int? _level(_Block block) => block.level == 0 ? null : block.level;

/// [text] in the letters Unicode has for small digits, which read well
/// everywhere; null when it is more than a number.
String? _smallDigits(String text, {required bool below}) {
  const plain = '0123456789+-−()';
  final small = below ? '₀₁₂₃₄₅₆₇₈₉₊₋₋₍₎' : '⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁻⁽⁾';
  if (!RegExp(r'^[0-9+\-−()]*[0-9][0-9+\-−()]*$').hasMatch(text)) {
    return null;
  }
  return [for (final sign in text.split('')) small[plain.indexOf(sign)]].join();
}

class _Cut {
  _Cut(this.start, this.title, this.depth);

  final int start, depth;
  final String title;
}

List<({String title, BookChapter? chapter})> _chapters(
  BookSource book,
  String id,
  _Writer writer,
) {
  final blocks = writer.blocks;
  if (blocks.isEmpty) throw const BookProblem('This file has no text');
  final starts = <String, int>{};
  for (final (at, block) in blocks.indexed) {
    for (final place in block.places) {
      starts.putIfAbsent(place, () => at);
    }
  }
  // Characters before each block.
  final before = [0];
  for (final block in blocks) {
    before.add(before.last + block.typst.length);
  }
  int size(int from, int to) => before[to] - before[from];

  /// Cuts at the highest headings between [from] and [to], if there are any.
  List<_Cut> atHeadings(int from, int to) {
    final counts = List.filled(7, 0);
    for (var i = from + 1; i < to; i++) {
      counts[blocks[i].level]++;
    }
    for (var level = 1; level < 7; level++) {
      if (counts[level] == 0) continue;
      return [
        for (var i = from; i < to; i++)
          if (blocks[i].level == level) _Cut(i, blocks[i].title, 1),
      ];
    }
    return const [];
  }

  // From the table of contents.
  final listed = [
    for (final entry in book.toc)
      if ((starts[entry.target] ?? starts[entry.target.split('#').first])
          case final at?)
        if (oneLine(entry.title) case final title when title.isNotEmpty)
          _Cut(at, title, entry.depth),
  ];
  final top = listed.fold(9, (a, cut) => cut.depth < a ? cut.depth : a);
  var cuts = <_Cut>[];
  for (final (at, cut) in listed.indexed) {
    if (cut.depth > top + 1) continue;
    if (cut.depth == top + 1) {
      final parent = listed
          .sublist(0, at)
          .lastIndexWhere((c) => c.depth == top);
      if (parent < 0) continue;
      var next = listed.indexWhere((c) => c.depth == top, at);
      if (next < 0) next = listed.length;
      final all = size(
        listed[parent].start,
        next < listed.length ? listed[next].start : blocks.length,
      );
      final below = listed
          .sublist(parent, next)
          .where((c) => c.depth == top + 1)
          .length;
      // The chapters of a part get pages; the sections of a chapter don't.
      if (all < _splitPartChars || all < below * _minChapterChars) continue;
    }
    if (cuts.isNotEmpty && cut.start <= cuts.last.start) continue;
    cuts.add(cut);
  }
  if (cuts.length < 2 && size(0, blocks.length) > _splitPartChars) {
    final found = atHeadings(0, blocks.length);
    if (found.length > cuts.length) cuts = found;
  }
  // A flat list that names every section: only the highest ones are chapters.
  if (cuts.length > 30 &&
      size(0, blocks.length) < cuts.length * _minChapterChars) {
    final levels = [for (final cut in cuts) ?_level(blocks[cut.start])]..sort();
    final chapters = [
      for (final cut in cuts)
        if (levels.isNotEmpty && blocks[cut.start].level == levels.first) cut,
    ];
    if (chapters.length > 1 && chapters.length < cuts.length) {
      cuts = chapters;
    } else {
      final kept = <_Cut>[];
      for (final cut in cuts) {
        if (kept.isEmpty ||
            size(kept.last.start, cut.start) >= _minChapterChars) {
          kept.add(cut);
        }
      }
      cuts = kept;
    }
  }
  if (cuts.isEmpty) cuts = [_Cut(0, book.title, 0)];
  if (cuts.first.start > 0) cuts.insert(0, _Cut(0, '', 0));

  // Long chapters in parts.
  final parts = <({int start, int end, String title})>[];
  for (final (at, cut) in cuts.indexed) {
    final end = at + 1 < cuts.length ? cuts[at + 1].start : blocks.length;
    if (size(cut.start, end) <= _maxChars) {
      parts.add((start: cut.start, end: end, title: cut.title));
      continue;
    }
    final inner = {for (final c in atHeadings(cut.start, end)) c.start};
    var from = cut.start, number = 1;
    var title = cut.title;
    for (var i = cut.start + 1; i < end; i++) {
      final full = size(from, i + 1) > _maxChars;
      final heading = inner.contains(i);
      // At a heading once a fair amount is on the page, else where it is full.
      if (!full && !(heading && size(from, i) > _maxChars ~/ 3)) continue;
      parts.add((start: from, end: i, title: title));
      from = i;
      number++;
      title = heading
          ? '${cut.title.isEmpty ? '' : '${cut.title}: '}${blocks[i].title}'
          : '${cut.title.isEmpty ? book.title : cut.title} ($number)';
    }
    parts.add((start: from, end: end, title: title));
  }

  final kept = <({int start, int end, String title, String id})>[];
  final entries = <({String title, int? part})>[];
  final coverPath = book.cover == null ? null : writer.picture(book.cover!);
  for (final (:start, :end, :title) in parts) {
    var from = start;
    // The title is the page's title, not a heading in it too.
    final folded = _fold(title);
    final words = _words(title);
    while (from < end &&
        blocks[from].title.isNotEmpty &&
        _takeWords(words, _words(blocks[from].title))) {
      from++;
    }
    if (from == start &&
        from < end &&
        _fold(blocks[from].typst.replaceAll(RegExp(r'\\\n'), ' ')) == folded) {
      from++;
    }
    final text = [
      for (var i = from; i < end; i++)
        if (coverPath == null || !blocks[i].typst.contains('/$coverPath"'))
          blocks[i].typst,
    ].join();
    // The book's own list of chapters: the book page has one with links.
    if (text.isNotEmpty && _isContents(text)) continue;
    // A title page says what the book page says.
    if (start == 0 &&
        parts.length > 1 &&
        text.length < 300 &&
        !text.contains('#image(') &&
        // The title stands on a line of its own, not in a sentence.
        blocks
            .sublist(start, end)
            .expand((block) => [block.typst, ...block.typst.split('\n')])
            .any((line) => _fold(line) == _fold(book.title))) {
      continue;
    }
    if (text.isEmpty) {
      if (title.isNotEmpty && start > 0 && !_contentsName.hasMatch(title)) {
        entries.add((title: title, part: null));
      }
      continue;
    }
    // Before the first chapter: the title page and what follows it.
    final heading = blocks
        .sublist(start, end)
        .where((block) => block.title.isNotEmpty)
        .firstOrNull;
    final name = title.isNotEmpty
        ? title
        : heading?.title ?? 'Before the first chapter';
    // A printed list of contents whose lines were left out: only its heading
    // stays.
    if (_contentsName.hasMatch(name.trim()) &&
        blocks
            .sublist(start, end)
            .every((block) => block.title.isNotEmpty || block.typst.isEmpty)) {
      continue;
    }
    entries.add((title: name, part: kept.length));
    kept.add((
      start: from,
      end: end,
      title: name,
      id: '$id-${'${kept.length + 1}'.padLeft(3, '0')}',
    ));
  }
  if (kept.isEmpty) throw const BookProblem('This file has no text');

  String? chapterAt(int block) {
    for (final part in kept.reversed) {
      if (block >= part.start - 3 && block < part.end) return part.id;
    }
    return null;
  }

  String body(({int start, int end, String title, String id}) part) {
    var least = 7;
    for (var i = part.start; i < part.end; i++) {
      final level = blocks[i].level;
      if (level > 0 && level < least) least = level;
    }
    final out = StringBuffer();
    for (var i = part.start; i < part.end; i++) {
      final block = blocks[i];
      if (coverPath != null && block.typst == '#image("/$coverPath")') continue;
      if (out.isNotEmpty) out.write('\n\n');
      if (block.level > 0) {
        out.write('${'=' * (block.level - least + 2).clamp(2, 6)} ');
      }
      out.write(block.typst);
    }
    final linked = '$out'.replaceAllMapped(
      RegExp('$_linkOn([^$_linkText]*)$_linkText([^$_linkOff]*)$_linkOff'),
      (m) {
        final at = starts[m[1]!] ?? starts[m[1]!.split('#').first];
        final to = at == null ? null : chapterAt(at);
        return to == null || to == part.id || m[2]!.trim().isEmpty
            ? m[2]!
            : '#$helperName.ref-note(${typstString(to)})'
                  '[${_content(m[2]!)}]$_callEnd';
      },
    );
    // `#emph[a](b)` would be a call with (b) and `#emph[a].b` a field.
    return linked.replaceAllMapped(
      RegExp('$_callEnd(?=(\\(|\\.[\\p{L}_]|))', unicode: true),
      (m) => m[1]!.isEmpty ? '' : r'\',
    );
  }

  final chapters = [
    for (final part in kept) BookChapter(part.id, part.title, body(part)),
  ];
  return [
    for (final (:title, :part) in entries)
      (title: title, chapter: part == null ? null : chapters[part]),
  ];
}
