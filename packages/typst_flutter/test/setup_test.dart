import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../bin/setup.dart';

const _linux = [
  'libtypst_flutter_linux_x64.so',
  'libtypst_flutter_android_arm64.so',
  'libtypst_flutter_android_armv7.so',
  'libtypst_flutter_android_x64.so',
  'libtypst_flutter_android_x86.so',
];

void main() {
  late Directory root;
  late HttpServer server;
  late Map<String, List<int>> files;
  String? sums;

  setUp(() async {
    HttpOverrides.global = null; // flutter_test answers 400 to everything.
    root = Directory.systemTemp.createTempSync('typst_setup');
    files = {for (final name in _linux) name: utf8.encode('library $name')};
    sums = [
      for (final MapEntry(:key, :value) in files.entries)
        '${sha256.convert(value)}  $key\n',
    ].join();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final name = request.uri.pathSegments.last;
      final body = name == 'SHA256SUMS'
          ? (sums == null ? null : utf8.encode(sums!))
          : files[name];
      request.response.statusCode = body == null ? 404 : 200;
      request.response.add(body ?? const []);
      await request.response.close();
    });
  });
  tearDown(() async {
    await server.close(force: true);
    root.deleteSync(recursive: true);
  });

  Future<bool> run({bool noVerify = false}) => TypstSetup(
    SetupOptions(version: '9.9.9', noVerify: noVerify),
    baseUrl: 'http://127.0.0.1:${server.port}',
    packageRoot: root.path,
    platform: 'linux',
  ).run();

  File placed(String path) => File('${root.path}/$path');
  final library = '.typst_flutter_prebuilt/linux/libtypst_flutter.so';
  final stamp = '.typst_flutter_prebuilt/.version';

  test('checked libraries are installed and stamped', () async {
    expect(await run(), isTrue);
    expect(
      placed(library).readAsStringSync(),
      'library libtypst_flutter_linux_x64.so',
    );
    expect(placed(stamp).readAsStringSync(), '9.9.9');
  });

  test('without the checksum list nothing is installed', () async {
    for (final list in [null, '']) {
      sums = list;
      expect(await run(), isFalse);
      expect(placed(library).existsSync(), isFalse);
      expect(placed(stamp).existsSync(), isFalse);
    }
    expect(await run(noVerify: true), isTrue, reason: 'asked for in words');
  });

  test('a library the list does not name is not installed', () async {
    sums = sums!.replaceFirst('libtypst_flutter_linux_x64.so', 'other.so');
    expect(await run(), isFalse);
    expect(placed(library).existsSync(), isFalse);
  });

  test('a library that differs from the list is not installed', () async {
    files['libtypst_flutter_linux_x64.so'] = utf8.encode('something else');
    expect(await run(), isFalse);
    expect(placed(library).existsSync(), isFalse);
  });

  test(
    'a missing library is a failure, and the next run tries again',
    () async {
      final arm = files.remove('libtypst_flutter_android_arm64.so')!;
      expect(await run(), isFalse);
      expect(placed(stamp).existsSync(), isFalse);
      files['libtypst_flutter_android_arm64.so'] = arm;
      expect(await run(), isTrue);
      expect(placed(stamp).existsSync(), isTrue);
    },
  );
}
