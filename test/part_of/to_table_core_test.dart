import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/controlled_editor.dart';

import '../support/typst_compile.dart';

const lab = 'PC : PC LAB 01 :\nPC : PC LAB 02 : BOLT\nPC : PC LAB 03 :';

void main() {
  test('finds the separator every line shares (W68.7)', () {
    expect(detectTableSeparator(lab), ':');
    expect(detectTableSeparator('a, b\nc, d'), ',');
    expect(detectTableSeparator('a\tb\nc\td'), '\t');
    expect(detectTableSeparator('| a | b |\n| c | d |'), '|');
    expect(detectTableSeparator('Name; Room\nAda; 1'), ';');
    expect(detectTableSeparator('one line : x'), isNull);
    expect(detectTableSeparator('plain\ntext'), isNull);
  });

  testWidgets('delimited lines become a table that compiles (W68.7)', (
    tester,
  ) async {
    final data = delimitedTableSource(lab, ':', header: false);
    expect(data, contains('columns: 3'));
    expect(data, contains('[BOLT]'));
    expect(data, contains('[PC LAB 02]'));
    expect(data, isNot(contains('[*')));
    await expectTypstCompiles(tester, data);

    final named = delimitedTableSource(
      'Name; Room\nAda; 1\nBo; 2',
      ';',
      header: true,
    );
    expect(named, contains('columns: 2'));
    expect(named, contains('[*Name*]'));
    expect(named, contains('[Bo]'));
    await expectTypstCompiles(tester, named);

    final piped = delimitedTableSource(
      '| a | b |\n| --- | --- |',
      '|',
      header: true,
    );
    expect(piped, contains('columns: 2'));
    expect(piped, isNot(contains('---')));
    await expectTypstCompiles(tester, piped);
  });
}
