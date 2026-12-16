import 'package:test/test.dart';
import 'package:anthorum_core/src/ascii_tree.dart';

List<String> _show(List<AsciiTreeRow>? rows) => [
  for (final r in rows!)
    '${r.depth}|${r.name}|${r.isDir ? 'dir' : 'file'}|${r.comment ?? ''}',
];

void main() {
  test('unicode tree with comments (W67.C-15)', () {
    const text = '''my-skill/
├── SKILL.md            # entry point
├── scripts/
│   ├── run.sh
│   └── lint.sh
└── references/
    └── guide.md''';
    expect(_show(parseAsciiTree(text)), [
      '0|my-skill|dir|',
      '1|SKILL.md|file|entry point',
      '1|scripts|dir|',
      '2|run.sh|file|',
      '2|lint.sh|file|',
      '1|references|dir|',
      '2|guide.md|file|',
    ]);
  });

  test('ASCII variants | and + are trees too', () {
    const text = '''proj/
+-- lib/
|   +-- main.dart
|   +-- util.dart
+-- README.md''';
    expect(_show(parseAsciiTree(text)), [
      '0|proj|dir|',
      '1|lib|dir|',
      '2|main.dart|file|',
      '2|util.dart|file|',
      '1|README.md|file|',
    ]);
  });

  test('ordinary code and a single glyph line are not trees', () {
    expect(parseAsciiTree('void main() {\n  print(1);\n}'), isNull);
    expect(parseAsciiTree('only\n├── one'), isNull);
    expect(parseAsciiTree(''), isNull);
  });
}
