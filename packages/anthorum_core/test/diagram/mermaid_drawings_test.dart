// Every sample diagram as it goes into a PDF, and what a fence that can't be
// drawn says. With the `typst` command present the samples are compiled too.
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

import '../support/diagram_samples.dart';
import '../support/mermaid_uml_checks.dart';

String fence(String body) => '```mermaid\n${body.trim()}\n```';

void main() {
  final boards = {...umlSamples, ...axisSamples};
  final all = {
    ...allMermaidSamples,
    ...journeySamples,
    ...boards,
    ...chartSamples,
  };

  for (final MapEntry(key: name, value: source) in all.entries) {
    test('$name is drawn, not left as text', () {
      final printed = withMermaidDrawings(
        'Before.\n\n${fence(source)}\n\nAfter.',
      );
      expect(printed, isNot(contains('```mermaid')));
      expect(printed, isNot(contains('Not drawn')));
      expect(printed, contains('Before.\n'));
      expect(printed, endsWith('\nAfter.'));
      expect(
        printed.contains('anthorum-diagram'),
        !chartSamples.containsKey(name),
        reason: 'only a board needs the package',
      );
    });
  }

  for (final MapEntry(key: name, value: source) in umlSamples.entries) {
    if (name.startsWith('sequence')) continue; // messages end on points
    test('$name keeps its boxes, lines and labels apart', () {
      expect(layoutProblems(mermaidTextBoard(source)), isEmpty);
    });
  }

  test('a UML diagram is scaled as one piece, a flowchart is not', () {
    final uml = withMermaidDrawings(fence(umlSamples['class_study']!));
    expect(uml, contains('reflow: true'));
    expect(uml, contains('page: "whole"'));
    final flow = withMermaidDrawings(fence(flowchartSamples['flow_login']!));
    expect(flow, isNot(contains('reflow: true')));
  });

  test('a type that is not supported says so under the text', () {
    final body = fence('gitGraph\n  commit\n  branch draft');
    final printed = withMermaidDrawings('$body\n');
    expect(printed, startsWith(body));
    expect(printed, contains("This Mermaid type can't be drawn yet: gitGraph"));
    expect(printed, isNot(contains('#import')));
  });

  test('a line that is not clear is named by its number', () {
    final printed = withMermaidDrawings(
      fence('sequenceDiagram\n  Ana->>Rui: Hello\n  what is this'),
    );
    expect(printed, contains('Not drawn: Mermaid line 3 is not clear'));
    expect(printed, contains('what is this'));
  });

  test('an empty fence says that it is empty', () {
    expect(
      withMermaidDrawings('```mermaid\n%% nothing\n```'),
      contains('This Mermaid diagram is empty.'),
    );
  });

  test('a settings block gives the title and moves no line number', () {
    const settings = '---\ntitle: "How a note is saved"\n---\n';
    expect(
      mermaidTextBoard('${settings}sequenceDiagram\n  Ana->>Rui: Hello').title,
      'How a note is saved',
    );
    expect(
      withMermaidDrawings(fence('${settings}flowchart TD\n  A --> B')),
      contains('strong("How a note is saved")'),
    );
    expect(
      withMermaidDrawings(fence('${settings}pie\n  "Reading" : 2')),
      contains('How a note is saved'),
    );
    expect(
      () => mermaidTextBoard('${settings}sequenceDiagram\n  what is this'),
      throwsA(isA<MermaidParseError>().having((e) => e.line, 'line', 5)),
    );
  });

  test('typst compiles every sample', () async {
    if ((await _typst(['--version'])) != 0) return;
    final dir = await Directory.systemTemp.createTemp('mermaid-drawings');
    addTearDown(() => dir.delete(recursive: true));
    Link(
      '${dir.path}/preview',
    ).createSync(Directory('../../typst/packages').absolute.path);
    final file = File('${dir.path}/all.typ')
      ..writeAsStringSync(
        withMermaidDrawings(all.values.map(fence).join('\n\n')),
      );
    expect(
      await _typst([
        'compile',
        '--package-path',
        dir.path,
        file.path,
        '${dir.path}/all.pdf',
      ]),
      0,
    );
  }, timeout: const Timeout(Duration(minutes: 3)));
}

Future<int> _typst(List<String> arguments) async {
  try {
    final result = await Process.run('typst', arguments);
    if (result.exitCode != 0) printOnFailure('${result.stderr}');
    return result.exitCode;
  } on ProcessException {
    return -1;
  }
}
