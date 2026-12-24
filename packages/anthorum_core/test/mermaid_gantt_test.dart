import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

const _samples = {
  'thesis': '''
gantt
    title Plano de tese
    dateFormat YYYY-MM-DD
    section Revisão
    Leitura da literatura      :done, lit, 2026-01-05, 60d
    Escrita do estado da arte  :active, soa, after lit, 45d
    section Trabalho
    Protótipo                  :crit, proto, after soa, 3M
    Entrevistas                :int, 2026-05-01, 6w
    Análise                    :after int, 30d
    Entrega intercalar         :milestone, m1, after proto, 0d
    Defesa                     :milestone, 2026-12-15, 0d
''',
  'release': '''
gantt
  dateFormat  DD-MM-YYYY
  axisFormat  %d %b
  excludes    weekends, 25-12-2026
  todayMarker off
  section Code
    Design          :a1, 01-12-2026, 5d
    Build           :a2, after a1, 10d
    Review          :active, after a2, 3d
  section Ship
    Freeze          :vert, v1, 18-12-2026, 0d
    Release         :crit, milestone, after a2, 0d
    Fix             :3d;
''',
  'run': '''
gantt
  title Lab run
  dateFormat HH:mm
  axisFormat %H:%M
  Warm up     :w, 09:00, 30m
  Measure     :m, after w, 2h
  Cool down   :c, after m, 45m
  Break       :done, b, 10:00, until c
''',
  'big': '''
gantt
  dateFormat YYYY-MM-DD
  title Big project with a long list of work
  section Alpha
    One :a, 2026-01-01, 10d
    Two :b, after a, 10d
    Three :c, after b, 10d
    Four :d, after c, 10d
    Five :e, after d, 10d
    Six :f, after e, 10d
    Seven :g, after f, 10d
  section Beta with a rather long section name
    Eight :h, after g, 20d
    Nine :i, after h, 20d
    Ten :j, after i, 20d
    Eleven :k, after j, 20d
    Twelve :l, after k, 2d
    Thirteen :m, after c f, 2d
    Fourteen with a very long task name that cannot fit :n, after m, 1d
  section Gamma
    Fifteen :o, after l, 1w
    Sixteen :p, after o, 1w
    Seventeen :q, after p, 1w
    Eighteen :r, after q, 1w
    Nineteen :s, after r, 1w
    Twenty :t, after s, 1w
    Twenty one :milestone, after t, 0d
''',
};

BoardCard _named(Board b, String text) =>
    b.cards.firstWhere((c) => c.text == text);

/// The bar of the [i]-th task.
BoardCard _bar(Board b, int i) => b.cards.firstWhere((c) => c.id == 't$i');

List<String> _axis(Board b) => [
  for (final c in b.cards)
    if (c.id.startsWith('a')) c.text!,
];

void _checkGeometry(Board board) {
  final drawn = board.cards.where((c) => c.type != 'point').toList();
  for (var i = 0; i < drawn.length; i++) {
    for (var j = i + 1; j < drawn.length; j++) {
      final (a, b) = (drawn[i], drawn[j]);
      expect(
        a.x < b.x + b.w + 7.9 &&
            b.x < a.x + a.w + 7.9 &&
            a.y < b.y + b.h + 7.9 &&
            b.y < a.y + a.h + 7.9,
        isFalse,
        reason: '${a.id} ${a.text} / ${b.id} ${b.text}',
      );
    }
  }
  final cards = {for (final c in board.cards) c.id: c};
  for (final e in board.edges) {
    final (a, b) = (cards[e.from]!, cards[e.to]!);
    expect(a.x, b.x, reason: 'vertical');
    for (final c in drawn) {
      expect(
        a.x > c.x && a.x < c.x + c.w && a.y < c.y + c.h && b.y > c.y,
        isFalse,
        reason: '${e.id} through ${c.text}',
      );
    }
  }
  final frames = {for (final f in board.frames) f.id: f};
  for (final c in drawn.where((c) => c.frame != null)) {
    final f = frames[c.frame]!;
    expect(c.x, greaterThanOrEqualTo(f.x), reason: '${c.text}');
    expect(c.x + c.w, lessThanOrEqualTo(f.x + f.w), reason: '${c.text}');
    expect(c.y, greaterThanOrEqualTo(f.y + 24), reason: '${c.text}');
    expect(c.y + c.h, lessThanOrEqualTo(f.y + f.h), reason: '${c.text}');
  }
  for (var i = 1; i < board.frames.length; i++) {
    final (a, b) = (board.frames[i - 1], board.frames[i]);
    expect(b.y, greaterThanOrEqualTo(a.y + a.h));
  }
}

void main() {
  for (final MapEntry(key: name, value: source) in _samples.entries) {
    test('$name keeps the layout rules', () {
      final board = mermaidTextBoard(source);
      expect(board.layout, 'free');
      _checkGeometry(board);
      final right = board.cards
          .map((c) => c.x + c.w)
          .reduce((a, b) => a > b ? a : b);
      expect(right, inInclusiveRange(900, 1200));
      expect(_axis(board).length, inInclusiveRange(4, 12));
    });
  }

  Board gantt(String body) => mermaidGanttBoard('gantt\n$body');
  double days(Board b, int i, int ref) => _bar(b, i).w / _bar(b, ref).w;

  test('titles, sections and colours', () {
    final board = mermaidTextBoard(_samples['thesis']!);
    expect(board.title, 'Plano de tese');
    expect(mermaidTextBoard(_samples['thesis']!, title: 'Mine').title, 'Mine');
    expect(board.frames.map((f) => f.title), ['Revisão', 'Trabalho']);
    expect(_bar(board, 0).color, '#9e9e9e');
    expect(_bar(board, 2).color, '#c62828');
    expect(_bar(board, 1).color, isNot(_bar(board, 3).color));
    expect(cardShape(_bar(board, 5)), 'diamond');
  });

  test('after takes the latest end, until the earliest start', () {
    final board = gantt('''
A :a, 2026-01-01, 10d
B :b, 2026-01-01, 20d
C :after a b, 10d
D :d, 2026-01-01, until c
E :c, 2026-01-06, 1d''');
    expect(_bar(board, 2).x, closeTo(_bar(board, 1).x + _bar(board, 1).w, .1));
    expect(days(board, 3, 0), closeTo(.5, .01));
  });

  test('a task without a start follows the one before; end dates', () {
    final board = gantt('A :2026-01-01, 2026-01-11\nB :1w');
    expect(_bar(board, 1).x, closeTo(_bar(board, 0).x + _bar(board, 0).w, .1));
    expect(days(board, 1, 0), closeTo(.7, .01));
  });

  test('every duration unit', () {
    final board = gantt(
      'A :2026-01-01, 30d\nB :2026-01-01, 720h\nC :2026-01-01, 43200m\n'
      'D :2026-01-01, 2592000s\nE :2026-01-01, 1M\nF :2026-01-01, 1y',
    );
    for (var i = 1; i < 4; i++) {
      expect(days(board, i, 0), closeTo(1, .01));
    }
    expect(days(board, 4, 0), closeTo(31 / 30, .01));
    expect(days(board, 5, 0), closeTo(365 / 30, .01));
  });

  test('excluded days move the end as Mermaid counts them', () {
    // 2026-01-02 is a Friday.
    double length(String excludes) {
      final board = gantt(
        'excludes $excludes\nA :2026-01-02, 2d\nR :2026-01-02, 2026-01-03',
      );
      return days(board, 0, 1);
    }

    expect(length('weekends'), closeTo(4, .01));
    expect(length('saturday'), closeTo(3, .01));
    expect(length('2026-01-03, monday'), closeTo(4, .01));
  });

  test('date formats', () {
    for (final (format, a, b) in [
      ('DD/MM/YYYY', '01/02/2026', '03/02/2026'),
      ('X', '1760000000', '1760172800'),
      ('x', '1760000000000', '1760172800000'),
      ('YYYY-MM-DD HH:mm:ss', '2026-01-01 00:00:00', '2026-01-03 00:00:00'),
    ]) {
      final board = gantt('dateFormat $format\nA :$a, $b\nB :$a, 1d');
      expect(days(board, 0, 1), closeTo(2, .01), reason: format);
    }
  });

  test('axis: ISO by default, axisFormat and tickInterval when given', () {
    expect(_axis(gantt('A :2026-01-01, 6d')).first, '2026-01-01');
    final board = gantt(
      'axisFormat %d/%m\ntickInterval 1week\nA :2026-01-05, 28d',
    );
    expect(_axis(board), ['05/01', '12/01', '19/01', '26/01', '02/02']);
  });

  test('a name sits in its bar or beside it', () {
    final board = gantt(
      'Fits :2026-01-01, 90d\nDoes not fit in one day :2026-02-01, 1d',
    );
    expect(_named(board, 'Fits').type, 'note');
    final beside = _named(board, 'Does not fit in one day');
    expect(beside.type, 'text');
    expect(beside.x, greaterThan(_bar(board, 1).x));
  });

  test('labels: quotes, entities, breaks, Cyrillic, Windows lines', () {
    final board = mermaidGanttBoard(
      'gantt\r\n  title "План";\r\n  accTitle: a\r\n  accDescr {\r\n x\r\n }\r\n'
      '  %% note\r\n  Чай#59;<br>кофе :2026-01-01, 60d;\r\n',
    );
    expect(board.title, 'План');
    expect(_named(board, 'Чай; кофе').type, 'note');
  });

  test('what cannot be drawn is refused with its line', () {
    for (final line in [
      'nonsense',
      'inclusiveEndDates',
      'tickInterval often',
      'weekend monday',
      'excludes someday',
      'A :soon',
      'A :2026-02-30, 1d',
      'A :after nobody, 1d',
      'A :2026-01-01, until nobody',
      'A :x, y, z, w',
      'A :2026-01-02, 2026-01-01',
      'A :1d',
    ]) {
      expect(
        () => gantt('$line\n'),
        throwsA(isA<MermaidParseError>().having((e) => e.line, 'line', 2)),
        reason: line,
      );
    }
    expect(
      () => gantt('A :a, after b, 1d\nB :b, after a, 1d'),
      throwsFormatException,
    );
    expect(
      () => gantt('A :a, 2026-01-01, 1d\nB :a, 2026-01-01, 1d'),
      throwsFormatException,
    );
    expect(() => gantt(''), throwsFormatException);
  });
}
