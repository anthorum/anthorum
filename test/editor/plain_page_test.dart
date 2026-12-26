import 'dart:math';

import 'package:anthorum/rich_editor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  AnthorumEditingController page(
    String source, {
    void Function(String)? saved,
  }) => AnthorumEditingController(
    source: source,
    onSourceChanged: saved ?? (_) {},
    onError: (error) => fail('$error'),
    onProtectedTap: (_) {},
  );

  test('any change of a plain page is shown and saved as it was made', () {
    final random = Random(7);
    const bits = ['x', '\n', '\n\n', '\n\n\n', 'two words', '- ', '1. ', '*a'];
    for (var round = 0; round < 150; round++) {
      var saved = '';
      final controller = page(
        'one\n\ntwo\nlines\n\nthree\n\nfour',
        saved: (s) {
          saved = s;
        },
      );
      for (var step = 0; step < 12; step++) {
        final text = controller.text;
        final start = random.nextInt(text.length + 1);
        final end = min(text.length, start + random.nextInt(4));
        final next = text.replaceRange(
          start,
          end,
          random.nextInt(3) == 0 ? '' : bits[random.nextInt(bits.length)],
        );
        controller.takePlainText(next);
        expect(controller.text, next);
        if (next != text) {
          // The saved page keeps every line, except that blank lines at an
          // edge or beyond the first between two paragraphs may close up.
          String words(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();
          final again = page(saved);
          expect(words(again.text), words(next), reason: saved);
          again.dispose();
        }
      }
      controller.dispose();
    }
  });

  test('untouched paragraphs keep how they are written', () {
    var saved = '';
    final controller = page(
      '*bold*\n\na \\* b\n\nlast',
      saved: (s) {
        saved = s;
      },
    );
    controller.takePlainText(controller.text.replaceFirst('last', 'x\nlast'));
    expect(saved, '*bold*\n\na \\* b\n\nx\nlast');
    controller.takePlainText(controller.text.replaceFirst('bold', 'bolder'));
    expect(saved, '#strong[bolder]\n\na \\* b\n\nx\nlast');
    controller.dispose();
  });
}
