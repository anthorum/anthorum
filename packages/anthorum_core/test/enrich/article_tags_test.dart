import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef note(
  String id,
  String title, {
  String kind = 'article',
  List<String> tags = const [],
}) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: title,
  kind: kind,
  tags: tags,
  outgoingLinks: const [],
);

VaultIndex indexOf(List<NoteRef> notes) => VaultIndex(
  notesByPath: {for (final n in notes) n.path: n},
  backlinksByTarget: const {},
);

const title = 'Why ESP32 boards are replacing Raspberry Pi';
const added = '- Added: #tylog.ref-note("a1")[$title]';

void main() {
  // One page carries the vault's tags.
  final holder = note(
    'h',
    'Tag holder',
    kind: 'note',
    tags: const ['esp32', 'raspberry-pi', 'boards', 'journal', 'unrelated'],
  );

  List<String> tagsOf(
    List<String> lines,
    List<NoteRef> notes, {
    List<EnrichFeedback> feedback = const [],
  }) {
    final index = indexOf(notes);
    return [
      for (final t in enrichArticleTags(
        lines,
        index,
        memory: EnrichMemory.build(index, feedback),
      ))
        '${t.line}:${t.article.id}:${t.tag}',
    ]..sort();
  }

  test('existing tags found in the title are proposed for the article', () {
    final article = note('a1', title);
    expect(tagsOf(['= Day', added], [article, holder]), [
      '2:a1:boards',
      '2:a1:esp32',
      '2:a1:raspberry-pi',
    ]);
  });

  test('a tag the article already has is not proposed', () {
    final article = note('a1', title, tags: const ['esp32']);
    expect(tagsOf(['= Day', added], [article, holder]), [
      '2:a1:boards',
      '2:a1:raspberry-pi',
    ]);
  });

  test('a rejected tag is not proposed again', () {
    final article = note('a1', title);
    final rejected = EnrichFeedback(
      surface: 'boards',
      entity: enrichTagEntity('boards'),
      accepted: false,
      note: 'daily/x.typ',
      at: 't',
    );
    expect(
      tagsOf(['= Day', added], [article, holder], feedback: [rejected]),
      ['2:a1:esp32', '2:a1:raspberry-pi'],
    );
  });

  test('Read lines work, other lines and non-articles give nothing', () {
    final article = note('a1', title);
    final readLine = added.replaceFirst('Added', 'Read');
    expect(tagsOf([readLine], [article, holder]), hasLength(3));
    expect(
      tagsOf(['- 09:00 call about ESP32 boards'], [article, holder]),
      isEmpty,
    );
    final person = note('a1', title, kind: 'person');
    expect(tagsOf([added], [person, holder]), isEmpty);
    expect(tagsOf(['- Added: $title'], [article, holder]), isEmpty);
  });
}
