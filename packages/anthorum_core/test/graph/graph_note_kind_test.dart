import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test(
    'note graph nodes preserve source kinds while hubs and days have none',
    () {
      const sources = [
        'daily',
        'note',
        'screenshot',
        'audio',
        'article',
        'event',
      ];
      final index = VaultIndex(
        notesByPath: {
          for (final source in sources)
            '$source.typ': NoteRef(
              id: source,
              path: '$source.typ',
              title: source,
              kind: source,
              outgoingLinks: const [],
              date: '2026-07-01',
              tags: const ['shared'],
              citations: const ['work'],
              properties: const {'finished': '2026-07-02'},
            ),
        },
        backlinksByTarget: const {},
      );

      final graph = buildNoteGraph(index);
      expect(
        graph.nodes
            .where((n) => n.kind == GraphNodeKind.note)
            .map((n) => n.noteKind),
        unorderedEquals(sources),
      );
      expect(
        graph.nodes
            .where((n) => n.kind != GraphNodeKind.note)
            .map((n) => n.noteKind),
        ['', ''],
      );
      final timeline = buildTimelineGraph(index, const {});
      expect(
        timeline.nodes
            .where((n) => n.kind == GraphNodeKind.note)
            .map((n) => n.noteKind),
        unorderedEquals(sources.where((s) => s != 'daily')),
      );
      expect(
        timeline.nodes
            .where((n) => n.kind == GraphNodeKind.day)
            .map((n) => n.noteKind),
        everyElement(''),
      );
      expect(const GraphNode(path: 'legacy', title: 'Legacy').noteKind, '');
    },
  );

  test('note graph nodes carry their source modified time', () {
    final index = VaultIndex(
      notesByPath: {
        'edited.typ': NoteRef(
          id: 'edited',
          path: 'edited.typ',
          title: 'Edited',
          kind: 'article',
          outgoingLinks: const [],
          tags: const ['shared'],
          citations: const ['work'],
          modifiedMillis: 1700000000000,
        ),
        'undated.typ': const NoteRef(
          id: 'undated',
          path: 'undated.typ',
          title: 'Undated',
          kind: 'article',
          outgoingLinks: [],
          tags: ['shared'],
          citations: ['work'],
        ),
      },
      backlinksByTarget: const {},
    );

    final graph = buildNoteGraph(index);
    expect(
      graph.nodes
          .singleWhere((node) => node.path == 'edited.typ')
          .modifiedMillis,
      1700000000000,
    );
    expect(
      graph.nodes
          .singleWhere((node) => node.path == 'undated.typ')
          .modifiedMillis,
      isNull,
    );
    expect(
      graph.nodes
          .where(
            (node) =>
                node.kind == GraphNodeKind.concept ||
                node.kind == GraphNodeKind.work,
          )
          .map((node) => node.modifiedMillis),
      everyElement(isNull),
    );
  });

  test('day nodes have no modified time and restricting keeps node values', () {
    const modifiedMillis = 1700000000000;
    final index = VaultIndex(
      notesByPath: {
        'article.typ': NoteRef(
          id: 'article',
          path: 'article.typ',
          title: 'Article',
          kind: 'article',
          outgoingLinks: const [],
          date: '2026-07-01',
          properties: const {'finished': '2026-07-02'},
          modifiedMillis: modifiedMillis,
        ),
      },
      backlinksByTarget: const {},
    );
    final timeline = buildTimelineGraph(index, const {});
    expect(
      timeline.nodes
          .where((node) => node.kind == GraphNodeKind.day)
          .map((node) => node.modifiedMillis),
      everyElement(isNull),
    );

    const sourceNode = GraphNode(
      path: 'kept.typ',
      title: 'Kept',
      modifiedMillis: modifiedMillis,
    );
    final restricted = restrictNoteGraph(
      const NoteGraph(nodes: [sourceNode], edges: []),
      {'kept.typ'},
    );
    expect(restricted.nodes.single.modifiedMillis, modifiedMillis);
  });
}
