// Letters typed on the empty line between two blocks of a page.
import 'package:anthorum/rich_editor.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _table = '#table(columns: 2, [a], [b])';

void main() {
  for (final (above, below) in [
    ('One', 'Two'),
    ('One', _table),
    (_table, 'Two'),
    (_table, _table),
    ('- One', 'Two'),
    ('= One', 'Two'),
    ('One', '#image("shed.png")'),
  ]) {
    test('between $above and $below', () {
      final saved = <String>[];
      final errors = <Object>[];
      final controller = AnthorumEditingController(
        source: '$above\n\n$below\n',
        onSourceChanged: saved.add,
        onError: errors.add,
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      controller.selection = TextSelection.collapsed(
        offset: controller.text.indexOf('\n\n') + 1,
      );
      for (final letter in 'Lena'.split('')) {
        final at = controller.selection.start;
        controller.value = TextEditingValue(
          text: controller.text.replaceRange(at, at, letter),
          selection: TextSelection.collapsed(offset: at + 1),
        );
      }
      expect(errors, isEmpty);
      expect(saved.last, '$above\n\nLena\n\n$below\n');
    });
  }
}
