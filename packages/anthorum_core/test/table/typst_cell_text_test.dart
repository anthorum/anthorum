import 'package:test/test.dart';
import 'package:anthorum_core/table.dart';

void main() {
  group('typstCellText', () {
    final cases = <(String, String, bool, bool)>[
      ('plain text', 'Estou bem', false, true),
      ('whole-cell bold', '*Item*', true, true),
      ('whole-cell bold with spaces', ' *Item* ', true, true),
      ('escaped asterisk', r'costs 5 \* 2', false, true),
      ('emphasis in a sentence', 'Promised _back_ by Friday', false, false),
      ('underscores inside a word', 'snake_case_name', false, true),
      ('multiple emphasized spans', '*a* and *b*', false, false),
      ('balanced square brackets', 'Всё [отлично]!', false, true),
      ('strong markup', '#strong[Grammar]', false, false),
      ('link markup', '#link("https://example.org")[site]', false, false),
      ('emphasis markup in a sentence', 'see #emph[this] now', false, false),
      ('nested markup', '#strong[a #emph[b]]', false, false),
      ('underline markup', '#underline[x]', false, false),
      ('heading spacing markup', '#h(0pt)+ s', false, false),
      ('text call markup', '#text("Thesis scaffold")', false, false),
      ('math source', r'$x^2$', false, false),
      ('unsupported function source', '#image("a.png")', false, false),
      ('citation source', 'a #cite(<k>) b', false, false),
      ('empty body', '', false, true),
      ('whitespace body', '   ', false, true),
    ];

    for (final (label, body, bold, plain) in cases) {
      test(label, () {
        final result = typstCellText(body);
        expect(
          (result.text, result.bold, result.plain),
          (
            switch (label) {
              'escaped asterisk' => 'costs 5 * 2',
              'whole-cell bold' || 'whole-cell bold with spaces' => 'Item',
              'emphasis in a sentence' => 'Promised back by Friday',
              'multiple emphasized spans' => 'a and b',
              'balanced square brackets' => 'Всё [отлично]!',
              'strong markup' => 'Grammar',
              'link markup' => 'site',
              'text call markup' => 'Thesis scaffold',
              'emphasis markup in a sentence' => 'see this now',
              'nested markup' => 'a b',
              'underline markup' => 'x',
              'heading spacing markup' => '+ s',
              'math source' => r'$x^2$',
              'unsupported function source' => '#image("a.png")',
              'citation source' => 'a #cite(<k>) b',
              'empty body' || 'whitespace body' => '',
              _ => body,
            },
            bold,
            plain,
          ),
        );
      });
    }
  });
}
