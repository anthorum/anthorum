import 'package:anthorum/rich_editor.dart';
import 'package:flutter/widgets.dart' show TextEditingValue, TextSelection;
import 'package:flutter_test/flutter_test.dart';

/// The page after typing [typed] at the end of its first line.
String _afterTyping(String source, [String typed = '!']) {
  var saved = source;
  final errors = <Object>[];
  final controller = AnthorumEditingController(
    source: source,
    onSourceChanged: (value) => saved = value,
    onError: errors.add,
    onProtectedTap: (_) {},
  );
  addTearDown(controller.dispose);
  final text = controller.text;
  final line = text.indexOf('\n');
  final at = line < 0 ? text.length : line;
  controller.value = TextEditingValue(
    text: text.replaceRange(at, at, typed),
    selection: TextSelection.collapsed(offset: at + typed.length),
  );
  expect(errors, isEmpty, reason: source);
  return saved;
}

String _visible(String source) => AnthorumDocument.parse(source).visibleText;

void main() {
  test('_ and * inside a word are part of the word, as in Typst', () {
    expect(_visible('Open file_name_x now'), 'Open file_name_x now');
    expect(_visible('2*3*4 is 24'), '2*3*4 is 24');
    expect(_visible('слово_и_слово'), 'слово_и_слово');
    // Around words they are still marks, also with one inside.
    final parts = AnthorumDocument.parse('_my_file_ and *bold*').blocks.single;
    expect(parts.visibleText, 'my_file and bold');
    expect(parts.parts.first.style.italic, isTrue);
    expect(parts.parts.last.style.bold, isTrue);
    // Chinese is written without spaces: Typst has no words there.
    expect(_visible('中_文_字'), '中文字');
  });

  test('an edit keeps every _ and * of the line', () {
    expect(
      _visible(_afterTyping('Open file_name_x and 2*3*4')),
      'Open file_name_x and 2*3*4!',
    );
  });

  test('a web address stays as it is', () {
    const source =
        'See https://example.org/_a_/b_c?x=*1*&u=~me and *this*';
    expect(
      _visible(source),
      'See https://example.org/_a_/b_c?x=*1*&u=~me and this',
    );
    expect(
      _afterTyping(source),
      'See https://example.org/_a_/b_c?x=*1*&u=~me and '
      '#strong[this]!',
    );
    // The mark around an address, or right after it, is a mark.
    expect(_visible('*https://example.org/a*'), 'https://example.org/a');
    expect(_visible('https://example.org/#strong[b]'), 'https://example.org/b');
    expect(_visible('(https://example.org)_b_'), '(https://example.org)b');
  });

  test('an address written with escapes loses nothing', () {
    const source = r'See https:\/\/example.org/\_a\_/b';
    expect(_visible(source), 'See https://example.org/_a_/b');
    expect(_afterTyping(source), '$source!');
  });

  for (final (name, source) in [
    ('tilde', r'about \~5 and a~b'),
    ('slashes', r'a \/\/ b'),
    ('line break', 'one\n two \\\nthree'),
    ('dash and dot', r'1\. \- \+ \= \"x\"'),
    ('code point', r'long \u{2014} dash \u{1F600}'),
    ('bad code point', r'bad \u{D800} \u{zz}'),
    ('label', 'A place <my_label.2> here'),
    ('marks', r'\#a \[b\] \$5 \*c\* \_d\_ \@e \`f\` \<g\\'),
  ]) {
    test('$name: the way it was written stays after an edit', () {
      // Typed in the middle, so that the text around it is what is compared.
      final at = source.indexOf('\n') < 0
          ? source.length
          : source.indexOf('\n');
      expect(_afterTyping(source), source.replaceRange(at, at, '!'));
    });
  }

  test('code points and labels show what they are', () {
    expect(_visible(r'a \u{2014} b'), 'a — b');
    expect(_visible('A place <my_label> here'), 'A place <my_label> here');
  });

  test('a line break at the end of the page', () {
    const source = 'first\nlast \\';
    expect(_afterTyping(source), 'first!\nlast \\');
    // Typed after it, it is a character like any other.
    expect(_visible(_afterTyping(r'last \', 'x')), r'last \x');
  });

  test('a label that is no longer one is plain text', () {
    final document = AnthorumDocument.parse('see <a_b> now');
    document.replace(8, 9, ' '); // `>`
    expect(_visible(document.toSource()), document.visibleText);
  });

  test('text pasted after an escape is not written with it', () {
    final document = AnthorumDocument.parse(r'a \~ b');
    document.replace(3, 3, r'x~_y_ ');
    expect(document.visibleText, 'a ~x~_y_  b');
    expect(_visible(document.toSource()), document.visibleText);
  });

  test('bold around an escape is one bold', () {
    const source = r'#strong[a \~ b] c';
    expect(_afterTyping(source), '$source!');
  });

  // Parse, touch every block, write: nothing on the page may change its
  // letters, and what was escaped stays escaped.
  test('round trip of mixed pages', () {
    for (final source in [
      '= Day_one_x\n\nfile_a_b \\\nnext \\~ line\n\n- one_two_three\n- \\/\\/ x',
      '+ a*b*c\n+ https://example.org/a_b_c\n\nlast \\- one',
      r'Tom \& Ann <here>'
          '\n\n'
          r'x\~y\~z',
    ]) {
      expect(AnthorumDocument.parse(source).toSource(), source);
      final touched = AnthorumDocument.parse(source);
      for (final block in touched.blocks) {
        block.dirty = true;
      }
      final written = touched.toSource();
      expect(_visible(written), touched.visibleText, reason: source);
      for (final escape in RegExp(r'\\[~/&\n-]').allMatches(source)) {
        expect(written, contains(escape[0]), reason: source);
      }
    }
  });
}
