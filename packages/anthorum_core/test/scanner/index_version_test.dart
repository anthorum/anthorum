import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('index and query versions match the current cache semantics', () {
    expect(kVaultIndexVersion, 29);
    expect(kVaultQueryVersion, 1);
  });

  test('fallback parser decodes arrays for every property key', () {
    const source = '''
#show: tylog.note.with(
  id: "a",
  title: "A",
  kind: "article",
  date: none,
  tags: (),
  aliases: (),
  project: none,
  properties: ("keywords": ("a", "b",),),
)
''';

    expect(scanNote('notes/a.typ', source).properties['keywords'], ['a', 'b']);
  });
}
