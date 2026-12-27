import 'package:anthorum/rich_editor/mention_text.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a picked page goes only where its letters still stand', () {
    const then = 'See @ana today';
    expect(samePlace(then, 'See @ana today, or', 4, 8), isTrue);
    expect(samePlace(then, 'From the phone. See @ana today', 4, 8), isFalse);
    expect(samePlace(then, 'See', 4, 8), isFalse);
    expect(samePlace(then, then, 8, 4), isFalse);
  });

  test('a chip gets a space unless one or a mark follows', () {
    String after(String text, int at) => spaceAfterChip(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: at),
      ),
    ).text;
    expect(after('ab', 1), 'a b');
    expect(after('a', 1), 'a ');
    expect(after('a\nb', 1), 'a \nb');
    for (final same in ['a b', 'a, b', 'a)']) {
      expect(after(same, 1), same);
    }
  });
}
