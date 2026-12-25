import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

const _import = '#import "/_system/tylog.typ" as tylog';

List<String> _parts(String source) => [
  for (final part in pageParts(source)) part.heading ?? part.passage!.id,
];

void main() {
  group('page parts', () {
    test('a passage stands where its call is, however it is spaced', () {
      const source =
          '`id: "p1"`\n'
          '// id: "p2"\n'
          '= First\n'
          '#tylog.passage(id:"p1", page: 1, quote: "a")\n'
          '= Second\n'
          '#tylog.passage(id: "p2", page: 2, quote: "b")\n';
      expect(_parts(source), ['First', 'p1', 'Second', 'p2']);
    });

    test('headings in comments and raw text are not offered', () {
      const source =
          '/* old\n= In a comment\n*/\n'
          '= One\n'
          '````\n```\n= In a longer fence\n```\n= Still in it\n````\n'
          'text `raw\n= In inline raw\n` more\n'
          'empty raw `` here\n'
          '== Two <two>\n';
      expect(_parts(source), ['One', 'Two']);
    });

    test('a backtick or slashes in a quote hide nothing after it', () {
      const source =
          '#tylog.passage(id: "p1", page: 1, quote: "a ` // b")\n'
          '= After\n';
      expect(_parts(source), ['p1', 'After']);
    });
  });

  group('helper import', () {
    const call = '#tylog.task("a")[Do it]\n';

    test('one in a comment or raw text does not count', () {
      for (final dead in ['// $_import', '/* $_import */', '`$_import`']) {
        final text = '$dead\n$call';
        expect(withHelperImport(text), '$_import\n\n$text', reason: dead);
      }
    });

    test('a call in raw text needs no import', () {
      const text = 'Write `#tylog.task("a")[x]` for a task.\n';
      expect(withHelperImport(text), text);
    });

    test('a real one, or another way to import, is left alone', () {
      for (final live in [
        _import,
        '#import "/_system/tylog.typ": *',
        '#import "../_system/tylog.typ" as t',
      ]) {
        final text = '$live\n$call';
        expect(withHelperImport(text), text, reason: live);
      }
    });
  });

  group('content of a call', () {
    String content(String body) => locateTypstCalls(
      '#tylog.task("a")[$body] after',
      names: const {'tylog.task'},
    ).single.source;

    test('escaped brackets are text', () {
      expect(content(r'a \] b'), r'#tylog.task("a")[a \] b]');
      expect(content(r'a \[ b'), r'#tylog.task("a")[a \[ b]');
    });

    test('brackets in raw text are text', () {
      expect(content('a `]` b'), '#tylog.task("a")[a `]` b]');
      expect(content('a `[` b'), '#tylog.task("a")[a `[` b]');
    });

    test('a backtick alone does not lose the content', () {
      const body = '#link("x`y")[z]';
      expect(content(body), '#tylog.task("a")[$body]');
    });
  });
}
