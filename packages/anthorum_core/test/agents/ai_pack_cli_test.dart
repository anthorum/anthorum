import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:test/test.dart';

import '../support/cli.dart';

void main() {
  test('ai-pack cuts servers and tasks, never keys', () async {
    final dir = await Directory.systemTemp.createTemp('ai_pack_cli_');
    addTearDown(() => dir.delete(recursive: true));
    Directory('${dir.path}/vault/_system/settings').createSync(recursive: true);
    File('${dir.path}/vault/_system/settings/ai.json').writeAsStringSync(
      jsonEncode({
        'schema': 1,
        '_written_by': {'device': 'Mac'},
        'connections': [
          {'id': 'pc', 'url': 'http://pc:8888/v1'},
          {'id': 'cloud', 'url': 'https://api.example/v1', 'cloud': true},
        ],
        'tasks': {
          'screenshots': {'connection': 'pc', 'host': 'PC'},
          'translate': {'quality': 'best'},
        },
      }),
    );
    final out = '${dir.path}/pc.anthorumpack';
    final r = await Process.run(Platform.resolvedExecutable, [
      cliFile,
      'ai-pack',
      '${dir.path}/vault',
      'screenshots-pc',
      'Screenshots on PC',
      out,
      '--connections',
      'pc',
      '--tasks',
      'screenshots',
    ]);
    expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
    final files = {
      for (final f in ZipDecoder().decodeBytes(File(out).readAsBytesSync()))
        f.name: utf8.decode(f.content),
    };
    expect(jsonDecode(files['settings/ai.json']!), {
      'connections': [
        {'id': 'pc', 'url': 'http://pc:8888/v1'},
      ],
      'tasks': {
        'screenshots': {'connection': 'pc', 'host': 'PC'},
      },
    });
    expect(jsonDecode(files['manifest.json']!)['requires'], {
      'builtin': ['ai'],
    });
  });
}
