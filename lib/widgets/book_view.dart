/// An e-book as text to read, straight from the file: nothing is turned into
/// pages and nothing is written (NU.3).
library;

import 'package:anthorum_core/book_import.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:material_ui/material_ui.dart';

/// One paragraph, heading or picture.
typedef BookBlock = ({
  List<InlineSpan> spans,
  int level,
  bool quoted,
  String? picture,
});

const _blocks = {
  'address', 'article', 'aside', 'blockquote', 'body', 'center', 'dd', 'div', //
  'dl', 'dt', 'figcaption', 'figure', 'footer', 'form', 'h1', 'h2', 'h3', 'h4',
  'h5', 'h6', 'header', 'hr', 'li', 'main', 'nav', 'ol', 'p', 'pre', 'section',
  'table', 'tbody', 'tfoot', 'thead', 'tr', 'ul',
};

/// The text of [book] in reading order.
List<BookBlock> bookBlocks(BookSource book) {
  final out = <BookBlock>[];
  var spans = <InlineSpan>[];
  var level = 0, quoted = false;
  var mark = '';

  void flush() {
    if (spans.isNotEmpty) {
      out.add((spans: spans, level: level, quoted: quoted, picture: null));
    }
    spans = [];
  }

  void walk(BookNode node, TextStyle style, bool raw, int depth) {
    // A book nested deeper than any real one is not followed down.
    if (depth > 200) return;
    if (node.isText) {
      var text = node.text.replaceAll('\u00AD', '');
      if (!raw) {
        text = text.replaceAll(bookSpace, ' ');
        final last = spans.isEmpty ? '' : (spans.last as TextSpan).text ?? '';
        if (spans.isEmpty || last.endsWith(' ') || last.endsWith('\n')) {
          text = text.replaceFirst(RegExp('^ '), '');
        }
      }
      if (text.isEmpty) return;
      if (spans.isEmpty && mark.isNotEmpty) {
        spans.add(TextSpan(text: mark));
        mark = '';
      }
      spans.add(TextSpan(text: text, style: style));
      return;
    }
    final classes = (node.attrs['class'] ?? '').split(' ').toSet();
    if (const {'head', 'script', 'style'}.contains(node.tag) ||
        classes.any(book.hidden.contains)) {
      return;
    }
    if (node.tag == 'br') {
      if (spans.isNotEmpty) spans.add(const TextSpan(text: '\n'));
      return;
    }
    if (node.tag == 'img' || node.tag == 'image') {
      final key = node.attrs['src'] ?? node.attrs['href'];
      if (key != null && book.pictures.containsKey(key)) {
        flush();
        out.add((spans: const [], level: 0, quoted: quoted, picture: key));
      }
      return;
    }
    var next = style;
    if (const {'em', 'i', 'cite', 'dfn'}.contains(node.tag) ||
        classes.any(book.italic.contains)) {
      next = next.copyWith(fontStyle: FontStyle.italic);
    }
    if (const {'b', 'strong', 'th'}.contains(node.tag) ||
        classes.any(book.bold.contains)) {
      next = next.copyWith(fontWeight: FontWeight.bold);
    }
    final block = _blocks.contains(node.tag);
    final (wasLevel, wasQuoted) = (level, quoted);
    if (block) {
      flush();
      if (node.tag.length == 2 && node.tag.startsWith('h')) {
        level = int.tryParse(node.tag.substring(1)) ?? level;
      }
      if (node.tag == 'blockquote') quoted = true;
      if (node.tag == 'li') mark = '•  ';
    }
    if ((node.tag == 'td' || node.tag == 'th') && spans.isNotEmpty) {
      spans.add(const TextSpan(text: '   '));
    }
    for (final child in node.children) {
      walk(child, next, raw || node.tag == 'pre', depth + 1);
    }
    if (block) {
      flush();
      level = wasLevel;
      quoted = wasQuoted;
    }
  }

  for (final doc in book.docs) {
    walk(doc.body, const TextStyle(), false, 0);
    flush();
  }
  return out;
}

class BookView extends StatefulWidget {
  const BookView({super.key, required this.book});

  final BookSource book;

  @override
  State<BookView> createState() => _BookViewState();
}

class _BookViewState extends State<BookView> {
  late final _text = bookBlocks(widget.book);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return SelectionArea(
      child: ListView.builder(
        padding: const EdgeInsets.all(kSpace16),
        itemCount: _text.length,
        itemBuilder: (context, at) {
          final block = _text[at];
          final child = block.picture == null
              ? Text.rich(
                  TextSpan(children: block.spans),
                  style: switch (block.level) {
                    0 => theme.bodyLarge,
                    1 => theme.headlineSmall,
                    2 => theme.titleLarge,
                    _ => theme.titleMedium,
                  },
                )
              : Image.memory(
                  widget.book.pictures[block.picture]!,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                );
          return Padding(
            padding: EdgeInsets.only(
              left: block.quoted ? kSpace16 : 0,
              bottom: kSpace12,
            ),
            child: child,
          );
        },
      ),
    );
  }
}
