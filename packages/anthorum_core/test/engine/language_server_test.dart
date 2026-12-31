import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

const _header = '#import "/_system/tylog.typ" as tylog\n';

String _note(String id, String title, String body, {String kind = 'note'}) =>
    '$_header#show: tylog.note.with(id: "$id", title: "$title", kind: "$kind")\n'
    '$body\n';

void main() {
  late Directory root;
  late AnthorumLanguageServer server;
  late List<(String, Map<String, Object?>)> sent;

  String uri(String path) => Uri.file('${root.path}/$path').toString();

  Map<String, Object?> at(String path, int line, int character) => {
    'textDocument': {'uri': uri(path)},
    'position': {'line': line, 'character': character},
  };

  setUp(() async {
    root = await Directory.systemTemp.createTemp('anthorum_lsp_');
    await Directory('${root.path}/_system').create();
    await File('${root.path}/_system/tylog.typ').writeAsString('// helper');
    await Directory('${root.path}/notes').create();
    await File('${root.path}/notes/lighting.typ').writeAsString(
      _note(
        'lighting',
        'Lighting',
        '= Lighting\n\nKey light first.\n\n== Fill',
      ),
    );
    await File('${root.path}/notes/ada.typ').writeAsString(
      _note(
        'ada',
        'Ada Lovelace',
        'See #tylog.ref-note("lighting")[light].',
        kind: 'person',
      ),
    );
    await File('${root.path}/notes/today.typ').writeAsString(
      _note(
        'today',
        'Today',
        'Met #tylog.ref-note("ada")[Ada] about #tylog.ref-note("Lighting")[it].\n'
            'Broken #tylog.ref-note("nowhere")[x].',
      ),
    );
    sent = [];
    server = AnthorumLanguageServer(
      notify: (m, p) => sent.add((m, p)),
      startEngine: (_) async => null,
    );
    await server.handle('initialize', {'rootUri': root.uri.toString()});
  });

  tearDown(() => root.delete(recursive: true));

  test('a vault opened through a linked folder answers in its paths', () async {
    final link = Link('${root.path}_link');
    await link.create(root.path);
    addTearDown(link.delete);
    final seen = <(String, Object?)>[];
    String? engineRoot;
    final linked = AnthorumLanguageServer(
      notify: (m, p) => seen.add((m, p)),
      startEngine: (at) async {
        engineRoot = at;
        return null;
      },
    );
    await linked.handle('initialize', {
      'rootUri': Uri.directory(link.path).toString(),
    });
    final ada = Uri.file('${link.path}/notes/ada.typ').toString();
    final found =
        await linked.handle('textDocument/documentLink', {
              'textDocument': {'uri': ada},
            })
            as List;
    expect(
      (found.single as Map)['target'],
      Uri.file('${link.path}/notes/lighting.typ').toString(),
    );
    // The engine names files without links.
    expect(engineRoot, root.resolveSymbolicLinksSync());
  });

  test('initialize finds the vault and reports capabilities', () async {
    final sub = Directory('${root.path}/notes');
    final other = AnthorumLanguageServer(
      notify: (_, _) {},
      startEngine: (_) async => null,
    );
    final result =
        await other.handle('initialize', {'rootUri': sub.uri.toString()})
            as Map;
    expect((result['capabilities'] as Map)['definitionProvider'], isTrue);
    // The vault root is found above the opened folder.
    final symbols =
        await other.handle('workspace/symbol', {'query': 'ada'}) as List;
    expect(symbols.single['name'], 'Ada Lovelace');
  });

  test('go to definition follows a ref-note by id and by title', () async {
    final byId =
        await server.handle(
              'textDocument/definition',
              at('notes/today.typ', 2, 8),
            )
            as Map;
    expect(byId['uri'], uri('notes/ada.typ'));
    final byTitle =
        await server.handle(
              'textDocument/definition',
              at('notes/today.typ', 2, 45),
            )
            as Map;
    expect(byTitle['uri'], uri('notes/lighting.typ'));
  });

  test('references list the backlinks of the current note', () async {
    final refs =
        await server.handle(
              'textDocument/references',
              at('notes/lighting.typ', 2, 0),
            )
            as List;
    expect(refs.map((r) => (r as Map)['uri']).toSet(), {
      uri('notes/ada.typ'),
      uri('notes/today.typ'),
    });
  });

  test('hover shows the target note and its backlinks', () async {
    final hover =
        await server.handle('textDocument/hover', at('notes/ada.typ', 2, 10))
            as Map;
    final value = (hover['contents'] as Map)['value'] as String;
    expect(value, contains('**Lighting** · note · 2 backlinks'));
    expect(value, contains('Key light first.'));
  });

  test('opening a note publishes broken-link warnings', () async {
    final text = await File('${root.path}/notes/today.typ').readAsString();
    await server.handle('textDocument/didOpen', {
      'textDocument': {'uri': uri('notes/today.typ'), 'text': text},
    });
    final (method, params) = sent.last;
    expect(method, 'textDocument/publishDiagnostics');
    final diagnostics = params['diagnostics'] as List;
    expect(diagnostics, hasLength(1));
    expect((diagnostics.single as Map)['message'], contains('"nowhere"'));
    expect((diagnostics.single as Map)['range'], {
      'start': {'line': 3, 'character': 23},
      'end': {'line': 3, 'character': 32},
    });

    // Creating the missing note on the fly heals the link.
    await server.handle('textDocument/didOpen', {
      'textDocument': {
        'uri': uri('notes/nowhere.typ'),
        'text': _note('nowhere', 'Nowhere', ''),
      },
    });
    await server.handle('textDocument/didSave', {
      'textDocument': {'uri': uri('notes/nowhere.typ')},
    });
    final healed = sent.lastWhere((s) => s.$2['uri'] == uri('notes/today.typ'));
    expect(healed.$2['diagnostics'], isEmpty);
  });

  test('completion offers notes inside ref-note and after [[', () async {
    const typed = 'Next #tylog.ref-note("Li';
    const wiki = 'And [[Ada';
    await server.handle('textDocument/didOpen', {
      'textDocument': {
        'uri': uri('notes/draft.typ'),
        'text': _note('draft', 'Draft', '$typed\n$wiki'),
      },
    });
    final inside =
        await server.handle(
              'textDocument/completion',
              at('notes/draft.typ', 2, typed.length),
            )
            as List;
    final lighting = inside.cast<Map>().firstWhere(
      (i) => i['label'] == 'Lighting',
    );
    expect((lighting['textEdit'] as Map)['newText'], 'lighting');

    final bracket =
        await server.handle(
              'textDocument/completion',
              at('notes/draft.typ', 3, wiki.length),
            )
            as List;
    final ada = bracket.cast<Map>().firstWhere(
      (i) => i['label'] == 'Ada Lovelace',
    );
    expect(ada['textEdit'], {
      'range': {
        'start': {'line': 3, 'character': 4},
        'end': {'line': 3, 'character': wiki.length},
      },
      'newText': '#tylog.ref-note("ada")[Ada Lovelace]',
    });
  });

  test('completion takes the ]] that an editor closed itself', () async {
    const wiki = '[[Ada]] and more';
    await server.handle('textDocument/didOpen', {
      'textDocument': {
        'uri': uri('notes/draft.typ'),
        'text': _note('draft', 'Draft', wiki),
      },
    });
    final items =
        await server.handle(
              'textDocument/completion',
              at('notes/draft.typ', 2, 5),
            )
            as List;
    final ada = items.cast<Map>().firstWhere(
      (i) => i['label'] == 'Ada Lovelace',
    );
    expect((ada['textEdit'] as Map)['range'], {
      'start': {'line': 2, 'character': 0},
      'end': {'line': 2, 'character': 7},
    });
  });

  test('outline nests headings and skips code samples', () async {
    await server.handle('textDocument/didOpen', {
      'textDocument': {
        'uri': uri('notes/outline.typ'),
        'text': _note(
          'outline',
          'Outline',
          '= One\n== Two\n```\n= not a heading\n```\n= Three',
        ),
      },
    });
    final symbols =
        await server.handle('textDocument/documentSymbol', {
              'textDocument': {'uri': uri('notes/outline.typ')},
            })
            as List;
    expect(symbols.map((s) => (s as Map)['name']), ['One', 'Three']);
    expect(((symbols.first as Map)['children'] as List).single['name'], 'Two');
  });

  test('document links point resolved ref-notes at their files', () async {
    final links =
        await server.handle('textDocument/documentLink', {
              'textDocument': {'uri': uri('notes/today.typ')},
            })
            as List;
    expect(links.map((l) => (l as Map)['target']), [
      uri('notes/ada.typ'),
      uri('notes/lighting.typ'),
    ]);
  });

  test('stdio framing answers initialize, shutdown and exit', () async {
    final input = StreamController<List<int>>();
    final output = StreamController<List<int>>();
    final received = <int>[];
    output.stream.listen(received.addAll);
    final done = serveLanguageServer(
      input.stream,
      IOSink(output.sink),
      create: (n, _) =>
          AnthorumLanguageServer(notify: n, startEngine: (_) async => null),
    );
    void send(Map<String, Object?> message) {
      final body = utf8.encode(jsonEncode(message));
      input.add(ascii.encode('Content-Length: ${body.length}\r\n\r\n'));
      input.add(body);
    }

    send({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'initialize',
      'params': {'rootUri': root.uri.toString()},
    });
    send({'jsonrpc': '2.0', 'id': 2, 'method': 'shutdown'});
    send({'jsonrpc': '2.0', 'method': 'exit'});
    await done;
    await Future<void>.delayed(Duration.zero);
    final text = utf8.decode(received);
    expect(text, contains('"serverInfo":{"name":"anthorum"'));
    expect(text, contains('"id":2,"result":null'));
  });

  test('Typst errors, completion and hover come from the engine', () async {
    final engine = _FakeEngine();
    final typed = <(String, Map<String, Object?>)>[];
    final withEngine = AnthorumLanguageServer(
      notify: (m, p) => typed.add((m, p)),
      startEngine: (_) async => engine,
      checkDelay: Duration.zero,
    );
    await withEngine.handle('initialize', {'rootUri': root.uri.toString()});
    final text = await File('${root.path}/notes/today.typ').readAsString();
    await withEngine.handle('textDocument/didOpen', {
      'textDocument': {'uri': uri('notes/today.typ'), 'text': text},
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(engine.ops, containsAllInOrder(['open', 'check']));
    final diagnostics = typed.last.$2['diagnostics'] as List;
    // The Typst error first, then the vault's dead link.
    expect(diagnostics.map((d) => (d as Map)['source']), ['typst', 'anthorum']);
    expect((diagnostics.first as Map)['message'], 'unknown variable\nhint: x');

    final completion =
        await withEngine.handle(
              'textDocument/completion',
              at('notes/today.typ', 4, 0),
            )
            as List;
    expect((completion.single as Map)['label'], 'text');
    expect((completion.single as Map)['insertTextFormat'], 2);

    // A note link still gets the vault hover, not the engine's.
    final link =
        await withEngine.handle(
              'textDocument/hover',
              at('notes/today.typ', 2, 8),
            )
            as Map;
    expect((link['contents'] as Map)['value'], contains('Ada Lovelace'));
    final code =
        await withEngine.handle(
              'textDocument/hover',
              at('notes/today.typ', 4, 0),
            )
            as Map;
    expect((code['contents'] as Map)['value'], '```typst\n1 + 1\n```');
    await withEngine.dispose();
    expect(engine.closed, isTrue);
  });

  test('quick fixes come from the vault heal detectors', () async {
    const body =
        'See #tylog.ref-note("LIGHTING")[light] and '
        '#tylog.ref-note("Brand New Topic")[new].';
    await server.handle('textDocument/didOpen', {
      'textDocument': {
        'uri': uri('notes/fix.typ'),
        'text': _note('fix', 'Fix', body),
      },
    });
    Future<List<Map>> actions(int from, int to) async =>
        (await server.handle('textDocument/codeAction', {
                  'textDocument': {'uri': uri('notes/fix.typ')},
                  'range': {
                    'start': {'line': 2, 'character': from},
                    'end': {'line': 2, 'character': to},
                  },
                  'context': {'diagnostics': <Object?>[]},
                })
                as List)
            .cast<Map>();

    final caseFix = (await actions(10, 10)).single;
    expect(caseFix['title'], 'Heal: fix the letter case of the link');
    expect(caseFix['isPreferred'], isTrue);
    final change =
        ((caseFix['edit'] as Map)['documentChanges'] as List).single as Map;
    expect((change['textDocument'] as Map)['uri'], uri('notes/fix.typ'));
    expect(
      ((change['edits'] as List).single as Map)['newText'],
      contains('lighting'),
    );

    final create = (await actions(50, 50)).single;
    expect(create['title'], 'Heal: create the note "Brand New Topic"');
    final steps = (create['edit'] as Map)['documentChanges'] as List;
    expect((steps.first as Map)['kind'], 'create');
    expect(
      (((steps.last as Map)['edits'] as List).single as Map)['newText'],
      contains('title: "Brand New Topic"'),
    );

    // No dead link under the cursor, no quick fix.
    expect(await actions(0, 2), isEmpty);
  });

  test('editor commands: today, new note, heal, export (LSP.20)', () async {
    final requests = <(String, Map<String, Object?>)>[];
    final client = AnthorumLanguageServer(
      notify: (_, _) {},
      requestClient: (m, p) => requests.add((m, p)),
      startEngine: (_) async => _FakeEngine(),
      checkDelay: Duration.zero,
    );
    addTearDown(client.dispose);
    await client.handle('initialize', {'rootUri': root.uri.toString()});
    Future<Map> run(
      String command, [
      List<Object?> arguments = const [],
    ]) async =>
        await client.handle('workspace/executeCommand', {
              'command': command,
              'arguments': arguments,
            })
            as Map;

    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final day = '${now.year}-${two(now.month)}-${two(now.day)}';
    final today = await run('anthorum.today');
    final daily = 'daily/${now.year}/${two(now.month)}/$day.typ';
    expect(today['uri'], uri(daily));
    expect(
      File('${root.path}/$daily').readAsStringSync(),
      emptyDailyTemplate(daily),
    );
    expect(requests.last.$2['uri'], uri(daily));
    // A second call opens the page and never overwrites it.
    File('${root.path}/$daily').writeAsStringSync('kept');
    await run('anthorum.today');
    expect(File('${root.path}/$daily').readAsStringSync(), 'kept');

    final note = await run('anthorum.newNote', ['Stage Plan']);
    expect(note['uri'], uri('notes/Stage Plan.typ'));
    final source = File('${root.path}/notes/Stage Plan.typ').readAsStringSync();
    expect(source, contains('title: "Stage Plan"'));
    expect(source, contains('-stage-plan"'));
    final again = await run('anthorum.newNote', ['Stage Plan']);
    expect(again['uri'], uri('notes/Stage Plan (2).typ'));

    await client.handle('textDocument/didOpen', {
      'textDocument': {
        'uri': uri('notes/fix.typ'),
        'text': _note('fix', 'Fix', 'A #tylog.ref-note("LIGHTING")[l].'),
      },
    });
    expect(await run('anthorum.heal', [uri('notes/fix.typ')]), {'fixed': 1});
    expect(requests.last.$1, 'workspace/applyEdit');
    final changes =
        ((requests.last.$2['edit'] as Map)['documentChanges'] as List).single
            as Map;
    expect(
      ((changes['edits'] as List).single as Map)['newText'],
      contains('"lighting"'),
    );

    final pdf = await run('anthorum.export', [uri('notes/fix.typ')]);
    expect(pdf['path'], '${root.path}/notes/fix.pdf');
  });

  test('anthorum.preview opens the browser and jumps the editor', () async {
    final requests = <(String, Map<String, Object?>)>[];
    final withEngine = AnthorumLanguageServer(
      notify: (_, _) {},
      requestClient: (m, p) => requests.add((m, p)),
      startEngine: (_) async => _FakeEngine(),
      checkDelay: Duration.zero,
    );
    addTearDown(withEngine.dispose);
    await withEngine.handle('initialize', {'rootUri': root.uri.toString()});
    expect(
      ((await withEngine.handle('initialize', {'rootUri': root.uri.toString()})
              as Map)['capabilities']
          as Map)['executeCommandProvider'],
      {
        'commands': [
          'anthorum.preview',
          'anthorum.export',
          'anthorum.today',
          'anthorum.newNote',
          'anthorum.heal',
        ],
      },
    );
    final result =
        await withEngine.handle('workspace/executeCommand', {
              'command': 'anthorum.preview',
              'arguments': [uri('notes/today.typ')],
            })
            as Map;
    final url = result['url'] as String;
    expect(url, startsWith('http://127.0.0.1:'));
    expect(requests.single.$1, 'window/showDocument');
    expect(requests.single.$2, {'uri': url, 'external': true});

    final client = HttpClient();
    addTearDown(client.close);
    final post = await client.postUrl(Uri.parse(url).resolve('/jump'));
    post.write('{"page": 1, "x": 10, "y": 10}');
    await (await post.close()).drain<void>();
    expect(requests.last.$2['uri'], uri('notes/today.typ'));
    expect(requests.last.$2['selection'], {
      'start': {'line': 2, 'character': 5},
      'end': {'line': 2, 'character': 5},
    });
  });

  test('real anthorum-engine, when ANTHORUM_ENGINE points at one', () async {
    if (Platform.environment['ANTHORUM_ENGINE'] == null) {
      markTestSkipped('ANTHORUM_ENGINE is not set');
      return;
    }
    expect(
      File(Platform.environment['ANTHORUM_ENGINE']!).existsSync(),
      isTrue,
      reason: 'ANTHORUM_ENGINE must point at a built anthorum-engine',
    );
    final typed = <(String, Map<String, Object?>)>[];
    final real = AnthorumLanguageServer(
      notify: (m, p) => typed.add((m, p)),
      checkDelay: Duration.zero,
    );
    await real.handle('initialize', {'rootUri': root.uri.toString()});
    await real.handle('textDocument/didOpen', {
      'textDocument': {
        'uri': uri('notes/plain.typ'),
        'text': 'Hello #undefined-thing\n#tex',
      },
    });
    for (var i = 0; i < 100 && typed.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    for (var i = 0; i < 100; i++) {
      final last = typed.last.$2['diagnostics'] as List;
      if (last.isNotEmpty) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final diagnostics = typed.last.$2['diagnostics'] as List;
    expect((diagnostics.single as Map)['message'], contains('undefined-thing'));
    final completion =
        await real.handle(
              'textDocument/completion',
              at('notes/plain.typ', 1, 4),
            )
            as List;
    expect(completion.map((i) => (i as Map)['label']), contains('text'));
    await real.dispose();
  });

  group('files changed outside the editor', () {
    Future<void> open(String path) async =>
        server.handle('textDocument/didOpen', {
          'textDocument': {
            'uri': uri(path),
            'text': await File('${root.path}/$path').readAsString(),
          },
        });

    List<String> broken(String path) => [
      for (final d
          in sent.lastWhere((s) => s.$2['uri'] == uri(path)).$2['diagnostics']
              as List)
        (d as Map)['message'] as String,
    ];

    test('a new note heals the link, a deleted one breaks it', () async {
      await open('notes/today.typ');
      await File(
        '${root.path}/notes/nowhere.typ',
      ).writeAsString(_note('nowhere', 'Nowhere', ''));
      await File('${root.path}/notes/ada.typ').delete();
      await server.handle('workspace/didChangeWatchedFiles', {
        'changes': [
          {'uri': uri('notes/nowhere.typ'), 'type': 1},
          {'uri': uri('notes/ada.typ'), 'type': 3},
        ],
      });
      expect(broken('notes/today.typ'), [contains('"ada"')]);
    });

    test('a renamed folder moves its notes', () async {
      await Directory('${root.path}/notes').rename('${root.path}/pages');
      await server.handle('workspace/didRenameFiles', {
        'files': [
          {'oldUri': uri('notes'), 'newUri': uri('pages')},
        ],
      });
      final found =
          await server.handle('workspace/symbol', {'query': 'Lighting'})
              as List;
      expect(
        {for (final s in found) ((s as Map)['location'] as Map)['uri']},
        {uri('pages/lighting.typ')},
      );
    });

    test('an editor that can not watch: a save looks', () async {
      await open('notes/today.typ');
      await File('${root.path}/notes/ada.typ').delete();
      await server.handle('textDocument/didSave', {
        'textDocument': {'uri': uri('notes/today.typ')},
      });
      expect(broken('notes/today.typ'), hasLength(2));
    });

    test('an editor that can watch is asked to', () async {
      final asked = <String>[];
      final watching = AnthorumLanguageServer(
        notify: (_, _) {},
        requestClient: (method, _) => asked.add(method),
        startEngine: (_) async => null,
      );
      await watching.handle('initialize', {
        'rootUri': root.uri.toString(),
        'capabilities': {
          'workspace': {
            'didChangeWatchedFiles': {'dynamicRegistration': true},
          },
        },
      });
      await watching.handle('initialized', {});
      expect(asked, ['client/registerCapability']);
    });
  });
}

class _FakeEngine implements TypstEngine {
  final ops = <String>[];
  var closed = false;

  @override
  Future<Object?> request(Map<String, Object?> request) async {
    ops.add(request['op'] as String);
    final position = {'line': 4, 'character': 0};
    return switch (request['op']) {
      'check' => {
        'diagnostics': [
          {
            'path': request['path'],
            'severity': 'error',
            'message': 'unknown variable',
            'hints': ['x'],
            'range': {'start': position, 'end': position},
          },
          {
            'path': '/elsewhere/other.typ',
            'severity': 'error',
            'message': 'not this file',
            'hints': <String>[],
            'range': {'start': position, 'end': position},
          },
        ],
      },
      'complete' => {
        'from': position,
        'to': position,
        'items': [
          {'label': 'text', 'kind': 'function', 'snippet': r'text(${1:body})'},
        ],
      },
      'hover' => {'text': '1 + 1', 'code': true},
      'jump' => {'path': request['path'], 'line': 2, 'character': 5},
      'export' => {'diagnostics': <Object?>[], 'written': request['out']},
      _ => null,
    };
  }

  @override
  Future<void> close() async => closed = true;
}
