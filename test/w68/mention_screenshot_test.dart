import 'package:anthorum_core/anthorum_core.dart' show NameQuery, PageNames;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/editor_autocomplete.dart';
import 'package:anthorum_core/models.dart';

int mentionScore(NoteRef note, String query, Map<String, int> recency) =>
    NameQuery(query, recency: recency).score(PageNames(note));

void main() {
  const shot = NoteRef(
    id: 'shot-16f16629fa190071',
    path: 'screenshots/2026/02/shot-16f16629fa190071.typ',
    title: 'Metronome',
    kind: 'screenshot',
    date: '2026-02-14',
    outgoingLinks: [],
  );
  const page = NoteRef(
    id: 'metronome',
    path: 'notes/Metronome.typ',
    title: 'Metronome',
    outgoingLinks: [],
  );

  test('a screenshot row says screenshot and its day (W68.4)', () {
    expect(mentionSubtitle(shot), 'screenshot · 2026-02-14');
  });

  test('a page outranks a screenshot with the same title (W68.4)', () {
    expect(
      mentionScore(shot, 'metronome', const {}),
      lessThan(mentionScore(page, 'metronome', const {})),
    );
  });
}
