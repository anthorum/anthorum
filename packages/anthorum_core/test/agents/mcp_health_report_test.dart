import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:test/test.dart';

void main() {
    test(
    'health_report returns the latest saved report without writing',
    () async {
      final vault = await Directory.systemTemp.createTemp(
        'anthorum_mcp_health_',
      );
      addTearDown(() => vault.delete(recursive: true));
      final settings = File('${vault.path}/.anthorum/settings.json');
      await settings.parent.create(recursive: true);
      await settings.writeAsString('{"version":5}');
      final process = await Process.start(Platform.resolvedExecutable, [
        'run',
        'bin/anthorum.dart',
        'mcp',
        vault.path,
      ]);
      final responses = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      );
      addTearDown(() async {
        await responses.cancel();
      });
      Future<Map> call(int id) async {
        process.stdin.writeln(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': id,
            'method': 'tools/call',
            'params': {
              'name': 'health_report',
              'arguments': <String, Object>{},
            },
          }),
        );
        expect(await responses.moveNext(), true);
        return jsonDecode(responses.current) as Map;
      }

      expect((await call(1))['result']['isError'], true);
      final health = Directory('${vault.path}/_system/health');
      await health.create(recursive: true);
      await File(
        '${health.path}/2026-11-01.json',
      ).writeAsString('{"scanned":1}');
      await File(
        '${health.path}/2026-11-05.json',
      ).writeAsString('{"scanned":2}');
      await File('${health.path}/typst-cursor.json').writeAsString('{}');
      final result = (await call(2))['result'];
      expect(jsonDecode(result['content'][0]['text'] as String), {
        'scanned': 2,
      });
      await process.stdin.close();
      expect(await process.exitCode, 0);
      expect(
        await File('${health.path}/2026-11-05.json').readAsString(),
        '{"scanned":2}',
      );
    },
  );

  test('health_report can generate a fresh report', () async {
    final vault = await Directory.systemTemp.createTemp(
      'anthorum_mcp_refresh_',
    );
    addTearDown(() => vault.delete(recursive: true));
    final settings = File('${vault.path}/.anthorum/settings.json');
    await settings.parent.create(recursive: true);
    await settings.writeAsString('{"version":5}');
    final note = File('${vault.path}/notes/broken.typ');
    await note.parent.create(recursive: true);
    await note.writeAsString('missing header');
    final process = await Process.start(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'mcp',
      vault.path,
    ]);
    process.stdin.writeln(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'tools/call',
        'params': {
          'name': 'health_report',
          'arguments': {'refresh': true},
        },
      }),
    );
    await process.stdin.close();
    final rows = await process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .toList();
    expect(await process.exitCode, 0);
    final result = (jsonDecode(rows.single) as Map)['result'];
    expect(result['isError'], isNot(true));
    final report = jsonDecode(result['content'][0]['text'] as String) as Map;
    expect(report['scanned'], 1);
    expect(
      report['issues'],
      contains(
        predicate(
          (issue) =>
              issue is Map &&
              issue['path'] == 'notes/broken.typ' &&
              issue['code'] == 'missing-note-header',
        ),
      ),
    );
    expect(
      await File(
        '${vault.path}/_system/health/${report['date']}.json',
      ).exists(),
      true,
    );
  });
}
