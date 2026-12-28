import 'package:flutter/services.dart' show TextSelection;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/add_to_note_sheet.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';

AnthorumEditingController _controller(String source, List<Object> errors) =>
    AnthorumEditingController(
      source: source,
      onSourceChanged: (_) {},
      onError: errors.add,
      onProtectedTap: (_) {},
    );

void main() {
  test('a block snippet becomes its own block (W67.C-36)', () {
    final errors = <Object>[];
    final c = _controller('Above\n\nBelow', errors);
    addTearDown(c.dispose);
    c.selection = const TextSelection.collapsed(offset: 5);
    c.applyMagic(
      const MagicRequest(action: MagicAction.block, value: '#pagebreak()'),
    );
    expect(errors, isEmpty);
    final source = c.document.toSource();
    // The editor also leaves an empty paragraph after a block to type in.
    expect(source, startsWith('Above\n\n#pagebreak()\n\n'));
    expect(source, endsWith('Below'));
    expect(AnthorumDocument.parse(source).toSource(), source);
  });

  test('an inline snippet stays inside the paragraph', () {
    final errors = <Object>[];
    final c = _controller('Text', errors);
    addTearDown(c.dispose);
    c.selection = const TextSelection.collapsed(offset: 4);
    c.applyMagic(
      const MagicRequest(
        action: MagicAction.block,
        kind: 'inline',
        value: '#footnote[Note]',
      ),
    );
    expect(errors, isEmpty);
    final source = c.document.toSource();
    expect(source, 'Text#footnote[Note]');
    expect(AnthorumDocument.parse(source).toSource(), source);
  });

  test('Blocks is listed in the Insert menu', () {
    expect(kMoreForWriting.keys, contains(MagicAction.block));
    expect(kMagicActionDisplay[MagicAction.block]!.$2, 'Blocks');
  });
}
