import '../board.dart';

typedef SeqMessage = ({String from, String to, String text, bool reply});
Board sequenceBoard(List<String> participants, List<SeqMessage> messages, {String id = 'sequence', String title = 'Sequence'}) {
  final names = [...participants];
  for (final message in messages) {
    if (!names.contains(message.from)) names.add(message.from);
    if (!names.contains(message.to)) names.add(message.to);
  }

  final cards = <BoardCard>[
    for (var i = 0; i < names.length; i++)
      BoardCard(id: names[i], type: 'note', text: names[i], x: i * 220, y: 0, w: 160, h: 48),
  ];
  final edges = <BoardEdge>[];
  final points = <String, List<String>>{for (final name in names) name: []};
  for (var k = 0; k < messages.length; k++) {
    final message = messages[k];
    final a = 'm${k}a';
    final b = 'm${k}b';
    final y = 88 + k * 50;
    cards.add(BoardCard(id: a, type: 'point', x: names.indexOf(message.from) * 220 + 80, y: y, w: 0, h: 0));
    cards.add(BoardCard(id: b, type: 'point', x: names.indexOf(message.to) * 220 + 80, y: y, w: 0, h: 0));
    points[message.from]!.add(a);
    points[message.to]!.add(b);
    edges.add(BoardEdge(id: 'm$k', from: a, to: b, label: message.text, extra: {
      'head': message.reply ? 'open' : 'arrow',
      'style': message.reply ? 'dashed' : 'solid',
    }));
  }
  for (final name in names) {
    var previous = name;
    final line = points[name]!;
    for (var n = 0; n < line.length; n++) {
      edges.add(BoardEdge(id: 'l:$name:$n', from: previous, to: line[n], extra: const {'head': 'none', 'style': 'dashed'}));
      previous = line[n];
    }
  }
  return Board(id: id, title: title, layout: 'free', cards: cards, edges: edges);
}
