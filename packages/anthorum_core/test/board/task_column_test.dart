import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  final repoRoot = Directory.current.path.endsWith('packages/anthorum_core')
      ? Directory.current.parent.parent.path
      : Directory.current.path;
  final tmp = Directory('$repoRoot/.dart_tool/anthorum_task_column_test');
  var serial = 0;
  setUpAll(() => tmp.createSync(recursive: true));
  tearDownAll(() => tmp.deleteSync(recursive: true));

  void expectCompiles(String body) {
    final file = File('${tmp.path}/${serial++}.typ')
      ..writeAsStringSync('#import "/typst/tylog/lib.typ" as tylog\n$body');
    final result = Process.runSync('typst', [
      'compile',
      '--root',
      repoRoot,
      file.path,
      '${file.path}.pdf',
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}\n$body');
  }

  const single = '#tylog.task(id: "t1", text: "Ship it")\n';
  const withProps = '''#tylog.task(
  id: "t1",
  text: "Ship it",
  status: "todo",
  properties: ("custom": "keep", "loan": false,),
)
After the task.
''';

  test('taskColumn: status todo uses the column property (W67.A2-9)', () {
    TaskRef task(String status, [Map<String, Object?> props = const {}]) =>
        TaskRef(
          id: 'a',
          notePath: 'n.typ',
          text: 'A',
          status: status,
          properties: props,
        );
    expect(taskColumn(task('todo')), 'todo');
    expect(taskColumn(task('todo', {'column': 'review'})), 'review');
    expect(taskColumn(task('todo', {'column': 'backlog'})), 'backlog');
    expect(taskColumn(task('todo', {'column': ''})), 'todo');
    expect(taskColumn(task('doing', {'column': 'review'})), 'doing');
    expect(taskColumn(task('done', {'column': 'backlog'})), 'done');
  });

  test('setTaskColumn adds the property and the result compiles', () {
    final out = setTaskColumn(single, 't1', 'review');
    expect(taskProperties(out)['column'], 'review');
    expect(out, contains('id: "t1"'));
    expectCompiles(out);
  });

  test('setTaskColumn keeps the other properties and every other byte', () {
    final out = setTaskColumn(withProps, 't1', 'backlog');
    expect(taskProperties(out)['column'], 'backlog');
    expect(taskProperties(out)['custom'], 'keep');
    expect(out.endsWith('After the task.\n'), isTrue);
    expect(out, contains('status: "todo"'));
    expectCompiles(out);
  });

  test('setTaskColumn replaces and clears', () {
    final first = setTaskColumn(withProps, 't1', 'backlog');
    final second = setTaskColumn(first, 't1', 'review');
    expect(taskProperties(second)['column'], 'review');
    final cleared = setTaskColumn(second, 't1', null);
    expect(taskProperties(cleared).containsKey('column'), isFalse);
    expect(taskProperties(cleared)['custom'], 'keep');
    expectCompiles(cleared);
  });
}
