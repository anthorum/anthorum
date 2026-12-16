import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';

void main() {
  group('AnthorumWindowController unit boundaries', () {
    final long = '${'a' * 50} ${'b' * 100} ${'c' * 50}';

    test('softBreaks splits the long line at the last space', () {
      expect(AnthorumWindowController.softBreaks(long, 0, long.length), [152]);
    });

    test('unitStart and unitEnd on the long line', () {
      expect(AnthorumWindowController.unitStart(long, 160), 152);
      expect(AnthorumWindowController.unitStart(long, 151), 0);
      expect(AnthorumWindowController.unitEnd(long, 0), 152);
      expect(AnthorumWindowController.unitEnd(long, 152), long.length);
    });

    test('unitStart and unitEnd around a newline', () {
      final t = 'ab\ncd';
      expect(AnthorumWindowController.unitStart(t, 3), 3);
      expect(AnthorumWindowController.unitStart(t, 2), 0);
      expect(AnthorumWindowController.unitEnd(t, 0), 2);
      expect(AnthorumWindowController.unitEnd(t, 3), 5);
    });

    test('offsets clamp to the text', () {
      expect(AnthorumWindowController.unitStart(long, -5), 0);
      expect(AnthorumWindowController.unitEnd(long, 999), long.length);
    });

    test('empty text', () {
      expect(AnthorumWindowController.unitStart('', 0), 0);
      expect(AnthorumWindowController.unitEnd('', 0), 0);
      expect(AnthorumWindowController.softBreaks('', 0, 0), isEmpty);
    });
  });
}
