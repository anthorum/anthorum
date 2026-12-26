import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

class _Engine implements TypstEngine {
  var broken = false;
  final requests = <Map<String, Object?>>[];

  @override
  Future<Object?> request(Map<String, Object?> request) async {
    requests.add(request);
    return switch (request['op']) {
      'render' when broken => {
        'diagnostics': [
          {'severity': 'error', 'message': 'expected expression'},
        ],
        'pages': <Object?>[],
      },
      'render' => {
        'diagnostics': <Object?>[],
        'pages': [
          {
            'svg': '<svg>v${requests.length}</svg>',
            'width': 200,
            'height': 100,
          },
        ],
      },
      'jump' => {'path': '/v/a.typ', 'line': 1, 'character': 0},
      _ => null,
    };
  }

  @override
  Future<void> close() async {}
}

class _DeadEngine extends _Engine {
  @override
  Future<Object?> request(Map<String, Object?> request) async =>
      throw StateError('the engine is gone');
}

Future<Map<String, Object?>> _get(Uri url) async {
  final client = HttpClient();
  try {
    final response = await (await client.getUrl(url)).close();
    return jsonDecode(await utf8.decoder.bind(response).join())
        as Map<String, Object?>;
  } finally {
    client.close();
  }
}

void main() {
  test(
    'serves pages, keeps the last good ones, and jumps on a click',
    () async {
      final engine = _Engine();
      final jumps = <Map<String, Object?>>[];
      final preview = await PreviewServer.start(
        engine,
        '/v/a.typ',
        onJump: jumps.add,
      );
      addTearDown(preview.close);

      final client = HttpClient();
      addTearDown(client.close);
      final html = await (await client.getUrl(preview.url)).close();
      expect(
        await utf8.decoder.bind(html).join(),
        contains('Anthorum preview'),
      );

      final first = await _get(preview.url.resolve('/pages'));
      expect(
        (first['pages'] as List).single,
        containsPair('svg', '<svg>v1</svg>'),
      );

      engine.broken = true;
      await preview.refresh();
      final broken = await _get(preview.url.resolve('/pages'));
      expect(broken['version'], greaterThan(first['version'] as int));
      expect(
        (broken['pages'] as List).single,
        containsPair('svg', '<svg>v1</svg>'),
      );
      expect(
        (broken['errors'] as List).single,
        containsPair('message', 'expected expression'),
      );

      final post = await client.postUrl(preview.url.resolve('/jump'));
      post.write(jsonEncode({'page': 1, 'x': 12.0, 'y': 16.0}));
      final answer = await post.close();
      await answer.drain<void>();
      expect(jumps.single, {'path': '/v/a.typ', 'line': 1, 'character': 0});
      expect(engine.requests.last, containsPair('page', 1));
    },
  );

  test('renders asked for while one runs are folded into one more', () async {
    final engine = _Engine();
    final preview = await PreviewServer.start(engine, '/v/a.typ');
    addTearDown(preview.close);
    await Future.wait([
      preview.refresh(),
      preview.refresh(),
      preview.refresh(),
    ]);
    final renders = engine.requests.where((r) => r['op'] == 'render');
    expect(renders.length, lessThanOrEqualTo(3));
  });

  test('real engine: renders a page and maps a click to the source', () async {
    final executable = Platform.environment['ANTHORUM_ENGINE'];
    if (executable == null) {
      markTestSkipped('ANTHORUM_ENGINE is not set');
      return;
    }
    final root = await Directory.systemTemp.createTemp('anthorum_preview_');
    addTearDown(() => root.delete(recursive: true));
    final file = File('${root.resolveSymbolicLinksSync()}/a.typ');
    await file.writeAsString(
      '#set page(width: 200pt, height: 100pt, margin: 10pt)\nHello world\n',
    );
    final engine = await TypstEngineProcess.start(
      root.resolveSymbolicLinksSync(),
    );
    expect(engine, isNotNull);
    addTearDown(engine!.close);
    final jumps = <Map<String, Object?>>[];
    final preview = await PreviewServer.start(
      engine,
      file.path,
      onJump: jumps.add,
    );
    addTearDown(preview.close);
    final pages = await _get(preview.url.resolve('/pages'));
    expect(((pages['pages'] as List).single as Map)['svg'], startsWith('<svg'));
    final client = HttpClient();
    addTearDown(client.close);
    final post = await client.postUrl(preview.url.resolve('/jump'));
    post.write(jsonEncode({'page': 1, 'x': 12.0, 'y': 16.0}));
    await (await post.close()).drain<void>();
    expect(jumps.single['line'], 1);
  });

  test('a start that fails leaves no server behind', () async {
    final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = free.port;
    await free.close();
    await expectLater(
      PreviewServer.start(_DeadEngine(), '/v/a.typ', port: port),
      throwsStateError,
    );
    final again = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    await again.close();
  });
}
