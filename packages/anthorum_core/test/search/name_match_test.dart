import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

NoteRef _page(
  String id,
  String title, {
  String kind = 'note',
  List<String> aliases = const [],
}) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: title,
  kind: kind,
  aliases: aliases,
  outgoingLinks: const [],
);

void main() {
  List<String> rank(
    List<NoteRef> pages,
    String typed, [
    Map<String, int> recency = const {},
  ]) => [
    for (final note in NameQuery(
      typed,
      recency: recency,
    ).rank(pages.reversed.map(PageNames.new)))
      note.id,
  ];

  test('the place of the match decides first', () {
    final pages = [
      _page('1', 'Tea', kind: 'article'),
      _page('2', 'Drink', aliases: ['tea']),
      _page('3', 'Teapot', kind: 'project'),
      _page('4', 'Green tea', kind: 'project'),
      _page('5', 'Cup', aliases: ['tea cup']),
      _page('tea-6', 'Leaves'),
      _page('7', 'Steamer', kind: 'project'),
      _page('8', 'Boat', aliases: ['steamship']),
      _page('9-tea', 'Last'),
      _page('10', 'Coffee'),
    ];
    expect(rank(pages, ' TEA '), [
      '1', '2', '3', '4', '5', 'tea-6', '7', '8', '9-tea', //
    ]);
  });

  test('equal matches: kind, then opened last, then title', () {
    final pages = [
      _page('project', 'Garden', kind: 'project'),
      _page('note', 'Garden'),
      _page('article', 'Garden', kind: 'article'),
    ];
    expect(rank(pages, 'garden'), ['project', 'note', 'article']);
    final notes = [_page('a', 'Garden A'), _page('b', 'Garden B')];
    expect(rank(notes, 'gard'), ['a', 'b']);
    expect(rank(notes, 'gard', {'notes/b.typ': 0}), ['b', 'a']);
  });

  test('accents and the other script do not count', () {
    final pages = [_page('a', 'Ação'), _page('i', 'Москва')];
    expect(rank(pages, 'acao'), ['a']);
    expect(rank(pages, 'AÇÃO'), ['a']);
    expect(rank(pages, 'moskva'), ['i']);
    expect(rank(pages, ''), isEmpty);
  });
}
