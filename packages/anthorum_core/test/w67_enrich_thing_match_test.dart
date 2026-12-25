import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef note(
  String id,
  String title, {
  String kind = 'person',
  List<String> aliases = const [],
}) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: title,
  kind: kind,
  aliases: aliases,
  outgoingLinks: const [],
);

void main() {
  const title = 'Why ESP32 boards are replacing Raspberry Pi';
  final ontology = Ontology(const [kCoreOntology]);
  final dayNote = NoteRef(
    id: '2026-12-03',
    path: 'daily/2026/12/2026-12-03.typ',
    title: '2026-12-03',
    kind: 'daily',
    outgoingLinks: const [],
  );

  // Candidate ids the resolver offers for one mention.
  List<String> candidates(
    List<NoteRef> notes,
    String surface, {
    String type = 'equipment',
  }) {
    final index = VaultIndex(
      notesByPath: {for (final n in notes) n.path: n},
      backlinksByTarget: const {},
    );
    final memory = EnrichMemory.build(index, const [], ontology);
    final decisions = resolveMentions(
      EnrichMentions(
        note: 'x',
        contentSha: 'x',
        mentions: [EnrichMention(surface: surface, type: type, line: 1)],
        keywords: const [],
      ),
      dayNote,
      memory,
    );
    return [
      for (final d in decisions)
        for (final c in d.candidates) c.note.id,
    ];
  }

  test('one word of an article title is not a candidate', () {
    final article = note('md-1', title, kind: 'article');
    expect(candidates([article], 'boards'), isEmpty);
    expect(candidates([article], 'Raspberry'), isEmpty);
  });

  test('the start of an article title is not a candidate', () {
    final article = note('md-1', title, kind: 'article');
    expect(candidates([article], 'Why ESP32'), isEmpty);
  });

  test('the full title and an alias still resolve', () {
    final article = note(
      'md-1',
      title,
      kind: 'article',
      aliases: const ['ESP32 boards'],
    );
    expect(candidates([article], title), ['md-1']);
    expect(candidates([article], 'ESP32 boards'), ['md-1']);
  });

  test('a word of a person name still finds the person', () {
    final person = note('p1', 'André Salino');
    expect(candidates([person], 'Salino', type: 'person'), ['p1']);
  });
}
