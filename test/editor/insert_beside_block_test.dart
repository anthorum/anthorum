// What "Add to page" puts in with the cursor at the edge of a table.
import 'package:anthorum/controlled_editor.dart' show MagicAction, MagicRequest;
import 'package:anthorum/rich_editor.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _table = '#table(columns: 2, [a], [b])';

const _things = {
  '#tylog.tag("shop")': MagicRequest(action: MagicAction.tag, value: 'shop'),
  '#tylog.ref-note("lena")': MagicRequest(
    action: MagicAction.mention,
    id: 'lena',
    value: 'Lena',
  ),
  'text: "Buy milk"': MagicRequest(
    action: MagicAction.task,
    id: 'milk',
    value: 'Buy milk',
  ),
  'Column 2': MagicRequest(action: MagicAction.table),
  r'$ x $': MagicRequest(action: MagicAction.equation, value: 'x'),
  'Well said': MagicRequest(
    action: MagicAction.block,
    kind: 'quote',
    value: 'Well said',
  ),
  'shed.png': MagicRequest(
    action: MagicAction.attachment,
    kind: 'image',
    value: '/assets/shed.png',
  ),
};

void main() {
  for (final MapEntry(key: written, value: request) in _things.entries) {
    for (final page in ['$_table\n', 'Above\n\n$_table\n\nBelow\n']) {
      // -1 is the empty line above the table.
      for (final at in [if (page.startsWith('Above')) -1, 0, 1]) {
        final after = at == 1;
        test('${request.action.name} at $at from the table '
            'of ${page.length} characters', () {
          final saved = <String>[];
          final errors = <Object>[];
          final controller = AnthorumEditingController(
            source: page,
            onSourceChanged: saved.add,
            onError: errors.add,
            onProtectedTap: (_) {},
          );
          addTearDown(controller.dispose);
          controller.selection = TextSelection.collapsed(
            offset: controller.text.indexOf('\ufffc') + at,
          );
          controller.applyMagic(request);

          expect(errors, isEmpty);
          final source = saved.single;
          expect(source, contains(_table));
          expect(source, contains(written));
          expect(
            source.indexOf(_table) < source.indexOf(written),
            after,
            reason: source,
          );
          for (final text in ['Above', 'Below']) {
            expect(source.contains(text), page.contains(text));
          }
          expect(
            controller.selection.end,
            lessThanOrEqualTo(controller.text.length),
          );
        });
      }
    }
  }
}
