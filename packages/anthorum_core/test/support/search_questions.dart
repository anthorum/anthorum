/// A made-up vault and questions with the page that must come first.
///
/// The app's test (`test/search/search_agreement_test.dart`) asks the same.
library;

String _page(
  String id,
  String title,
  String body, {
  List<String> aliases = const [],
  List<String> tags = const [],
  String kind = 'note',
}) =>
    '#show: anthorum.note.with(id: "$id", title: "$title", kind: "$kind", '
    'aliases: (${aliases.map((a) => '"$a",').join(' ')}), '
    'tags: (${tags.map((t) => '"$t",').join(' ')}))\n\n$body\n';

const _filler =
    'Coffee, mail, a walk by the river, lunch with the team, two calls and a '
    'long list of small things that had to be done before the evening. ';

/// Path to source.
final searchPages = <String, String>{
  'notes/plan.typ': _page('acao-1', 'Ação', 'Plano para o trimestre.'),
  'notes/tree.typ': _page('tree-1', 'Botânica', 'A árvore mais rápida.'),
  // The accent is a mark of its own behind the letter, as in macOS file names.
  'notes/homework.typ': _page(
    'lesson-1',
    'Escola',
    'Lic\u0327a\u0303o de casa.',
  ),
  'notes/hedgehog.typ': _page('ru-1', 'Ёжик', 'Ещё одна сказка.'),
  'notes/run.typ': _page('ru-2', 'Пробежка', 'Пять километров, мой район.'),
  'notes/stravinsky.typ': _page('music-1', 'Stravinsky', 'Concert notes.'),
  'notes/lisbon-trip-photos.typ': _page('trip-1', 'Album', 'Sea and tiles.'),
  'notes/projects/greenhouse/start.typ': _page('gh-1', 'Kick-off', 'Glass.'),
  'notes/lighting.typ': _page('light-1', 'Lighting', 'Lamps and switches.'),
  'notes/strip.typ': _page(
    'light-2',
    'LED strip',
    'Lights along the shelf.',
    aliases: ['Lightstrip'],
  ),
  'notes/sync-test.typ': _page('sync-1', 'Anthorum sync test', 'Three days.'),
  'notes/anthorum.typ': _page('app-1', 'Anthorum', 'The journal app.'),
  'notes/sync-notes.typ': _page('sync-2', 'Notes on Nextcloud', 'Sync, sync.'),
  'notes/test-of-sync.typ': _page('sync-3', 'Test of the sync', 'Short.'),
  'notes/zebra.typ': _page('animal-1', 'Animals', 'A zebra in the zoo.'),
  'notes/recipe.typ': _page(
    'food-1',
    'Pumpkin soup',
    'Pumpkin, onion and ginger.',
    tags: ['recipe'],
  ),
  'notes/person.typ': _page(
    'person-1',
    'Maria Example',
    'Met at the harbour.',
    aliases: ['Mimi'],
    kind: 'person',
  ),
  'notes/invoice.typ': _page('inv-1', 'Invoice 2026-11-12', 'Paid 12.50.'),
  'notes/meeting.typ': _page('meet-1', 'Meeting', 'Call on 2026-10-05.'),
  'notes/cafe.typ': _page('cafe-1', 'Café Übung', 'Naïve façade.'),
  // Long days that hold a word more often than the page about it.
  for (var day = 10; day < 20; day++)
    'daily/2026/03/2026-03-$day.typ': _page(
      '2026-03-$day',
      '2026-03-$day',
      '${_filler * 12}${'zebra harbour pumpkin sync anthorum ' * 3}'
          '${_filler * 12}',
      kind: 'daily',
    ),
};

/// Question to the path that must come first.
const searchQuestions = <String, String>{
  // Accents and letters
  'acao': 'notes/plan.typ',
  'Ação': 'notes/plan.typ',
  'AÇÃO': 'notes/plan.typ',
  'ac\u0327a\u0303o': 'notes/plan.typ',
  'arvore': 'notes/tree.typ',
  'árvore': 'notes/tree.typ',
  'arvore rapida': 'notes/tree.typ',
  'botanica': 'notes/tree.typ',
  'lição': 'notes/homework.typ',
  'licao casa': 'notes/homework.typ',
  'cafe ubung': 'notes/cafe.typ',
  'naive': 'notes/cafe.typ',
  'facade': 'notes/cafe.typ',
  'ежик': 'notes/hedgehog.typ',
  'ёжик': 'notes/hedgehog.typ',
  'еще': 'notes/hedgehog.typ',
  'пробежка': 'notes/run.typ',
  'мой': 'notes/run.typ',
  'Стравинский': 'notes/stravinsky.typ',
  // File and folder names
  'lisbon': 'notes/lisbon-trip-photos.typ',
  'trip photos': 'notes/lisbon-trip-photos.typ',
  'greenhouse': 'notes/projects/greenhouse/start.typ',
  // Names before text
  'lighting': 'notes/lighting.typ',
  'lights': 'notes/strip.typ',
  'lightstrip': 'notes/strip.typ',
  'led': 'notes/strip.typ',
  'anthorum': 'notes/anthorum.typ',
  'anthorum sync': 'notes/sync-test.typ',
  'sync test': 'notes/sync-test.typ',
  'nextcloud notes': 'notes/sync-notes.typ',
  'mimi': 'notes/person.typ',
  'example maria': 'notes/person.typ',
  'person-1': 'notes/person.typ',
  // Text: a short page about it before a long day that mentions it
  'zebra': 'notes/zebra.typ',
  'harbour': 'notes/person.typ',
  'ginger pumpkin': 'notes/recipe.typ',
  'soup pumpkin': 'notes/recipe.typ',
  'recipe': 'notes/recipe.typ',
  // Dates and numbers
  '2026-11-12': 'notes/invoice.typ',
  '2026-10-05': 'notes/meeting.typ',
  '2026-03-14': 'daily/2026/03/2026-03-14.typ',
  '12.50': 'notes/invoice.typ',
};
