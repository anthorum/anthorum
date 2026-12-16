import 'package:test/test.dart';
import 'package:anthorum_core/scanner.dart';

void main() {
  const metadata =
      '#metadata((id: "thesis-ch01-introduction", title: "Introduction", kind: "chapter", project: "thesis")) <tylog-note>';

  for (final (description, directives) in [
    ('bare chapter', ''),
    (
      'chapter with page setup and include',
      '#set page(margin: 2cm)\n#include "x.typ"\n',
    ),
  ]) {
    test(description, () {
      final note = scanNote(
        'notes/chapter.typ',
        '$metadata\n$directives= Introduction\n\nA paragraph.\n',
      );

      expect(note.id, 'thesis-ch01-introduction');
      expect(note.title, 'Introduction');
      expect(note.kind, 'chapter');
      expect(note.project, 'thesis');
    });
  }
}
