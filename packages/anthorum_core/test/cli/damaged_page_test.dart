// One page that is not text must not stop the tools for all others.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

import '../../bin/anthorum.dart' show previewWatches, watchFolders;
import '../../bin/mcp.dart' show callMcpTool, serveMcp;

void main() {
  late Directory vault;

  Future<void> write(String path, String text) async {
    final file = File('${vault.path}/$path');
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  Future<(List<String>, bool)> call(
    String name,
    Map<String, Object> args,
  ) async {
    final result =
        await callMcpTool(vault, {'name': name, 'arguments': args}) as Map;
    return (
      [for (final part in result['content'] as List) part['text'] as String],
      result['isError'] == true,
    );
  }

  setUp(() async {
    vault = await Directory.systemTemp.createTemp('anthorum_damaged_');
    addTearDown(() => vault.delete(recursive: true));
    await write('.anthorum/settings.json', '{"version":5}');
    await write(
      'notes/garden.typ',
      '#import "/_system/tylog.typ" as tylog\n'
          '#show: tylog.note.with(id: "garden", title: "Garden")\n\nBuy glass.\n',
    );
    await File(
      '${vault.path}/notes/broken.typ',
    ).writeAsBytes([0x23, 0xff, 0xfe, 0x80]);
  });

  test('search, get_note and recall answer and name the page', () async {
    final (found, failed) = await call('search', {'query': 'glass'});
    expect(failed, false, reason: '$found');
    expect(found.first, contains('garden'));
    expect(found.last, contains('notes/broken.typ'));

    expect((await call('get_note', {'id': 'garden'})).$2, false);
    final (missing, isError) = await call('get_note', {'id': 'other'});
    expect(isError, true);
    expect(missing.single, contains('notes/broken.typ'));

    final (recalled, recallFailed) = await call('recall', {'query': 'glass'});
    expect(recallFailed, false, reason: '$recalled');
    expect(
      recalled.single,
      allOf(contains('Garden'), contains('notes/broken.typ')),
    );
  });

  test('a damaged decision record does not hide the others', () async {
    final folder = Directory('${vault.path}/$factRecordsFolder');
    await folder.create(recursive: true);
    await File('${folder.path}/bad.typ').writeAsBytes([0xff]);
    expect((await call('recall', {'query': 'glass'})).$2, false);
  });

  test('edit_note, add_task and upsert_record write', () async {
    for (final (name, args) in [
      ('edit_note', {'id': 'garden', 'mode': 'append', 'text': 'More.'}),
      ('add_task', {'id': 'garden', 'text': 'Order glass'}),
      (
        'upsert_record',
        {
          'kind': 'news-item',
          'id': 'n1',
          'title': 'News',
          'owner': 'agent-a',
          'properties': <String, Object>{},
        },
      ),
    ]) {
      final (text, failed) = await call(name, args);
      expect(failed, false, reason: '$name: $text');
    }
  });

  test('a fault inside is told as one, not as a bad request', () async {
    await write('$repoMapDir/example__garden.json', '{');
    final out = File('${vault.path}/out.txt');
    final sink = out.openWrite();
    await serveMcp(
      vault,
      Stream.value(
        utf8.encode(
          [
            jsonEncode({
              'jsonrpc': '2.0',
              'id': 1,
              'method': 'tools/call',
              'params': {
                'name': 'repo_map',
                'arguments': {'repo': 'example/garden'},
              },
            }),
            '{not json',
            '{"id": 3}',
            '',
          ].join('\n'),
        ),
      ),
      sink,
    );
    await sink.close();
    final errors = [
      for (final line in await out.readAsLines())
        (jsonDecode(line) as Map)['error'] as Map,
    ];
    expect([for (final e in errors) e['code']], [-32603, -32700, -32600]);
    expect(errors.first['message'], isNot(contains('Invalid request')));
  });

  test('preview hears of files in folders below, new ones too', () async {
    final root = Directory.systemTemp.createTempSync('watch');
    addTearDown(() => root.deleteSync(recursive: true));
    final below = Directory('${root.path}/notes')..createSync();
    final heard = <String>{};
    final listening = watchFolders(root).listen((e) => heard.add(e.path));
    addTearDown(listening.cancel);
    Future<void> until(String path) async {
      for (var i = 0; i < 100 && !heard.contains(path); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(heard, contains(path));
    }

    File('${below.path}/a.typ').writeAsStringSync('a');
    await until('${below.path}/a.typ');
    final later = Directory('${below.path}/later')..createSync();
    await until(later.path);
    File('${later.path}/b.typ').writeAsStringSync('b');
    await until('${later.path}/b.typ');
  }, skip: Platform.isLinux ? null : 'Linux only');

  test('preview follows files of a project inside a dot folder', () {
    final s = Platform.pathSeparator;
    final root = '${s}home$s.work${s}thesis';
    expect(previewWatches(root, '$root${s}main.typ'), true);
    expect(previewWatches(root, '$root$s.git${s}index'), false);
    expect(previewWatches(root, '$root${s}part$s.swap.typ'), false);
  });
}
