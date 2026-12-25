import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/due_phrase.dart';

void main() {
  // A Wednesday.
  final today = DateTime(2026, 12, 16);

  test('finds a deadline in plain words (persona night N-003)', () {
    expect(
      findDueLine('• 10:42 Essay on Bauhaus due tomorrow', today),
      const DueLine(
        text: 'Essay on Bauhaus',
        due: '2026-12-17',
        phrase: 'tomorrow',
      ),
    );
    expect(findDueLine('Pay rent by Friday', today)?.due, '2026-12-18');
    expect(findDueLine('Report due today.', today)?.due, '2026-12-16');
    expect(
      findDueLine('Read chapter 3 due next Wednesday', today)?.due,
      '2026-12-23',
    );
    expect(
      findDueLine('Read chapter 3 due Wednesday', today)?.due,
      '2026-12-16',
    );
    expect(findDueLine('Portfolio due 20 Dec', today)?.due, '2026-12-20');
    expect(findDueLine('Portfolio due Jan 5th', today)?.due, '2027-01-05');
    expect(findDueLine('Portfolio due 2027-02-01', today)?.due, '2027-02-01');
    expect(
      findDueLine('- 09:00 Thesis draft due: next week', today)?.due,
      '2026-12-23',
    );
  });

  test('leaves other lines alone', () {
    expect(findDueLine('Due tomorrow', today), isNull);
    expect(findDueLine('The bus was due tomorrow but came', today), isNull);
    expect(findDueLine('Painted by Monet', today), isNull);
    expect(findDueLine('Essay on Bauhaus', today), isNull);
    expect(findDueLine('Portfolio due 31 Feb', today), isNull);
  });

  test('turns the line into a task with its due day', () {
    const source =
        '= Wed\n\n- 10:40 Coffee\n- 10:42 Essay on Bauhaus due tomorrow\n';
    final due = findDueLine('• 10:42 Essay on Bauhaus due tomorrow', today)!;
    final out = replaceLineWithTask(
      source,
      '• 10:42 Essay on Bauhaus due tomorrow',
      due,
      'essay-on-bauhaus',
    )!;
    expect(out, contains('- 10:40 Coffee\n\n#tylog.task('));
    expect(out, contains('text: "Essay on Bauhaus"'));
    expect(out, contains('due: "2026-12-17"'));
    expect(out, isNot(contains('due tomorrow')));
    expect(out.endsWith(')\n'), isTrue);
    expect(replaceLineWithTask(source, 'Nothing like it', due, 'x'), isNull);
  });

  test('the line of the caret and the one before it', () {
    expect(caretLines('one\ntwo\nthree', 5), ['two', 'one']);
    expect(caretLines('one\ntwo', null), ['two', 'one']);
    expect(caretLines('one', 0), ['one']);
    expect(caretLines('', null), ['']);
    // An empty first line has no text before it to look for.
    expect(caretLines('\nEssay due tomorrow', 5), ['Essay due tomorrow', '']);
    expect(caretLines('\n', 1), ['', '']);
  });

  test('the time a line was written at stays with its task', () {
    final due = findDueLine('10:42 Essay due tomorrow', today)!;
    final source = replaceLineWithTask(
      '- 10:42 Essay due tomorrow\n',
      '10:42 Essay due tomorrow',
      due,
      't1',
    )!;
    expect(source, contains('text: "Essay"'));
    expect(source, contains('"captured": "10:42"'));
    final plain = replaceLineWithTask('Essay due tomorrow', '', due, 't1');
    expect(plain, isNull);
  });
}
