import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  group('refNoteCalls', () {
    test('finds a labeled call with exact span', () {
      const source = 'See #tylog.ref-note("a-id")[Alpha] now';

      final calls = refNoteCalls(source);

      expect(calls, hasLength(1));
      final call = calls.single;
      expect(call.start, 4);
      expect(
        source.substring(call.start, call.end),
        '#tylog.ref-note("a-id")[Alpha]',
      );
      expect(call.target, 'a-id');
      expect(call.args, '');
      expect(source.substring(call.labelStart!, call.labelEnd!), 'Alpha');
    });

    test('finds multiple calls and nested or escaped label brackets', () {
      const source =
          '#tylog.ref-note("x")[a [b] c] and #tylog.ref-note("y")[a \\] b]';

      final calls = refNoteCalls(source);

      expect(calls, hasLength(2));
      expect(
        source.substring(calls[0].labelStart!, calls[0].labelEnd!),
        'a [b] c',
      );
      expect(
        source.substring(calls[1].labelStart!, calls[1].labelEnd!),
        r'a \] b',
      );
    });

    test('decodes quote and backslash escapes in target', () {
      const source = r'#tylog.ref-note("say \"hi\" \\ ok")[l]';

      final calls = refNoteCalls(source);

      expect(calls, hasLength(1));
      expect(calls.single.target, 'say "hi" \\ ok');
    });

    test('preserves additional argument source', () {
      const source = '#tylog.ref-note("p", heading: "Intro")[Guide]';

      final call = refNoteCalls(source).single;

      expect(call.target, 'p');
      expect(call.args, ', heading: "Intro"');
      expect(source.substring(call.labelStart!, call.labelEnd!), 'Guide');
    });

    test('allows no label and ends after the call', () {
      const source = '#tylog.ref-note("only") followed by text';

      final call = refNoteCalls(source).single;

      expect(call.labelStart, isNull);
      expect(call.labelEnd, isNull);
      expect(source.substring(call.start, call.end), '#tylog.ref-note("only")');
    });

    test('allows an empty target and skips a non-string first argument', () {
      const source = '#tylog.ref-note("")[kept] #tylog.ref-note(id)[x]';

      final calls = refNoteCalls(source);

      expect(calls, hasLength(1));
      expect(calls.single.target, '');
      expect(
        source.substring(calls.single.labelStart!, calls.single.labelEnd!),
        'kept',
      );
    });

    test('skips raw spans, fenced blocks, comments, and other call names', () {
      const source = '''
`#tylog.ref-note("raw")[r]`
```typ
#tylog.ref-note("fenced")[f]
```
// #tylog.ref-note("line")[l]
/* #tylog.ref-note("block")[b] */
#tylog.date-ref("2024-01-01")[d]
''';

      expect(refNoteCalls(source), isEmpty);
    });

    test('raw finder returns raw and comment calls with absolute offsets', () {
      const source = '''
Markup #tylog.ref-note("markup")[m]
`#tylog.ref-note("raw")[r]`
```typ
#tylog.ref-note("fenced")[f]
```
// #tylog.ref-note("line")[l]
/* #tylog.ref-note("block")[b] */
https://x.org/a
''';

      final calls = rawRefNoteCalls(source);

      expect(calls, hasLength(4));
      expect(calls.map((call) => call.target), [
        'raw',
        'fenced',
        'line',
        'block',
      ]);
      for (final call in calls) {
        expect(
          source.substring(call.start, call.end),
          startsWith('#tylog.ref-note('),
        );
      }
      expect(calls.first.start, source.indexOf('#tylog.ref-note("raw")'));
      expect(calls.last.start, source.indexOf('#tylog.ref-note("block")'));
    });

    test('ignores an unbalanced call without throwing', () {
      expect(() => refNoteCalls('#tylog.ref-note("a"'), returnsNormally);
      expect(refNoteCalls('#tylog.ref-note("a"'), isEmpty);
    });
  });
}
