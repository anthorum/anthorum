import 'dart:math' as math;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

bool _overlap(EdgeBox a, EdgeBox b, double gap) =>
    a.x < b.x + b.w + gap &&
    b.x < a.x + a.w + gap &&
    a.y < b.y + b.h + gap &&
    b.y < a.y + a.h + gap;

/// What is wrong with the drawing: covered cards and labels, lines through
/// cards, and cards or frames sticking out of their frame.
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
        out.add('${a.id} ${a.text} on ${b.id} ${b.text}');
      }
    }
  }
  for (final e in board.edges) {
    final r = routes[e.id];
    if (r == null) continue;
    for (final c in board.cards) {
      if (c.type == 'point' || c.id == e.from || c.id == e.to) continue;
      final b = boxes[c.id]!;
      for (var k = 0; k + 1 < r.length; k++) {
        for (var s = 0; s <= 200; s++) {
          final x = r[k].$1 + (r[k + 1].$1 - r[k].$1) * s / 200;
          final y = r[k].$2 + (r[k + 1].$2 - r[k].$2) * s / 200;
          if (x > b.x + 1 &&
              x < b.x + b.w - 1 &&
              y > b.y + 1 &&
              y < b.y + b.h - 1) {
            out.add('${e.id} through ${c.text}');
            k = r.length;
            break;
          }
        }
        if (k >= r.length) break;
      }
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
        out.add('label ${labels[i].$1} on ${c.id} ${c.text}');
      }
    }
  }
  final frames = {for (final f in board.frames) f.id: f};
  for (final c in board.cards) {
    final f = frames[c.frame];
    if (f == null) continue;
    if (c.x < f.x ||
        c.y < f.y + 24 ||
        c.x + c.w > f.x + f.w ||
        c.y + c.h > f.y + f.h) {
      out.add('${c.id} ${c.text} outside ${f.title}');
    }
  }
  for (final a in board.frames) {
    for (final b in board.frames) {
      if (a.id == b.id ||
          a.x >= b.x + b.w ||
          b.x >= a.x + a.w ||
          a.y >= b.y + b.h ||
          b.y >= a.y + a.h) {
        continue;
      }
      // Frames that overlap must be nested.
      bool holds(BoardFrame o, BoardFrame i) =>
          i.x >= o.x &&
          i.y >= o.y &&
          i.x + i.w <= o.x + o.w &&
          i.y + i.h <= o.y + o.h;
      if (!holds(a, b) && !holds(b, a)) out.add('${a.title} cuts ${b.title}');
    }
  }
  return out;
}

const _samples = {
  'login': '''
sequenceDiagram
  actor U as User
  participant W as Web app
  participant A as Auth service
  U->>W: Open the page
  W->>+A: Check the session
  A-->>-W: No session
  alt password is right
    W->>A: Log in
    A-->>W: Token
  else wrong password
    A--xW: Refused
  else
    A-)W: Locked
  end
  Note over U,A: Everything is over TLS
''',
  'pipeline': '''
---
title: Nightly pipeline
---
sequenceDiagram
  autonumber
  box rgb(200,220,255) Lab machines
    participant S as Scheduler
    participant W as Worker
  end
  box Green Storage
    participant D@{ "type": "database" }
  end
  participant R as Reporter
  participant M as Mail
  participant Q as Queue
  loop every night
    S->>Q: enqueue jobs
    Q->>W: next job
    activate W
    W->>W: validate input<br/>and normalise
    par store
      W->>D: save the results of the run
    and report
      W->>R: summary
      R->>R: draw
      opt something failed
        R->>M: alert
        critical send
          M-->>S: sent
        option timeout
          M--)S: retry later
        end
      end
    end
    deactivate W
  end
  break queue is empty
    Q-->>S: nothing left
  end
  rect rgb(240,240,240)
    S<<->>D: sync
    S<<-->>Q: ping
    S->Q: a
    S-->Q: b
  end
  Note left of S: starts at 02:00
  Note right of Q: keeps 7 days
  Note over W: one at a time;
  Note over Q,D: a long note that goes on and on about retention rules and more
''',
  'lifecycle': '''
sequenceDiagram
  participant Professora
  Professora->>Aluno: Olá, começamos?
  create participant Б as Библиотека
  Aluno->>Б: найти книгу
  Note over Professora,Б: #quot;Sim#quot;
  create actor G as Guest
  Professora->>G: welcome
  destroy G
  G-xProfessora: bye
  destroy Б
  Aluno-xБ: close
  Professora->>Aluno: fim
''',
  'self': '''
sequenceDiagram
  A->>A: think
  A->>B: x
  B->>B: a much longer thought about the whole problem
  C->>C: last one<br>two<br>three
  Note right of C: after
''',
};

void main() {
  for (final MapEntry(key: name, value: source) in _samples.entries) {
    test('$name is drawn cleanly', () {
      final board = mermaidTextBoard(source);
      expect(_problems(board), isEmpty);
      expect(Board.fromJson(board.toJson()).toJson(), board.toJson());
    });
  }

  List<BoardEdge> messages(String body) => mermaidSequenceBoard(
    'sequenceDiagram\n$body',
  ).edges.where((e) => e.id.startsWith('m')).toList();

  test('every arrow has its ends and line', () {
    const arrows = {
      '->': ('none', 'none', 'solid'),
      '-->': ('none', 'none', 'dashed'),
      '->>': ('arrow', 'none', 'solid'),
      '-->>': ('arrow', 'none', 'dashed'),
      '-x': ('none', 'none', 'solid'),
      '--x': ('none', 'none', 'dashed'),
      '-)': ('open', 'none', 'solid'),
      '--)': ('open', 'none', 'dashed'),
      '<<->>': ('arrow', 'arrow', 'solid'),
      '<<-->>': ('arrow', 'arrow', 'dashed'),
    };
    for (final MapEntry(key: arrow, value: want) in arrows.entries) {
      final e = messages('web-app${arrow}B: hi').single;
      final style = edgeStyleOf(e);
      expect((style.head, style.tail, style.style), want, reason: arrow);
      expect(e.label, arrow.endsWith('x') ? 'hi ✕' : 'hi', reason: arrow);
    }
  });

  test('text, numbers, titles and line ends', () {
    expect(
      messages(
        'autonumber 10 5\r\nA->>B: a<br/>b;\r\nA->>B: #lt;x#gt; #59;\r\n'
        'autonumber off\r\nA->>B: c',
      ).map((e) => e.label),
      ['10. a\nb', '15. <x> ;', 'c'],
    );
    final board = mermaidSequenceBoard(
      'sequenceDiagram\n  title Order\n  participant A as "Мария"',
    );
    expect(board.title, 'Order');
    expect(board.cards.first.text, 'Мария');
    expect(
      mermaidSequenceBoard('sequenceDiagram\ntitle: T', title: 'Mine').title,
      'Mine',
    );
  });

  test('blocks are frames with their keyword, parents first', () {
    final board = mermaidSequenceBoard(
      'sequenceDiagram\nloop every minute\nalt ok\nA->>B: x\nelse no\n'
      'B->>A: y\nend\nend',
    );
    expect(board.frames.map((f) => f.title), ['loop every minute', 'alt ok']);
    expect(board.edges.where((e) => e.label == 'no'), hasLength(1));
  });

  test('what only colours or describes is skipped', () {
    expect(
      messages(
        '%% c\naccTitle: t\naccDescr {\n words\n}\nlinks A: {"a": "b"}\n'
        'style A fill:#fff\nA->>B: x',
      ),
      hasLength(1),
    );
  });

  test('refused lines say where', () {
    const bad = {
      'A->>B': 2,
      'nonsense': 2,
      'else x': 2,
      'end': 2,
      'loop x\nA->>B: y': 2,
      'loop x\nand y\nend': 3,
      'box x\nparticipant A': 2,
      'create participant C': 2,
      'create participant C\nA->>B: x': 3,
      'A->>B: x\ndestroy B': 3,
      'destroy Z': 2,
      'A-|\\B: x': 2,
      'Note above A: x': 2,
    };
    for (final MapEntry(key: body, value: line) in bad.entries) {
      expect(
        () => mermaidSequenceBoard('sequenceDiagram\n$body'),
        throwsA(isA<MermaidParseError>().having((e) => e.line, 'line', line)),
        reason: body,
      );
    }
  });
}
