import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  const head =
      '#import "@preview/fletcher:0.5.8"\n'
      '#show: tylog.note.with(id: "a", title: "a@b, 12\\" pipe")\n\n';
  List<String> cited(String body) =>
      scanNote('notes/a.typ', '$head$body').citations;

  test('a quote in text hides no citation', () {
    expect(cited('A 12" pipe, see @smith2020.\n\nAnd @jones.'), [
      'jones',
      'smith2020',
    ]);
    expect(cited('"As said" @smith2020 "and so on"'), ['smith2020']);
    expect(cited('- one [a "b] and @smith2020'), ['smith2020']);
  });

  test('a string in code holds none', () {
    expect(cited('#link("mailto:x@example.org")[Write] @smith2020'), [
      'smith2020',
    ]);
    expect(cited('#let me = "x@example.org"\nSee @smith2020'), ['smith2020']);
    expect(cited('#text(fill: red)[see 12" and @smith2020]'), ['smith2020']);
    expect(cited('#a.b("@x").c("@y")[@z]'), ['z']);
    expect(cited('#{ let x = "@x" } @z'), ['z']);
    expect(cited('#cite(<smith2020>, supplement: "@p")'), ['smith2020']);
  });

  test('an address holds none, and hides none after it', () {
    expect(cited('https://example.org/@user/1 and @smith2020 // @no'), [
      'smith2020',
    ]);
  });
}
