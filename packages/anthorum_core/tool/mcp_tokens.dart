// Measures what the MCP server costs an agent: bytes (and about tokens, at
// four bytes a token) of the setup it reads once per session and of typical
// tool results, plus how long each call takes.
//
//   dart run tool/mcp_tokens.dart [vault]
//
// Without a vault it builds a synthetic one (300 notes, 600 tasks, one long
// note) in a temp folder and deletes it afterwards. Start it from
// packages/anthorum_core.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final temp = args.isEmpty
      ? await Directory.systemTemp.createTemp('anthorum_mcp_tokens_')
      : null;
  try {
    if (temp != null) await _synthetic(temp);
    await _measure(temp?.path ?? args.single);
  } finally {
    // Also after a timeout or a broken answer.
    await temp?.delete(recursive: true);
  }
  exit(0); // the server's pipes can keep the VM alive
}

Future<void> _measure(String vault) async {
  final process = await Process.start(Platform.resolvedExecutable, [
    'run',
    'bin/anthorum.dart',
    'mcp',
    vault,
  ]);
  process.stderr.listen(stderr.add);
  final lines = StreamIterator(
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
  );
  try {
    await _calls(process, lines);
  } finally {
    process.kill(); // it holds the vault's files
  }
}

Future<void> _calls(Process process, StreamIterator<String> lines) async {
  var id = 0;
  Future<(String, int)> send(String method, [Map? params]) async {
    final watch = Stopwatch()..start();
    process.stdin.writeln(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': ++id,
        'method': method,
        'params': ?params,
      }),
    );
    if (!await lines.moveNext().timeout(const Duration(minutes: 3))) {
      throw StateError('server closed');
    }
    return (lines.current, watch.elapsedMilliseconds);
  }

  final rows = <List<Object>>[];
  void row(String what, String line, int ms) {
    final result = (jsonDecode(line) as Map)['result'];
    // What reaches the model: instructions, tool list, or the text blocks.
    var text = jsonEncode(result);
    if (result is Map && result['content'] is List) {
      text = [
        for (final block in result['content'] as List) block['text'],
      ].join('\n');
    }
    rows.add([what, utf8.encode(text).length, ms]);
  }

  const meta = {
    'io.modelcontextprotocol/protocolVersion': '2026-07-28',
    'io.modelcontextprotocol/clientCapabilities': {},
  };
  final (probe, _) = await send('server/discover', {'_meta': meta});
  final modern = (jsonDecode(probe) as Map).containsKey('result');
  if (modern) {
    final (line, ms) = await send('server/discover', {'_meta': meta});
    final instructions =
        ((jsonDecode(line) as Map)['result'] as Map)['instructions'] ?? '';
    rows.add([
      'instructions (server/discover)',
      utf8.encode('$instructions').length,
      ms,
    ]);
  } else {
    final (line, ms) = await send('initialize', {
      'protocolVersion': '2025-03-26',
      'capabilities': {},
      'clientInfo': {'name': 'measure', 'version': '1'},
    });
    final instructions =
        ((jsonDecode(line) as Map)['result'] as Map)['instructions'] ?? '';
    rows.add([
      'instructions (initialize)',
      utf8.encode('$instructions').length,
      ms,
    ]);
  }
  final p = modern ? {'_meta': meta} : <String, Object>{};
  final (list, listMs) = await send('tools/list', p);
  final tools = ((jsonDecode(list) as Map)['result'] as Map)['tools'];
  rows.add([
    'tools/list (${(tools as List).length} tools)',
    utf8.encode(jsonEncode(tools)).length,
    listMs,
  ]);
  Future<void> call(String what, String name, Map arguments) async {
    final (line, ms) = await send('tools/call', {
      ...p,
      'name': name,
      'arguments': arguments,
    });
    row(what, line, ms);
  }

  await call('search "note"', 'search', {'query': 'note'});
  await call('list_tasks', 'list_tasks', {});
  await call('incoming_list', 'incoming_list', {});
  await call('backlinks hub', 'backlinks', {'id': 'hub'});
  await call('get_note long', 'get_note', {'id': 'long'});
  await call('recall', 'recall', {'query': 'note'});
  await process.stdin.close();
  await process.exitCode;

  stdout.writeln('| What | Bytes | ~Tokens | ms |');
  stdout.writeln('| --- | ---: | ---: | ---: |');
  var setup = 0;
  for (final r in rows) {
    if (rows.indexOf(r) < 2) setup += r[1] as int;
    stdout.writeln('| ${r[0]} | ${r[1]} | ${(r[1] as int) ~/ 4} | ${r[2]} |');
  }
  stdout.writeln('| setup per session | $setup | ${setup ~/ 4} | |');
}

Future<void> _synthetic(Directory root) async {
  Future<void> write(String path, String text) async {
    final file = File('${root.path}/$path');
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  await write('.anthorum/settings.json', '{"version":5}');
  String note(String id, String title, String body) =>
      '#import "/_system/tylog.typ" as tylog\n'
      '#show: tylog.note.with(id: "$id", title: "$title", '
      'attention: "new")\n\n$body\n';
  await write('notes/hub.typ', note('hub', 'Hub', 'The hub note.'));
  for (var i = 0; i < 300; i++) {
    await write(
      'notes/n$i.typ',
      note(
        'n$i',
        'Note number $i with a fairly long title',
        'This note links to #tylog.ref-note("hub")[Hub].\n\n'
            '#tylog.task(id: "t$i-a", text: "Task A of note $i", status: "todo")\n'
            '#tylog.task(id: "t$i-b", text: "Task B of note $i", status: "done")\n',
      ),
    );
  }
  await write(
    'notes/long.typ',
    note(
      'long',
      'A long note',
      List.filled(1500, 'A line of a long note.').join('\n'),
    ),
  );
}
