import 'package:test/test.dart';
import 'package:anthorum_core/safe_file_name.dart';

void main() {
  // `: ` (colon + space) becomes ` - `; any other `\\ / : * ? " < > |` or
  // control char becomes `-`; then trailing dots, spaces and dashes are
  // trimmed; Windows reserved names (CON PRN AUX NUL COM1-9 LPT1-9, any case,
  // also with an extension) get `_` appended; empty result -> `untitled`.
  group('safeNoteFileName', () {
    final cases = <(String, String)>[
      ('Fake 3D: Объяснение', 'Fake 3D - Объяснение'),
      ('a/b', 'a-b'),
      (r'a\b', 'a-b'),
      ('a*b', 'a-b'),
      ('what?', 'what'),
      ('x.', 'x'),
      ('x ', 'x'),
      ('CON', 'CON_'),
      ('nul.txt', 'nul.txt_'),
      ('', 'untitled'),
      ('   ', 'untitled'),
      ('a<b>c|d"e', 'a-b-c-d-e'),
      ('Привет мир', 'Привет мир'),
    ];

    for (final (title, expected) in cases) {
      test('$title becomes $expected', () {
        expect(safeNoteFileName(title), expected);
      });
    }
  });

  test('windowsNameProblem says what to change in the name', () {
    for (final (path, said) in [
      ('notes/ok.typ', null),
      ('notes/What: a plan?.typ', 'Windows does not allow : ? in a name'),
      (
        'notes/a\nb.typ',
        'Windows does not allow an invisible character in a name',
      ),
      ('notes/x./y.typ', 'Windows does not allow a dot at the end'),
      ('notes/x /y.typ', 'Windows does not allow a space at the end'),
      ('Aux.txt', 'Windows keeps the name Aux for itself'),
    ]) {
      expect(windowsNameProblem(path), said, reason: path);
    }
  });

  group('windowsInvalidPath', () {
    test('detects invalid characters in any path segment', () {
      expect(windowsInvalidPath('notes/a: b.typ'), isTrue);
      expect(windowsInvalidPath('notes/ok.typ'), isFalse);
      expect(windowsInvalidPath('aux.txt'), isTrue);
      expect(windowsInvalidPath('notes/x./y.typ'), isTrue);
      expect(windowsInvalidPath('notes/Привет.typ'), isFalse);
    });
  });
}
