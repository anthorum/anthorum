import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

import '../support/mermaid_uml_checks.dart';

const _sync = '''
stateDiagram-v2
  [*] --> Idle
  Idle --> Syncing : timer
  Syncing --> Idle : done
  Syncing --> Failed : error
  Syncing --> Syncing : retry
  Failed --> Idle : dismiss
  Idle --> [*]
''';

const _review = '''
stateDiagram-v2
  state "Rascunho do artigo" as draft
  state verdict <<choice>>
  [*] --> draft
  draft --> review : submit
  state review {
    [*] --> assigned
    assigned --> reading
    reading --> [*]
  }
  review --> verdict
  verdict --> draft : revise
  verdict --> accepted : ok
  accepted --> [*]
  note right of draft : Увага: two\\nlines
''';

const _build = '''
stateDiagram-v2
  state split <<fork>>
  state meet <<join>>
  [*] --> split
  split --> Lint
  split --> Test
  Lint --> meet
  Test --> meet
  meet --> Release
  state Release {
    state Signing {
      [*] --> Key
      Key --> Signed
    }
    [*] --> Signing
    Signing --> Upload
    --
    [*] --> Notes
  }
  Release --> [*]
''';

const _player = '''
stateDiagram
  direction LR
  [*] --> Stopped
  Stopped --> Active : play
  state Active {
    [*] --> Playing
    Playing --> Paused : pause
    Paused --> Playing : play
  }
  Active --> Stopped : stop
  Active --> Active : seek
  note left of Stopped
    Nothing loaded.
    Press play.
  end note
''';

String _big() => [
  'stateDiagram-v2',
  '[*] --> s0',
  for (var i = 1; i < 26; i++) 's${(i - 1) ~/ 2} --> s$i : e$i',
  's5 --> s5 : again',
  's25 --> [*]',
].join('\n');

void main() {
  for (final (name, source) in [
    ('sync', _sync),
    ('review', _review),
    ('build', _build),
    ('player', _player),
    ('big', _big()),
  ]) {
    test('$name keeps the layout rules', () {
      expect(layoutProblems(mermaidBoard(parseMermaid(source))), isEmpty);
    });
  }

  test('start and end look different', () {
    final board = mermaidBoard(parseMermaid(_sync));
    final start = board.cards.firstWhere((c) => c.id == '[*]start:');
    final end = board.cards.firstWhere((c) => c.id == '[*]end:');
    expect((start.text, start.extra['shape']), ('', 'circle'));
    expect(start.color, isNotNull);
    expect(end.text, '◉');
  });

  test('a self transition is drawn between two points', () {
    final board = mermaidBoard(parseMermaid(_sync));
    final loop = board.edges.firstWhere((e) => e.label == 'retry');
    expect(loop.from, isNot(loop.to));
    expect(loop.extra['via'], hasLength(2));
  });

  test('lines to a composite state end on its frame', () {
    final board = mermaidBoard(parseMermaid(_player));
    final frame = board.frames.single;
    final cards = {for (final c in board.cards) c.id: c};
    for (final label in ['stop', 'play']) {
      final edge = board.edges.firstWhere(
        (e) =>
            e.label == label &&
            (cards[e.from]!.type == 'point' || cards[e.to]!.type == 'point'),
      );
      final p = cards[edge.from]!.type == 'point'
          ? cards[edge.from]!
          : cards[edge.to]!;
      final distances = [
        p.x - frame.x,
        p.x - frame.x - frame.w,
        p.y - frame.y,
        p.y - frame.y - frame.h,
      ];
      expect(distances.any((d) => d.abs() <= 1), isTrue, reason: label);
    }
  });

  test('composites nest and split into concurrent parts', () {
    final d = parseMermaid(_build);
    expect(
      {for (final g in d.groups) g.id: g.parent},
      {
        'Release': null,
        'Release#1': 'Release',
        'Signing': 'Release#1',
        'Release#2': 'Release',
      },
    );
    expect(d.nodes.firstWhere((n) => n.id == 'split').shape, 'fork');
    expect(d.nodes.firstWhere((n) => n.id == 'meet').shape, 'join');
  });

  test('descriptions, names, choice and notes', () {
    final d = parseMermaid(
      'stateDiagram-v2;\r\n'
      'state "A long name" as a;\r\n'
      'b : first\r\nb : second\r\n'
      'state c <<choice>>\r\n'
      'state E {\r\n}\r\n'
      'note "loose" as N\r\n'
      'classDef bad fill:#f00\r\nclass a bad\r\n'
      'a:::bad --> b : x#59;\r\n',
    );
    expect(d.nodes.map((n) => (n.label, n.shape)), [
      ('A long name', 'round'),
      ('first\nsecond', 'round'),
      ('', 'diamond'),
      ('E', 'round'),
      ('loose', 'note'),
    ]);
    expect(d.edges.single.label, 'x;');
  });

  for (final line in [
    'a -> b',
    'a --> ',
    '--',
    '}',
    'note over a : x',
    'state a <<history>>',
    'two words',
  ]) {
    test('refuses "$line"', () {
      expect(
        () => parseMermaid('stateDiagram-v2\nstate a\n$line'),
        throwsA(isA<MermaidParseError>().having((e) => e.line, 'line', 3)),
      );
    });
  }

  test('refuses what never closes, and a line into its own composite', () {
    for (final (source, line) in [
      ('state a {\nb', 2),
      ('note right of a\ntext', 2),
      ('state a {\nb --> a\n}', 3),
    ]) {
      expect(
        () => parseMermaid('stateDiagram-v2\n$source'),
        throwsA(isA<MermaidParseError>().having((e) => e.line, 'line', line)),
      );
    }
  });
}
