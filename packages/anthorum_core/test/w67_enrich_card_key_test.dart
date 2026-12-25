import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  const person = NoteRef(
    id: 'a',
    path: 'notes/a.typ',
    title: 'Angela',
    kind: 'person',
    outgoingLinks: [],
  );

  EnrichDecision decision(int line, [String surface = 'Angela']) =>
      EnrichDecision(
        EnrichMention(surface: surface, type: 'person', line: line),
        EnrichStatus.review,
        [EnrichCandidate(person, 1, strong: false)],
      );

  List<String> keys(List<String> lines, List<int> decisionLines) => [
    for (final card in enrichLineCards(
      decisions: [for (final l in decisionLines) decision(l)],
      loans: const [],
      lines: lines,
    ))
      card.key,
  ];

  test('the same line moved down two rows keeps its key', () {
    final before = keys(['= Day', '- Angela called'], [2]);
    final after = keys(
      ['= Day', '- Added: a', '- Added: b', '- Angela called'],
      [4],
    );
    expect(after, before);
  });

  test('a changed line text changes the key', () {
    final a = keys(['= Day', '- Angela called'], [2]);
    final b = keys(['= Day', '- Angela wrote'], [2]);
    expect(b.single, isNot(a.single));
  });

  test('two different lines of one day have different keys', () {
    final both = keys(['- Angela one', '- Angela two'], [1, 2]);
    expect(both.toSet().length, 2);
  });
}
