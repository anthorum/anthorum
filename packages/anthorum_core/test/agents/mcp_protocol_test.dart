import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:test/test.dart';

void main() {
    test('MCP clients discover, search, and retrieve notes over stdio', () async {
    final vault = await Directory.systemTemp.createTemp('anthorum_mcp_');
    addTearDown(() => vault.delete(recursive: true));
    final settings = File('${vault.path}/.anthorum/settings.json');
    await settings.parent.create(recursive: true);
    await settings.writeAsString('{"version":5}');
    final note = File('${vault.path}/notes/a.typ');
    await note.parent.create(recursive: true);
    const source =
        '#show: tylog.note.with(id: "a", title: "Apple")\n= Apple\nOrchard\n';
    await note.writeAsString(source);
    final linked = File('${vault.path}/notes/b.typ');
    await linked.writeAsString(
      '#show: tylog.note.with(id: "b", title: "Bee")\n#tylog.ref-note("a")[Apple]\n#tylog.task(id: "t1", text: "Call", status: "todo")\n',
    );
    final process = await Process.start(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'mcp',
      vault.path,
    ]);
    final rows = <Map>[];
    final done = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach((line) => rows.add(jsonDecode(line) as Map));
    void send(Object data) => process.stdin.writeln(jsonEncode(data));
    send({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'initialize',
      'params': {
        'protocolVersion': '2024-11-05',
        'capabilities': {},
        'clientInfo': {'name': 'test', 'version': '1'},
      },
    });
    send({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
    send({'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'});
    send({
      'jsonrpc': '2.0',
      'id': 3,
      'method': 'tools/call',
      'params': {
        'name': 'search',
        'arguments': {'query': 'orchard'},
      },
    });
    send({
      'jsonrpc': '2.0',
      'id': 4,
      'method': 'tools/call',
      'params': {
        'name': 'get_note',
        'arguments': {'id': 'a'},
      },
    });
    send({
      'jsonrpc': '2.0',
      'id': 5,
      'method': 'tools/call',
      'params': {
        'name': 'get_note',
        'arguments': {'id': '../.anthorum/settings.json'},
      },
    });
    for (final call in [
      {
        'id': 6,
        'name': 'backlinks',
        'arguments': {'id': 'a'},
      },
      {'id': 7, 'name': 'list_tasks', 'arguments': <String, Object>{}},
      {
        'id': 8,
        'name': 'backlinks',
        'arguments': {'id': 'missing'},
      },
    ]) {
      send({
        'jsonrpc': '2.0',
        'id': call['id'],
        'method': 'tools/call',
        'params': {'name': call['name'], 'arguments': call['arguments']},
      });
    }
    await process.stdin.close();
    expect(await process.exitCode, 0);
    await done;
    expect(rows.map((r) => r['id']), [1, 2, 3, 4, 5, 6, 7, 8]);
    expect(rows[0]['result']['protocolVersion'], '2024-11-05');
    expect(
      (rows[1]['result']['tools'] as List).map((t) => t['name']),
      containsAll([
        'search',
        'get_note',
        'backlinks',
        'list_tasks',
        'health_report',
        'incoming_list',
        'daily_append',
        'add_task',
        'propose_mention',
      ]),
    );
    expect(rows[2]['result']['content'][0]['text'], contains('Apple'));
    expect(rows[3]['result']['content'][0]['text'], source);
    expect(rows[4]['result']['isError'], true);
    final backlinks =
        jsonDecode(rows[5]['result']['content'][0]['text'] as String) as List;
    expect(backlinks.single['id'], 'b');
    expect(backlinks.single['path'], 'notes/b.typ');
    final tasks =
        jsonDecode(rows[6]['result']['content'][0]['text'] as String) as List;
    expect(tasks.single['id'], 't1');
    expect(tasks.single['text'], 'Call');
    expect(rows[7]['result']['isError'], true);
    expect(await note.readAsString(), source);
  });

  test('MCP 2026-07-28: discover, versions in _meta, pages', () async {
    final vault = await Directory.systemTemp.createTemp('anthorum_mcp_modern_');
    addTearDown(() => vault.delete(recursive: true));
    final settings = File('${vault.path}/.anthorum/settings.json');
    await settings.parent.create(recursive: true);
    await settings.writeAsString('{"version":5}');
    await Directory('${vault.path}/notes').create();
    await File(
      '${vault.path}/notes/a.typ',
    ).writeAsString('#show: tylog.note.with(id: "a", title: "Apple")\n');
    for (var i = 0; i < 30; i++) {
      await File('${vault.path}/notes/n$i.typ').writeAsString(
        '#show: tylog.note.with(id: "n$i", title: "N$i")\n'
        '#tylog.ref-note("a")[Apple] orchard\n'
        '#tylog.task(id: "t$i", text: "Task $i", status: "${i.isEven ? 'todo' : 'done'}")\n',
      );
    }
    final longLines = List.generate(2000, (i) => 'line $i of a long note');
    final longSource =
        '#show: tylog.note.with(id: "long", title: "Long")\n'
        '${longLines.join('\n')}\n';
    await File('${vault.path}/notes/long.typ').writeAsString(longSource);
    final process = await Process.start(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'mcp',
      vault.path,
    ]);
    final responses = StreamIterator(
      process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    var id = 0;
    const meta = {
      'io.modelcontextprotocol/protocolVersion': '2026-07-28',
      'io.modelcontextprotocol/clientCapabilities': <String, Object>{},
    };
    Future<Map> send(String method, Map<String, Object?> params) async {
      process.stdin.writeln(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': ++id,
          'method': method,
          'params': params,
        }),
      );
      expect(await responses.moveNext(), true);
      return jsonDecode(responses.current) as Map;
    }

    Future<List> texts(String name, Map<String, Object> arguments) async {
      final row = await send('tools/call', {
        '_meta': meta,
        'name': name,
        'arguments': arguments,
      });
      expect(row['result']['resultType'], 'complete');
      return [for (final block in row['result']['content']) block['text']];
    }

    String cursorOf(String text) =>
        RegExp(r'cursor "([^"]+)"').firstMatch(text)!.group(1)!;

    final discover = (await send('server/discover', {'_meta': meta}))['result'];
    expect(discover['supportedVersions'], [
      '2026-07-28',
      '2025-11-25',
      '2025-06-18',
      '2025-03-26',
      '2024-11-05',
    ]);
    expect(discover['capabilities'], {'tools': {}});
    expect(discover['instructions'], contains('save_conversation'));
    expect(discover['instructions'], contains('recall'));
    expect(discover['resultType'], 'complete');
    expect(
      discover['_meta']['io.modelcontextprotocol/serverInfo']['name'],
      'anthorum',
    );
    expect(discover['cacheScope'], 'private');

    final list = (await send('tools/list', {'_meta': meta}))['result'];
    expect((list['tools'] as List).length, greaterThan(10));
    expect(list['ttlMs'], isA<int>());
    expect(list['resultType'], 'complete');

    final old = await send('tools/list', {
      '_meta': {
        ...meta,
        'io.modelcontextprotocol/protocolVersion': '2099-01-01',
      },
    });
    expect(old['error']['code'], -32022);
    expect(old['error']['data']['requested'], '2099-01-01');
    expect(old['error']['data']['supported'], contains('2025-11-25'));
    final noCapabilities = await send('tools/list', {
      '_meta': {'io.modelcontextprotocol/protocolVersion': '2026-07-28'},
    });
    expect(noCapabilities['error']['code'], -32602);

    // Lists: 25 a page, then the rest with the cursor.
    final first = await texts('backlinks', {'id': 'a'});
    expect(first, hasLength(2));
    expect(jsonDecode(first[0] as String), hasLength(25));
    expect(first[1], startsWith('Showing 1-25 of 30.'));
    final second = await texts('backlinks', {
      'id': 'a',
      'cursor': cursorOf(first[1] as String),
    });
    expect(second, hasLength(1));
    expect(jsonDecode(second[0] as String), hasLength(5));
    final search = await texts('search', {'query': 'orchard', 'limit': 100});
    expect(search, hasLength(1));
    expect(jsonDecode(search[0] as String), hasLength(30));
    final todo = await texts('list_tasks', {'status': 'todo'});
    final tasks = jsonDecode(todo[0] as String) as List;
    expect(tasks, hasLength(15));
    expect(tasks.every((t) => t['status'] == 'todo'), true);
    expect((tasks.first as Map).values.any((v) => v == null), false);
    final bad = await send('tools/call', {
      '_meta': meta,
      'name': 'search',
      'arguments': {'query': 'orchard', 'cursor': 'not a cursor'},
    });
    expect(bad['result']['isError'], true);

    // Notes: 8000 characters a page, cut at a line end; pages join up.
    var page = await texts('get_note', {'id': 'long'});
    final pages = <String>[page[0] as String];
    while (page.length == 2) {
      expect(page[1], startsWith('Note continues: characters'));
      page = await texts('get_note', {
        'id': 'long',
        'cursor': cursorOf(page[1] as String),
      });
      pages.add(page[0] as String);
    }
    expect(pages.length, greaterThan(2));
    expect(pages.first.length, lessThanOrEqualTo(8000));
    expect(pages.first, endsWith('\n'));
    expect(pages.join(), longSource);

    // Older clients still get the handshake and the same instructions.
    final legacy = (await send('initialize', {
      'protocolVersion': '2025-11-25',
      'capabilities': {},
    }))['result'];
    expect(legacy['protocolVersion'], '2025-11-25');
    expect(legacy['instructions'], discover['instructions']);
    expect(legacy.containsKey('resultType'), false);
    await process.stdin.close();
    expect(await process.exitCode, 0);
    await responses.cancel();

    // The same tools without a server, for the tylog agent skill.
    final call = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'call',
      vault.path,
      'search',
      '{"query":"orchard","limit":2}',
    ]);
    expect(call.exitCode, 0, reason: '${call.stderr}');
    final lines = const LineSplitter().convert(call.stdout as String);
    expect(jsonDecode(lines.first), hasLength(2));
    expect(lines.last, startsWith('Showing 1-2 of 30.'));
    final listed = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'call',
      vault.path,
    ]);
    expect(listed.stdout, contains('save_conversation('));
    final missing = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'call',
      vault.path,
      'get_note',
      '{"id":"nope"}',
    ]);
    expect(missing.exitCode, 1);
    expect(missing.stderr, contains('Note not found'));
  });
}
