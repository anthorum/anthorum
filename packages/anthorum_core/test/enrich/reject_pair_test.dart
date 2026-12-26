import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef person(String id, String title) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: title,
  kind: 'person',
  outgoingLinks: const [],
);

void main() {
  final alpha = person('p1', 'Salino Alpha');
  final beta = person('p2', 'Salino Beta');
  final index = VaultIndex(
    notesByPath: {alpha.path: alpha, beta.path: beta},
    backlinksByTarget: const {},
  );
  final dayNote = NoteRef(
    id: '2026-12-05',
    path: 'daily/2026/12/2026-12-05.typ',
    title: '2026-12-05',
    kind: 'daily',
    outgoingLinks: const [],
  );

  EnrichFeedback reject(String surface, String entity) => EnrichFeedback(
    surface: surface,
    entity: entity,
    accepted: false,
    note: 'daily/2026/12/2026-12-05.typ',
    at: 't',
  );

  List<String> candidates(List<EnrichFeedback> feedback) {
    final decisions = resolveMentions(
      EnrichMentions(
        note: 'x',
        contentSha: 'x',
        mentions: const [
          EnrichMention(surface: 'Salino', type: 'person', line: 1),
        ],
        keywords: const [],
      ),
      dayNote,
      EnrichMemory.build(index, feedback),
    );
    return [
      for (final d in decisions)
        for (final c in d.candidates) c.note.id,
    ]..sort();
  }

  test('without feedback both people are offered', () {
    expect(candidates(const []), ['p1', 'p2']);
  });

  test('a rejected (surface, entity) pair drops only that entity', () {
    expect(candidates([reject('Salino', 'p1')]), ['p2']);
  });

  test('a reject for another surface changes nothing', () {
    expect(candidates([reject('Other', 'p1')]), ['p1', 'p2']);
  });
}
