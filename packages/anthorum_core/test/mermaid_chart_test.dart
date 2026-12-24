import 'dart:io';

import 'package:anthorum_core/src/diagram/board_source.dart';
import 'package:anthorum_core/src/diagram/mermaid/chart.dart';
import 'package:anthorum_core/src/diagram/mermaid/flowchart.dart';
import 'package:test/test.dart';

void main() {
  final examples = <String>[
    'pie showData\n title Research allocation\n"Experiments" : 42.5\n"Analysis" : 30\n"Writing" : 27.5',
    'xychart-beta\ntitle "Monthly measurements"\nx-axis "Month" [Jan, Feb, "March campaign"]\ny-axis "Change" -10 --> 20\nbar "Observed" [-4, 12, 18]\nline "Model" [1, 8, 15]',
    'xychart horizontal\ntitle "Latency by service"\nx-axis [Storage, Search, Index]\ny-axis "Seconds"\nbar "Before" [3, 5, 2]\nbar "After" [1, 3, 1]',
    'xychart\ntitle "Twenty-four observations"\nx-axis "Time" 0 --> 23\nline "Sensor" [${List.generate(24, (i) => i % 7 - 3).join(',')}]',
  ];
  for (var i = 0; i < examples.length; i++) {
    test('real chart $i is self-contained and bounded', () {
      final out = mermaidChartTypst(examples[i]);
      expect(out, startsWith('#block('));
      expect(out, contains('breakable: false'));
      expect(out, contains('size.width / 460pt'));
      expect(out, isNot(contains('#import')));
      expect(out, isNot(contains('NaN')));
    });
  }
  test('one slice is a full circle; showData and percentages in legend', () {
    final out = mermaidChartTypst('pie showData title Whole\n"Only" : 42.5');
    expect(out, contains('circle(radius: 100pt'));
    expect(out, contains('Only — 100.00% (42.5)'));
  });
  test('tiny slices retain individual legible legend rows', () {
    final out = mermaidChartTypst(
      'pie\n"Large" : 9999\n"Small" : .1\n"Tiny" : .01',
    );
    expect(out, contains('Small —'));
    expect(out, contains('Tiny —'));
    expect(out, isNot(contains('(9999.0)')));
    expect('polygon('.allMatches(out), hasLength(3));
  });
  test('Unicode, entities, line breaks and markup are strings', () {
    const label =
        'Ação Русский # \$ * #quot;ok#quot;<br>a<br/>b\\nc #lt;x#gt; #amp; #59;';
    final out = mermaidChartTypst('pie\r\n"$label" : 1;\r\n"Other" : 2;');
    expect(
      out,
      contains(
        typstStringLiteral(
          'Ação Русский # \$ * "ok"\na\nb\nc <x> & ; — 33.33%',
        ),
      ),
    );
  });
  test('signed decimals, defaults, unnamed plots and negative bars', () {
    final out = mermaidChartTypst(
      'xychart\nbar [+1.3, .6, 2.4, -.34]\nline [-1, 0, 1, 2]',
    );
    expect(out, contains('rect(width:'));
    expect(out, contains('line(end:'));
    expect(out, contains('-1.00000'));
  });
  test('quoted commas and escaped quotes in categories and series', () {
    final out = mermaidChartTypst(r'''xychart
x-axis "Título" ["a,b", "c \"d\""]
line "Série" [1,2]''');
    expect(out, contains('a,b'));
    expect(out, contains(r'c \"d\"'));
    expect(out, contains('Série'));
  });
  test('ignored descriptive and styling statements preserve chart', () {
    final out = mermaidChartTypst(
      'pie\n%% comment\nstyle A red\nclassDef red fill:red\nclass A red\n:::red\nclick A url\nlinkStyle 0 red\naccTitle: Accessible\naccDescr: Description\n"A" : 1',
    );
    expect(out, contains('100.00%'));
  });
  final refused = <String>[
    'pie\n"A" : 0',
    'pie\n"A" : -1',
    'pie\n"A" : NaN',
    'pie\nA : 1',
    'pie\n"A" : 1 junk',
    'pie\nshowData',
    'xychart\nbar []',
    'xychart\nline [1,,2]',
    'xychart\nline [NaN]',
    'xychart\nline [1 "label"]',
    'xychart\ny-axis [a,b]',
    'xychart\nx-axis 3 --> 1',
    'xychart\ny-axis 0 --> 0',
    'xychart\nx-axis ["a,b]',
    'xychart\nunknown input',
    'xychart horizontal junk',
    'xychart\nline [1,2]\nbar [1]',
    'xychart\nx-axis [a,b]\nline [1]',
  ];
  for (final input in refused) {
    test('refuses ${input.replaceAll('\n', ' / ')} with source line', () {
      expect(
        () => mermaidChartTypst(input),
        throwsA(
          isA<MermaidParseError>()
              .having((e) => e.line, 'line', input.split('\n').length)
              .having((e) => e.text, 'source', input.split('\n').last),
        ),
      );
    });
  }
  for (final input in ['', 'pie', 'xychart']) {
    test(
      'refuses empty chart $input',
      () => expect(
        () => mermaidChartTypst(input),
        throwsA(isA<MermaidParseError>()),
      ),
    );
  }
  final available =
      Process.runSync('sh', ['-c', 'command -v typst']).exitCode == 0;
  test('Typst compiles all real charts, full circle and narrow layout', () {
    final dir = Directory.systemTemp.createTempSync('mermaid-chart-');
    try {
      final source = File('${dir.path}/charts.typ');
      source.writeAsStringSync(
        '#set page(width: 520pt, height: auto, margin: 20pt)\n${[...examples, 'pie\n"Whole" : 1', 'pie\n"# \$ * #quot;quoted#quot;" : 1', 'xychart\nline [0]'].map(mermaidChartTypst).join('\n\n')}\n#block(width: 240pt)[${mermaidChartTypst(examples.first)}]',
      );
      final result = Process.runSync('typst', [
        'compile',
        source.path,
        '${dir.path}/charts.pdf',
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(File('${dir.path}/charts.pdf').lengthSync(), greaterThan(100));
    } finally {
      dir.deleteSync(recursive: true);
    }
  }, skip: available ? false : 'typst is not installed');
}
