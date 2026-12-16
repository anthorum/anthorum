import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

String _headerWith(String properties) =>
    '#show: tylog.note.with(\n'
    '  id: "a",\n'
    '  title: "A",\n'
    '  kind: "person",\n'
    '  properties: $properties,\n'
    ')\n\nBody\n';

void main() {
  group('T73 adding a property and removing it again', () {
    final cases = <String, String>{
      'trailing comma': '("a": 1,)',
      'no trailing comma': '("a": 1)',
      'nested list with trailing commas': '("a": 1, "b": (1, 2,),)',
      'space before the close': '("a": "x", )',
      'space before the close, no comma': '("a": 1 )',
      'empty dictionary': '(:)',
      'one entry per line, trailing comma':
          '(\n    "a": 1,\n    "b": "two",\n  )',
      'one entry per line, no trailing comma':
          '(\n    "a": 1,\n    "b": "two"\n  )',
      'one entry per line, only one entry': '(\n    "a": 1,\n  )',
    };
    cases.forEach((name, props) {
      test('$name gives back the original header', () {
        final original = _headerWith(props);
        final added = replaceNoteProperty(original, 'zz', 'v');
        expect(scanNote('notes/a.typ', added).kind, 'person');
        expect(added, contains('"zz": "v"'));
        expect(removeNoteProperty(added, 'zz'), original);
      });
    });

    test('a header with no properties argument: the remove leaves an empty '
        'dictionary that reads as no properties', () {
      const original =
          '#show: tylog.note.with(\n  id: "a",\n  title: "A",\n  kind: "person",\n)\n\nBody\n';
      final added = replaceNoteProperty(original, 'zz', 'v');
      expect(added, contains('properties: ("zz": "v",)'));
      final removed = removeNoteProperty(added, 'zz');
      // The argument stays, as an empty dictionary: it cannot be told apart
      // from a `properties: (:)` the author wrote, so it is not deleted.
      expect(removed, contains('properties: (:)'));
      expect(removed.replaceFirst('  properties: (:),\n', ''), original);
    });

    final three = <String, List<String>>{
      '("a": 1, "b": 2, "c": 3)': [
        '("b": 2, "c": 3)',
        '("a": 1, "c": 3)',
        '("a": 1, "b": 2)',
      ],
      '("a": 1, "b": 2, "c": 3,)': [
        '("b": 2, "c": 3,)',
        '("a": 1, "c": 3,)',
        '("a": 1, "b": 2,)',
      ],
      '(\n    "a": 1,\n    "b": 2,\n    "c": 3,\n  )': [
        '(\n    "b": 2,\n    "c": 3,\n  )',
        '(\n    "a": 1,\n    "c": 3,\n  )',
        '(\n    "a": 1,\n    "b": 2,\n  )',
      ],
      '(\n    "a": 1,\n    "b": 2,\n    "c": 3\n  )': [
        '(\n    "b": 2,\n    "c": 3\n  )',
        '(\n    "a": 1,\n    "c": 3\n  )',
        '(\n    "a": 1,\n    "b": 2\n  )',
      ],
    };
    three.forEach((props, expected) {
      test(
        'removing the first, middle and last of ${props.replaceAll('\n', '\\n')}',
        () {
          const keys = ['a', 'b', 'c'];
          for (var i = 0; i < 3; i++) {
            expect(
              removeNoteProperty(_headerWith(props), keys[i]),
              _headerWith(expected[i]),
              reason: 'removing ${keys[i]}',
            );
          }
        },
      );
    });
  });
}
