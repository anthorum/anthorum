import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tylog_core/tylog_core.dart';

const _header = '#import "/_system/tylog.typ" as tylog\n';

String _note(String id, String title, String body, {String kind = 'note'}) =>
    '$_header#show: tylog.note.with(id: "$id", title: "$title", kind: "$kind")\n'
    '$body\n';

void main() {
  late Directory root;
  late TylogLanguageServer server;
  late List<(String, Map<String, Object?>)> sent;

  String uri(String path) => Uri.file('${root.path}/$path').toString();

  Map<String, Object?> at(String path, int line, int character) => {
    'textDocument': {'uri': uri(path)},
    'position': {'line': line, 'character': character},
  };

  setUp(() async {
    root = await Directory.systemTemp.createTemp('tylog_lsp_');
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
    server = TylogLanguageServer(notify: (m, p) => sent.add((m, p)));
    await server.handle('initialize', {'rootUri': root.uri.toString()});
  });

  tearDown(() => root.delete(recursive: true));

  test('initialize finds the vault and reports capabilities', () async {
    final sub = Directory('${root.path}/notes');
    final other = TylogLanguageServer(notify: (_, _) {});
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

  test('opening a note publishes dead-link warnings', () async {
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
    final done = serveLanguageServer(input.stream, IOSink(output.sink));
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
    expect(text, contains('"serverInfo":{"name":"tylog"'));
    expect(text, contains('"id":2,"result":null'));
  });
}
