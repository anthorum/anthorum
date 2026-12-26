import 'package:test/test.dart';
import 'package:anthorum_core/enrich.dart';

void main() {
  group('appendAboveAutoBlock', () {
    test('keeps trailing spaces on the last line', () {
      expect(
        appendAboveAutoBlock('= Day\n- a  \n', '- b'),
        '= Day\n- a  \n- b\n',
      );
    });

    test('keeps a trailing tab on the last line', () {
      expect(appendAboveAutoBlock('- a\t\n', '- b'), '- a\t\n- b\n');
    });

    test('keeps trailing spaces before the auto block', () {
      expect(
        appendAboveAutoBlock(
          '- a  \n\n// tylog:auto-entities\n#x\n',
          '- b',
        ),
        '- a  \n- b\n\n// tylog:auto-entities\n#x\n',
      );
    });

    test('collapses several trailing newlines to one', () {
      expect(appendAboveAutoBlock('- a\n\n\n', '- b'), '- a\n- b\n');
    });

    test('adds a newline after a source without one', () {
      expect(appendAboveAutoBlock('- a  ', '- b'), '- a  \n- b\n');
    });

    test('preserves a last line containing only spaces', () {
      expect(appendAboveAutoBlock('- a\n   \n', '- b'), '- a\n   \n- b\n');
    });

    test('normalizes a final CRLF line ending', () {
      expect(appendAboveAutoBlock('- a\r\n', '- b'), '- a\n- b\n');
    });

    test('preserves ordinary lines and the auto block', () {
      expect(appendAboveAutoBlock('= Day\n- a\n', '- b'), '= Day\n- a\n- b\n');
      expect(
        appendAboveAutoBlock('- a\n\n// tylog:auto-entities\n#x\n', '- b'),
        '- a\n- b\n\n// tylog:auto-entities\n#x\n',
      );
    });
  });
}
