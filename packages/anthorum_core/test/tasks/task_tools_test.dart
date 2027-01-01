// Agents and the terminal filter and change tasks by the rules of the boards
// (FAST.26, FAST.27). The vault is made up.
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

import '../../bin/mcp.dart' show callMcpTool;
import '../support/cli.dart';

void main() {
  late Directory vault;

  Future<void> write(String path, String text) async {
    final file = File('${vault.path}/$path');
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  String read(String path) => File('${vault.path}/$path').readAsStringSync();

  String note(String id, String title, String body, {String kind = 'note'}) =>
      '#import "/tylog.typ" as tylog\n'
      '#show: tylog.note.with(id: "$id", title: "$title", kind: "$kind")\n'
      '$body\n';

  setUp(() async {
    vault = await Directory.systemTemp.createTemp('anthorum_task_tools_');
    addTearDown(() => vault.delete(recursive: true));
    await write('.anthorum/settings.json', '{"version":5}');
    await write(
      'tylog.typ',
      File('../../typst/tylog/lib.typ').readAsStringSync(),
    );
    await write('notes/mira.typ', note('mira', 'Mira', '', kind: 'person'));
    await write(
      'projects/garden.typ',
      note('garden', 'Garden', '''
#tylog.task(id: "g1", text: "Greenhouse")
#tylog.task(
  id: "glass",
  text: "Order glass",
  priority: "high",
  due: "2027-01-05",
  tags: ("shop",),
  properties: ("parent": "g1", "cost": "120",),
)
#tylog.task(id: "paint", text: "Paint frame", tags: ("g1",), due: "2027-02-01", assignees: ("mira",), properties: ("cost": "30", "column": "backlog",))
#tylog.task(id: "plan", text: "Draw plan", status: "done", due: "2026-12-01", properties: ("parent": "g1",))
''', kind: 'project'),
    );
    await write(
      'notes/other.typ',
      note('other', 'Other', '''
#tylog.task(id: "call", text: "Call glass shop", status: "doing", properties: ("clocked": (("2026-12-22T09:00:00.000Z", none),),))
'''),
    );
    await write(
      'boards/garden.board.json',
      jsonEncode({
        'schema': 1,
        'id': 'garden',
        'title': 'Garden',
        'scope': {'entity': 'garden'},
        'columns': {
          'field': 'status',
          'values': ['ideas', 'todo', 'doing', 'done'],
        },
        'fields': [
          {'key': 'cost', 'type': 'number'},
        ],
        'views': [
          {
            'id': 'v1',
            'name': 'Cheap first',
            'filter': {'field': 'cost', 'op': 'isNotEmpty'},
            'sort': [
              {'field': 'cost', 'ascending': true},
            ],
          },
        ],
      }),
    );
  });

  Future<(String, bool)> call(String tool, Map<String, Object?> args) async {
    final result =
        await callMcpTool(vault, {'name': tool, 'arguments': args}) as Map;
    return (
      ((result['content'] as List).first as Map)['text'] as String,
      result['isError'] == true,
    );
  }

  Future<List<Map>> list(Map<String, Object?> args) async {
    final (text, failed) = await call('list_tasks', args);
    expect(failed, false, reason: text);
    return (jsonDecode(text) as List).cast<Map>();
  }

  Future<List<Object?>> ids(Map<String, Object?> args) async => [
    for (final task in await list(args)) task['id'],
  ];

  Map<String, Object?> where(String field, String op, [Object? value]) => {
    'filter': [
      {'field': field, 'op': op, 'value': ?value},
    ],
  };

  Future<TaskRef> task(String id) async => (await scanVaultStorage(
    LocalVaultStorage(vault),
  )).tasks.singleWhere((t) => t.id == id);

  Future<void> compiles(String path) async {
    final run = await Process.run('typst', [
      'compile',
      '--root',
      vault.path,
      '${vault.path}/$path',
      '${vault.path}/out.pdf',
    ]);
    expect(run.exitCode, 0, reason: '${run.stderr}');
  }

  group('list_tasks', () {
    test('filters by words, status, parent and fields', () async {
      expect(await ids({}), hasLength(5));
      expect(await ids({'query': 'glass'}), unorderedEquals(['glass', 'call']));
      expect(await ids({'query': 'glass', 'status': 'todo'}), ['glass']);
      // A parked task is still a todo, and has its column as status too.
      expect(await ids({'status': 'todo'}), ['g1', 'glass', 'paint']);
      expect(await ids({'status': 'backlog'}), ['paint']);
      expect(await ids(where('status', 'equals', 'todo')), ['g1', 'glass']);
      expect(await ids(where('status', 'anyOf', ['doing'])), ['call']);
      // A parent is a property or a tag, as on a board.
      for (final parent in ['g1', 'greenhouse']) {
        expect(await ids({'parent': parent}), ['glass', 'paint', 'plan']);
      }
      expect(await ids(where('parent', 'equals', 'g1')), hasLength(3));
      expect(await ids(where('priority', 'equals', 'high')), ['glass']);
      expect(await ids(where('due', 'before', '2027-01-10')), [
        'glass',
        'plan',
      ]);
      expect(await ids(where('tags', 'anyOf', ['shop'])), ['glass']);
      expect(await ids(where('assignees', 'equals', 'mira')), ['paint']);
      expect(await ids(where('cost', 'gt', 100)), ['glass']);
    });

    test('sorts, uses a board and its saved view, returns columns', () async {
      expect(await ids({'parent': 'g1', 'sort': '-due'}), [
        'paint',
        'glass',
        'plan',
      ]);
      expect(await ids({'board': 'garden'}), isNot(contains('call')));
      expect(await ids({'board': 'other'}), ['call']);
      expect(
        await list({
          'view': 'cheap first',
          'columns': ['text', 'status', 'parent', 'cost', 'note'],
        }),
        [
          {
            'id': 'paint',
            'text': 'Paint frame',
            'status': 'backlog',
            'parent': 'g1',
            'cost': '30',
            'note': 'projects/garden.typ',
          },
          {
            'id': 'glass',
            'text': 'Order glass',
            'status': 'todo',
            'parent': 'g1',
            'cost': '120',
            'note': 'projects/garden.typ',
          },
        ],
      );
    });

    test('refuses what it can not read instead of listing all', () async {
      for (final (args, message) in [
        (where('dew', 'before', '2027-01-01'), 'Unknown column "dew"'),
        (where('due', 'earlier', '2027-01-01'), 'Unknown op "earlier"'),
        (where('due', 'before', 'tomorrow'), 'YYYY-MM-DD'),
        (where('cost', 'gt', 'lots'), 'a number'),
        (where('tags', 'anyOf', <String>[]), 'a list of values'),
        ({'filter': 'due'}, 'A condition is'),
        ({'sort': 'dew'}, 'Unknown column'),
        (
          {
            'columns': ['dew'],
          },
          'Unknown column',
        ),
        ({'view': 'Nope'}, 'Views: Cheap first'),
        ({'board': 'nope'}, 'No board "nope"'),
        ({'parent': 'nope'}, 'No task "nope"'),
      ]) {
        final (text, failed) = await call('list_tasks', args);
        expect(failed, true, reason: '$args');
        expect(text, contains(message));
      }
    });
  });

  group('update_task', () {
    Future<Map> change(Map<String, Object?> args) async {
      final (text, failed) = await call('update_task', args);
      expect(failed, false, reason: text);
      return jsonDecode(text) as Map;
    }

    test('changes only what is given', () async {
      final before = read('projects/garden.typ');
      await change({
        'id': 'glass',
        'scheduled': '2027-01-02',
        'due': '',
        'priority': 'urgent',
        'people': ['mira'],
        'fields': {'cost': 99, 'shop': 'Say "hi"'},
      });
      final glass = await task('glass');
      expect(glass.scheduled, '2027-01-02');
      expect(glass.due, null);
      expect(glass.priority, 'urgent');
      expect(glass.assignees, ['mira']);
      expect(glass.properties, {
        'parent': 'g1',
        'cost': '99',
        'shop': 'Say "hi"',
      });
      expect(glass.status, 'todo');
      expect(glass.tags, ['shop']);
      // The other tasks keep their bytes.
      final start = before.indexOf('#tylog.task(id: "paint"');
      expect(read('projects/garden.typ'), endsWith(before.substring(start)));
      await change({
        'id': 'glass',
        'parent': '',
        'people': <String>[],
        'fields': {'shop': null},
      });
      final again = await task('glass');
      expect(again.assignees, isEmpty);
      expect(again.properties, {'parent': '', 'cost': '99'});
      await compiles('projects/garden.typ');
      final ledger = read('_system/decisions/mcp.jsonl');
      expect(const LineSplitter().convert(ledger), hasLength(2));
    });

    test('left says what remains of a built task (ID.64)', () async {
      await change({'id': 'glass', 'left': 'built; left: a try on a phone'});
      const left = 'built; left: a try on a phone';
      // With every answer, also when only other columns are asked for.
      final whole = (await list({'query': 'order glass'})).single;
      expect(whole['left'], left);
      expect(whole['properties'], {'parent': 'g1', 'cost': '120'});
      final short = await list({
        'columns': ['text'],
      });
      expect(short.singleWhere((t) => t['id'] == 'glass'), {
        'id': 'glass',
        'text': 'Order glass',
        'left': left,
      });
      expect(
        short.singleWhere((t) => t['id'] == 'g1').containsKey('left'),
        false,
      );
      expect(await ids(where('left', 'isNotEmpty')), ['glass']);
      await compiles('projects/garden.typ');
      // A done task shows nothing left, and keeps the field: a board can have
      // one of that name.
      await change({'id': 'glass', 'status': 'done'});
      expect((await task('glass')).properties['left'], left);
      final done = (await list({'query': 'order glass'})).single;
      expect(done['left'], null);
      expect(done['properties'], {'parent': 'g1', 'cost': '120'});
      // Without any such task the column is still known.
      expect(await ids(where('left', 'isNotEmpty')), isEmpty);
      // So does the app.
      await change({'id': 'paint', 'left': 'two tins'});
      final path = (await task('paint')).notePath;
      final now = DateTime.utc(2026, 12, 2);
      expect(
        applyTaskStatus(read(path), 'paint', 'done', now),
        contains('two tins'),
      );
      // Opened again, and of a repeating task the next time, nothing is left
      // of the round before; the words stay.
      Future<Object?> shown() async => (await list({
        'columns': ['text'],
      })).singleWhere((t) => t['id'] == 'paint')['left'];
      Future<void> app(String status) async => File(
        '${vault.path}/$path',
      ).writeAsString(applyTaskStatus(read(path), 'paint', status, now));
      expect(await shown(), 'two tins');
      await app('done');
      await change({'id': 'paint', 'status': 'doing'});
      expect(await shown(), isNull);
      expect(read(path), contains('"left": "two tins"'));
      await change({'id': 'paint', 'left': 'two tins'});
      expect(await shown(), 'two tins');
      final once = read(path);
      await File(
        '${vault.path}/$path',
      ).writeAsString(setTaskFields(once, 'paint', recurrence: 'FREQ=WEEKLY'));
      await app('done');
      expect((await task('paint')).status, 'todo');
      expect(await shown(), isNull);
      expect(read(path), contains('"left": "two tins"'));
      await File('${vault.path}/$path').writeAsString(once);
      await change({'id': 'paint', 'left': 'x'});
      await change({'id': 'paint', 'left': ''});
      expect((await task('paint')).properties.containsKey('left'), false);
      final (_, failed) = await call('update_task', {
        'id': 'paint',
        'left': 'two\nlines',
      });
      expect(failed, true);
    });

    test('status: columns, done, and one running clock', () async {
      await change({'id': 'glass', 'status': 'ideas'});
      expect(taskColumn(await task('glass')), 'ideas');
      // An agent's own work leaves the user's running clock alone.
      final running = read('notes/other.typ');
      expect(await change({'id': 'glass', 'status': 'doing'}), {
        'path': 'projects/garden.typ',
        'id': 'glass',
      });
      expect(taskColumn(await task('glass')), 'doing');
      expect((await task('glass')).clocked, isEmpty);
      expect(read('notes/other.typ'), running);
      // On request it starts, also for a task that is doing already.
      expect(await change({'id': 'glass', 'status': 'doing', 'clock': true}), {
        'path': 'projects/garden.typ',
        'id': 'glass',
        'stopped': ['call'],
      });
      final glass = await task('glass');
      expect(taskColumn(glass), 'doing');
      expect(glass.runningClock, isNotNull);
      expect(glass.properties['column'], null);
      final other = await task('call');
      expect((other.status, other.runningClock), ('todo', null));
      expect(other.clocked, hasLength(1));

      await change({'id': 'glass', 'status': 'done'});
      expect((await task('glass')).runningClock, null);
      expect((await task('glass')).status, 'done');
      await compiles('projects/garden.typ');
      await compiles('notes/other.typ');
      expect(
        await change({'id': 'glass', 'status': 'done'}),
        containsPair('unchanged', true),
      );
    });

    test('refuses a bad change and writes nothing', () async {
      final before = read('projects/garden.typ');
      for (final (args, message) in [
        ({'id': 'nope', 'status': 'done'}, 'Task not found'),
        ({'id': 'glass'}, 'Give one of'),
        ({'id': 'glass', 'status': 'finished'}, 'Unknown status'),
        ({'id': 'glass', 'due': '2027-02-30'}, 'due is a day'),
        ({'id': 'glass', 'status': 'done', 'clock': true}, 'goes with'),
        ({'id': 'glass', 'clock': true}, 'goes with'),
        ({'id': 'glass', 'due': 5}, 'due is a day'),
        ({'id': 'glass', 'priority': 'top'}, 'priority is one of'),
        ({'id': 'glass', 'parent': 'nope'}, 'No task "nope"'),
        ({'id': 'g1', 'parent': 'glass'}, 'below it'),
        (
          {
            'id': 'glass',
            'people': ['garden'],
          },
          'No person note',
        ),
        (
          {
            'id': 'glass',
            'fields': {'clocked': 'x'},
          },
          "can't be an own field",
        ),
      ]) {
        final (text, failed) = await call('update_task', args);
        expect(failed, true, reason: '$args');
        expect(text, contains(message));
      }
      expect(read('projects/garden.typ'), before);
    });

    test('the same task id in two notes needs the note', () async {
      await write(
        'notes/copy.typ',
        note('copy', 'Copy', '#tylog.task(id: "glass", text: "Copy")'),
      );
      final (text, failed) = await call('update_task', {
        'id': 'glass',
        'status': 'done',
      });
      expect(failed, true);
      expect(text, contains('give note: copy, garden'));
      await change({'id': 'glass', 'note': 'copy', 'status': 'done'});
      expect(read('notes/copy.typ'), contains('status: "done"'));
      expect(read('projects/garden.typ'), contains('id: "glass"'));
      expect(await ids({'board': 'garden', 'status': 'done'}), ['plan']);
    });
  });

  test('add_task takes the same fields', () async {
    final (text, failed) = await call('add_task', {
      'id': 'garden',
      'text': 'Buy putty',
      'status': 'backlog',
      'due': '2027-01-20',
      'parent': 'g1',
      'people': ['mira'],
      'fields': {'cost': '8'},
    });
    expect(failed, false, reason: text);
    final added = await task((jsonDecode(text) as Map)['id'] as String);
    expect((added.text, added.due), ('Buy putty', '2027-01-20'));
    expect(added.assignees, ['mira']);
    expect(added.properties, {
      'column': 'backlog',
      'parent': 'g1',
      'cost': '8',
    });
    await compiles('projects/garden.typ');
    final before = read('projects/garden.typ');
    expect(
      (await call('add_task', {'id': 'garden', 'text': 'x', 'due': 'soon'})).$2,
      true,
    );
    expect(read('projects/garden.typ'), before);
  });

  test('a task that can not be stopped does not lose the new one', () async {
    // The same task twice in one page: the tool can't tell which to stop.
    await write(
      'notes/twice.typ',
      note('twice', 'Twice', '''
#tylog.task(id: "dup", text: "One", status: "doing", properties: ("clocked": (("2026-12-22T09:00:00.000Z", none),),))
#tylog.task(id: "dup", text: "Two", status: "doing", properties: ("clocked": (("2026-12-22T09:00:00.000Z", none),),))
'''),
    );
    final (text, failed) = await call('add_task', {
      'id': 'garden',
      'text': 'Water',
      'status': 'doing',
      'clock': true,
    });
    expect(failed, false, reason: text);
    final reply = jsonDecode(text) as Map;
    expect(reply['stopped'], ['call']);
    expect(reply['still_running'], contains('dup'));
    expect((await task(reply['id'] as String)).runningClock, isNotNull);
  });

  test('anthorum tasks and anthorum task do the same', () async {
    Future<ProcessResult> cli(List<String> args) =>
        Process.run(Platform.resolvedExecutable, [cliFile, ...args]);
    var run = await cli([
      'tasks',
      vault.path,
      '--parent',
      'g1',
      '--where',
      'status:anyOf:todo,backlog',
      '--sort',
      'cost',
      '--columns',
      'text,cost,due',
    ]);
    expect(run.exitCode, 0, reason: '${run.stderr}');
    expect(
      run.stdout,
      'id\ttext\tcost\tdue\n'
      'paint\tPaint frame\t30\t2027-02-01\n'
      'glass\tOrder glass\t120\t2027-01-05\n',
    );
    run = await cli([
      'task',
      vault.path,
      'paint',
      '--status',
      'doing',
      '--clock',
      '--due',
      'none',
      '--field',
      'cost=',
    ]);
    expect(run.exitCode, 0, reason: '${run.stderr}');
    final paint = await task('paint');
    expect((paint.status, paint.due), ('doing', null));
    expect(paint.runningClock, isNotNull);
    expect(paint.properties.keys, ['clocked']);
    run = await cli(['task', vault.path, 'paint', '--due', 'soon']);
    expect(run.exitCode, 1);
    expect(run.stderr, contains('due is a day'));
  });
}
