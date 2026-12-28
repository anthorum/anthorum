import 'dart:convert';
import 'dart:io';
import 'package:test/test.dart';

import '../support/cli.dart';

void main() {
  test('health_report lists what the repair engine finds (SIM.2)', () async {
    final vault = await Directory.systemTemp.createTemp('anthorum_mcp_health_');
    addTearDown(() => vault.delete(recursive: true));
    Future<File> write(String path, String text) async {
      final file = File('${vault.path}/$path');
      await file.parent.create(recursive: true);
      return file.writeAsString(text);
    }

    await write('.anthorum/settings.json', '{"version":5}');
    final note = await write('notes/broken.typ', 'missing header');
    // A report that 0.51.0 left behind.
    final old = await write('_system/health/2026-11-05.json', '{"scanned":2}');

    Future<Map> call(Map<String, Object> arguments) async {
      final process = await Process.start(Platform.resolvedExecutable, [
        cliFile,
        'mcp',
        vault.path,
      ]);
      process.stdin.writeln(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'tools/call',
          'params': {'name': 'health_report', 'arguments': arguments},
        }),
      );
      await process.stdin.close();
      final rows = await process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .toList();
      expect(await process.exitCode, 0);
      final result = (jsonDecode(rows.single) as Map)['result'];
      expect(result['isError'], isNot(true), reason: '$result');
      return jsonDecode(result['content'][0]['text'] as String) as Map;
    }

    final heal = Directory('${vault.path}/_system/heal');
    expect((await call({}))['issues'], isEmpty);
    expect(heal.existsSync(), isFalse, reason: 'reading writes nothing');

    const card = {
      'path': 'notes/broken.typ',
      'code': 'missing-note-header',
      'automatic': false,
    };
    final fresh = await call({'refresh': true});
    expect(fresh['scanned'], 1);
    expect(fresh['issues'], [card]);
    // The card stays for the app and for the next question.
    expect((await call({}))['issues'], [card]);

    expect(await note.readAsString(), 'missing header');
    expect(await old.readAsString(), '{"scanned":2}');
    expect(old.parent.listSync(), hasLength(1));
  });
}
