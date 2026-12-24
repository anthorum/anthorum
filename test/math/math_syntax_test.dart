import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/rich_editor/math_syntax.dart';
import 'package:flutter_test/flutter_test.dart';

import 'hard_formulas.dart';

/// The note after typing [typed] at the end of the text [after].
String _typeAfter(String source, String after, String typed) {
  final errors = <Object>[];
  final c = AnthorumEditingController(
    source: source,
    onSourceChanged: (_) {},
    onError: errors.add,
    onProtectedTap: (_) {},
  );
  addTearDown(c.dispose);
  final at = c.text.indexOf(after) + after.length;
  c.value = c.value.copyWith(text: c.text.replaceRange(at, at, typed));
  expect(errors, isEmpty);
  return c.document.toSource();
}

void main() {
  for (final MapEntry(key: name, value: formula) in hardFormulas.entries) {
    test('$name: an edit beside the formula leaves it as written', () {
      final inline = !isDisplayMath(formula);
      final source = inline
          ? 'Before $formula and after.\n'
          : 'Before\n\n$formula\n\nand after.\n';
      final document = AnthorumDocument.parse(source);
      expect(document.toSource(), source);
      expect(document.blocks.length, inline ? 1 : 3);
      final edited = _typeAfter(source, 'after', ' it');
      expect(edited, contains(formula));
      expect(edited, contains('after it.'));
      expect(_typeAfter(source, 'Before', ' this'), contains(formula));
    });

    test('$name: no blank line around it is needed', () {
      final source = 'Before\n$formula\nand after.\n';
      expect(_typeAfter(source, 'after', ' it'), contains(formula));
      expect(_typeAfter(source, 'Before', ' this'), contains(formula));
    });
  }

  test('an index is no italic, a product no bold', () {
    const source = r'Take $a_1 + b_1$ and $x*y*z$, then *go*.';
    final parts = AnthorumDocument.parse(source).blocks.single.parts;
    expect(
      [
        for (final p in parts)
          if (p.isAtom) p.source,
      ],
      [r'$a_1 + b_1$', r'$x*y*z$'],
    );
    expect(parts.any((p) => p.style.italic), isFalse);
  });

  test('emphasis and brackets around a formula find their own end', () {
    for (final source in [
      r'So _see $x_1$ there_ now.',
      r'So #strong[on $[0, 1)$ only] now.',
      r'So #footnote[on $(0, 1]$ only] now.',
    ]) {
      expect(_typeAfter(source, 'now', ' x'), contains(r'$'));
      expect(AnthorumDocument.parse(source).blocks.single.isProtected, isFalse);
    }
    expect(
      _typeAfter(r'So _see $x_1$ there_ now.', 'now', 'x'),
      contains(r'$x_1$'),
    );
  });

  test('a line in a formula is no heading and no list', () {
    const source = 'Text \$ a\n= b\n+ c_1 - d_1\n- e\$ on.\n\nNext';
    final document = AnthorumDocument.parse(source);
    expect(document.blocks.map((b) => b.style), [
      AnthorumBlockStyle.paragraph,
      AnthorumBlockStyle.paragraph,
    ]);
    expect(_typeAfter(source, 'on', 'e'), source.replaceFirst('on.', 'one.'));
  });

  test('a list item keeps a formula over two lines', () {
    const source = '- one \$a\n+ b_1\$ here\n- two';
    expect(_typeAfter(source, 'two', 's'), '- one \$a\n+ b_1\$ here\n- twos');
  });

  test('a formula left alone on its line stays a formula', () {
    const source = 'First line\n\$x_1\$ more\nLast line';
    final errors = <Object>[];
    final c = AnthorumEditingController(
      source: source,
      onSourceChanged: (_) {},
      onError: errors.add,
      onProtectedTap: (_) {},
    );
    addTearDown(c.dispose);
    c.value = c.value.copyWith(text: c.text.replaceFirst(' more', ''));
    expect(errors, isEmpty);
    expect(c.document.toSource(), 'First line\n\$x_1\$\nLast line');
  });

  test('money, a lone dollar and code are no formulas', () {
    expect(mathSpans(r'It costs \$5 and \$6.'), isEmpty);
    expect(mathSpans('It costs 5\$.\n\nAnd 6\$ too.'), isEmpty);
    expect(mathSpans(r'Run `echo $HOME $PATH` now.'), isEmpty);
    expect(mathSpans(r'$$x$$'), isEmpty);
    const source = 'Lone \$ here.\n\n\$ and here\n\nplain';
    expect(AnthorumDocument.parse(source).toSource(), source);
    expect(
      AnthorumDocument.parse(source).blocks.every((b) => !b.isProtected),
      isTrue,
    );
  });

  test('two formulas on a line are a sentence, not one equation', () {
    final blocks = parseControlledTypst(r'$a$ and $b$').blocks;
    expect(blocks.single.kind, ControlledBlockKind.paragraph);
    expect(_typeAfter(r'$a$ and $b$', 'and', 'x'), r'$a$ andx $b$');
  });

  test('a preview names the formula without dollars and label', () {
    final block = parseControlledTypst('\$ a \\\n  = b \$ <eq>').blocks.single;
    expect(controlledBlockPreview(block), r'a \ = b');
  });
}
