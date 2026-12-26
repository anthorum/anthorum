import 'package:test/test.dart';
import 'package:anthorum_core/src/values.dart' show typstLineString;

void main() {
  test('escapes quotes and backslashes', () {
    expect(typstLineString('a"b\\c'), '"a\\"b\\\\c"');
  });

  test('escapes newlines', () {
    expect(typstLineString('a\nb'), '"a\\nb"');
  });

  test('preserves non-ASCII text', () {
    expect(typstLineString('Привет'), '"Привет"');
  });

  test('wraps empty text', () {
    expect(typstLineString(''), '""');
  });

  test('escapes tabs and carriage returns', () {
    expect(typstLineString('\t\r'), '"\\t\\r"');
  });
}
