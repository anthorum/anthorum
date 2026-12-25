import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('inserts a board link after the closing fence line', () {
    const text = 'a\n```mermaid\nA-->B\n```\nb\n';
    const link = 'Board: [[board-1|Flow]]';

    expect(
      linkBoardUnderFence(text, 0, link),
      'a\n```mermaid\nA-->B\n```\nBoard: [[board-1|Flow]]\nb\n',
    );
  });

  test('returns unchanged when the next line already has the link', () {
    const text =
        'a\n```mermaid\nA-->B\n```\nBoard: [[board-1|Flow]]\nb\n';

    expect(
      linkBoardUnderFence(text, 0, 'Board: [[board-1|Flow]]'),
      text,
    );
  });

  test('the second fence index only touches the second fence', () {
    const text = '```mermaid\nA-->B\n```\nmid\n```mermaid\nB-->C\n```\nend\n';

    expect(
      linkBoardUnderFence(text, 1, 'Board: [[board-2|Second]]'),
      '```mermaid\nA-->B\n```\nmid\n```mermaid\nB-->C\n```\nBoard: [[board-2|Second]]\nend\n',
    );
  });

  test('adds a newline before the link when the closing fence ends the file', () {
    const text = '```mermaid\nA-->B\n```';

    expect(
      linkBoardUnderFence(text, 0, 'Board: [[board-1|Flow]]'),
      '```mermaid\nA-->B\n```\nBoard: [[board-1|Flow]]\n',
    );
  });

  test('throws RangeError when the fence index is out of range', () {
    expect(
      () => linkBoardUnderFence('```mermaid\nA-->B\n```\n', 5, 'Board'),
      throwsRangeError,
    );
  });

  test('keeps every original byte outside the insertion', () {
    const text = 'prefix\n```mermaid\nA-->B\n```\nsuffix\n';
    const link = 'Board: [[board-1|Flow]]';
    final result = linkBoardUnderFence(text, 0, link);
    final insertion = text.indexOf('suffix');

    expect(result.substring(0, insertion), text.substring(0, insertion));
    expect(
      result.substring(insertion + link.length + 1),
      text.substring(insertion),
    );
  });
}
