import 'package:anthorum_core/anthorum_core.dart';

import 'index_links.dart';

const _topics = {
  'garden': ['Tomato beds', 'Compost notes', 'Rain barrel', 'Seed swap'],
  'music': ['Scales', 'Concert list', 'Piano lessons', 'Recordings'],
  'travel': ['Lisbon walk', 'Train times', 'Packing list', 'Mountain hut'],
  'cooking': ['Bread starter', 'Soup for ten', 'Jam', 'Spice shelf'],
  'electronics': ['Sensor hub', 'Battery test', 'Solder tips', 'Old radio'],
  'history': ['City walls', 'Map of 1750', 'Letters', 'The old harbour'],
};

/// 64 made-up pages: six topics of ten that link inside and a little across,
/// with articles (added, finished), projects with parts, long and Cyrillic
/// titles, and four pages nobody links to.
VaultIndex madeUpBox() {
  final notes = <NoteRef>[];
  final back = <String, List<String>>{};
  void link(String from, String to) => (back[to] ??= []).add(from);
  final topics = _topics.keys.toList();
  for (final (t, topic) in topics.indexed) {
    for (var i = 0; i < 10; i++) {
      final names = _topics[topic]!;
      final path = 'notes/$topic-$i.typ';
      final article = i >= 7;
      final day = DateTime(2026, 11, 1 + t * 4 + i);
      String iso(DateTime d) => d.toIso8601String().substring(0, 10);
      notes.add(
        NoteRef(
          id: '$topic-$i',
          path: path,
          title: switch (i) {
            0 => '${topic[0].toUpperCase()}${topic.substring(1)} plan',
            5 => 'A very long title about $topic that does not fit anywhere',
            6 => 'Заметка о $topic',
            _ => i < 5 ? names[i - 1] : '${names[i - 7]}, an article',
          },
          kind: i == 0
              ? 'project'
              : article
              ? 'article'
              : 'note',
          outgoingLinks: const [],
          tags: [
            topic,
            if (i.isEven) '$topic-ideas',
            if (i == 4) topics[(t + 1) % topics.length],
          ],
          partOf: [
            if (i > 0 && i < 5) '$topic-0',
            if (i == 5 || i == 6) '$topic-1',
          ],
          date: iso(day),
          modifiedMillis: day.millisecondsSinceEpoch,
          properties: {
            if (article) 'finished': iso(day.add(const Duration(days: 3))),
          },
        ),
      );
      if (i > 0) link(path, 'notes/$topic-${i ~/ 3}.typ');
      if (i == 4) link(path, 'notes/${topics[(t + 1) % topics.length]}-0.typ');
    }
  }
  for (var i = 0; i < 4; i++) {
    notes.add(
      NoteRef(
        id: 'loose-$i',
        path: 'notes/loose-$i.typ',
        title: 'Loose page $i',
        outgoingLinks: const [],
        modifiedMillis: DateTime(2026, 12).millisecondsSinceEpoch,
      ),
    );
  }
  return withOutgoingLinks(
    VaultIndex(
      notesByPath: {for (final n in notes) n.path: n},
      backlinksByTarget: back,
    ),
  );
}
