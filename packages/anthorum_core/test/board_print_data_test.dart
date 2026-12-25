import 'dart:convert';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  const note1 = NoteRef(
    id: 'n1',
    path: 'notes/n1.typ',
    title: 'Alpha',
    outgoingLinks: [],
  );
  const note2 = NoteRef(
    id: 'n2',
    path: 'notes/n2.typ',
    title: 'Beta',
    outgoingLinks: [],
  );
  const index = VaultIndex(
    notesByPath: {'notes/n1.typ': note1, 'notes/n2.typ': note2},
    backlinksByTarget: {},
  );
  final titles = {for (final note in index.notes) note.id: note.title};
  String titleOf(String ref) => titles[ref] ?? ref;

  final board = Board(
    id: 'b',
    title: 'Print board',
    layout: 'free',
    cards: const [
      BoardCard(id: 'c1', type: 'note', ref: 'n1', x: 1, y: 2),
      BoardCard(id: 'c2', type: 'note', ref: 'n2', x: 3, y: 4),
    ],
    edges: const [
      BoardEdge(id: 'e1', from: 'c1', to: 'c2'),
      BoardEdge(id: 'e2', from: 'c1', to: 'zz'),
    ],
    frames: const [
      BoardFrame(id: 'f1', title: 'Group', x: 0, y: 0, w: 20, h: 30),
    ],
  );

  test('prints cards, valid edges, and frames in board order', () {
    final data = boardDiagramData(board, titleOf: titleOf);
    expect(data, {
      'title': 'Print board',
      'nodes': [
        {
          'id': 'c1',
          'x': 1,
          'y': 2,
          'w': 240,
          'h': 120,
          'shape': 'card',
          'title': 'Alpha',
          'body': '',
          'rows': <String>[],
          'sections': <int>[],
          'color': null,
          'frame': null,
        },
        {
          'id': 'c2',
          'x': 3,
          'y': 4,
          'w': 240,
          'h': 120,
          'shape': 'card',
          'title': 'Beta',
          'body': '',
          'rows': <String>[],
          'sections': <int>[],
          'color': null,
          'frame': null,
        },
      ],
      'edges': [
        {
          'from': 'c1',
          'to': 'c2',
          'label': '',
          'head': 'arrow',
          'tail': 'none',
          'style': 'solid',
        },
      ],
      'frames': [
        {'id': 'f1', 'title': 'Group', 'x': 0, 'y': 0, 'w': 20, 'h': 30},
      ],
    });
  });

  test('prints an empty board with empty collections', () {
    final data = boardDiagramData(
      Board(id: 'b', title: 'Empty', layout: 'free'),
      titleOf: titleOf,
    );
    expect(data, {
      'title': 'Empty',
      'nodes': <Object?>[],
      'edges': <Object?>[],
      'frames': <Object?>[],
    });
  });

  test('result is JSON encodable and decodes to equal data', () {
    final data = boardDiagramData(board, titleOf: titleOf);
    final decoded = jsonDecode(jsonEncode(data));
    expect(decoded, data);
  });

  test('unknown board extra keys are not included in print data', () {
    final withExtra = Board(
      id: board.id,
      title: board.title,
      layout: board.layout,
      cards: board.cards,
      edges: board.edges,
      frames: board.frames,
      extra: const {
        'futureOption': {'enabled': true},
      },
    );
    final data = boardDiagramData(withExtra, titleOf: titleOf);
    expect(data, isNot(contains('futureOption')));
    expect(data, isNot(contains('extra')));
  });
}
