import 'package:anthorum_core/src/markdown_typst.dart';
import 'package:test/test.dart';

void main() {
  test('a Markdown table becomes a Typst table', () {
    expect(
      markdownToTypst(
        'Before\n| Name | Value |\n|:-----|------:|\n'
        r'| a \| b | **2** |'
        '\n| one |\n\nAfter',
      ),
      'Before\n#table(\n  columns: 2,\n  table.header([Name], [Value]),\n'
      '  [a | b], [*2*],\n  [one], [],\n)\n\nAfter',
    );
  });

  test('a line with pipes and no rule under it stays text', () {
    expect(markdownToTypst('a | b\nc'), 'a | b\nc');
    expect(markdownToTypst('a | b\n---'), 'a | b\n---');
    expect(markdownToTypst('|\n|'), '|\n|');
  });
}
