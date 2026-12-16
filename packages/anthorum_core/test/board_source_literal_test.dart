import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('escapes quotes and backslashes', () {
    expect(typstStringLiteral('a"b\\c'), '"a\\"b\\\\c"');
  });

  test('escapes newlines', () {
    expect(typstStringLiteral('a\nb'), '"a\\nb"');
  });

  test('preserves non-ASCII text', () {
    expect(typstStringLiteral('Привет'), '"Привет"');
  });

  test('wraps empty text', () {
    expect(typstStringLiteral(''), '""');
  });

  test('escapes tabs and carriage returns', () {
    expect(typstStringLiteral('\t\r'), '"\\t\\r"');
  });
}
