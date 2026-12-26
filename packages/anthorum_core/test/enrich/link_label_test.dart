import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef note(String id, String title, {String kind = 'thing'}) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: title,
  kind: kind,
  outgoingLinks: const [],
);

const dayPath = 'daily/2026/12/2026-12-05.typ';

// One day whose line 2 is [line]; [mentions] are what the model returned.
EnrichDayResolution resolve(
  String line,
  List<NoteRef> entities,
  List<EnrichMention> mentions,
) {
  final source = '= Day\n$line\n';
  final dayNote = scanNote(dayPath, source);
  final index = VaultIndex(
    notesByPath: {for (final n in entities) n.path: n, dayPath: dayNote},
    backlinksByTarget: const {},
  );
  return resolveEnrichDay(
    EnrichMentions(
      note: dayPath,
      contentSha: 'x',
      mentions: mentions,
      keywords: const [],
    ),
    dayNote,
    EnrichMemory.build(index),
    index,
    source,
  );
}

List<String> targets(EnrichDayResolution r) => [
  for (final d in r.decisions) '${d.mention.surface}>${d.target?.id}',
];

void main() {
  final projects = note('proj', 'Projects');
  final article = note('a1', 'GitHub Projects Community', kind: 'article');

  test('a word inside the label of a link is not offered', () {
    final r = resolve(
      '- Added: #tylog.ref-note("a1")[GitHub Projects Community]',
      [projects, article],
      [const EnrichMention(surface: 'Projects', type: 'topic', line: 2)],
    );
    expect(targets(r), isEmpty);
  });

  test('the article already linked on the line is not offered again', () {
    final guide = note('a1', 'ABFS Deep Dive Guide', kind: 'note');
    final r = resolve(
      '- Added: #tylog.ref-note("a1")[Read this] about ABFS',
      [guide],
      [const EnrichMention(surface: 'ABFS', type: 'topic', line: 2)],
    );
    expect(targets(r), isEmpty);
  });

  test('plain text outside the label still resolves', () {
    final r = resolve(
      '- Added: #tylog.ref-note("a1")[Read this] with Projects',
      [projects, article],
      [const EnrichMention(surface: 'Projects', type: 'topic', line: 2)],
    );
    expect(targets(r), ['Projects>proj']);
  });
}
