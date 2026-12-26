import 'dart:math' as math;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

bool _overlap(EdgeBox a, EdgeBox b, double gap) =>
    a.x < b.x + b.w + gap &&
    b.x < a.x + a.w + gap &&
    a.y < b.y + b.h + gap &&
    b.y < a.y + a.h + gap;

/// What is wrong with the drawing: covered cards and labels, lines through
/// cards, and cards sticking out of their frame or lying in another one.
List<String> _problems(Board board) {
  final out = <String>[];
  final boxes = {for (final c in board.cards) c.id: edgeBoxOf(c)};
  final routes = <String, List<(double, double)>>{};
  for (final e in board.edges) {
    final route = edgeRoute(e, boxes[e.from]!, boxes[e.to]!);
    if (route == null) {
      out.add('${e.id} is not drawn');
    } else {
      routes[e.id] = route;
    }
  }
  for (var i = 0; i < board.cards.length; i++) {
    for (var j = i + 1; j < board.cards.length; j++) {
      final a = board.cards[i], b = board.cards[j];
      if (_overlap(boxes[a.id]!, boxes[b.id]!, 8)) {
        out.add('${a.text} on ${b.text}');
      }
    }
  }
  bool inside(double x, double y, EdgeBox b) =>
      x > b.x + 1 && x < b.x + b.w - 1 && y > b.y + 1 && y < b.y + b.h - 1;
  for (final e in board.edges) {
    final r = routes[e.id];
    if (r == null) continue;
    for (final c in board.cards) {
      if (c.id == e.from || c.id == e.to) continue;
      final hit = [
        for (var k = 0; k + 1 < r.length; k++)
          for (var s = 0; s <= 200; s++)
            if (inside(
              r[k].$1 + (r[k + 1].$1 - r[k].$1) * s / 200,
              r[k].$2 + (r[k + 1].$2 - r[k].$2) * s / 200,
              boxes[c.id]!,
            ))
              s,
      ];
      if (hit.isNotEmpty) out.add('${e.from}->${e.to} through ${c.text}');
    }
  }
  final labels = <(String, EdgeBox)>[];
  for (final e in board.edges) {
    if (e.label.isEmpty || routes[e.id] == null) continue;
    final (x, y) = routeMidpoint(routes[e.id]!, at: edgeLabelAt(e));
    final lines = e.label.split('\n');
    final w = 7.0 * lines.map((l) => l.length).reduce(math.max) + 8;
    final h = 18.0 * lines.length;
    labels.add((e.label, (x: x - w / 2, y: y - h / 2, w: w, h: h)));
  }
  for (var i = 0; i < labels.length; i++) {
    for (var j = i + 1; j < labels.length; j++) {
      if (_overlap(labels[i].$2, labels[j].$2, 0)) {
        out.add('label ${labels[i].$1} on label ${labels[j].$1}');
      }
    }
    for (final c in board.cards) {
      if (_overlap(labels[i].$2, boxes[c.id]!, 0)) {
        out.add('label ${labels[i].$1} on ${c.text}');
      }
    }
  }
  for (final f in board.frames) {
    final frame = (
      x: f.x.toDouble(),
      y: f.y.toDouble(),
      w: f.w.toDouble(),
      h: f.h.toDouble(),
    );
    for (final c in board.cards) {
      if (c.frame == f.id) {
        if (c.x < f.x ||
            c.y < f.y + 24 ||
            c.x + c.w > f.x + f.w ||
            c.y + c.h > f.y + f.h) {
          out.add('${c.text} outside ${f.title}');
        }
      } else if (_overlap(boxes[c.id]!, frame, 0)) {
        out.add('${c.text} in ${f.title}');
      }
    }
    for (final other in board.frames) {
      if (other.id != f.id &&
          _overlap(frame, (
            x: other.x.toDouble(),
            y: other.y.toDouble(),
            w: other.w.toDouble(),
            h: other.h.toDouble(),
          ), 0)) {
        out.add('${f.title} on ${other.title}');
      }
    }
  }
  return out;
}

const _samples = {
  'shop': '''
usecase-beta
actor Customer
actor Admin as "Shop admin"
actor Bank
systemBoundary Web shop
  (Browse products)
  checkout("Check out")
  (Pay)
  login(Log in)
  (Apply coupon)
  (Manage stock)
end
Customer --> (Browse products)
Customer --> checkout : starts
checkout ..> : include login
checkout ..> (Pay) : include
(Apply coupon) ..> checkout : extend
Admin --> (Manage stock)
Admin --> login
(Pay) --> Bank
note for checkout "Needs a basket<br>with one item"
''',
  'big': '''
usecase
title Research platform
actor Student
actor Supervisor
actor Guest
actor Librarian
actor Service["Mail service"]
Student --|> Guest
systemBoundary Library
  (Search papers)
  (Borrow book)
  (Return book)
  (Renew loan)
  (Check fines)
end
systemBoundary Thesis portal
  (Submit draft)
  (Review draft)
  (Check plagiarism)
  (Send reminder)
  (Archive)
  [Export report]
end
(Read news)
Guest -- (Search papers)
Guest --> (Read news)
Student --> (Borrow book)
Student --> (Return book)
Student --> (Submit draft)
Student -- "sometimes" --> (Renew loan)
Librarian --o (Borrow book)
Librarian --x (Check fines)
Supervisor -->|weekly| (Review draft)
(Borrow book) ..> (Check fines) : include
(Renew loan) ..> (Borrow book) : extend
(Submit draft) ..> (Check plagiarism) : include
(Check plagiarism) ..> (Send reminder) : include
(Send reminder) --> Service
(Submit draft) ..> (Send reminder) : include
(Archive) <.. (Review draft) : include
note for Student "Enrolled this year"
note for (Archive) "Ten years"
''',
  'clinic': '''
usecase
actor Doente
actor Médica
actor Система
systemBoundary Clínica
  (Marcar consulta)
  (Ver receita)
  (Записать визит)
  (Autenticar)
end
Doente --> (Marcar consulta)
Doente --> (Ver receita)
Médica --> (Ver receita)
Médica --> (Записать визит)
(Marcar consulta) ..> (Autenticar) : include
(Ver receita) ..> (Autenticar) : include
(Autenticar) --> Система
note for (Autenticar) "Com cartão"
''',
  'tools': '''
usecase-beta
actor Developer
(Build)
(Test)
(Release)
Developer --> (Build)
Developer --> (Test)
(Release) ..> (Build) : include
(Release) ..> (Test) : include
(Build) <|-- (Release)
''',
};

void main() {
  for (final MapEntry(key: name, value: source) in _samples.entries) {
    for (final direction in ['LR', 'RL', 'TB', 'BT']) {
      test('$name is drawn cleanly $direction', () {
        final board = mermaidUseCaseBoard(
          source.replaceFirst('\n', '\ndirection $direction\n'),
        );
        expect(_problems(board), isEmpty);
        expect(Board.fromJson(board.toJson()).toJson(), board.toJson());
      });
    }
  }

  Board draw(String body) => mermaidUseCaseBoard('usecase\n$body');

  test('actors stand outside the boundary, on both sides', () {
    final board = mermaidUseCaseBoard(_samples['shop']!);
    final frame = board.frames.single;
    BoardCard actor(String name) =>
        board.cards.firstWhere((c) => c.text == '«actor»\n$name');
    expect(actor('Customer').x + actor('Customer').w, lessThan(frame.x));
    expect(actor('Bank').x, greaterThan(frame.x + frame.w));
    expect(actor('Shop admin').extra['shape'], 'round');
  });

  test('shapes, relations and titles', () {
    final board = draw(
      'title T\nactor A\nactor B\n(One)\ntwo[Two]\nA --|> B\n'
      'two ..> : extend One\nA --> (One):::hot\n',
    );
    expect(board.title, 'T');
    expect(board.cards.map((c) => c.extra['shape']), [
      'round',
      'round',
      'stadium',
      null,
    ]);
    expect(board.edges.map((e) => edgeStyleOf(e).head), [
      'inherit',
      'arrow',
      'arrow',
    ]);
    expect(board.edges[1].label, '«extend»');
    expect(edgeStyleOf(board.edges[1]).style, 'dashed');
  });

  test('what only colours or describes is skipped', () {
    expect(
      draw(
        '%% c\naccTitle: t\naccDescr {\n w\n}\nclassDef a fill:#fff\n'
        'class x a\nstyle x fill:#000\nclick x "u"\nactor x;\r',
      ).cards,
      hasLength(1),
    );
  });

  test('refused lines say where', () {
    const bad = {
      'json t': 2,
      'just words': 2,
      'end': 2,
      'systemBoundary A': 2,
      'systemBoundary A\nsystemBoundary B': 3,
      'note for Nobody "x"': 2,
      'direction up': 2,
      'A --> A': 2,
      'A -->': 2,
      'x((Circle))': 2,
    };
    for (final MapEntry(key: body, value: line) in bad.entries) {
      expect(
        () => draw(body),
        throwsA(isA<MermaidParseError>().having((e) => e.line, 'line', line)),
        reason: body,
      );
    }
  });
}
