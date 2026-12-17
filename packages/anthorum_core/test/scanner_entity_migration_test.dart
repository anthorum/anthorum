import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

// Note: NoteRef.properties is only populated via the typst-query inspector
// path (`_queriedNote`); the pure fallback parser (`scanNote`/`_fallbackNote`)
// always reports `properties: {}` regardless of the raw header text. So
// `kind` is verified by re-parsing with `scanNote` (which the fallback path
// does read from the header), while the properties dictionary itself is
// verified against the migrated header's raw text.
void main() {
  group('migrateEntityTypeToKind', () {
    test('folds properties["type"] into kind when kind is generic', () {
      const source = '''
#import "@local/tylog:0.1.0": tylog
#show: tylog.note.with(
  id: "n1",
  title: "Alice",
  kind: "note",
  date: none,
  tags: (),
  aliases: (),
  project: none,
  properties: ("type": "person",),
)

Body text.
''';

      final migrated = migrateEntityTypeToKind(source);
      final note = scanNote('notes/n1.typ', migrated);

      expect(note.kind, 'person');
      expect(migrated, contains('kind: "person"'));
      expect(migrated, isNot(contains('"type"')));
    });

    // Typst allows a bare identifier as a dictionary key, and two real notes in
    // the vault use it (`properties: (type: "person",)`). The property reader
    // only accepted quoted keys, so the migration read no `type` at all and
    // silently left them as generic notes.
    test('folds a bare-identifier type key, not just a quoted one', () {
      const source = '''
#show: tylog.note.with(
  id: "20260715-001417-fernandomarson",
  title: "FernandoMarson",
  kind: "note",
  date: none,
  tags: (),
  aliases: (),
  project: none,
  properties: (type: "person",),
)
''';

      final migrated = migrateEntityTypeToKind(source);

      expect(scanNote('notes/n1.typ', migrated).kind, 'person');
      expect(migrated, isNot(contains('type:')));
    });

    test('is idempotent', () {
      const source = '''
#show: tylog.note.with(
  id: "n1",
  title: "Alice",
  kind: "note",
  properties: ("type": "person",),
)
''';

      final once = migrateEntityTypeToKind(source);
      final twice = migrateEntityTypeToKind(once);

      expect(twice, once);
    });

    test('leaves an already-specific kind unchanged (no type property)', () {
      const source = '''
#show: tylog.note.with(
  id: "p1",
  title: "Project One",
  kind: "project",
)
''';

      final migrated = migrateEntityTypeToKind(source);

      expect(migrated, source);
    });

    test('does not clobber an already-specific kind even with a type '
        'property present', () {
      const source = '''
#show: tylog.note.with(
  id: "loc1",
  title: "Somewhere",
  kind: "place",
  properties: ("type": "person",),
)
''';

      final migrated = migrateEntityTypeToKind(source);

      expect(migrated, source);
    });

    test('preserves other properties untouched', () {
      const source = '''
#show: tylog.note.with(
  id: "n1",
  title: "Alice",
  kind: "note",
  properties: ("type": "person", "role": "friend",),
)
''';

      final migrated = migrateEntityTypeToKind(source);
      final note = scanNote('notes/n1.typ', migrated);

      expect(note.kind, 'person');
      expect(migrated, contains('"role": "friend"'));
      expect(migrated, isNot(contains('"type"')));
    });

    test('T22 only the kind value and the type entry change; raw Typst values, '
        'comments and layout stay as written', () {
      String header({required String kind, required String props}) =>
          '#import "/_system/tylog.typ" as tylog\n'
          '#show: tylog.note.with(\n'
          '  id: "n1", // keep this comment\n'
          '  title: "Alice",\n'
          '  kind: $kind,\n'
          '  date:   "2026-01-02",\n'
          '  tags: ("a", "person"),\n'
          '  aliases: ("Al",),\n'
          '  project: none,\n'
          '  properties: $props,\n'
          ')\n\nBody.\n';
      const values =
          '"nest": (x: 1, y: (2, 3)),\n'
          '    "gone": none,\n'
          '    "when": datetime(year: 2026, month: 1, day: 2),\n'
          '    "rich": [some *text*],\n'
          '    "quote": "say \\"hi\\"",\n'
          '    "list": ("p", "q"),\n'
          '    "n": 3,\n'
          '    "ok": true,';
      final source = header(
        kind: '"note"',
        props: '(\n    "type": "person",\n    $values\n  )',
      );
      final migrated = migrateEntityTypeToKind(source);
      expect(migrated, header(kind: '"person"', props: '(\n    $values\n  )'));
      final before = scanNote('notes/n1.typ', source);
      final after = scanNote('notes/n1.typ', migrated);
      expect(after.kind, 'person');
      expect(after.tags, before.tags);
      expect(after.aliases, before.aliases);
      expect(after.title, before.title);
    });

    test('T22 a header without kind gets one; the only property goes and '
        'leaves an empty dictionary', () {
      const source =
          '#show: tylog.note.with(\n  id: "n1",\n  title: "A",\n'
          '  properties: (type: "person"),\n)\n';
      expect(
        migrateEntityTypeToKind(source),
        '#show: tylog.note.with(\n  id: "n1",\n  title: "A",\n'
        '  properties: (:),\n  kind: "person",\n)\n',
      );
    });
  });
}
