// ID.1: what the online door shows of a vault, and what it may change. The
// vault is made up.
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

import '../bin/anthorum.dart' show runAnthorum;
import '../bin/mcp.dart' show McpRequests, callMcpTool, mcpTools;
import '../bin/mcp_online.dart';

void main() {
  late Directory vault;
  late LocalVaultStorage storage;
  late OnlineDoor door;

  Future<void> write(String path, String text) => storage.writeText(path, text);

  String read(String path) => File('${vault.path}/$path').readAsStringSync();

  String note(
    String id,
    String title,
    String body, {
    String kind = 'note',
    String header = '',
  }) =>
      '#import "/_system/tylog.typ" as tylog\n'
      '#show: tylog.note.with(id: "$id", title: "$title", kind: "$kind", '
      '$header)\n$body\n';

  Future<(String, bool)> call(
    String tool,
    Map<String, Object?> args, {
    bool online = true,
    String? client = 'Test',
  }) async {
    final result =
        await callMcpTool(
              vault,
              {'name': tool, 'arguments': args},
              client: client,
              online: online ? door : null,
            )
            as Map;
    return (
      [
        for (final block in result['content'] as List) (block as Map)['text'],
      ].join('\n'),
      result['isError'] == true,
    );
  }

  Map<String, String> pages() => {
    for (final entry in vault.listSync(recursive: true))
      if (entry is File && entry.path.endsWith('.typ'))
        entry.path.substring(vault.path.length + 1): entry.readAsStringSync(),
  };

  List<String> proposals() {
    final folder = Directory('${vault.path}/_system/proposals');
    return [
      if (folder.existsSync())
        for (final file in folder.listSync(recursive: true))
          if (file is File) file.readAsStringSync(),
    ];
  }

  List<Map<String, Object?>> log() => [
    for (final line in const LineSplitter().convert(read(onlineCallsPath)))
      jsonDecode(line) as Map<String, Object?>,
  ];

  setUp(() async {
    vault = await Directory.systemTemp.createTemp('anthorum_online_');
    addTearDown(() => vault.delete(recursive: true));
    storage = LocalVaultStorage(vault);
    await write('.anthorum/settings.json', '{"version":5}');
    await write(
      '_system/settings/agents.json',
      '{"online_closed":["notes/Locked/"]}',
    );
    await write('assets/list.txt', 'marmotword');
    await write(
      'notes/harbour-plan.typ',
      note(
        'sealed-note',
        'Hidden harbour',
        'The quokkaword is here, with tulips.\n\n'
            '#tylog.task(id: "sealed-task", text: "Paint quokkaword")\n\n'
            'See #tylog.ref-note("open-note")[the garden] and [[nowhere-1]].',
        header: 'tags: ("private",), aliases: ("Old pier",),',
      ),
    );
    await write(
      'notes/locked/shut.typ',
      note(
        'shut-note',
        'Shut cellar',
        'The zephyrword is here, with tulips.\n\n'
            '#tylog.task(id: "shut-task", text: "Sweep zephyrword")\n\n'
            'See #tylog.ref-note("open-note")[the garden].',
      ),
    );
    await write(
      'notes/garden.typ',
      note(
        'open-note',
        'Garden',
        '''
== Plan

Plant the tulips near #tylog.ref-note("sealed-note")[the Hidden harbour] and
ask in [[shut-note]] or [[Shut cellar]].

The fence is green.

#tylog.task(id: "open-task", text: "Plant tulips")
#tylog.task(id: "running", text: "Dig", status: "doing", properties: ("clocked": (("2026-12-22T09:00:00.000Z", none),),))''',
      ),
    );
    await write(
      'daily/2026/12/2026-12-01.typ',
      note(
        '2026-12-01',
        '1 December',
        'Met Mira in the garden.\n'
            'Then #tylog.ref-note("sealed-note")[Hidden harbour].\n'
            'And #tylog.ref-note("open-note")[Garden].',
        kind: 'daily',
      ),
    );
    final map = buildRepoMap({
      'lib/a.dart': utf8.encode('int tulips() => 1;\n'),
    }, repo: 'example/garden');
    await write(
      repoMapPath(const GitHubRepoRef('example', 'garden')),
      map.encode(),
    );
    // What the app saved knows every note.
    await storage.writeBytes(
      AnthorumVaultPaths.index,
      encodeVaultIndexBytes(await scanVaultStorage(storage)),
    );
    // One decision rests on a closed note and tells what it says.
    for (final (said, cite) in [
      ('The fence stays green', 'note:open-note "The fence is green."'),
      ('Keep the quokkaword', 'note:sealed-note "The quokkaword is here"'),
    ]) {
      expect(
        await runAnthorum(['facts', vault.path, 'add', said, '--cite', cite]),
        0,
      );
    }
    door = OnlineDoor(
      vault,
      tools: {for (final tool in mcpTools) tool['name'] as String},
    );
  });

  // Every tool, as an agent would use it and with the names of closed notes.
  const closedIds = ['sealed-note', 'shut-note'];
  final calls = <String, List<Map<String, Object?>>>{
    'upsert_record': [
      {
        'kind': 'reading',
        'id': 'reading-1',
        'title': 'Reading',
        'owner': 'bot',
        'properties': {'value': '4'},
      },
      {
        'kind': 'reading',
        'id': 'sealed-note',
        'title': 'Reading',
        'owner': 'bot',
        'properties': {'value': '4'},
      },
    ],
    'propose_mention': [
      {'id': '2026-12-01', 'surface': 'Mira', 'type': 'person', 'line': 3},
      {
        'id': '2026-12-01',
        'surface': 'Hidden harbour',
        'type': 'place',
        'line': 4,
      },
      {'id': 'sealed-note', 'surface': 'x', 'type': 'place', 'line': 1},
    ],
    'add_task': [
      {'id': 'open-note', 'text': 'Buy bulbs', 'due': '2027-01-05'},
      for (final id in closedIds) {'id': id, 'text': 'Buy bulbs'},
      {'id': 'open-note', 'text': 'Buy bulbs', 'parent': 'sealed-task'},
    ],
    'update_task': [
      {'id': 'open-task', 'priority': 'high'},
      {'id': 'sealed-task', 'priority': 'high'},
      {'id': 'open-task', 'parent': 'shut-task'},
    ],
    'edit_note': [
      {'id': 'open-note', 'mode': 'append', 'text': 'More.'},
      for (final id in closedIds) {'id': id, 'mode': 'append', 'text': 'x'},
    ],
    'rename_page': [
      {'id': 'open-note', 'title': 'Orchard'},
      {'id': 'sealed-note', 'title': 'Orchard'},
    ],
    'daily_append': [
      {'date': '2026-12-01', 'text': 'A line', 'link': 'open-note'},
      {'date': '2026-12-01', 'text': 'A line', 'link': 'sealed-note'},
    ],
    'save_conversation': [
      {
        'title': 'Log',
        'agent': 'Test',
        'mode': 'summary',
        'summary': 'Done.',
        'date': '2026-12-01',
      },
    ],
    'incoming_list': [{}],
    'learn_report': [{}],
    'corrections': [{}],
    'health_report': [
      {},
      {'refresh': true},
    ],
    'backlinks': [
      {'id': 'open-note'},
      for (final id in closedIds) {'id': id},
    ],
    'list_tasks': [
      {},
      {'query': 'Paint'},
      {'parent': 'sealed-task'},
    ],
    'search': [
      for (final query in const [
        'tulips', 'quokkaword', 'zephyrword', 'marmotword', 'harbour', //
        'sealed-note', '"Hidden harbour"', '"sealed-note"', '"private"',
        '"cellar"',
      ])
        {'query': query},
    ],
    'repo_map': [
      {},
      {'repo': 'example/garden'},
      {'repo': 'example/sealed-note'},
    ],
    'short_commands': [{}],
    'get_note': [
      {'id': 'open-note'},
      {'id': '2026-12-01'},
      for (final id in closedIds) {'id': id},
    ],
    'recall': [
      {},
      {'query': 'tulips'},
      {'query': 'quokkaword'},
      {'query': 'harbour'},
      {'repo': 'example/garden', 'as_of': '2030-01-01'},
    ],
    'remember': [
      {
        'statement': 'The fence is green',
        'cites': ['note:open-note "The fence is green."'],
        'source': 'a chat',
      },
      {
        'statement': 'x',
        'cites': ['note:sealed-note "The quokkaword is here"'],
        'source': 'a chat',
      },
    ],
    'explore': [
      for (final what in const [
        'open-note', 'Garden', 'sealed-note', 'Hidden harbour', 'shut-note', //
        'harbour-plan', 'example/garden',
      ])
        for (final format in const ['text', 'mermaid', 'graphml'])
          {'what': what, 'depth': 2, 'format': format, 'unsure': true},
      for (final id in ['Garden', ...closedIds]) ...[
        {'what': 'open-note', 'to': id},
        {'what': id, 'to': 'open-note'},
        {'what': id, 'near': true},
      ],
      {'what': 'open-note', 'near': true},
    ],
  };

  const secrets = [
    'quokkaword', 'zephyrword', 'marmotword', //
    'sealed-note', 'shut-note', 'sealed-task', 'shut-task',
    'hidden harbour', 'shut cellar', 'old pier', 'harbour-plan', 'notes/locked',
  ];

  test('no tool shows a closed note', () async {
    expect(calls.keys.toSet(), {
      for (final tool in mcpTools) tool['name'],
    }, reason: 'A new tool has to be called here, also with a closed note.');
    const refused = {'save_conversation', 'rename_page'};
    for (final MapEntry(key: tool, value: all) in calls.entries) {
      for (final (i, args) in all.indexed) {
        final (text, error) = await call(tool, args);
        for (final secret in secrets) {
          expect(
            text.toLowerCase(),
            isNot(contains(secret)),
            reason: '$tool $args',
          );
        }
        // The first call is a good one: an error would prove nothing.
        if (i == 0) expect(error, refused.contains(tool), reason: text);
      }
    }
  });

  test('the same calls show the closed notes without the door', () async {
    for (final (tool, args, secret) in const [
      ('search', {'query': 'tulips'}, 'sealed-note'),
      ('get_note', {'id': 'open-note'}, 'Hidden harbour'),
      ('backlinks', {'id': 'open-note'}, 'shut-note'),
      ('list_tasks', <String, Object?>{}, 'sealed-task'),
      ('explore', {'what': 'open-note'}, 'sealed-note'),
      ('recall', <String, Object?>{}, 'quokkaword'),
      ('health_report', <String, Object?>{}, 'harbour-plan'),
    ]) {
      final (text, _) = await call(tool, args, online: false);
      expect(text, contains(secret), reason: tool);
    }
  });

  test('a closed note and no note give the same answer', () async {
    for (final (tool, args) in [
      ('get_note', (String id) => {'id': id}),
      ('backlinks', (String id) => {'id': id}),
      ('add_task', (String id) => {'id': id, 'text': 'x'}),
      ('edit_note', (String id) => {'id': id, 'mode': 'append', 'text': 'x'}),
      ('explore', (String id) => {'what': id}),
      ('explore', (String id) => {'what': 'open-note', 'to': id}),
      ('explore', (String id) => {'what': id, 'near': true}),
      ('recall', (String id) => {'query': id}),
      ('search', (String id) => {'query': '"$id"'}),
      (
        'remember',
        (String id) => {
          'statement': 'x',
          'cites': ['note:$id "The quokkaword is here"'],
          'source': 'a chat',
        },
      ),
    ]) {
      expect(
        await call(tool, args('sealed-note')),
        await call(tool, args('qqqqqq-note')),
        reason: tool,
      );
    }
  });

  test('a note closes while the door is open, and opens again', () async {
    Future<String> tulips() async =>
        (await call('search', {'query': 'fence'})).$1;
    expect(await tulips(), contains('open-note'));
    final text = read('notes/garden.typ');
    await write(
      'notes/garden.typ',
      text.replaceFirst('kind:', 'tags: ("private",), kind:'),
    );
    expect(await tulips(), isNot(contains('open-note')));
    final (day, _) = await call('get_note', {'id': '2026-12-01'});
    expect(day, isNot(contains('open-note')));
    await write('notes/garden.typ', text);
    expect(await tulips(), contains('open-note'));
  });

  test('a rule that can not be read closes the whole door', () async {
    for (final rule in ['{"online_closed":', '{"online_closed":"notes/"}']) {
      await write('_system/settings/agents.json', rule);
      for (final tool in ['search', 'get_note', 'list_tasks']) {
        final (text, error) = await call(tool, calls[tool]!.first);
        expect(error, isTrue, reason: tool);
        expect(text, isNot(contains('open-note')));
      }
    }
  });

  test(
    'the door only proposes, also when the vault lets agents write',
    () async {
      await write(
        '_system/settings/agents.json',
        '{"writes":"direct","online_closed":["notes/locked"]}',
      );
      const edit = {'id': 'open-note', 'mode': 'append', 'text': 'A new line.'};
      final before = pages();
      for (final (tool, args) in [
        ('edit_note', edit),
        ('add_task', calls['add_task']!.first),
        ('update_task', calls['update_task']!.first),
        ('daily_append', calls['daily_append']!.first),
        ('upsert_record', calls['upsert_record']!.first),
      ]) {
        final count = proposals().length;
        final (text, error) = await call(tool, args);
        expect(error, isFalse, reason: text);
        expect(pages(), before, reason: tool);
        expect(proposals(), hasLength(count + 1), reason: tool);
      }
      // An agent on this computer still writes at once.
      await call('edit_note', edit, online: false);
      expect(read('notes/garden.typ'), contains('A new line.'));
    },
  );

  test('a rewrite can not put the mark in place of a closed name', () async {
    final (seen, _) = await call('get_note', {'id': 'open-note'});
    expect(seen, contains(closedMark));
    final before = pages();
    for (final mode in ['replace_section', 'append']) {
      final (text, error) = await call('edit_note', {
        'id': 'open-note',
        'mode': mode,
        if (mode == 'replace_section') 'heading': 'Plan',
        'text': 'Plant the tulips near $closedMark.',
      });
      expect(error, isTrue, reason: text);
      expect('\n'.allMatches(text), isEmpty);
    }
    // Without the mark too: the section it replaces holds the real name.
    final (said, refused) = await call('edit_note', {
      'id': 'open-note',
      'mode': 'replace_section',
      'heading': 'Plan',
      'text': 'Plant the tulips.',
    });
    expect(refused, isTrue, reason: said);
    expect('\n'.allMatches(said), isEmpty);
    expect(pages(), before);
    expect(proposals(), isEmpty);
    // An agent on this computer sees the real name and may write the words.
    final (_, error) = await call('edit_note', {
      'id': 'open-note',
      'mode': 'append',
      'text': 'The sign says $closedMark.',
    }, online: false);
    expect(error, isFalse);
  });

  test('the door does not stop a clock, rename or log work', () async {
    final before = pages();
    for (final (tool, args) in [
      ('update_task', {'id': 'running', 'status': 'done'}),
      ('update_task', {'id': 'open-task', 'status': 'doing', 'clock': true}),
      ('add_task', {'id': 'open-note', 'text': 'x', 'clock': true}),
      ('rename_page', calls['rename_page']!.first),
      ('save_conversation', calls['save_conversation']!.first),
    ]) {
      final (text, error) = await call(tool, args);
      expect(error, isTrue, reason: text);
      expect('\n'.allMatches(text), isEmpty);
    }
    expect(pages(), before);
    expect(proposals(), isEmpty);
  });

  test('each call is one line in the log, without text or secrets', () async {
    await call('get_note', {'id': 'open-note'}, client: 'Chat');
    await call('get_note', {'id': 'sealed-note'});
    await call('search', {'query': 'fence'});
    await call('edit_note', {
      'id': 'open-note',
      'mode': 'append',
      'text': 'Words of a note.',
    });
    await call('no_such_tool', {'id': 'some words'}, client: 'k' * 43);
    final rows = log();
    expect(rows, hasLength(5));
    expect(rows.first, {
      'at': isA<String>(),
      'tool': 'get_note',
      'client': 'Chat',
      'notes': ['open-note'],
      'result': 'ok',
    });
    expect(rows[1]['result'], 'error');
    expect(rows[4]['tool'], 'unknown');
    final text = read(onlineCallsPath);
    for (final words in ['fence', 'Words of', 'some words', 'kkkk', 'Garden']) {
      expect(text, isNot(contains(words)));
    }
  });

  test('tools/list marks the tools that only read, online only', () async {
    Future<Map<String, Object?>> hints(McpRequests requests) async {
      final answer = await requests.answer({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'tools/list',
      });
      return {
        for (final tool in (answer!['result'] as Map)['tools'] as List)
          (tool as Map)['name'] as String: tool['annotations'],
      };
    }

    final online = await hints(McpRequests(vault, online: door));
    expect(online['search'], {'readOnlyHint': true});
    const writing = {
      'upsert_record', 'propose_mention', 'add_task', 'update_task', //
      'edit_note', 'rename_page', 'daily_append', 'save_conversation',
      'remember',
    };
    expect({
      for (final MapEntry(:key, :value) in online.entries)
        if (value == null) key,
    }, writing);
    expect((await hints(McpRequests(vault))).values.toSet(), {null});
  });
}
