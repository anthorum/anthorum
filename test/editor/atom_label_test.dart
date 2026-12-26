import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';

List<String> _atomLabels(String source) => [
  for (final block in AnthorumDocument.parse(source).blocks)
    for (final part in block.parts)
      if (part.isAtom) part.label!,
];

void main() {
  test('#line is a Divider, never Reference (W67.C-1)', () {
    expect(_atomLabels('Above\n\n#line(length: 100%)\n\nBelow\n'), ['Divider']);
  });

  test('#pagebreak() and #colbreak() are named', () {
    expect(_atomLabels('a #pagebreak() b\n'), ['Page break']);
    expect(_atomLabels('a #colbreak() b\n'), ['Column break']);
  });

  test('another unknown call is labelled with its own name', () {
    expect(_atomLabels('a #outline() b\n'), ['#outline']);
  });

  test('bracket bodies still label by their content', () {
    expect(_atomLabels('a #footnote[note text] b\n'), ['note text']);
  });

  test('source is untouched by labelling', () {
    const source = 'a #pagebreak() b #line(length: 100%)\n';
    expect(AnthorumDocument.parse(source).toSource(), source);
  });
}
