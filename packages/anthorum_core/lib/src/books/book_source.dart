/// What every book format is read into before it becomes pages: a tree of
/// HTML-like elements in reading order, a table of contents and the pictures.
library;

import 'dart:typed_data';

/// The book can't be read, for a reason to show the reader.
class BookProblem implements Exception {
  const BookProblem(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A larger picture is left out of the pages.
const maxBookPictureBytes = 50 * 1024 * 1024;

/// An element, or a piece of text when [tag] is empty.
class BookNode {
  BookNode(this.tag, {Map<String, String>? attrs, List<BookNode>? children})
    : text = '',
      attrs = attrs ?? {},
      children = children ?? [];

  BookNode.text(this.text) : tag = '', attrs = const {}, children = const [];

  /// Lower case, without a namespace.
  final String tag;
  final String text;

  /// `id`; `href`: a web address, or [BookSource.anchors]' name of a place in
  /// the book; `src`: a key of [BookSource.pictures].
  final Map<String, String> attrs;
  final List<BookNode> children;

  bool get isText => tag.isEmpty;

  String get plain {
    final out = StringBuffer();
    void walk(BookNode node) {
      if (node.isText) out.write(node.text);
      if (node.tag == 'br') out.write(' ');
      node.children.forEach(walk);
    }

    walk(this);
    return oneLine(out.toString());
  }

  Iterable<BookNode> get all sync* {
    yield this;
    for (final child in children) {
      yield* child.all;
    }
  }
}

/// One file of the book. The place `name` is its start, `name#id` an element.
typedef BookDoc = ({String name, BookNode body});

typedef BookTocEntry = ({String title, String target, int depth});

class BookSource {
  BookSource({
    required this.title,
    this.author = '',
    this.language = '',
    required this.docs,
    this.toc = const [],
    this.pictures = const {},
    this.tooLarge = const {},
    this.cover,
    this.italic = const {},
    this.bold = const {},
    this.hidden = const {},
  });

  final String title, author, language;
  final List<BookDoc> docs;
  final List<BookTocEntry> toc;
  final Map<String, Uint8List> pictures;

  /// Pictures the reader did not take into [pictures] because of their size.
  final Set<String> tooLarge;

  /// A key of [pictures].
  final String? cover;

  /// Style classes that make text italic, bold or invisible.
  final Set<String> italic, bold, hidden;

  BookSource withTitle(String title) => BookSource(
    title: title,
    author: author,
    language: language,
    docs: docs,
    toc: toc,
    pictures: pictures,
    tooLarge: tooLarge,
    cover: cover,
    italic: italic,
    bold: bold,
    hidden: hidden,
  );
}

/// Spaces that a line may break at; a no-break space stays. Typst starts a new
/// line at each of the rarer ones too, where a `=` or a `/` would be markup.
final bookSpace = RegExp(r'[ \t\r\n\f\v\u0085\u2028\u2029]+');

String oneLine(String text) => text
    .replaceAll('\u00AD', '')
    .replaceAll(bookSpace, ' ')
    .replaceAll(RegExp(r'^[ \u00A0]+|[ \u00A0]+$'), '');
