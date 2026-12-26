import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  const tree = SizeTree(
    'project',
    'bytes',
    SizeNode(
      'project',
      'folder',
      111,
      children: [
        SizeNode('small.txt', 'file', 1),
        SizeNode(
          'build',
          'folder',
          60,
          flag: 'build',
          children: [SizeNode('old', 'folder', 60, flag: 'cache')],
        ),
        SizeNode(
          'src',
          'folder',
          45,
          children: [
            SizeNode('a.dart', 'file', 40),
            SizeNode('.DS_Store', 'file', 5, flag: 'trash', why: 'Finder file'),
          ],
        ),
        SizeNode('notes.md', 'file', 5),
      ],
    ),
  );

  test('flagged nodes come largest first and are not counted twice', () {
    expect(
      [for (final f in tree.flagged) (f.path, f.node.size)],
      [('build', 60), ('src/.DS_Store', 5)],
    );
  });

  test('trimming sums the small ones and keeps the flagged ones', () {
    final root = tree.root.trimmed(1);
    expect(
      [for (final c in root.children) (c.name, c.size)],
      [('build', 60), ('src', 45), ('2 more', 6)],
    );
    expect(root.children[1].children.map((c) => c.name), [
      'a.dart',
      '.DS_Store',
    ]);
    expect(root.children.fold(0, (sum, c) => sum + c.size), root.size);
  });

  test('JSON gives the same tree back', () {
    final text = jsonEncode(tree.toJson());
    expect(jsonEncode(SizeTree.fromJson(jsonDecode(text)).toJson()), text);
    expect(() => SizeTree.fromJson({}), throwsFormatException);
  });
}
