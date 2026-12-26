import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef note(String path, String title, {List<String> aliases = const []}) =>
    NoteRef(
      id: path,
      path: path,
      title: title,
      aliases: aliases,
      outgoingLinks: const [],
    );

void main() {
  test(
    'finds titles, aliases, accents, and file stems by folded exact name',
    () {
      final lighting = note('notes/Lighting.typ', 'Lighting');
      final study = note('notes/Study.typ', 'Study', aliases: ['Light  Study']);
      final etica = note('notes/Etica.typ', 'Ética');
      final old = note('notes/Old Name.typ', 'A different title');
      final agriculture = note(
        'notes/Agriculture in Alentejo.typ',
        'Agriculture in Alentejo',
      );
      final notes = [lighting, study, etica, old, agriculture];

      expect(findExistingPage(notes, 'lighting'), same(lighting));
      expect(findExistingPage(notes, 'light study'), same(study));
      expect(findExistingPage(notes, 'etica'), same(etica));
      expect(findExistingPage(notes, 'Old Name'), same(old));
      expect(findExistingPage(notes, 'Agriculture'), isNull);
      expect(findExistingPage(notes, ''), isNull);
    },
  );

  test('a title or stem match wins over another page alias', () {
    final lighting = note('notes/Lighting.typ', 'Lighting');
    final color = note(
      'notes/Lighting and Color.typ',
      'Lighting and Color',
      aliases: ['lighting'],
    );
    expect(findExistingPage([color, lighting], 'lighting'), same(lighting));
    expect(
      findExistingPage([color, note('notes/Other.typ', 'Other')], 'lighting'),
      same(color),
    );
  });

  test('returns null when a folded name belongs to multiple paths', () {
    expect(
      findExistingPage([
        note('notes/Paris.typ', 'Paris'),
        note('notes/paris-copy.typ', 'paris'),
      ], 'PARIS'),
      isNull,
    );
  });
}
