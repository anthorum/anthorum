import 'package:test/test.dart';
import 'package:anthorum_core/scanner.dart';

void main() {
  test('URL in skipped link arguments does not hide a ref note', () {
    final calls = locateTypstCalls(
      '#link("https://x.y/")[site] #tylog.ref-note("p")[P]',
    );

    expect(calls, hasLength(1));
    expect(calls.single.name, 'tylog.ref-note');
    expect(calls.single.source, contains('"p"'));
  });

  test('URL in markup does not hide a task', () {
    final calls = locateTypstCalls(
      'see https://x.y/ then #tylog.task(id: "t", text: "x")',
    );

    expect(calls, hasLength(1));
    expect(calls.single.name, 'tylog.task');
  });

  test('real line comments still hide calls', () {
    expect(locateTypstCalls('// note #tylog.ref-note("hidden")[H]'), isEmpty);
  });

  test('wanted calls inside markup content are found', () {
    final calls = locateTypstCalls('#strong[#tylog.ref-note("in")[I]]');

    expect(calls, hasLength(1));
    expect(calls.single.source, contains('"in"'));
  });

  test('wanted calls inside a skipped call content block are found', () {
    final calls = locateTypstCalls('#link("https://x/")[#tylog.tag("t")]');

    expect(calls, hasLength(1));
    expect(calls.single.name, 'tylog.tag');
  });

  test('URL in wanted call content does not hide subsequent calls', () {
    const source =
        '#tylog.task(id: "a", text: "x")[see https://x.y/ ok] #tylog.ref-note("after")[A]';
    final calls = locateTypstCalls(source);

    expect(calls, hasLength(2));
    expect(calls.first.name, 'tylog.task');
    expect(
      calls.first.end,
      lessThanOrEqualTo(source.indexOf(' #tylog.ref-note')),
    );
    expect(calls.last.name, 'tylog.ref-note');
    expect(calls.last.source, contains('"after"'));
  });

  test('links inside table cells stay visible', () {
    const source =
        '#table(columns: 2, [a #tylog.ref-note("t")[T]], [see https://x.y/ #tylog.ref-note("u")[U]])';
    final calls = locateTypstCalls(source);

    expect(calls.map((call) => call.name), [
      'tylog.ref-note',
      'tylog.ref-note',
    ]);
    expect(calls.last.source, contains('"u"'));
  });
}
