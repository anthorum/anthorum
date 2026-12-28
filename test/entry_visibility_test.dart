import 'package:anthorum/entry_visibility.dart';
import 'package:anthorum/widgets/settings/maintenance_page.dart';
import 'package:anthorum_core/anthorum_core.dart' show NoteRef, VaultIndex;
import 'package:flutter_test/flutter_test.dart';

NoteRef _note(
  String path, {
  List<String> links = const [],
  Map<String, Object?> properties = const {},
}) => NoteRef(
  id: path,
  path: path,
  title: path,
  outgoingLinks: links,
  properties: properties,
);

VaultIndex _index(
  List<NoteRef> notes, [
  Map<String, List<String>> backlinks = const {},
]) => VaultIndex(
  notesByPath: {for (final note in notes) note.path: note},
  backlinksByTarget: backlinks,
);

/// What a first day has nothing for stays out of the menus (NU.10).
void main() {
  test('Graph shows once a page links to another', () {
    expect(showsGraph(null), isFalse);
    expect(showsGraph(_index([_note('a'), _note('b')])), isFalse);
    expect(
      showsGraph(
        _index(
          [_note('a')],
          {
            'a': ['a'],
          },
        ),
      ),
      isFalse,
    );
    expect(
      showsGraph(
        _index(
          [_note('a'), _note('b')],
          {
            'b': ['a'],
          },
        ),
      ),
      isTrue,
    );
  });

  test('Your year shows in December and January', () {
    for (var month = 1; month <= 12; month++) {
      expect(
        showsYearRecap(DateTime(2027, month, 1)),
        month == 1 || month == 12,
      );
    }
  });

  test('Linked pages shows once the page has a link either way', () {
    final alone = _index([_note('a')]);
    expect(showsLinkedPages(alone, 'a'), isFalse);
    expect(showsLinkedPages(alone, null), isFalse);
    expect(showsLinkedPages(null, 'a'), isFalse);
    expect(showsLinkedPages(alone, 'a', dayItems: 1), isTrue);
    expect(
      showsLinkedPages(
        _index([
          _note('a', links: ['b']),
        ]),
        'a',
      ),
      isTrue,
    );
    expect(
      showsLinkedPages(
        _index(
          [_note('a')],
          {
            'a': ['b'],
          },
        ),
        'a',
      ),
      isTrue,
    );
  });

  test('Older versions shows once there is one', () {
    expect(showsOlderVersions(0), isFalse);
    expect(showsOlderVersions(1), isTrue);
  });

  test('Clean up imported pages shows after an import', () {
    expect(hasImportedPages([_note('a')]), isFalse);
    expect(
      hasImportedPages([
        _note('a', properties: {'import_sha256': 'x'}),
      ]),
      isTrue,
    );
  });
}
