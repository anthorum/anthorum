import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  String note({Map<String, Object?> properties = const {}, String body = ''}) =>
      '${replaceNoteHeader('', NoteMetadataDraft(id: 'note-1', title: 'A note', kind: 'person', properties: properties))}$body';

  test('retargets body links and preserves labels', () {
    final source = note(body: 'See [[Old Name]] today.');
    final result = retargetLinks(source, links: {'Old Name': 'New Name'});
    expect(result, source.replaceFirst('[[Old Name]]', '[[New Name]]'));

    final labeled = note(body: '[[Old Name|the lab]]');
    expect(
      retargetLinks(labeled, links: {'Old Name': 'New Name'}),
      labeled.replaceFirst('[[Old Name|the lab]]', '[[New Name|the lab]]'),
    );
  });

  test('retargets links in header properties', () {
    final source = note(
      properties: {
        'organization': ['[[Old Name]]', '[[Other]]'],
      },
    );
    final result = retargetLinks(source, links: {'Old Name': 'New Name'});
    expect(scanNote('notes/a.typ', result).properties['organization'], [
      '[[New Name]]',
      '[[Other]]',
    ]);
  });

  test('leaves other targets, cases and labels untouched', () {
    final source = note(body: '[[Old Name 2]] [[old name]] [[Other|Old Name]]');
    expect(
      retargetLinks(source, links: {'Old Name': 'New Name'}),
      same(source),
    );
  });

  test('leaves raw spans, fenced raw blocks and comments byte for byte', () {
    final body = '''`[[Old Name]]`
```raw
[[Old Name]]
```
// [[Old Name]]''';
    final source = note(body: body);
    expect(
      retargetLinks(source, links: {'Old Name': 'New Name'}),
      same(source),
    );
  });

  test('keepWords preserves an unlabeled target as its label', () {
    final source = note(body: '[[Old Name]] [[Old Name|the lab]]');
    expect(
      retargetLinks(source, links: {'Old Name': 'id-9'}, keepWords: true),
      source.replaceFirst(
        '[[Old Name]] [[Old Name|the lab]]',
        '[[id-9|Old Name]] [[id-9|the lab]]',
      ),
    );
  });

  test('retargets id links in a header property and preserves the label', () {
    final source = note(
      properties: {
        'organization': ['[[id-1|Acme]]'],
      },
    );
    final before = scanNote('notes/a.typ', source);
    final result = retargetLinks(source, links: {'id-1': 'id-9'});
    expect(scanNote('notes/a.typ', result).properties['organization'], [
      '[[id-9|Acme]]',
    ]);
    final after = scanNote('notes/a.typ', result);
    expect(
      (after.id, after.title, after.kind),
      (before.id, before.title, before.kind),
    );
  });

  test('retargets selected plain header values ignoring case', () {
    for (final (value, expected) in <(Object, Object)>[
      (['old name', 'Other'], ['id-9', 'Other']),
      ('Old Name', 'id-9'),
    ]) {
      final source = note(properties: {'part_of': value, 'note': 'Old Name'});
      final before = scanNote('notes/a.typ', source);
      final result = retargetLinks(
        source,
        plain: {'Old Name': 'id-9'},
        plainKeys: {'part_of'},
      );
      final after = scanNote('notes/a.typ', result);
      expect(after.properties['part_of'], expected);
      expect(after.properties['note'], 'Old Name');
      expect(
        (after.id, after.title, after.kind),
        (before.id, before.title, before.kind),
      );
    }
  });

  test(
    'returns identical source when nothing matches, with or without header',
    () {
      final withHeader = note(body: 'No matching links.');
      expect(
        retargetLinks(withHeader, links: {'Old Name': 'New Name'}),
        same(withHeader),
      );
      const withoutHeader = 'plain text [[Other]]';
      expect(
        retargetLinks(withoutHeader, links: {'Old Name': 'New Name'}),
        same(withoutHeader),
      );
    },
  );
}
