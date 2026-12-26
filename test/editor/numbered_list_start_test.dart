import 'package:anthorum/rich_editor.dart';
import 'package:flutter_test/flutter_test.dart';

/// A list that starts at another number shows and keeps it (AUD.45.31).
void main() {
  AnthorumEditingController open(String source) => AnthorumEditingController(
    source: source,
    onSourceChanged: (_) {},
    onProtectedTap: (_) {},
    onError: (_) {},
  );

  test('the first number shows, and the page is not rewritten', () {
    const source = '7. seven\n8. eight\n+ nine\n';
    final editor = open(source);
    addTearDown(editor.dispose);
    expect(editor.text, startsWith('7. seven\n8. eight\n9. nine'));
    expect(editor.document.toSource(), source);
  });

  test('typing and Enter in the list keep the start', () {
    final editor = open('7. seven\n8. eight');
    addTearDown(editor.dispose);
    final document = editor.document;
    document.replace(8, 8, '!');
    expect(document.toSource(), '7. seven!\n+ eight');
    document.insertNewline(9);
    expect(document.visibleText, '7. seven!\n8. \n9. eight');
    expect(document.toSource(), '7. seven!\n+ \n+ eight');
  });

  test('a paragraph made in the middle leaves the first part as it was', () {
    final editor = open('7. seven\n8. eight\n9. nine');
    addTearDown(editor.dispose);
    editor.document.setBlockStyleRange(12, 12, AnthorumBlockStyle.numberedList);
    expect(editor.document.toSource(), '7. seven\n\neight\n\n+ nine');
  });

  test('a bullet above the numbers, and zero as the start', () {
    for (final source in ['- a\n0. b\n+ c', '- a\n4. b\n  5. c']) {
      final editor = open(source);
      final text = editor.text;
      editor.document.blocks.single.dirty = true;
      final written = editor.document.toSource();
      expect(open(written).text, text);
      editor.dispose();
    }
  });
}
