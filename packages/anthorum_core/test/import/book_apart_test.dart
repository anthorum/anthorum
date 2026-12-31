import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart' show HighlightedBook;
import 'package:anthorum_core/book_import.dart';
import 'package:test/test.dart';

BookSource _book(String text, {Map<String, Uint8List> pictures = const {}}) =>
    BookSource(
      title: 'Tides',
      docs: [
        (
          name: 'a',
          body: BookNode(
            'body',
            children: [
              BookNode('p', children: [BookNode.text(text)]),
              for (final key in pictures.keys)
                BookNode('img', attrs: {'src': key}),
            ],
          ),
        ),
      ],
      pictures: pictures,
    );

void main() {
  test('two books without an author and one title are two books', () {
    final one = _book('The lamp was lit.'), two = _book('A boat came in.');
    final first = bookPages(one), second = bookPages(two);
    expect(first.id, isNot(second.id));
    expect(bookPages(one).id, first.id);

    final page = first.bookSource(null);
    expect(pagesOnPage(one, first, page)?.id, first.id);
    expect(pagesOnPage(two, second, page), isNull);
    // A page of highlights takes either.
    expect(pagesOnPage(two, second, '= Tides\n'), same(second));
  });

  test('a page imported before keeps its id', () {
    final one = _book('The lamp was lit.');
    final base = HighlightedBook('Tides', '').id;
    final page = bookPages(one, id: base).bookSource(null);
    expect(pagesOnPage(one, bookPages(one), page)?.id, base);
  });

  test('a very large picture is left out and named', () {
    final large = Uint8List(maxBookPictureBytes + 1)
      ..setAll(0, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    final pages = bookPages(_book('Text', pictures: {'img/map.png': large}));
    expect(pages.tooLarge, ['map.png']);
    expect(pages.pictures, isEmpty);
    expect(pages.chapters, hasLength(1));
  });
}
