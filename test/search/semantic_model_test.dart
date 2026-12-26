import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/retrieval/semantic_model.dart';

void main() {
  late HttpServer server;
  late Directory root;
  final files = {
    'model_O4.onnx': [1, 2, 3],
    'tokenizer.json': [4, 5, 6],
  };
  late List<SemanticModelFile> manifest;
  final asked = <String>[];
  final ranges = <String?>[];

  /// Breaks the line after the first byte.
  var breaks = false;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    root = await Directory.systemTemp.createTemp('semantic-model-test-');
    manifest = [
      for (final entry in files.entries)
        SemanticModelFile(
          entry.key,
          entry.value.length,
          sha256.convert(entry.value).toString(),
        ),
    ];
    server.listen((request) async {
      final name = request.uri.pathSegments.last;
      asked.add(name);
      final range = request.headers.value('range');
      ranges.add(range);
      var bytes = files[name]!;
      if (range != null) {
        final from = int.parse(RegExp(r'\d+').firstMatch(range)![0]!);
        request.response
          ..statusCode = HttpStatus.partialContent
          ..headers.set('content-range', 'bytes $from-2/3');
        bytes = bytes.sublist(from);
      }
      if (breaks) {
        final socket = await request.response.detachSocket(writeHeaders: false);
        socket.write('HTTP/1.1 200 OK\r\ncontent-length: 3\r\n\r\n');
        socket.add(bytes.sublist(0, 1));
        await socket.close();
        return;
      }
      request.response.add(bytes.sublist(0, 1));
      await request.response.flush();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      request.response.add(bytes.sublist(1));
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    if (await root.exists()) await root.delete(recursive: true);
  });

  SemanticModelStore store() => SemanticModelStore(
    root,
    manifest: manifest,
    baseUrl: 'http://${server.address.host}:${server.port}',
  );

  test('downloads and verifies the pinned files', () async {
    await store().download();
    final installed = await store().installed();
    expect(installed?.model, endsWith('model_O4.onnx'));
    expect(installed?.tokenizer, endsWith('tokenizer.json'));
    expect(await File('${root.path}/verified').exists(), isTrue);
  });

  test('sha mismatch leaves no install or part files', () async {
    manifest = [SemanticModelFile('model_O4.onnx', 3, 'wrong')];
    await expectLater(store().download(), throwsStateError);
    expect(await store().installed(), isNull);
    expect(await File('${root.path}/model_O4.onnx.part').exists(), isFalse);
    expect(await File('${root.path}/model_O4.onnx').exists(), isFalse);
  });

  test('cancellation removes partial files', () async {
    var cancel = false;
    await expectLater(
      store().download(
        onProgress: (received, _) {
          if (received >= 1) cancel = true;
        },
        cancelled: () => cancel,
      ),
      throwsA(isA<Exception>()),
    );
    expect(await store().installed(), isNull);
    expect(await File('${root.path}/model_O4.onnx.part').exists(), isFalse);
  });

  test('marker is required for installed', () async {
    await File(
      '${root.path}/model_O4.onnx',
    ).writeAsBytes(files['model_O4.onnx']!);
    await File(
      '${root.path}/tokenizer.json',
    ).writeAsBytes(files['tokenizer.json']!);
    expect(await store().installed(), isNull);
  });

  test('a broken download keeps the files that are whole', () async {
    final good = manifest;
    manifest = [good.first, const SemanticModelFile('tokenizer.json', 3, 'x')];
    await expectLater(store().download(), throwsStateError);
    expect(await store().installed(), isNull);
    manifest = good;
    asked.clear();
    await store().download();
    expect(asked, ['tokenizer.json']);
    expect(await store().installed(), isNotNull);
  });

  test('cancel works while the server sends nothing', () async {
    final silent = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => silent.close(force: true));
    final started = Completer<void>();
    silent.listen((request) async {
      request.response
        ..contentLength = 3
        ..add([1]);
      await request.response.flush();
      if (!started.isCompleted) started.complete();
    });
    var cancel = false;
    final download = SemanticModelStore(
      root,
      manifest: manifest,
      baseUrl: 'http://${silent.address.host}:${silent.port}',
    ).download(cancelled: () => cancel);
    final ended = expectLater(download, throwsA(anything));
    await started.future;
    cancel = true;
    await ended.timeout(const Duration(seconds: 10));
  });

  test('a download that broke goes on where it stopped', () async {
    breaks = true;
    await expectLater(store().download(), throwsA(anything));
    expect(await File('${root.path}/model_O4.onnx.part').length(), 1);
    breaks = false;
    ranges.clear();
    final steps = <int>[];
    await store().download(onProgress: (received, _) => steps.add(received));
    expect(ranges, ['bytes=1-', null]);
    expect(steps.first, greaterThan(1));
    expect(await File('${root.path}/model_O4.onnx').readAsBytes(), [1, 2, 3]);
    expect(await store().installed(), isNotNull);
  });

  test('a kept part that is wrong goes, and the next try is whole', () async {
    await File('${root.path}/model_O4.onnx.part').writeAsBytes([9]);
    await expectLater(store().download(), throwsStateError);
    ranges.clear();
    await store().download();
    expect(ranges.first, isNull);
    expect(await store().installed(), isNotNull);
  });
}
