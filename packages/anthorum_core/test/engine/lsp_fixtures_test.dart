import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

/// Snapshot tests: every case in `spec/fixtures/lsp/cases.jsonl` is replayed
/// against the sample vault and compared with its recorded answer
/// (spec/fixtures/lsp/README.md). `UPDATE_LSP_SNAPSHOTS=1` rewrites them.
void main() {
  final fixtures = Directory('../../spec/fixtures/lsp');
  final update = Platform.environment['UPDATE_LSP_SNAPSHOTS'] == '1';
  final cases = File('${fixtures.path}/cases.jsonl')
      .readAsLinesSync()
      .where((line) => line.trim().isNotEmpty)
      .map((line) => jsonDecode(line) as Map<String, Object?>)
      .toList();

  late Directory root;
  late AnthorumLanguageServer server;
  late List<(String, Map<String, Object?>)> sent;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('anthorum_lsp_fixtures_');
    root = Directory(root.resolveSymbolicLinksSync());
    final vault = Directory('${fixtures.path}/vault');
    for (final file in vault.listSync(recursive: true).whereType<File>()) {
      final relative = file.path.substring(vault.path.length + 1);
      final copy = File('${root.path}/$relative');
      await copy.parent.create(recursive: true);
      await file.copy(copy.path);
    }
    sent = [];
    server = AnthorumLanguageServer(
      notify: (m, p) => sent.add((m, p)),
      startEngine: (_) async => null,
      checkDelay: Duration.zero,
    );
    await server.handle('initialize', {'rootUri': root.uri.toString()});
  });

  tearDownAll(() async {
    await server.dispose();
    await root.delete(recursive: true);
  });

  String uri(String path) => Uri.file('${root.path}/$path').toString();

  Object? normalise(Object? value) {
    final prefix = Uri.directory(root.path).toString();
    return jsonDecode(
      jsonEncode(value)
          .replaceAll(prefix, 'vault:///')
          .replaceAll('${root.path}/', 'vault:///'),
    );
  }

  Future<Object?> answer(Map<String, Object?> c) async {
    final file = c['file'] as String?;
    if (file != null) {
      await server.handle('textDocument/didOpen', {
        'textDocument': {
          'uri': uri(file),
          'text': File('${root.path}/$file').readAsStringSync(),
        },
      });
    }
    final document = {'uri': ?(file == null ? null : uri(file))};
    final position = {'line': c['line'], 'character': c['character']};
    final method = c['method'] as String;
    switch (method) {
      case 'diagnostics':
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return sent
            .lastWhere(
              (m) =>
                  m.$1 == 'textDocument/publishDiagnostics' &&
                  m.$2['uri'] == uri(file!),
            )
            .$2;
      case 'workspace/symbol':
        return server.handle(method, {'query': c['query']});
      case 'textDocument/documentSymbol' || 'textDocument/documentLink':
        return server.handle(method, {'textDocument': document});
      case 'textDocument/codeAction':
        return server.handle(method, {
          'textDocument': document,
          'range': {'start': position, 'end': position},
          'context': {'diagnostics': <Object?>[]},
        });
      case 'textDocument/references':
        return server.handle(method, {
          'textDocument': document,
          'position': position,
          'context': {'includeDeclaration': false},
        });
      default:
        return server.handle(method, {
          'textDocument': document,
          'position': position,
        });
    }
  }

  for (final c in cases) {
    final name = c['name'] as String;
    test(name, () async {
      final got = normalise(await answer(c));
      final snapshot = File('${fixtures.path}/snapshots/$name.json');
      final text = '${const JsonEncoder.withIndent('  ').convert(got)}\n';
      if (update || !snapshot.existsSync()) {
        snapshot.writeAsStringSync(text);
        if (!update) fail('New snapshot written: ${snapshot.path}');
        return;
      }
      expect(text, snapshot.readAsStringSync(), reason: 'snapshot $name');
    });
  }

  test('every snapshot has a case', () {
    final names = {for (final c in cases) '${c['name']}.json'};
    final files = Directory(
      '${fixtures.path}/snapshots',
    ).listSync().map((f) => f.uri.pathSegments.last).toSet();
    expect(files.difference(names), isEmpty);
  });
}
