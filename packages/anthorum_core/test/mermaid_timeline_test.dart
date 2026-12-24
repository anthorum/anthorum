import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

const _samples = {
  'social': '''
timeline
    title History of Social Media Platform
    2002 : LinkedIn
    2004 : Facebook : Google
    2005 : YouTube
    2006 : Twitter
''',
  'thesis': '''
timeline
    title Percurso da investigação
    section Primeiro ano
      Outono : Revisão da literatura
             : Plano de trabalho aprovado pela comissão de acompanhamento
      Primavera : Protótipo
    section Segundo ano com um nome de secção bastante comprido
      Outono : Entrevistas<br>e análise
''',
  'releases': '''
timeline TD
    title Релизы
    section 0.x
      0.1 : First build at 10:30 : Docs on https://example.org
      0.2 : Sync
    section 1.x
      1.0 : Stable
      1.1
''',
  'big': '''
timeline LR
  section Early
    1950 : Turing test : Perceptron idea
    1956 : Dartmouth workshop
    1966 : ELIZA
    1969 : Perceptrons book
  section Middle
    1980 : Expert systems : Neocognitron
    1986 : Backpropagation
    1997 : Deep Blue : LSTM
    2006 : Deep belief nets
  section Now
    2012 : AlexNet
    2017 : Transformer : AlphaZero
    2020 : GPT-3
    2022 : Diffusion models everywhere and very many other long things to say
''',
};

void _checkGeometry(Board board) {
  final cards = board.cards;
  for (var i = 0; i < cards.length; i++) {
    for (var j = i + 1; j < cards.length; j++) {
      final (a, b) = (cards[i], cards[j]);
      expect(
        a.x < b.x + b.w + 7.9 &&
            b.x < a.x + a.w + 7.9 &&
            a.y < b.y + b.h + 7.9 &&
            b.y < a.y + a.h + 7.9,
        isFalse,
        reason: '${a.text} / ${b.text}',
      );
    }
  }
  final byId = {for (final c in cards) c.id: c};
  for (final e in board.edges) {
    final route = edgeRoute(
      e,
      edgeBoxOf(byId[e.from]!),
      edgeBoxOf(byId[e.to]!),
    )!;
    expect(route, hasLength(2));
    for (final c in cards.where((c) => c.id != e.from && c.id != e.to)) {
      for (var k = 0; k <= 100; k++) {
        final x = route[0].$1 + (route[1].$1 - route[0].$1) * k / 100;
        final y = route[0].$2 + (route[1].$2 - route[0].$2) * k / 100;
        expect(
          x > c.x && x < c.x + c.w && y > c.y && y < c.y + c.h,
          isFalse,
          reason: '${e.id} through ${c.text}',
        );
      }
    }
  }
  final frames = {for (final f in board.frames) f.id: f};
  for (final c in cards.where((c) => c.frame != null)) {
    final f = frames[c.frame]!;
    expect(c.x, greaterThanOrEqualTo(f.x), reason: '${c.text}');
    expect(c.x + c.w, lessThanOrEqualTo(f.x + f.w), reason: '${c.text}');
    expect(c.y, greaterThanOrEqualTo(f.y + 24), reason: '${c.text}');
    expect(c.y + c.h, lessThanOrEqualTo(f.y + f.h), reason: '${c.text}');
  }
  for (var i = 0; i < board.frames.length; i++) {
    for (var j = i + 1; j < board.frames.length; j++) {
      final (a, b) = (board.frames[i], board.frames[j]);
      expect(b.x >= a.x + a.w || b.y >= a.y + a.h, isTrue);
    }
  }
}

void main() {
  for (final MapEntry(key: name, value: source) in _samples.entries) {
    test('$name keeps the layout rules', () {
      final board = mermaidTextBoard(source);
      expect(board.layout, 'free');
      _checkGeometry(board);
    });
  }

  test('periods in a row, events below, joined by a line', () {
    final board = mermaidTextBoard(_samples['social']!);
    expect(board.title, 'History of Social Media Platform');
    final periods = board.cards.where((c) => !c.id.contains('.')).toList();
    expect(periods.map((c) => c.text), ['2002', '2004', '2005', '2006']);
    expect(periods.map((c) => c.y).toSet(), hasLength(1));
    expect(board.edges, hasLength(3));
    final google = board.cards.firstWhere((c) => c.text == 'Google');
    expect(google.x, periods[1].x);
    expect(google.y, greaterThan(periods[1].y));
    expect(mermaidTextBoard(_samples['social']!, title: 'Mine').title, 'Mine');
  });

  test('sections are frames with their own colour', () {
    final board = mermaidTextBoard(_samples['thesis']!);
    expect(board.frames, hasLength(2));
    expect(board.frames.map((f) => f.extra['color']).toSet(), hasLength(2));
    expect(board.cards.map((c) => c.text), contains('Entrevistas\ne análise'));
    expect(board.cards.where((c) => c.id.startsWith('p0.')), hasLength(2));
  });

  test('TD runs downwards; times and addresses stay whole', () {
    final board = mermaidTextBoard(_samples['releases']!);
    final periods = board.cards.where((c) => !c.id.contains('.')).toList();
    expect(periods.map((c) => c.x).toSet(), hasLength(1));
    expect(periods[1].y, greaterThan(periods[0].y));
    final texts = board.cards.map((c) => c.text);
    expect(texts, contains('First build at 10:30'));
    expect(texts, contains('Docs on https://example.org'));
  });

  test('entities, quotes, comments and Windows lines', () {
    final board = mermaidTimelineBoard(
      'timeline\r\n %% c\r\n accTitle: a\r\n "A #amp; B" :x#59;;\r\n',
    );
    expect(board.cards.map((c) => c.text), ['A & B', 'x;']);
  });

  test('what cannot be drawn is refused with its line', () {
    for (final line in [
      ': orphan',
      '2004 :',
      '2004 : a : : b',
      'section',
      'title',
    ]) {
      expect(
        () => mermaidTimelineBoard('timeline\n$line'),
        throwsA(isA<MermaidParseError>().having((e) => e.line, 'line', 2)),
        reason: line,
      );
    }
    expect(() => mermaidTimelineBoard('timeline BT\nA'), throwsFormatException);
    expect(() => mermaidTimelineBoard('timeline'), throwsFormatException);
  });
}
