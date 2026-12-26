import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';

import '../../packages/anthorum_core/test/support/timing.dart';

void main() {
  const header =
      '#import "/_system/tylog.typ" as tylog\n'
      '#show: tylog.note.with(id: "n", title: "N")\n\n';

  bool same(String a, String b) => sameWrittenBlocks(
    AnthorumDocument.parse('$header$a'),
    AnthorumDocument.parse('$header$b'),
  );

  test('empty lines after and between blocks do not count', () {
    expect(same('plain text\n', 'plain text\n\n\n'), isTrue);
    expect(same('- one\n- two\n', '- one\n- two\n\n'), isTrue);
    expect(same('= A\n\ntext\n', '= A\n\n\ntext\n'), isTrue);
  });

  test('a block written another way counts', () {
    expect(same('x\n\n= A\n', 'x\n\n== A\n'), isFalse);
    expect(same('#lorem(3)\n', '#lorem(4)\n'), isFalse);
    expect(same('one\n', 'one\n\ntwo\n'), isFalse);
  });

  test('a 200k-character note compares in well under a frame budget x10', () {
    final body = List.filled(
      4000,
      'Some *styled* words and a plain tail here.',
    ).join('\n');
    expect(body.length, greaterThan(160000));
    final a = AnthorumDocument.parse('$header$body\n');
    final b = AnthorumDocument.parse('$header$body\n\n');
    final watch = Stopwatch()..start();
    expect(sameWrittenBlocks(a, b), isTrue);
    expect(watch.elapsed, lessThan(timeLimit(const Duration(milliseconds: 160))));
  });
}
