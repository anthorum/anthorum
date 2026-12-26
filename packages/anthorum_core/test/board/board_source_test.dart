import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/src/values.dart' show typstLineString;
import '../support/diagram_samples.dart';

const _note = NoteRef(
  id: 'n1',
  path: 'notes/n1.typ',
  title: 'A note',
  outgoingLinks: [],
);
const _index = VaultIndex(
  notesByPath: {'notes/n1.typ': _note},
  backlinksByTarget: {},
);

String _titleOf(String ref) {
  for (final note in _index.notes) {
    if (note.id == ref) return note.title;
  }
  return ref;
}

Future<Uint8List> _compile(
  String source, {
  Map<String, List<int>> files = const {},
}) async {
  final dir = await Directory.systemTemp.createTemp('board-source-test');
  addTearDown(() => dir.delete(recursive: true));
  for (final MapEntry(:key, :value) in files.entries) {
    File('${dir.path}/$key')
      ..createSync(recursive: true)
      ..writeAsBytesSync(value);
  }

  final root = _repoRoot();
  final packageSource = Directory(
    '${root.path}/typst/packages/anthorum-diagram/0.1.0',
  );
  final packageCache = Directory(
    '${dir.path}/cache/preview/anthorum-diagram/0.1.0',
  )..createSync(recursive: true);
  for (final entity in packageSource.listSync(recursive: true)) {
    final relative = entity.path.substring(packageSource.path.length + 1);
    final destination = '${packageCache.path}/$relative';
    if (entity is Directory) {
      Directory(destination).createSync(recursive: true);
    } else if (entity is File) {
      Directory(File(destination).parent.path).createSync(recursive: true);
      entity.copySync(destination);
    }
  }

  File('${dir.path}/main.typ').writeAsStringSync(source);
  final result = await Process.run('typst', [
    'compile',
    '--package-cache-path',
    '${dir.path}/cache',
    '${dir.path}/main.typ',
    '${dir.path}/out.pdf',
  ]);
  expect(result.exitCode, 0, reason: '${result.stderr}\n${result.stdout}');
  final pdf = await File('${dir.path}/out.pdf').readAsBytes();
  expect(pdf.take(4).toList(), '%PDF'.codeUnits);
  return pdf;
}

Directory _repoRoot() {
  var current = Directory.current;
  while (true) {
    if (Directory(
      '${current.path}/typst/packages/anthorum-diagram/0.1.0',
    ).existsSync()) {
      return current;
    }
    final parent = current.parent;
    if (parent.path == current.path) {
      throw StateError(
        'Could not find repository root from ${Directory.current.path}',
      );
    }
    current = parent;
  }
}

void main() {
  mainDiagramsInNotes();
  test('prints the given input as a Typst board source', () {
    final data = <String, Object?>{
      'title': 't',
      'nodes': <Object?>[],
      'edges': <Object?>[],
      'frames': <Object?>[],
    };

    expect(
      boardTypstSource(data),
      '#import "@preview/anthorum-diagram:0.1.0": board\n'
      '#board(json(bytes(${typstLineString(jsonEncode(data))})))\n',
    );
  });

  test(
    'compiled source supports escaped text, records, edges, and frames',
    () async {
      final board = Board(
        id: 'b',
        title: 'He said "hi" \\ Привет',
        layout: 'free',
        cards: const [
          BoardCard(id: 'c1', type: 'note', ref: 'n1', x: 0, y: 0),
          BoardCard(
            id: 'c2',
            type: 'record',
            text: 'Record',
            x: 300,
            y: 0,
            extra: {
              'rows': ['id: int'],
              'sections': [0],
            },
          ),
        ],
        edges: const [
          BoardEdge(
            id: 'e1',
            from: 'c1',
            to: 'c2',
            label: 'a"b',
            extra: {'head': 'crow-many'},
          ),
        ],
        frames: const [
          BoardFrame(id: 'f1', title: 'Group', x: 0, y: 0, w: 600, h: 300),
        ],
      );

      final data = boardDiagramData(board, titleOf: _titleOf);
      await _compile(boardTypstSource(data));
    },
  );

  test('a picture card is drawn from its file', () async {
    // One red pixel.
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAF'
      'BQIAX8jx0gAAAABJRU5ErkJggg==',
    );
    const board = Board(
      id: 'b',
      title: 'B',
      layout: 'free',
      cards: [BoardCard(id: 'a', type: 'asset', ref: 'x.png')],
    );
    final data = boardDiagramData(board, titleOf: _titleOf);
    Future<String> drawn(Map<String, String> pictures) async => latin1.decode(
      await _compile(
        boardTypstSource(data, pictures: pictures),
        files: {'print/a.png': png},
      ),
    );
    const image = '/Subtype/Image';
    expect(await drawn(const {'a': 'print/a.png'}), contains(image));
    expect(await drawn(const {}), isNot(contains(image)));
  });

  test('fit puts a board too big for one readable page on one page', () async {
    final board = Board(
      id: 'wide',
      title: 'Wide',
      layout: 'free',
      cards: [
        for (var i = 0; i < 120; i++)
          BoardCard(
            id: 'c$i',
            type: 'text',
            text: 'Person $i',
            x: (i % 40) * 260.0,
            y: (i ~/ 40) * 160.0,
            w: 220,
            h: 110,
          ),
      ],
    );
    final data = boardDiagramData(board, titleOf: _titleOf);
    int pages(Uint8List pdf) =>
        RegExp(r'/Type\s*/Page[^s]').allMatches(latin1.decode(pdf)).length;
    expect(pages(await _compile(boardTypstSource(data))), greaterThan(1));
    for (final fit in ['a4', 'a3', 'poster']) {
      expect(
        pages(await _compile(boardTypstSource(data, fit: fit))),
        1,
        reason: fit,
      );
    }
  });

  test('compiled source supports an empty board', () async {
    final board = Board(id: 'empty', title: 'Empty', layout: 'free');
    final data = boardDiagramData(board, titleOf: _titleOf);

    await _compile(boardTypstSource(data));
  });
}

void mainDiagramsInNotes() {
  group('Mermaid drawings in a note', () {
    test('bent edges print with their bend points', () async {
      final board = mermaidBoard(
        parseMermaid('flowchart TD\nA-->B\nB-->C\nA-->C'),
      );
      final data = boardDiagramData(board, titleOf: _titleOf);
      final edges = (data['edges'] as List).cast<Map<String, Object?>>();
      expect(edges.where((e) => e.containsKey('via')), isNotEmpty);
      await _compile(boardTypstSource(data));
    });

    test('a moved card prints a straight line', () {
      final board = mermaidBoard(
        parseMermaid('flowchart TD\nA-->B\nB-->C\nA-->C'),
      );
      final moved = Board.fromJson({
        ...board.toJson(),
        'cards': [
          for (final c in board.cards)
            c.id == 'A' ? {...c.toJson(), 'x': c.x + 50} : c.toJson(),
        ],
      });
      final data = boardDiagramData(moved, titleOf: _titleOf);
      final edges = (data['edges'] as List).cast<Map<String, Object?>>();
      expect(edges.where((e) => e.containsKey('via')), isEmpty);
    });

    test('fences become drawings that compile; bad fences stay text', () async {
      const note =
          '= Plan\n\n```mermaid\nflowchart TD\nA[Start]-->B{Ok?}\nB-->|Yes| C\n```\n\n'
          '```mermaid\nmindmap\n  root((Thesis))\n    Research\n    Writing\n```\n\n'
          '```mermaid\npie title X\n```\n';
      final out = withMermaidDrawings(note);
      expect('#tylog-board('.allMatches(out), hasLength(2));
      expect(out, contains('pie title X'));
      expect(
        out,
        startsWith(
          '#import "@preview/anthorum-diagram:0.1.0": board as tylog-board\n',
        ),
      );
      await _compile(out);
    });

    test('a diagram too big for a page prints as packed blocks', () async {
      final big = mermaidBoard(
        parseMermaid(longProcessSample()),
        title: 'Onboarding',
      );
      final data = boardDiagramData(big, titleOf: _titleOf);
      // Its own pages, and inside a note.
      await _compile(boardTypstSource(data));
      await _compile(
        withMermaidDrawings(
          '= Note\n\n```mermaid\n${longProcessSample()}```\n',
        ),
      );
    });

    test('a user journey prints, in a note too', () async {
      final journey = mermaidBoard(
        parseMermaid(journeySamples['journey_loan']!),
      );
      await _compile(
        boardTypstSource(boardDiagramData(journey, titleOf: _titleOf)),
      );
      await _compile(
        withMermaidDrawings(
          '= Note\n\n```mermaid\n${journeySamples['journey_day']}```\n',
        ),
      );
    });

    test('subgraphs print as frames, in a note too', () async {
      final groups = mermaidBoard(
        parseMermaid(flowchartSamples['flow_sync_groups']!),
      );
      expect(groups.frames, hasLength(3));
      await _compile(
        boardTypstSource(boardDiagramData(groups, titleOf: _titleOf)),
      );
      await _compile(
        withMermaidDrawings(
          '= Note\n\n```mermaid\n${flowchartSamples['flow_thesis_nested_lr']}```\n',
        ),
      );
    });

    test('a family fence draws that person\'s family tree', () async {
      NoteRef person(String id, Map<String, Object?> properties) => NoteRef(
        id: id,
        path: 'people/$id.typ',
        title: 'Name $id',
        kind: 'person',
        outgoingLinks: const [],
        properties: properties,
      );
      final notes = [
        person('dad', {
          'partners': [
            '[[mum1|M1]] married 1990, divorced 2000',
            '[[mum2|M2]] married 2003',
          ],
        }),
        person('mum1', {}),
        person('mum2', {'spouse': '[[dad|D]]'}),
        person('a', {'parents': '[[dad|D]], [[mum1|M1]]'}),
        person('b', {'parents': '[[dad|D]], [[mum2|M2]]'}),
      ];
      const note =
          '= Us\n\n```family\n[[a|Ana]]\n```\n\n```family\nnobody\n```\n';
      final out = withMermaidDrawings(note, notes: notes);
      expect('#tylog-board('.allMatches(out), hasLength(1));
      expect(out, contains('Name a family tree'));
      expect(out, contains('Name mum2'));
      expect(out, contains('```family\nnobody\n```'));
      // Without the vault's people a family fence stays text.
      expect(withMermaidDrawings(note), note);
      await _compile(out);
    });

    test('a note without fences is unchanged', () {
      expect(
        withMermaidDrawings('= Hi\n\n```dart\nx\n```\n'),
        '= Hi\n\n```dart\nx\n```\n',
      );
    });
  });
}
