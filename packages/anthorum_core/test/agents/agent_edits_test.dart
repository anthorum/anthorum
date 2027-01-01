// SL.8: in a vault where agents only propose, no tool changes a note. The
// vault is made up.
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/src/record_write.dart';
import 'package:test/test.dart';

import '../../bin/anthorum.dart' show runAnthorum;
import '../../bin/mcp.dart' show callMcpTool, mcpTools;
import '../support/busy_storage.dart';

void main() {
  late Directory vault;
  late LocalVaultStorage storage;

  Future<void> write(String path, String text) async {
    final file = File('${vault.path}/$path');
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  String read(String path) => File('${vault.path}/$path').readAsStringSync();

  String note(String id, String title, String kind, String body) =>
      '#import "/_system/anthorum.typ" as anthorum\n'
      '#show: anthorum.note.with(id: "$id", title: "$title", kind: "$kind")\n'
      '$body\n';

  Map<String, String> notes() => {
    for (final entry in vault.listSync(recursive: true))
      if (entry is File && entry.path.endsWith('.typ'))
        entry.path.substring(vault.path.length + 1): entry.readAsStringSync(),
  };

  Future<(String, bool)> call(String tool, Map<String, Object?> args) async {
    final result =
        await callMcpTool(vault, {
              'name': tool,
              'arguments': args,
            }, client: 'Test  agent')
            as Map;
    return (
      ((result['content'] as List).first as Map)['text'] as String,
      result['isError'] == true,
    );
  }

  Future<void> propose({Set<String> direct = const {}}) =>
      writeAgentWrites(storage, AgentWrites(propose: true, direct: direct));

  setUp(() async {
    vault = await Directory.systemTemp.createTemp('anthorum_agent_edits_');
    storage = LocalVaultStorage(vault);
    addTearDown(() => vault.delete(recursive: true));
    await write('.anthorum/settings.json', '{"version":5}');
    await write(
      'daily/2026/12/2026-12-24.typ',
      note('2026-12-24', '24 December', 'daily', 'Met Mira at the glass shop.'),
    );
    await write(
      'notes/garden.typ',
      note(
        'garden',
        'Garden',
        'note',
        '''
== Plan

Order the glass.
Paint the frame.

== Costs

About 120.

#anthorum.task(id: "glass", text: "Order glass")
#anthorum.task(id: "paint", text: "Paint frame", status: "doing", properties: ("clocked": (("2026-12-22T09:00:00.000Z", none),),))''',
      ),
    );
  });

  /// A valid call of every tool there is.
  final calls = <String, Map<String, Object?>>{
    'upsert_record': {
      'kind': 'reading',
      'id': 'reading-1',
      'title': 'Reading',
      'owner': 'bot',
      'properties': {'value': '4'},
      'body': 'Four.',
    },
    'propose_mention': {
      'id': '2026-12-24',
      'surface': 'Mira',
      'type': 'person',
      'line': 3,
    },
    'add_task': {'id': 'garden', 'text': 'Buy putty', 'due': '2027-01-05'},
    'update_task': {'id': 'glass', 'status': 'doing', 'clock': true},
    'edit_note': {
      'id': 'garden',
      'mode': 'replace_section',
      'heading': 'Costs',
      'text': 'About 140.',
    },
    'rename_page': {'id': 'garden', 'title': 'Orchard'},
    'daily_append': {'date': '2026-12-24', 'text': 'A line'},
    'save_conversation': {
      'title': 'Log',
      'agent': 'Test',
      'mode': 'summary',
      'summary': 'Done.',
      'date': '2026-12-24',
    },
    'incoming_list': {},
    'learn_report': {},
    'corrections': {},
    'health_report': {'refresh': true},
    'backlinks': {'id': 'garden'},
    'list_tasks': {},
    'search': {'query': 'glass'},
    'repo_map': {},
    'short_commands': {},
    'get_note': {'id': 'garden'},
    'recall': {'query': 'glass'},
    'remember': {
      'statement': 'The frame is white',
      'cites': ['note:garden "About 120"'],
      'source': 'talk',
    },
    'explore': {'what': 'garden'},
  };

  test('a note that changed since it was read is not written over', () async {
    const path = 'notes/garden.typ';
    final before = await storage.readText(path);
    await storage.writeText(path, '$before\nTyped by the person.\n');
    await expectLater(
      replaceNoteIfUnchanged(storage, path, before, '$before\nAgent.\n'),
      throwsFormatException,
    );
    await expectLater(
      replaceNoteIfUnchanged(storage, path, null, 'Agent.\n'),
      throwsFormatException,
    );
    expect(await storage.readText(path), endsWith('Typed by the person.\n'));
  });

  test('two agents at once: no accepted change is lost', () async {
    final answers = await Future.wait([
      for (final text in ['Buy putty', 'Buy paint'])
        call('add_task', {'id': 'garden', 'text': text}),
    ]);
    final note = read('notes/garden.typ');
    for (final (i, text) in ['Buy putty', 'Buy paint'].indexed) {
      final (_, error) = answers[i];
      expect(note.contains(text), !error, reason: text);
    }
    expect(answers.where((answer) => !answer.$2), isNotEmpty);
  });

  test('no tool changes a note until the person accepts', () async {
    await propose();
    expect(calls.keys.toSet(), {for (final tool in mcpTools) tool['name']});
    final before = notes();
    for (final entry in calls.entries) {
      final (text, failed) = await call(entry.key, entry.value);
      expect(
        failed,
        const {'save_conversation', 'rename_page'}.contains(entry.key),
        reason: text,
      );
    }
    final after = notes();
    for (final path in before.keys) {
      expect(after[path], before[path], reason: path);
    }
    // The one new page is the decision that `remember` proposes.
    final added = after.keys.toSet().difference(before.keys.toSet());
    expect(added, hasLength(1));
    expect(added.single, startsWith('notes/records/fact/'));
    expect(await readFactDecisions(storage), isEmpty);

    final waiting = await waitingAgentProposals(storage);
    expect(waiting.map((p) => p.tool), {
      'upsert_record',
      'add_task',
      'update_task',
      'edit_note',
      'daily_append',
    });
    expect(waiting.map((p) => p.client).toSet(), {'Test agent'});
    expect(waiting.map((p) => p.origin).toSet(), {'agent'});
    expect(
      File('${vault.path}/_system/decisions/mcp.jsonl').existsSync(),
      true,
    );
    expect(read('_system/decisions/mcp.jsonl'), isNot(contains('added-task')));
  });

  test('accepting gives the same notes as writing directly', () async {
    const written = [
      'upsert_record',
      'add_task',
      'update_task',
      'edit_note',
      'daily_append',
    ];
    for (final tool in written) {
      final start = notes();
      final (direct, failed) = await call(tool, calls[tool]!);
      expect(failed, false, reason: direct);
      final wanted = notes();
      for (final path in wanted.keys) {
        if (start[path] case final text?) {
          await write(path, text);
        } else {
          await File('${vault.path}/$path').delete();
        }
      }
      await propose();
      final (_, refused) = await call(tool, calls[tool]!);
      expect(refused, false);
      final proposal = (await waitingAgentProposals(storage)).single;
      expect(await acceptAgentProposal(storage, proposal, device: 'mac'), true);
      // A new task gets a random id and times differ by milliseconds.
      String same(String text) => text
          .replaceAll(RegExp('mcp-[0-9a-f]{32}'), 'ID')
          .replaceAll(RegExp(r'\d{4}-\d\d-\d\dT[\d:.]+Z'), 'NOW');
      expect(
        notes().map((path, text) => MapEntry(path, same(text))),
        wanted.map((path, text) => MapEntry(path, same(text))),
        reason: tool,
      );
      expect(await waitingAgentProposals(storage), isEmpty);
      // The files of the log come in any order.
      final row = (await loadDecisions(
        storage,
      )).where((row) => row.source == agentEditSource).last;
      expect((row.action, row.item), ('accepted', proposal.id));
      await writeAgentWrites(storage, const AgentWrites());
    }
  });

  test('a coding session suggests page edits unless the file says', () async {
    Future<void> as(String client, String tool) async {
      final answer =
          await callMcpTool(vault, {
                'name': tool,
                'arguments': calls[tool],
              }, client: client)
              as Map;
      expect(answer['isError'], isNot(true), reason: '$client $tool $answer');
    }

    final before = notes();
    for (final client in ['claude-code', 'codex-mcp-client']) {
      await as(client, 'edit_note');
      await as(client, 'daily_append');
    }
    expect(notes(), before);
    expect((await waitingAgentProposals(storage)).map((p) => p.tool).toSet(), {
      'edit_note',
      'daily_append',
    });

    // Tasks and the work log stay direct, and so do other clients.
    await as('claude-code', 'add_task');
    expect(read('notes/garden.typ'), contains('Buy putty'));
    await as('claude-code', 'save_conversation');
    expect(notes().length, greaterThan(before.length));
    await as('Test agent', 'daily_append');
    expect(read('daily/2026/12/2026-12-24.typ'), contains('A line'));

    // The vault's own file allows it.
    await writeAgentWrites(storage, const AgentWrites());
    await as('claude-code', 'edit_note');
    expect(read('notes/garden.typ'), contains('About 140.'));
  });

  test('a change fits into a note that grew elsewhere since', () async {
    await propose();
    await call('edit_note', calls['edit_note']!);
    await call('daily_append', calls['daily_append']!);
    await write(
      'notes/garden.typ',
      read(
        'notes/garden.typ',
      ).replaceFirst('== Plan', 'New first line.\n\n== Plan'),
    );
    await write(
      'daily/2026/12/2026-12-24.typ',
      '${read('daily/2026/12/2026-12-24.typ')}Written by hand.\n',
    );
    for (final proposal in await waitingAgentProposals(storage)) {
      expect(await acceptAgentProposal(storage, proposal, device: 'mac'), true);
    }
    expect(read('notes/garden.typ'), contains('New first line.'));
    expect(read('notes/garden.typ'), contains('About 140.'));
    expect(read('notes/garden.typ'), isNot(contains('About 120.')));
    final day = read('daily/2026/12/2026-12-24.typ');
    expect(
      day.indexOf('Written by hand.'),
      lessThan(day.indexOf('#text("A line")')),
    );
  });

  test('the text the person changed wins', () async {
    await propose();
    await call('edit_note', calls['edit_note']!);
    await write(
      'notes/garden.typ',
      read('notes/garden.typ').replaceFirst('About 120.', 'Exactly 118.'),
    );
    final before = notes();
    final proposal = (await waitingAgentProposals(storage)).single;
    expect(await planAgentProposal(storage, proposal), isNull);
    expect(await acceptAgentProposal(storage, proposal, device: 'mac'), false);
    expect(notes(), before);
    expect(await loadDecisions(storage), isEmpty);
  });

  test('accepting twice, on two devices, adds the text once', () async {
    await propose();
    await call('daily_append', calls['daily_append']!);
    final proposal = (await waitingAgentProposals(storage)).single;
    expect(await acceptAgentProposal(storage, proposal, device: 'mac'), true);
    final once = notes();
    expect(await acceptAgentProposal(storage, proposal, device: 'phone'), true);
    expect(notes(), once);
  });

  test('of two lines that read alike the other one is left alone', () {
    const note = '= A\nStatus: open\n\n= B\nStatus: open\n';
    final edit = AgentEdit.between(
      'notes/a.typ',
      note,
      note.replaceFirst('open', 'done'),
    );
    expect(edit.applyTo(note), note.replaceFirst('open', 'done'));
    expect(edit.applyTo(note.replaceFirst('open', 'waiting')), isNull);
    // Made on another device already.
    final made = note.replaceFirst('open', 'done');
    expect(edit.applyTo(made), made);
  });

  test('a line is not found inside a longer one', () {
    const path = 'notes/a.typ';
    final edit = AgentEdit.between(path, 'Meet at 5\nx\n', 'Meet at 6\nx\n');
    expect(edit.applyTo('Meet at 50 Main Street\nx\n'), isNull);
    expect(edit.applyTo('New.\nMeet at 5\nx\n'), 'New.\nMeet at 6\nx\n');
    // Not "already added" because a longer line holds the words.
    final add = AgentEdit.between(path, 'a\n', 'a\nBuy milk\n');
    expect(
      add.applyTo('a\nBuy milk and eggs\n'),
      'a\nBuy milk and eggs\nBuy milk\n',
    );
  });

  test('a change made twice adds its text once', () {
    for (final (before, after) in [
      ('a\nb\n', 'a\nnew\nb\n'), // beside a line that stays
      ('a\nb\n', 'a\nb\nnew\n'), // at the end
      ('new\nb\n', 'new\nb\nnew\n'), // a line the note had already
      ('new\na\nb\n', 'new\na\nnew\nb\n'),
      ('a\nb\n', 'a\nb\n\n== Head\n\nnew\n\n'),
      ('a\nb\n', 'a\nB\n'),
    ]) {
      final edit = AgentEdit.between('notes/a.typ', before, after);
      final json = jsonEncode({
        'schema': 1,
        'id': 'x',
        'at': '',
        'origin': 'agent',
        'client': '',
        'tool': '',
        'title': '',
        'edits': [edit.toJson()],
      });
      for (final e in [edit, AgentProposal.tryParse(json)!.edits.single]) {
        final once = e.applyTo('$before\nBy hand.\n')!;
        expect(once, isNot('$before\nBy hand.\n'), reason: after);
        expect(e.applyTo(once), once, reason: after);
      }
    }
  });

  test('asking for the same change again leaves one proposal', () async {
    await propose();
    const tools = [
      'upsert_record',
      'add_task',
      'update_task',
      'edit_note',
      'daily_append',
    ];
    for (final tool in tools) {
      final (first, _) = await call(tool, calls[tool]!);
      final (again, failed) = await call(tool, calls[tool]!);
      expect(failed, false);
      expect(jsonDecode(again), jsonDecode(first), reason: tool);
    }
    await call('add_task', {'id': 'garden', 'text': 'Buy paint'});
    expect(await waitingAgentProposals(storage), hasLength(tools.length + 1));
  });

  test(
    'a change to a second line that reads alike is one of its own',
    () async {
      const path = 'notes/a.typ', before = 'x\n- tea\ny\n- tea\n';
      Future<AgentProposal> save(String after) => saveAgentProposal(
        storage,
        tool: 'edit_note',
        client: 'x',
        title: 'A',
        edits: [AgentEdit.between(path, before, after)],
      );
      final first = await save('x\n- milk\ny\n- tea\n');
      expect((await save('x\n- tea\ny\n- milk\n')).id, isNot(first.id));
      expect((await save('x\n- milk\ny\n- tea\n')).id, first.id);
    },
  );

  test('a yes that was not written down can be given again', () async {
    await propose();
    await call('add_task', calls['add_task']!);
    final proposal = (await waitingAgentProposals(storage)).single;
    // The decisions can't be written: a file stands where the folder goes.
    final folder = Directory('${vault.path}/_system/decisions');
    if (folder.existsSync()) folder.deleteSync(recursive: true);
    await write('_system/decisions', 'x');
    await expectLater(
      acceptAgentProposal(storage, proposal, device: 'mac'),
      throwsA(isA<FileSystemException>()),
    );
    final once = notes();
    expect(read('notes/garden.typ'), contains('Buy putty'));
    await File(folder.path).delete();
    expect(await acceptAgentProposal(storage, proposal, device: 'mac'), true);
    expect(notes(), once);
    expect(await waitingAgentProposals(storage), isEmpty);
  });

  test('a rejected proposal is gone and the note is untouched', () async {
    await propose();
    final before = notes();
    await call('add_task', calls['add_task']!);
    final proposal = (await waitingAgentProposals(storage)).single;
    await decideAgentProposal(storage, proposal, 'rejected', device: 'mac');
    expect(await waitingAgentProposals(storage), isEmpty);
    expect(notes(), before);
  });

  test('the work log and an allowed owner still write', () async {
    await propose(direct: {...AgentWrites.defaultDirect, 'owner:bot'});
    for (final tool in ['save_conversation', 'upsert_record']) {
      final (text, failed) = await call(tool, calls[tool]!);
      expect(failed, false, reason: text);
      expect(jsonDecode(text), isNot(contains('proposed')));
    }
    final (text, _) = await call('upsert_record', {
      ...calls['upsert_record']!,
      'id': 'reading-2',
      'owner': 'someone else',
    });
    expect(jsonDecode(text), contains('proposed'));
  });

  test('without a rule tools write; a damaged rule only proposes', () async {
    expect((await readAgentWrites(storage)).propose, false);
    await write(agentWritesPath, '{"writes": "dir');
    final rule = await readAgentWrites(storage);
    expect(rule.proposes('edit_note'), true);
    expect(rule.proposes('save_conversation'), false);
  });

  test('refuses a flood, and files that point outside the notes', () async {
    final edit = AgentEdit.between('notes/garden.typ', 'a\n', 'a\nb\n');
    Future<AgentProposal> save(AgentEdit edit) => saveAgentProposal(
      storage,
      tool: 'edit_note',
      client: 'x',
      title: 'Garden',
      edits: [edit],
    );
    for (final path in [
      '_system/decisions/facts.typ',
      'notes/../_system/a.typ',
      'notes/records/fact/fact-1.typ',
      'notes/a.json',
    ]) {
      await expectLater(
        save(AgentEdit.between(path, null, 'x')),
        throwsFormatException,
      );
      await write(
        '$agentProposalsDir/bad.json',
        jsonEncode({
          'schema': 1,
          'id': 'bad',
          'at': '',
          'origin': 'agent',
          'client': 'x',
          'tool': 'edit_note',
          'title': 'x',
          'edits': [
            {'path': path, 'kind': 'create', 'after': 'x'},
          ],
        }),
      );
      expect(await waitingAgentProposals(storage), isEmpty, reason: path);
    }
    for (var i = 0; i < maxWaitingAgentProposals; i++) {
      await save(AgentEdit.between('notes/garden.typ', 'a\n', 'a\nb$i\n'));
    }
    await expectLater(save(edit), throwsFormatException);
  });

  test('every kind of difference comes back exactly', () {
    const auto = '// auto';
    for (final (before, after) in [
      ('a\nb\nc\n', 'a\nB\nc\n'),
      ('a\n\n\nc\n', 'a\n\nnew\n\nc\n'),
      ('a\nb', 'b'),
      ('x\n', 'y'),
      ('a\na\na\n', 'a\na\n'),
      ('a\nb\n', 'a\nb\nc\n'),
      ('a\nb\n$auto\n', 'a\nb\nc\n$auto\n'),
    ]) {
      final edit = AgentEdit.between('notes/a.typ', before, after);
      expect(edit.applyTo(before), after, reason: '$before -> $after');
    }
  });

  test('the command switches the rule and decides', () async {
    expect(await runAnthorum(['proposals', vault.path, 'mode', 'propose']), 0);
    expect((await readAgentWrites(storage)).direct, {'save_conversation'});
    await call('add_task', calls['add_task']!);
    final id = (await waitingAgentProposals(storage)).single.id;
    expect(await runAnthorum(['proposals', vault.path]), 0);
    expect(await runAnthorum(['proposals', vault.path, 'accept', id]), 0);
    expect(await runAnthorum(['proposals', vault.path, 'accept', id]), 1);
    expect(read('notes/garden.typ'), contains('Buy putty'));
    expect(
      await runAnthorum([
        'proposals',
        vault.path,
        'mode',
        'propose',
        '--allow',
        'none',
      ]),
      0,
    );
    expect((await readAgentWrites(storage)).direct, isEmpty);
  });

  test('a proposal for two notes that stops halfway leaves both', () async {
    const garden = 'notes/garden.typ', day = 'daily/2026/12/2026-12-24.typ';
    final before = notes();
    final proposal = await saveAgentProposal(
      storage,
      tool: 'update_task',
      client: 'Test',
      title: 'Two notes',
      edits: [
        AgentEdit.between(garden, before[garden], '${before[garden]}More.\n'),
        AgentEdit.between(day, before[day], '${before[day]}More.\n'),
      ],
    );
    for (final breaks in [false, true]) {
      final done = acceptAgentProposal(
        storage,
        proposal,
        device: 'mac',
        write: (path, text, edit) async {
          final next = edit(read(path));
          if (next == null) return false;
          if (path == day) return breaks ? throw StateError('disk') : false;
          await write(path, next);
          return true;
        },
      );
      if (breaks) {
        await expectLater(done, throwsStateError);
      } else {
        expect(await done, isFalse);
      }
      expect(notes(), before);
    }
    expect(await waitingAgentProposals(storage), hasLength(1));
  });

  test('words written while a change is accepted stay', () async {
    await propose();
    await call('daily_append', calls['daily_append']!);
    final proposal = (await waitingAgentProposals(storage)).single;
    final busy = BusyStorage(
      vault,
      proposal.path,
      (now) => '${now}Written by hand.\n',
    );
    final accepted = await acceptAgentProposal(busy, proposal, device: 'mac');
    await busy.saved;
    expect(accepted, true);
    expect(read(proposal.path), contains('Written by hand.'));
    expect(read(proposal.path), contains('A line'));
  });

  test('a log that cannot be written is no error of the tool', () async {
    // A folder stands where the log goes.
    await Directory('${vault.path}/$agentLogPath').create(recursive: true);
    await logAgentWrite(storage, item: 'a', action: 'edited', target: 'b');
  });
}
